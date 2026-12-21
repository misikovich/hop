# Contributing

Hop is a macOS-only assistant (Apple silicon, macOS 14+). A few rules keep it safe and fast.

## Setup

```bash
uv venv --python 3.12 .venv
uv pip install --python .venv/bin/python -e ".[dev]"
.venv/bin/python -m pytest
```

## The merge gate: `make ci`

Nothing merges unless `make ci` passes:

| Part | Target | What it checks |
| --- | --- | --- |
| Lint | `make ci-lint` | `ruff check`, `ruff format --check` and `mypy` on all Python source files, including functions without annotations |
| Schema | `make ci-schema` | `protocol/freefall-protocol.v1.json` validates and matches Python + Swift |
| Python | `make ci-python` | pytest with line coverage at or above `COV_FLOOR` in `Makefile` |
| Swift | `make ci-swift` | bare-`@State` lint, `swift build`, and `app/scripts/test.sh` |
| Security | `make ci-security` | gitleaks, pip-audit on exact pins & lock, actionlint, zizmor, workflow policy, leak scan, conflict markers |

`make fmt` formats Python and applies safe lint fixes. `make tools` installs pinned CI tools into `.tools/` via `scripts/ci/tools.sh`.

Workflow policy (enforced by `scripts/ci/gate.py workflows`): no `pull_request_target`, every action pinned by full commit SHA, read-only top-level permissions, a timeout on every job, no `continue-on-error`.

## Rules

1. **Tests stay offline.** No network, no real screen injection. Use `providers/fake.py`, `httpx.MockTransport`, and synthetic frames.
2. **Dry-run stays available internally.** Every acting command goes through `SafetyGate` and the client executor.
3. **No vendor SDKs.** Provider adapters use `httpx` directly and follow `providers/base.py`.
4. **No remote telemetry or analytics,** ever. Local JSONL only.
5. **Pin exact versions** in `pyproject.toml`, update `scripts/brain-lock.txt`, and explain why any new dependency is needed.
6. **No secrets in code, tests, fixtures, or git history.**
7. **Swift views use `@ViewState`**, never bare `@State` (`make ci-swift-lint`).

## Adding a provider or decider

- Provider: add `src/freefall/providers/<vendor>.py` with `create(model, config) -> Provider`, register it in `providers/__init__.py`, add defaults in `config.py`, and test with a mocked transport.
- Decider: implement `decide/base.py`'s `Decider` protocol in `decide/<name>.py`, register it in `decide/__init__.py`, and test with a mocked transport.
- Protocol changes: edit `protocol/freefall-protocol.v1.json` first, then update Python and Swift together and run `make test-protocol`.
