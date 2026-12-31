"""Every configurable value: what it is, where it comes from, how it is saved.

Effective value = override saved from the web app (data/config.json), else the
environment / .env, else the built-in default. Values are looked up on every
use (through `config.X`), so a saved change applies without a restart, except
for the few marked `restart`.

Only the standard library is imported here: hebits_cookie.py uses this module
on its own to save the cookie.
"""

import ipaddress
import json
import logging
import math
import os
import re
import tempfile
import threading
from collections.abc import Callable, Iterable
from dataclasses import dataclass
from pathlib import Path
from typing import Any

log = logging.getLogger("qbit-bot")

BASE_DIR = Path(__file__).resolve().parent.parent
DATA_DIR = Path(os.environ.get("DATA_DIR") or BASE_DIR / "data")  # override for tests
CONFIG_PATH = DATA_DIR / "config.json"

DEFAULT, ENV, SAVED = "default", "env", "saved"


class ConfigFileError(Exception):
    """data/config.json exists but can't be used; the message is user-facing."""


class InvalidConfig(Exception):
    """A change was refused. `errors` maps keys to user-facing messages, which
    never repeat the value (it may be a secret)."""

    def __init__(self, errors: dict[str, str]):
        super().__init__(", ".join(errors))
        self.errors = errors


# ------------------------------------------------------------------ parsing

def _parse_int(raw: Any) -> int:
    if isinstance(raw, bool):
        raise ValueError("Must be a whole number.")
    try:
        number = float(raw) if isinstance(raw, float) else int(raw)
        if number != int(number):
            raise ValueError
        return int(number)
    except (TypeError, ValueError, OverflowError):
        raise ValueError("Must be a whole number.") from None


def _parse_float(raw: Any) -> float:
    try:
        if isinstance(raw, bool):
            raise ValueError
        number = float(raw)
        if not math.isfinite(number):
            raise ValueError
        return number
    except (TypeError, ValueError, OverflowError):
        raise ValueError("Must be a number.") from None


def _parse_bool(raw: Any) -> bool:
    if not isinstance(raw, bool):
        raise ValueError("Must be on or off.")
    return raw


def _parse_text(raw: Any) -> str:
    if not isinstance(raw, str):
        raise ValueError("Must be text.")
    if any(ord(c) < 32 or ord(c) == 127 for c in raw):
        raise ValueError("Can't contain line breaks or control characters.")
    try:
        raw.encode()
    except UnicodeEncodeError:  # half of a surrogate pair, "\ud800" in JSON
        raise ValueError("Contains a character that isn't valid text.") from None
    return raw


def _parse_list(raw: Any) -> list[str]:
    if not isinstance(raw, list):
        raise ValueError("Must be a list.")
    out: list[str] = []
    for item in raw:
        try:
            number = _parse_int(item)
        except ValueError:
            number = 0
        if number <= 0:
            raise ValueError("Every entry must be a numeric Telegram user ID.")
        if str(number) not in out:
            out.append(str(number))
    return out


_PARSERS: dict[str, Callable[[Any], Any]] = {
    "int": _parse_int,
    "float": _parse_float,
    "bool": _parse_bool,
    "text": _parse_text,
    "secret": _parse_text,
    "list": _parse_list,
}


def _host(value: str) -> str:
    if not re.fullmatch(r"(https?://)?[^\s/?#@]+/?", value):
        raise ValueError("Must be a hostname or IP address.")
    if re.fullmatch(r"(https?://)?[^:]+:\d+/?", value):
        raise ValueError("Enter only the address here; the port has its own field.")
    return value.rstrip("/")


def _listen_address(value: str) -> str:
    """No other names: looking one up could hang."""
    if value != "localhost":
        try:
            ipaddress.ip_address(value)
        except ValueError:
            raise ValueError("Must be an IP address of this machine, 0.0.0.0 or localhost.") from None
    return value


def _url(value: str) -> str:
    if not re.fullmatch(r"https?://[^\s/?#@]+(/[^\s?#]*)?", value):
        raise ValueError("Must be an address like http://192.168.1.5:32400.")
    return value.rstrip("/")


def _token(value: str) -> str:
    """Secrets sent in an HTTP header: pasted whitespace goes, ASCII only."""
    value = value.strip()
    if not value.isascii():
        raise ValueError("Can only contain plain ASCII characters.")
    return value


