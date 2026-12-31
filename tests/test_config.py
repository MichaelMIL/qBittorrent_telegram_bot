"""Configuration from the web app: the store, /api/config, live application,
and the NAS agent's side of it."""

import asyncio
import importlib.util
import json
import logging
import os
import socket
import stat
import subprocess
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path
from types import SimpleNamespace

import pytest
import requests
from fake_qbittorrent import FakeQbittorrent

from qbit_bot import config, config_store, handlers, hebits, jobs, plex
from qbit_bot.config_store import ConfigFileError, InvalidConfig
from qbit_web import agents, api as api_module, config_api, covers
from qbit_web.ports import port_problem

ROOT = Path(__file__).resolve().parent.parent
SECRETS = [k for k, f in config_store.FIELDS.items() if f.type == "secret"]


@pytest.fixture(autouse=True)
def clean(monkeypatch):
    """No saved overrides and nothing from a developer's .env."""
    for key in config_store.FIELDS:
        if key != "ALLOWED_USER_IDS":  # conftest's
            monkeypatch.delenv(key, raising=False)
    forget_saved()
    yield
    forget_saved()


def forget_saved():
    config_store.CONFIG_PATH.unlink(missing_ok=True)
    config_store.reload(strict=True)


@pytest.fixture
def open_web():
    """The API without a qBittorrent behind it, and without any password."""
    from fastapi.testclient import TestClient

    from qbit_web.server import create_app

    with TestClient(create_app(run_jobs=False)) as client:
        yield client


@pytest.fixture
def web(open_web, monkeypatch):
    """The same with a password, and logged in as admin."""
    log_in(open_web, monkeypatch)
    return open_web


def log_in(client, monkeypatch) -> None:
    monkeypatch.setenv("ADMIN_PASSWORD", "test-admin-pw")
    client.headers.update(bearer(api_module.admin_token()))


def field(body: dict, key: str) -> dict:
    return next(f for g in body["groups"] for f in g["fields"] if f["key"] == key)


def patch(client, values: dict, **headers):
    return client.patch("/api/config", json={"values": values}, headers=headers)


def bearer(token: str) -> dict:
    return {"Authorization": f"Bearer {token}"}


def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


# ------------------------------------------------------------------ store


def test_precedence(monkeypatch):
    assert config_store.lookup("PLEX_URL") == ("http://localhost:32400", "default")
    monkeypatch.setenv("PLEX_URL", "http://env:1/")
    assert config_store.lookup("PLEX_URL") == ("http://env:1", "env")
    config_store.update({"PLEX_URL": "http://saved:2/"})
    assert config_store.lookup("PLEX_URL") == ("http://saved:2", "saved")
    assert config.PLEX_URL == "http://saved:2"
    config_store.update({"PLEX_URL": None})
    assert config_store.lookup("PLEX_URL") == ("http://env:1", "env")
    assert json.loads(config_store.CONFIG_PATH.read_text()) == {}


def test_environment_keeps_its_old_meaning(monkeypatch):
    for key, value, expected in [
        ("WEB_ENABLED", "", False),
        ("WEB_ENABLED", "no", False),
        ("WEB_ENABLED", "1", True),
        ("CACHE_MAX_MB", "", 0),
        ("CACHE_CLEAR_HOURS", "12.5", 12.5),
        ("QBIT_PASSWORD", " spaces ", " spaces "),
        ("ALLOWED_USER_IDS", "5, 6,", {5, 6}),
        ("CACHE_MAX_WIDTH", "nonsense", 500),  # used to be a crash at startup
    ]:
        monkeypatch.setenv(key, value)
        assert getattr(config, key) == expected
    monkeypatch.setenv("ADMIN_PASSWORD", "")
    monkeypatch.setenv("WEB_PASSWORD", "old-name")
    assert config.ADMIN_PASSWORD == "old-name"


def test_empty_secret_overrides_the_environment(monkeypatch):
    monkeypatch.setenv("PLEX_TOKEN", "from-env")
    config_store.update({"PLEX_TOKEN": ""})
    assert config_store.lookup("PLEX_TOKEN") == ("", "saved")


