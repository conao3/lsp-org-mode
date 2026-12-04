;;; lsp-org-mode-tests.el --- Org server tests  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Regression tests for Org documents and LSP requests.

;;; Code:

(require 'ert)
(require 'lsp-org-mode)

(defmacro lsp-org-mode-tests--with-document (text &rest body)
  "Open an Org document containing TEXT and evaluate BODY."
  (declare (indent 1))
  `(let ((lsp-org-mode-var--buffers (make-hash-table :test #'equal))
         (lsp-org-mode-var--shutdown nil)
         (document '(:uri "file:///test.org")))
     (unwind-protect
         (progn
           (lsp-org-mode-method--textDocument/didOpen
            (list :textDocument (append document (list :text ,text))))
           ,@body)
       (lsp-org-mode-method--shutdown nil))))

(ert-deftest lsp-org-mode-test-utf16 ()
  (with-temp-buffer
    (insert "\t日🌱a\né")
    (should (equal (lsp-org-mode-subr--point-to-position 4)
                   '(:line 0 :character 4)))
    (should (= (lsp-org-mode-subr--position-to-point '(:line 0 :character 4)) 4))
    (should-error (lsp-org-mode-subr--position-to-point '(:line 0 :character 3)))))

(ert-deftest lsp-org-mode-test-document-lifecycle ()
  (lsp-org-mode-tests--with-document "日🌱abc\r\nnext"
    (let ((buffer (lsp-org-mode-method--document-buffer (plist-get document :uri))))
      (lsp-org-mode-method--textDocument/didChange
       (list :textDocument document
             :contentChanges
             [(:range (:start (:line 0 :character 3) :end (:line 1 :character 2))
               :text "NEW")]))
      (should (equal (with-current-buffer buffer (buffer-string)) "日🌱NEWxt"))
      (lsp-org-mode-method--textDocument/didChange
       (list :textDocument document :contentChanges [(:text "reset")]))
      (should (equal (with-current-buffer buffer (buffer-string)) "reset"))
      (lsp-org-mode-method--textDocument/didOpen
       (list :textDocument (append document '(:text "reopened"))))
      (should (equal (with-current-buffer buffer (buffer-string)) "reopened"))
      (lsp-org-mode-method--textDocument/didClose (list :textDocument document))
      (should-not (buffer-live-p buffer))
      (should (= 0 (hash-table-count lsp-org-mode-var--buffers))))))

(ert-deftest lsp-org-mode-test-first-heading-and-source-folds ()
  (lsp-org-mode-tests--with-document "* Heading\n#+begin_src emacs-lisp\n(+ 1 2)\n#+end_src\n"
    (should
     (equal (plist-get (lsp-org-mode-method--textDocument/foldingRange
                        (list :textDocument document))
                       :result)
            [(:startLine 0 :endLine 3) (:startLine 1 :endLine 3)]))))

(ert-deftest lsp-org-mode-test-token-positions ()
  (with-temp-buffer
    (insert "日🌱\tfoo\nbar\n")
    (put-text-property 4 11 'face 'font-lock-string-face)
    (cl-letf (((symbol-function 'font-lock-ensure) #'ignore))
      (should (equal (lsp-org-mode-subr--semantic-tokens)
                     [0 4 3 2 0 1 0 3 2 0])))))

(ert-deftest lsp-org-mode-test-align-table-without-modifying-document ()
  (lsp-org-mode-tests--with-document "| 日 | a|\n| x|🌱 |\n"
    (let* ((request (list :textDocument document
                          :range '(:start (:line 0 :character 2))))
           (actions (plist-get (lsp-org-mode-method--textDocument/codeAction request)
                               :result))
           (action (aref actions 0))
           (reply (lsp-org-mode-method--codeAction/resolve action))
           (changes (plist-get (plist-get (plist-get reply :result) :edit) :changes))
           (edit (aref (gethash (plist-get document :uri) changes) 0)))
      (should (equal (plist-get edit :range)
                     '(:start (:line 0 :character 0) :end (:line 2 :character 0))))
      (should (string-prefix-p "| 日 " (plist-get edit :newText)))
      (should (equal (with-current-buffer
                         (lsp-org-mode-method--document-buffer (plist-get document :uri))
                       (buffer-string))
                     "| 日 | a|\n| x|🌱 |\n")))))

;;; lsp-org-mode-tests.el ends here
