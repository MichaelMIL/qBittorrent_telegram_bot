"""Runs the real code and the real qbittorrent-api client against an HTTP fake
of qBittorrent, once per Web API generation."""

import os
import sys
import tempfile
import threading
from pathlib import Path

import pytest

# config reads the environment at import; a value set here (even an empty one)
# also wins over a developer's .env
os.environ.update(
    DATA_DIR=tempfile.mkdtemp(prefix="qbit-tests-"),
    ALLOWED_USER_IDS="1",
    ADMIN_PASSWORD="",
    WEB_PASSWORD="",
    USER_PASSWORD="",
    SETTINGS_PASSWORD="",
)
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from fake_qbittorrent import FakeQbittorrent  # noqa: E402

from qbit_bot import config, qbit  # noqa: E402


@pytest.fixture(params=["4.6", "5.1", "5.3"])
def server(request, monkeypatch):
    fake = FakeQbittorrent(request.param)
    monkeypatch.setitem(config.QBIT, "host", "127.0.0.1")
    monkeypatch.setitem(config.QBIT, "port", fake.port)
    monkeypatch.setitem(config.QBIT, "username", "admin")
    monkeypatch.setitem(config.QBIT, "password", "secret")
    monkeypatch.setattr(qbit, "_local", threading.local())
    for f in config.DATA_DIR.glob("*.json"):
        f.unlink()
    yield fake
    fake.close()


@pytest.fixture
def api(server):
    from fastapi.testclient import TestClient

    from qbit_web.server import create_app

    # entered, so that all requests share one event loop as under uvicorn
    with TestClient(create_app(run_jobs=False)) as client:
        yield client
