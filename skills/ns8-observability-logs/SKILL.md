---
name: ns8-observability-logs
description: Implements NS8 module metrics - the export-metrics command, Prometheus target registration for modules with their own exporter, alert rules - and optional structured log shipping to ns8-graylog (GELF/syslog) or ns8-opensearch. Use when a module should be observable without exposing internals publicly or filling the disk.
---

# NS8 observability: metrics and centralized logs

## 1. Metrics

The developer manual (<https://nethserver.github.io/ns8-core/modules/metrics/>)
defines two contracts. Choose one per module.

### A. `export-metrics` (default: no HTTP server, no open port)

The node runs `runagent -m <module_id> export-metrics` every 5 minutes
(`refresh-module-metrics.timer`) when `imageroot/bin/export-metrics` exists and
is executable. It prints the Prometheus text format on stdout and the node
serves it through `node_exporter`.

```python
#!/usr/bin/env python3
import os
import sys

import agent
import prometheus_client as prom

rdb = agent.redis_connect()
users = rdb.hget(f"module/{os.environ['MODULE_ID']}/stats", "active_users") or 0

prom.disable_created_metrics()  # the *_created series changes every run
registry = prom.CollectorRegistry()
active_users = prom.Gauge("myapp_active_users", "Users active in the last 24 hours", registry=registry)
active_users.set(users)
sys.stdout.buffer.write(prom.generate_latest(registry))
```

Rules:

- Valid text format, no timestamps; the node adds the `module="<module_id>"`
  label. Never set `module` or `module_id` yourself.
- Prefix metric names with the application (`nethvoice_`); never `node_`,
  `ns8_`, `go_` or `process_`.
- Finish in 30 seconds: read values that already exist (Redis), compute the
  rest in the module's own jobs. On timeout the node SIGKILLs the process
  group - no cleanup - so write files atomically.
- Errors go to stderr (copied to the journal). Invalid output is skipped for
  this module only (`node_textfile_scrape_error` = 1).
- Read-only: it must not change module state.

### B. Own exporter: register a Prometheus target

When the app already exposes `/metrics` (or runs an exporter sidecar:
`postgres_exporter`, `redis_exporter`, parsedmarc's Prometheus output):

- Bind it to `127.0.0.1` and the WireGuard mesh IP; never expose it through
  Traefik without authentication.
- Persist the port in `environment` (`METRICS_PORT`), counted in
  `org.nethserver.tcp-ports-demand`.
- Publish the target with the `metrics-target-changed` event; the exact record
  is documented in the [ns8-metrics README](https://github.com/NethServer/ns8-metrics#provisioning-prometheus).
  Inspect the installed `ns8-metrics` actions before calling them (zero-guessing
  rule); never hardcode `metrics1` - discover the instance.
- Deregister in `destroy-module` (in `try/except`) so no permanently `DOWN`
  target stays behind.

### Alert rules

A module ships its own rules in the Redis hash
`module/<module_id>/metrics_alert_rules`, one field per rule set, then emits
`metrics-alert-rules-changed` (Prometheus reloads without restart):

```yaml
alert: MyappTooManyUsers
expr: myapp_active_users > 100
for: 1h
labels:
  severity: warning
annotations:
  summary_en: Too many active users
  summary_it: Troppi utenti attivi
  description_en: Active users exceed the license limit
  description_it: Gli utenti attivi superano il limite della licenza
```

Module rules are scoped to their own `module_id` automatically and deleted
with the module. Always set `severity` (`warning` / `critical`) and the
`summary_/description_` annotations in `en` and `it`.

## 2. Centralized logs

Make it **optional**: a toggle in `configure-module` / `get-configuration` and
the UI, with the collector discovered from the cluster.

### Discovery

- `graylog*` -> `ns8-graylog` (GELF TCP/UDP, syslog TCP/UDP, Beats)
- `opensearch*` -> `ns8-opensearch` (HTTP(S) bulk)

Return the choices to the UI (`log_target_module`: `"" | "graylog1" | ...`).
`ns8-graylog` returns its ingestion ports in `get-configuration`
(`ingestion_ports`), so read them instead of assuming numbers.

### Graylog (GELF)

- Prefer GELF over TCP (`<vpn_ip>:<gelf_tcp_port>`) over UDP: bursts are not
  silently dropped.
- Add static fields: `_ns8_module_id`, `_ns8_node_id`, `_ns8_app`.
- If the app only logs to stdout/stderr: keep `--log-driver=journald` (so
  `journalctl --user -u <unit>` still works) and run a Vector/Fluent-bit
  sidecar that tails that unit and forwards to Graylog, with a capped disk
  buffer (256 MB) excluded from `state-include.conf`.

### OpenSearch

1. Call `register-consumer` on the target instance (see
   `ns8-clustering-dependencies`) to get an index prefix (`ns8-logs-<module_id>-*`),
   a retention policy and scoped writer credentials in a 0600 `logs.env`.
2. Bulk-index from the sidecar (`batch.max_events = 500`,
   `batch.timeout_secs = 5`), not one HTTP request per line.

## 3. Guardrails

- Keep journald rate limits bounded on noisy containers; do not disable them.
- Cap every forwarding buffer and keep it out of backups.
- Rotate app logs; a full `/var` breaks every module on the node.
- Document retention: who deletes the indexes (OpenSearch ISM, Graylog index
  sets) and where.

## Asset

- `assets/vector-forwarder.toml` - journald -> Graylog GELF Vector config with
  enrichment and a capped disk buffer.

## Checklist

- [ ] `export-metrics` executable, fast, read-only, correctly named - or an
      exporter target with a `metrics-target-changed` event.
- [ ] No reserved label; port persisted and VPN-bound for exporters.
- [ ] Alert rules (with severities) if the module ships any.
- [ ] Log shipping optional, discovered, not hardcoded.
- [ ] Buffers capped and excluded from backups.
- [ ] Retention documented.
