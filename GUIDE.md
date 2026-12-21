# Hop guide

Hop is a macOS menu bar assistant that sees your screen and works in your apps in the background while your pointer stays put.

## Requirements & Build

Requires an Apple silicon Mac, macOS 14+, the Command Line Tools (`xcode-select --install`), and Python 3.12–3.13 or [uv](https://docs.astral.sh/uv/) (Python 3.11+ runs the brain without automatic on-device speech wheels).

```bash
make app-wake       # Hop.app with offline wake-phrase detection
make app            # Hop.app without wake-phrase detection
make app-wake-debug # Faster debug build with wake word
make app-adhoc      # Ad-hoc signature (permissions reset on rebuild)
make open           # Launch app/build/Hop.app
```

`make app` and `make app-wake` sign with a stable local identity so macOS keeps Screen Recording, Accessibility, and Microphone grants across rebuilds. Run `make forget-signing` to remove that local keychain.

## Features

- **Background-only execution:** Hop acts through Accessibility and PID-targeted events (with pointer fallback only where Chromium/Electron apps drop process clicks). Dry runs stay internal for self-test and History replay.
- **Expressive companion & voice:** Seven-state animated cloud under the camera, optional on-device wake word with an 800 ms rolling audio buffer, AirPods HFP protection (prefers built-in mic when listening with the default device), synthesized earcons, and spoken transcript bubbles.
- **Drawing on screen:** Shapes, step badges, labels, note cards, and answer cards rendered in a click-through overlay (toggleable in **Settings > General**; press **Esc** to clear).
- **Saved routines:** Save a completed task in Private mode as a named routine (up to 32) and replay it through the normal safety checks.
- **Browser-targeted links:** Recognizes `localhost:PORT` and `127.0.0.1:PORT`, opens links in the browser you named, and guards against duplicate tabs.
- **Per-app notes & memory:** Manage per-app notes (`hop notes --json ...` or **Settings > Privacy**) sent only for the matching app.
- **Live mode:** Optional always-on voice + screen duplex session via Gemini Live or OpenAI Realtime.
- **Built-in updates:** Optional daily update check against signed manifests (`Settings > About`).

## Configuration

Settings and data live in `~/.config/hop`, `~/.hop`, and `~/Library/Application Support/Hop` (first launch migrates legacy Freefall folders, defaults, and Keychain keys). Any `FREEFALL_*` brain env var also accepts `HOP_*`.

### Searches and turn limits

For a short, explicit request like “Search YouTube for jazz” or “Найди в Google погоду”, Hop opens the named site's search page through the usual safety checks. The browser sends the search terms to that site. Hop skips the planner for these requests. Requests to act on a result or use something on screen still use the planner.

Background tasks start with six planner turns. A successful action that differs from the previous turn and produces a visible change can add one turn, up to ten in total. Extra turns can incur model charges. Set a positive `max_turns` in `~/.config/hop/config.toml` to choose a fixed limit.

### OpenRouter routing

To prioritize lower time-to-first-token (faster routes may cost more), add to `~/.config/hop/config.toml` and restart Hop:

```toml
openrouter_prefer_latency = true

[openrouter_model_routes]
"deepseek/deepseek-v4.1-flash-1214" = []
```

Models returning HTTP 400 `Reasoning is mandatory` are cached for the session to skip cold retries.

## What leaves your computer

- **Screen frames:** Whole screen by default, or one chosen app in Private mode. Password/secure text fields are masked before encoding, and frames are withheld when focused-element security cannot be verified.
- **Model & decision calls:** Sent only to the provider you select (OpenRouter, OpenAI, Anthropic, Gemini, DeepSeek, ChatGPT plan via Codex CLI, or local Ollama/LM Studio/vLLM). On-device speech models (`Parakeet`, `Canary`, `Whisper`) run locally.
- **Keys:** Stored in macOS Keychain and passed to the brain in memory as environment variables—never written to disk or logs.
- **Telemetry:** None. Optional session timing logs stay local under `runs/`.

## Safety & Stopping

- Before sending, deleting, paying, or entering credentials, Hop stops with a countdown (**Now** / **Cancel**). Even with confirmations off, quitting an app or closing a window or tab still asks.
- Press **Esc twice** within 1 s to stop immediately at any time.
- Press **Esc once** to clear on-screen drawings.

## Development & CI

```bash
make ci       # lint, schema, python tests + coverage, swift build + tests, security checks
make fmt      # format Python with ruff
make dmg      # build dist/Hop.dmg with bundled brain
make dmg-check
make doctor   # check Python runtime, brain imports, provider/keys, and data dir
```
