"""The parts of qBittorrent's Web API the bot uses, as 4.6, 5.1 and 5.3 answer
them (modelled on src/webui/ of release-4.6.7, release-5.1.4, release-5.3.2)."""

import email
import hashlib
import itertools
import json
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

WEB_API = {"4.6": "2.9.3", "5.1": "2.11.4", "5.3": "2.16.2"}
INFO = b"d6:lengthi5e4:name4:teste"
TORRENT_FILE = b"d4:info" + INFO + b"e"
TORRENT_HASH = hashlib.sha1(INFO).hexdigest()


class FakeQbittorrent:
    def __init__(self, version: str):
        self.version = version
        self.new = version == "5.3"  # what changed in 5.2/5.3
        self.renamed = version != "4.6"  # pause/resume → stop/start
        self.torrents: dict[str, dict] = {}
        self.categories: dict[str, dict] = {}
        self.sessions: list[str] = []  # least recently used first
        self.logins = 0
        self.password = "secret"
        # the id 5.2+ reports; differs from the v1 hash for hybrid torrents
        self.file_id = TORRENT_HASH
        self._ids = itertools.count()
        self._lock = threading.Lock()
        self._httpd = ThreadingHTTPServer(("127.0.0.1", 0), self._handler())
        self._httpd.daemon_threads = True
        self.port = self._httpd.server_address[1]
        threading.Thread(target=self._httpd.serve_forever, args=(0.02,), daemon=True).start()

    def close(self):
        self._httpd.shutdown()
        self._httpd.server_close()

    @property
    def cookie(self) -> str:
        return f"QBT_SID_{self.port}" if self.new else "SID"

    def seed(self, hash_: str, **fields) -> None:
        self.torrents[hash_] = {
            "hash": hash_, "name": hash_, "state": "downloading", "progress": 0.5,
            "size": 10, "total_size": 10, "downloaded": 5, "uploaded": 0, "dlspeed": 1,
            "upspeed": 0, "ratio": 0.0, "eta": 60, "num_seeds": 1, "num_leechs": 0,
            "tags": "", "category": "", "added_on": 1, "completion_on": -1, "save_path": "/d",
            **fields,
        }  # fmt: skip

    # each returns (status, body, extra headers)

    def handle(self, method, action, form, files, sid):
        if action == "auth/login":
            return self._login(form)
        if sid not in self.sessions:
            return 403, "Forbidden", {}
        self.sessions.remove(sid)
        self.sessions.append(sid)
        if action == "app/webapiVersion":
            return 200, WEB_API[self.version], {}
        if action == "app/version":
            return 200, f"v{self.version}.0", {}
        if action == "auth/logout":
            self.sessions.remove(sid)
            return *self._done(), {}
        fn = getattr(self, "_" + action.replace("torrents/", ""), None)
        if not action.startswith("torrents/") or fn is None:
            return 404, "Not Found", {}
        if method != "POST" and action not in ("torrents/tags", "torrents/categories"):
            return 405, "Method Not Allowed", {}
        return *fn(form, files), {}

    def _login(self, form):
        if form.get("password") != self.password:
            return (401, "Unauthorized", {}) if self.new else (200, "Fails.", {})
        self.logins += 1
        sid = f"s{next(self._ids)}"
        if self.new:
            del self.sessions[: max(0, len(self.sessions) - 14)]  # keeps 15
        self.sessions.append(sid)
        headers = {"Set-Cookie": f"{self.cookie}={sid}; path=/"}
        return (204, "", headers) if self.new else (200, "Ok.", headers)

    def _done(self):
        return (204, "") if self.new else (200, "")

    def _selected(self, form):
        return [self.torrents[h] for h in form.get("hashes", "").split("|") if h in self.torrents]

    def _add(self, form, files):
        added = failed = 0
        ids = []
        for data in files:
            if not data.startswith(b"d4:info"):
                return 415, "Error: 'torrent__0' is not a valid torrent file."
            ids.append(self.file_id)
        ids += [u.split("btih:")[1][:40] for u in form.get("urls", "").split("\n") if u]
        for id_ in list(ids):
            if id_ in self.torrents:
                failed += 1
                ids.remove(id_)
            else:
                added += 1
                self.seed(id_, tags=form.get("tags", ""), category=form.get("category", ""))
        if not self.new:
            return 200, "Ok." if added else "Fails."
        if not added:
            return 409, "Conflict"
        return 200, {
            "success_count": added, "failure_count": failed,
            "pending_count": 0, "added_torrent_ids": ids,
        }  # fmt: skip

    def _info(self, form, _):
        items = self._selected(form) if form.get("hashes") else list(self.torrents.values())
        return 200, items

    def _set_stopped(self, form, word):
        for t in self._selected(form):
            t["state"] = word + ("UP" if t["progress"] >= 1 else "DL")
        return self._done()

    def _pause(self, form, _):
        return (404, "Not Found") if self.renamed else self._set_stopped(form, "paused")

    def _resume(self, form, _):
        return (404, "Not Found") if self.renamed else self._set_stopped(form, "stalled")

    def _stop(self, form, _):
        return self._set_stopped(form, "stopped") if self.renamed else (404, "Not Found")

    def _start(self, form, _):
        return self._set_stopped(form, "stalled") if self.renamed else (404, "Not Found")

    def _delete(self, form, _):
        for t in self._selected(form):
            del self.torrents[t["hash"]]
        return self._done()

    def _tags(self, *_):
        tags = {x for t in self.torrents.values() for x in t["tags"].split(", ") if x}
        return 200, sorted(tags)

    def _addTags(self, form, _):
        for t in self._selected(form):
            t["tags"] = ", ".join(x for x in [t["tags"], *form["tags"].split(",")] if x)
        return self._done()

    def _removeTags(self, form, _):
        for t in self._selected(form):
            gone = form["tags"].split(",")
            t["tags"] = ", ".join(x for x in t["tags"].split(", ") if x not in gone)
        return self._done()

    def _categories(self, *_):
        return 200, self.categories

    def _createCategory(self, form, _):
        if form["category"] in self.categories:
            return 409, "Unable to create category"
        self.categories[form["category"]] = {"name": form["category"], "savePath": ""}
        return self._done()

    def _setCategory(self, form, _):
        category = form.get("category", "")
        if category and category not in self.categories:
            return 409, "Incorrect category name"
        for t in self._selected(form):
            t["category"] = category
        return self._done()

    def _handler(fake):
        class Handler(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def _serve(self):
                raw = self.rfile.read(int(self.headers.get("Content-Length") or 0))
                form, files = parse_body(self.headers.get("Content-Type", ""), raw)
                cookies = dict(
                    c.strip().split("=", 1)
                    for c in self.headers.get("Cookie", "").split(";")
                    if "=" in c
                )
                action = urlsplit(self.path).path.removeprefix("/api/v2/")
                with fake._lock:
                    status, body, headers = fake.handle(
                        self.command, action, form, files, cookies.get(fake.cookie)
                    )
                    out = (body if isinstance(body, str) else json.dumps(body)).encode()
                self.send_response(status)
                for k, v in headers.items():
                    self.send_header(k, v)
                if status != 204:
                    self.send_header("Content-Length", str(len(out)))
                self.end_headers()
                if status != 204 and self.command != "HEAD":
                    self.wfile.write(out)

            do_GET = do_POST = do_HEAD = _serve

            def log_message(self, *_):
                pass

        return Handler


def parse_body(content_type: str, raw: bytes) -> tuple[dict, list[bytes]]:
    if not content_type.startswith("multipart/"):
        return {k: v[0] for k, v in parse_qs(raw.decode()).items()}, []
    form, files = {}, []
    msg = email.message_from_bytes(f"Content-Type: {content_type}\r\n\r\n".encode() + raw)
    for part in msg.get_payload():
        data = part.get_payload(decode=True)
        if part.get_filename():
            files.append(data)
        else:
            name = part.get_param("name", header="content-disposition")
            form[name] = data.decode()
    return form, files
