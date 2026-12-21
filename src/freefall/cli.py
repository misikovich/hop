"""Hop CLI: serve | speech-model | update | notes | doctor"""

from __future__ import annotations

import argparse
import asyncio
import errno
import json
import os
import platform
import socket
import sys
from pathlib import Path

from . import __version__
from .config import Config, ConfigError, load_config, split_spec

APP_KEYS_ENV = "FREEFALL_APP_KEYS"
KEY_ENV_FOR = {
    "openai": "OPENAI_API_KEY",
    "anthropic": "ANTHROPIC_API_KEY",
    "gemini": "GEMINI_API_KEY",
    "openrouter": "OPENROUTER_API_KEY",
    "deepseek": "DEEPSEEK_API_KEY",
    "deepgram": "DEEPGRAM_API_KEY",
}
STT_LANGUAGE_HELP = "spoken language as an ISO 639-1 code (e.g. es, fr, de); empty lets the model detect it"
REASONING_EFFORT_CHOICES = ("off", "low", "medium", "high", "none")
REASONING_EFFORT_HELP = "reasoning effort for supported models: off (default, lowest latency), low, medium, high"

_SPEECH_MODELS = ("parakeet:v3", "canary:180m-flash", "whisper:small", "whisper:turbo", "gigaam:v4-e2e-rnnt")


class _ExactArgs(argparse.ArgumentParser):
    allow_abbrev = False


def _apply_key_envs(cfg: Config, pairs: list[str] | None) -> None:
    for pair in pairs or []:
        vendor, sep, env = pair.partition("=")
        if not sep or not env:
            raise SystemExit(f"--key-env expects VENDOR=ENV_NAME, got {pair!r}")
        cfg.set_key_env(vendor.strip().lower(), env.strip())


def _config_from_args(args) -> Config:
    raw_effort = getattr(args, "reasoning_effort", None)
    overrides = {
        "provider": getattr(args, "provider", None),
        "decider": getattr(args, "decider", None),
        "max_turns": getattr(args, "max_turns", None),
        "fps": getattr(args, "fps", None),
        "display": getattr(args, "display", None),
        "stt": getattr(args, "stt", None),
        "stt_language": getattr(args, "stt_language", None),
        "runs_dir": getattr(args, "runs_dir", None),
        "reasoning_effort": "" if raw_effort == "off" else raw_effort,
    }
    extra = {"app_provider": args.app_provider} if getattr(args, "app_provider", None) else {}
    cfg = load_config(getattr(args, "config", None), overrides, **extra)
    if cfg.stt_language:
        from .audio.stt import normalize_language

        try:
            cfg.stt_language = normalize_language(cfg.stt_language)
        except ValueError as exc:
            raise SystemExit(str(exc)) from None
    if getattr(args, "exclude_app", None):
        cfg.exclude_bundle_ids = list(cfg.exclude_bundle_ids) + list(args.exclude_app)
    _apply_key_envs(cfg, getattr(args, "key_env", None))
    return cfg


def _key_vendors(spec: str) -> list[str]:
    vendor, _ = split_spec(spec)
    if vendor in {
        "local",
        "heuristic",
        "none",
        "fake",
        "off",
        "ollama",
        "lmstudio",
        "vllm",
        "openai-compatible",
        "whisper-local",
        "chatgpt",
        "codex",
        "parakeet",
        "canary",
        "whisper",
        "gigaam",
    }:
        return []
    key_var = {
        "openai-decisions": "openai",
        "decisions": "openai",
        "claude": "anthropic",
        "google": "gemini",
        "gemini-live": "gemini",
        "openai-responses": "openai",
        "openai-realtime": "openai",
        "realtime": "openai",
    }.get(vendor, vendor)
    return [key_var] if key_var else []


def _key_vendor(spec: str) -> str | None:
    vendors = _key_vendors(spec)
    return vendors[0] if vendors else None


def _vendor_has_key(cfg: Config, spec: str) -> bool:
    return all(cfg.api_key(v) is not None for v in _key_vendors(spec))


def interpreter_line(executable: str | None = None, prefix: str | None = None, base_prefix: str | None = None) -> str:
    exe = executable or sys.executable
    prefix = prefix or sys.prefix
    base_prefix = base_prefix or sys.base_prefix
    p = Path(prefix)
    if p.name == "python" and p.parent.name == "brain" and (p.parent / "manifest.json").exists():
        origin = "bundled in Hop.app"
    elif prefix != base_prefix:
        origin = f"venv {prefix}"
    else:
        origin = "not bundled"
    return f"brain python: {exe} (Python {platform.python_version()}, {origin})"


