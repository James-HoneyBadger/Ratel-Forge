# Ratel Forge — developer tasks
#
# make lint    structural + shellcheck + desktop-layer guard + Python syntax
# make test    the shell verification suites + Python unit tests
# make check   lint + test (what CI runs)

SHELL := /bin/bash
SHELLCHECK ?= shellcheck
PYTHON ?= python3

SCRIPTS := install.sh lib/*.sh uninstall.sh distros/*/install-*.sh assets/honey-badger-* scripts/check-no-desktop-layer.sh

.PHONY: help lint syntax shellcheck guard py-syntax py-test integration lifecycle resume test check clean

help:
	@printf "%s\n" \
	  "make lint      Structural, shellcheck, and desktop-layer guard" \
	  "make test      Run the shell suites and the Python unit tests" \
	  "make py-test   Run the Python planning-core tests" \
	  "make integration  Run the Python vertical slice in a disposable container" \
	  "make lifecycle  Run install/verify/idempotence/uninstall in a Debian container" \
	  "make resume    Interrupt an install and recover with --resume" \
	  "make check     lint + test" \
	  "make guard     Fail if desktop-environment or login code reappears" \
	  "make clean     Remove Python caches"

syntax:
	@for f in $(SCRIPTS) verify_scripts.sh verify_advanced.sh test_final.sh; do \
	  bash -n "$$f" || { echo "FAIL $$f"; exit 1; }; \
	done
	@echo "OK syntax"

shellcheck:
	@if command -v $(SHELLCHECK) >/dev/null 2>&1; then \
	  $(SHELLCHECK) -x -s bash -e SC2034 $(SCRIPTS) && echo "OK shellcheck"; \
	else echo "-- shellcheck not installed, skipping"; fi

guard:
	@scripts/check-no-desktop-layer.sh

py-syntax:
	@$(PYTHON) -m compileall -q ratelforge tests/python && echo "OK python syntax"

py-test:
	@$(PYTHON) -m unittest discover -s tests/python -t .

integration:
	@scripts/integration-check.sh

lifecycle:
	@scripts/lifecycle-check.sh

resume:
	@scripts/resume-check.sh

test: py-test
	@bash verify_scripts.sh
	@bash verify_advanced.sh
	@bash test_final.sh

lint: syntax shellcheck guard py-syntax

check: lint test

clean:
	@find . -name "__pycache__" -type d -prune -exec rm -rf {} + 2>/dev/null || true
	@echo "OK clean"
