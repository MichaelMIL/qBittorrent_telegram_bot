#!/usr/bin/env python3
"""Download the built web app into webapp/build/web.

CI builds the Flutter app on every push to main and attaches it to a GitHub
release as web.tar.gz. Run this after `git pull` (no Flutter needed):

    python update_web.py                 # newest release
    python update_web.py --tag build-12  # a specific one (to roll back)

Standard library only; runs on Python 3.8 and newer.
"""

from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
from pathlib import Path

REPO = "MichaelMIL/qBittorrent_telegram_bot"
ASSET = "web.tar.gz"
BASE_DIR = Path(__file__).resolve().parent
TARGET = BASE_DIR / "webapp" / "build" / "web"


def asset_url(tag: str | None) -> str:
    if tag:
        return f"https://github.com/{REPO}/releases/download/{tag}/{ASSET}"
    return f"https://github.com/{REPO}/releases/latest/download/{ASSET}"


def extract(archive: Path, dest: Path) -> None:
    with tarfile.open(archive, "r:gz") as tar:
        if hasattr(tarfile, "data_filter"):
            tar.extractall(dest, filter="data")
            return
        root = dest.resolve()
        for member in tar.getmembers():  # older Pythons: refuse anything odd
            path = (dest / member.name).resolve()
            if not (member.isfile() or member.isdir()) or root not in (path, *path.parents):
                raise SystemExit(f"Refusing to extract {member.name!r}")
        tar.extractall(dest)


def stale_warning(commit: str) -> str | None:
    """A note when the checked-out webapp/ is newer than the bundle."""

    def git(*args: str) -> subprocess.CompletedProcess:
        return subprocess.run(
            ["git", "-C", str(BASE_DIR), *args], capture_output=True, text=True, check=False
        )

    try:
        last = git("log", "-1", "--format=%H", "--", "webapp").stdout.strip()
        if not last or git("cat-file", "-e", f"{commit}^{{commit}}").returncode != 0:
            return None  # not a checkout, or the bundle is ahead of it
        if git("merge-base", "--is-ancestor", last, commit).returncode == 1:
            return (
                "Note: this checkout has web app changes newer than the bundle. "
                "CI may still be building; run this again in a few minutes."
            )
    except OSError:
        pass
    return None


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--tag", help="release tag to fetch (default: the latest release)")
    parser.add_argument("--url", help="fetch the archive from this URL instead")
    args = parser.parse_args()
    url = args.url or asset_url(args.tag)

    TARGET.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=TARGET.parent) as tmp:
        archive = Path(tmp) / ASSET
        print(f"Downloading {url}")
        try:
            with urllib.request.urlopen(url, timeout=60) as response, archive.open("wb") as out:
                shutil.copyfileobj(response, out)
        except OSError as e:
            print(f"Download failed: {e}", file=sys.stderr)
            return 1

        fresh = Path(tmp) / "web"
        fresh.mkdir()
        try:
            extract(archive, fresh)
        except (tarfile.TarError, OSError) as e:
            print(f"Not a usable bundle: {e}", file=sys.stderr)
            return 1
        if not (fresh / "index.html").exists():
            print("Not a usable bundle: no index.html in it.", file=sys.stderr)
            return 1

        # Swap in the new bundle; the old one is kept until the new one is in place.
        old = Path(tmp) / "old"
        if TARGET.exists():
            TARGET.rename(old)
        fresh.rename(TARGET)

    try:
        info = json.loads((TARGET / "build.json").read_text())
    except (OSError, ValueError):
        info = {}
    commit = str(info.get("commit", ""))
    print(
        f"Installed build {info.get('build', '?')} "
        f"({commit[:7] or 'unknown commit'}, built {info.get('built', '?')}) "
        f"into {TARGET.relative_to(BASE_DIR)}"
    )
    if commit and (note := stale_warning(commit)):
        print(note)
    print("Reload the page. Restart the bot (or web.py) only if it was started without a bundle.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
