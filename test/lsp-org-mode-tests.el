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
    (should (equal (lsp-server-point-to-position 4)
                   '(:line 0 :character 4)))
    (should (= (lsp-server-position-to-point '(:line 0 :character 4)) 4))
    (should-error (lsp-server-position-to-point '(:line 0 :character 3)))))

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

(ert-deftest lsp-org-mode-test-folding-with-trailing-blank-lines ()
  (dolist (ending '("" "\n" "\n  \n\t\n"))
    (lsp-org-mode-tests--with-document
        (concat "* Parent\n:PROPERTIES:\n:ID: test\n:END:\n\n"
                "** Child\n#+name: example\n#+begin_example\nExample\n"
                "#+end_example" ending)
      (should
       (equal (plist-get (lsp-org-mode-method--textDocument/foldingRange
                          (list :textDocument document))
                         :result)
              [(:startLine 0 :endLine 9) (:startLine 1 :endLine 3)
               (:startLine 5 :endLine 9) (:startLine 7 :endLine 9)])))))

(ert-deftest lsp-org-mode-test-folding-without-multiline-elements ()
  (lsp-org-mode-tests--with-document "* Single\n\n* Last\n "
    (should (equal (plist-get (lsp-org-mode-method--textDocument/foldingRange
                               (list :textDocument document))
                              :result)
                   []))))

(ert-deftest lsp-org-mode-test-hierarchical-symbol-parity ()
  (with-temp-buffer
    (insert "#+TODO: OPEN | CLOSED\n* OPEN [#A] COMMENT 親🌱 :tag:\n"
            ":PROPERTIES:\n:CUSTOM_ID: top\n:END:\n*** Child\n"
            "#+begin_src text\nbody\n#+end_src\n* \n* Last")
    (org-mode)
    (should (equal (lsp-org-mode-subr--document-symbols "u" t)
                   (lsp-org-mode-subr--hierarchical-symbols
                    (org-element-parse-buffer))))))

(ert-deftest lsp-org-mode-test-heading-symbols ()
  (lsp-org-mode-tests--with-document "* TODO [#A] 日本語🌱 :tag:\n** Child\n\n* \n"
    (let* ((lsp-org-mode-var--hierarchical-symbols t)
           (request (list :textDocument document))
           (reply (lsp-org-mode-method--textDocument/documentSymbol request))
           (symbols (plist-get reply :result))
           (parent (aref symbols 0)))
      (should (= 2 (length symbols)))
      (should (equal (plist-get parent :name) "日本語🌱"))
      (should (equal (plist-get parent :selectionRange)
                     '(:start (:line 0 :character 12) :end (:line 0 :character 17))))
      (should (equal (plist-get (plist-get parent :range) :end)
                     '(:line 1 :character 8)))
      (should (equal (plist-get (aref (plist-get parent :children) 0) :name) "Child"))
      (should (equal (plist-get (aref symbols 1) :name) "(untitled)"))
      (let* ((lsp-org-mode-var--hierarchical-symbols nil)
             (flat (plist-get (lsp-org-mode-method--textDocument/documentSymbol request)
                              :result))
             (child (aref flat 1)))
        (should (= 3 (length flat)))
        (should (equal (plist-get child :name) "Child"))
        (should (equal (plist-get child :containerName) "日本語🌱"))
        (should (equal (plist-get child :location)
                       '(:uri "file:///test.org"
                         :range (:start (:line 1 :character 3)
                                 :end (:line 1 :character 8)))))))))

(ert-deftest lsp-org-mode-test-open-preserves-text-with-startup-options ()
  (let ((text "#+STARTUP: align\n| a | b|\n| xxx|y |\n"))
    (lsp-org-mode-tests--with-document text
      (should (equal (with-current-buffer
                         (lsp-org-mode-method--document-buffer (plist-get document :uri))
                       (buffer-string))
                     text)))))

(ert-deftest lsp-org-mode-test-open-with-remote-setup-file ()
  (cl-letf (((symbol-function 'url-retrieve-synchronously)
             (lambda (&rest _) (ert-fail "Remote setup file was requested"))))
    (lsp-org-mode-tests--with-document
        "#+SETUPFILE: https://example.invalid/setup.org\n* Heading\n"
      (should (equal (plist-get (aref (plist-get
                                       (lsp-org-mode-method--textDocument/documentSymbol
                                        (list :textDocument document))
                                       :result)
                                      0)
                                :name)
                     "Heading")))))

(ert-deftest lsp-org-mode-test-nil-ffap-url-regexp ()
  (let ((ffap-url-regexp nil))
    (cl-letf (((symbol-function 'org-file-contents) #'identity)
              ((symbol-function 'org-mode)
               (lambda () (org-file-contents "setup.org"))))
      (should (equal (lsp-org-mode-method--start-org-mode) "setup.org")))))

(ert-deftest lsp-org-mode-test-open-with-local-setup-file ()
  (let ((setup-file (make-temp-file "lsp-org-mode-" nil ".org" "#+TODO: OPEN | CLOSED\n")))
    (unwind-protect
        (lsp-org-mode-tests--with-document
            (format "#+SETUPFILE: %s\n* OPEN Heading\n" setup-file)
          (should (equal (plist-get (aref (plist-get
                                           (lsp-org-mode-method--textDocument/documentSymbol
                                            (list :textDocument document))
                                           :result)
                                          0)
                                    :name)
                         "Heading")))
      (delete-file setup-file))))

(ert-deftest lsp-org-mode-test-open-error-does-not-leak-buffer ()
  (let ((lsp-org-mode-var--buffers (make-hash-table :test #'equal))
        buffer)
    (cl-letf (((symbol-function 'lsp-org-mode-method--diagnostics)
               (lambda (_uri)
                 (setq buffer (current-buffer))
                 (error "Simulated diagnosis failure"))))
      (should-error (lsp-org-mode-method--textDocument/didOpen
                     '(:textDocument (:uri "file:///broken.org" :text "* Heading")))))
    (should (bufferp buffer))
    (should-not (buffer-live-p buffer))
    (should (zerop (hash-table-count lsp-org-mode-var--buffers)))))

(ert-deftest lsp-org-mode-test-close-and-shutdown-release-distinct-buffers ()
  (lsp-org-mode-tests--with-document "* First"
    (let* ((uri (plist-get document :uri))
           (other-uri "file:///別🌱.org")
           (first (lsp-org-mode-method--document-buffer uri)))
      (lsp-org-mode-method--textDocument/didOpen
       (list :textDocument (list :uri other-uri :text "* Second")))
      (let* ((second (lsp-org-mode-method--document-buffer other-uri))
             (notices (lsp-org-mode-method--textDocument/didClose
                       (list :textDocument document))))
        (should (equal (plist-get (car notices) :params)
                       '(:uri "file:///test.org" :diagnostics [])))
        (should-not (buffer-live-p first))
        (should (buffer-live-p second))
        (should-error (lsp-org-mode-method--document-buffer uri))
        (lsp-org-mode-method--shutdown nil)
        (should-not (buffer-live-p second))
        (should (zerop (hash-table-count lsp-org-mode-var--buffers)))))))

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

(ert-deftest lsp-org-mode-test-rename-validation ()
  (with-temp-buffer
    (org-mode)
    (dolist (invalid '("TODO X" " X" "X " "a\nb" "x\ty" "a[b" "a]b" "a\\b"
                       "#id" "*title" "../path" "https://example.org" ""))
      (should-not (lsp-org-mode-nav--valid-p '(title . "x") invalid)))
    (should (lsp-org-mode-nav--valid-p '(title . "x") "日本語 🌱"))
    (should (lsp-org-mode-nav--valid-p '(id . "x") "v2.0-a_b"))
    (should-not (lsp-org-mode-nav--valid-p '(id . "x") "a b"))))

(ert-deftest lsp-org-mode-test-duplicate-ids-and-title-links ()
  (lsp-org-mode-tests--with-document
      (concat "* See [[#same][text]]\n:PROPERTIES:\n:custom_id: same\n:END:\n"
              "* Other\n:PROPERTIES:\n:CUSTOM_ID: same\n:END:\n")
    (with-current-buffer (lsp-org-mode-method--document-buffer (plist-get document :uri))
      (goto-char (point-min))
      (search-forward "See")
      (should-not (lsp-org-mode-nav--prepare nil nil))
      (search-forward "#s")
      (should-not (lsp-org-mode-nav--definition "file:///test.org" nil))
      (should-not (lsp-org-mode-nav--prepare nil nil))
      (search-forward "custom_id: s")
      (should-not (lsp-org-mode-nav--prepare nil nil)))))

;;; lsp-org-mode-tests.el ends here