def _bot_token(value: str) -> str:
    value = _token(value)
    if value and not re.fullmatch(r"\d+:[\w-]+", value):
        raise ValueError("That isn't a bot token. It looks like 123456:ABC-DEF…")
    return value


def _login_password(value: str) -> str:
    if value != value.strip():
        raise ValueError("Can't start or end with a space.")
    return value


# ------------------------------------------------------------------ schema

@dataclass(frozen=True)
class Field:
    key: str
    label: str
    type: str
    default: Any
    help: str = ""
    min: float | None = None
    max: float | None = None
    unit: str | None = None
    placeholder: str | None = None
    restart: bool = False  # only read when the process starts
    clean: Callable[[str], str] | None = None  # extra check / normalization
    env_blank: Any = None  # meaning of `KEY=` in .env (None: same as absent)
    env_alias: str | None = None  # older name of the variable

    def validate(self, raw: Any) -> Any:
        """The value to save for an incoming one, or ValueError(message)."""
        value = _PARSERS[self.type](raw)
        if self.type == "text":
            value = value.strip()
            if not value:
                raise ValueError("Can't be empty. Reset it to go back to the default.")
        if self.clean:
            value = self.clean(value)
        self._check_range(value)
        return value

    def _check_range(self, value: Any) -> None:
        low, high = self.min, self.max
        if (low is not None and value < low) or (high is not None and value > high):
            raise ValueError(f"Must be between {low} and {high}.")

    def from_env(self) -> Any:
        """The environment's value, or None when it doesn't set one. Lenient:
        an unreadable value counts as unset, and ranges are only enforced for
        what is passed on to the NAS agent."""
        raw = os.environ.get(self.key)
        if self.env_alias and not (raw or "").strip():
            raw = os.environ.get(self.env_alias)
        if raw is None:
            return None
        if not raw.strip():
            return self.env_blank
        try:
            if self.type == "bool":
                return raw.strip().lower() not in ("0", "false", "no")
            if self.type == "list":
                return _parse_list([x.strip() for x in raw.split(",") if x.strip()])
            if self.type in ("int", "float"):
                value = _PARSERS[self.type](raw.strip())
                if self.key in AGENT_KEYS:
                    self._check_range(value)
                return value
        except ValueError as e:
            _warn_once(f"ignoring {self.key} from the environment: {e}")
            return None
        if self.key in ("QBIT_PASSWORD", "QNAP_PASSWORD"):
            return raw  # someone else's password: spaces may be part of it
        raw = raw.strip()
        return raw.rstrip("/") if self.clean is _url else raw


@dataclass(frozen=True)
class Group:
    id: str
    title: str
    description: str
    fields: tuple[Field, ...]
    test: bool = False


