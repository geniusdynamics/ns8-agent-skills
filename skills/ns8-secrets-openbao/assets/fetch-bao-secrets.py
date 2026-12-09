#!/usr/bin/env python3
#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Fetch a KV v2 secret from OpenBao and write it as a systemd env file.

Runs as ExecStartPre for apps that cannot read OpenBao themselves. The output
(default: the systemd runtime directory, a tmpfs) is written atomically with
0600 permissions and never persisted to disk.

Environment:
  OPENBAO_ADDR       http://10.5.4.1:20003 or https://vault.example.org
  OPENBAO_TOKEN_FILE state/secrets/openbao.token (0600)
  OPENBAO_KV_MOUNT   ns8-kv (default)
  OPENBAO_KV_PREFIX  modules/<module_id> (default: derived from MODULE_ID)
  OPENBAO_SECRET_KEY config (default) - the key under the prefix
  OPENBAO_OUTPUT     output env file (default: $RUNTIME_DIRECTORY/app-secrets.env)
  MODULE_ID          the NS8 module id
"""
import json
import os
import sys
import tempfile
import urllib.error
import urllib.request


def fail(message):
    print(f"fetch-bao-secrets: {message}", file=sys.stderr)
    sys.exit(1)


def fetch(addr, token, mount, prefix, key):
    url = f"{addr.rstrip('/')}/v1/{mount}/data/{prefix}/{key}"
    req = urllib.request.Request(url, headers={"X-Vault-Token": token})
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            payload = json.load(resp)
    except urllib.error.HTTPError as exc:
        fail(f"OpenBao answered {exc.code} for {mount}/{prefix}/{key}")
    except (urllib.error.URLError, OSError) as exc:
        fail(f"OpenBao is unreachable at {addr}: {exc}")
    data = (payload.get("data") or {}).get("data")
    if not isinstance(data, dict):
        fail("the secret has no data map")
    return data


def main():
    addr = os.environ.get("OPENBAO_ADDR", "").strip()
    if not addr:
        fail("OPENBAO_ADDR is not set")
    token_file = os.environ.get("OPENBAO_TOKEN_FILE", "secrets/openbao.token")
    try:
        with open(token_file, encoding="utf-8") as fp:
            token = fp.read().strip()
    except OSError as exc:
        fail(f"cannot read the OpenBao token: {exc}")
    mount = os.environ.get("OPENBAO_KV_MOUNT", "ns8-kv")
    prefix = os.environ.get("OPENBAO_KV_PREFIX", f"modules/{os.environ.get('MODULE_ID', '')}")
    key = os.environ.get("OPENBAO_SECRET_KEY", "config")
    output = os.environ.get("OPENBAO_OUTPUT") or os.path.join(
        os.environ.get("RUNTIME_DIRECTORY", "/run"), "app-secrets.env")

    data = fetch(addr, token, mount, prefix, key)

    lines = []
    for name, value in sorted(data.items()):
        if not isinstance(value, (str, int, float)):
            continue
        text = str(value)
        if "\n" in text:
            # systemd env files do not support multi-line values
            continue
        lines.append(f"{name}={text}\n")

    directory = os.path.dirname(output) or "."
    fd, tmp = tempfile.mkstemp(dir=directory, prefix=".secrets-")
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as fp:
            fp.writelines(lines)
        os.replace(tmp, output)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


if __name__ == "__main__":
    main()
