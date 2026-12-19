DDSKK_DIR ?= $(firstword $(dir $(wildcard ../ddskk/skk-autoloads.el $(HOME)/.emacs.d/elpaca/builds/ddskk/ddskk-autoloads.el)))
CCC_DIR ?= $(dir $(wildcard $(DDSKK_DIR)/../ccc/ccc-autoloads.el))
EMACS ?= emacs
BATCH = $(EMACS) -Q --batch -L . $(if $(DDSKK_DIR),-L $(DDSKK_DIR)) \
  $(if $(CCC_DIR),-L $(CCC_DIR) -l ccc-autoloads) \
  --eval "(setq warning-suppress-log-types '((files missing-lexbind-cookie)))" \
  --eval "(unless (require 'skk-autoloads nil t) (load \"ddskk-autoloads\" t t))"

.PHONY: test
test:
	$(BATCH) --eval '(setq byte-compile-error-on-warn t)' -f batch-byte-compile skk-dcomp-ext.el
	$(BATCH) --eval '(checkdoc-file "skk-dcomp-ext.el")'
	$(BATCH) -l tests/skk-dcomp-ext-test.el -f ert-run-tests-batch-and-exit
	python3 -m unittest discover -s tests -p 'test_eval*.py'