GROUPS: tuple[Group, ...] = (
    Group(
        "qbittorrent",
        "qBittorrent",
        "Connection to the qBittorrent Web UI.",
        test=True,
        fields=(
            Field("QBIT_HOST", "Host", "text", "localhost",
                  "Hostname or IP of the qBittorrent Web UI. Start it with https:// if the Web UI uses HTTPS.",
                  clean=_host),
            Field("QBIT_PORT", "Port", "int", 8080, "Port of the Web UI.", min=1, max=65535),
            Field("QBIT_USERNAME", "Username", "text", "admin"),
            Field("QBIT_PASSWORD", "Password", "secret", ""),
        ),
    ),
    Group(
        "hebits",
        "HeBits",
        "Session used to search and download from HeBits.",
        test=True,
        fields=(
            Field("HEBITS_COOKIE", "Session cookie", "secret", "",
                  "The whole Cookie request header, copied from your browser while logged in to hebits.net.",
                  clean=_token),
        ),
    ),
    Group(
        "plex",
        "Plex",
        "Server used for library scans.",
        test=True,
        fields=(
            Field("PLEX_URL", "Address", "text", "http://localhost:32400",
                  "Full address of the Plex server, with http:// and the port.", clean=_url),
            Field("PLEX_TOKEN", "Token", "secret", "",
                  "Leave empty if Plex allows this machine without auth.", clean=_token),
        ),
    ),
    Group(
        "telegram",
        "Telegram bot",
        "The bot and who may use it.",
        fields=(
            Field("BOT_TOKEN", "Bot token", "secret", "",
                  "From @BotFather. A wrong token stops the bot, and this page with it, from starting.",
                  restart=True, clean=_bot_token),
            Field("ALLOWED_USER_IDS", "Allowed user IDs", "list", [],
                  "Numeric Telegram user IDs. The bot tells anyone it rejects what their ID is.",
                  placeholder="123456789"),
        ),
    ),
    Group(
        "web",
        "Web app",
        "Where this web app is served. Changes apply after a restart.",
        fields=(
            Field("WEB_ENABLED", "Serve the web app", "bool", True,
                  "Off removes this page the next time bot.py starts. To get it back, run web.py "
                  "or remove WEB_ENABLED from data/config.json.",
                  restart=True, env_blank=False),
            Field("WEB_HOST", "Listen address", "text", "0.0.0.0",
                  "0.0.0.0 serves your whole network; 127.0.0.1 only the machine the bot runs on.",
                  restart=True, clean=_listen_address),
            Field("WEB_PORT", "Port", "int", 8765,
                  "After changing it, open the app on the new port and update WEBAPP_URL in the NAS agent's .env.",
                  min=1, max=65535, restart=True),
        ),
    ),
    Group(
        "access",
        "Passwords",
        "Logins for this web app. Changing a password logs out everyone who used the old one.",
        fields=(
            Field("ADMIN_PASSWORD", "Admin password", "secret", "",
                  "Full access. If this is empty there is no login at all: "
                  "everyone on your network is an admin.",
                  clean=_login_password, env_alias="WEB_PASSWORD"),
            Field("USER_PASSWORD", "User password", "secret", "",
                  "Limited login that only opens the pages you allow. Needs an admin password.",
                  clean=_login_password),
            Field("SETTINGS_PASSWORD", "Settings password", "secret", "",
                  "Asked for before settings can be changed. Empty means any admin can change them.",
                  clean=_login_password),
        ),
    ),
    Group(
        "cache",
        "Poster cache",
        "Posters kept on this machine.",
        fields=(
            Field("CACHE_MAX_MB", "Size limit", "float", 1024.0,
                  "The least recently used posters are removed above this. 0 means no limit.",
                  min=0, max=1_000_000, unit="MB", env_blank=0.0),
            Field("CACHE_CLEAR_HOURS", "Clear every", "float", 168.0,
                  "The whole cache is emptied this often. 0 means never.",
                  min=0, max=8760, unit="h", env_blank=0.0),
            Field("CACHE_MAX_WIDTH", "Poster width", "int", 500,
                  "Wider posters are scaled down. Applies to newly cached posters.",
                  min=50, max=4000, unit="px"),
            Field("CACHE_JPEG_QUALITY", "JPEG quality", "int", 82,
                  "Higher looks better and takes more space. Applies to newly cached posters.",
                  min=1, max=95),
        ),
    ),
    Group(
        "nas",
        "NAS page and alerts",
        "What the NAS page shows and when it alerts.",
        fields=(
            Field("AGENT_TOKEN", "Agent token", "secret", "",
                  "Shared with the NAS agent; must match AGENT_TOKEN in the agent's own .env, so "
                  "change it there too. Needs the NAS password again if one is set. Empty turns agents off.", clean=_token),
            Field("AGENT_STALE_MINUTES", "Offline after", "int", 15,
                  "Alert when the agent hasn't reported for this long. Keep it above the report interval.",
                  min=1, max=10080, unit="min"),
            Field("NAS_USAGE_ALERT_PERCENT", "Volume usage alert", "int", 90,
                  "Alert when a volume is this full.", min=1, max=100, unit="%"),
            Field("NAS_DISK_TEMP_ALERT_C", "Disk temperature alert", "int", 55,
                  "Alert when a disk is this hot.", min=1, max=100, unit="°C"),
            Field("NAS_REFRESH_TIMEOUT_SECONDS", "Refresh timeout", "int", 45,
                  "How long Refresh now waits for the agent to answer.", min=1, max=600, unit="s"),
            Field("NAS_REFRESH_POLL_SECONDS", "Refresh polling", "int", 2,
                  "How often the page looks for the answer while it waits.", min=1, max=60, unit="s"),
            Field("NAS_PAGE_RELOAD_SECONDS", "Page reload", "int", 60,
                  "How often the NAS page reloads by itself.", min=5, max=3600, unit="s"),
        ),
    ),
    Group(
        "nas_agent",
        "NAS connection",
        "How the agent next to the NAS reaches it. The agent picks changes up at its next check-in. "
        "Anything left at its default here is taken from the agent's own .env.",
        fields=(
            Field("QNAP_HOST", "NAS address", "text", "",
                  "Hostname or IP of the QNAP, as seen from the machine running the agent. "
                  "Start it with https:// to connect over HTTPS.",
                  placeholder="192.168.1.30", clean=_host),
            Field("QNAP_PORT", "Port", "int", 8080, "Port of the QNAP admin page.", min=1, max=65535),
            Field("QNAP_SSL", "Verify HTTPS certificate", "bool", False,
                  "Only matters for an https:// address. Leave off if the NAS uses its built-in "
                  "self-signed certificate."),
            Field("QNAP_USER", "Username", "text", "", "A read-only QNAP user is enough."),
            Field("QNAP_PASSWORD", "Password", "secret", "",
                  "Sent to the agent over your local network without encryption."),
            Field("INTERVAL_SECONDS", "Report every", "int", 300,
                  "Time between full reports.", min=10, max=86400, unit="s"),
            Field("CHECKIN_SECONDS", "Check in every", "int", 5,
                  "How quickly the agent notices Refresh now and changes made here.",
                  min=2, max=3600, unit="s"),
            Field("QNAP_TIMEOUT_SECONDS", "NAS timeout", "int", 20,
                  "How long the agent waits for each answer from the NAS.", min=1, max=300, unit="s"),
            Field("HTTP_TIMEOUT_SECONDS", "Web app timeout", "int", 30,
                  "How long the agent waits for each answer from this web app.", min=1, max=300, unit="s"),
        ),
    ),
)

