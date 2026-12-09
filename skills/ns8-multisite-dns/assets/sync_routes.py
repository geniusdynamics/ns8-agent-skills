#!/usr/bin/env python3
#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Deterministic multi-domain Traefik route reconciler (ns8-erpnext / ns8-wikijs pattern).

Call reconcile_site_routes() from configure-module with the full desired domain
list: it creates/updates the routes and deletes the ones that disappeared.
"""
import hashlib
import json
import os
from pathlib import Path

import agent

ROUTES_STATE_FILE = Path("routes.json")


def route_key_for_domain(module_id, fqdn):
    digest = hashlib.sha1(fqdn.strip().lower().encode("utf-8")).hexdigest()[:8]
    return f"{module_id}-site-{digest}"


def _traefik_agent_id():
    agent_id = agent.resolve_agent_id("traefik@node")
    if not agent_id:
        raise RuntimeError("no Traefik instance on this node")
    return agent_id


def _run_traefik(action, data):
    res = agent.tasks.run(agent_id=_traefik_agent_id(), action=action, data=data,
                          extra={"isNotificationHidden": True})
    if res.get("exit_code") != 0:
        raise RuntimeError(f"traefik {action} failed: {res.get('output')}")
    return res


def reconcile_site_routes(domains, upstream_url, lets_encrypt=True, http2https=True):
    module_id = os.environ["MODULE_ID"]
    normalized = sorted({d.strip().lower() for d in domains if d.strip()})

    previous = {}
    if ROUTES_STATE_FILE.exists():
        previous = json.loads(ROUTES_STATE_FILE.read_text(encoding="utf-8"))

    desired = {fqdn: route_key_for_domain(module_id, fqdn) for fqdn in normalized}

    # 1. Delete the routes of removed domains
    for old_fqdn, old_key in previous.items():
        if old_fqdn not in desired:
            try:
                _run_traefik("delete-route", {"instance": old_key})
            except Exception as exc:  # noqa: BLE001 - a stale route must not block
                print(f"Warning: cannot delete stale route {old_key} ({old_fqdn}): {exc}")

    # 2. Upsert the desired routes
    for fqdn, key in desired.items():
        _run_traefik("set-route", {
            "instance": key,
            "url": upstream_url,
            "host": fqdn,
            "http2https": http2https,
            "lets_encrypt": lets_encrypt,
        })

    ROUTES_STATE_FILE.write_text(json.dumps(desired, indent=2), encoding="utf-8")
    return desired