def test_file_is_private_and_written_atomically(monkeypatch):
    config_store.update({"QBIT_PASSWORD": "one"})
    assert stat.S_IMODE(config_store.CONFIG_PATH.stat().st_mode) == 0o600

    def fail(*_):
        raise OSError(28, "No space left on device")

    with monkeypatch.context() as m:
        m.setattr(os, "replace", fail)
        with pytest.raises(OSError):
            config_store.update({"QBIT_PASSWORD": "two"})
    assert config.QBIT["password"] == "one"
    assert json.loads(config_store.CONFIG_PATH.read_text()) == {"QBIT_PASSWORD": "one"}
    assert not list(config.DATA_DIR.glob(".config-*"))


def test_file_changed_by_someone_else_is_picked_up():
    config_store.update({"QBIT_PORT": 1})
    config_store.CONFIG_PATH.write_text('{"QBIT_PORT": 4321, "FROM_THE_FUTURE": 1}')
    assert config.QBIT["port"] == 4321
    config_store.update({"QBIT_HOST": "nas"})  # and keeps what it doesn't know
    assert json.loads(config_store.CONFIG_PATH.read_text())["FROM_THE_FUTURE"] == 1


@pytest.mark.parametrize("content", ["{broken", "[]", '{"ADMIN_PASSWORD": 1}'])
def test_broken_file_never_drops_the_admin_password(content, caplog):
    config_store.update({"ADMIN_PASSWORD": "s3cret-admin"})
    config_store.CONFIG_PATH.write_text(content)
    assert config.ADMIN_PASSWORD == "s3cret-admin"
    assert "s3cret-admin" not in caplog.text
    with pytest.raises(ConfigFileError):  # and doesn't start without it
        config_store.reload(strict=True)


def test_every_field_is_reachable_and_described():
    for key, f in config_store.FIELDS.items():
        getattr(config, key)
        assert f.label
        assert key not in vars(config), "a module attribute would hide saved changes"
    assert "QBIT" not in vars(config)


# ------------------------------------------------------------------ reading


def test_get_config_shape(web, monkeypatch):
    monkeypatch.setenv("QBIT_HOST", "10.0.0.1")
    body = web.get("/api/config").json()
    assert body["restart_pending"] is False
    assert [g["id"] for g in body["groups"]] == [
        "qbittorrent", "hebits", "plex", "telegram", "web", "access", "cache", "nas", "nas_agent",
    ]  # fmt: skip
    assert {g["id"] for g in body["groups"] if g["test"]} == set(config_api._TESTS)
    host = field(body, "QBIT_HOST")
    assert (host["value"], host["default"], host["source"]) == ("10.0.0.1", "localhost", "env")
    port = field(body, "WEB_PORT")
    assert (port["min"], port["max"], port["restart"]) == (1, 65535, True)
    assert field(body, "ALLOWED_USER_IDS")["value"] == ["1"]
    for g in body["groups"]:
        for f in g["fields"]:
            assert {"key", "label", "help", "type", "value", "source", "restart"} <= set(f)
            assert ("is_set" in f) == (f["type"] == "secret") == ("default" not in f)


def test_secrets_are_never_returned_or_logged(web, caplog):
    caplog.set_level(logging.DEBUG)
    values = {k: f"tops3cret{i}" for i, k in enumerate(SECRETS)} | {"BOT_TOKEN": "123:tops3cret"}
    config_store.update(values)
    token = web.post("/api/login", json={"password": values["ADMIN_PASSWORD"]}).json()["token"]
    unlock = web.post(
        "/api/settings/unlock", json={"password": values["SETTINGS_PASSWORD"]}, headers=bearer(token)
    ).json()["token"]
    headers = {**bearer(token), "X-Settings-Token": unlock}
    answers = [
        web.get("/api/config", headers=headers),
        web.get("/api/status", headers=headers),
        web.get("/api/settings", headers=headers),
        web.get("/api/nas", headers=headers),
        patch(web, {"PLEX_TOKEN": "tops3cret-new"}, **headers),
        patch(web, {"BOT_TOKEN": "tops3cret-bad", "QBIT_PASSWORD": "tops3cret\n"}, **headers),
        web.patch("/api/config", json={"values": "tops3cret"}, headers=headers),
        web.patch("/api/config", json="tops3cret", headers=headers),
    ]
    assert [a.status_code for a in answers] == [200] * 5 + [422] * 3
    for a in answers:
        assert "tops3cret" not in a.text
    for key in SECRETS:
        f = field(answers[0].json(), key)
        assert (f["value"], f["is_set"], f["source"]) == (None, True, "saved")
    assert "tops3cret" not in caplog.text


