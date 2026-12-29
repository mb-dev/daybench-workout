#!/usr/bin/env python3
"""
Retrieve the full crash log for a TestFlight crash submission.

Usage:
  python3 scripts/get-testflight-crash.py SUBMISSION_ID
  python3 scripts/get-testflight-crash.py SUBMISSION_ID --out crash.ips

Find submission IDs with scripts/list-testflight-crashes.py. Credentials use
the same defaults and APP_STORE_CONNECT_* overrides as that command.
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import sys

from app_store_connect import AppStoreConnectClient, AppStoreConnectError


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("submission_id")
    parser.add_argument("--out", type=Path, help="write the crash log to this path")
    parser.add_argument(
        "--metadata-json",
        action="store_true",
        help="print submission metadata as JSON before the crash log",
    )
    args = parser.parse_args()

    try:
        client = AppStoreConnectClient()
        metadata = client.get(
            f"/v1/betaFeedbackCrashSubmissions/{args.submission_id}",
            {
                "include": "build",
                "fields[betaFeedbackCrashSubmissions]": (
                    "createdDate,comment,deviceModel,osVersion,"
                    "appUptimeInMilliseconds,build"
                ),
                "fields[builds]": "version,uploadedDate",
            },
        )
        crash_response = client.get(
            f"/v1/betaFeedbackCrashSubmissions/{args.submission_id}/crashLog",
            {"fields[betaCrashLogs]": "logText"},
        )
        log_text = crash_response.get("data", {}).get("attributes", {}).get("logText")
        if not isinstance(log_text, str) or not log_text.strip():
            raise AppStoreConnectError(
                f"Crash log is not available for submission {args.submission_id}"
            )
    except AppStoreConnectError as error:
        sys.exit(f"error: {error}")

    if args.out:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(log_text, encoding="utf-8")
        print(f"wrote {args.out}")
        return
    if args.metadata_json:
        print(json.dumps(metadata, indent=2))
    print(log_text, end="" if log_text.endswith("\n") else "\n")


if __name__ == "__main__":
    main()
