"""Can the web server listen where it is told to?"""

import errno
import os
import socket


def port_problem(host: str, port: int) -> str | None:
    """None if host:port can be bound (port 0 checks the address alone), else
    a one-line reason. May look the host up, so not while holding a lock."""
    try:
        family, kind, proto, _, address = socket.getaddrinfo(
            host, port, type=socket.SOCK_STREAM, flags=socket.AI_PASSIVE
        )[0]
        with socket.socket(family, kind, proto) as s:
            # the same options as asyncio's own listener. Reuse: connections
            # lingering from a previous run don't make the port look taken (on
            # Windows it would make a taken port look free)
            if os.name == "posix":
                s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            if family == socket.AF_INET6:
                s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
            s.bind(address)
    except (OSError, UnicodeError) as e:
        code = getattr(e, "errno", None)
        if code == errno.EADDRINUSE:
            return f"Port {port} is already in use"
        if code == errno.EACCES:
            return f"Port {port} needs administrator rights"
        return f"This machine can't listen on {host}"
    return None