# ------------------------------------------------------------------ changing


@pytest.mark.parametrize(
    ("key", "value", "message"),
    [
        ("QBIT_PORT", 70000, "between 1 and 65535"),
        ("QBIT_PORT", True, "whole number"),
        ("QBIT_PORT", 1.5, "whole number"),
        ("QBIT_PORT", "x", "whole number"),
        ("CACHE_MAX_MB", "nan", "a number"),
        ("CACHE_MAX_MB", -1, "between"),
        ("WEB_ENABLED", "yes", "on or off"),
        ("QBIT_HOST", "", "empty"),
        ("QBIT_HOST", 5, "text"),
        ("QBIT_HOST", "two words", "hostname"),
        ("QBIT_HOST", "10.0.0.1:8080", "own field"),
        ("PLEX_URL", "nas:32400", "like http://"),
        ("ALLOWED_USER_IDS", ["1", "bob"], "numeric"),
        ("ALLOWED_USER_IDS", "1", "list"),
        ("ALLOWED_USER_IDS", ["-5"], "numeric"),
        ("HEBITS_COOKIE", "a=1\r\nX: y", "line breaks"),
        ("AGENT_TOKEN", "סוד", "ASCII"),
        ("BOT_TOKEN", "hello", "isn't a bot token"),
        ("ADMIN_PASSWORD", " x", "space"),
        ("NOPE", 1, "Unknown setting"),
    ],
)
def test_invalid_values(web, key, value, message):
    res = patch(web, {"PLEX_URL": "http://ok:1", key: value})
    assert res.status_code == 422
    assert res.json()["detail"] == "Some values are not valid."
    assert list(res.json()["errors"]) == [key]
    assert message in res.json()["errors"][key]
    assert not config_store.CONFIG_PATH.exists()  # nothing was saved


def test_patch_answers_with_the_new_config(web):
    body = patch(web, {"QBIT_HOST": " 10.0.0.9 ", "NAS_DISK_TEMP_ALERT_C": 60}).json()
    assert field(body, "QBIT_HOST")["value"] == "10.0.0.9"
    assert field(body, "QBIT_HOST")["source"] == "saved"
    assert body == web.get("/api/config").json()
    assert web.get("/api/nas").json()["thresholds"]["disk_temp_c"] == 60
    body = patch(web, {"QBIT_HOST": None}).json()
    assert field(body, "QBIT_HOST")["source"] != "saved"


def test_who_may_use_it(web):
    config_store.update({"ADMIN_PASSWORD": "admin-pw", "USER_PASSWORD": "user-pw"})
    del web.headers["Authorization"]
    calls = [
        lambda **h: web.get("/api/config", headers=h),
        lambda **h: patch(web, {"QBIT_PORT": 1}, **h),
        lambda **h: web.post("/api/config/test", json={"group": "hebits"}, headers=h),
    ]
    assert [c().status_code for c in calls] == [401] * 3

    user = bearer(web.post("/api/login", json={"password": "user-pw"}).json()["token"])
    assert [c(**user).status_code for c in calls] == [403] * 3
    assert web.get("/api/status", headers=user).status_code == 200

    admin = bearer(web.post("/api/login", json={"password": "admin-pw"}).json()["token"])
    assert [c(**admin).status_code for c in calls] == [200] * 3

    config_store.update({"SETTINGS_PASSWORD": "lock-pw"})
    assert [c(**admin).status_code for c in calls] == [200, 403, 403]
    unlock = web.post("/api/settings/unlock", json={"password": "lock-pw"}, headers=admin).json()["token"]
    assert [c(**admin, **{"X-Settings-Token": unlock}).status_code for c in calls] == [200] * 3


