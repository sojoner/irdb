# Thin wrapper around chainsaw + the capture pipeline.
# Run targets from .demo/e2e/ (i.e. `cd .demo/e2e && make e2e`).

CHAINSAW ?= chainsaw
ARTIFACTS = artifacts
REPO_ROOT := $(shell git rev-parse --show-toplevel)

.PHONY: help
help:
	@echo "IRDB e2e targets:"
	@echo "  make check         - verify chainsaw, freeze, chrome present"
	@echo "  make e2e           - run the full chainsaw test (produces PNGs)"
	@echo "  make gallery       - regenerate gallery.md / gallery.html only"
	@echo "  make clean         - wipe artifacts/"
	@echo "  make open          - open the gallery in browser"
	@echo "  make install-deps  - brew install chainsaw + freeze"

.PHONY: check
check:
	@command -v $(CHAINSAW) >/dev/null || { echo "✗ chainsaw not installed (make install-deps)"; exit 1; }
	@command -v freeze      >/dev/null || echo "! freeze not installed — capture will fall back to ImageMagick"
	@test -x "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
		|| command -v google-chrome >/dev/null \
		|| command -v chromium      >/dev/null \
		|| echo "! Chrome/Chromium not found — Grafana screenshots will be skipped"
	@$(CHAINSAW) version
	@echo "✓ tools OK"

.PHONY: install-deps
install-deps:
	brew install kyverno/chainsaw/chainsaw
	brew install charmbracelet/tap/freeze

.PHONY: e2e
e2e: check
	@mkdir -p $(ARTIFACTS)
	$(CHAINSAW) test \
		--config chainsaw.yaml \
		--report-format=JSON \
		--report-path=$(ARTIFACTS)/chainsaw-report.json \
		tests/

.PHONY: gallery
gallery:
	bash scripts/render_gallery.sh

.PHONY: open
open: gallery
	@open $(ARTIFACTS)/gallery.html 2>/dev/null || xdg-open $(ARTIFACTS)/gallery.html

.PHONY: clean
clean:
	rm -rf $(ARTIFACTS)/*.png $(ARTIFACTS)/*.txt $(ARTIFACTS)/gallery.* $(ARTIFACTS)/chainsaw-report.json
