"""/api/config: everything configurable, for the admin's Settings page.

Secrets are write-only: responses only say whether one is set. The fields and
their validation live in qbit_bot.config_store; here are the rules about
combinations of values, and what has to happen right after a change."""

import logging
import socket
from typing import Any
from urllib.parse import urlsplit

import qbittorrentapi
from fastapi import APIRouter, Body, Depends, HTTPException
from fastapi.responses import JSONResponse

from qbit_bot import config, config_store
from qbit_bot.config_store import Change, InvalidConfig
from qbit_bot.hebits import hebits_whoami
from qbit_bot.plex import PlexError, plex_sections
from qbit_bot.qbit import check_connection

from . import agents, covers
from .api import (
    admin_token,
    locked_open,
    require_admin,
    require_auth,
    require_settings,
    run,
    settings_token,
)
from .ports import port_problem

log = logging.getLogger("qbit-web")

router = APIRouter(prefix="/api/config", dependencies=[Depends(require_auth)])


# ------------------------------------------------------------------ reading

def _field_json(key: str, value: Any, source: str, on_agents: set[str] | None) -> dict:
    field = config_store.FIELDS[key]
    reset_value, reset_source = config_store.fallback(key)
    out = {
        "key": field.key,
        "label": field.label,
        "help": field.help,
        "type": field.type,
        "value": value,
        "source": source,
        "restart": field.restart,
        "restart_pending": config_store.restart_pending(key),
        "reset_source": reset_source,
    }
    if field.type == "secret":
        out |= {"value": None, "is_set": bool(value), "reset_is_set": bool(reset_value)}
    else:
        out |= {"default": field.default, "reset_value": reset_value}
    if key in config_store.AGENT_KEYS:
        out["set_on_agent"] = None if on_agents is None else key in on_agents
    optional = {"min": field.min, "max": field.max, "unit": field.unit, "placeholder": field.placeholder}
    return out | {k: v for k, v in optional.items() if v is not None}


def config_json() -> dict:
    current = config_store.lookup_many(config_store.FIELDS)
    on_agents = agents.keys_set_on_agents()
    return {
        "restart_pending": config_store.restart_pending(),
        "locked_open": locked_open(),
        "groups": [
            {
                "id": g.id,
                "title": g.title,
                "description": g.description,
                "test": g.test,
                "fields": [_field_json(f.key, *current[f.key], on_agents) for f in g.fields],
            }
            for g in config_store.GROUPS
        ],
    }


@router.get("", dependencies=[Depends(require_admin)])
async def get_config():
    return config_json()


# ------------------------------------------------------------------ changing

# what may be changed while nobody needs a password for it
PASSWORDS = {"ADMIN_PASSWORD", "USER_PASSWORD", "SETTINGS_PASSWORD"}


def _require_a_password(submitted: set[str]) -> None:
    if locked_open() and not submitted <= PASSWORDS:
        raise HTTPException(
            403, "Set an admin password first — without one, anyone on your network could change these."
        )


def _nas_password_exposed(change: Change) -> str | None:
    """Whoever has the agent token gets the NAS password, so nobody may choose
    a token for a password they didn't enter: they could read it that way.
    Returns the key to complain about."""
    if not change.after["QNAP_PASSWORD"] or change.submitted.get("QNAP_PASSWORD") is not None:
        return None
    if "QNAP_PASSWORD" in change.submitted and "AGENT_TOKEN" not in change.saved:
        return None  # reset to the one in .env, and so is the token
    return next((key for key in ("AGENT_TOKEN", "QNAP_PASSWORD") if key in change.changed), None)


def check_combination(change: Change) -> dict[str, str]:
    """Refuse changes that would open the app up by accident, give away the NAS
    password, or keep the bot (and this page) from starting again."""
    errors = {}
    after, changed = change.after, change.changed

    admin, user = after["ADMIN_PASSWORD"], after["USER_PASSWORD"]
    if user and changed & {"ADMIN_PASSWORD", "USER_PASSWORD"}:
        if not admin and "ADMIN_PASSWORD" in changed:
            errors["ADMIN_PASSWORD"] = (
                "Without an admin password there is no login, so everyone on your network would be an "
                "admin. If you want that, clear the user password too."
            )
        elif not admin:
            errors["USER_PASSWORD"] = "Set an admin password first. Without one there is no login."
        elif admin == user:
            key = "USER_PASSWORD" if "USER_PASSWORD" in changed else "ADMIN_PASSWORD"
            errors[key] = "The admin and user passwords must be different."

    # bot.py doesn't start without these two (web.py runs without a token)
    if "BOT_TOKEN" in changed and not after["BOT_TOKEN"] and config_store.started_with("BOT_TOKEN"):
        errors["BOT_TOKEN"] = "The bot can't start without a token. Replace it instead."
    if "ALLOWED_USER_IDS" in changed and not after["ALLOWED_USER_IDS"] and after["BOT_TOKEN"]:
        errors["ALLOWED_USER_IDS"] = "Keep at least one user ID. The bot can't start without one."

    exposed = _nas_password_exposed(change)
    if exposed == "AGENT_TOKEN":
        errors[exposed] = "Enter the NAS password again when changing the agent token."
    elif exposed:
        errors[exposed] = "Enter the NAS password. Going back to the one in .env needs the agent token from there too."
    return errors


