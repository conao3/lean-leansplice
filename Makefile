.DEFAULT_GOAL := check
AUDIT_SOURCES := Leansplice.lean Main.lean Tests.lean

.PHONY: build
build:
	lake build --wfail

.PHONY: audit
audit: build
	lake build --wfail tests
	@status=0; grep -nE '(^|[^[:alnum:]_])(sorry|admit|sorryAx)($$|[^[:alnum:]_])' $(AUDIT_SOURCES) || status=$$?; test "$$status" -eq 1

.PHONY: check
check: audit
	lake test
	bash scripts/git-differential.sh

.PHONY: bench
bench: build
	bash scripts/bench.sh "$(BASELINE)"