def test_changing_the_passwords(open_web):
    web = open_web
    # none -> set: the caller, who had no token, gets one
    res = patch(web, {"ADMIN_PASSWORD": "first", "USER_PASSWORD": "user-pw"})
    first = bearer(res.json()["session"]["token"])
    user = bearer(web.post("/api/login", json={"password": "user-pw"}).json()["token"])
    assert web.get("/api/config").status_code == 401
    assert web.get("/api/config", headers=first).status_code == 200

    # changed: old sessions end, the caller goes on, users aren't affected
    res = patch(web, {"ADMIN_PASSWORD": "סיסמה"}, **first)
    second = bearer(res.json()["session"]["token"])
    assert web.get("/api/config", headers=first).status_code == 401
    assert web.get("/api/config", headers=second).status_code == 200
    assert web.get("/api/status", headers=user).status_code == 200
    assert web.post("/api/login", json={"password": "first"}).status_code == 401
    assert web.post("/api/login", json={"password": "סיסמה"}).json()["role"] == "admin"

    res = patch(web, {"USER_PASSWORD": "user-2"}, **second)
    assert "session" not in res.json()
    assert web.get("/api/status", headers=user).status_code == 401

    # locking the settings hands the caller the key
    res = patch(web, {"SETTINGS_PASSWORD": "lock"}, **second)
    key = res.json()["session"]["settings_token"]
    assert patch(web, {"QBIT_PORT": 1}, **second).status_code == 403
    assert patch(web, {"QBIT_PORT": 1}, **second, **{"X-Settings-Token": key}).status_code == 200


def test_no_accidentally_open_app(open_web):
    web = open_web
    config_store.update({"ADMIN_PASSWORD": "admin-pw", "USER_PASSWORD": "user-pw"})
    admin = bearer(web.post("/api/login", json={"password": "admin-pw"}).json()["token"])
    for value in ("", None):
        res = patch(web, {"ADMIN_PASSWORD": value}, **admin)
        assert (res.status_code, list(res.json()["errors"])) == (422, ["ADMIN_PASSWORD"])
    res = patch(web, {"USER_PASSWORD": "admin-pw"}, **admin)  # would make users admins
    assert "different" in res.json()["errors"]["USER_PASSWORD"]
    # deliberate: both
    res = patch(web, {"ADMIN_PASSWORD": "", "USER_PASSWORD": ""}, **admin)
    assert res.json()["session"] == {"token": ""}
    assert web.get("/api/auth").json()["required"] is False
    res = patch(web, {"USER_PASSWORD": "useless"})
    assert "admin password first" in res.json()["errors"]["USER_PASSWORD"]


def test_the_bot_can_start_again(web, monkeypatch):
    monkeypatch.setenv("BOT_TOKEN", "1:a")
    monkeypatch.setitem(config_store._started, "BOT_TOKEN", "1:a")
    assert list(patch(web, {"BOT_TOKEN": ""}).json()["errors"]) == ["BOT_TOKEN"]
    assert list(patch(web, {"ALLOWED_USER_IDS": []}).json()["errors"]) == ["ALLOWED_USER_IDS"]
    assert list(patch(web, {"WEB_HOST": "203.0.113.7"}).json()["errors"]) == ["WEB_HOST"]
    with socket.socket() as taken:
        taken.bind(("0.0.0.0", 0))
        taken.listen()
        res = patch(web, {"WEB_PORT": taken.getsockname()[1]})
    assert "already in use" in res.json()["errors"]["WEB_PORT"]


def test_restart_pending(web):
    port = config_store.started_with("WEB_PORT")
    body = patch(web, {"WEB_PORT": free_port()}).json()
    assert body["restart_pending"] is True
    assert web.get("/api/status").json()["restart_pending"] is True
    assert patch(web, {"WEB_PORT": port}).json()["restart_pending"] is False
    assert patch(web, {"BOT_TOKEN": "1:abc"}).json()["restart_pending"] is True
    assert web.get("/api/status").json()["telegram"] is False  # not running yet
    assert patch(web, {"BOT_TOKEN": None, "QBIT_PORT": 5}).json()["restart_pending"] is False


# ------------------------------------------------------------------ live


def test_qbittorrent_connection_applies_to_the_next_call(server, api, monkeypatch):
    log_in(api, monkeypatch)
    other = FakeQbittorrent(server.version)
    try:
        server.seed("old")
        other.seed("new")
        other.password = "other-pw"

        def names():
            return [t["name"] for t in api.get("/api/torrents").json()["torrents"]]

        assert names() == ["old"]
        assert patch(api, {"QBIT_PORT": other.port, "QBIT_PASSWORD": "other-pw"}).status_code == 200
        assert [names() for _ in range(20)] == [["new"]] * 20  # on every worker thread
        assert api.get("/api/status").json()["qbit"] == f"127.0.0.1:{other.port}"
        patch(api, {"QBIT_PORT": None, "QBIT_PASSWORD": None})
        assert names() == ["old"]
    finally:
        other.close()


