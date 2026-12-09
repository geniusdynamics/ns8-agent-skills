---
name: ns8-multisite-dns
description: Implements multi-site and multi-domain routing with per-site states (active, suspended, stopped), per-site IP allowlists, and automated DNS record management through a dnshelper module (modeled on ns8-erpnext and ns8-wikijs). Use when one module instance serves several hostnames or sites, when a site must be suspended without losing its TLS certificate, or when a module needs A/MX/SPF/DKIM/DMARC records created.
---

# NS8 multi-site, multi-domain and DNS

## 1. Deterministic per-domain Traefik routes

Never cram several dynamically managed domains into one route name.

- Primary domain: `<module_id>` (the route the module creates in
  `configure-module`).
- Every additional site: `<module_id>-site-<sha1(fqdn)[:8]>`.
- Persist `{fqdn: route_key}` in `state/routes.json` (include it in
  `state-include.conf`).
- On every `configure-module`: `set-route` for the desired list, `delete-route`
  for anything that disappeared.
- Keep `passHostHeader` (the default) so multi-tenant apps still see the
  original `Host`, and add every FQDN to the app's allowed hosts.
- `destroy-module` deletes **all** routes it created, primary and secondary.
  Do not assume Traefik cleans them up.

Asset: `assets/sync_routes.py`.

### Apps that resolve the site from the Host header

TYPO3, Wiki.js and ERPNext keep one backend and map the incoming `Host` to a
site:

- **TYPO3**: one site configuration per domain
  (`config/sites/<id>/config.yaml`, each with its own `base: https://...`,
  languages and error handling). Set the trusted-hosts pattern
  (`$GLOBALS['TYPO3_CONF_VARS']['SYS']['trustedHostsPattern']`) to match every
  FQDN, and clear the cache after adding a site.
- **Wiki.js**: one site entry per domain in its administration.
- **ERPNext**: one Frappe site per domain, each with its own database and
  scheduler (`ns8-erpnext`, see its `docs/site-states.md`).

The Traefik side is identical for all of them: every FQDN gets its own route
to the same upstream, and the application's own site map decides what is
served. That is the difference from apps that need one container per site.

### One app, several hostnames (TacticalRMM)

Not every multi-hostname app is multi-site. TacticalRMM routes `app.<domain>`,
`api.<domain>` and `mesh.<domain>` to the same nginx container, which
dispatches by `Host`. The pattern: one Traefik route per hostname
(deterministic keys), all to the same upstream; expose the extra hostnames as
settings with defaults (`api.<host>`, `mesh.<host>`); document which hostname
serves what; and remember every hostname must resolve to the node.

## 2. Per-site states: active, suspended, stopped (`ns8-erpnext` model)

A site often needs to be paused without deleting its data. The production model
(`ns8-erpnext/docs/site-states.md`) has three states:

| State | Traefik route | What users get | App scheduler | Data |
| :--- | :--- | :--- | :--- | :--- |
| `active` | set | the site | as configured | untouched |
| `suspended` | **kept** (TLS renews) | HTTP 503 "site suspended" page | `maintenance_mode` + `pause_scheduler` | untouched |
| `stopped` | **removed** (404, no renewal) | 404; 503 on the module port | scheduler off | untouched |

Implementation rules:

1. **Two layers**: the edge (route points to a local 503 responder, or is
   removed) and the application (its own maintenance/scheduler flags).
2. Track `state/sites.json` with the state, reason, timestamp and the previous
   app flags (`prior`), so returning to `active` restores them exactly.
3. The 503 page comes from the module's frontend (an nginx server block per
   state), not from the app: it must answer even when the app is unhealthy.
4. Expose explicit actions: `set-site-state`, `list-sites`, `get-site-status`
   (read-only, no secret). Idempotent: re-running a state applies every step
   again, so a half-failed change can be retried.
5. Refuse contradictory actions while a site is not active (for example
   changing its maintenance flags).
6. Backup/restore/clone must carry `sites.json` and reapply routes and flags.

Asset: `assets/suspend_site.py` (a minimal version for a single-host module).

## 3. Per-site IP allowlists

Traefik enforces an allowlist with its `ipAllowList` middleware (the
`ip_allowlist` field of `set-route`), answering 403 to other clients:

- Validate and normalize addresses (`10.0.0.5` -> `10.0.0.5/32`).
- Empty means open.
- It only applies through Traefik: the module port on node loopback is not
  filtered. Do not present it as network-level protection.

## 4. DNS automation with `dnshelper`

Yes: this is the module's DNS story, for modules with DNS needs. For modules
that create tenant subdomains, need ACME DNS-01 wildcards, or publish mail
records:

1. **Discover** the provider at configure time (never hardcode its instance):
   look for a `dnshelper*` module in the cluster and offer it in the UI
   (`auto_dns_provider: "" | "dnshelper1"`).
2. **Inspect its actions before calling them** (zero-guessing rule): its
   `imageroot/actions/*/validate-input.json` is the contract. Action names
   differ between versions.
3. Upsert records (see the table below), tracking exactly what you created.
4. **Track ownership**: `state/dns-records.json` lists the records the module
   created. On site removal or destroy, delete only those, in a `try/except`.
5. **Graceful fallback**: never fail `configure-module` because dnshelper is
   absent or does not manage the zone. Return `pending_dns_records`
   (`[{type, host, value, ttl}]`) so the UI can show a copy-paste table.
6. With ACME DNS-01, coordinate with Traefik: the TXT record must exist before
   the challenge and must not be deleted during renewal.

| Need | Records |
| :--- | :--- |
| Web / tenant site | `A` / `AAAA` (or `CNAME`) |
| ACME DNS-01 | `TXT _acme-challenge.<domain>` |
| Mail | `MX`, `TXT` SPF, `TXT <selector>._domainkey`, `TXT _dmarc` |
| Matrix federation | `SRV _matrix._tcp.<domain>` (and `.well-known`) |
| SIP / WebRTC | `SRV _sip._tcp`, `_turn._udp`, ... |

### `.well-known` delegation (Matrix)

When the user identity domain (`server_name`, e.g. `example.com`) differs from
the homeserver hostname (`matrix.example.com`), serve on the apex:

- `/.well-known/matrix/server` -> `{"m.server": "matrix.example.com:443"}`
- `/.well-known/matrix/client` -> `{"m.homeserver": {"base_url": "https://matrix.example.com"}}`

with `Access-Control-Allow-Origin: *` and a JSON content type (browsers read
the client file cross-origin). The homeserver subdomain routes `/_matrix` and
`/_synapse` to Synapse. Optionally publish `_matrix._tcp` via dnshelper. See
`ns8-matrix` for the pod layout, and `ns8-rtc-turn` for the STUN/TURN link.

## Checklist

- [ ] Route keys deterministic; state file backed up.
- [ ] Removed domains/routes deleted, including in destroy.
- [ ] Host header preserved and allowed in the app.
- [ ] Suspension keeps the certificate; stop removes the route deliberately.
- [ ] App flags saved and restored.
- [ ] DNS records owned, tracked, cleaned; manual fallback shown.