def exit_with_app(stdin=None) -> None:
    """Exit when Hop.app closes our stdin so a stale brain never outlives the app."""
    import signal
    import threading

    stream = stdin or sys.stdin.buffer

    def watch():
        try:
            while stream.read(4096):
                pass
        except (OSError, ValueError):
            pass
        os.kill(os.getpid(), signal.SIGTERM)

    threading.Thread(target=watch, name="exit-with-app", daemon=True).start()


def serve_notes(cfg: Config) -> list[str]:
    notes = list(cfg.kept_local)
    if not _vendor_has_key(cfg, cfg.decider):
        notes.append(f"safety checker {cfg.decider} has no key, using the offline 'local' checker")
        cfg.decider = "local"
    if (
        not _vendor_has_key(cfg, cfg.stt)
        and _key_vendor(cfg.provider) == "deepseek"
        and _vendor_has_key(cfg, cfg.provider)
    ):
        notes.append(f"speech-to-text {cfg.stt} has no key, using deepseek:asr")
        cfg.stt = "deepseek:asr"
    if not _vendor_has_key(cfg, cfg.stt):
        notes.append(
            f"speech-to-text {cfg.stt} has no key, so push to talk is off until you pick a speech model "
            "on this computer or give it its key"
        )
        cfg.stt = "off"
    from_app = os.environ.get(APP_KEYS_ENV)
    key_vendor = _key_vendor(cfg.provider)
    if not _vendor_has_key(cfg, cfg.provider):
        env = KEY_ENV_FOR.get(key_vendor or "", f"a {key_vendor} key")
        if from_app is not None:
            notes.append(
                f"model {cfg.provider} needs {env}, which is not saved in Hop.app: tasks will fail "
                "until you paste it in Settings > Models or pick another model"
            )
        else:
            notes.append(
                f"model {cfg.provider} needs {env}, which is not set: tasks will fail until you export "
                f"{env}=... before starting this brain, or pick another model. "
                "Keys saved in Hop.app reach only the brain the app starts"
            )
    elif key_vendor is not None:
        src = cfg.api_key_source(key_vendor)
        supplied = set(filter(None, (from_app or "").split(",")))
        where = "from Hop.app (Keychain)" if src in supplied else "from this environment"
        notes.append(f"model {cfg.provider} uses {src}, {where}")
    from .audio.stt import LOCAL_VENDOR, LocalURLError, language_name, loopback_url

    if split_spec(cfg.stt)[0] == LOCAL_VENDOR:
        try:
            notes.append(
                f"speech-to-text {cfg.stt} at {loopback_url(cfg.base_url_unchecked(LOCAL_VENDOR))}: "
                "audio stays on this Mac"
            )
        except LocalURLError as exc:
            notes.append(f"speech-to-text {cfg.stt} is refused: {exc}")
    if cfg.stt_language:
        notes.append(f"spoken language: {language_name(cfg.stt_language)} ({cfg.stt_language})")
    if cfg.reasoning_effort:
        notes.append(f"reasoning effort: {cfg.reasoning_effort}")
    return notes


def cmd_serve(args) -> int:
    from .audio import local_speech
    from .server import serve

    cfg = _config_from_args(args)
    from .providers import get_provider

    get_provider(cfg.provider, cfg)
    if getattr(args, "runs_dir", None):
        cfg.log_sessions = True
    if getattr(args, "only_named_hosted", False):
        from .safety.egress import keep_unnamed_local

        cfg.kept_local += keep_unnamed_local(cfg, "this brain sends data only to hosted services you named")
    print(interpreter_line(), flush=True)
    if cfg.provider_note:
        print(f"note: {cfg.provider_note}", flush=True)
    for note in serve_notes(cfg):
        print(f"note: {note}", flush=True)
    if os.environ.get("FREEFALL_EXIT_WITH_APP") == "1":
        exit_with_app()
    if local_speech.is_local(cfg.stt):
        if why := local_speech.problem(cfg.stt):
            print(f"note: push to talk will not work yet. {why}", flush=True)
        local_speech.preload(cfg.stt)
    if not 0 <= args.port <= 65535:
        print(f"error: port must be 0-65535, got {args.port}", file=sys.stderr)
        return 2
    print(
        f"brain listening on ws://{args.host}:{args.port}/v1/session (provider={cfg.provider} decider={cfg.decider})",
        flush=True,
    )
    try:
        asyncio.run(serve(args.host, args.port, cfg))
    except OSError as exc:
        if exc.errno == errno.EADDRINUSE:
            print(
                f"error: port {args.port} is already in use (check with: lsof -i :{args.port}), or pass --port.",
                file=sys.stderr,
            )
            return 2
        if isinstance(exc, socket.gaierror):
            print(f"error: cannot listen on {args.host}:{args.port}: {exc.strerror or exc}", file=sys.stderr)
            return 2
        raise
    except KeyboardInterrupt:
        return 0
    return 0