def test_plex_settings_apply_live(monkeypatch):
    calls = []

    def get(url, headers, timeout, **_):
        calls.append((url, headers.get("X-Plex-Token")))
        return SimpleNamespace(ok=True, status_code=200, content=b"<x/>")

    monkeypatch.setattr(plex.requests, "get", get)
    plex.plex_sections()
    config_store.update({"PLEX_URL": "http://plex:1", "PLEX_TOKEN": "tok"})
    plex.plex_sections()
    assert calls == [
        ("http://localhost:32400/library/sections", None),
        ("http://plex:1/library/sections", "tok"),
    ]


def test_cookie_has_one_home(web, monkeypatch):
    monkeypatch.setattr(api_module, "hebits_whoami", lambda c: "me" if c == "a=1" else None)
    assert web.put("/api/cookie", json={"cookie": "a=1"}).status_code == 200
    assert config.HEBITS_COOKIE == "a=1"
    assert field(web.get("/api/config").json(), "HEBITS_COOKIE")["source"] == "saved"
    config_store.update({"HEBITS_COOKIE": "b=2"})
    assert web.get("/api/cookie").json() == {"configured": True, "valid": False, "user": None}
    hebits.save_hebits_cookie("a=1")  # what Telegram's /cookie calls
    assert web.get("/api/cookie").json()["valid"] is True


def test_allowed_users_apply_live():
    seen = []

    @handlers.restricted
    async def handler(update, context):
        seen.append(update.effective_user.id)

    update = SimpleNamespace(effective_user=SimpleNamespace(id=7), callback_query=None, message=None)
    asyncio.run(handler(update, None))
    assert seen == []
    config_store.update({"ALLOWED_USER_IDS": ["7", "8"]})
    asyncio.run(handler(update, None))
    assert seen == [7]
    # 1 was removed since the download was added; -100 is a group chat
    assert jobs.watch_recipients({"chat_ids": [1, 7, -100]}) == [7, -100]
    assert sorted(jobs.watch_recipients({"chat_ids": [1]})) == [7, 8]


def test_cache_limits_apply_live(web, monkeypatch):
    monkeypatch.setattr(covers, "fetch_cover", lambda _: b"\xff\xd8" + b"x" * 200_000)
    covers.clear()
    for i in range(3):
        covers.get(f"http://x/{i}")
    assert covers.stats()["covers"] == 3
    patch(web, {"CACHE_MAX_MB": 0.25})
    assert covers.stats()["covers"] == 1

    async def sweep():
        monkeypatch.setattr(covers, "SWEEP_POLL_SECONDS", 0.01)
        config_store.update({"CACHE_CLEAR_HOURS": 0})
        task = asyncio.create_task(covers.sweeper())
        long_ago = datetime.now(timezone.utc) - timedelta(hours=5)
        (config.COVERS_DIR / covers._CLEARED_MARK).write_text(long_ago.isoformat())
        await asyncio.sleep(0.1)
        before = covers.stats()["covers"]  # 0 = never
        config_store.update({"CACHE_CLEAR_HOURS": 4})
        await asyncio.sleep(0.2)
        task.cancel()
        return before, covers.stats()["covers"]

    assert asyncio.run(sweep()) == (1, 0)


# ------------------------------------------------------------------ testing


def test_testing_qbittorrent(server, api, monkeypatch):
    log_in(api, monkeypatch)
    def test():
        res = api.post("/api/config/test", json={"group": "qbittorrent"})
        assert res.status_code == 200
        return res.json()

    result = test()
    assert result["ok"] is True
    assert result["message"].startswith(f"Connected to qBittorrent v{server.version}.0 (Web API 2.")
    assert server.sessions == []  # it logged out again
    patch(api, {"QBIT_PASSWORD": "wrong"})
    assert test() == {"ok": False, "message": "Login failed: wrong username or password."}
    patch(api, {"QBIT_PORT": free_port()})
    assert test()["ok"] is False
    assert "Can't reach qBittorrent" in test()["message"]


