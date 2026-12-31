#!/usr/bin/env python3
"""QNAP monitor agent.

Runs on the machine next to the NAS (the Plex Mac), logs in to the QNAP's web
API with a user + password, reads system health, disk SMART state and volume
usage, and posts one JSON report to the torrent butler's web app every
INTERVAL_SECONDS. The web app stores the latest report, shows it on its NAS
page and alerts (Telegram + Activity) on bad disks, full volumes or silence.

The machine-local .env next to this script (or the environment) only has to say
where the web app is:
  WEBAPP_URL (e.g. http://192.168.50.20:8765), AGENT_TOKEN (same as the server),
  AGENT_NAME (qnap)
Everything else is set in the web app under Settings and arrives with each
check-in. What isn't set there is taken from the .env, then from the defaults:
  QNAP_HOST, QNAP_PORT (8080), QNAP_USER, QNAP_PASSWORD
  QNAP_SSL (0/1): verify the certificate of an https:// QNAP_HOST
  INTERVAL_SECONDS (300), CHECKIN_SECONDS (5)
  QNAP_TIMEOUT_SECONDS (20) per QNAP API call, HTTP_TIMEOUT_SECONDS (30) per
  call to the web app

Between reports the agent checks in with the web app every CHECKIN_SECONDS;
when someone presses Refresh on the NAS page, or changes the NAS connection in
Settings, it reports immediately.

  python qnap_agent.py            # run forever
  python qnap_agent.py --once     # collect once, print the report, exit
  python qnap_agent.py --once --post   # collect once, post it, exit
  python qnap_agent.py --raw      # dump the QNAP's raw volume/disk answers
"""

import argparse
import json
import logging
import os
import re
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

import requests

try:
    from dotenv import load_dotenv

    load_dotenv(Path(__file__).resolve().parent / ".env")
except ImportError:  # python-dotenv is optional
    pass

log = logging.getLogger("qnap-agent")

GOOD = {"good", "ok", "normal", "healthy", "ready"}


def env(name: str, default: str = "") -> str:
    return os.environ.get(name, default).strip()


# what the web app can set, with the values used when nobody does
DEFAULTS = {
    "QNAP_HOST": "",
    "QNAP_PORT": 8080,
    "QNAP_SSL": False,
    "QNAP_USER": "",
    "QNAP_PASSWORD": "",
    "INTERVAL_SECONDS": 300,
    "CHECKIN_SECONDS": 5,
    "QNAP_TIMEOUT_SECONDS": 20,
    "HTTP_TIMEOUT_SECONDS": 30,
}


# (lowest, highest) that make sense, as in the web app; durations outside are
# moved to the nearest one, a port outside is ignored
LIMITS = {
    "QNAP_PORT": (1, 65535),
    "INTERVAL_SECONDS": (10, 86400),
    "CHECKIN_SECONDS": (2, 3600),
    "QNAP_TIMEOUT_SECONDS": (1, 300),
    "HTTP_TIMEOUT_SECONDS": (1, 300),
}

# the settings last received from the web app and their version; sent back so
# that the NAS password isn't sent again with every check-in
_held = {"version": None, "config": None}


def merge_config(server=None) -> dict:
    """The settings to run with: the web app's, else the local environment /
    .env, else the defaults. `server` is the `config` of a check-in answer; an
    older web app sends none. Values that make no sense are skipped."""
    server = server if isinstance(server, dict) else {}
    cfg = {}
    for key, default in DEFAULTS.items():
        candidates = [server.get(key), env(key) or None, default]
        cfg[key] = next(v for v in (_convert(key, c) for c in candidates) if v is not None)
    return cfg


def local_settings() -> list:
    """The names of the settings that have a value in the local .env, so that
    the web app can say what counts where nothing is set there."""
    return [key for key in DEFAULTS if _convert(key, env(key) or None) is not None]


def _convert(key, value):
    """`value` as the type this setting has, within its limits, or None."""
    default = DEFAULTS[key]
    if isinstance(default, bool):
        return value if isinstance(value, bool) else None if value is None else value == "1"
    if isinstance(default, int):
        try:
            number = int(value)
        except (TypeError, ValueError, OverflowError):
            return None
        low, high = LIMITS[key]
        if key == "QNAP_PORT":
            return number if low <= number <= high else None
        return min(max(low, number), high)
    return value if isinstance(value, str) else None


def describe_error(e: Exception, cfg: dict) -> str:
    """Error text safe to log and report. qnapstats can put the credentials in
    a URL, and requests repeats URLs in its errors."""
    text = re.sub(r"\b(user|pwd|sid)=[^&\s'\")]*", r"\1=***", f"{e.__class__.__name__}: {e}")
    password = cfg["QNAP_PASSWORD"]
    return text.replace(password, "***") if len(password) > 3 else text


