;;; lsp-org-mode-method.el --- Lsp server for org-mode document  -*- lexical-binding: t; -*-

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

(require 'cl-lib)
(require 'ffap)
(require 'org)
(require 'org-element)
(require 'org-lint)
(require 'org-src)
(require 'lsp-org-mode-var)
(require 'lsp-org-mode-subr)
(require 'lsp-org-mode-nav)
(require 'lsp-server-position)

(defun lsp-org-mode-method--initialize (params)
  "Return the capabilities supported by the client in PARAMS."
  (let ((client (plist-get (plist-get params :capabilities) :textDocument))
        (capabilities
         '(:textDocumentSync (:openClose t :change 2)
           :completionProvider (:triggerCharacters [" "])
           :codeActionProvider (:resolveProvider t)
           :foldingRangeProvider t
           :definitionProvider t
           :renameProvider (:prepareProvider t)
           :documentSymbolProvider t)))
    (setq lsp-org-mode-var--hierarchical-symbols
          (eq t (plist-get (plist-get client :documentSymbol)
                           :hierarchicalDocumentSymbolSupport)))
    (when (plist-member client :semanticTokens)
      (setq capabilities
            (append capabilities
                    (list :semanticTokensProvider
                          (list :legend
                                (list :tokenTypes lsp-org-mode-subr--token-types
                                      :tokenModifiers [])
                                :full t)))))
    (list :result (list :capabilities capabilities))))

(defun lsp-org-mode-method--initialized (_params)
  "Accept the client's initialized notification."
  nil)

(defun lsp-org-mode-method--$/setTrace (_params)
  "Accept a new trace setting."
  nil)

(defun lsp-org-mode-method--shutdown (_params)
  "Release all open documents and accept shutdown."
  (maphash (lambda (_uri buffer)
             (when (buffer-live-p buffer)
               (kill-buffer buffer)))
           lsp-org-mode-var--buffers)
  (clrhash lsp-org-mode-var--buffers))

(defun lsp-org-mode-method--document-buffer (uri)
  "Return the open buffer for URI."
  (let ((buffer (gethash uri lsp-org-mode-var--buffers)))
    (unless (buffer-live-p buffer)
      (error "Document is not open: %s" uri))
    buffer))

(defun lsp-org-mode-method--normalize-text (text)
  "Normalize line endings in TEXT for Org parsing."
  (replace-regexp-in-string "\r\n?" "\n" text t t))

(defun lsp-org-mode-method--publish-diagnostics (uri diagnostics)
  "Build a notification for DIAGNOSTICS in URI."
  (list (list :jsonrpc "2.0" :method "textDocument/publishDiagnostics"
              :params (list :uri uri :diagnostics diagnostics))))

(defun lsp-org-mode-method--diagnostics (uri)
  "Return Org block diagnostics for URI from the current buffer."
  (let ((reports (append (save-excursion
                           (goto-char (point-min))
                           (org-lint-invalid-block nil))
                         (org-lint-missing-language-in-src-block
                          (org-element-parse-buffer)))))
    (lsp-org-mode-method--publish-diagnostics
     uri
     (vconcat
      (mapcar (lambda (report)
                (save-excursion
                  (goto-char (car report))
                  (list :range (lsp-org-mode-subr--encode-range
                                (line-beginning-position) (line-end-position))
                        :severity 2 :source "Org" :message (cadr report))))
              reports)))))

(defun lsp-org-mode-method--start-org-mode ()
  "Enable `org-mode' without changing the text or reading remote files.
Read in-buffer settings and local setup files, but ignore remote setup
files and startup options that act on the buffer."
  (let ((org-inhibit-startup t)
        (file-contents (symbol-function 'org-file-contents)))
    (cl-letf (((symbol-function 'org-file-contents)
               (lambda (file &rest args)
                 (unless (or (and ffap-url-regexp
                                  (string-match-p ffap-url-regexp file))
                             (file-remote-p file))
                   (apply file-contents file args)))))
      (org-mode))))

(defun lsp-org-mode-method--textDocument/didOpen (params)
  "Open the Org document described by PARAMS."
  (let* ((document (plist-get params :textDocument))
         (uri (plist-get document :uri))
         (text (lsp-org-mode-method--normalize-text (plist-get document :text)))
         (previous (gethash uri lsp-org-mode-var--buffers))
         (new (not (buffer-live-p previous)))
         (buffer (if new
                     (generate-new-buffer (format " *lsp-org-mode: %s*" uri))
                   previous)))
    (unwind-protect
        (with-current-buffer buffer
          (erase-buffer)
          (insert text)
          (lsp-org-mode-method--start-org-mode)
          (when new (buffer-disable-undo))
          (prog1 (lsp-org-mode-method--diagnostics uri)
            (puthash uri buffer lsp-org-mode-var--buffers)))
      (when (and new (not (eq buffer (gethash uri lsp-org-mode-var--buffers))))
        (kill-buffer buffer)))))

(defun lsp-org-mode-method--textDocument/didChange (params)
  "Apply the edits described by PARAMS in their given order."
  (let ((uri (plist-get (plist-get params :textDocument) :uri)))
    (with-current-buffer (lsp-org-mode-method--document-buffer uri)
      (atomic-change-group
        (mapc
         (lambda (change)
           (let ((range (plist-get change :range))
                 (text (lsp-org-mode-method--normalize-text
                        (plist-get change :text))))
             (if range
                 (let ((start (lsp-server-position-to-point
                               (plist-get range :start)))
                       (end (lsp-server-position-to-point
                             (plist-get range :end))))
                   (delete-region start end)
                   (goto-char start))
               (erase-buffer))
             (insert text)))
         (plist-get params :contentChanges)))
      ;; Recompute in-buffer TODO settings once after the entire edit batch.
      (lsp-org-mode-method--start-org-mode)
      (lsp-org-mode-method--diagnostics uri))))

(defun lsp-org-mode-method--textDocument/willSave (_params)
  "Accept the client's will-save notification."
  nil)

(defun lsp-org-mode-method--textDocument/willSaveWaitUntil (_params)
  "Return an empty list of edits before saving."
  '(:result []))

(defun lsp-org-mode-method--textDocument/didSave (_params)
  "Accept the client's did-save notification."
  nil)

(defun lsp-org-mode-method--textDocument/didClose (params)
  "Close the document described by PARAMS and clear its diagnostics."
  (let* ((uri (plist-get (plist-get params :textDocument) :uri))
         (buffer (gethash uri lsp-org-mode-var--buffers)))
    (when buffer
      (remhash uri lsp-org-mode-var--buffers)
      (when (buffer-live-p buffer)
        (kill-buffer buffer))
      (lsp-org-mode-method--publish-diagnostics uri []))))

(defun lsp-org-mode-method--textDocument/foldingRange (params)
  "Return Org folds for the document in PARAMS."
  (let ((uri (plist-get (plist-get params :textDocument) :uri)))
    (with-current-buffer (lsp-org-mode-method--document-buffer uri)
      (list :result (lsp-org-mode-subr--folding-ranges)))))

(defun lsp-org-mode-method--textDocument/documentSymbol (params)
  "Return outline symbols for the open document in PARAMS."
  (let ((uri (plist-get (plist-get params :textDocument) :uri)))
    (with-current-buffer (lsp-org-mode-method--document-buffer uri)
      (list :result (lsp-org-mode-subr--document-symbols
                     uri lsp-org-mode-var--hierarchical-symbols)))))

(defun lsp-org-mode-method--navigation (params action)
  "Run ACTION at the document position in PARAMS."
  (let ((uri (plist-get (plist-get params :textDocument) :uri)))
    (with-current-buffer (lsp-org-mode-method--document-buffer uri)
      (save-excursion
        (goto-char (lsp-server-position-to-point (plist-get params :position)))
        (list :result (or (funcall action uri params) :null))))))

(defun lsp-org-mode-method--textDocument/definition (params)
  "Resolve the Org link in PARAMS."
  (lsp-org-mode-method--navigation params #'lsp-org-mode-nav--definition))

(defun lsp-org-mode-method--textDocument/prepareRename (params)
  "Return the editable name at the position in PARAMS."
  (lsp-org-mode-method--navigation params #'lsp-org-mode-nav--prepare))

(defun lsp-org-mode-method--textDocument/rename (params)
  "Build edits for the name and its references in PARAMS."
  (lsp-org-mode-method--navigation params #'lsp-org-mode-nav--rename))

(defun lsp-org-mode-method--textDocument/semanticTokens/full (params)
  "Return semantic tokens for the document in PARAMS."
  (let ((uri (plist-get (plist-get params :textDocument) :uri)))
    (with-current-buffer (lsp-org-mode-method--document-buffer uri)
      (list :result (list :data (lsp-org-mode-subr--semantic-tokens))))))

(defun lsp-org-mode-method--source-languages ()
  "Return source languages known to Org."
  (let* ((custom-type (get 'org-babel-load-languages 'custom-type))
         (choices (cdr (plist-get (cdr custom-type) :key-type))))
    (delete-dups
     (append (mapcar #'car org-src-lang-modes)
             (mapcar (lambda (entry) (symbol-name (car entry)))
                     org-babel-load-languages)
             (mapcar (lambda (choice) (symbol-name (car (last choice))))
                     choices)))))

(defun lsp-org-mode-method--textDocument/completion (params)
  "Return source block language completions at the position in PARAMS."
  (let ((uri (plist-get (plist-get params :textDocument) :uri))
        (position (plist-get params :position))
        (case-fold-search t)
        items)
    (with-current-buffer (lsp-org-mode-method--document-buffer uri)
      (save-excursion
        (goto-char (lsp-server-position-to-point position))
        (let ((end (point)))
          (beginning-of-line)
          (when (and (looking-at "[ \t]*#\\+begin_src[ \t]+")
                     (<= (match-end 0) end)
                     (save-match-data
                       (let ((element (org-element-at-point)))
                         (or (not (memq (org-element-type element)
                                        '(src-block example-block comment-block
                                          export-block verse-block)))
                             (= (point) (org-element-property
                                         :post-affiliated element))))))
            (goto-char (match-end 0))
            (let* ((start (point))
                   (prefix (buffer-substring-no-properties start end)))
              (skip-chars-forward "^ \t\n")
              (unless (string-match-p "[ \t\n]" prefix)
                (dolist (language (lsp-org-mode-method--source-languages))
                  (when (string-prefix-p prefix language t)
                    (push (list :label language :kind 14
                                :textEdit
                                (list :range (lsp-org-mode-subr--encode-range
                                              start (max end (point)))
                                      :newText language))
                          items)))))))))
    (list :result (list :isIncomplete :json-false :items (vconcat (nreverse items))))))

(defun lsp-org-mode-method--completionItem/resolve (params)
  "Return the completion item PARAMS."
  (list :result params))

(defun lsp-org-mode-method--textDocument/codeAction (params)
  "Offer table alignment at the start of the range in PARAMS."
  (let* ((uri (plist-get (plist-get params :textDocument) :uri))
         (buffer (lsp-org-mode-method--document-buffer uri))
         (position (plist-get (plist-get params :range) :start)))
    (with-current-buffer buffer
      (save-excursion
        (goto-char (lsp-server-position-to-point position))
        (list :result
              (if (org-element-lineage (org-element-context) '(table) t)
                  (vector (list :title "Align table"
                                :data (list :textDocument (list :uri uri)
                                            :range (list :start position))))
                []))))))

(defun lsp-org-mode-method--codeAction/resolve (params)
  "Resolve the table alignment action in PARAMS."
  (let* ((data (plist-get params :data))
         (uri (plist-get (plist-get data :textDocument) :uri))
         (position (plist-get (plist-get data :range) :start)))
    (unless (equal (plist-get params :title) "Align table")
      (error "Unknown Org code action"))
    (with-current-buffer (lsp-org-mode-method--document-buffer uri)
      (save-excursion
        (goto-char (lsp-server-position-to-point position))
        (unless (org-element-lineage (org-element-context) '(table) t)
          (error "The Org table is no longer at this position"))
        (let* ((start (org-table-begin))
               (end (org-table-end))
               (range (lsp-org-mode-subr--encode-range start end))
               (table (buffer-substring-no-properties start end))
               (changes (make-hash-table :test #'equal))
               (aligned (with-temp-buffer
                          (org-mode)
                          (insert table)
                          (goto-char (point-min))
                          (org-table-align)
                          (buffer-substring-no-properties (point-min) (point-max)))))
          (puthash uri (vector (list :range range :newText aligned)) changes)
          (list :result (plist-put params :edit (list :changes changes))))))))

(provide 'lsp-org-mode-method)
;;; lsp-org-mode-method.el ends here
