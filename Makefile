.DEFAULT_GOAL := check
AUDIT_SOURCES := Leansplice.lean Main.lean Tests.lean

.PHONY: build
build:
	lake build

.PHONY: audit
audit: build
	@status=0; grep -nE '(^|[^[:alnum:]_])(sorry|admit|sorryAx)($$|[^[:alnum:]_])' $(AUDIT_SOURCES) || status=$$?; test "$$status" -eq 1
	@set -e; for file in $(AUDIT_SOURCES); do \
		lake env lean -DwarningAsError=true "$$file"; \
	done

.PHONY: check
check: audit
	lake test
	bash scripts/git-differential.sh

.PHONY: bench
bench: build
	bash scripts/bench.sh "$(BASELINE)"
