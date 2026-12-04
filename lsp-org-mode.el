;;; lsp-org-mode.el --- Language server for Org documents  -*- lexical-binding: t; -*-

;; Copyright (C) 2023  Naoya Yamashita

;; Author: Naoya Yamashita <conao3@gmail.com>
;; Version: 0.1.0
;; Package-Requires: ((emacs "26.1"))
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

(require 'json)
(require 'lsp-org-mode-json)
(require 'lsp-org-mode-method)

(defconst lsp-org-mode--request-methods
  '("initialize" "shutdown" "textDocument/willSaveWaitUntil"
    "textDocument/foldingRange" "textDocument/semanticTokens/full"
    "textDocument/completion" "completionItem/resolve"
    "textDocument/codeAction" "codeAction/resolve"))

(defconst lsp-org-mode--notification-methods
  '("initialized" "exit" "$/setTrace" "textDocument/didOpen"
    "textDocument/didChange" "textDocument/didClose"
    "textDocument/willSave" "textDocument/didSave"))

(defun lsp-org-mode--jsonrpc (request)
  "Dispatch REQUEST and return a list of outgoing messages."
  (let* ((id (plist-get request :id))
         (method (plist-get request :method))
         (params (plist-get request :params))
         (request-p (plist-member request :id)))
    (condition-case err
        (cond
         ((not (and (equal (plist-get request :jsonrpc) "2.0")
                    (stringp method)))
          (list '(:jsonrpc "2.0" :id nil
                  :error (:code -32600 :message "Invalid request"))))
         ((and request-p lsp-org-mode-var--shutdown)
          (list (list :jsonrpc "2.0" :id id
                      :error '(:code -32600 :message "Server has shut down"))))
         ((and request-p (member method lsp-org-mode--request-methods))
          (let ((reply (funcall (intern (concat "lsp-org-mode-method--" method))
                                params)))
            (list (append (list :jsonrpc "2.0" :id id) reply))))
         (request-p
          (list (list :jsonrpc "2.0" :id id
                      :error '(:code -32601 :message "Method not found"))))
         ((and (member method lsp-org-mode--notification-methods)
               (or (not lsp-org-mode-var--shutdown) (equal method "exit")))
          (funcall (intern (concat "lsp-org-mode-method--" method)) params)))
      (error
       (if request-p
           (list (list :jsonrpc "2.0" :id id
                       :error (list :code -32603
                                    :message (error-message-string err))))
         (message "lsp-org-mode: %s: %s" method (error-message-string err))
         nil)))))

(defun lsp-org-mode--cli ()
  "Read requests and reply with one JSON array per input line."
  (let ((json-object-type 'plist)
        (json-array-type 'vector)
        (coding-system-for-write 'utf-8-unix)
        input)
    (while (setq input (ignore-errors (read-string "")))
      (let* ((request (condition-case nil
                          (json-read-from-string input)
                        (json-error :parse-error)))
             (messages (if (eq request :parse-error)
                           '((:jsonrpc "2.0" :id nil
                              :error (:code -32700 :message "Parse error")))
                         (lsp-org-mode--jsonrpc (and (listp request) request)))))
        (princ (lsp-org-mode-json-encode (or messages :json-empty-array)))
        (princ "\n")))))

(provide 'lsp-org-mode)
;;; lsp-org-mode.el ends here
