;;; lsp-org-mode-nav.el --- Org link navigation and rename  -*- lexical-binding: t; -*-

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

;; Resolve links and build edits from parsed Org elements.

;;; Code:

(require 'cl-lib)
(require 'url-util)
(require 'lsp-org-mode-subr)
(require 'lsp-org-mode-var)
(require 'lsp-server-dispatch)

(cl-defstruct lsp-org-mode-nav--name
  key start end reference)

(defun lsp-org-mode-nav--key (target targets)
  "Return the namespace and literal name of TARGET given explicit TARGETS."
  (cond ((string-prefix-p "#" target) (cons 'id (substring target 1)))
        ((string-prefix-p "*" target) (cons 'title (substring target 1)))
        ((gethash target targets) (cons 'target target))
        (t (cons 'title target))))

(defun lsp-org-mode-nav--name (element targets)
  "Extract a declaration or internal reference from ELEMENT given TARGETS."
  (save-excursion
    (goto-char (org-element-property :begin element))
    (pcase (org-element-type element)
      ('headline
       (let ((bounds (lsp-org-mode-subr--title-bounds element)))
         (when bounds
           (make-lsp-org-mode-nav--name
            :key (cons 'title (buffer-substring-no-properties (car bounds) (cdr bounds)))
            :start (car bounds) :end (cdr bounds)))))
      ('node-property
       (when (and (equal (upcase (org-element-property :key element)) "CUSTOM_ID")
                  (org-element-lineage element '(headline))
                  (looking-at "[ \t]*:[^:]+:[ \t]+\\([^ \t\n]+\\)[ \t]*$"))
         (make-lsp-org-mode-nav--name
          :key (cons 'id (match-string-no-properties 1))
          :start (match-beginning 1) :end (match-end 1))))
      ('link
       (when (and (member (org-element-property :type element) '("custom-id" "fuzzy"))
                  (eq (org-element-property :format element) 'bracket))
         (let* ((raw (org-element-property :raw-link element))
                (key (lsp-org-mode-nav--key raw targets))
                (end (+ (point) 2 (length raw))))
           ;; Only edit literal targets with a known source span.
           (when (and (not (string-empty-p (cdr key)))
                      (looking-at (regexp-quote (concat "[[" raw "]"))))
             (make-lsp-org-mode-nav--name
              :key key :reference t :start (- end (length (cdr key))) :end end))))))))

(defun lsp-org-mode-nav--names (&optional targets)
  "Collect names in source order, recording explicit destinations in TARGETS."
  (let ((tree (org-element-parse-buffer))
        (targets (or targets (make-hash-table :test #'equal))))
    ;; A bare fuzzy link prefers a dedicated target or named element.
    (org-element-map tree (cons 'target org-element-all-elements)
                     (lambda (element)
                       (let ((label (if (eq (org-element-type element) 'target)
                                        (org-element-property :value element)
                                      (org-element-property :name element))))
                         (when label (puthash label t targets))
                         nil)))
    (org-element-map tree '(headline node-property link)
                     (lambda (element) (lsp-org-mode-nav--name element targets)))))

(defun lsp-org-mode-nav--range (name)
  "Return the protocol range of NAME."
  (lsp-org-mode-subr--encode-range
   (lsp-org-mode-nav--name-start name) (lsp-org-mode-nav--name-end name)))

(defun lsp-org-mode-nav--unique (names key)
  "Find the sole declaration of KEY in NAMES."
  (let ((matches (cl-remove-if-not
                  (lambda (name)
                    (and (not (lsp-org-mode-nav--name-reference name))
                         (equal key (lsp-org-mode-nav--name-key name))))
                  names)))
    (and (= (length matches) 1) (car matches))))

(defun lsp-org-mode-nav--destination (uri target)
  "Locate TARGET in the current buffer at URI, or its start for a plain file."
  (let ((range
         (if target
             (let* ((targets (make-hash-table :test #'equal))
                    (names (lsp-org-mode-nav--names targets))
                    (name (lsp-org-mode-nav--unique
                           names (lsp-org-mode-nav--key target targets))))
               (when name (lsp-org-mode-nav--range name)))
           (lsp-org-mode-subr--encode-range (point-min) (point-min)))))
    (when range (list :uri uri :range range))))

(defun lsp-org-mode-nav--local-path (uri)
  "Decode a local file URI to a path."
  (when (string-match "\\`file://\\(?:localhost\\)?\\(/[^?#]*\\)\\'" uri)
    (decode-coding-string (url-unhex-string (match-string 1 uri)) 'utf-8)))

(defun lsp-org-mode-nav--file (uri path target)
  "Resolve local PATH relative to URI and locate optional TARGET."
  (let ((source (lsp-org-mode-nav--local-path uri)))
    (when (and source (not (string-empty-p path))
               (not (file-remote-p source)) (not (file-remote-p path))
               (not (string-prefix-p "//" path)))
      (let* ((file (expand-file-name path (file-name-directory source)))
             (open (cl-loop for key being the hash-keys of lsp-org-mode-var--buffers
                            when (equal file (lsp-org-mode-nav--local-path key))
                            return key)))
        (cond
         (open
          (with-current-buffer (gethash open lsp-org-mode-var--buffers)
            (lsp-org-mode-nav--destination open target)))
         ((and (not (file-remote-p file)) (file-regular-p file) (file-readable-p file))
          (with-temp-buffer
            (when target
              (let ((file-name-handler-alist nil))
                (insert-file-contents file))
              ;; Honor inline settings without following setup files.
              (let ((org-inhibit-startup t))
                (cl-letf (((symbol-function 'org-file-contents) #'ignore))
                  (org-mode))))
            (lsp-org-mode-nav--destination
             (concat "file://" (mapconcat #'url-hexify-string
                                          (split-string file "/") "/"))
             target))))))))

(defun lsp-org-mode-nav--definition (uri _params)
  "Find the destination of the link at point in URI."
  (let ((link (org-element-lineage (org-element-context) '(link) t)))
    (when (and link (< (point) (- (org-element-property :end link)
                                  (or (org-element-property :post-blank link) 0))))
      (pcase (org-element-property :type link)
        ((or "fuzzy" "custom-id")
         (lsp-org-mode-nav--destination uri (org-element-property :raw-link link)))
        ("file"
         (condition-case nil
             (lsp-org-mode-nav--file uri (org-element-property :path link)
                                     (org-element-property :search-option link))
           (file-error nil)))))))

(defun lsp-org-mode-nav--at-point (names)
  "Return a uniquely resolved name at point from NAMES."
  (let ((name (cl-find-if (lambda (item)
                            (and (<= (lsp-org-mode-nav--name-start item) (point))
                                 (< (point) (lsp-org-mode-nav--name-end item))))
                          names :from-end t)))
    (when (and name
               ;; Replacing a whole title containing a link destroys its markup.
               (not (string-match-p (regexp-quote "[[")
                                    (cdr (lsp-org-mode-nav--name-key name))))
               (lsp-org-mode-nav--unique names (lsp-org-mode-nav--name-key name)))
      name)))

(defun lsp-org-mode-nav--prepare (_uri _params)
  "Return the editable range and placeholder at point."
  (let ((name (lsp-org-mode-nav--at-point (lsp-org-mode-nav--names))))
    (when name
      (list :range (lsp-org-mode-nav--range name)
            :placeholder (cdr (lsp-org-mode-nav--name-key name))))))

(defun lsp-org-mode-nav--valid-p (key text)
  "Check that TEXT is a safe replacement for KEY."
  (and (stringp text) (not (string-empty-p text))
       (equal text (string-trim text))
       (not (string-match-p (rx (or control (any "[]\\"))) text))
       (if (eq (car key) 'id)
           (string-match-p "\\`[[:alnum:]_.-]+\\'" text)
         (let ((heading (concat "* " text)))
           (and (let ((case-fold-search nil))
                  (not (string-match-p lsp-org-mode-subr--comment-prefix text)))
                (not (string-match-p "\\`[#*~/]\\|\\`\\.\\.?/\\|:" text))
                (string-match org-complex-heading-regexp heading)
                (equal text (match-string 4 heading)))))))

(defun lsp-org-mode-nav--rename (uri params)
  "Build a workspace edit for URI using the new name in PARAMS."
  (let* ((targets (make-hash-table :test #'equal))
         (names (lsp-org-mode-nav--names targets))
         (name (lsp-org-mode-nav--at-point names))
         (key (and name (lsp-org-mode-nav--name-key name)))
         (text (plist-get params :newName))
         (changes (make-hash-table :test #'equal))
         edits)
    (unless (and key (lsp-org-mode-nav--valid-p key text)
                 (not (and (eq (car key) 'title) (gethash text targets)))
                 (or (equal text (cdr key))
                     (not (cl-find (cons (car key) text) names
                                   :key #'lsp-org-mode-nav--name-key :test #'equal))))
      (lsp-server-signal-error -32602 "Invalid or ambiguous Org rename"))
    (dolist (item names)
      (when (equal key (lsp-org-mode-nav--name-key item))
        (push (list :range (lsp-org-mode-nav--range item) :newText text) edits)))
    (puthash uri (vconcat (nreverse edits)) changes)
    (list :changes changes)))

(provide 'lsp-org-mode-nav)
;;; lsp-org-mode-nav.el ends here
