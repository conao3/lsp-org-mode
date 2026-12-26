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
(require 'subr-x)
(require 'lsp-server-position)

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

(defun lsp-org-mode-subr--encode-range (start end)
  "Encode the range between START and END."
  (list :start (lsp-server-point-to-position start)
        :end (lsp-server-point-to-position end)))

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
                   (length (lsp-server-utf16-length start end))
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

(defun lsp-org-mode-subr--element-start (element)
  "Return the start of ELEMENT after any affiliated keywords."
  (or (org-element-property :post-affiliated element)
      (org-element-property :begin element)))

(defun lsp-org-mode-subr--element-end (element)
  "Return the end of the last content line in ELEMENT.
Exclude blank lines after ELEMENT, including an empty final line at EOF."
  (save-excursion
    (goto-char (org-element-property :end element))
    (skip-chars-backward " \t\n" (lsp-org-mode-subr--element-start element))
    (line-end-position)))

(defun lsp-org-mode-subr--folding-ranges ()
  "Return multiline Org heading, block and drawer folds in the current buffer."
  (vconcat
   (org-element-map (org-element-parse-buffer)
       '(headline src-block center-block comment-block dynamic-block example-block
         export-block quote-block special-block verse-block drawer property-drawer)
     (lambda (element)
       (let ((start (1- (line-number-at-pos (lsp-org-mode-subr--element-start element))))
             (end (1- (line-number-at-pos (lsp-org-mode-subr--element-end element)))))
         (when (< start end)
           (list :startLine start :endLine end)))))))

(defun lsp-org-mode-subr--heading-name (heading)
  "Return the title of HEADING, with a label for an empty title."
  (let ((title (org-element-property :raw-value heading)))
    (if (string-empty-p title) "(untitled)" title)))

(defconst lsp-org-mode-subr--comment-prefix
  (rx string-start "COMMENT" (or (+ (any " \t")) string-end))
  "Match an Org comment marker at the start of a heading title.")

(defun lsp-org-mode-subr--title-bounds (heading)
  "Return the start and end of the nonempty title of HEADING."
  (save-excursion
    (goto-char (org-element-property :begin heading))
    (when (and (looking-at org-complex-heading-regexp) (match-beginning 4))
      (let ((start (match-beginning 4))
            (end (match-end 4))
            (case-fold-search nil))
        (when (and (org-element-property :commentedp heading)
                   (string-match lsp-org-mode-subr--comment-prefix
                                 (match-string-no-properties 4)))
          (setq start (+ start (match-end 0))))
        (when (< start end) (cons start end))))))

(defun lsp-org-mode-subr--heading-selection (heading)
  "Return the selection range for the title of HEADING."
  (let ((bounds (lsp-org-mode-subr--title-bounds heading)))
    (if bounds
        (lsp-org-mode-subr--encode-range (car bounds) (cdr bounds))
      (save-excursion
        (goto-char (org-element-property :begin heading))
        (lsp-org-mode-subr--encode-range (point) (line-end-position))))))

(defun lsp-org-mode-subr--hierarchical-symbols (tree)
  "Return document symbols for the direct headings in TREE."
  (vconcat
   (delq nil
         (mapcar
          (lambda (heading)
            (when (eq (org-element-type heading) 'headline)
              (let ((children (lsp-org-mode-subr--hierarchical-symbols heading)))
                (append
                 (list :name (lsp-org-mode-subr--heading-name heading)
                       :kind 2
                       :range (lsp-org-mode-subr--encode-range
                               (org-element-property :begin heading)
                               (lsp-org-mode-subr--element-end heading))
                       :selectionRange (lsp-org-mode-subr--heading-selection heading))
                 (unless (zerop (length children))
                   (list :children children))))))
          (org-element-contents tree)))))

(defun lsp-org-mode-subr--document-symbols (uri hierarchical)
  "Return Org heading symbols for URI.
When HIERARCHICAL is non-nil, nest symbols by their outline structure."
  (let ((tree (org-element-parse-buffer (and hierarchical 'headline))))
    (if hierarchical
        (lsp-org-mode-subr--hierarchical-symbols tree)
      (vconcat
       (org-element-map tree 'headline
         (lambda (heading)
           (let ((parent (org-element-lineage heading '(headline))))
             (append
              (list :name (lsp-org-mode-subr--heading-name heading)
                    :kind 2
                    :location (list :uri uri :range (lsp-org-mode-subr--heading-selection heading)))
              (when parent
                (list :containerName (lsp-org-mode-subr--heading-name parent)))))))))))

(provide 'lsp-org-mode-subr)
;;; lsp-org-mode-subr.el ends here
