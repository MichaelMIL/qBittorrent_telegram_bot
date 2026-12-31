import asyncio
from concurrent.futures import ThreadPoolExecutor
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest
import requests
from fake_qbittorrent import TORRENT_FILE, TORRENT_HASH
from telegram import Update

from qbit_bot import config, handlers, jobs, storage, views
from qbit_bot.qbit import qb

MAGNET_HASH = "a" * 40
MAGNET = f"magnet:?xt=urn:btih:{MAGNET_HASH}"


def add_file(api, data=TORRENT_FILE, **form):
    return api.post("/api/add/file", files={"file": ("x.torrent", data)}, data=form)


# ------------------------------------------------------------------ adding


def test_web_add_file(server, api):
    res = add_file(api, tag="tv", category="shows")
    assert res.status_code == 200, res.text
    assert res.json()["hash"] == TORRENT_HASH
    assert server.torrents[TORRENT_HASH]["tags"] == "tv"
    assert server.torrents[TORRENT_HASH]["category"] == "shows"
    assert TORRENT_HASH in storage.load_watches()


def test_web_add_magnet(server, api):
    res = api.post("/api/add/magnet", json={"magnet": MAGNET})
    assert res.status_code == 200, res.text
    assert res.json()["hash"] == MAGNET_HASH
    assert MAGNET_HASH in storage.load_watches()


def test_web_add_duplicate(server, api):
    server.seed(TORRENT_HASH)
    res = add_file(api)
    assert res.status_code == 409
    assert "Duplicate torrent?" in res.json()["detail"]
    assert storage.load_watches() == {}


def test_web_add_invalid_file(server, api):
    res = add_file(api, b"dxxx")
    assert res.status_code == 409
    assert "not a valid torrent file" in res.json()["detail"]


def test_watch_uses_the_id_qbittorrent_reports(server, api):
    if not server.new:
        pytest.skip("the id is reported since 5.2")
    server.file_id = "b" * 40  # e.g. a v1+v2 hybrid
    assert add_file(api).json()["hash"] == "b" * 40
    assert list(storage.load_watches()) == ["b" * 40]


def telegram(**user_data):
    """(update, context, reply) for driving a handler."""
    reply = AsyncMock()
    user = SimpleNamespace(id=1, is_bot=False, first_name="x")
    message = SimpleNamespace(reply_text=reply, text="", chat=SimpleNamespace(id=1), from_user=user)
    update = Update(1)
    update._effective_user = user
    update._effective_chat = message.chat
    with update._unfrozen():
        update.message = message
    return update, SimpleNamespace(user_data=user_data, bot_data={}), reply


def test_bot_add(server):
    update, context, reply = telegram(pending_add={"file": TORRENT_FILE, "name": "x"})
    asyncio.run(handlers.do_add(update, context, "tv", None))
    assert reply.call_args.args[0].startswith("✅ Added x")
    assert TORRENT_HASH in storage.load_watches()

    update, context, reply = telegram(pending_add={"file": TORRENT_FILE, "name": "x"})
    asyncio.run(handlers.do_add(update, context, "tv", None))
    assert "Duplicate torrent?" in reply.call_args.args[0]


def test_auto_add(server, monkeypatch):
    monkeypatch.setattr(jobs, "hebits_download", lambda _: TORRENT_FILE)
    release = {"id": 7, "title": "Show S01E02 1080p", "resolution": "1080p"}
    remaining, added = jobs.auto_add_new([((1, 2), release)], {"tag": "tv"}, "Show")
    assert (remaining, added) == ([], [release])
    assert storage.load_history()["7"]["hash"] == TORRENT_HASH


# ---------------------------------------------------------------- managing


def test_pause_and_resume(server, api):
    server.seed("h1")
    assert api.post("/api/torrents/h1/pause").status_code == 200
    state = api.get("/api/torrents/h1").json()["state"]
    assert state == ("stoppedDL" if server.renamed else "pausedDL")

    def buttons():
        _, kb = views.build_detail(SimpleNamespace(user_data={}), "h1")
        return [b.text for row in kb.inline_keyboard for b in row]

    assert "▶️ Resume" in buttons()
    assert api.post("/api/torrents/h1/resume").status_code == 200
    assert "⏸ Pause" in buttons()


