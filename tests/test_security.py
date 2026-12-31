"""What a security review of the configuration API found, one section each."""

import asyncio
import hashlib
import json
import os
import socket
import stat
import subprocess
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from types import SimpleNamespace

import httpx
import pytest
import requests
from test_config import (  # noqa: F401 - fixtures
    ROOT, agent, agent_http, bearer, clean, field, forget_saved, free_port, log_in, open_web, patch, web,
)  # fmt: skip

from qbit_bot import config, config_store, handlers, plex
from qbit_bot.config_store import ConfigFileError
from qbit_web import api as api_module, config_api
from qbit_web.ports import port_problem

EVIL = {"Origin": "http://evil.example"}
NO_PASSWORD = "Set an admin password first — without one, anyone on your network could change these."


@pytest.fixture
def listener():
    """A local HTTP server that records requests; paths in `redirects` answer 302."""
    seen, redirects = [], {}

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            seen.append((self.path, dict(self.headers)))
            self.send_response(302 if self.path in redirects else 200)
            if self.path in redirects:
                self.send_header("Location", redirects[self.path])
            self.send_header("Content-Length", "2")
            self.end_headers()
            self.wfile.write(b"{}")

        def do_POST(self):
            self.rfile.read(int(self.headers["Content-Length"]))
            self.do_GET()

        def log_message(self, *_):
            pass

    http = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=http.serve_forever, daemon=True).start()
    yield SimpleNamespace(url=f"http://127.0.0.1:{http.server_address[1]}", seen=seen, redirects=redirects)
    http.shutdown()
    http.server_close()


# ------------------------------------------------------------------ H1: no password


def preflight(client, origin: str, **headers):
    ask = {"Origin": origin, "Access-Control-Request-Method": "PATCH"}
    return client.options("/api/config", headers=ask | headers)


def cors(res) -> list[str]:
    return [h for h in res.headers if h.startswith("access-control-")]


def test_other_websites_are_kept_out_without_a_password(open_web):
    for res in (
        patch(open_web, {"ADMIN_PASSWORD": "attacker"}, **EVIL),
        open_web.get("/api/config", headers=EVIL),
        open_web.post("/api/refresh", headers=EVIL),
        open_web.get("/api/status", headers={"Origin": "null"}),
        open_web.get("/api/status", headers={"Origin": "http://testserver:81"}),  # another port
        open_web.get("/api/status", headers={"Origin": "http://localhost.evil.example"}),
        preflight(open_web, "http://evil.example"),
    ):
        assert res.status_code == 403
        assert res.json() == {"detail": "Other websites can't use this server until an admin password is set."}
        assert cors(res) == []
    assert not config_store.CONFIG_PATH.exists()


@pytest.mark.parametrize(
    ("origin", "host"),
    [
        ("http://192.168.1.5:8765", "192.168.1.5:8765"),
        ("http://mac", "mac:80"),
        ("https://mac.local", "mac.local"),  # behind a TLS proxy
        ("http://[fd00::1]:8765", "[fd00::1]:8765"),
        ("http://localhost:53211", "192.168.1.5:8765"),  # flutter run -d chrome
        ("http://127.0.0.1:53211", "192.168.1.5:8765"),
    ],
)
def test_the_app_itself_works_without_a_password(open_web, origin, host):
    assert open_web.get("/api/status", headers={"Origin": origin, "Host": host}).status_code == 200
    res = preflight(open_web, origin, Host=host)
    assert (res.status_code, "access-control-allow-origin" in res.headers) == (200, True)


def test_any_origin_works_with_a_password_and_it_is_decided_per_request(open_web):
    assert preflight(open_web, "http://evil.example").status_code == 403
    session = patch(open_web, {"ADMIN_PASSWORD": "admin-pw"}).json()["session"]
    other = {"Origin": "http://other-server:8765"}
    res = preflight(open_web, other["Origin"], Host="app.example.com")
    assert (res.status_code, res.headers["access-control-allow-origin"]) == (200, "*")
    res = open_web.get("/api/config", headers={**other, **bearer(session["token"])})
    assert (res.status_code, res.headers["access-control-allow-origin"]) == (200, "*")
    assert open_web.get("/api/config", headers=other).status_code == 401
    assert patch(open_web, {"ADMIN_PASSWORD": ""}, **bearer(session["token"])).status_code == 200
    assert open_web.get("/api/config", headers=other).status_code == 403


