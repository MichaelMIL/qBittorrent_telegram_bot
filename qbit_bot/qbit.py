"""qBittorrent client access and live status decoration of search results."""

import contextlib
import logging
import threading

import qbittorrentapi

from . import config
from .storage import load_history, load_qbit_cache, save_qbit_cache
from .utils import normalize_name

log = logging.getLogger("qbit-bot")

_local = threading.local()


def qb() -> qbittorrentapi.Client:
    """The calling thread's logged-in client.

    Kept between calls because every login opens a new session in qBittorrent,
    and 5.3+ keeps only 15 of them, dropping the least recently used (such as
    the user's own Web UI tab). One client per thread because a client replaces
    its HTTP session when it logs in again, which it does by itself once
    qBittorrent has dropped the session. It is replaced as soon as the
    connection settings differ from the ones it was made with.
    """
    settings = config.QBIT
    client, made_with = getattr(_local, "client", (None, None))
    if client is None or made_with != settings:
        client = qbittorrentapi.Client(**settings)
        client.auth_log_in()
        _local.client = client, settings
    return client


def check_connection(settings: dict) -> str:
    """Log in with these settings (as in config.QBIT) on a client of its own and
    describe what answered. Raises qbittorrentapi's exceptions."""
    client = qbittorrentapi.Client(**settings, REQUESTS_ARGS={"timeout": 10})
    client.auth_log_in()
    try:
        return f"qBittorrent {client.app_version()} (Web API {client.app_web_api_version()})"
    finally:  # don't leave a session behind, qBittorrent keeps only a few
        with contextlib.suppress(qbittorrentapi.exceptions.APIError):
            client.auth_log_out()


class TorrentRejected(Exception):
    """qBittorrent refused to add the torrent; the message is user-facing."""


def add_torrent(**kwargs) -> str | None:
    """Add one torrent (arguments as for torrents_add) or raise TorrentRejected.

    Returns the hash qBittorrent lists it under, or None where it doesn't say
    (before 5.2, or while it is still fetching a URL).
    """
    try:
        result = qb().torrents_add(**kwargs)
    except qbittorrentapi.exceptions.Conflict409Error as e:
        raise TorrentRejected("qBittorrent rejected it. Duplicate torrent?") from e
    except qbittorrentapi.exceptions.UnsupportedMediaType415Error as e:
        raise TorrentRejected("qBittorrent rejected it: not a valid torrent file.") from e
    if isinstance(result, str):  # before 5.2: "Ok." or "Fails."
        if result != "Ok.":
            raise TorrentRejected(f"qBittorrent rejected it ({result}). Duplicate torrent?")
        return None
    if not (result.get("success_count") or result.get("pending_count")):
        raise TorrentRejected("qBittorrent rejected it. Duplicate torrent?")
    ids = result.get("added_torrent_ids")
    return ids[0] if ids else None


def get_tags(context, client=None) -> list[str]:
    """Fetch all tags and cache them so callback data can use indices."""
    client = client or qb()
    tags = sorted(client.torrents_tags())
    context.bot_data["tags"] = tags
    return tags


def get_categories(context, client=None) -> list[str]:
    """Fetch all categories and cache them so callback data can use indices."""
    client = client or qb()
    cats = sorted(client.torrents_categories())
    context.bot_data["cats"] = cats
    return cats


def fetch_qbit_torrents():
    """Live torrent list from qBittorrent; refreshes the on-disk snapshot too."""
    torrents = qb().torrents_info()
    save_qbit_cache(torrents)
    return torrents


def decorate_local_status(groups: list[dict]) -> None:
    """Mark releases that exist in qBittorrent with their live state.

    Matching is by info-hash for bot-added torrents (history.json) and by
    normalized release name for everything else in qBittorrent. Sets
    t["local"] to ("done",) | ("dl", progress) | ("gone",) | ("hist",) —
    "gone" = bot-added but no longer in the client, "hist" = bot-added and
    the client is unreachable.
    """
    history = load_history()
    torrents = [t for g in groups for t in g["torrents"]]
    if not torrents:
        return
    by_hash = by_name = None
    try:
        qbit_torrents = fetch_qbit_torrents()
    except Exception as e:
        log.warning("qBittorrent unreachable, using cached snapshot: %s", e)
        qbit_torrents = load_qbit_cache()
    if qbit_torrents is not None:
        by_hash = {q.hash: q for q in qbit_torrents}
        by_name = {normalize_name(q.name): q for q in qbit_torrents}
    for t in torrents:
        entry = history.get(str(t["id"]))
        if by_hash is None:
            if entry:
                t["local"] = ("hist",)
            continue
        qt = by_hash.get(entry["hash"]) if entry else None
        if qt is None:
            qt = by_name.get(normalize_name(t["title"]))
        if qt is not None:
            t["local"] = ("done",) if qt.progress >= 1 else ("dl", qt.progress)
        elif entry:
            t["local"] = ("gone",)