def connect(cfg: dict):
    if not cfg["QNAP_HOST"] or not cfg["QNAP_USER"]:
        raise RuntimeError(
            "the NAS connection isn't set up: enter it in the web app under Settings, "
            "or set QNAP_HOST, QNAP_USER and QNAP_PASSWORD in the agent's .env"
        )
    from qnapstats import QNAPStats  # imported here so --help works without it

    return QNAPStats(
        cfg["QNAP_HOST"],
        cfg["QNAP_PORT"],
        cfg["QNAP_USER"],
        cfg["QNAP_PASSWORD"],
        verify_ssl=cfg["QNAP_SSL"],
        timeout=cfg["QNAP_TIMEOUT_SECONDS"],
    )


def collect(cfg: dict) -> dict:
    """One report from the QNAP via python-qnapstats (Home Assistant's client).
    Connects anew every time, so changed settings need no special handling."""
    qnap = connect(cfg)
    stats = qnap.get_system_stats() or {}
    health = qnap.get_system_health()
    disks = qnap.get_smart_disk_health() or {}
    volumes = qnap.get_volumes() or {}
    statuses = volume_statuses(qnap)

    system = stats.get("system", {})
    up = stats.get("uptime", {})
    uptime_seconds = (
        up.get("days", 0) * 86400 + up.get("hours", 0) * 3600 + up.get("minutes", 0) * 60 + up.get("seconds", 0)
    )
    report = {
        "kind": "qnap",
        "ok": True,
        "error": None,
        "collected_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "system": {
            "name": system.get("name"),
            "model": system.get("model"),
            "firmware": (stats.get("firmware") or {}).get("version"),
            "health": health,
            "uptime_seconds": uptime_seconds,
            "temp_c": system.get("temp_c"),
            "cpu_percent": (stats.get("cpu") or {}).get("usage_percent"),
            "cpu_temp_c": (stats.get("cpu") or {}).get("temp_c"),
            "memory_total_mb": (stats.get("memory") or {}).get("total"),
            "memory_free_mb": (stats.get("memory") or {}).get("free"),
        },
        "disks": [],
        "volumes": [],
    }
    for key in sorted(disks, key=lambda k: int(str(k)) if str(k).isdigit() else str(k)):
        d = disks[key]
        report["disks"].append(
            {
                "slot": d.get("drive_number"),
                "model": d.get("model"),
                "serial": d.get("serial"),
                "capacity": d.get("capacity"),
                "type": d.get("type"),
                "health": d.get("health"),
                "temp_c": d.get("temp_c"),
            }
        )
    for label, v in sorted(volumes.items()):
        total, free = v.get("total_size"), v.get("free_size")
        used_percent = None
        if isinstance(total, (int, float)) and total and isinstance(free, (int, float)):
            used_percent = round((total - free) / total * 100, 1)
        report["volumes"].append(
            {
                "label": label,
                "id": v.get("id"),
                "status": statuses.get(str(v.get("id"))) or statuses.get(label) or v.get("status"),
                "total_bytes": total,
                "free_bytes": free,
                "used_percent": used_percent,
                "folders": [
                    {"name": f.get("sharename"), "used_bytes": f.get("used_size")}
                    for f in (v.get("folders") or [])
                ],
            }
        )
    return report


VOLUME_QUERY = "management/chartReq.cgi?chart_func=disk_usage&disk_select=all&include=all"
STATUS_KEYS = ("volumeStatus", "volume_status", "status", "volumeState", "state")


def volume_statuses(qnap) -> dict:
    """volume id / label -> status text, read from the same chartReq answer
    qnapstats uses for sizes (it doesn't expose the status itself). Empty
    when the firmware doesn't include one."""
    try:
        raw = qnap._get_url(VOLUME_QUERY, force_list=("volume", "volumeUse", "folder_element"))
    except Exception as e:  # noqa: BLE001 - never fail the report over this
        log.debug("volume status lookup failed: %s", e)
        return {}
    out = {}
    if not raw or not raw.get("volumeList"):
        return out
    for vol in raw["volumeList"].get("volume") or []:
        if not isinstance(vol, dict):
            continue
        status = next((str(vol[k]) for k in STATUS_KEYS if vol.get(k) not in (None, "")), None)
        if status is None:
            continue
        for key in (vol.get("volumeValue"), vol.get("volumeLabel")):
            if key not in (None, ""):
                out[str(key)] = status
    return out