@pytest.mark.parametrize("host", ["evil.example", "evil.example:8765", "mac.local.evil.example", "192.168.1.5.nip.io"])
def test_dns_rebinding(open_web, monkeypatch, host):
    for path in ("/api/config", "/api/auth", "/"):
        res = open_web.get(path, headers={"Host": host, "Origin": f"http://{host}"})
        assert res.status_code == 403
        assert "by its IP address" in res.json()["detail"]
    log_in(open_web, monkeypatch)
    assert open_web.get("/api/config", headers={"Host": host}).status_code == 200


@pytest.mark.parametrize("host", ["192.168.1.5:8765", "[::1]:8765", "localhost", "mac", "mac.local", "a.b.lan", "nas.home.arpa"])
def test_names_of_the_local_network(open_web, host):
    assert open_web.get("/api/config", headers={"Host": host}).status_code == 200


def test_only_passwords_can_be_set_without_one(open_web, monkeypatch):
    web = open_web
    assert web.get("/api/config").json()["locked_open"] is True
    for values in (
        {"QBIT_HOST": "10.0.0.66"}, {"ALLOWED_USER_IDS": ["1", "666"]}, {"QBIT_HOST": None}, {"NOPE": 1},
        {"ADMIN_PASSWORD": "x", "QNAP_HOST": "10.0.0.66"},
    ):  # fmt: skip
        res = patch(web, values)
        assert (res.status_code, res.json()) == (403, {"detail": NO_PASSWORD})
    for group in ("qbittorrent", "plex", "nonsense"):
        res = web.post("/api/config/test", json={"group": group})
        assert (res.status_code, res.json()) == (403, {"detail": NO_PASSWORD})
    assert not config_store.CONFIG_PATH.exists()

    res = patch(web, {"ADMIN_PASSWORD": "admin-pw", "USER_PASSWORD": "user-pw"})
    assert (res.status_code, res.json()["locked_open"]) == (200, False)
    assert patch(web, {"QBIT_PORT": 1}, **bearer(res.json()["session"]["token"])).status_code == 200


def test_settings_password_alone(open_web):
    """Still what it was: anonymous changes need it unlocked."""
    key = patch(open_web, {"SETTINGS_PASSWORD": "lock"}).json()["session"]["settings_token"]
    assert open_web.get("/api/config").json()["locked_open"] is False
    res = patch(open_web, {"QBIT_PORT": 1})
    assert (res.status_code, res.json()["detail"]) == (403, "Settings are locked — enter the settings password")
    assert patch(open_web, {"QBIT_PORT": 1}, **{"X-Settings-Token": key}).status_code == 200


# ------------------------------------------------------------------ H2: NAS password


def poll(client, token: str, **headers):
    return client.get("/api/agents/x/poll", headers={"X-Agent-Token": token, **headers})


@pytest.mark.parametrize("where", ["env", "saved"])
def test_nas_password_cannot_be_read_with_a_token_of_ones_own(web, monkeypatch, where):
    if where == "env":
        monkeypatch.setenv("QNAP_PASSWORD", "nas-pw")
        monkeypatch.setenv("AGENT_TOKEN", "owner-token")
    else:
        config_store.update({"QNAP_PASSWORD": "nas-pw", "AGENT_TOKEN": "owner-token"})
    for values in ({"AGENT_TOKEN": "mine"}, {"AGENT_TOKEN": "mine", "QNAP_HOST": "x"}, {"AGENT_TOKEN": ""}):
        res = patch(web, values)
        assert res.status_code == 422
        assert res.json()["errors"] == {
            "AGENT_TOKEN": "Enter the NAS password again when changing the agent token."
        }
    assert poll(web, "mine").status_code == 401
    # knowing the password, or giving it up, is fine
    assert patch(web, {"AGENT_TOKEN": "mine", "QNAP_PASSWORD": "nas-pw"}).status_code == 200
    assert patch(web, {"AGENT_TOKEN": "mine-2", "QNAP_PASSWORD": ""}).status_code == 200
    assert "nas-pw" not in poll(web, "mine-2").text
    assert patch(web, {"AGENT_TOKEN": "mine-3"}).status_code == 200  # nothing left to protect


