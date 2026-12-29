"""Pairing codes and one token per phone, one file each in the state folder, so
that `pair.py` and the running server never write the same file. Only hashes
of codes and tokens are stored. The state folder is never inside the data
folder, whose contents the server offers.

    {state-dir}/codes/{sha256 of the code}.json    until used or expired
    {state-dir}/phones/{phone id}.json             one per paired phone
    {state-dir}/seen/{phone id}                    its time is when it was last here
    {state-dir}/url                                the address links are made for
"""

from __future__ import annotations

import hashlib
import hmac
import json
import os
import re
import secrets
import time
from pathlib import Path
from urllib.parse import quote, urlsplit

import qr

DEFAULT_STATE_DIR = Path.home() / ".config" / "workout-progress"
CODE_SECONDS = 600
CODE_PATTERN = re.compile(r"^[0-9a-f]{24}$")
HOST_PATTERN = re.compile(r"^(\[::1\]|[A-Za-z0-9.-]+)(:[0-9]+)?$")
LOOPBACK = ("localhost", "127.0.0.1", "::1")


def digest(text: str) -> str:
    return hashlib.sha256(text.encode()).hexdigest()


def address_problem(url: str) -> str | None:
    """Why phones must not be sent to `url`, or None. HTTPS only, except on
    this computer itself."""
    parts = urlsplit(url)
    if not parts.hostname or parts.path.strip("/") or parts.query:
        return "the address must look like https://name"
    if parts.scheme == "https" or (parts.scheme == "http" and parts.hostname in LOOPBACK):
        return None
    return "pairing needs an https address"


class Pairing:
    def __init__(self, state_dir: Path):
        self.root = state_dir  # made when something is first written

    def _write(self, path: Path, text: str) -> None:
        for folder in (self.root, path.parent):
            folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        temp = path.with_name(f".{path.name}.{secrets.token_hex(4)}")
        with os.fdopen(os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as handle:
            handle.write(text)
        os.replace(temp, path)

    def _code_file(self, code: str) -> Path:
        return self.root / "codes" / f"{digest(code)}.json"

    def make_code(self, seconds: float = CODE_SECONDS) -> str:
        for path in (self.root / "codes").glob("*.json"):
            if not self._unexpired(path):
                path.unlink(missing_ok=True)
        code = secrets.token_hex(12)
        self._write(self._code_file(code), json.dumps({"expires": time.time() + seconds}))
        return code

    @staticmethod
    def _unexpired(path: Path) -> bool:
        try:
            return json.loads(path.read_text())["expires"] > time.time()
        except (OSError, ValueError, KeyError, TypeError):
            return False

    def code_is_current(self, code: str) -> bool:
        return bool(CODE_PATTERN.fullmatch(code)) and self._unexpired(self._code_file(code))

    def redeem(self, code: str, device: str) -> str | None:
        """The new phone's token, or None. A code works once."""
        if not CODE_PATTERN.fullmatch(code):
            return None
        path = self._code_file(code)
        current = self._unexpired(path)
        try:
            path.unlink()  # whoever removes it has used it
        except OSError:
            return None
        if not current:
            return None
        token = secrets.token_hex(32)
        phone = {"id": secrets.token_hex(4), "device": device[:100], "paired": time.time(), "token": digest(token)}
        self._write(self.root / "phones" / f"{phone['id']}.json", json.dumps(phone))
        return token

    def phones(self) -> list[dict]:
        found = []
        for path in (self.root / "phones").glob("*.json"):
            try:
                phone = json.loads(path.read_text())
                seen = self.root / "seen" / phone["id"]
                phone["seen"] = seen.stat().st_mtime if seen.exists() else None
                found.append(phone)
            except (OSError, ValueError, KeyError, TypeError):
                continue
        return sorted(found, key=lambda phone: phone.get("paired", 0))

    def phone_for(self, token: str) -> dict | None:
        """The paired phone holding this token, noting that it was here."""
        wanted = digest(token)
        found = None
        for phone in self.phones():
            if hmac.compare_digest(str(phone.get("token")), wanted):
                found = phone
        if found:
            (self.root / "seen").mkdir(mode=0o700, exist_ok=True)
            (self.root / "seen" / found["id"]).touch(mode=0o600)
        return found

    def remove(self, phone_id: str) -> bool:
        if not any(phone["id"] == phone_id for phone in self.phones()):
            return False
        (self.root / "phones" / f"{phone_id}.json").unlink(missing_ok=True)
        (self.root / "seen" / phone_id).unlink(missing_ok=True)
        return True

    @property
    def url(self) -> str | None:
        try:
            return (self.root / "url").read_text().strip() or None
        except OSError:
            return None

    @url.setter
    def url(self, value: str) -> None:
        self._write(self.root / "url", value + "\n")


def page(title: str, body: str) -> bytes:
    return f"""<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<style>
  :root {{ color-scheme: light dark; font: 17px/1.45 -apple-system, system-ui, sans-serif; }}
  body {{ margin: 0; min-height: 100dvh; display: grid; place-content: center; justify-items: center;
         gap: 20px; padding: 24px; box-sizing: border-box; text-align: center; }}
  h1 {{ font-size: 28px; margin: 0; }}
  p {{ margin: 0; max-width: 22em; opacity: .75; }}
  a {{ background: #0a7d5a; color: #fff; text-decoration: none; font-weight: 600; padding: 15px 44px; border-radius: 99px; }}
  svg {{ width: 260px; height: 260px; border-radius: 12px; }}
  .phone {{ display: contents; }}
  .computer {{ display: none; }}
  @media (pointer: fine) {{ .phone {{ display: none; }} .computer {{ display: contents; }} }}
</style>
<h1>{title}</h1>
{body}
</html>
""".encode()


def pair_page(host: str, code: str) -> bytes:
    """One button on a phone, a QR code on a computer. `host` is the name the
    page was asked for, already checked against HOST_PATTERN."""
    name = urlsplit("//" + host).hostname or ""
    address = ("http://" if name in LOOPBACK else "https://") + host
    app = f"workout://pair?url={quote(address, safe='')}&amp;code={code}"
    return page("Pair Daybench", f"""<div class="phone"><p>This pairs the Daybench app with your computer. Tailscale needs to be on.</p>
<a href="{app}">Open Daybench</a></div>
<div class="computer"><p>Point your iPhone's camera at this code, or scan it in the app under Progress, Export. It works once, for ten minutes.</p>{qr.svg(f"{address}/pair/{code}")}</div>""")


EXPIRED_PAGE = page(
    "Link no longer works",
    "<p>It was already used, or it is more than ten minutes old. Make a new one on your computer. "
    "If the app already shows your computer, there is nothing to do.</p>",
)
