# Hop: one-word entry points. Everything stays inside this folder (.venv, app/build).
PY := .venv/bin/python
CLI := $(PY) -m freefall.cli

.PHONY: app app-wake app-wake-debug app-debug app-stable app-adhoc forget-signing brain-only open brain doctor dmg dmg-check test test-python test-swift clean help

help:
	@echo "make app-wake    build the Mac app with offline wake phrase detection"
	@echo "make app-wake-debug  same, with a faster debug build of the app"
	@echo "make app         Python brain + Hop.app in one go (scripts/install.sh), signed with a"
	@echo "                 stable identity so rebuilds keep macOS permissions (the build says which)"
	@echo "make app-debug   same, with a faster debug build of the app"
	@echo "make app-adhoc   same as make app, ad-hoc signed (permissions drop on each rebuild)"
	@echo "make forget-signing  delete the local signing identity make app created (its own keychain)"
	@echo "make open        open app/build/Hop.app"
	@echo "make doctor      check permissions, keys and models, with fixes in plain words"
	@echo "make brain       run the brain on ws://127.0.0.1:8765 (the app starts one by itself)"
	@echo "make dmg         dist/Hop.dmg with the brain inside (scripts/build_dmg.sh)"
	@echo "make dmg-check   mount it and prove the app runs its bundled brain (scripts/check_dmg.sh)"
	@echo "make test        Python tests and Swift tests"
	@echo "make ci          the merge gate: lint, schema, tests with coverage, Swift, security (what CI runs)"
	@echo "make fmt         format Python (ruff) and apply safe lint fixes"
	@echo "make clean       remove .venv and build output"

app:
	FREEFALL_SIGNING=stable scripts/install.sh

app-wake:
	FREEFALL_WAKE=1 FREEFALL_SIGNING=stable scripts/install.sh

app-wake-debug:
	FREEFALL_WAKE=1 FREEFALL_SIGNING=stable scripts/install.sh --debug

app-debug:
	FREEFALL_SIGNING=stable scripts/install.sh --debug

# The old name: make app is stable now (public #831).
app-stable: app

app-adhoc:
	FREEFALL_SIGNING=adhoc scripts/install.sh

# Removes only what app/scripts/local-identity.sh made. macOS then asks for
# the permissions again after the next build.
forget-signing:
	-security delete-keychain "$(HOME)/Library/Keychains/freefall-signing.keychain-db"
	rm -f "$(HOME)/Library/Application Support/Hop/signing-keychain.pass"
	@echo "Removed the local signing identity. The next make app creates a new one, or use make app-adhoc."

brain-only:
	scripts/install.sh --brain

open:
	open app/build/Hop.app

$(PY):
	scripts/install.sh --brain

brain: $(PY)
	$(CLI) serve

doctor: $(PY)
	$(CLI) doctor

dmg:
	scripts/build_dmg.sh

dmg-check:
	scripts/check_dmg.sh

test: test-python test-swift

test-python: $(PY)
	$(PY) -m pip install --quiet --disable-pip-version-check -e '.[dev]' 2>/dev/null || uv pip install --quiet --python $(PY) -e '.[dev]'
	$(PY) -m pytest -p no:cacheprovider

test-swift:
	app/scripts/test.sh

clean:
	rm -rf .venv app/build app/.build build/dmg dist

.PHONY: venv test-all test-brain test-protocol test-macos

venv:
	@if [ ! -x $(PY) ]; then if command -v uv >/dev/null 2>&1; then uv venv --quiet --python ">=3.11" .venv; else python3 -m venv .venv; fi; fi
	@if command -v uv >/dev/null 2>&1; then uv pip install --quiet --python $(PY) -e '.[dev]'; else $(PY) -m pip install --quiet --disable-pip-version-check -e '.[dev]'; fi

test-all: test-brain test-macos

test-brain: venv
	$(PY) -m pytest -p no:cacheprovider

test-protocol: venv
	$(PY) -m pytest -p no:cacheprovider tests/test_protocol_spec.py
	app/scripts/test.sh --filter ProtocolSpecTests

test-macos:
	app/scripts/test.sh

# ---------------------------------------------------------------- CI gate (CONTRIBUTING.md: The merge gate)
TOOLS_BIN := .tools/bin
TPY := .tools/venv/bin
# Line coverage of the brain on macOS was 81.11% on 15 Dec 2026; the floor
# sits one point under it. Raise it when coverage goes up, never lower it.
COV_FLOOR := 80.11
ifeq ($(shell uname -s),Darwin)
COV_FAIL_UNDER := $(COV_FLOOR)
else
COV_FAIL_UNDER := 0
endif
# Own temp folder: the shared system one is cleaned up by other pytest runs on
# the same machine, which fails tests at setup.
PYTEST_ARGS := -p no:cacheprovider --basetemp .scratch/pytest-tmp
# These scans only use the standard library. Prefer an existing project
# interpreter, or the Python 3.11+ selected by the standalone CI job.
GATE_PY = $(firstword $(wildcard $(PY)) $(wildcard $(TPY)/python) python3)
LEAK_SCAN = $(GATE_PY) scripts/ci/gate.py leaks

