;;; lsp-org-mode-subr.el --- Lsp server for org-mode document  -*- lexical-binding: t; -*-

;; Copyright (C) 2023  Naoya Yamashita

;; Author: Naoya Yamashita <conao3@gmail.com>
;; Keywords: convenience

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; This package provides lsp server for org-mode document.

;;; Code:

(require 'org)
(require 'org-element)

(defconst lsp-org-mode-subr--token-types
  ["keyword" "comment" "string" "function" "variable" "type"])

(defconst lsp-org-mode-subr--token-faces
  '((org-level-1 . 0) (org-level-2 . 0) (org-level-3 . 0) (org-level-4 . 0)
    (org-level-5 . 0) (org-level-6 . 0) (org-level-7 . 0) (org-level-8 . 0)
    (org-todo . 0) (org-done . 0) (org-block-begin-line . 0)
    (org-block-end-line . 0) (org-meta-line . 1)
    (font-lock-keyword-face . 0) (font-lock-builtin-face . 0)
    (font-lock-comment-face . 1) (font-lock-comment-delimiter-face . 1)
    (font-lock-doc-face . 1) (font-lock-string-face . 2) (org-code . 2)
    (font-lock-function-name-face . 3) (font-lock-variable-name-face . 4)
    (font-lock-type-face . 5)))

(defun lsp-org-mode-subr--utf16-length (start end)
  "Count UTF-16 code units between START and END."
  (/ (length (encode-coding-string
              (buffer-substring-no-properties start end) 'utf-16le-unix))
     2))

(defun lsp-org-mode-subr--position-to-point (position)
  "Convert an LSP POSITION to a buffer position."
  (save-excursion
    (goto-char (point-min))
    (forward-line (plist-get position :line))
    (let ((remaining (plist-get position :character))
          (end (line-end-position)))
      (while (and (> remaining 0) (< (point) end))
        (setq remaining (- remaining (if (> (char-after) #xffff) 2 1)))
        (forward-char))
      (when (< remaining 0)
        (error "Position splits a UTF-16 surrogate pair"))
      (point))))

(defun lsp-org-mode-subr--point-to-position (point)
  "Convert POINT to a zero-based LSP position."
  (save-excursion
    (goto-char point)
    (list :line (1- (line-number-at-pos))
          :character (lsp-org-mode-subr--utf16-length
                      (line-beginning-position) point))))

(defun lsp-org-mode-subr--encode-range (start end)
  "Encode the range between START and END."
  (list :start (lsp-org-mode-subr--point-to-position start)
        :end (lsp-org-mode-subr--point-to-position end)))

(defun lsp-org-mode-subr--token-type (face)
  "Return the semantic token type for FACE, if any."
  (cond
   ((symbolp face) (cdr (assq face lsp-org-mode-subr--token-faces)))
   ((consp face)
    (or (lsp-org-mode-subr--token-type (car face))
        (lsp-org-mode-subr--token-type (cdr face))))))

(defun lsp-org-mode-subr--semantic-tokens ()
  "Return delta-encoded semantic tokens for the current Org buffer."
  (let ((org-src-fontify-natively t))
    (font-lock-ensure))
  (save-excursion
    (goto-char (point-min))
    (let ((line 0) (previous-line 0) (previous-column 0) tokens)
      (while (not (eobp))
        (let ((start (point))
              (limit (line-end-position))
              (column 0))
          (while (< start limit)
            (let* ((end (next-single-property-change start 'face nil limit))
                   (length (lsp-org-mode-subr--utf16-length start end))
                   (type (lsp-org-mode-subr--token-type
                          (get-text-property start 'face))))
              (when type
                (push (- line previous-line) tokens)
                (push (if (= line previous-line)
                          (- column previous-column)
                        column)
                      tokens)
                (push length tokens)
                (push type tokens)
                (push 0 tokens)
                (setq previous-line line previous-column column))
              (setq start end column (+ column length)))))
        (forward-line 1)
        (setq line (1+ line)))
      (vconcat (nreverse tokens)))))

(defun lsp-org-mode-subr--folding-ranges ()
  "Return multiline heading and source block ranges in the current buffer."
  (vconcat
   (org-element-map (org-element-parse-buffer) '(headline src-block)
     (lambda (element)
       (let ((start (1- (line-number-at-pos
                         (or (org-element-property :post-affiliated element)
                             (org-element-property :begin element)))))
             (end (save-excursion
                    (goto-char (org-element-property :end element))
                    (skip-chars-backward " \t\n")
                    (1- (line-number-at-pos)))))
         (when (< start end)
           (list :startLine start :endLine end)))))))

(provide 'lsp-org-mode-subr)
;;; lsp-org-mode-subr.el ends here
