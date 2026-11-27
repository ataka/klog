;;; klog.el --- Emacs client for klog time tracking -*- lexical-binding: t; -*-

;; Author: Masayuki Ataka <masayuki.ataka@gmail.com>
;; Version: 0.1.0
;; Package-Requires: ((emacs "27.1"))
;; Keywords: tools, calendar
;; URL: https://github.com/ataka/klog

;;; Commentary:

;; A thin wrapper around the klog command line tool
;; (https://github.com/jotaen/klog).
;;
;;   M-x klog-start   Start a new open time range (asks for a summary).
;;   M-x klog-switch  Close the open time range and start a new one.
;;   M-x klog-stop    Close the open time range.
;;   M-x klog-pause   Close the open time range for a break.
;;   M-x klog-resume  Reopen the range closed by `klog-pause' and record
;;                    the break as a negative duration entry, just like
;;                    `klog pause' does.
;;   M-x klog-status  Show the open time range being recorded, if any.
;;   M-x klog-today   Show today's records with their totals.
;;
;; Set `klog-file' to the .klg file you want to record to.

;;; Code:

(require 'json)
(require 'seq)
(require 'subr-x)

(defgroup klog nil
  "Emacs client for klog."
  :group 'tools
  :prefix "klog-")

(defcustom klog-executable "klog"
  "Path to the klog executable."
  :type 'string)

(defcustom klog-file nil
  "The .klg file to record time to."
  :type '(choice (const :tag "Unset" nil) file))

(defvar klog--summary-history nil
  "Minibuffer history for `klog-start' summaries.")

;;; Helpers

(defun klog--file ()
  "Return the expanded `klog-file', or signal an error if it is unset."
  (unless klog-file
    (user-error "Set `klog-file' first"))
  (expand-file-name klog-file))

(defun klog--call (&rest args)
  "Run klog with ARGS on `klog-file'.
Return the output on success, or signal an error with the output."
  (with-temp-buffer
    (let ((status (apply #'call-process klog-executable nil t nil
                         (append args (list "--no-style" (klog--file))))))
      ;; Keep leading spaces: they align the columns of `klog print'.
      (let ((output (string-trim (buffer-string) "\n+")))
        (unless (eq status 0)
          (user-error "klog %s failed: %s" (car args) output))
        output))))

(defun klog--json ()
  "Return the records in `klog-file' parsed from `klog json'."
  (with-temp-buffer
    (let ((status (call-process klog-executable nil (list t nil) nil
                                "json" (klog--file))))
      (unless (eq status 0)
        (user-error "klog json failed: %s" (string-trim (buffer-string))))
      (goto-char (point-min))
      (let ((data (json-parse-buffer :object-type 'alist
                                     :array-type 'list
                                     :null-object nil)))
        (when-let* ((errors (alist-get 'errors data)))
          (user-error "klog json reported errors: %S" errors))
        (alist-get 'records data)))))

(defun klog--ensure-saved ()
  "Offer to save the buffer visiting `klog-file' if it is modified."
  (when-let* ((buf (find-buffer-visiting (klog--file))))
    (when (buffer-modified-p buf)
      (if (y-or-n-p (format "Save %s first? " (buffer-name buf)))
          (with-current-buffer buf (save-buffer))
        (user-error "Aborted: %s has unsaved changes" (buffer-name buf))))))

(defun klog--revert ()
  "Revert the buffer visiting `klog-file', if any."
  (when-let* ((buf (find-buffer-visiting (klog--file))))
    (with-current-buffer buf
      (revert-buffer t t t))))

(defun klog--run (&rest args)
  "Run klog with ARGS, keeping the buffer visiting `klog-file' in sync."
  (klog--ensure-saved)
  (prog1 (apply #'klog--call args)
    (klog--revert)))

(defun klog--summaries ()
  "Return entry summaries in `klog-file', most recent first, without duplicates."
  (let (summaries)
    (dolist (record (klog--json))
      (dolist (entry (alist-get 'entries record))
        (let ((summary (alist-get 'summary entry)))
          (when (and summary
                     (not (string-empty-p summary))
                     (not (string-match-p "\n" summary)))
            (push summary summaries)))))
    (delete-dups summaries)))

(defun klog--read-summary ()
  "Read an entry summary, offering past summaries for completion and history."
  (let* ((candidates (klog--summaries))
         (klog--summary-history candidates)
         (table (lambda (string pred action)
                  (if (eq action 'metadata)
                      '(metadata (display-sort-function . identity)
                                 (cycle-sort-function . identity))
                    (complete-with-action action candidates string pred))))
         ;; Let SPC insert a space instead of completing a word.
         (minibuffer-local-completion-map
          (let ((map (make-sparse-keymap)))
            (set-keymap-parent map minibuffer-local-completion-map)
            (define-key map " " #'self-insert-command)
            map)))
    (string-trim
     (completing-read "Summary: " table nil nil nil 'klog--summary-history))))

(defun klog--today-record ()
  "Return the last record for today in `klog-file', or nil."
  (let ((today (format-time-string "%Y-%m-%d")))
    (car (last (seq-filter
                (lambda (r)
                  (string= (replace-regexp-in-string "/" "-" (alist-get 'date r))
                           today))
                (klog--json))))))

(defun klog--open-range-p (record)
  "Return the open time range entry of RECORD, or nil if there is none."
  (seq-find (lambda (e) (string= (alist-get 'type e) "open_range"))
            (alist-get 'entries record)))

(defun klog--summary-args (summary)
  "Return the klog arguments that set SUMMARY, if it is not empty."
  (unless (string-empty-p summary)
    (list (concat "--summary=" summary))))

(defun klog--format-summary (summary)
  "Format SUMMARY for a message, or return \"\" if it is empty."
  (if (string-empty-p summary) "" (format " \"%s\"" summary)))

(defun klog--parse-time (string)
  "Parse STRING such as \"15:10\", \"1510\" or \"910\" into minutes of the day.
Signal an error if STRING is not a valid 24-hour time."
  (let ((string (string-trim string)))
    (unless (string-match "\\`\\([0-9]?[0-9]\\):?\\([0-9][0-9]\\)\\'" string)
      (user-error "Enter the time as 1510 or 15:10: %s" string))
    (let ((hour (string-to-number (match-string 1 string)))
          (minute (string-to-number (match-string 2 string))))
      (unless (and (<= 0 hour) (< hour 24) (<= 0 minute) (< minute 60))
        (user-error "Hour must be 0-23 and minute 0-59: %s" string))
      (+ (* 60 hour) minute))))

(defun klog--read-switch-time (range)
  "Read the time to switch the open RANGE at, as a klog time such as \"9:10\".
The time must not be before the start of RANGE or in the future."
  (let* ((now (decode-time))
         (now-mins (+ (* 60 (decoded-time-hour now)) (decoded-time-minute now)))
         (default (klog--format-time now-mins))
         (mins (klog--parse-time
                (read-string (format "Switch at (HH:MM, default %s): " default)
                             nil nil default)))
         (start (alist-get 'start_mins range)))
    (when (< mins start)
      (user-error "Enter a time after %s" (alist-get 'start range)))
    (when (> mins now-mins)
      (user-error "Enter a time not later than now (%s)" default))
    (klog--format-time mins)))

(defun klog--format-time (minutes)
  "Format MINUTES of the day as a klog time such as \"9:10\"."
  (format "%d:%02d" (/ minutes 60) (% minutes 60)))

(defun klog--switch (summary &optional time)
  "Close the open time range and start a new one with SUMMARY.
If TIME (a string such as \"9:10\") is non-nil, switch at TIME instead of now."
  (apply #'klog--run "switch"
         (append (klog--summary-args summary)
                 (and time (list (concat "--time=" time)))))
  (message "klog: switched to a new range%s%s"
           (klog--format-summary summary)
           (if time (concat " at " time) "")))

;;; Commands

;;;###autoload
(defun klog-start (summary)
  "Start a new open time range with SUMMARY.
If today's record already has an open time range, switch to the new
one with `klog-switch' instead."
  (interactive (list (klog--read-summary)))
  (if (klog--open-range-p (klog--today-record))
      (klog--switch summary)
    (apply #'klog--run "start" (klog--summary-args summary))
    (message "klog: started%s" (klog--format-summary summary))))

;;;###autoload
(defun klog-switch (summary &optional time)
  "Close the open time range and start a new one with SUMMARY.
The previous range ends exactly when the new one starts.

With a prefix argument, ask for TIME before SUMMARY and switch at
that time instead of now.  TIME is a 24-hour time such as \"15:10\",
\"1510\", \"9:10\" or \"910\".  Use this when you forgot to switch."
  (interactive
   (let ((range (klog--open-range-p (klog--today-record))))
     (unless range
       (user-error "No open time range today; use M-x klog-start"))
     (let ((time (and current-prefix-arg (klog--read-switch-time range))))
       (list (klog--read-summary) time))))
  (klog--switch summary time))

;;;###autoload
(defun klog-stop ()
  "Close the open time range."
  (interactive)
  (klog--run "stop")
  (message "klog: stopped"))

;;;###autoload
(defun klog-pause ()
  "Close the open time range for a break.
Use \\[klog-resume] to reopen it and record the break."
  (interactive)
  (klog--run "stop")
  (message "klog: paused (M-x klog-resume to resume)"))

;;;###autoload
(defun klog-status ()
  "Show the open time range being recorded, if any."
  (interactive)
  (let (found)
    (dolist (record (klog--json))
      (dolist (entry (alist-get 'entries record))
        (when (string= (alist-get 'type entry) "open_range")
          (setq found (cons record entry)))))
    (if (not found)
        (message "klog: not recording")
      (let* ((date (replace-regexp-in-string "/" "-" (alist-get 'date (car found))))
             (entry (cdr found))
             (summary (string-join (split-string (or (alist-get 'summary entry) "")
                                                 "\n" t)
                                   " ")))
        (message "klog: recording since %s%s%s"
                 (if (string= date (format-time-string "%Y-%m-%d"))
                     ""
                   (concat date " "))
                 (alist-get 'start entry)
                 (if (string-empty-p summary) "" (format " \"%s\"" summary)))))))

(defconst klog--today-buffer "*klog today*"
  "Name of the buffer used by `klog-today'.")

(define-derived-mode klog-today-mode special-mode "klog-today"
  "Major mode for the buffer shown by `klog-today'.
\\<klog-today-mode-map>Type \\[revert-buffer] to refresh."
  (setq-local revert-buffer-function #'klog--today-revert))

(defun klog--today-revert (&rest _)
  "Refill the `klog-today' buffer with today's records."
  (klog--ensure-saved)
  (let ((output (klog--call "print" "--today" "--with-totals"))
        (inhibit-read-only t))
    (erase-buffer)
    (insert (if (string-empty-p output)
                "No records for today\n"
              (concat output "\n")))
    (goto-char (point-min))))

;;;###autoload
(defun klog-today ()
  "Show today's records with their totals in a separate buffer."
  (interactive)
  (with-current-buffer (get-buffer-create klog--today-buffer)
    (klog-today-mode)
    (klog--today-revert))
  (pop-to-buffer klog--today-buffer))

(defun klog--format-duration (minutes)
  "Format MINUTES as a klog duration such as \"1h15m\"."
  (let ((h (/ minutes 60))
        (m (% minutes 60)))
    (cond ((zerop h) (format "%dm" m))
          ((zerop m) (format "%dh" h))
          (t (format "%dh%dm" h m)))))

(defconst klog--time-regexp "<?[0-9]\\{1,2\\}:[0-9]\\{2\\}\\(?:[ap]m\\)?>?"
  "Regexp matching a klog time such as \"9:00\", \"<23:00\" or \"1:00pm\".")

(defun klog--goto-today-record (today)
  "Move point to the date line of the last record for TODAY (YYYY-MM-DD)."
  (goto-char (point-max))
  (let ((date-re (concat "^" (replace-regexp-in-string "-" "[-/]" today) "\\_>")))
    (unless (re-search-backward date-re nil t)
      (user-error "No record for %s in %s" today klog-file))))

(defun klog--record-entry-lines ()
  "Return the start positions of the entry lines in the record at point.
Point must be on the date line.  Continuation lines of multi-line
summaries are skipped."
  (let (indent positions)
    (forward-line 1)
    (while (and (not (eobp))
                (not (looking-at-p "^[ \t]*$")))
      (when (looking-at "^\\([ \t]+\\)[^ \t\n]")
        (let ((this (match-string 1)))
          (unless indent (setq indent this))
          (when (string= this indent)
            (push (point) positions))))
      (forward-line 1))
    (cons indent (nreverse positions))))

(defun klog--record-end ()
  "Return the end position of the last line of the record at point."
  (save-excursion
    (forward-line 1)
    (while (and (not (eobp))
                (not (looking-at-p "^[ \t]*$")))
      (forward-line 1))
    (skip-chars-backward "\n")
    (point)))

;;;###autoload
(defun klog-resume ()
  "Resume the time range closed by `klog-pause'.
Reopen the last closed range of today's record and append the break
as a negative duration entry, carrying over the tags of the range."
  (interactive)
  (let* ((today (format-time-string "%Y-%m-%d"))
         (record (klog--today-record))
         (entries (and record (alist-get 'entries record)))
         (index (seq-position (reverse entries) "range"
                              (lambda (e type) (string= (alist-get 'type e) type))))
         (index (and index (- (length entries) index 1)))
         (range (and index (nth index entries))))
    (unless record
      (user-error "No record for today in %s" klog-file))
    (when (klog--open-range-p record)
      (user-error "Today's record already has an open time range"))
    (unless range
      (user-error "No closed time range to resume in today's record"))
    (klog--ensure-saved)
    (let* ((file (klog--file))
           (existing (find-buffer-visiting file))
           (buf (or existing (find-file-noselect file)))
           (now (decode-time))
           (now-mins (+ (* 60 (decoded-time-hour now)) (decoded-time-minute now)))
           (pause (- now-mins (alist-get 'end_mins range)))
           (tags (alist-get 'tags range)))
      (with-current-buffer buf
        (save-excursion
          (klog--goto-today-record today)
          (let* ((record-end (klog--record-end))
                 (lines (klog--record-entry-lines))
                 (indent (car lines))
                 (pos (nth index (cdr lines))))
            (unless pos
              (user-error "Could not locate the time range in %s" file))
            ;; Append the break first so that POS stays valid.
            (when (> pause 0)
              (goto-char record-end)
              (insert "\n" indent "-" (klog--format-duration pause)
                      (if tags (concat " " (string-join tags " ")) "")))
            (goto-char pos)
            (unless (re-search-forward
                     (concat "\\=[ \t]+" klog--time-regexp "[ \t]*-[ \t]*\\("
                             klog--time-regexp "\\)")
                     (line-end-position) t)
              (user-error "Could not parse the time range in %s" file))
            (replace-match "?" t t nil 1)))
        (save-buffer))
      (unless existing
        (kill-buffer buf))
      (message "klog: resumed%s"
               (if (> pause 0)
                   (format " after a %s break" (klog--format-duration pause))
                 "")))))

(provide 'klog)
;;; klog.el ends here