.PHONY: ci tools fmt ci-lint ci-style ci-types ci-schema ci-python ci-swift ci-swift-lint ci-security ci-secrets ci-deps ci-workflows ci-leaks ci-conflicts

ci: ci-lint ci-schema ci-python ci-swift ci-security
	@echo "make ci: PASS"

CI_TOOLS := tools-python tools-gitleaks tools-actionlint
.PHONY: $(CI_TOOLS)
tools: $(CI_TOOLS)

$(CI_TOOLS):
	@scripts/ci/tools.sh $(@:tools-%=%)

fmt: tools-python
	$(TPY)/ruff check --fix .
	$(TPY)/ruff format .

# Lint: ruff (rules in pyproject.toml), ruff format; mypy reports only.
ci-lint: ci-style ci-types

ci-style: tools-python venv
	$(TPY)/ruff check .
	$(TPY)/ruff format --check .

ci-types: tools-python venv
	@n=$$($(TPY)/mypy --python-executable $(PY) 2>&1 | grep -c ': error:' || true); \
		echo "mypy (report only, not a gate yet): $$n error(s) in src/"

# The protocol schema is valid JSON Schema and every example in it validates,
# and the brain's frames match it (tests/test_protocol_spec.py).
ci-schema: venv
	@mkdir -p .scratch  # --basetemp's parent: a fresh checkout has no .scratch yet
	$(PY) -m pytest $(PYTEST_ARGS) tests/test_protocol_spec.py

ci-python: venv
	@mkdir -p .scratch/coverage  # also --basetemp's parent (.scratch)
	$(PY) -m coverage run -m pytest $(PYTEST_ARGS)
	@echo "line coverage (%), floor $(COV_FAIL_UNDER):"
	$(PY) -m coverage report --format=total --fail-under=$(COV_FAIL_UNDER)

# A bare @State attribute fails to build with the macOS 27 SDK under Command
# Line Tools (it is a macro there whose plugin ships only with Xcode, #386).
# Views use @ViewState (app/Sources/*/ViewState.swift) instead. Catches
# @State, @SwiftUI.State and @State<...>; comment lines are skipped.
ci-swift-lint:
	@if grep -rnE '@(SwiftUI\.)?State([^A-Za-z0-9_]|$$)' app/Sources app/Tests | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//'; then \
		echo "bare @State found: use @ViewState instead (#386)"; exit 1; fi

ci-swift: ci-swift-lint
	@if [ "$$(uname -s)" = Darwin ]; then \
		swift build --package-path app && app/scripts/test.sh; \
	else echo "swift: macOS only, skipped on $$(uname -s)"; fi

ci-security: ci-secrets ci-deps ci-workflows ci-leaks ci-conflicts

# Secrets anywhere in the git history (.gitleaksignore lists the reviewed false positives).
ci-secrets: tools-gitleaks
	$(TOOLS_BIN)/gitleaks detect --source . --no-banner --redact --exit-code 1

# Known vulnerabilities: every exact Python pin (pyproject.toml, all platforms
# and extras), the DMG's hashed brain lock, the CI tools' lock.
ci-deps: tools-python
	$(TPY)/python scripts/ci/gate.py pins --out .scratch/ci/pins.txt
	$(TPY)/pip-audit --strict --progress-spinner off --no-deps --disable-pip -r .scratch/ci/pins.txt
	@if [ -f scripts/brain-lock.txt ]; then \
		$(TPY)/pip-audit --strict --progress-spinner off --require-hashes --disable-pip -r scripts/brain-lock.txt; fi
	$(TPY)/pip-audit --strict --progress-spinner off --require-hashes --disable-pip -r scripts/ci/requirements-tools.txt

# Workflows: actionlint, zizmor, and our policy (no pull_request_target,
# actions pinned by commit, read-only token by default, a timeout on every
# job, no continue-on-error).
ci-workflows: tools-python tools-actionlint
	@sh scripts/ci/test_tools.sh
	$(TOOLS_BIN)/actionlint
	$(TPY)/zizmor --no-progress --min-severity low .github
	$(TPY)/python scripts/ci/gate.py workflows

ci-leaks:
	$(LEAK_SCAN)

# Merge conflict markers in any tracked text file (stdlib only).
ci-conflicts:
	$(GATE_PY) scripts/ci/gate.py conflicts

