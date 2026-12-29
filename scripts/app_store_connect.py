"""Small dependency-free App Store Connect API client used by repo scripts."""

from __future__ import annotations

import base64
import json
import os
from pathlib import Path
import subprocess
import time
from typing import Any, Mapping, Sequence
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

from local_settings import setting


API_ROOT = "https://api.appstoreconnect.apple.com"
DEFAULT_BUNDLE_ID = "com.moshechen.workoutapp.WorkoutApp"


class AppStoreConnectError(RuntimeError):
    """An actionable credential, transport, or App Store Connect API error."""


def base64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def _read_der_length(data: bytes, offset: int) -> tuple[int, int]:
    if offset >= len(data):
        raise AppStoreConnectError("Invalid DER signature: missing length")
    first = data[offset]
    offset += 1
    if first < 0x80:
        return first, offset
    length_bytes = first & 0x7F
    if length_bytes == 0 or length_bytes > 4 or offset + length_bytes > len(data):
        raise AppStoreConnectError("Invalid DER signature length")
    length = int.from_bytes(data[offset : offset + length_bytes], "big")
    return length, offset + length_bytes


def der_ecdsa_signature_to_jose(signature: bytes, component_size: int = 32) -> bytes:
    """Convert OpenSSL's ASN.1 ECDSA signature to JWT's fixed-width R || S."""
    if not signature or signature[0] != 0x30:
        raise AppStoreConnectError("Invalid DER signature: expected a sequence")
    sequence_length, offset = _read_der_length(signature, 1)
    if offset + sequence_length != len(signature):
        raise AppStoreConnectError("Invalid DER signature sequence length")

    components: list[bytes] = []
    for _ in range(2):
        if offset >= len(signature) or signature[offset] != 0x02:
            raise AppStoreConnectError("Invalid DER signature: expected an integer")
        integer_length, integer_offset = _read_der_length(signature, offset + 1)
        integer = signature[integer_offset : integer_offset + integer_length]
        if len(integer) != integer_length:
            raise AppStoreConnectError("Invalid DER signature integer length")
        offset = integer_offset + integer_length
        integer = integer.lstrip(b"\x00")
        if len(integer) > component_size:
            raise AppStoreConnectError("ECDSA signature component is too large")
        components.append(integer.rjust(component_size, b"\x00"))

    if offset != len(signature):
        raise AppStoreConnectError("Invalid DER signature: trailing data")
    return b"".join(components)


def _credential_value(name: str, setting_name: str) -> str:
    return os.environ.get(name, "").strip() or setting(setting_name)