def dump_raw(cfg: dict) -> None:
    """Print the QNAP's raw volume and disk answers (field names differ a bit
    between firmware versions; this is what to send when something reads
    'unknown')."""
    qnap = connect(cfg)
    raw = qnap._get_url(VOLUME_QUERY, force_list=("volume", "volumeUse", "folder_element")) or {}
    # sizes only — drop the per-folder lists, they are long and not in question
    for vol in (raw.get("volumeUseList") or {}).get("volumeUse") or []:
        vol.pop("folder_element", None)
    print(json.dumps({"volumes": raw}, indent=1, default=str, ensure_ascii=False))
    disks = qnap._get_url("disk/qsmart.cgi?func=all_hd_data", force_list=("entry",)) or {}
    print(json.dumps({"disks": disks}, indent=1, default=str, ensure_ascii=False))


def _server() -> tuple[str, dict]:
    url = env("WEBAPP_URL").rstrip("/")
    token = env("AGENT_TOKEN")
    if not url or not token:
        raise RuntimeError("WEBAPP_URL and AGENT_TOKEN must be set")
    return f"{url}/api/agents/{env('AGENT_NAME', 'qnap')}", {"X-Agent-Token": token}


def _check(r) -> None:
    """Redirects aren't followed: that would hand the agent token to whatever
    server they name."""
    if 300 <= r.status_code < 400:
        raise RuntimeError("the web app's address redirects to another one; put that one in WEBAPP_URL")
    r.raise_for_status()


def post(report: dict, cfg: dict) -> None:
    base, headers = _server()
    r = requests.post(
        f"{base}/report",
        json={"report": {**report, "local_settings": local_settings()}},
        headers=headers,
        timeout=cfg["HTTP_TIMEOUT_SECONDS"],
        allow_redirects=False,
    )
    _check(r)
    log.info("reported: %s", r.json())


def check_in(cfg: dict) -> tuple:
    """(whether someone pressed Refresh since the last report, the settings
    made in the web app — none if it is too old to send them)."""
    base, headers = _server()
    if _held["version"]:
        headers["X-Agent-Config"] = _held["version"]
    r = requests.get(
        f"{base}/poll", headers=headers, timeout=cfg["HTTP_TIMEOUT_SECONDS"], allow_redirects=False
    )
    _check(r)
    answer = r.json()
    version = str(answer.get("config_version") or "")
    # without a `config` nothing changed, or the web app is too old to send any
    if "config" in answer or not version or version != _held["version"]:
        _held.update(version=version, config=answer.get("config"))
    return bool(answer.get("refresh")), _held["config"]


def wait_for_next_report(cfg: dict) -> dict:
    """Sleep until the next report is due, checking in meanwhile. Returns early
    when a refresh was requested or the NAS connection changed. Returns the
    settings to go on with; a failed check-in keeps the current ones."""
    started = time.monotonic()
    while (left := started + cfg["INTERVAL_SECONDS"] - time.monotonic()) > 0:
        time.sleep(min(cfg["CHECKIN_SECONDS"], left))
        try:
            refresh, server = check_in(cfg)
            new = merge_config(server)
        except Exception as e:
            log.warning("check-in failed: %s", e)
            continue
        changed = [k for k in DEFAULTS if new[k] != cfg[k]]
        cfg = new
        if changed:
            log.info("settings changed in the web app: %s", ", ".join(changed))
        if refresh:
            log.info("refresh requested from the app")
        if refresh or any(k.startswith("QNAP_") for k in changed):
            break
    return cfg


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--once", action="store_true", help="collect once and exit")
    ap.add_argument(
        "--post",
        action="store_true",
        help="with --once: also post the report (exit code 1: couldn't post, 2: couldn't read the NAS)",
    )
    ap.add_argument("--raw", action="store_true", help="dump the QNAP's raw volume/disk answers and exit")
    args = ap.parse_args()
    logging.basicConfig(format="%(asctime)s %(name)s %(levelname)s %(message)s", level=logging.INFO)

    # the web app may know the NAS better than the local .env: ask before the
    # first report. Without an answer, start with what is known here.
    cfg = merge_config()
    try:
        cfg = merge_config(check_in(cfg)[1])
    except Exception as e:
        log.warning("no settings from the web app, using the local ones: %s", e)
    if args.raw:
        dump_raw(cfg)
        return 0

    while True:
        try:
            report = collect(cfg)
        except Exception as e:
            error = describe_error(e, cfg)
            log.error("collect failed: %s", error)
            report = {
                "kind": "qnap",
                "ok": False,
                "error": error,
                "collected_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
            }
        if args.once and not args.post:
            json.dump(report, sys.stdout, indent=1)
            print()
            return 0
        posted = False
        try:
            post(report, cfg)
            posted = True
        except Exception as e:
            log.error("post failed: %s", e)
        if args.once:
            return 1 if not posted else 0 if report["ok"] else 2
        cfg = wait_for_next_report(cfg)


if __name__ == "__main__":
    sys.exit(main())
