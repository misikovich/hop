# Freefall for Mac

Freefall is a native macOS menu bar assistant that reads your screen and works across apps. Say **“Hop, find my train tickets in Mail”** or type the request. In **Background** mode, Freefall works inside Mail while you keep typing in another app. In **Guide** mode, it points out where to click and leaves the controls to you.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/hop-ready-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="assets/hop-ready-light.png">
    <img src="assets/hop-ready-light.png" width="340" alt="Hop ready in the menu bar with Voice activation on and a request to find train tickets in Mail">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/hop-working-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="assets/hop-working-light.png">
    <img src="assets/hop-working-light.png" width="340" alt="Hop working in the background, showing the Mail search steps and Stop button">
  </picture>
</p>

## Quick start

Requires an Apple silicon Mac, macOS 14+, the Command Line Tools (`xcode-select --install`), and Python 3.12–3.13 or [uv](https://docs.astral.sh/uv/) (Python 3.11+ works without automatic on-device speech wheels).

```bash
make app-wake
make open
```

Run `make app` instead to build without offline wake-word detection. Both targets sign with a stable local identity so macOS keeps permissions across rebuilds.

## What this fork adds

This fork of [Freefall](https://github.com/walidboulanouar/freefall) adds:

- **Expressive Hop companion & on-device wake word:** Seven-state animated cloud companion, reactive Hop button, zero-clip rolling audio buffer, AirPods HFP protection (keeps Bluetooth headphones out of mono call mode during always-on listening), route-change recovery, and subtle synthesized earcons.
- **Spoken transcript bubbles:** Finalized transcripts appear next to Hop right after speech ends (with interim updates after release on `openai:gpt-live-transcribe`), and leaked wake prefixes are stripped before routing.
- **Browser-targeted links & duplicate-tab guard:** Recognizes `localhost:PORT` and `127.0.0.1:PORT`, resolves symlinked browser bundles (including Safari under `/System/Cryptexes`), opens URLs in the browser you named right before them, and normalizes URLs to avoid opening duplicate tabs.
- **Faster AX & Background mode fixes:** Batched Accessibility reads, `AXSelectedTextRange` fallback for Electron/Chromium text fields, stricter focus/replacement verification, and non-blocking target lookup.
- **Saved Routines & semantic routing:** Replay named routines from natural wording and narrow contextual instant-command routing when a browser or pointer is available.
- **OpenRouter routing:** Optional low-latency provider sorting (`openrouter_prefer_latency`), per-model route overrides, and session-wide caching of models that require reasoning to avoid cold HTTP 400 retries.
- **Safety defaults:** Starts in **Background** mode (your pointer stays put), asks before sending, deleting, paying, or entering passwords, and stops immediately on **Esc** twice.

[Guide](GUIDE.md) · [What leaves your Mac](GUIDE.md#what-leaves-your-computer) · [MIT license](LICENSE)
