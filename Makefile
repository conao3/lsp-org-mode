EMACS ?= emacs
PYTHON ?= python3
LOAD_PATH := -L vendor/lsp-server.el -L .
SOURCES := $(wildcard lsp-org-mode*.el)

.PHONY: build lint test check clean

build:
	$(EMACS) -Q --batch $(LOAD_PATH) --eval '(setq byte-compile-error-on-warn t)' -f batch-byte-compile $(SOURCES)

lint:
	$(EMACS) -Q --batch $(LOAD_PATH) -l test/checkdoc.el $(SOURCES)

test: build
	$(EMACS) -Q --batch $(LOAD_PATH) -l test/lsp-org-mode-tests.el -f ert-run-tests-batch-and-exit
	EMACS="$(EMACS)" $(PYTHON) test/test_stdio.py

check: lint test

clean:
	rm -f $(SOURCES:.el=.elc)
