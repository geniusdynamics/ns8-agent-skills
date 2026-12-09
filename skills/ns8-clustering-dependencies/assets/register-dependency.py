#!/usr/bin/env python3
#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Link/unlink an NS8 consumer module to a shared provider.

Works with providers that implement the register-consumer contract (for
example ns8-opensearch: consumer_module_id / index_prefix in, host / port /
protocol / username / password / index_prefix / provider ids out).

Usage from an action:
    from register_dependency import link_provider, unlink_provider
    creds = link_provider("opensearch1", {"index_prefix": os.environ["MODULE_ID"]})
"""
import json
import os
import sys

import agent

ENV_FILE = "provider.env"


def _store(values):
    agent.write_envfile(ENV_FILE, values)
    os.chmod(ENV_FILE, 0o600)


def link_provider(provider_id, extra_payload=None):
    """Register with the provider once; reuse the stored credentials."""
    saved = agent.read_envfile(ENV_FILE) if os.path.exists(ENV_FILE) else {}
    if saved.get("PROVIDER") == provider_id and saved.get("PASSWORD"):
        return saved

    consumer_id = os.environ["MODULE_ID"]
    payload = {"consumer_module_id": consumer_id, **(extra_payload or {})}
    res = agent.tasks.run(
        agent_id=f"module/{provider_id}",
        action="register-consumer",
        data=payload,
        extra={"isNotificationHidden": True},
    )
    if res.get("exit_code") != 0:
        raise RuntimeError(f"register-consumer on {provider_id} failed: {res.get('output')}")

    out = res.get("output") or {}
    if not out.get("host"):
        raise RuntimeError(f"{provider_id} returned no endpoint: {json.dumps(out)[:300]}")

    values = {
        "PROVIDER": provider_id,
        "HOST": out["host"],
        "PORT": str(out["port"]),
        "PROTOCOL": out.get("protocol", "https"),
        "USERNAME": out.get("username", ""),
        "PASSWORD": out.get("password", ""),
        "RESOURCE": out.get("index_prefix") or out.get("database") or "",
        "PROVIDER_MODULE_ID": out.get("provider_module_id", provider_id),
        "PROVIDER_MODULE_UUID": out.get("provider_module_uuid", ""),
    }
    _store(values)

    # Outbound dependency record, for audit and pre-flight checks
    rdb = agent.redis_connect()
    rdb.sadd(f"module/{consumer_id}/dependencies", provider_id)
    return values


def unlink_provider(provider_id):
    """Best effort: removal must succeed even if the provider is already gone."""
    consumer_id = os.environ["MODULE_ID"]
    try:
        res = agent.tasks.run(
            agent_id=f"module/{provider_id}",
            action="unregister-consumer",
            data={"consumer_module_id": consumer_id},
            extra={"isNotificationHidden": True},
        )
        if res.get("exit_code") != 0:
            print(f"warning: unregister-consumer on {provider_id} failed: {res.get('output')}",
                  file=sys.stderr)
    except Exception as exc:  # noqa: BLE001 - never block module removal
        print(f"warning: cannot unlink from {provider_id}: {exc}", file=sys.stderr)
    finally:
        rdb = agent.redis_connect()
        rdb.srem(f"module/{consumer_id}/dependencies", provider_id)
        if os.path.exists(ENV_FILE):
            os.unlink(ENV_FILE)


if __name__ == "__main__":
    print("import this helper from an action (link_provider / unlink_provider)")