def test_nas_password_from_env_cannot_be_brought_back_either(web, monkeypatch):
    monkeypatch.setenv("QNAP_PASSWORD", "nas-pw")
    monkeypatch.setenv("AGENT_TOKEN", "owner-token")
    assert list(patch(web, {"AGENT_TOKEN": "mine", "QNAP_PASSWORD": None}).json()["errors"]) == ["AGENT_TOKEN"]
    assert patch(web, {"AGENT_TOKEN": "mine", "QNAP_PASSWORD": ""}).status_code == 200
    assert list(patch(web, {"QNAP_PASSWORD": None}).json()["errors"]) == ["QNAP_PASSWORD"]
    assert "nas-pw" not in poll(web, "mine").text
    # both back to .env
    assert patch(web, {"AGENT_TOKEN": None, "QNAP_PASSWORD": None}).status_code == 200
    assert poll(web, "mine").status_code == 401


def test_agent_token_can_be_reset_only_with_the_password(web, monkeypatch):
    monkeypatch.setenv("AGENT_TOKEN", "from-env")
    config_store.update({"QNAP_PASSWORD": "nas-pw", "AGENT_TOKEN": "saved"})
    assert list(patch(web, {"AGENT_TOKEN": None}).json()["errors"]) == ["AGENT_TOKEN"]
    assert patch(web, {"AGENT_TOKEN": None, "QNAP_PASSWORD": "again"}).status_code == 200


# ------------------------------------------------------------------ M1: nothing slow under the lock


@pytest.mark.parametrize("host", ["slow.example", "a..b", "0", "x" * 70 + ".y", "*"])
def test_listen_address_is_never_looked_up(web, monkeypatch, host):
    monkeypatch.setattr(socket, "getaddrinfo", lambda *a, **k: pytest.fail("looked up"))
    assert "IP address" in patch(web, {"WEB_HOST": host}).json()["errors"]["WEB_HOST"]


def test_slow_checks_leave_the_settings_readable(web, monkeypatch):
    monkeypatch.setenv("WEB_HOST", "slow.example")  # a name in .env is still allowed
    readable = []

    def slow(answer):
        def check(*_):
            with ThreadPoolExecutor(1) as other_thread:
                readable.append(other_thread.submit(lambda: config.QBIT).result(timeout=5) is not None)
            return answer

        return check

    monkeypatch.setattr(config_api, "port_problem", slow(None))
    monkeypatch.setattr(config_api, "hebits_whoami", slow("me"))
    assert patch(web, {"WEB_PORT": free_port(), "HEBITS_COOKIE": "a=1"}).status_code == 200
    assert readable == [True, True]


# ------------------------------------------------------------------ M2: login tokens


def test_tokens_cannot_be_used_to_guess_the_password(web, monkeypatch):
    token = api_module.admin_token()
    assert token == web.post("/api/login", json={"password": "test-admin-pw"}).json()["token"]
    assert token != hashlib.sha256(b"qbit-web:admin:test-admin-pw").hexdigest()
    key = api_module.TOKEN_KEY_PATH
    assert (len(key.read_bytes()), stat.S_IMODE(key.stat().st_mode)) == (32, 0o600)

    api_module._token_key.cache_clear()  # a restart
    assert api_module.admin_token() == token
    monkeypatch.setattr(api_module, "TOKEN_KEY_PATH", key.with_name("other.key"))  # another installation
    api_module._token_key.cache_clear()
    try:
        assert api_module.admin_token() != token
    finally:
        monkeypatch.undo()
        api_module._token_key.cache_clear()


def test_token_in_the_url_is_for_covers_only(web, monkeypatch):
    monkeypatch.setattr(api_module.covers, "get", lambda _: (b"x", "image/jpeg"))
    token = api_module.admin_token()
    del web.headers["Authorization"]
    cover = {"url": "http://x/1.jpg"}
    assert web.get("/api/cover", params=cover).status_code == 401
    assert web.get("/api/cover", params={**cover, "token": token}).status_code == 200
    for path in ("/api/config", "/api/status", "/api/settings"):
        assert web.get(path, params={"token": token}).status_code == 401


STARTERS = {
    "web.py": "from qbit_web.server import main; main()",
    "bot.py": "import asyncio, qbit_bot.config; from qbit_web.server import serve_in_loop; asyncio.run(serve_in_loop())",
}


