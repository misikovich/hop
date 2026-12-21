# Security

Hop can see your screen and work in your apps in the background. Treat it like any tool with those powers.

## Reporting a vulnerability

Please report privately to the maintainers via a private security advisory. We aim to reply within 7 days.

## What the project guarantees

- **Disclosure first.** The app streams the whole screen to the model you pick by default and says so on one screen, accepted once, before any frame is sent or any session connects. Private mode sends one app only.
- **Kill switch.** Esc twice within 1 s stops the run and releases held keys. One Esc clears on-screen drawings.
- **Confirmation for irreversible actions.** Sending a message or email, deleting, purchases and payments, and entering credentials ask first (even with confirmations off, quitting an app or closing a window or tab still asks). No answer means cancel.
- **Passwords stay out.** Password and secure text field values are never read or sent. On macOS, `Hop.app` blacks out password fields before encoding frames. When the app cannot tell whether the focused element is a password field, cannot read its bounds, or lacks Accessibility access, it sends no frame. Chromium browsers are asked to expose page content to Accessibility; while frames are held >2 s Hop pauses instead of acting on stale screenshots.
- **Owner-only brain socket.** The app passes a random owner token in memory to its brain process; mutual HMAC proofs authenticate `session.create` so other local processes cannot use the user's keys or settings.
- **No remote telemetry.** Nothing is sent anywhere except the model, decision, speech, or live providers you configure. Optional timing logs stay local under `runs/`.
- **No keys on disk.** Keys live in macOS Keychain and are passed via environment variables at call time. Logs and error messages redact secrets.
- **Pinned dependencies.** Exact versions in `pyproject.toml` and hashed wheels in `scripts/brain-lock.txt`.

## What you should know

- Screenshots go to the model provider you choose (and decision provider for risk checks). Use local Ollama/LM Studio/vLLM if cloud traffic is unacceptable.
- `runs/*.jsonl` (when enabled) contains prompts, typed text, and model output. Keep it private.
- Grant Screen Recording, Accessibility, and Microphone to **Hop.app** itself, not to a terminal.
