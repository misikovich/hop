# Hop guide

## Build this fork on macOS

Use an Apple silicon Mac with macOS 14 or later, the Command Line Tools (`xcode-select --install`), and Python 3.12–3.13 or [uv](https://docs.astral.sh/uv/) (Python 3.11+ runs the brain, while 3.12–3.13 automatically includes on-device `local-stt` speech wheels). From the root of this checkout, run:

```bash
make app-wake
make open
```

Use `make app-wake-debug` for a faster debug build with wake word, `make app` to build without the wake detector, or `make app-adhoc` for an ad-hoc signature. `make app`, `make app-wake`, and `make app-wake-debug` sign with a stable local identity so macOS keeps your permissions across rebuilds. See [Fork features](#fork-features), [Voice activation](#voice-activation-on-mac) for microphone behavior, and [What leaves your computer](#what-leaves-your-computer) for provider access.

## Fork features

Changes in this fork beyond upstream Freefall:

- **Renamed to Hop.** The app is Hop.app (bundle id `ai.hop.app`), the command is `hop` (`freefall` still works), and settings live in `~/.config/hop`, `~/.hop` and `~/Library/Application Support/Hop`. On first launch the old Freefall folders, settings and Keychain keys move over automatically, with links left at the old paths. Any `FREEFALL_*` brain setting can also be given as `HOP_*`. macOS treats Hop as a new app, so grant Screen Recording, Accessibility and Microphone again once. Source folders and module names stay `freefall` so upstream changes still merge.
- **Expressive Hop companion.** The floating companion renders as Hop across all seven states (Idle, Listening, Thinking, Working, Paused, Error, Done), paired with a reactive Hop button in the menu bar popover.
- **Zero-clip on-device wake word, AirPods HFP protection & earcons.** A rolling 800 ms buffer preserves the start of your request after the wake phrase. During always-on listening with the default microphone selected, Hop prefers the built-in mic over Bluetooth inputs so AirPods stay out of mono HFP mode, retries after audio route changes (up to three times with 0.8 s backoff), and plays subtle synthesized earcons on wake, submit, and error (toggleable in **Settings > Voice**).
- **Spoken transcript bubbles.** Finalized speech transcripts appear in the bubble next to Hop right before planning (with post-release interim updates when using `openai:gpt-live-transcribe`), visually distinguishing in-progress text from the finalized request.
- **Browser-targeted link opening & duplicate-tab guard.** `open` recognizes `localhost:PORT` and `127.0.0.1:PORT` as `http://` links, keeps common code/config extensions (such as `.py`, `.json`, `.swift`) as local names instead of bare domains, and resolves canonical/symlinked bundle paths (including Safari under `/System/Cryptexes`). Opening a browser right before a link targets that browser cleanly, and URL normalization (scheme, host, default port, and `www.`) guards against duplicate tabs alongside safer text insertion that avoids duplicate paste/key copies.
- **Saved Routines & semantic routing.** Session routines (up to 32 named entries) can match natural phrasing through the configured decider (`routine_router`) and replay through the normal safety gate. Instant-command routing (`instant_router`) filters browser- and click-specific choices to match the current app and pointer state and evaluates confidence against the chosen action.
- **Batched Accessibility & Background mode fixes.** Accessibility reads batch multiple attributes in one IPC call (`AXUIElementCopyMultipleAttributeValues`) with tight traversal timeouts. Background mode checks floating/popover/sheet/menu window layers, takes non-blocking target PID snapshots, verifies `ax-focus`, tolerates trailing newlines on AX text replacement, and falls back to `pid`-targeted `Cmd+A` when Electron, Slack, or Chromium omnibox fields reject `AXSelectedTextRange` writes.
- **OpenRouter low-latency & cached reasoning routing.** To prioritize time to first token, add `openrouter_prefer_latency = true` at the top of `~/.config/hop/config.toml` and restart Hop (faster routes may cost more). When `openrouter_provider` is unset, Hop sends `sort: "latency"`; an explicit `openrouter_provider` order list takes precedence over sorting, and `[openrouter_model_routes]` lets you override individual models. Models whose OpenRouter endpoint explicitly returns HTTP 400 `Reasoning is mandatory` are cached for the session so follow-up requests skip the cold retry.

```toml
openrouter_prefer_latency = true

[openrouter_model_routes]
"deepseek/deepseek-v4.1-flash-1214" = []
```

## Upstream releases (without Hop)

> **Fork note:** The release DMG, one-line `curl` installer, upstream `git clone`, and AI-agent commands below install **upstream [`walidboulanouar/freefall`](https://github.com/walidboulanouar/freefall)**, which does **not** include Hop or the other features in this fork. To use this fork, follow [Build this fork on macOS](#build-this-fork-on-macos) above.

Version 0.3.0 (17 Dec 2026) ships upstream for Mac, Windows and Linux. Mac: macOS 14 or later on Apple silicon; Intel Macs are not supported ([see below](#intel-mac)). Windows and Linux are in preview: a Windows MSI (not signed yet) and a Linux AppImage are on the [upstream releases page](https://github.com/walidboulanouar/freefall/releases/latest).

<p>
  <a href="https://github.com/walidboulanouar/freefall/releases/latest/download/Hop-macOS.dmg"><img src="https://img.shields.io/badge/Download-Hop%20for%20macOS-black?style=for-the-badge&logo=apple" alt="Download Hop for macOS (DMG)"></a>
</p>

One line in Terminal (checks the SHA-256 before it installs anything, no sudo):

```bash
curl -fsSL https://walidboulanouar.github.io/freefall/install.sh | sh
```

Homebrew is not published yet. Use the one-line installer or the DMG above.

From source (needs the Command Line Tools, `xcode-select --install`, no Xcode, and Python 3.11+ or [uv](https://docs.astral.sh/uv/)):

```bash
git clone https://github.com/walidboulanouar/freefall && cd freefall
make app                      # Python brain in .venv + Hop.app, one command
open app/build/Hop.app
```

**First open of the DMG.** Hop is not signed with an Apple Developer ID yet, so macOS blocks the first open:

1. Drag Hop to Applications and open it once. macOS says it cannot check it.
2. Open System Settings > Privacy & Security and click **Open Anyway** (on macOS 14 you can instead right-click the app and choose **Open**).

Once is enough. The one-line installer skips this step: it checks the download against the release's `SHA256SUMS` first and only then clears the quarantine flag on Hop.app.

The app starts its own brain. Before you pick anything, **See it work first** on the first page runs "scroll down" as a dry run: no model, no key, no permission; nothing is captured and nothing leaves your Mac. Onboarding then asks for three permissions, lets you pick a model and paste its key (saved in your login Keychain), tells you plainly what it will send and to whom (see [What leaves your computer](#what-leaves-your-computer)), then runs a **dry run**: Hop plans steps on your real screen and shows where it would act, and clicks nothing. No key yet? Pick **Demo**, a scripted model that needs no key and no network.

### Install upstream with an AI agent

> **Upstream only:** These commands install `walidboulanouar/freefall` (without Hop). For this fork, ask the agent to run `make app-wake` inside this checkout instead.

You can ask an AI coding agent to install Hop. The agent can download and build it; only you can grant macOS permissions, and they must go to **Hop**, not to the agent's terminal or editor. A permission granted to Terminal, iTerm, Ghostty, Cursor or VS Code does nothing for Hop.app.

Steps for the agent:

```bash
curl -fsSL https://walidboulanouar.github.io/freefall/install.sh | sh      # checks the SHA-256, installs Hop.app, opens it
# or, from source:
git clone https://github.com/walidboulanouar/freefall && cd freefall && make app && open app/build/Hop.app
```

Steps for you, in the Hop window that opens:

1. Pick a model and paste its key, or pick **Demo** (no key) or **Local** (Ollama on this Mac).
2. Read what is sent and to whom, and accept.
3. Turn on **Hop** under System Settings > Privacy & Security > Screen & System Audio Recording, then Accessibility (on macOS 27.3 and later this page is called System & App Protection Override), then Microphone. After Screen Recording, choose **Quit & Reopen**.
4. Hold the talk shortcut (⌃Space by default) and speak, or click the menu bar icon and type.

Then the agent checks what Hop.app itself is missing:

```bash
cat ~/Library/Application\ Support/Hop/readiness.json   # an empty problems list when ready
make doctor                                                  # source checkout only
```

The app writes `readiness.json` when it opens and on every request (permissions, whether the model key is saved, the talk shortcut; never a key or your text). In `make doctor`, the section **Hop.app's own permissions** is the one that counts; the permissions at the top belong to the terminal and matter only for `hop run` there. If a request does nothing, the answer card names the missing permission and where to turn it on.

**Linux x86_64 preview.** The one-line installer puts the AppImage in `~/.local/bin/freefall`. Running it without arguments checks the connection and exits. For a downloaded AppImage, run `chmod +x Freefall-linux-x86_64.AppImage` and replace `freefall` below with `./Freefall-linux-x86_64.AppImage`.

To try the offline demo with a simulated screen, use two terminals. Start with no other Hop brain running.

1. Run `freefall brain --provider fake:demo --decider local` in the first terminal. Wait for `brain listening` and check that it says `provider=fake:demo`.
2. Run `freefall client --fake --mode dry-run --text hi` in the second. Look for `ok=true` and a dry-run message. The `--fake` flag simulates the desktop. The first command selects the offline model.
3. Press Ctrl+C in the first terminal to stop the brain.

**Python CLI.** With the Python CLI installed, run `hop run --provider fake:demo --decider local --text hi`. If the demo's usual click falls outside the screenshot, it uses the center instead.

Terminal only, no app:

```bash
make demo                     # scripted dry run, no key needed
make doctor                   # what is missing, and how to fix it, in plain words
```

To test provider access, run `hop doctor --ping`. This sends a short text request to each
supported provider with a key and may incur charges. It uses your configured model for a matching
text provider and defaults for the others. To test just one model, use
`hop doctor --ping --ping-spec gemini:YOUR_MODEL_ID`. A ping that returns no text within
20 tokens is inconclusive about model access and appears as a failed check.

## How it works

<p align="center">
  <img src="assets/freefall-feature-how-it-works.png" alt="How Hop works: the screen stream and voice feed a planner model that writes one command per line, a fast decision model answers quick questions, each line passes a safety gate and goes to the executor on your Mac, and fresh frames flow back. Esc twice stops everything; touching the mouse or keyboard pauses it.">
</p>

```mermaid
flowchart LR
    S[Screen stream<br/>change-gated, timestamped] --> P
    V[Voice<br/>partial transcripts] --> D
    D{Decision model<br/>for me? done? risky?} --> P
    P[Planner model<br/>one command per line] -->|each line as it is written| G
    D --> G
    G[Safety gate<br/>rules, risk, confirmation] --> E[Executor<br/>mouse and keyboard]
    E --> M[Your Mac]
    M -->|fresh frames| S
    U[You: Esc twice,<br/>mouse or keyboard] -.->|stop or pause| E
```

## Features

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/freefall-readme-hero-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="assets/freefall-readme-hero-light.png">
    <img src="assets/freefall-readme-hero-light.png" alt="Talk, it clicks. A spoken request, &quot;Find Jev in Directory&quot;, and the Hop cursor moving to the search field of a contacts app on a Mac.">
  </picture>
</p>

- **Native macOS app.** A menu-bar app with push to talk (hold the talk shortcut, ⌃Space by default), an on-screen companion that shows where it is about to act, and four input modes: Dry-run, Background (works inside another app while your pointer stays put), Drive, and Guide (explains, points and draws, never acts). See [The macOS app](#the-macos-app).
- **Spoken replies, off by default.** Answers are written on screen. Turn on Speak replies (Settings > Voice) and every reply is spoken as it arrives, on your Mac with no key and no network. An OpenAI voice is optional. The talk shortcut (⌃Space by default) or Esc stops it at once.
- **Any model.** One `vendor:model` string picks the planner: OpenAI, Anthropic, Gemini, OpenRouter, Ollama, LM Studio, vLLM or any OpenAI-compatible server. Or your ChatGPT plan, with no API key, through the Codex CLI you already signed in with. No vendor SDKs; every adapter is a thin HTTP client.
- **The best model by default.** On first launch Hop picks the best working model from the public benchmark ([BENCHMARKS.md](BENCHMARKS.md)), one that passed every safety check, and keeps that pick. A model you choose always wins.
- **Sign in with ChatGPT (Mac).** One click runs the Codex sign-in and switches to your ChatGPT plan, with the usual disclosure first.
- **Full-duplex Live voice (opt-in).** Google's gemini-live-duplex-1 listens while it talks: talk over it and its voice and running actions stop; say "stop" and the work stops. See [Live mode](#live-mode-preview).
- **Consent before the first frame on Windows and Linux.** The client names every hosted service that gets your screen and sends nothing until you agree.
- **Continuous screen.** ScreenCaptureKit capture that only sends changed frames, downscaled and timestamped. Retina and multi-display aware. Hide any app from capture with `--exclude-app <bundle id>`.
- **Voice in.** Live microphone or a WAV file. Partial transcripts are checked while you speak, and the agent starts as soon as the request is complete.
- **Voice that stays on your Mac.** `--stt whisper-local` (Settings > Voice > "Voice stays on this Mac") turns speech into text on a local Whisper server on 127.0.0.1; other hosts, redirects and proxies are refused. See [Voice that stays on your Mac](#voice-that-stays-on-your-mac).
- **Speak your language.** `--stt-language es` (or fr, de, pt-BR, ar, hi, zh, ja, ko, ru ...) goes to speech-to-text and tells the planner how to read you; commands stay English.
- **Instant commands, no model.** "Scroll down", "next tab", "zoom in", "press cmd+t", "click", "type hello", "open Safari", and "again" or "a little more" after a scroll run in about a millisecond with no model call and no key, through the same safety gate and mode as everything else. Anything else goes to the model. See [Command grammar](#command-grammar).
- **Commands run as they stream.** The planner writes one command per line (`click`, `type`, `press`, `drag`, `scroll`, ...) and each line runs the moment it is complete.
- **Fast decision model.** Bounded questions (is this speech for me, is the step done, is this action risky, is the plan stale) go to a typed decision backend: OpenAI Decisions, structured output from any provider, TypeSafe, or an offline heuristic.
- **Realtime and computer-use models.** OpenAI Realtime, Gemini Live and Gemini Computer Use are supported providers.
- **Live mode (preview).** An always-on voice and screen session: one realtime model hears you, watches the screen and acts through tools while you talk. See [Live mode](#live-mode-preview).
- **Six clocks.** Every action logs observation, transport, inference, dispatch, app response and feedback time to local JSONL. `freefall replay` prints the table; `hop bench` measures capture and provider latency.
- **MCP server.** `hop mcp` lets other agents (Claude Code, Codex, Cursor) watch the screen, start tasks and send commands through the same safety gate. See [Use it from other agents](#use-it-from-other-agents-mcp).
- **Brain server.** `hop serve` runs the planner, decision model, safety gate and task list behind a local WebSocket. The macOS app streams frames and audio to it.
- **Out of your way.** The app acts in Background mode by default and asks only before sending, deleting, paying or entering a password. Esc twice stops everything. The command line stays dry-run unless you pass `--live`. See [Safety](#safety).

## Command line

`make app` (or `make brain-only` to skip the app) puts the `freefall` command in `.venv`. To install by hand instead:

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -e ".[dev]"            # add ,voice for the microphone: ".[dev,voice]"
```

For the command line only, grant Screen Recording, Accessibility and Input Monitoring to the terminal you run it from (the Mac app needs them on Hop itself), then check your setup. `doctor` shows the terminal's permissions and Hop.app's own, which API keys it can see (names only, never values), the selected model and whether its key is available (here, and in the app), and which models answer, then lists what to fix in plain words, with the exact System Settings page to open:

```bash
hop doctor
```

Dry run on your real screen. It prints the commands and the OS events they would cause, and injects nothing:

```bash
export OPENROUTER_API_KEY=...       # and OPENAI_API_KEY for the decision model
hop run --dry-run --text "search for Jev in the browser" \
  --provider openrouter:anthropic/claude-haiku-5.5 --decider openai:gpt-6-luna
```

When the dry run looks right, go live. Hop asks you to confirm first. Press **Esc twice** within one second to stop everything; touching the mouse or keyboard pauses the agent.

```bash
hop run --live --text "search for Jev in the browser" \
  --provider openrouter:anthropic/claude-haiku-5.5 --decider openai:gpt-6-luna
```

Talk instead of typing:

```bash
hop run --voice --provider gemini:gemini-3.1-flash-lite           # microphone
hop run --voice-file hello.wav --provider gemini:gemini-3.1-flash-lite
hop run --voice-file hola.wav --stt whisper-local --stt-language es   # voice stays on this Mac (below)
freefall replay runs/                                                  # timing table of the last run
```

### Voice activation on Mac

Build the optional version from the repository root. The first build downloads a pinned [sherpa-onnx keyword spotter](https://k2-fsa.github.io/sherpa/onnx/kws/index.html) and a small [Zipformer model](https://k2-fsa.github.io/sherpa/onnx/kws/pretrained_models/index.html). The regular build leaves these out.

```bash
make app-wake
open app/build/Hop.app
```

1. Turn on **Voice activation** in the menu bar popover and allow microphone access. A small accent dot on the Hop menu bar icon means Hop is listening locally. Voice activation is off by default. You can change the phrase in **Settings > Voice** while activation is off.
2. Say **“Hop, open Safari”** and pause. Hop stays below the built-in camera throughout the request, even with the menu closed. A separate marker shows action targets. On an external display setup with the laptop closed, Hop appears at the top center of the main display. About 640 ms of silence ends the request. Saying “Hop” alone times out after about three seconds. A request still going at 30 seconds is cancelled.
3. To change the phrase, turn detection off, enter one to four English words, then turn it back on. A longer phrase such as **“Hey Hop”** can reduce accidental activations. Anyone nearby or audio playing on the Mac can trigger it. The phrase does not identify the speaker.

While Hop is running and connected, the detector keeps the microphone open, so macOS shows its microphone indicator. Quiet audio skips model inference, but keeping the microphone open still uses power. When no specific microphone is pinned, always-on detection prefers the built-in mic over Bluetooth so AirPods are not forced into mono HFP mode, and it retries automatically after audio route changes. Subtle synthesized earcons confirm wake, submit, and error cues and can be turned off in **Settings > Voice**. Detection runs on the Mac. A rolling 800 ms audio buffer helps keep the first word of your request and can include the end of the wake phrase. Once speech follows a match, Hop sends the request through the same speech-to-text service as push to talk. Choose a local speech model in **Settings > Voice** to keep request audio on this Mac. Your usual screen and text sharing settings still apply.

Push to talk and Live take over the microphone while in use. Locking the Mac or putting it to sleep pauses detection. After pressing Stop, use the talk shortcut to resume. You can turn detection off from the menu bar. To start Hop when you sign in, enable **Open Hop at login** in Settings.

### Voice that stays on your Mac

`--stt whisper-local` (in the app: Settings > Voice > "Voice stays on this Mac") turns speech into text on a Whisper server on this Mac. Hop sends the audio only to a literal loopback address (127.0.0.1 or ::1), never follows a redirect, ignores proxy settings for this call and sends no key. Live mode is refused while it is on, because Live streams the microphone to its model. The text of your request still goes to the model you picked. No model is bundled; install the server once (tested with whisper.cpp v1.9.5, commit `d1be6fde11ac6e0407606b4e42fe72d34add8037`):

```bash
git clone --depth 1 --branch v1.9.5 https://github.com/ggml-org/whisper.cpp
cmake -S whisper.cpp -B whisper.cpp/build -DCMAKE_BUILD_TYPE=Release -DWHISPER_BUILD_SERVER=ON -DWHISPER_SDL2=OFF -DWHISPER_CURL=OFF
cmake --build whisper.cpp/build -j 8 --target whisper-server
curl -L --fail -o whisper.cpp/models/ggml-base.bin \
  https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-base.bin
shasum -a 256 whisper.cpp/models/ggml-base.bin   # 60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe
whisper.cpp/build/bin/whisper-server --host 127.0.0.1 --port 8178 \
  --inference-path /v1/audio/transcriptions -l auto -m whisper.cpp/models/ggml-base.bin
hop doctor --stt whisper-local --stt-language es   # does the local server answer?
```

Use a multilingual model (not `.en`) for other languages, and `-l auto` (the server's own default is English). Another port: `FREEFALL_WHISPER_LOCAL_BASE_URL=http://127.0.0.1:PORT/v1`. `--stt-language` takes an ISO 639-1 code (`es`, `fr`, `de`, `pt-BR`, `ar`, `hi`, `zh`, `ja`, `ko`, `ru` ...).

Per-app notes are instructions the model follows in one app only. They are sent with a request only while that app is the target app or in front, never for other apps, and they never turn confirmations off. Up to 10 apps, 5 notes each; stored in `~/.hop/app-notes.json`. In the app: Settings > Privacy > Notes for one app, which lists the apps that are running under the names your Mac gives them (so on a French Mac, Mail is Courrier). Set `app_notes = false` in the config to never send them:

```bash
freefall notes add Mail "Sign emails with 'Best, Sam'"
freefall notes                                                         # list them
freefall notes remove Mail                                             # or: freefall notes clear
```

## Live mode (preview)

Live mode keeps one realtime multimodal model connected: it hears you continuously, sees the screen as it changes (about one frame per second while you talk, fewer when idle) and acts through tool calls while you are still speaking. It is separate from the `--live` flag, which only turns off dry-run.

- **Tools.** `act` runs command lines, `find` resolves a described target from the target app's accessibility tree first and falls back to a grounding model, `check` asks the decision model whether something is done, `say` shows text in the speech bubble, and `task` hands longer multi-step work to the regular planner.
- **Same safety.** Every action goes through the same gate as the rest of Hop: confirmation for sends, deletes, payments and credentials, the Dry-run, Background and Drive modes, and Esc twice. Raw coordinates are only accepted near something `find` returned.
- **Privacy.** Live streams your voice and the whole screen to the Live model while it is on. In Private mode only the app you pick is captured and read: accessibility lookups read that app only and anything outside its windows is masked out of the frames. Password field values are never read in either mode.
- **Providers.** `live_provider` in `freefall.toml`: `gemini-live:<model>` (default) or `openai-realtime:<model>`. `qwen:<model>` (Qwen Omni realtime) is experimental and untested: the CLI can use it, the app never offers it. `fake:fixture` runs offline for tests.

Turn it on with **Live** in the app's popover, or headless with `app/build/freefall-client connect --target-app FixtureApp --mode background --live`. The headless client sends no microphone audio: Live sees the screen but does not hear you, so it is for tests and benchmarks, and its optional overlay never shows Listening. To talk to Live, use the app. `hop bench live` compares Live mode with the planner loop on `FixtureApp`. It reports the runs, success rate, and median and p95 latencies. For the first action it also splits the time into capture to model response, model response to input posted, and posted to result back. Add `--clients headless,overlay` to run the same requests with the companion overlay the app shows. Every run, failures included, goes to `results.json`.

Live mode is a preview. Results with real models are still being measured, and the OpenAI Realtime backend has not been run against the live API yet.

## The macOS app

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/hop-popover-dark.png">
    <img src="assets/hop-popover-light.png" width="230" alt="Hop's menu bar popover with a request to find train tickets in Mail and Voice activation on">
  </picture>
  <img src="assets/task-history.png" width="560" alt="Task history showing the steps and six-clock timings for Find my train tickets in Mail">
</p>

Hop for Mac is a menu-bar app in `app/` (Swift, macOS 14 or later). It captures the screen, streams it with your voice to the Hop brain, and runs the brain's commands. Build it with the Command Line Tools; Xcode is not needed.

```bash
make app-wake                        # .venv brain + Hop.app with wake word, stable signed
make app-wake-debug                  # same with a faster debug build
make app                             # without wake word, stable signed
make app-debug                       # without wake word, faster debug build
make app-adhoc                       # ad-hoc signed (drops permissions on each rebuild)
```

`make app`, `make app-wake`, and their debug variants sign with a stable identity by default (`make app-stable` is an alias for `make app`): on first run, `app/scripts/local-identity.sh` creates a self-signed identity in its own keychain (or reuses your single Apple Development identity if you already have one without a local keychain) and signs every later build with it, so the Screen Recording, Accessibility, Input Monitoring and Microphone permissions you grant once survive rebuilds. The identity stays on your Mac and is not a Developer ID. By contrast, `make app-adhoc` creates a new ad-hoc signature on every build, so macOS quietly stops honoring old permissions until you grant them again. Switching an existing install from ad-hoc to a stable build needs one last round of granting.

When nothing answers at the brain URL (`ws://127.0.0.1:8765/v1/session` by default), the app starts the brain from this folder's `.venv` (or with `uv run`) using the model you picked, and stops it when you quit. The key you paste in onboarding or Settings is stored in your login Keychain and handed only to that brain process, as its environment: never over the network, never to files or logs. Saving a key or picking another model restarts that brain, so a pasted key works right away. If something is missing, the popover says what to run. The brain's log is `~/Library/Logs/Hop/brain.log`.

To run the brain yourself (another port, a remote machine, your own keys from the environment), start it first and the app uses it as is, or turn off "Start the brain automatically" in Settings. Keys saved in the app are not sent to a brain you started; export them before `hop serve`:

```bash
hop serve --provider openrouter:anthropic/claude-haiku-5.5 --decider openai:gpt-6-luna
```

**Talk: hold ⌃Space** (Control and Space) from any app, and let go when you are done. The default is ⌃⇧Space (Control+Shift+Space) on a Mac with more than one keyboard layout, because macOS switches the input source on ⌃Space there. Or type in the popover. The shortcut is shown on the last onboarding screen, under the popover's ask field and in Settings > Shortcuts. Before you have a model key, try an instant command such as "scroll down" from the onboarding dry run.

If Hop mishears you while a request is running, choose **Stop & edit** under **Now** in the menu-bar popover. This stops the task and copies your request into the empty text field. Correct the words and press Return when you're ready to run it again. If you're already typing a draft, use **Stop** to keep your draft.

If short push-to-talk clips are transcribed in the wrong language, add an ISO 639-1 language code (such as `fr` for French or `zh` for Chinese) at the top level of the brain's `~/.config/hop/config.toml`:

```toml
stt_language = "fr"
```

Restart the brain for the change to take effect (quit and reopen the app if it starts the brain for you). For a brain you start yourself, you can also set `FREEFALL_STT_LANGUAGE=fr`. The code goes to speech-to-text (OpenAI, Groq, a compatible server, whisper-local or Gemini) and tells the planner how to read you; Live mode detects the language itself. Leave it unset or empty to keep automatic language detection.

The on-device Canary model uses this setting for English (`en`), French (`fr`), German (`de`) and Spanish (`es`). With `auto` or another language, Canary keeps its usual language preference. On-device Parakeet, Whisper and GigaAM detect the language automatically.

**Permissions.** Onboarding walks you through each one and opens the right System Settings page.

| Permission | Why |
|---|---|
| Screen Recording | frames for the model |
| Accessibility | pressing buttons, focusing fields and inserting text; posting input; noticing when you touch the mouse or keyboard |
| Microphone | While you hold the talk shortcut (⌃Space by default), while Live is on, or while optional voice activation is listening |
| Input Monitoring | only if macOS refuses the listen-only input tap without it |

If screen capture cannot start, the overlay says why. Check Screen Recording for Hop under System Settings > Privacy & Security; after granting it, quit and reopen Hop, since macOS applies the permission only to a new launch. In Private mode, select an app and keep its window visible on the current desktop, then reconnect. Private mode never falls back to sharing your whole display.

**Four modes.** Pick one in the popover.

| Mode | What it does | Your pointer | When you touch the mouse or keyboard |
|---|---|---|---|
| Dry-run | Plans the input and shows the companion at the target. Posts nothing. | untouched | the current command stops |
| Background (app default) | Acts in the app it is working on through Accessibility (press, focus, insert text), else sends input to that app only. Another app can stay in front. | never moves | nothing: keep working in other apps |
| Drive | Uses the real mouse and keyboard, like a person. Needs "Allow Drive mode" in Settings. | moves | you take over: the command stops and held keys and buttons are released |
| Guide | Answers "how do I...?" out loud, then flies the companion to the right spot with a label and can circle, highlight or draw an arrow. Never clicks or types: the app refuses every acting command in this mode. | never moves | nothing: you are meant to follow along |

In Drive and Dry-run, moving the mouse or typing can interrupt a request while the model is still planning. Use the confirmation prompt normally when Hop asks for approval.

In every mode, **Esc twice** within one second stops everything. Actions that need your confirmation show a countdown pill with Cancel and Now:

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/hop-asks-dark.png">
    <img src="assets/hop-asks-light.png" width="600" alt="Hop stops before sending a reply in Mail: its pill reads Send the reply to Sam, with a 30-second countdown, Cancel and Now.">
  </picture>
</p>

The companion shows what Hop is doing at a glance:

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/hop-states-dark.png">
    <img src="assets/hop-states-light.png" alt="Hop, the cloud companion, in seven states: Idle waits offscreen, Listening moves with your voice, Thinking works out a plan, Working flies and leaves a trail, Paused waits for you, Error says what is wrong, Done has landed and verified.">
  </picture>
</p>

In Background mode, Hop checks that Cmd+A selected the entire text field before replacing its contents.

Chromium browsers (Chrome, Helium, Arc, Brave, Edge) and Electron apps ignore clicks sent to them in the background. Hop presses their buttons through Accessibility when it can. Otherwise, when that app is in front and nothing covers the spot, it clicks with the real pointer and moves the pointer straight back. If the app is behind another window, the click is refused with a clear reason instead of silently doing nothing.

Background mode is tested end to end against `FixtureApp`, a small test app in the package: Hop typed into its search field and pressed Search, the result label read back "Results for Jev" through Accessibility, and the frontmost app stayed the same.

For scripts and CI there is a headless client with the same stack and no UI:

```bash
app/build/freefall-client doctor           # permissions, displays, keyboard layout
app/build/freefall-client connect --brain ws://127.0.0.1:8765 --mode background --target-app FixtureApp
```

Swift tests run offline (no capture, no microphone, no posted input; one test starts the brain from `.venv` on a free local port when it exists):

```bash
cd app && ./scripts/test.sh                # use this rather than plain `swift test` with only the Command Line Tools
```

To include the real wake model, run these commands from the repository root. The preparation step downloads the verified artifacts if needed. For an optional offline replay, set `FREEFALL_WAKE_PCM` to the absolute path of a raw 24 kHz mono PCM16 little-endian clip with one “Hop”, a request and at least a second of trailing silence.

```bash
app/scripts/prepare-wake.sh
FREEFALL_WAKE=1 app/scripts/test.sh --filter '[Ww]ake'
```

## Use it from other agents (MCP)

`hop mcp` serves MCP over stdio. For HTTP, set `FREEFALL_MCP_TOKEN` to a random secret generated with `openssl rand -hex 32`, start `hop mcp --http 127.0.0.1:8766`, and send `Authorization: Bearer <token>` on every request to `http://127.0.0.1:8766/mcp`. Put your provider keys in the environment the server starts in. If a client cannot find `hop`, use the full path from `command -v hop`.

Claude Code:

```bash
claude mcp add freefall -- hop mcp
```

Codex (`~/.codex/config.toml`):

```toml
[mcp_servers.freefall]
command = "freefall"
args = ["mcp"]
```

Cursor (`.cursor/mcp.json`):

```json
{ "mcpServers": { "freefall": { "command": "freefall", "args": ["mcp"] } } }
```

Tools:

| Tool | What it does |
|---|---|
| `freefall_observe` | Latest screen frame plus label, mode and tasks |
| `freefall_run_task` | Start a task (`text`, `mode`, optional `provider` and `decider`); returns a task id |
| `freefall_task_status`, `freefall_tasks` | Follow one task or list them |
| `freefall_act` | Send command lines, validated and passed through the safety gate |
| `freefall_decide` | Ask the decision model typed questions about the current frame |
| `freefall_point` | Hand one mouse step (`Click the "Apply" button`) to the optional pointer lane |
| `freefall_stop` | Stop the planner and cancel pending commands |
| `freefall_set_mode` | Switch between `dry-run`, `background`, `drive` and `guide` while idle |

Run `hop serve` with the app connected and the MCP server drives the app through the same brain. With no app connected, it captures the screen itself and runs in dry-run only.

## Use any model

| Provider string | Uses |
|---|---|
| `openai:<model>` | OpenAI Responses API, streamed |
| `openai-realtime:<model>` | OpenAI Realtime over WebSocket |
| `anthropic:<model>` | Anthropic Messages API, streamed |
| `gemini:<model>` | Google Gemini, streamed |
| `gemini-live:<model>` | Gemini Live API (audio and frames in) |
| `gemini-computer-use:<model>` | Gemini Computer Use, actions converted to commands |
| `openrouter:<model id>` | any model on OpenRouter, e.g. `openrouter:anthropic/claude-haiku-5.5` |
| `deepseek:<model>` | DeepSeek Chat Completions, streamed with thinking off, e.g. `deepseek:deepseek-flash` (`deepseek-v4-pro` cannot read images) |
| `ollama:<model>`, `lmstudio:<model>`, `vllm:<model>`, `openai-compatible:<model>` | local or self-hosted servers |
| `chatgpt:` or `chatgpt:<model>` | your ChatGPT plan, no API key: runs the Codex CLI you installed and signed in with (`codex login`), locked down (no shell, apps, web search or MCP servers, read-only, ephemeral) to one tool that returns command lines. In the app: Settings > Models > Use my ChatGPT plan |

Decision models (`--decider`): `openai:gpt-6-luna` (OpenAI Decisions API), `structured:<provider string>` (JSON answers from any provider above), `jev` (TypeSafe), `jev:openrouter:typesafe/jev-1.14` (Jev through OpenRouter's Decisions API, same OpenRouter key as the planner), `nemotron` (NVIDIA Nemotron 3.5 Decision 8B on your own vLLM or SGLang server, no key, text only: frames are not sent, the safety gate keeps its offline check as a floor, a malformed or empty reply asks instead of running, and Live mode's `check` tool and MCP `decide` do not work; `FREEFALL_NEMOTRON_BASE_URL`, default `http://127.0.0.1:8000/v1`), `composite:<primary>|<fallback>[|...]` (confidence-gated cascade: confident answers from the fast primary are used directly; uncertain questions and failed or malformed primary replies go to the next backend, e.g. `composite:jev:openrouter:typesafe/jev-1.14|openai:gpt-6-luna`), `local` (offline heuristics, used when no key is set).

With `run --voice`, Hop keeps listening if speech-to-text fails or the decision model cannot tell whether you were addressing it. While waiting for the first request, it reports each kind of failure once and points you to `--stt` or `--decider`.

With `run --voice-file`, the decision model checks whether you were addressing Hop. If the model gives no answer, Hop skips that utterance and keeps listening. When the file ends without an accepted request, the command exits with code 3 if transcription or a decision failed, or code 1 for silence or background speech alone.

Speech-to-text (`--stt`) for push to talk: `openai:gpt-4o-mini-transcribe` by default, `deepseek:asr`, `gemini:<model>`, or on this computer, with no key (table below). `hop serve` and the app use `deepseek:asr` by themselves when DeepSeek is the model and no OpenAI key is set.

| Model | Download | Notes |
|---|---|---|
| `parakeet:v3` | 670 MB | recommended, 25 European languages |
| `canary:180m-flash` | 580 MB | English, French, German or Spanish, selected with `stt_language` or your system preference |
| `whisper:small` | 250 MB | 99 languages, weaker on single words |
| `whisper:turbo` | 1.1 GB | 99 languages, slow on Intel Macs |
| `gigaam:v4-e2e-rnnt` | 253 MB | [GigaAM v4 E2E-RNN-T](https://huggingface.co/istupakov/gigaam-v4-onnx) for Russian and English with punctuation and capitalization |

In the app, download and pick one in Settings > Voice. From the command line: `hop speech-model install parakeet:v3`, then `hop serve --stt parakeet:v3`. The speech engine (ONNX Runtime, about 121 MB) comes with Hop.dmg; a source install adds it when its Python is 3.12 or 3.13 (`make app`, or `pip install -e '.[local-stt]'`). Nothing installs Python packages later: Settings > Voice only downloads the model. While a model here is in use, your voice stays on this Mac and Live mode stays off. Files come from Hugging Face, pinned to a revision and checked by SHA-256; a copy already downloaded by Handy is reused. After that, transcription is offline. Parakeet and Canary are by NVIDIA (CC BY 4.0), Whisper by OpenAI and GigaAM by Giga (MIT). The ONNX files are by istupakov and onnx-community.

To remove a downloaded model, run `freefall speech-model remove <model>`, for example `freefall speech-model remove parakeet:v3`. If Windows says a file is in use, close the program using the model and retry. The command prints `missing` once the model folder is gone.

Keys are read from environment variables (`OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GEMINI_API_KEY`, `OPENROUTER_API_KEY`, `DEEPSEEK_API_KEY`, ...) at call time and never written to disk. Use another variable name with `--key-env anthropic=MY_CLAUDE_KEY`. See `.env.example`.

Pointer lane (optional): with `FREEFALL_POINTER=dexter` and `FREEFALL_DEXTER_URL=ws://host:port/ws` pointing at a running Dexter-1 server, the planner can write `point "Click the \"Apply\" button"` and a small pointer model finds the target. The clicks, scrolls and drags it returns go through the same safety gate and modes. It only sees frames of the one app the client targets. On an M1 Pro (MLX) a step takes about 0.95 s; a 4090-class GPU is built for about 0.13 s. `hop doctor` checks the connection. The instruction text and the app's frames go to that server: for a remote one use `wss://` or an SSH tunnel and set `DEXTER_SERVER_KEY` (server) and `FREEFALL_DEXTER_KEY` (Hop); `ws://` to another host is refused unless `FREEFALL_DEXTER_ALLOW_CLEARTEXT=1`.

## Why it feels fast

- **Continuous screen, not screenshot turns.** Frames stream in as the screen changes, so the planner always sees a recent picture without waiting for a capture step.
- **Commands dispatched line by line.** The first click runs while the model is still writing the second line.
- **Quick judgments on a decision model.** Yes/no and pick-one questions go to a model built for them instead of the planner. On one screenshot, five typed judgments took 736 ms on the OpenAI Decisions API versus 2,619 ms to first text on the Responses API (single run, not a benchmark).
- **Risk checks overlap with streaming.** Each command is assessed as soon as its line arrives, so safety does not wait for the whole reply.

### Latency

From releasing the talk keys to the first acknowledged action, 20 runs each on an Apple M1 Pro, offline, with a simulated app that acknowledges in 20 ms:

| Request | Hop alone (model answers at once) | With measured model times |
|---|---:|---:|
| Instant command ("scroll down"), no model | 23 ms p50, 27 ms p95 | 24 ms p50, 33 ms p95 |
| Type into a field (element command) | 46 ms p50, 56 ms p95 | 1,232 ms p50, 1,408 ms p95 |
| Click a pixel (waits for the safety decision) | 45 ms p50, 49 ms p95 | 1,678 ms p50, 1,816 ms p95 |

The model adds its time to first token: 1.2 s median for Gemini 3.1 Flash Lite through OpenRouter in our live runs. A pixel click also waits for one safety decision, about 0.4 s median on the OpenAI Decisions API; typing one plain line into an ordinary text field is checked locally instead, in microseconds. Speech to text is not included: add the time of the speech model you pick. Live mode (Gemini Live by default) hears, sees and answers in one session and is not in these numbers. Raw runs and the full tables: [BENCHMARKS.md](BENCHMARKS.md), "Push to talk".

Measured from the end of speech to feedback, the first action and the first answer: [BENCHMARKS.md](BENCHMARKS.md). The benchmark runs offline with no model or network (`make bench-speed`), and the page is rendered from the committed raw runs.

## Command grammar

```
move X Y            click X Y [left|right|middle] [xN]     double X Y
drag X1 Y1 X2 Y2    scroll X Y DX DY                        type "text"
press KEY[+KEY]     hold KEY | release KEY                  wait MS
hold mouse [left|right|middle] | release mouse
inspect X Y W H     say "short spoken reply"                done "summary"
task add "..." | task activate ID | task done ID | note "..."
point "Click the \"Apply\" button"   (pointer lane, when configured)
press #N            type #N "text"      focus #N             (accessibility element N)
open "Safari"       open "Downloads"                        (open an app or a folder)
open "https://example.com"   open "mailto:hello@example.com"  (Mac app, web page or mail draft)
point X Y ["label"] | point #N ["label"]                     (Guide mode: show, never act)
circle X Y R        arrow X1 Y1 X2 Y2   highlight X Y W H    clear   (ink on the overlay)
```

**Instant commands.** These requests skip the model: the brain matches them first and sends the lines above through the same safety gate and mode.

| Say or type | Runs |
|---|---|
| scroll up / down [N], scroll down a bit | `scroll` at the pointer (push to talk) or the screen centre |
| next tab, previous tab | `press control+tab`, `press control+shift+tab` |
| zoom in, zoom out | `press cmd+=`, `press cmd+-` |
| press cmd+t, press return | `press ...` |
| click, double click, right click | at the pointer when you release the talk shortcut (⌃Space by default) |
| type hello, type "see you at 5, ok" | `type "..."` (quote text that reads like a task) |
| open Safari, open the Downloads folder | `open "..."`: Background opens without taking focus, Drive brings it forward, Dry-run only checks the name |
| open example.com, open github.com/trending, open localhost:3000 | The Mac app adds `https://` to a bare domain with a real top-level domain (and `http://` to `localhost:PORT` or `127.0.0.1:PORT`). When you open a browser right before a link, the link opens in that targeted browser rather than always falling back to the default browser; symlinked browser bundles (including Safari under `/System/Cryptexes`) are resolved accurately, and URL normalization prevents duplicate tabs. One spoken full stop is dropped ("Open Amazon.com."); an app name or local filename such as "Open Notes." or "budget.py" stays a local name. Private mode requires the shared browser. |
| open mailto:hello@example.com?subject=Hello%20there | Start a draft in the default mail app. Only `subject` and `body` are supported. Private mode refuses mail drafts. |
| again, a little more | repeats the last scroll (or half of it) within 15 seconds |

On macOS, `open` can use an app's localized display name even when the Mac uses a different language. After trying filenames and running apps, Hop checks names and bundle identifiers in the usual Applications folders. A translated name never wins over another app's filename, bundle identifier or Info.plist name. If several installed apps match at the same level, nothing opens: use the exact filename or the bundle identifier. In Private mode, `open` still opens only the shared app, whichever of its names you use.

Coordinates are screenshot pixels; the executor maps them to screen points. When the app limits itself to one target app, each turn also lists that app's accessibility elements as `#N`, and the model can act on an element by its number instead of guessing pixels. The app checks the element again right before acting and refuses if it changed.

For models that use a 0–1000 grid, Guide scales each point of a pen or marker stroke to the screenshot. It clips the bounds of boxes, highlights, ellipses and eraser marks to the frame. If both ends of a line or arrow land on one pixel, Guide rejects it.

## What leaves your computer

While Hop runs, it streams your screen to the model you pick, like other screen agents. The first time, one screen says so before any frame is sent: "Hop sends your screen, your voice and the text of the app you are using to <provider>, while it is running." You accept it once. While it is connected, the menu-bar icon (no text) shows when it is working for you, and its tooltip and the first line of its popover say what goes where: "Sending your screen, voice and app text to OpenAI" while it works, "Shared with OpenAI when you ask" while idle, and "OpenRouter (Google model)" when a router passes your request on.

The Windows and Linux previews do the same in the terminal. A run with `--text` prints the hosted services the brain reports and waits for Enter before the first frame; `--yes` accepts on the command line. The answer is kept in `~/.hop/client-consent.json`, and a run that names a service you have not accepted asks again. A run without `--text` only checks the connection and sends no frame. `--fake` sends a test image, never your screen, and does not ask.

| What | Whole screen (default) | Private mode (one app) |
|---|---|---|
| Screen frames | Every window on the display you use | That app's windows only, the rest black |
| Voice | While you hold the talk shortcut, for speech after an optional wake phrase, or continuously while Live is on | Same |
| Accessibility text | The app being acted on; never password fields | That app only; never password fields |

| Who gets it | What | How often |
|---|---|---|
| Your model (OpenRouter, OpenAI, Anthropic, Google, DeepSeek) | Newest frame, task, accessibility text, your notes for the app in use | Once per planning turn |
| Live model (Google by default, or OpenAI) | Voice and screen | While Live is on: about 1 frame a second while you talk |
| DeepSeek, if it is your model, no OpenAI key is saved and no speech model on this Mac is selected | Push-to-talk or wake-activated audio | Per spoken request |
| OpenAI, if its key is saved | Push-to-talk or wake-activated audio unless a speech model on this Mac is selected, plus the action and frame for the safety check | Per spoken request, click or typed text |

A local model keeps it all on your Mac. Settings > Privacy switches between the whole screen and Private mode.

## Safety

Hop acts for you and stays out of your way, and you can always stop it:

- **Background by default in the app.** It acts in your apps while your pointer stays put. Dry-run (plans, posts nothing) and Drive (real mouse and keyboard, its own opt-in in Settings) are one click away. The command line stays dry-run unless you pass `--live` and confirm.
- **Asks only before what you cannot undo.** Sending a message or email, deleting, purchases and payments, and entering credentials ask first, and so do quitting an app and closing a window or tab. Settings > Safety turns these confirmations off; quitting an app and closing a window or tab still ask.
- **Esc twice stops everything.** Press it twice within one second; held keys are released. `--live` refuses to start if it cannot listen for this.
- **Your input wins.** In the CLI and in the app's Drive and Dry-run modes, moving the mouse or typing stops the agent. In Background mode you keep working in other apps while it acts, and Esc twice still stops it. With a gamepad, head pointer or other assistive pointer, set Settings > Safety > Pointer tolerance to Assistive: pointer drift no longer counts as taking over, while a deliberate move, a click or a key still does.
- **Passwords stay out.** Password and secure field values are never read or sent.
- **No telemetry.** Timing logs stay on your machine under `runs/`. Frames go only to the model providers you choose; use a local model if that is not acceptable.
- **MCP stays local.** HTTP binds to `127.0.0.1` and requires a bearer token. Anyone with the token can use the same brain and see screen images. Share it only with trusted clients.

Report vulnerabilities privately; see [SECURITY.md](SECURITY.md).

## FAQ

**Do I need an API key?** Not to try it: the Demo model is scripted and runs offline, and a local model through Ollama needs no key. For real work, one OpenRouter key gives you most models; OpenAI, Anthropic and Gemini keys work directly.

**Where do my keys go?** The app keeps them in your login Keychain and passes the ones the brain needs (your model's key, the Live model's key, and OpenAI's for voice) to the brain it starts, as environment variables of that one process. A brain you start yourself, and the command line, read your environment instead. Keys are never written to files or logs, and provider errors that echo a key back are scrubbed before they are shown or logged.

**My Ollama-compatible endpoint requires a Bearer key.** Set `OLLAMA_API_KEY` in the environment of the process that starts the brain, and the gateway's URL in the brain's config (`~/.config/hop/config.toml`):

```toml
[base_urls]
ollama = "http://127.0.0.1:12345/v1"
```

Replace the example URL with your gateway URL; for a gateway on another host, use HTTPS. The key goes only to that address, and `openai-compatible:<model>` keeps its own `OPENAI_COMPATIBLE_API_KEY`. To read the key from another variable, name it under `[keys]`, for example `ollama = "OPENAI_COMPATIBLE_API_KEY"`. The brain Hop.app starts gets only the keys saved in the app, which has no Ollama key field yet: use a brain you start yourself and turn off "Start the brain automatically" in Settings > Brain.

**What leaves my Mac?** Your chosen providers receive your screen (or one app's windows in Private mode) and the text of the app you are using. Cloud speech services receive voice during push to talk, after an optional wake phrase, or while Live is on. Wake detection itself runs locally. See [What leaves your computer](#what-leaves-your-computer). There is no telemetry. Pick local models for both speech and actions if nothing should leave the machine.

**Will it take over my mouse?** Only in Drive mode, which you have to allow in Settings. Dry-run posts nothing, and Background acts in your apps while your pointer stays put. Esc twice stops everything in every mode.

**What does `network (cache write failed)` mean in `hop models`?** The list is fresh, but Hop could not save it for offline use. Check that the `catalog` folder under your configured `data_dir` is writable, then retry with `--refresh`.

**Do I need Xcode?** No. The Command Line Tools build and test everything.

**The app says it cannot find its brain.** Run `make app` in the Hop folder (it records where the brain lives), then click Retry. `make doctor` explains anything else that is missing.

**Windows or Linux?** Yes, in preview. Next to the Mac app, v0.3.0 ships a Windows installer (an MSI, not signed yet) and a Linux AppImage (X11 and Wayland), on the [releases page](https://github.com/walidboulanouar/freefall/releases/latest). On both, nothing is captured or sent before you agree to the services named. Both still need more testing on real machines, so expect rough edges and please report what you find.

<a id="intel-mac"></a>**Intel Mac?** Not supported, and not tested; Hop says so plainly instead of failing. `Hop-macOS.dmg` is built for Apple silicon only. A source install (`make app`) stops at the `cryptography` package: since version 49 it ships no ready-made wheel for Intel Macs, so pip builds it, which needs a Rust toolchain and OpenSSL 3 (macOS only has LibreSSL). Hop does not pin an older `cryptography` because those versions have known security advisories. To try anyway, at your own risk: install Rust with [rustup](https://rustup.rs) and OpenSSL 3 (for example Homebrew's `openssl@3` formula), then run `export OPENSSL_DIR="$(brew --prefix openssl@3)"` and `make app` (the [cryptography install docs](https://cryptography.io/en/latest/installation/#building-cryptography-on-macos) have the details). Other parts may still not work on an Intel Mac.

## License

MIT. See [LICENSE](LICENSE).

The optional pointer lane talks to [Dexter-1 0.8B](https://huggingface.co/SteelmanLabs/Dexter-1-0.8B) by Steelman Labs, whose model and [server code](https://github.com/Steelman-Labs/dexter) are licensed under Apache 2.0. Neither is bundled; you run the server yourself.
