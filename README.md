# klog.el

An Emacs client for [klog](https://github.com/jotaen/klog), the plain-text
time tracking tool.

klog.el is a thin wrapper around the `klog` command line tool. It lets you
start, switch, stop, pause and resume time ranges in your `.klg` file without
leaving Emacs, and keeps any buffer visiting that file in sync.

## Requirements

- Emacs 27.1 or later (Emacs 30 or later for the `use-package` installation
  below)
- The [`klog`](https://github.com/jotaen/klog) command line tool, available on
  your `PATH`

## Installation

klog.el is not on MELPA yet. On Emacs 30 or later, install it straight from
GitHub with the `:vc` keyword of `use-package`:

```elisp
(use-package klog
  :vc (:url "https://github.com/ataka/klog" :rev :newest)
  :custom
  (klog-file "~/klog/time.klg"))
```

`:rev :newest` installs the latest commit on the default branch. To update
later, run `M-x package-vc-upgrade RET klog RET`.

On Emacs 29, use `package-vc-install` once instead, then configure the package
as usual:

```elisp
(package-vc-install "https://github.com/ataka/klog")
```

## Configuration

| Variable          | Default  | Description                          |
|-------------------|----------|--------------------------------------|
| `klog-file`       | `nil`    | The `.klg` file to record time to.   |
| `klog-executable` | `"klog"` | Path to the `klog` executable.       |

`klog-file` must be set before you use any command.

## Usage

| Command        | Description                                                         |
|----------------|---------------------------------------------------------------------|
| `klog-start`   | Start a new open time range. Asks for a summary.                    |
| `klog-switch`  | Close the open time range and start a new one.                      |
| `klog-stop`    | Close the open time range.                                          |
| `klog-pause`   | Close the open time range for a break.                              |
| `klog-resume`  | Reopen the range closed by `klog-pause` and record the break.       |
| `klog-status`  | Show the open time range being recorded, if any.                    |
| `klog-today`   | Show today's records with their totals in a separate buffer.        |

### Summaries

`klog-start` and `klog-switch` ask for a summary of the new entry. Summaries
you have used before in `klog-file` are offered for completion, most recent
first, and are also available with `M-p` / `M-n`. `SPC` inserts a space rather
than completing a word. Leave the summary empty to start an entry without one.

If today's record already has an open time range, `klog-start` switches to the
new one, just like `klog-switch`.

### Switching at an earlier time

If you forgot to switch tasks, call `klog-switch` with a prefix argument
(`C-u M-x klog-switch`). It first asks for the time to switch at, such as
`15:10`, `1510`, `9:10` or `910`. The time must be between the start of the
open range and now.

### Pausing and resuming

`klog-pause` closes the open time range. `klog-resume` reopens the last closed
range of today's record and appends the break as a negative duration entry
(for example `-25m`), carrying over the tags of the range. This gives the same
result as `klog pause`:

```
2026-11-27
    9:00 - ? Write docs #docs
    -25m #docs
```

### Today's records

`klog-today` shows the output of `klog print --today --with-totals` in the
`*klog today*` buffer. Press `g` to refresh it and `q` to close it.

### Unsaved changes

If a buffer visiting `klog-file` has unsaved changes, klog.el offers to save
it before running `klog`, and reverts the buffer afterwards so that it shows
the updated file.

## Key bindings

klog.el does not define any global key bindings. For example, to put the
commands under `C-c k`:

```elisp
(use-package klog
  :vc (:url "https://github.com/ataka/klog" :rev :newest)
  :custom
  (klog-file "~/klog/time.klg")
  :bind (("C-c k s" . klog-start)
         ("C-c k w" . klog-switch)
         ("C-c k x" . klog-stop)
         ("C-c k p" . klog-pause)
         ("C-c k r" . klog-resume)
         ("C-c k k" . klog-status)
         ("C-c k t" . klog-today)))
```
