"""Which web pages, and under which host names, may talk to the server."""

import ipaddress
import re
from urllib.parse import urlsplit

from starlette.datastructures import Headers
from starlette.middleware.cors import CORSMiddleware
from starlette.responses import JSONResponse

from .api import auth_required

LOCAL = {"localhost", "127.0.0.1", "::1"}
DEFAULT_PORTS = {"http": 80, "https": 443}


def _split(netloc: str) -> tuple[str, int | None]:
    """(lower-case host, port); an empty host if it makes no sense."""
    try:
        parts = urlsplit(f"//{netloc}")
        return (parts.hostname or "").removesuffix("."), parts.port
    except ValueError:
        return "", None


def is_lan_host(host_header: str) -> bool:
    """An address or a name that only the local network can define. Any other
    name may belong to a web page whose owner points it at this machine to get
    around the browser's same-origin rule (DNS rebinding)."""
    host, _ = _split(host_header)
    try:
        ipaddress.ip_address(host)
        return True
    except ValueError:
        return bool(re.fullmatch(r"[\w-]+|([\w-]+\.)+(local|lan|home\.arpa)", host))


def is_own_origin(origin: str, host_header: str) -> bool:
    """Same origin as the request itself, or a page on the browser's own
    machine (`flutter run -d chrome`)."""
    scheme, _, netloc = origin.partition("://")
    default = DEFAULT_PORTS.get(scheme.lower())
    host, port = _split(netloc)
    if default is None or not host:  # e.g. "null"
        return False
    if host in LOCAL:
        return True
    own_host, own_port = _split(host_header)
    return (host, port or default) == (own_host, own_port or default)


class OriginGuard:
    """With a login, any origin may call the API: the app can be pointed at
    another server, and the token has to be sent by hand. Without one, every
    web page that someone on the network opens would be an admin, so only the
    app itself gets through. Decided per request; the password can change."""

    def __init__(self, app):
        self.app = app
        self.any_origin = CORSMiddleware(app, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])

    async def __call__(self, scope, receive, send):
        if scope["type"] == "http" and not auth_required() and (problem := self._problem(scope)):
            return await JSONResponse({"detail": problem}, status_code=403)(scope, receive, send)
        await self.any_origin(scope, receive, send)

    @staticmethod
    def _problem(scope) -> str | None:
        headers = Headers(scope=scope)
        host, origin = headers.get("host", ""), headers.get("origin")
        if not is_lan_host(host):
            return (
                "Open the app by its IP address, like http://192.168.1.5:8765. "
                "Other names only work once an admin password is set."
            )
        if origin is not None and scope["path"].startswith("/api") and not is_own_origin(origin, host):
            return "Other websites can't use this server until an admin password is set."
        return None
