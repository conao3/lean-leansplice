.DEFAULT_GOAL := check

.PHONY: build
build:
	lake build --wfail

.PHONY: lint
lint: build
	leankeel --output text source check-source --config leankeel.toml \
		--paths Leansplice.lean Leansplice Main.lean Tests.lean

.PHONY: check
check: lint
	lake build --wfail tests
	.lake/build/bin/tests
	bash scripts/git-differential.sh

.PHONY: audit
audit:
	lake -d audit build --wfail

.PHONY: bench
bench: build
	bash scripts/bench.sh $(if $(BASELINE),--baseline "$(BASELINE)") $(if $(SVG),--svg "$(SVG)")