@pytest.mark.parametrize("script", STARTERS)
def test_tokens_stay_out_of_the_log(script, tmp_path):
    port = free_port()
    env = {**os.environ, "DATA_DIR": str(tmp_path), "WEB_HOST": "127.0.0.1", "WEB_PORT": str(port)}
    server = subprocess.Popen(
        [sys.executable, "-c", STARTERS[script]], cwd=ROOT, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT
    )
    try:
        for _ in range(100):
            try:
                assert httpx.get(f"http://127.0.0.1:{port}/api/cover?url=x&token=s3cret").status_code == 400
                break
            except httpx.ConnectError:
                time.sleep(0.1)
        else:
            pytest.fail("the server didn't start")
    finally:
        server.terminate()
        log = server.communicate(timeout=20)[0]
    assert b"s3cret" not in log


# ------------------------------------------------------------------ M3: guessing


def test_parallel_guesses_wait_for_each_other(web, monkeypatch):
    monkeypatch.setattr(api_module.LoginThrottle, "DELAY", 0.1)
    config_store.update({"SETTINGS_PASSWORD": "lock"})

    def guess(i):
        path = "/api/login" if i % 2 else "/api/settings/unlock"
        return web.post(path, json={"password": f"wrong{i}"}).status_code

    with ThreadPoolExecutor(20) as pool:
        start = time.monotonic()
        answers = list(pool.map(guess, range(8)))
        assert time.monotonic() - start >= 0.8
        assert answers == [401] * 8

        guesses = [pool.submit(guess, i) for i in range(8)]
        start = time.monotonic()
        assert web.post("/api/login", json={"password": "test-admin-pw"}).status_code == 200
        assert time.monotonic() - start < 0.3  # not queued behind them
        assert {g.result() for g in guesses} == {401}


def test_a_flood_of_guesses_is_not_evaluated(web, monkeypatch):
    """Otherwise the instant answer to the right one gives it away."""
    monkeypatch.setattr(api_module.LoginThrottle, "DELAY", 0.05)
    throttle = web.app.state.login_throttle

    async def flood():
        def request(host):
            return SimpleNamespace(app=web.app, client=SimpleNamespace(host=host))

        async def login(password, host="10.0.0.66"):
            try:
                return (await api_module.login(api_module.LoginBody(password=password), request(host)))["role"]
            except api_module.HTTPException as e:
                return e.status_code

        wrong = [asyncio.create_task(login(f"wrong{i}")) for i in range(40)]
        await asyncio.sleep(0.01)
        during = [await login("test-admin-pw"), await login("test-admin-pw", "10.0.0.5")]
        answers = await asyncio.gather(*wrong)
        return during, answers, await login("test-admin-pw")

    during, answers, after = asyncio.run(flood())
    assert during == [429, "admin"]  # someone else can still log in
    assert (answers.count(401), answers.count(429)) == (throttle.MAX_WAITING, 40 - throttle.MAX_WAITING)
    assert after == "admin"
    assert not throttle._waiting


# ------------------------------------------------------------------ L1, L4: the file


def test_losing_the_file_does_not_open_the_app(open_web, caplog):
    config_store.update({"ADMIN_PASSWORD": "admin-pw", "PLEX_URL": "http://plex:1"})
    admin = bearer(api_module.admin_token())
    config_store.CONFIG_PATH.unlink()
    assert open_web.get("/api/config").status_code == 401
    assert "is gone" in caplog.text
    # the next change writes everything again
    assert patch(open_web, {"QBIT_PORT": 1}, **admin).status_code == 200
    assert set(json.loads(config_store.CONFIG_PATH.read_text())) == {"ADMIN_PASSWORD", "PLEX_URL", "QBIT_PORT"}
    config_store.CONFIG_PATH.unlink()
    config_store.reload(strict=True)  # a restart
    assert config.ADMIN_PASSWORD == ""


def test_unreadable_file_does_not_open_the_app(open_web, monkeypatch):
    config_store.update({"ADMIN_PASSWORD": "admin-pw"})
    config_store.CONFIG_PATH.unlink()
    config_store.CONFIG_PATH.mkdir()
    try:
        assert open_web.get("/api/config").status_code == 401
    finally:
        config_store.CONFIG_PATH.rmdir()

    def no_access(*_, **__):
        raise PermissionError(13, "Permission denied")

    with monkeypatch.context() as m:
        m.setattr(type(config_store.CONFIG_PATH), "stat", no_access)
        assert open_web.get("/api/config").status_code == 401


