EMACS ?= emacs
PYTHON ?= python3
SOURCES := $(wildcard lsp-org-mode*.el)

.PHONY: build lint test check clean

build:
	$(EMACS) -Q --batch -L . --eval '(setq byte-compile-error-on-warn t)' -f batch-byte-compile $(SOURCES)

lint:
	$(EMACS) -Q --batch -L . -l test/checkdoc.el $(SOURCES)

test: build
	$(EMACS) -Q --batch -L . -l test/lsp-org-mode-tests.el -f ert-run-tests-batch-and-exit
	EMACS="$(EMACS)" $(PYTHON) test/test_stdio.py

check: lint test

clean:
	rm -f $(SOURCES:.el=.elc)
