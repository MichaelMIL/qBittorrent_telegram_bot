"""Plex Media Server API: list libraries and trigger scans."""

import xml.etree.ElementTree as ET

import requests

from . import config_store


class PlexError(Exception):
    pass


def plex_request(path: str) -> requests.Response:
    """GET from the Plex server. A token is optional: without one, Plex must
    allow the bot's IP (Settings → Network → allowed-without-auth list)."""
    settings = config_store.get_many("PLEX_URL", "PLEX_TOKEN")
    url, token = settings["PLEX_URL"], settings["PLEX_TOKEN"]
    headers = {"Accept": "application/xml"}
    if token:
        headers["X-Plex-Token"] = token
    try:
        r = requests.get(f"{url}{path}", headers=headers, timeout=15, allow_redirects=False)
    except requests.RequestException as e:
        raise PlexError(f"Can't reach Plex at {url} ({e.__class__.__name__}).")
    if 300 <= r.status_code < 400:  # following it would hand the token to whoever it names
        raise PlexError(f"{url} redirects to another address. Enter that one as the Plex address.")
    if r.status_code == 401:
        if token:
            raise PlexError("Plex rejected the token (401) — check PLEX_TOKEN in Settings or .env.")
        raise PlexError(
            "Plex refused the request (401). Add this machine's IP to Plex "
            "Settings → Network → “List of IP addresses and networks that are "
            "allowed without auth” (e.g. 127.0.0.1), or set PLEX_TOKEN in Settings or .env."
        )
    if not r.ok:
        raise PlexError(f"Plex returned HTTP {r.status_code} for {path}.")
    return r


def plex_sections() -> list[dict]:
    """All libraries: [{key, title, type, refreshing}] (type: movie/show/…)."""
    r = plex_request("/library/sections")
    try:
        root = ET.fromstring(r.content)
    except ET.ParseError:
        raise PlexError("Plex returned an unreadable response — is PLEX_URL right?")
    return [
        {
            "key": d.get("key"),
            "title": d.get("title") or f"Library {d.get('key')}",
            "type": d.get("type") or "",
            "refreshing": d.get("refreshing") == "1",
        }
        for d in root.iter("Directory")
    ]


def plex_refresh(key: str) -> None:
    """Ask Plex to scan a library section for new/changed files."""
    plex_request(f"/library/sections/{key}/refresh")
