;;; lsp-org-mode-var.el --- Lsp server for org-mode document  -*- lexical-binding: t; -*-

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

(defvar lsp-org-mode-var--buffers (make-hash-table :test #'equal)
  "Open Org document buffers keyed by their LSP URI.")

(defvar lsp-org-mode-var--hierarchical-symbols nil
  "Whether the client accepts hierarchical document symbols.")

(provide 'lsp-org-mode-var)
;;; lsp-org-mode-var.el ends here