@pytest.mark.parametrize("content", [b'{"QBIT_HOST": "hand-edit",}', b'{"QBIT_HOST": "\xff"}', b"[" * 200_000])
def test_a_hand_edit_with_a_mistake_is_not_overwritten(web, monkeypatch, content):
    config_store.update({"QBIT_HOST": "before"})
    config_store.CONFIG_PATH.write_bytes(content)
    assert web.get("/api/status").json()["qbit"].startswith("before:")
    monkeypatch.setattr(api_module, "hebits_whoami", lambda _: "me")
    for res in (patch(web, {"QBIT_PORT": 99}), web.put("/api/cookie", json={"cookie": "a=1"})):
        assert res.status_code == 409
        assert f"Can't read {config_store.CONFIG_PATH}: it isn't valid JSON" in res.json()["detail"]
    assert config_store.CONFIG_PATH.read_bytes() == content
    config_store.CONFIG_PATH.write_text('{"QBIT_HOST": "fixed"}')
    assert patch(web, {"QBIT_PORT": 99}).status_code == 200
    assert json.loads(config_store.CONFIG_PATH.read_text()) == {"QBIT_HOST": "fixed", "QBIT_PORT": 99}


@pytest.mark.parametrize("unknown", ["[" * 900 + "]" * 900, '"\\ud800"'])
def test_unknown_entries_that_cannot_be_written_back(web, unknown):
    content = f'{{"FROM_THE_FUTURE": {unknown}}}'
    config_store.CONFIG_PATH.write_text(content)
    res = patch(web, {"QBIT_PORT": 99})
    if "[" in unknown and res.status_code == 200:
        return  # how deep is too deep is Python's business
    assert res.status_code == 409
    assert config_store.CONFIG_PATH.read_text() == content


def test_telegram_cookie_command_says_why_it_failed(monkeypatch):
    replies = []

    async def reply(text):
        replies.append(text)

    config_store.update({"QBIT_HOST": "before"})
    config_store.CONFIG_PATH.write_text("{broken")
    monkeypatch.setattr(handlers, "hebits_whoami", lambda _: "me")
    update = SimpleNamespace(
        effective_user=SimpleNamespace(id=1), callback_query=None,
        message=SimpleNamespace(reply_text=reply, text="/cookie a=1"),
    )  # fmt: skip
    asyncio.run(handlers.cmd_cookie(update, SimpleNamespace(args=["a=1"], user_data={})))
    assert "couldn't be saved" in replies[-1]
    assert config_store.CONFIG_PATH.read_text() == "{broken"


# ------------------------------------------------------------------ L2: values that belong together


def test_no_mix_of_old_and_new(web, monkeypatch):
    stop = threading.Event()
    seen = []

    def change():
        i = 0
        while not stop.is_set():
            i += 1
            n = str(i % 2)
            config_store.update({
                "QBIT_HOST": f"h{n}", "QBIT_PASSWORD": f"p{n}", "PLEX_URL": f"http://h{n}", "PLEX_TOKEN": f"p{n}",
                "QNAP_HOST": f"h{n}", "QNAP_PASSWORD": f"p{n}",
            })  # fmt: skip

    def get(url, headers, **_):
        seen.append((url.split("/")[2], headers.get("X-Plex-Token")))
        return SimpleNamespace(ok=True, status_code=200, content=b"<x/>")

    config_store.update({"QBIT_HOST": "h0", "QBIT_PASSWORD": "p0", "PLEX_URL": "http://h0", "PLEX_TOKEN": "p0",
                         "QNAP_HOST": "h0", "QNAP_PASSWORD": "p0"})  # fmt: skip
    monkeypatch.setattr(plex.requests, "get", get)
    writer = threading.Thread(target=change)
    writer.start()
    try:
        end = time.monotonic() + 1.5
        while time.monotonic() < end:
            qbit, nas = config.QBIT, config_api.agents.agent_config()
            seen += [(qbit["host"], qbit["password"]), (nas["QNAP_HOST"], nas["QNAP_PASSWORD"])]
            plex.plex_sections()
    finally:
        stop.set()
        writer.join()
    assert set(seen) == {("h0", "p0"), ("h1", "p1")}


# ------------------------------------------------------------------ L3, L11: what is sent back