FIELDS: dict[str, Field] = {f.key: f for g in GROUPS for f in g.fields}
AGENT_KEYS = tuple(f.key for g in GROUPS if g.id == "nas_agent" for f in g.fields)

_warned: set[str] = set()


def _warn_once(message: str) -> None:
    if message not in _warned:
        _warned.add(message)
        log.warning("%s", message)


# ------------------------------------------------------------------ store

# Every config.X read, also on the event loop, waits for this lock. Hold it for
# memory and the local file only, never for DNS or the network.
_lock = threading.RLock()
_raw: dict[str, Any] = {}  # the file as is; may hold keys of other versions
_overrides: dict[str, Any] = {}  # the known keys, validated
_signature: tuple | None = None  # of the file that was last looked at
_problem: str | None = None  # why that file couldn't be used


def _file_signature() -> tuple | None:
    try:
        st = CONFIG_PATH.stat()
    except FileNotFoundError:
        return None
    except OSError as e:
        return ("unreadable", e.errno)
    return st.st_mtime_ns, st.st_size, st.st_ino


def _read_file() -> tuple[dict, dict]:
    try:
        raw = json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
        if not isinstance(raw, dict):
            raise ValueError("not a JSON object")
    except (OSError, ValueError, RecursionError) as e:
        # the error's position info is fine to show, the content is not
        reason = e.strerror if isinstance(e, OSError) else "it isn't valid JSON"
        raise ConfigFileError(f"Can't read {CONFIG_PATH}: {reason}. Fix it, or delete it and "
                              "restart to go back to the settings in .env.") from None
    parsed = {}
    for key, value in raw.items():
        if key in FIELDS:
            try:
                parsed[key] = FIELDS[key].validate(value)
            except ValueError as e:
                raise ConfigFileError(f"Bad value for {key} in {CONFIG_PATH}: {e} Fix or remove it.") from None
    return raw, parsed


def reload(strict: bool = False) -> None:
    """Pick up a file that changed on disk (hebits_cookie.py, a hand edit).

    A file that is gone or can't be used must not silently drop the overrides,
    because ADMIN_PASSWORD may be one of them: the values already in memory
    stay. Only when starting (`strict`) does no file mean no overrides, and a
    broken one is an error.
    """
    global _raw, _overrides, _signature, _problem
    with _lock:
        signature = _file_signature()
        if signature == _signature and not strict:
            return
        _problem = None
        if signature is None:
            if strict:
                _raw, _overrides = {}, {}
            elif _raw:
                log.error("%s is gone. Keeping its settings until the next restart.", CONFIG_PATH)
            _signature = None
            return
        try:
            _raw, _overrides = _read_file()
        except ConfigFileError as e:
            if strict:
                raise
            _problem = str(e)
            log.error("%s Keeping the previous settings.", e)
        _signature = signature


