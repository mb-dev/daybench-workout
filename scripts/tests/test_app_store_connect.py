from __future__ import annotations

import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


SCRIPTS_DIRECTORY = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS_DIRECTORY))

from app_store_connect import (  # noqa: E402
    AppStoreConnectClient,
    AppStoreConnectError,
    crash_submission_rows,
    der_ecdsa_signature_to_jose,
)


class DERConversionTests(unittest.TestCase):
    def test_pads_short_r_and_s_components(self) -> None:
        signature = bytes.fromhex("3006020101020102")

        raw = der_ecdsa_signature_to_jose(signature)

        self.assertEqual(len(raw), 64)
        self.assertEqual(raw[:32], b"\0" * 31 + b"\x01")
        self.assertEqual(raw[32:], b"\0" * 31 + b"\x02")

    def test_removes_der_positive_integer_prefix(self) -> None:
        r = b"\x80" + b"\x11" * 31
        s = b"\x90" + b"\x22" * 31
        signature = b"\x30\x46\x02\x21\x00" + r + b"\x02\x21\x00" + s

        self.assertEqual(der_ecdsa_signature_to_jose(signature), r + s)

    def test_rejects_non_sequence_data(self) -> None:
        with self.assertRaises(AppStoreConnectError):
            der_ecdsa_signature_to_jose(b"not DER")


class JWTTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which("openssl"), "openssl is required")
    def test_generates_app_store_connect_es256_token(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            key_path = Path(directory) / "AuthKey_TEST.p8"
            subprocess.run(
                [
                    "openssl",
                    "genpkey",
                    "-algorithm",
                    "EC",
                    "-pkeyopt",
                    "ec_paramgen_curve:P-256",
                    "-out",
                    str(key_path),
                ],
                capture_output=True,
                check=True,
            )
            client = AppStoreConnectClient(
                issuer_id="issuer", key_id="TEST", key_path=key_path
            )

            token = client.token()

        header, payload, signature = token.split(".")
        self.assertTrue(header)
        self.assertTrue(payload)
        self.assertEqual(len(signature), 86)


class CrashSubmissionRowsTests(unittest.TestCase):
    def test_joins_build_version_and_preserves_crash_metadata(self) -> None:
        response = {
            "data": [
                {
                    "id": "crash-1",
                    "attributes": {
                        "createdDate": "2026-07-20T01:02:03Z",
                        "appUptimeInMilliseconds": 825,
                        "deviceModel": "iPhone17_3",
                        "osVersion": "26.5",
                        "comment": "startup crash",
                    },
                    "relationships": {"build": {"data": {"id": "build-1"}}},
                }
            ],
            "included": [
                {
                    "type": "builds",
                    "id": "build-1",
                    "attributes": {"version": "2393.4.58"},
                }
            ],
        }

        self.assertEqual(
            crash_submission_rows(response),
            [
                {
                    "id": "crash-1",
                    "createdDate": "2026-07-20T01:02:03Z",
                    "build": "2393.4.58",
                    "appUptimeInMilliseconds": 825,
                    "deviceModel": "iPhone17_3",
                    "osVersion": "26.5",
                    "comment": "startup crash",
                }
            ],
        )


if __name__ == "__main__":
    unittest.main()
