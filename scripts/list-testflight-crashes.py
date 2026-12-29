#!/usr/bin/env python3
"""
List TestFlight crash submissions for WorkoutApp.

Usage:
  python3 scripts/list-testflight-crashes.py
  python3 scripts/list-testflight-crashes.py --build 2393.4.58
  python3 scripts/list-testflight-crashes.py --json

Credentials default to the key used by scripts/release.sh. Override them with
APP_STORE_CONNECT_KEY_ID, APP_STORE_CONNECT_ISSUER_ID, and
APP_STORE_CONNECT_KEY_PATH.
"""

from __future__ import annotations

import argparse
import json
import sys

from app_store_connect import (
    AppStoreConnectClient,
    AppStoreConnectError,
    DEFAULT_BUNDLE_ID,
    crash_submission_rows,
)


def format_uptime(value: object) -> str:
    if not isinstance(value, (int, float)):
        return "?"
    seconds = value / 1000
    return f"{seconds:.1f}s" if seconds < 60 else f"{seconds / 60:.1f}m"


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle-id", default=DEFAULT_BUNDLE_ID)
    parser.add_argument("--build", help="only show one TestFlight build number")
    parser.add_argument("--limit", type=int, default=50, choices=range(1, 201))
    parser.add_argument("--json", action="store_true", help="emit machine-readable JSON")
    args = parser.parse_args()

    try:
        client = AppStoreConnectClient()
        app_id = client.app_id(args.bundle_id)
        params: dict[str, str | int] = {
            "sort": "-createdDate",
            "limit": args.limit,
            "include": "build",
            "fields[betaFeedbackCrashSubmissions]": (
                "createdDate,comment,deviceModel,osVersion,"
                "appUptimeInMilliseconds,build"
            ),
            "fields[builds]": "version",
        }
        if args.build:
            builds = client.get(
                "/v1/builds",
                {
                    "filter[app]": app_id,
                    "filter[version]": args.build,
                    "limit": 2,
                },
            ).get("data", [])
            if not builds:
                raise AppStoreConnectError(f"TestFlight build not found: {args.build}")
            params["filter[build]"] = str(builds[0]["id"])

        response = client.get(
            f"/v1/apps/{app_id}/betaFeedbackCrashSubmissions", params
        )
        rows = crash_submission_rows(response)
    except AppStoreConnectError as error:
        sys.exit(f"error: {error}")

    if args.json:
        print(json.dumps(rows, indent=2))
        return
    if not rows:
        print("No TestFlight crash submissions found.")
        return

    print(f"{'created':25} {'build':13} {'uptime':8} {'device / OS':28} submission id")
    print("-" * 105)
    for row in rows:
        created = str(row["createdDate"] or "?")[:24]
        build = str(row["build"] or "?")[:12]
        device = f"{row['deviceModel'] or '?'} / {row['osVersion'] or '?'}"[:27]
        print(
            f"{created:25} {build:13} {format_uptime(row['appUptimeInMilliseconds']):8} "
            f"{device:28} {row['id']}"
        )
        if row.get("comment"):
            print(f"  comment: {str(row['comment']).replace(chr(10), ' ')[:160]}")


if __name__ == "__main__":
    main()
