"""Configuration, paths, and constants. Importing this module configures logging
and migrates legacy data files from the project root into data/."""

import logging
import os
from pathlib import Path

from dotenv import load_dotenv

from . import config_store
from .config_store import BASE_DIR, DATA_DIR

load_dotenv(BASE_DIR / ".env")

HEBITS_URL = "https://hebits.net"


def __getattr__(name: str):
    """Configurable values (the keys in config_store.FIELDS) are looked up on
    every use, so changes saved from the web app apply right away. Always write
    `config.X`: `from .config import X` would keep a copy that goes stale."""
    if name == "QBIT":  # keyword arguments for qbittorrentapi.Client
        values = config_store.get_many("QBIT_HOST", "QBIT_PORT", "QBIT_USERNAME", "QBIT_PASSWORD")
        return dict(
            host=values["QBIT_HOST"],
            port=values["QBIT_PORT"],
            username=values["QBIT_USERNAME"],
            password=values["QBIT_PASSWORD"],
            VERIFY_WEBUI_CERTIFICATE=False,
        )
    if name == "ALLOWED_USER_IDS":
        return {int(x) for x in config_store.get(name)}
    if name in config_store.FIELDS:
        return config_store.get(name)
    raise AttributeError(f"module {__name__!r} has no attribute {name!r}")


WEB_BUILD_DIR = BASE_DIR / "webapp" / "build" / "web"

PAGE_SIZE = 8
SEARCH_RESULTS = 10

DEFAULT_SETTINGS = {
    "qbit_refresh_hours": 3,
    "fav_check_hours": 3,
    "watch_poll_seconds": 30,   # completion-watch polling
    "stall_alert_hours": 6,     # 0 = stuck-download alerts off
    "auto_plex_scan": False,    # scan Plex automatically after a download
    "plex_map": {},             # qBittorrent category -> Plex section key
    # pages a "user" login may open (admin sets these in Settings)
    "user_pages": {
        "browse": True,
        "search": True,
        "add": True,        # may add releases to qBittorrent
        "library": False,
        "favorites": False,
        "activity": False,
        "plex": False,
        "nas": False,
    },
}
USER_PAGE_KEYS = ("browse", "search", "add", "library", "favorites", "activity", "plex", "nas")
INTERVAL_CHOICES = (1, 2, 3, 6, 12, 24)
WATCH_POLL_CHOICES = (15, 30, 60, 120)
STALL_ALERT_CHOICES = (0, 3, 6, 12, 24)

# runtime state lives in data/; move any legacy files from the project root
DATA_DIR.mkdir(exist_ok=True)
for _name in ("history.json", "favorites.json", "qbit_cache.json", "bot_settings.json"):
    _old, _new = BASE_DIR / _name, DATA_DIR / _name
    if _old.exists() and not _new.exists():
        _old.rename(_new)

HISTORY_PATH = str(DATA_DIR / "history.json")
FAVORITES_PATH = str(DATA_DIR / "favorites.json")
QBIT_CACHE_PATH = str(DATA_DIR / "qbit_cache.json")
SETTINGS_PATH = str(DATA_DIR / "bot_settings.json")
WATCH_PATH = str(DATA_DIR / "watch.json")
SERIES_DEFAULTS_PATH = str(DATA_DIR / "series_defaults.json")
NOTIFIED_PATH = str(DATA_DIR / "notified.json")
EVENTS_PATH = str(DATA_DIR / "events.json")
AGENTS_PATH = str(DATA_DIR / "agents.json")
COVERS_DIR = Path(os.environ.get("COVERS_DIR") or DATA_DIR / "covers")

logging.basicConfig(
    format="%(asctime)s %(name)s %(levelname)s %(message)s", level=logging.INFO
)
logging.getLogger("httpx").setLevel(logging.WARNING)

try:
    config_store.mark_started()
except config_store.ConfigFileError as e:
    raise SystemExit(str(e)) from None
