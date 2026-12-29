"""Settings of one developer and one Mac; see local.xcconfig.example."""

import os
from pathlib import Path

FILES = [
    Path(__file__).resolve().parent / "local.xcconfig",
    Path("~/.config/workout-app/local.xcconfig").expanduser(),
]


def setting(name: str) -> str:
    """The environment's value, else the settings files', else empty."""
    if os.environ.get(name):
        return os.environ[name].strip()
    for path in FILES:
        if not path.is_file():
            continue
        for line in path.read_text(encoding="utf-8").splitlines():
            key, equals, value = line.partition("=")
            if equals and key.strip() == name:
                return value.strip()
    return ""


def require(name: str) -> str:
    value = setting(name)
    if not value:
        raise SystemExit(f"Set {name} in scripts/local.xcconfig (see local.xcconfig.example).")
    return value
