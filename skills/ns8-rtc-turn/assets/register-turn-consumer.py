#!/usr/bin/env python3
#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""STUN/TURN discovery, linking and HMAC REST credentials for NS8 WebRTC consumers.

Works with an ns8-eturnal provider that implements register-turn-consumer /
unregister-turn-consumer. Verify the action names and payloads against the
installed provider's validate-input.json before relying on them.
"""
import base64
import hashlib
import hmac
import os
import time

import agent

TURN_ENV_FILE = "turn.env"


def discover_eturnal_instances():
    """Installed ns8-eturnal instances, for a get-configuration dropdown.

    cluster/module_node is a Redis hash {module_id: node_id}, not one key per
    module.
    """
    rdb = agent.redis_connect(use_replica=True)
    providers = []
    for module_id, node_id in sorted((rdb.hgetall("cluster/module_node") or {}).items()):
        if not module_id.startswith("eturnal"):
            continue
        providers.append({
            "module_id": module_id,
            "node_id": int(node_id) if node_id else None,
            "ui_name": rdb.get(f"module/{module_id}/ui_name") or module_id,
        })
    return providers


def generate_turn_rest_credentials(shared_secret, username_prefix="ns8", ttl=86400):
    """Ephemeral TURN REST credentials (coturn / eturnal 'secret')."""
    username = f"{int(time.time()) + ttl}:{username_prefix}"
    digest = hmac.new(shared_secret.encode("utf-8"), username.encode("utf-8"), hashlib.sha1).digest()
    return {"username": username, "password": base64.b64encode(digest).decode("utf-8"), "ttl": ttl}


def _task_ok(res, what):
    if res.get("exit_code") != 0:
        raise RuntimeError(f"{what} failed: {res.get('output')}")
    return res.get("output") or {}


def link_eturnal_provider(provider_id, persist_env=True):
    """Register this consumer and store the TURN settings in a 0600 file."""
    rdb = agent.redis_connect()
    consumer_id = os.environ["MODULE_ID"]

    res = agent.tasks.run(
        agent_id=f"module/{provider_id}",
        action="register-turn-consumer",
        data={"consumer_id": consumer_id},
        extra={"isNotificationHidden": True},
    )
    output = _task_ok(res, f"register-turn-consumer on {provider_id}")

    # Outbound dependency record for audits and the UI
    rdb.sadd(f"module/{consumer_id}/dependencies", provider_id)

    if persist_env:
        values = {
            "ETURNAL_PROVIDER_ID": provider_id,
            "TURN_URIS": ",".join(output.get("turn_uris", [])),
            "STUN_URIS": ",".join(output.get("stun_uris", [])),
            "TURN_SHARED_SECRET": output.get("turn_shared_secret", ""),
            "TURN_TTL": str(output.get("ttl", 86400)),
        }
        agent.write_envfile(TURN_ENV_FILE, values)
        os.chmod(TURN_ENV_FILE, 0o600)
    return output


def unlink_eturnal_provider(provider_id):
    """Best effort on destroy: the provider may already be gone."""
    rdb = agent.redis_connect()
    consumer_id = os.environ["MODULE_ID"]
    try:
        res = agent.tasks.run(
            agent_id=f"module/{provider_id}",
            action="unregister-turn-consumer",
            data={"consumer_id": consumer_id},
            extra={"isNotificationHidden": True},
        )
        if res.get("exit_code") != 0:
            print(f"Warning: could not unlink TURN consumer from {provider_id}: {res.get('output')}")
    except Exception as exc:  # noqa: BLE001 - removal must not depend on the provider
        print(f"Warning: could not unlink TURN consumer from {provider_id}: {exc}")
    finally:
        rdb.srem(f"module/{consumer_id}/dependencies", provider_id)
        if os.path.exists(TURN_ENV_FILE):
            os.remove(TURN_ENV_FILE)


if __name__ == "__main__":
    print("import this helper from an action (link_eturnal_provider / unlink_eturnal_provider)")