def test_testing_the_others(web, monkeypatch):
    def test(group):
        return web.post("/api/config/test", json={"group": group})

    patch(web, {"PLEX_URL": f"http://127.0.0.1:{free_port()}"})
    assert test("plex").status_code == 200
    assert "Can't reach Plex" in test("plex").json()["message"]
    monkeypatch.setattr(config_api, "plex_sections", lambda: [{}, {}])
    assert test("plex").json() == {"ok": True, "message": "Connected to Plex: 2 libraries."}

    assert test("hebits").json() == {"ok": False, "message": "No cookie is set."}
    monkeypatch.setattr(config_api, "hebits_whoami", lambda _: "me")
    patch(web, {"HEBITS_COOKIE": "a=1"})
    assert test("hebits").json() == {"ok": True, "message": "Logged in to HeBits as me."}

    def odd():
        raise ValueError("s3cret")

    monkeypatch.setitem(config_api._TESTS, "plex", odd)
    assert test("plex").status_code == 200
    assert "s3cret" not in test("plex").text
    assert test("cache").status_code == 422


# ------------------------------------------------------------------ starting


def test_port_problem():
    with socket.socket() as taken:
        taken.bind(("127.0.0.1", 0))
        taken.listen()
        port = taken.getsockname()[1]
        assert port_problem("127.0.0.1", port) == f"Port {port} is already in use"
    assert port_problem("127.0.0.1", port) is None
    assert "can't listen on 203.0.113.7" in port_problem("203.0.113.7", 0)


@pytest.mark.parametrize("script", ["bot.py", "web.py"])
def test_port_in_use_is_one_line(script, tmp_path):
    with socket.socket() as taken:
        taken.bind(("127.0.0.1", 0))
        taken.listen()
        port = taken.getsockname()[1]
        env = {**os.environ, "DATA_DIR": str(tmp_path), "BOT_TOKEN": "1:a",
               "WEB_HOST": "127.0.0.1", "WEB_PORT": str(port)}  # fmt: skip
        done = subprocess.run(
            [sys.executable, str(ROOT / script)], env=env, capture_output=True, text=True, timeout=60
        )
    assert done.returncode == 1
    assert done.stderr.strip() == f"Port {port} is already in use — is another copy of the bot running?"


def test_broken_config_file_stops_the_start(tmp_path):
    (tmp_path / "config.json").write_text('{"ADMIN_PASSWORD": "s3cret"')
    env = {**os.environ, "DATA_DIR": str(tmp_path)}
    done = subprocess.run(
        [sys.executable, str(ROOT / "web.py")], env=env, capture_output=True, text=True, timeout=60
    )
    assert done.returncode == 1
    assert "it isn't valid JSON" in done.stderr
    assert "Traceback" not in done.stderr
    assert "s3cret" not in done.stderr


# ------------------------------------------------------------------ NAS agent