def test_text_that_is_not_text(web):
    def send(method, path, body):
        return web.request(method, path, content=body, headers={"Content-Type": "application/json"})

    for key in ("QBIT_PASSWORD", "ADMIN_PASSWORD", "QBIT_USERNAME", "HEBITS_COOKIE", "WEB_HOST"):
        res = send("PATCH", "/api/config", '{"values": {"%s": "x\\ud800"}}' % key)
        assert (res.status_code, list(res.json()["errors"])) == (422, [key])
    res = send("PATCH", "/api/config", '{"values": {"x\\ud800": 1}}')
    assert (res.status_code, res.json()["errors"]) == (422, {"x?": "Unknown setting."})
    assert send("POST", "/api/login", '{"password": "x\\ud800"}').status_code == 401
    config_store.update({"SETTINGS_PASSWORD": "lock"})
    assert send("POST", "/api/settings/unlock", '{"password": "x\\ud800"}').status_code == 401


@pytest.mark.parametrize(
    ("method", "path"),
    [("POST", "/api/login"), ("PUT", "/api/cookie"), ("POST", "/api/settings/unlock")],
)
def test_refused_secrets_are_not_repeated(web, method, path):
    for body in ({"password": ["s3cret"], "cookie": ["s3cret"]}, {"typo": "s3cret"}, "s3cret", ["s3cret\ud800"]):
        res = web.request(method, path, content=json.dumps(body), headers={"Content-Type": "application/json"})
        assert res.status_code == 422
        assert "s3cret" not in res.text
        assert {"type", "loc", "msg"} == set(res.json()["detail"][0])


# ------------------------------------------------------------------ L5, L6, L8: the agent


def test_agent_ignores_nonsense(agent, monkeypatch):
    for value, expected in [(0, 10), (-5, 10), (10**9, 86400), (float("inf"), 300), (float("nan"), 300), (60, 60)]:
        assert agent.merge_config({"INTERVAL_SECONDS": value})["INTERVAL_SECONDS"] == expected
    assert agent.merge_config({"CHECKIN_SECONDS": 0, "QNAP_TIMEOUT_SECONDS": 0})["CHECKIN_SECONDS"] == 2
    assert agent.merge_config({"QNAP_PORT": 70000})["QNAP_PORT"] == 8080
    monkeypatch.setenv("INTERVAL_SECONDS", "0")
    assert agent.merge_config()["INTERVAL_SECONDS"] == 10
    for key, limits in agent.LIMITS.items():
        assert limits == (config_store.FIELDS[key].min, config_store.FIELDS[key].max)


@pytest.mark.parametrize("answer", [{"config": {"INTERVAL_SECONDS": float("inf")}}, ["junk"], {"config": ["junk"]}])
def test_agent_survives_a_bad_answer(agent, monkeypatch, answer):
    clock = iter(range(0, 10_000, 100))
    res = SimpleNamespace(status_code=200, raise_for_status=lambda: None, json=lambda: answer)
    monkeypatch.setattr(agent.requests, "get", lambda *_, **__: res)
    monkeypatch.setattr(agent, "time", SimpleNamespace(sleep=lambda _: None, monotonic=lambda: next(clock)))
    cfg = agent.merge_config()
    assert agent.wait_for_next_report(cfg) == cfg


def test_agent_values_from_the_servers_environment_are_checked(web, monkeypatch):
    monkeypatch.setenv("AGENT_TOKEN", "tok")
    monkeypatch.setenv("INTERVAL_SECONDS", "0")
    monkeypatch.setenv("CHECKIN_SECONDS", "7")
    assert poll(web, "tok").json()["config"] == {"CHECKIN_SECONDS": 7}
    shown = field(web.get("/api/config").json(), "INTERVAL_SECONDS")
    assert (shown["value"], shown["source"]) == (300, "default")


def test_nas_password_is_sent_only_when_something_changed(web):
    config_store.update({"AGENT_TOKEN": "tok", "QNAP_PASSWORD": "nas-pw"})
    first = poll(web, "tok").json()  # an old agent, or a new one's first call
    assert first["config"] == {"QNAP_PASSWORD": "nas-pw"}
    have = {"X-Agent-Config": first["config_version"]}
    assert poll(web, "tok", **have).json() == {"refresh": False, "config_version": first["config_version"]}
    assert poll(web, "tok").json() == first  # an old agent keeps getting it
    patch(web, {"CHECKIN_SECONDS": 9})
    assert poll(web, "tok", **have).json()["config"] == {"QNAP_PASSWORD": "nas-pw", "CHECKIN_SECONDS": 9}


