#!/usr/bin/env python3
#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Non-destructive suspension of one hostname of a multi-site module.

The route is re-pointed to a local maintenance responder (which answers 503)
instead of being deleted, so the Let's Encrypt certificate keeps renewing and
the tenant data is untouched. Modeled on ns8-erpnext's site states; pair it
with the application's own maintenance/scheduler flags.
"""
import hashlib
import json
import os
from datetime import datetime, timezone
from pathlib import Path

import agent

SITES_STATE_FILE = Path("sites.json")
DEFAULT_REASON = "This site has been temporarily suspended by the administrator."


def route_key_for_domain(module_id, fqdn):
    digest = hashlib.sha1(fqdn.strip().lower().encode("utf-8")).hexdigest()[:8]
    return f"{module_id}-site-{digest}"


def load_sites():
    if SITES_STATE_FILE.exists():
        return json.loads(SITES_STATE_FILE.read_text(encoding="utf-8"))
    return {}


def save_sites(sites):
    SITES_STATE_FILE.write_text(json.dumps(sites, indent=2), encoding="utf-8")


def set_site_suspension(fqdn, suspend, app_upstream_url, suspended_upstream_url,
                        reason=DEFAULT_REASON, lets_encrypt=True):
    module_id = os.environ["MODULE_ID"]
    norm_fqdn = fqdn.strip().lower()
    sites = load_sites()
    if norm_fqdn not in sites:
        raise ValueError(f"unknown site {norm_fqdn!r} for module {module_id}")

    agent_id = agent.resolve_agent_id("traefik@node")
    if not agent_id:
        raise RuntimeError("no Traefik instance on this node")
    res = agent.tasks.run(
        agent_id=agent_id,
        action="set-route",
        data={
            "instance": route_key_for_domain(module_id, norm_fqdn),
            "url": suspended_upstream_url if suspend else app_upstream_url,
            "host": norm_fqdn,
            "http2https": True,
            "lets_encrypt": lets_encrypt,
        },
    )
    if res.get("exit_code") != 0:
        raise RuntimeError(f"traefik set-route failed: {res.get('output')}")

    site = sites[norm_fqdn]
    site["status"] = "suspended" if suspend else "active"
    if suspend:
        site["reason"] = reason
        site["suspended_at"] = datetime.now(timezone.utc).isoformat()
    else:
        site.pop("reason", None)
        site.pop("suspended_at", None)
    save_sites(sites)
    return site