def test_tags_category_delete(server, api):
    server.seed("h1", tags="a, b")
    res = api.post("/api/torrents/h1/tags", json={"add": ["c"], "remove": ["a"]})
    assert res.json()["tags"] == ["b", "c"]
    assert api.get("/api/tags").json() == {"tags": ["b", "c"]}
    for _ in range(2):  # the second time the category already exists
        res = api.post("/api/torrents/h1/category", json={"category": "tv"})
        assert res.status_code == 200, res.text
    assert api.get("/api/categories").json() == {"categories": ["tv"]}
    assert api.get("/api/torrents").json()["torrents"][0]["category"] == "tv"
    assert api.delete("/api/torrents/h1?files=true").json()["name"] == "h1"
    assert server.torrents == {}


# ---------------------------------------------------------------- sessions


def test_polling_does_not_evict_other_sessions(server, api):
    qb()
    server.sessions.insert(0, "browser")  # an idle Web UI tab
    for _ in range(40):
        assert api.get("/api/torrents").status_code == 200
    assert "browser" in server.sessions


def test_logs_in_again_when_the_session_is_gone(server):
    qb().torrents_info()
    server.sessions.clear()  # expired, evicted, or qBittorrent restarted
    assert list(qb().torrents_info()) == []
    assert server.logins == 2


def test_parallel_calls_survive_session_loss(server):
    server.seed("h1")

    with ThreadPoolExecutor(8) as pool:
        for _ in range(5):
            server.sessions.clear()
            calls = [pool.submit(lambda: len(qb().torrents_info())) for _ in range(20)]
            assert {c.result() for c in calls} == {1}
    assert server.logins <= 5 * 8  # at most one per thread and loss


# ------------------------------------------------------------------ errors


def test_error_messages(server, api):
    server.password = "changed"
    res = api.get("/api/torrents")
    assert (res.status_code, "login failed" in res.json()["detail"]) == (503, True)

    update, context, reply = telegram()
    asyncio.run(handlers.cmd_list(update, context))
    assert "qBittorrent login failed" in reply.call_args.args[0]

    server.password = "secret"  # recovers without a restart
    assert api.get("/api/torrents").status_code == 200


def test_unreachable(server, api, monkeypatch):
    monkeypatch.setitem(config.QBIT, "port", 1)
    res = api.get("/api/torrents")
    assert (res.status_code, "Can't reach" in res.json()["detail"]) == (503, True)

    update, context, reply = telegram()
    asyncio.run(handlers.cmd_list(update, context))
    assert "Can't reach qBittorrent" in reply.call_args.args[0]


def test_http_error_is_not_reported_as_unreachable(server, api, monkeypatch):
    monkeypatch.setattr(server, "_info", lambda *_: (400, "Bad sort"))
    res = api.get("/api/torrents")
    assert (res.status_code, res.json()["detail"]) == (502, "qBittorrent error: Bad sort")


def test_hebits_errors_still_named(server):
    assert "HeBits" in handlers._error_text(requests.ConnectionError())


# -------------------------------------------------------------- completion


@pytest.mark.parametrize(
    ("state", "event"),
    [("stoppedUP", "completed"), ("pausedUP", "completed"), ("missingFiles", "error")],
)
def test_completion(server, monkeypatch, state, event):
    server.seed("h1", state=state, progress=1)
    storage.add_watch("h1", "x", [1])
    monkeypatch.setattr(storage, "load_settings", lambda: SETTINGS)
    monkeypatch.setattr(jobs, "load_settings", lambda: SETTINGS)

    async def one_round():
        task = asyncio.create_task(jobs.completion_notifier())
        while not storage.load_events():
            await asyncio.sleep(0.01)
        task.cancel()

    asyncio.run(asyncio.wait_for(one_round(), 10))
    assert storage.load_events()[0]["type"] == event


SETTINGS = {**config.DEFAULT_SETTINGS, "watch_poll_seconds": 0.01}


def test_every_known_state_has_an_emoji():
    from qbittorrentapi import TorrentState

    assert {s.value for s in TorrentState} - {"unknown"} <= set(views.STATE_EMOJI)