def test_agent_keeps_the_settings_it_holds(agent_http, web, monkeypatch):
    agent = agent_http
    answers = []
    ask = agent.requests.get

    def get(*args, **kwargs):
        res = ask(*args, **kwargs)
        answers.append("config" in res.json())
        return res

    monkeypatch.setattr(agent.requests, "get", get)
    cfg = agent.DEFAULTS
    patch(web, {"QNAP_HOST": "nas-1", "QNAP_PASSWORD": "nas-pw"})
    for _ in range(3):
        assert agent.check_in(cfg)[1] == {"QNAP_HOST": "nas-1", "QNAP_PASSWORD": "nas-pw"}
    patch(web, {"QNAP_HOST": "nas-2"})
    assert agent.check_in(cfg)[1]["QNAP_HOST"] == "nas-2"
    assert agent.check_in(cfg)[1]["QNAP_HOST"] == "nas-2"
    assert answers == [True, False, False, True, False]
    # the web app was replaced by an older one, which sends no settings at all
    old = SimpleNamespace(status_code=200, raise_for_status=lambda: None, json=lambda: {"refresh": False})
    monkeypatch.setattr(agent.requests, "get", lambda *_, **__: old)
    assert agent.check_in(cfg)[1] is None


def test_tokens_do_not_follow_redirects(agent, listener, monkeypatch):
    # localhost instead of 127.0.0.1: another host, as far as HTTP goes
    elsewhere = listener.url.replace("127.0.0.1", "localhost") + "/stolen"
    listener.redirects |= {
        "/library/sections": elsewhere, "/api/agents/qnap/poll": elsewhere, "/api/agents/qnap/report": elsewhere,
    }  # fmt: skip
    config_store.update({"PLEX_URL": listener.url, "PLEX_TOKEN": "plex-tok"})
    with pytest.raises(plex.PlexError, match="redirects to another address"):
        plex.plex_sections()
    monkeypatch.setenv("WEBAPP_URL", listener.url)
    with pytest.raises(RuntimeError, match="redirects to another one"):
        agent.check_in(agent.DEFAULTS)
    with pytest.raises(RuntimeError, match="redirects to another one"):
        agent.post({}, agent.DEFAULTS)
    assert [path for path, _ in listener.seen] == list(listener.redirects)


# ------------------------------------------------------------------ L7: the agent's .env


def test_installer_makes_the_env_file_private(tmp_path):
    (tmp_path / ".venv/bin").mkdir(parents=True)
    for name in ("python", "pip"):
        tool = tmp_path / ".venv/bin" / name
        tool.write_text("#!/bin/sh\nexit 0\n")
        tool.chmod(0o755)
    env_file = tmp_path / ".env"
    env_file.write_text("WEBAPP_URL=\nAGENT_TOKEN=\nQNAP_PASSWORD=old\n")  # from an earlier installation
    env_file.chmod(0o644)
    done = subprocess.run(
        ["bash", str(ROOT / "agent/install_mac.sh")],
        env={**os.environ, "QNAP_AGENT_DIR": str(tmp_path)}, capture_output=True, text=True, timeout=60,
    )  # fmt: skip
    assert "still has empty values" in done.stdout  # it got that far, and no further
    assert stat.S_IMODE(env_file.stat().st_mode) == 0o600


# ------------------------------------------------------------------ L10: ports


def test_ipv6_wildcard_does_not_clash_with_ipv4():
    try:
        with socket.socket(socket.AF_INET6) as s:
            s.bind(("::1", 0))
    except OSError:
        pytest.skip("no IPv6 here")
    with socket.socket() as taken:
        taken.bind(("127.0.0.1", 0))
        taken.listen()
        assert port_problem("::", taken.getsockname()[1]) is None


def test_no_address_reuse_on_windows(monkeypatch):
    options = []

    class Socket(socket.socket):
        def setsockopt(self, *args):
            options.append(args[1])
            super().setsockopt(*args)

    monkeypatch.setattr("qbit_web.ports.socket.socket", Socket)
    assert port_problem("127.0.0.1", 0) is None
    monkeypatch.setattr("qbit_web.ports.os", SimpleNamespace(name="nt"))
    assert port_problem("127.0.0.1", 0) is None
    assert options == [socket.SO_REUSEADDR]


# ------------------------------------------------------------------ R1 - R3: for the Settings page


