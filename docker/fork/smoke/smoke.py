#!/usr/bin/env python3
"""Self-contained smoke test for the fork server image.

Drives the JWT bearer-token path against an already-running server (see run.sh /
compose.yml) to confirm the *packaged image* reads our token config and authenticates.
This is intentionally isolated from tests/integration - it carries its own key, config,
and token signing, so nothing here is coupled to the upstream integration test.

Requires `pyjwt` and `cryptography`.
"""
import os
import sys
import time
import urllib.error
import urllib.request

import jwt  # PyJWT

SCRIPT_DIR = os.path.dirname(os.path.realpath(__file__))
BASE_URL = os.environ.get("CLICKHOUSE_HTTP", "http://localhost:8123")

KID = "smoke-key-1"  # must match jwks.json / generate_keys.py
ISSUER = "https://smoke.example.com/"
AUDIENCE = "clickhouse"
PROCESSOR = "smoke_idp"  # must match <processor> in config.d/token_processors.xml

with open(os.path.join(SCRIPT_DIR, "jwt-private-key.pem"), encoding="utf-8") as _f:
    PRIVATE_PEM = _f.read()


def make_token(sub="alice", roles=None, iss=ISSUER, aud=AUDIENCE, exp_delta=3600, key=None):
    # The token always carries our KID. When `key` is a foreign key, the server still
    # finds our trusted key by that KID and fails signature verification - exercising
    # the rejection path.
    now = int(time.time())
    payload = {"sub": sub, "iat": now, "iss": iss, "aud": aud, "exp": now + exp_delta}
    if roles is not None:
        payload["clickhouse:roles"] = roles
    return jwt.encode(
        payload, key or PRIVATE_PEM, algorithm="RS256", headers={"kid": KID}
    )


def http_query(query, token):
    req = urllib.request.Request(
        BASE_URL + "/",
        data=query.encode(),
        headers={"Authorization": "Bearer " + token},
    )
    with urllib.request.urlopen(req, timeout=10) as resp:
        return resp.read().decode()


def wait_for_server(timeout=120):
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            with urllib.request.urlopen(BASE_URL + "/ping", timeout=5) as resp:
                if resp.status == 200:
                    return
        except Exception:
            time.sleep(2)
    raise SystemExit(f"server at {BASE_URL} did not become ready within {timeout}s")


def main():
    wait_for_server()

    # 1) A valid token authenticates and provisions the expected user.
    token = make_token(sub="alice", roles=["idp-admins"])
    user = http_query("SELECT currentUser()", token).strip()
    expected = f"jwt:{PROCESSOR}:alice"
    assert user == expected, f"expected provisioned user {expected!r}, got {user!r}"
    print(f"OK: valid token authenticated as {user}")

    # 2) A token signed by an untrusted key is rejected (403).
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import rsa

    other = rsa.generate_private_key(public_exponent=65537, key_size=2048).private_bytes(
        serialization.Encoding.PEM,
        serialization.PrivateFormat.PKCS8,
        serialization.NoEncryption(),
    ).decode()
    bad = make_token(sub="mallory", key=other)
    try:
        http_query("SELECT currentUser()", bad)
    except urllib.error.HTTPError as e:
        assert e.code == 403, f"expected 403 for untrusted token, got {e.code}"
        print("OK: token signed by untrusted key was rejected (403)")
    else:
        raise AssertionError("untrusted token was NOT rejected")

    print("smoke test passed")


if __name__ == "__main__":
    sys.exit(main())
