"""URL rules for open. No DNS, network calls or application lookup."""

from __future__ import annotations

import re
from urllib.parse import unquote, urlsplit

from .tlds import TLDS

SCHEME = re.compile(r"^[a-zA-Z][a-zA-Z0-9+.-]*:")
# Never infer a web address from an absolute path or an application suffix.
_DOMAIN = re.compile(r"(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}", re.I | re.ASCII)
_LOCALHOST_PORT = re.compile(r"^(?:localhost|127\.0\.0\.1):([1-9]\d{0,4})(?:[/#?].*)?$", re.I)
# fmt: off
_LOCAL_EXTS = (
    ".app", ".exe", ".txt", ".md", ".pdf", ".docx", ".xlsx",
    ".py", ".js", ".ts", ".tsx", ".jsx", ".rs", ".go", ".sh", ".zsh",
    ".json", ".yaml", ".yml", ".toml", ".csv", ".zip", ".tar", ".gz",
    ".dmg", ".pkg", ".png", ".jpg", ".jpeg", ".gif", ".mp4", ".mov",
    ".mp3", ".wav", ".swift", ".c", ".cpp", ".h", ".java", ".rb",
    ".php", ".sql", ".log", ".env", ".plist",
)
# fmt: on
REFUSED = "open_scheme_refused: use an HTTP or HTTPS link or a mailto draft"
INVALID = "open_invalid_url: check the address and encode spaces as %20"


def web_link_key(name: str) -> str | None:
    """Identity for an acknowledged web open. Keep path case, query and fragment."""
    if not name.lower().startswith(("https://", "http://")) or link_error(name):
        return None
    url = urlsplit(name)
    scheme = url.scheme.lower()
    netloc = url.netloc.lower()
    if "@" in netloc:
        userinfo, host = netloc.rsplit("@", 1)
        prefix = f"{userinfo}@"
    else:
        host, prefix = netloc, ""
    if url.port == (443 if scheme == "https" else 80):
        host = host.rsplit(":", 1)[0]
    if host.startswith("www.") and len(host) > 4:
        host = host[4:]
    return url._replace(scheme=scheme, netloc=f"{prefix}{host}", path=url.path or "/").geturl()


def instant_link(name: str) -> str | None:
    """Recognize explicit schemes even when invalid, so the planner never retries them.

    A bare name becomes an https link only when it parses as a host whose
    top-level domain is real (IANA root zone): "budget.csv" or "Notes" stay
    names for the client to resolve as an app or folder. `localhost:PORT` and
    `127.0.0.1:PORT` become http links.
    """
    if m := _LOCALHOST_PORT.fullmatch(name):
        if 1 <= int(m.group(1)) <= 65535:
            return "http://" + name
    host = re.split(r"[/#?]", name, maxsplit=1)[0]
    domain, _, port = host.partition(":")
    # Preserve bundle identifiers and common local names such as Notes.app.
    local = domain.lower().startswith(("com.", "org.", "net.", "io.")) and domain.count(".") >= 2
    local |= domain.lower().endswith(_LOCAL_EXTS)
    real = domain.rpartition(".")[2].lower() in TLDS
    if not local and real and _DOMAIN.fullmatch(domain) and (not port or port.isdecimal()):
        return "https://" + name
    if SCHEME.match(name):
        return name
    return None


def link_error(name: str) -> str | None:
    """Plain app and folder names are resolved by the client as before."""
    name = name.strip()
    if not SCHEME.match(name):
        return None
    if name.partition(":")[0].lower() not in {"http", "https", "mailto"}:
        return REFUSED
    if re.search(r'[\s\\"<>]|%(?![0-9a-fA-F]{2})', name) or not unquote(name).isprintable():
        return INVALID
    try:
        url = urlsplit(name)
        if url.scheme == "mailto":
            # Only ordinary draft fields. Never allow arbitrary mail-client options.
            if name[7:].startswith("//") or "#" in name or not re.fullmatch(r"[^@/:,;?&%]+@[\w.-]+", url.path):
                return INVALID
            if url.query and any(
                field.partition("=")[0].lower() not in {"subject", "body"} or "=" not in field
                for field in url.query.split("&")
            ):
                return INVALID
        elif not url.hostname or "@" in url.netloc or "%" in url.netloc or url.port == 0 or url.netloc.endswith(":"):
            return INVALID
    except ValueError:
        return INVALID
    return None