def test_cookie_is_tried_before_it_is_saved(web, monkeypatch):
    tried = []

    def get(url, headers, **_):
        tried.append(headers["Cookie"])
        if headers["Cookie"] == "offline=1":
            raise requests.ConnectionError
        ok = headers["Cookie"] == "good=1"
        return SimpleNamespace(json=lambda: {"status": "success" if ok else "failure", "response": {"username": "me"}})

    monkeypatch.setattr("qbit_bot.hebits.requests.get", get)
    for cookie in ("bad=1", "offline=1"):  # like PUT /api/cookie, which can't tell them apart either
        assert web.put("/api/cookie", json={"cookie": cookie}).status_code == 400
        res = patch(web, {"HEBITS_COOKIE": cookie, "QBIT_PORT": 1})
        assert (res.status_code, list(res.json()["errors"])) == (422, ["HEBITS_COOKIE"])
        assert "doesn't recognize that session, or can't be reached" in res.json()["errors"]["HEBITS_COOKIE"]
    assert config.HEBITS_COOKIE == ""
    assert patch(web, {"HEBITS_COOKIE": " good=1 "}).status_code == 200
    assert config.HEBITS_COOKIE == "good=1"
    tried.clear()
    for values in ({"HEBITS_COOKIE": ""}, {"HEBITS_COOKIE": "  "}, {"HEBITS_COOKIE": None}, {"QBIT_PORT": 2}):
        assert patch(web, values).status_code == 200
    assert patch(web, {"HEBITS_COOKIE": "good=1", "QBIT_PORT": "x"}).status_code == 422
    assert tried == []


def test_what_a_reset_goes_back_to(web, monkeypatch):
    monkeypatch.setenv("QBIT_HOST", "from-env")
    monkeypatch.setenv("QBIT_PASSWORD", "env-s3cret")
    body = patch(web, {"QBIT_HOST": "saved", "QBIT_PASSWORD": "saved-s3cret", "PLEX_TOKEN": "t"}).json()
    host, port = field(body, "QBIT_HOST"), field(body, "QBIT_PORT")
    assert (host["value"], host["reset_source"], host["reset_value"]) == ("saved", "env", "from-env")
    assert (port["reset_source"], port["reset_value"]) == ("default", 8080)
    password, plex_token = field(body, "QBIT_PASSWORD"), field(body, "PLEX_TOKEN")
    assert (password["reset_source"], password["reset_is_set"]) == ("env", True)
    assert (plex_token["reset_source"], plex_token["reset_is_set"]) == ("default", False)
    assert "s3cret" not in json.dumps(body)
    for f in (f for g in body["groups"] for f in g["fields"]):
        assert ("reset_is_set" in f) == (f["type"] == "secret") == ("reset_value" not in f)


def test_restart_pending_per_field(web):
    body = patch(web, {"WEB_PORT": free_port(), "QBIT_PORT": 5}).json()
    pending = [f["key"] for g in body["groups"] for f in g["fields"] if f["restart_pending"]]
    assert (pending, body["restart_pending"]) == (["WEB_PORT"], True)


def test_what_the_agent_sets_itself(agent_http, web, monkeypatch):
    def on_agent():
        fields = [f for g in web.get("/api/config").json()["groups"] for f in g["fields"]]
        assert all(("set_on_agent" in f) == (f["key"] in config_store.AGENT_KEYS) for f in fields)
        return {f["key"]: f["set_on_agent"] for f in fields if "set_on_agent" in f}

    for file in config.DATA_DIR.glob("agents.json"):
        file.unlink()
    assert set(on_agent().values()) == {None}
    headers = {"X-Agent-Token": "agent-tok"}
    web.post("/api/agents/old/report", json={"report": {"ok": True}}, headers=headers)
    assert set(on_agent().values()) == {None}

    monkeypatch.setenv("QNAP_USER", "local-user")
    monkeypatch.setenv("QNAP_PASSWORD", "local-s3cret")
    monkeypatch.setenv("QNAP_PORT", "")
    names = agent_http.local_settings()
    for key in ("QNAP_USER", "QNAP_PASSWORD"):  # the test shares its environment with the server
        monkeypatch.delenv(key)
    monkeypatch.setattr(agent_http, "local_settings", lambda: names)
    agent_http.post({"ok": True}, agent_http.DEFAULTS)
    assert {k for k, v in on_agent().items() if v} == {"QNAP_USER", "QNAP_PASSWORD"}
    assert "s3cret" not in web.get("/api/nas").text
