;;; checkdoc.el --- Check Org server docstrings  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Exit unsuccessfully if checkdoc reports any code or documentation issues.

;;; Code:

(require 'checkdoc)

(let ((failed nil))
  (dolist (file command-line-args-left)
    (with-temp-buffer
      (insert-file-contents file)
      (setq buffer-file-name (expand-file-name file))
      (emacs-lisp-mode)
      (checkdoc-current-buffer t)
      (when (get-buffer "*Style Warnings*")
        (with-current-buffer "*Style Warnings*"
          (goto-char (point-min))
          (when (re-search-forward ":[0-9]+: " nil t)
            (princ (buffer-string))
            (setq failed t)))
        (kill-buffer "*Style Warnings*"))))
  (kill-emacs (if failed 1 0)))

;;; checkdoc.el ends here