@pytest.fixture
def agent(monkeypatch):
    spec = importlib.util.spec_from_file_location("qnap_agent", ROOT / "agent" / "qnap_agent.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    for key in module.DEFAULTS:
        monkeypatch.delenv(key, raising=False)
    monkeypatch.setenv("WEBAPP_URL", "http://web")
    monkeypatch.setenv("AGENT_TOKEN", "agent-tok")
    return module


@pytest.fixture
def agent_http(agent, web, monkeypatch):
    """The agent's HTTP calls, answered by the real API."""

    def call(method):
        def send(url, headers, timeout, allow_redirects, **kwargs):
            assert not allow_redirects
            res = getattr(web, method)(url.removeprefix("http://web"), headers=headers, **kwargs)
            out = requests.Response()
            out.status_code, out._content = res.status_code, res.content
            return out

        return send

    monkeypatch.setattr(agent.requests, "get", call("get"))
    monkeypatch.setattr(agent.requests, "post", call("post"))
    config_store.update({"AGENT_TOKEN": "agent-tok"})
    return agent


def test_agent_defaults_match_the_server(agent):
    assert agent.DEFAULTS.keys() == set(config_store.AGENT_KEYS)
    for key, default in agent.DEFAULTS.items():
        assert default == config_store.FIELDS[key].default


def test_agent_merge(agent, monkeypatch):
    assert agent.merge_config() == agent.DEFAULTS
    monkeypatch.setenv("QNAP_HOST", "local")
    monkeypatch.setenv("QNAP_PORT", "")  # blank: not set
    monkeypatch.setenv("QNAP_SSL", "1")
    monkeypatch.setenv("QNAP_PASSWORD", "local-pw")
    monkeypatch.setenv("CHECKIN_SECONDS", "7")
    local = agent.merge_config()
    assert (local["QNAP_HOST"], local["QNAP_PORT"], local["QNAP_SSL"]) == ("local", 8080, True)
    for nothing in (None, {}, "junk", {"QNAP_HOST": None, "CHECKIN_SECONDS": "x", "OTHER": 1}):
        assert agent.merge_config(nothing) == local
    server = {"QNAP_HOST": "10.0.0.5", "QNAP_PORT": 443, "QNAP_SSL": False, "QNAP_PASSWORD": "new pw "}
    assert agent.merge_config(server) == {**local, **server}


def test_poll_carries_what_is_set_here(web):
    config_store.update({"AGENT_TOKEN": "tok"})
    headers = {"X-Agent-Token": "tok"}
    assert web.get("/api/agents/qnap/poll", headers=headers).json()["config"] == {}
    # equal to the default still counts: the agent's .env may say otherwise
    patch(web, {"QNAP_HOST": "10.0.0.5", "QNAP_PASSWORD": "nas-pw", "QNAP_PORT": 8080, "QNAP_SSL": False})
    assert web.get("/api/agents/qnap/poll", headers=headers).json()["config"] == {
        "QNAP_HOST": "10.0.0.5", "QNAP_PORT": 8080, "QNAP_SSL": False, "QNAP_PASSWORD": "nas-pw",
    }  # fmt: skip
    for bad in ({}, {"X-Agent-Token": "no"}, {"X-Agent-Token": "\u00e9".encode("latin-1")}):
        res = web.get("/api/agents/qnap/poll", headers=bad)
        assert (res.status_code, "nas-pw" in res.text) == (401, False)


def test_agent_token_applies_live(web):
    assert web.get("/api/agents/qnap/poll").status_code == 503
    patch(web, {"AGENT_TOKEN": "one"})
    assert web.get("/api/agents/qnap/poll", headers={"X-Agent-Token": "one"}).status_code == 200
    patch(web, {"AGENT_TOKEN": "two"})
    assert web.get("/api/agents/qnap/poll", headers={"X-Agent-Token": "one"}).status_code == 401


def test_agent_runs_on_settings_from_the_web_app(agent_http, web, monkeypatch, caplog):
    """From the first report on, and changes reach it without a restart."""
    caplog.set_level(logging.INFO)
    agent = agent_http
    monkeypatch.setenv("QNAP_HOST", "old-nas")
    patch(web, {"QNAP_HOST": "nas-1", "QNAP_USER": "u", "QNAP_PASSWORD": "nas-pw-1"})
    hosts, sleeps = [], []

    def collect(cfg):
        hosts.append((cfg["QNAP_HOST"], cfg["QNAP_PASSWORD"]))
        if len(hosts) == 3:
            raise KeyboardInterrupt
        return {"kind": "qnap", "ok": True}

    def sleep(seconds):
        sleeps.append(seconds)
        if len(sleeps) == 2:
            patch(web, {"CHECKIN_SECONDS": 9})  # applies without a report
        if len(sleeps) == 4:
            patch(web, {"QNAP_HOST": "nas-2", "QNAP_PASSWORD": "nas-pw-2"})
        if len(sleeps) == 6:
            web.post("/api/nas/refresh")

    monkeypatch.setattr(agent, "collect", collect)
    monkeypatch.setattr(agent.time, "sleep", sleep)
    monkeypatch.setattr(sys, "argv", ["qnap_agent.py"])
    with pytest.raises(KeyboardInterrupt):
        agent.main()
    assert hosts == [("nas-1", "nas-pw-1"), ("nas-2", "nas-pw-2"), ("nas-2", "nas-pw-2")]
    assert sleeps == [5, 5, 9, 9, 9, 9]
    assert "settings changed in the web app: QNAP_HOST, QNAP_PASSWORD" in caplog.text
    assert "nas-pw" not in caplog.text


def test_new_agent_with_an_old_web_app(agent, monkeypatch):
    """No `config` in the answer: the local .env decides, as before."""
    monkeypatch.setenv("QNAP_HOST", "local")
    answer = SimpleNamespace(status_code=200, raise_for_status=lambda: None, json=lambda: {"refresh": True})
    monkeypatch.setattr(agent.requests, "get", lambda *_, **__: answer)
    monkeypatch.setattr(agent.time, "sleep", lambda _: None)
    cfg = agent.merge_config(agent.check_in(agent.merge_config())[1])
    assert cfg["QNAP_HOST"] == "local"
    assert agent.wait_for_next_report(cfg) == cfg


def test_failed_check_in_keeps_the_settings(agent, monkeypatch):
    def down(*_, **__):
        raise requests.ConnectionError("down")

    clock = iter(range(0, 10_000, 100))
    monkeypatch.setattr(agent.requests, "get", down)
    monkeypatch.setattr(agent, "time", SimpleNamespace(sleep=lambda _: None, monotonic=lambda: next(clock)))
    cfg = agent.merge_config({"QNAP_HOST": "from-web"})
    assert agent.wait_for_next_report(cfg) == cfg


def test_agent_once_exit_codes(agent_http, web, monkeypatch, capsys):
    """What install_mac.sh goes by."""
    agent = agent_http
    monkeypatch.setattr(sys, "argv", ["qnap_agent.py", "--once", "--post"])
    assert agent.main() == 2  # posted, but the NAS isn't set up
    entry = web.get("/api/nas").json()["agents"][0]
    assert "enter it in the web app" in entry["report"]["error"]
    monkeypatch.setattr(agent, "collect", lambda _: {"ok": True})
    assert agent.main() == 0
    monkeypatch.setenv("AGENT_TOKEN", "wrong")
    assert agent.main() == 1
    monkeypatch.setattr(sys, "argv", ["qnap_agent.py", "--once"])
    capsys.readouterr()
    assert agent.main() == 0  # printing works without the web app
    assert json.loads(capsys.readouterr().out) == {"ok": True}


def test_agent_errors_hide_the_password(agent):
    cfg = agent.merge_config({"QNAP_PASSWORD": "hunter22"})
    url = "/cgi-bin/authLogin.cgi?user=admin&pwd=aHVudGVyMjI= (Caused by hunter22)"
    text = agent.describe_error(requests.ConnectionError(f"Max retries exceeded with url: {url}"), cfg)
    assert "aHVudGVyMjI" not in text
    assert "hunter22" not in text
    assert "Max retries exceeded" in text


def test_old_agent_with_this_web_app(web):
    """The calls of the agent before settings came from the web app."""
    config_store.update({"AGENT_TOKEN": "tok", "QNAP_HOST": "10.0.0.5"})
    headers = {"X-Agent-Token": "tok"}
    res = web.post("/api/agents/qnap/report", json={"report": {"kind": "qnap", "ok": True}}, headers=headers)
    assert res.json() == {"stored": True, "alerts": []}
    assert web.post("/api/nas/refresh").json() == {"requested": ["qnap"]}
    refresh = [web.get("/api/agents/qnap/poll", headers=headers).json().get("refresh") for _ in range(2)]
    assert refresh == [True, False]


# ------------------------------------------------------------------ unchanged


def test_settings_endpoint_keeps_its_shape(web):
    body = web.get("/api/settings").json()
    assert set(body) == {"settings", "choices", "resolutions", "hebits_cats", "user_page_keys"}
    assert set(body["settings"]) == set(config.DEFAULT_SETTINGS)
    res = web.patch("/api/settings", json={"key": "fav_check_hours", "value": 6})
    assert res.json()["settings"]["fav_check_hours"] == 6


def test_rejected_bot_token_is_one_line_without_the_token(tmp_path):
    code = """
import telegram.ext
from telegram.error import InvalidToken
async def get_me(self, *a, **k): raise InvalidToken("The token `1:s3cret` was rejected")
telegram.ext.ExtBot.get_me = get_me
from qbit_bot.main import main
main()
"""
    env = {**os.environ, "DATA_DIR": str(tmp_path), "BOT_TOKEN": "1:s3cret", "WEB_ENABLED": "0"}
    done = subprocess.run(
        [sys.executable, "-c", code], cwd=ROOT, env=env, capture_output=True, text=True, timeout=60
    )
    assert done.returncode == 1
    assert "Telegram rejected BOT_TOKEN" in done.stderr
    assert "s3cret" not in done.stderr
    assert "Traceback" not in done.stderr


def test_cookie_script_saves_to_the_same_place(monkeypatch, capsys):
    monkeypatch.syspath_prepend(str(ROOT))
    import hebits_cookie

    assert hebits_cookie.save("a=1") is True
    assert config.HEBITS_COOKIE == "a=1"
    config_store.CONFIG_PATH.write_text("{broken")
    assert hebits_cookie.save("b=2") is False
    assert config_store.CONFIG_PATH.read_text() == "{broken"
    assert "=2" not in capsys.readouterr().out