class AppStoreConnectClient:
    def __init__(
        self,
        *,
        issuer_id: str | None = None,
        key_id: str | None = None,
        key_path: str | Path | None = None,
        timeout: float = 30,
    ) -> None:
        self.issuer_id = issuer_id or _credential_value(
            "APP_STORE_CONNECT_ISSUER_ID", "ASC_ISSUER_ID"
        )
        self.key_id = key_id or _credential_value(
            "APP_STORE_CONNECT_KEY_ID", "ASC_KEY_ID"
        )
        configured_path = key_path or os.environ.get("APP_STORE_CONNECT_KEY_PATH")
        self.key_path = Path(
            configured_path
            or f"~/.appstoreconnect/private_keys/AuthKey_{self.key_id}.p8"
        ).expanduser()
        self.timeout = timeout
        self._token: str | None = None
        self._token_expiration = 0

    def _make_token(self) -> str:
        if not self.key_path.is_file():
            raise AppStoreConnectError(
                f"App Store Connect private key not found: {self.key_path}"
            )

        now = int(time.time())
        header = base64url(
            json.dumps(
                {"alg": "ES256", "kid": self.key_id, "typ": "JWT"},
                separators=(",", ":"),
            ).encode()
        )
        payload = base64url(
            json.dumps(
                {
                    "iss": self.issuer_id,
                    "iat": now,
                    "exp": now + 15 * 60,
                    "aud": "appstoreconnect-v1",
                },
                separators=(",", ":"),
            ).encode()
        )
        signing_input = f"{header}.{payload}"
        try:
            result = subprocess.run(
                ["openssl", "dgst", "-sha256", "-sign", str(self.key_path)],
                input=signing_input.encode(),
                capture_output=True,
                check=True,
            )
        except FileNotFoundError as error:
            raise AppStoreConnectError("openssl is required to sign API tokens") from error
        except subprocess.CalledProcessError as error:
            detail = error.stderr.decode(errors="replace").strip()
            raise AppStoreConnectError(
                f"Unable to sign App Store Connect token: {detail or 'openssl failed'}"
            ) from error

        signature = der_ecdsa_signature_to_jose(result.stdout)
        self._token_expiration = now + 15 * 60
        self._token = f"{signing_input}.{base64url(signature)}"
        return self._token

    def token(self) -> str:
        if self._token is None or int(time.time()) >= self._token_expiration - 30:
            return self._make_token()
        return self._token

    def get(
        self,
        path: str,
        params: Mapping[str, str | int | Sequence[str]] | None = None,
    ) -> dict[str, Any]:
        encoded_params: list[tuple[str, str | int]] = []
        for key, value in (params or {}).items():
            if isinstance(value, (list, tuple)):
                encoded_params.extend((key, item) for item in value)
            else:
                encoded_params.append((key, value))
        query = urlencode(encoded_params)
        url = f"{API_ROOT}{path}{'?' + query if query else ''}"
        request = Request(url, headers={"Authorization": f"Bearer {self.token()}"})
        try:
            with urlopen(request, timeout=self.timeout) as response:
                return json.load(response)
        except HTTPError as error:
            try:
                response = json.loads(error.read())
            except (json.JSONDecodeError, UnicodeDecodeError):
                response = {}
            errors = response.get("errors", [])
            details = "; ".join(
                str(item.get("detail") or item.get("title") or item.get("code"))
                for item in errors
            )
            raise AppStoreConnectError(
                f"App Store Connect returned HTTP {error.code}"
                + (f": {details}" if details else "")
            ) from error
        except URLError as error:
            raise AppStoreConnectError(
                f"Unable to reach App Store Connect: {error.reason}"
            ) from error

    def app_id(self, bundle_id: str = DEFAULT_BUNDLE_ID) -> str:
        response = self.get(
            "/v1/apps", {"filter[bundleId]": bundle_id, "limit": 2}
        )
        apps = response.get("data", [])
        if not apps:
            raise AppStoreConnectError(f"No App Store Connect app found for {bundle_id}")
        if len(apps) > 1:
            raise AppStoreConnectError(
                f"Multiple App Store Connect apps found for {bundle_id}"
            )
        return str(apps[0]["id"])


def build_versions(response: Mapping[str, Any]) -> dict[str, str]:
    return {
        str(resource["id"]): str(resource.get("attributes", {}).get("version", "?"))
        for resource in response.get("included", [])
        if resource.get("type") == "builds"
    }


def crash_submission_rows(response: Mapping[str, Any]) -> list[dict[str, Any]]:
    versions = build_versions(response)
    rows: list[dict[str, Any]] = []
    for resource in response.get("data", []):
        attributes = resource.get("attributes", {})
        build_id = (
            resource.get("relationships", {})
            .get("build", {})
            .get("data", {})
            .get("id")
        )
        rows.append(
            {
                "id": resource.get("id"),
                "createdDate": attributes.get("createdDate"),
                "build": versions.get(str(build_id), "?"),
                "appUptimeInMilliseconds": attributes.get("appUptimeInMilliseconds"),
                "deviceModel": attributes.get("deviceModel"),
                "osVersion": attributes.get("osVersion"),
                "comment": attributes.get("comment"),
            }
        )
    return rows