def write_private(path: Path, data: bytes) -> None:
    """Atomically replace a file; mkstemp makes it readable by us only."""
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".config-", suffix=".tmp")
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    except BaseException:
        os.unlink(tmp)
        raise


def _write(raw: dict) -> None:
    try:
        data = json.dumps(raw, ensure_ascii=False, indent=1).encode()
    except (RecursionError, UnicodeEncodeError):  # ours are checked, so it's a key we don't know
        raise ConfigFileError(f"{CONFIG_PATH} has an unknown entry that can't be written back. Remove it.") from None
    write_private(CONFIG_PATH, data)


def _resolve(key: str, overrides: dict) -> tuple[Any, str]:
    field = FIELDS[key]
    if key in overrides:
        return overrides[key], SAVED
    value = field.from_env()
    return (field.default, DEFAULT) if value is None else (value, ENV)


def lookup_many(keys: Iterable[str]) -> dict[str, tuple[Any, str]]:
    """key -> (effective value, where it comes from), all of the same moment.
    Values that belong together (an address and its password) must be read in
    one call, or a change in between mixes old and new."""
    with _lock:
        reload()
        return {key: _resolve(key, _overrides) for key in keys}


def lookup(key: str) -> tuple[Any, str]:
    return lookup_many([key])[key]


def get_many(*keys: str) -> dict[str, Any]:
    return {key: value for key, (value, _) in lookup_many(keys).items()}


def get(key: str) -> Any:
    return lookup(key)[0]


def fallback(key: str) -> tuple[Any, str]:
    """What `lookup` would return without a saved value."""
    return _resolve(key, {})


@dataclass(frozen=True)
class Change:
    submitted: dict[str, Any]  # as asked for; None removes the saved value
    before: dict[str, Any]  # every effective value
    after: dict[str, Any]
    saved: frozenset[str]  # keys that have a saved value afterwards

    @property
    def changed(self) -> set[str]:
        return {k for k in self.after if self.before[k] != self.after[k]}


def _plan(values: dict[str, Any]) -> tuple[Change, dict, dict]:
    reload()
    if _problem:  # saving would wipe out somebody's hand edit
        raise ConfigFileError(_problem)
    errors: dict[str, str] = {}
    raw, overrides = dict(_raw), dict(_overrides)
    for key, value in values.items():
        if key not in FIELDS:
            errors[key] = "Unknown setting."
        elif value is None:
            raw.pop(key, None)
            overrides.pop(key, None)
        else:
            try:
                raw[key] = overrides[key] = FIELDS[key].validate(value)
            except ValueError as e:
                errors[key] = str(e)
    if errors:
        raise InvalidConfig(errors)
    before = {k: _resolve(k, _overrides)[0] for k in FIELDS}
    after = {k: _resolve(k, overrides)[0] for k in FIELDS}
    return Change(values, before, after, frozenset(overrides)), raw, overrides


def preview(values: dict[str, Any]) -> Change:
    """What `update` would do. For checks too slow to make under the lock."""
    with _lock:
        return _plan(values)[0]


def update(
    values: dict[str, Any], check: Callable[[Change], dict[str, str]] | None = None
) -> set[str]:
    """Save overrides (None removes one), all or nothing. `check` returns errors
    for combinations that aren't allowed; it runs under the lock, so it must
    not touch the network. Returns the keys whose effective value changed;
    raises InvalidConfig, ConfigFileError or OSError without changing anything."""
    global _raw, _overrides, _signature
    with _lock:
        change, raw, overrides = _plan(values)
        if check and (errors := check(change)):
            raise InvalidConfig(errors)
        if raw != _raw or (raw and _signature is None):  # the latter: the file is gone
            _write(raw)
            _raw, _overrides, _signature = raw, overrides, _file_signature()
            log.info("configuration saved: %s", ", ".join(sorted(values)))
        return change.changed


# ------------------------------------------------------------------ restart

_started: dict[str, Any] = {}


def mark_started() -> None:
    """Remember what this process starts with; raises ConfigFileError."""
    reload(strict=True)
    _started.update(get_many(*(k for k, f in FIELDS.items() if f.restart)))


def started_with(key: str) -> Any:
    """The value of a `restart` setting that this process is running with."""
    return _started[key]


def restart_pending(key: str | None = None) -> bool:
    """Whether this setting (default: any) differs from what is running."""
    if key is not None:
        return key in _started and get(key) != _started[key]
    return any(value != _started[k] for k, value in get_many(*_started).items())
