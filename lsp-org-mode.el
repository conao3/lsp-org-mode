;;; lsp-org-mode.el --- Language server for Org documents  -*- lexical-binding: t; -*-

;; Copyright (C) 2023  Naoya Yamashita

;; Author: Naoya Yamashita <conao3@gmail.com>
;; Version: 0.1.0
;; Package-Requires: ((emacs "27.1"))
;; Keywords: tools
;; URL: https://github.com/conao3/lsp-org-mode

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

(require 'lsp-server)
(require 'lsp-org-mode-method)

(defconst lsp-org-mode--request-methods
  '("initialize" "textDocument/willSaveWaitUntil"
    "textDocument/foldingRange" "textDocument/documentSymbol"
    "textDocument/definition" "textDocument/prepareRename" "textDocument/rename"
    "textDocument/semanticTokens/full"
    "textDocument/completion" "completionItem/resolve"
    "textDocument/codeAction" "codeAction/resolve"))

(defconst lsp-org-mode--notification-methods
  '("initialized" "$/setTrace" "textDocument/didOpen"
    "textDocument/didChange" "textDocument/didClose"
    "textDocument/willSave" "textDocument/didSave"))

(defun lsp-org-mode--cli ()
  "Run the Org language server on the shared stdio transport."
  (let ((server (lsp-server-create))
        (lsp-org-mode-var--buffers (make-hash-table :test #'equal))
        (lsp-org-mode-var--hierarchical-symbols nil))
    (dolist (method lsp-org-mode--request-methods)
      (let ((handler (intern (concat "lsp-org-mode-method--" method))))
        (lsp-server-register-method
         server method
         (lambda (params) (plist-get (funcall handler params) :result)))))
    (dolist (method lsp-org-mode--notification-methods)
      (let ((handler (intern (concat "lsp-org-mode-method--" method))))
        (lsp-server-register-method
         server method
         (lambda (params)
           (dolist (notification (funcall handler params))
             (lsp-server-notify (plist-get notification :method)
                                (plist-get notification :params)))))))
    (lsp-server-register-method server "shutdown" #'lsp-org-mode-method--shutdown)
    (kill-emacs
     (unwind-protect (lsp-server-run server)
       (lsp-org-mode-method--shutdown nil)))))

(provide 'lsp-org-mode)
;;; lsp-org-mode.el ends here
