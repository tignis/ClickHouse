# Fork image smoke test

Isolated validation that the built fork server **image** boots and serves JWT bearer
authentication. Fully self-contained — own key (`jwt-private-key.pem` / `jwks.json`),
own config (`config.d/token_processors.xml`), own token signing (`smoke.py`) — with no
coupling to `tests/integration/test_token_authentication`. That upstream test validates
the auth *logic* against the binary; this validates the packaged *image*.

## Run locally

```bash
FORK_IMAGE=ghcr.io/tignis/clickhouse-server:x86_64-latest bash run.sh
```
Requires docker (with compose) and `pip install pyjwt cryptography`.

## What it checks

1. A token signed by the trusted key authenticates and provisions `jwt:smoke_idp:alice`.
2. A token signed by an untrusted key is rejected with `401`.

## Rotate keys

```bash
python3 generate_keys.py
```