def check_outside(change: Change) -> dict[str, str]:
    """The checks that need more than the values themselves, and may take long."""
    errors = {}
    after, changed = change.after, change.changed

    host, port = after["WEB_HOST"], after["WEB_PORT"]
    if "WEB_HOST" in changed and (problem := port_problem(host, 0)):
        errors["WEB_HOST"] = f"{problem}."
    elif (
        "WEB_PORT" in changed
        and port != config_store.started_with("WEB_PORT")  # that one is taken by us
        and (problem := port_problem(host, port))
    ):
        errors["WEB_PORT"] = f"{problem}."

    cookie = after["HEBITS_COOKIE"]
    if cookie and change.submitted.get("HEBITS_COOKIE") is not None and not hebits_whoami(cookie):
        errors["HEBITS_COOKIE"] = (
            "HeBits doesn't recognize that session, or can't be reached. "
            "Copy the whole Cookie header while logged in."
        )
    return errors


def _save(values: dict[str, Any]) -> set[str]:
    """Raises like config_store.update."""
    change = config_store.preview(values)
    if errors := check_combination(change) or check_outside(change):
        raise InvalidConfig(errors)
    # again, because something else may have been saved in the meantime
    return config_store.update(values, check_combination)


def _refused(errors: dict[str, str]) -> JSONResponse:
    # an unknown key comes from the caller and may not even be valid text
    errors = {k.encode("utf-8", "replace").decode(): message for k, message in errors.items()}
    return JSONResponse({"detail": "Some values are not valid.", "errors": errors}, status_code=422)


@router.patch("", dependencies=[Depends(require_settings)])
async def patch_config(body: Any = Body()):
    """{"values": {KEY: value}}; null goes back to .env / the default, and ""
    for a secret saves it as empty, whatever .env says. All or nothing. While
    `locked_open` is true only the three passwords are accepted.

    Tokens are derived from the passwords, so a changed password logs everyone
    out who used it. For the caller to carry on, the answer then also has
    `session`: {"token": …} if the admin password changed and / or
    {"settings_token": …} if the settings password did, as from /api/login and
    /api/settings/unlock; "" means that none is needed anymore."""
    # parsed by hand: FastAPI's own validation errors repeat the input
    values = body.get("values") if isinstance(body, dict) else None
    if not isinstance(values, dict):
        return _refused({})
    _require_a_password(set(values))
    try:
        changed = await run(_save, values)
    except InvalidConfig as e:
        return _refused(e.errors)
    except OSError as e:
        log.error("could not save %s: %s", config_store.CONFIG_PATH, e.strerror)
        raise HTTPException(500, f"Couldn't save the settings: {e.strerror}") from None
    if "CACHE_MAX_MB" in changed:
        await run(covers.trim)

    out = config_json()
    session = {}
    if "ADMIN_PASSWORD" in changed:
        session["token"] = admin_token()
    if "SETTINGS_PASSWORD" in changed:
        session["settings_token"] = settings_token()
    return out | ({"session": session} if session else {})


# ------------------------------------------------------------------ testing

def _test_qbittorrent() -> tuple[bool, str]:
    errors, settings = qbittorrentapi.exceptions, config.QBIT
    where = f"{settings['host']}:{settings['port']}"
    unreachable = f"Can't reach qBittorrent at {where}. Is its Web UI enabled?"
    # the client retries a dead address for up to a minute; find out first
    address = urlsplit(where if "://" in where else f"//{where}")
    try:
        socket.create_connection((address.hostname, address.port), timeout=5).close()
    except OSError:
        return False, unreachable
    try:
        return True, f"Connected to {check_connection(settings)}."
    except errors.LoginFailed:
        return False, "Login failed: wrong username or password."
    except errors.Forbidden403Error:
        return False, "qBittorrent refused the login. After too many wrong passwords it blocks this machine for a while."
    except errors.HTTPError as e:
        return False, f"That address answered, but not like qBittorrent ({e.__class__.__name__})."
    except errors.APIConnectionError:
        return False, unreachable


def _test_plex() -> tuple[bool, str]:
    try:
        count = len(plex_sections())
    except PlexError as e:
        return False, str(e)
    return True, f"Connected to Plex: {count} {'library' if count == 1 else 'libraries'}."


def _test_hebits() -> tuple[bool, str]:
    cookie = config.HEBITS_COOKIE
    if not cookie:
        return False, "No cookie is set."
    user = hebits_whoami(cookie)
    if not user:
        return False, "HeBits didn't accept the cookie, or can't be reached. Copy a new one from your browser."
    return True, f"Logged in to HeBits as {user}."


_TESTS = {"qbittorrent": _test_qbittorrent, "plex": _test_plex, "hebits": _test_hebits}


@router.post("/test", dependencies=[Depends(require_settings)])
async def test_config(body: Any = Body()):
    """Try the saved connection settings of one group."""
    _require_a_password({"group"})
    group = body.get("group") if isinstance(body, dict) else None
    test = _TESTS.get(group) if isinstance(group, str) else None
    if test is None:
        raise HTTPException(422, f"group must be one of {', '.join(_TESTS)}")
    try:
        ok, message = await run(test)
    except Exception as e:  # e.g. an address the HTTP library can't make sense of
        log.warning("connection test for %s failed: %s", group, e.__class__.__name__)
        ok, message = False, f"The connection failed ({e.__class__.__name__}). Check the address."
    return {"ok": ok, "message": message}