def cmd_speech_model(args) -> int:
    import signal
    import threading

    from .audio import local_speech

    model = args.model or local_speech.DEFAULT
    if model not in local_speech.MODELS:
        print(f"error unknown model {model!r}", flush=True)
        return 2
    if args.action == "remove":
        try:
            local_speech.remove(model)
        except local_speech.LocalSpeechError as exc:
            print(f"error {exc}", flush=True)
            return 1
        print("missing", flush=True)
        return 0
    runtime = local_speech.runtime_available()
    if args.action == "status":
        if not local_speech.python_supported():
            print("unavailable", flush=True)
            print(local_speech.UNSUPPORTED, file=sys.stderr)
            return 0
        if not runtime:
            print("needs-runtime", flush=True)
        for spec in local_speech.MODELS:
            print(spec, "ready" if runtime and local_speech.installed(spec) else "missing", flush=True)
        return 0
    if threading.current_thread() is threading.main_thread():
        signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    shown = -1

    def progress(p):
        nonlocal shown
        if int(p * 100) > shown:
            shown = int(p * 100)
            print(f"progress {p:.2f}", flush=True)

    try:
        if not local_speech.python_supported():
            raise local_speech.LocalSpeechError(local_speech.UNSUPPORTED)
        if not runtime:
            raise local_speech.LocalSpeechError(local_speech.NO_RUNTIME)
        local_speech.install(model, progress)
    except local_speech.LocalSpeechError as exc:
        print(f"error {exc}", flush=True)
        return 1
    print("ready", flush=True)
    return 0


def cmd_notes(args) -> int:
    from .app_notes import MAX_APPS, MAX_CHARS, MAX_LINES, AppNotes, AppNotesError

    try:
        cfg = _config_from_args(args)
    except ConfigError as exc:
        if not getattr(args, "json", False):
            raise
        message = f"The brain's config file has an error, so notes cannot be read or changed until it is fixed: {exc}"
        print(json.dumps({"ok": False, "error": message, "app": None, "apps": {}, "enabled": True}))
        return 2
    store = AppNotes.in_data_dir(cfg.data_dir)
    if getattr(args, "json", False):
        return _notes_json(args, cfg, store)
    try:
        match args.notes_cmd or "list":
            case "add":
                app, lines = store.add(args.app, args.text)
                print(f"{app}: {len(lines)} of {MAX_LINES} notes")
            case "remove":
                removed = store.remove(args.app)
                if removed is None:
                    print(f"no notes for {args.app.strip()}")
                    return 1
                print(f"removed the notes for {removed}")
            case "clear":
                store.clear()
                print("removed all app notes")
            case _:
                notes = store.all()
                if not notes:
                    print('no app notes yet: hop notes add <App> "<note>"')
                for app, lines in notes.items():
                    print(f"{app}:")
                    for line in lines:
                        print(f"  - {line}")
                print(
                    f"(up to {MAX_APPS} apps, {MAX_LINES} notes each, {MAX_CHARS} characters per note; "
                    f"stored in {store.path})"
                )
                if not cfg.app_notes:
                    print("note: app_notes is off in the config, so these are not sent to the model")
    except AppNotesError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2
    return 0


def _notes_json(args, cfg, store) -> int:
    from .app_notes import AppNotesError

    app: str | None = None
    error: str | None = None
    try:
        match args.notes_cmd or "list":
            case "add":
                app, _ = store.add(args.app, args.text)
            case "remove":
                app = store.remove(args.app)
                if app is None:
                    error = f"no notes for {args.app.strip()}"
            case "clear":
                store.clear()
    except AppNotesError as exc:
        error = str(exc)
    try:
        apps = store.all()
    except AppNotesError as exc:
        apps = {}
        error = error or str(exc)
    out = {"ok": error is None, "error": error, "app": app, "apps": apps, "enabled": bool(cfg.app_notes)}
    print(json.dumps(out, ensure_ascii=True))
    return 0 if error is None else 1


