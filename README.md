# Hop for Mac

Hop is a macOS menu bar assistant that sees your screen and works in your apps. Say **“Hop, find my train tickets in Mail”**, or type it. Hop does the work in the background while you keep using your Mac, and shows each step as it goes.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/hop-at-work-dark.gif">
    <img src="assets/hop-at-work-light.gif" alt="Hop, a small cloud under the camera, hears “Find my train tickets in Mail” and thinks. While it works, a card under it lists each step: it searches Mail, finds three emails and opens the ticket, and the oldest steps fade out. Then it answers: “Friday 9:14 from Gare de Lyon. Coach 7, seat 42.”">
  </picture>
</p>

Hop waits at the top of the screen, under the camera. Say its name and it listens, and your words appear as you speak. While it works, the card under it shows the request, how long it has been running and the last four steps. Older steps fade into the card, and History keeps all of them. The pill has a Stop button. The card never takes a click, so the window under it still works.

## It asks first

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/hop-asks-dark.png">
    <img src="assets/hop-asks-light.png" width="620" alt="Hop stops before sending a reply in Mail. Its pill reads “Send the reply to Sam”, with a 30-second countdown, Cancel and Now.">
  </picture>
</p>

Before Hop sends, deletes, pays or types a password, it stops and says what it is about to do. **Now** lets it go ahead. **Cancel** stops it, and so does letting the 30 seconds run out. Press **Esc** twice to stop everything, at any time.

## One cloud, seven states

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/hop-states-dark.png">
    <img src="assets/hop-states-light.png" alt="Hop in seven states, each with its pill: Idle, Listening with voice bars, Thinking, Working, Paused, an error that says what went wrong, and Done.">
  </picture>
</p>

## Menu bar and setup

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/hop-popover-dark.png">
    <img src="assets/hop-popover-light.png" width="360" alt="Hop's menu bar popover: the cloud, a field holding “Find my train tickets in Mail” with a send button, the Voice activation switch, and History, Settings and Quit.">
  </picture>
</p>

The menu bar popover holds Hop, a field to type a request in, and the Voice activation switch.

Setup has three steps:
1. **Agent.** Pick a ChatGPT plan you're already signed in to through the Codex CLI, paste an API key, or use Ollama on this Mac.
2. **Permissions.** Each one opens its page in System Settings. If macOS asks Hop to quit and reopen, setup picks up where it left off.
3. **Voice.** Choose a speech model that runs on your Mac, or a cloud one.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/hop-setup-dark.png">
    <img src="assets/hop-setup-light.png" alt="The three setup windows side by side: Pick your agent, Let Hop see, hear and act, and Talk to it.">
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

Hop is a fork of [Freefall](https://github.com/walidboulanouar/freefall). It adds:

- **Steps next to Hop:** The running task's card hangs under the companion, showing the request, a timer and the latest four steps, with older ones fading out. The popover no longer has a Now or Recent list.
- **Background only:** Hop always works in the background, and your pointer stays put. There are no modes to pick. Dry runs stay internal, for tests.
- **A three-step setup:** Agent, permissions and voice. Each permission opens its own System Settings page, and setup resumes after a restart. There's no practice page and no demo model.
- **Expressive companion and on-device wake word:** A seven-state animated cloud and a two-note chime when Hop wakes and listens. It keeps a rolling audio buffer, so nothing gets clipped. While Hop is always listening, AirPods don't drop into mono call mode, and audio recovers when the output route changes.
- **Stop means stop:** The square button ends the task. It doesn't pause it.
- **Spoken transcript bubbles:** Your finished words appear next to Hop right after you stop speaking, and a leftover "Hop" at the start is removed before the request is sent.
- **Browser-targeted links and a duplicate-tab guard:** Hop recognizes `localhost:PORT` and `127.0.0.1:PORT`, opens a link in the browser you named, and doesn't open the same page twice.
- **Faster background actions:** Accessibility reads are batched, text fields in Electron and Chromium apps get a fallback, and Hop checks that its typing landed where it should.
- **Saved routines:** Replay a named routine by asking for it in your own words.
- **OpenRouter routing:** Optional sorting by lowest latency (`openrouter_prefer_latency`), per-model route overrides, and a cache of models that need reasoning.

[Guide](GUIDE.md) · [What leaves your Mac](GUIDE.md#what-leaves-your-computer) · [MIT license](LICENSE)