def _check_ollama(url: str) -> str:
    import urllib.error
    import urllib.request

    target = url.rstrip("/")
    if target.endswith("/v1"):
        target = target[:-3]
    try:
        with urllib.request.urlopen(f"{target}/api/tags", timeout=1.0) as resp:
            if resp.status == 200:
                return "reachable"
            return f"HTTP {resp.status}"
    except (urllib.error.URLError, OSError, TimeoutError):
        return "not running"


def cmd_doctor(args) -> int:
    cfg = _config_from_args(args)
    print(interpreter_line())
    print(f"data dir: {cfg.data_dir}")
    print(f"provider: {cfg.provider}")
    print(f"decider:  {cfg.decider}")
    print(f"stt:      {cfg.stt}")
    for vendor, env in sorted(KEY_ENV_FOR.items()):
        state = "set" if cfg.api_key(vendor) else "not set"
        print(f"  key {env}: {state}")
    if split_spec(cfg.provider)[0] == "ollama":
        print(f"  ollama: {_check_ollama(cfg.base_url('ollama'))}")
    for required in _key_vendors(cfg.provider):
        if not cfg.api_key(required):
            print(
                f"note: {cfg.provider} needs {KEY_ENV_FOR.get(required, required)} (or save it in Hop.app Settings > Models)"
            )
    return 0


def cmd_update(args) -> int:
    from . import update

    return update.cmd_update(args)


def build_parser() -> argparse.ArgumentParser:
    p = _ExactArgs(prog="hop", description="Voice-and-screen computer-use brain for Hop on macOS")
    p.add_argument("--version", action="version", version=f"freefall {__version__}")
    sub = p.add_subparsers(dest="cmd", required=True)

    serve = sub.add_parser("serve", help="listen for Hop.app WebSocket sessions")
    serve.add_argument("--host", default="127.0.0.1")
    serve.add_argument("--port", type=int, default=8765)
    for key in ("provider", "decider", "stt", "config"):
        serve.add_argument("--" + key)
    serve.add_argument("--app-provider", metavar="SPEC")
    serve.add_argument("--stt-language", metavar="CODE", help=STT_LANGUAGE_HELP)
    serve.add_argument("--reasoning-effort", choices=REASONING_EFFORT_CHOICES, help=REASONING_EFFORT_HELP)
    serve.add_argument("--runs-dir")
    serve.add_argument("--only-named-hosted", action="store_true")
    serve.add_argument("--key-env", action="append", metavar="VENDOR=ENV")
    serve.set_defaults(func=cmd_serve)

    speech = sub.add_parser("speech-model", help="on-device speech-to-text: install, status, or remove")
    speech.add_argument("action", choices=["install", "status", "remove"])
    speech.add_argument("model", nargs="?", default=None, choices=list(_SPEECH_MODELS))
    speech.set_defaults(func=cmd_speech_model)

    d = sub.add_parser("doctor", help="check brain runtime, config, and keys")
    d.add_argument("--config")
    d.add_argument("--key-env", action="append", metavar="VENDOR=ENV")
    d.add_argument("--stt")
    d.add_argument("--stt-language", metavar="CODE", help=STT_LANGUAGE_HELP)
    d.set_defaults(func=cmd_doctor)

    u = sub.add_parser("update", help="check or download a signed Hop update")
    usub = u.add_subparsers(dest="update_cmd", required=True)
    for name in ("check", "download"):
        sp = usub.add_parser(name)
        sp.add_argument("--json", action="store_true")
        sp.add_argument("--current")
        sp.add_argument("--platform", choices=("macos-arm64",), default="macos-arm64")
        if name == "download":
            sp.add_argument("--to", required=True, metavar="DIR")
            sp.add_argument("--progress", action="store_true")
        sp.set_defaults(func=cmd_update)

    notes = sub.add_parser("notes", help="per-app notes")
    notes.add_argument("--config")
    notes.add_argument("--json", action="store_true")
    nsub = notes.add_subparsers(dest="notes_cmd")
    nsub.add_parser("list")
    na = nsub.add_parser("add")
    na.add_argument("app")
    na.add_argument("text")
    nr = nsub.add_parser("remove")
    nr.add_argument("app")
    nsub.add_parser("clear")
    notes.set_defaults(func=cmd_notes)
    return p


def main(argv: list[str] | None = None) -> int:
    from .brand import migrate_legacy_paths

    migrate_legacy_paths()
    args = build_parser().parse_args(argv)
    try:
        return int(args.func(args) or 0)
    except ConfigError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
