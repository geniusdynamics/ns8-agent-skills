---
name: ns8-mail-ecosystems
description: Patterns for building advanced NS8 mail engines (ns8-mail, kumomta, carbonio-ce, postal, mailcow) and for registering a module as an NS8 mail provider so other modules auto-discover it. Use when a module sends or receives mail, manages domains/mailboxes, or needs submission/IMAP endpoints on the cluster.
---

# NS8 mail engines & mail provider registration

## 1. Announcing a module as an NS8 mail provider

`ns8-mail` publishes its endpoints in Redis and fires an event; consumers read
the service records. Copy that contract instead of inventing keys.

```python
# imageroot/actions/configure-module/90publish_srv_keys (real ns8-mail pattern)
node_id = int(os.environ["NODE_ID"])
agent_id = os.environ["AGENT_ID"]
module_uuid = os.environ["MODULE_UUID"]
udomname = os.environ["POSTFIX_ORIGIN"]
hostname = os.environ["MAIL_HOSTNAME"]

with agent.redis_connect() as rdb:
    node_address = rdb.hget(f"node/{node_id}/vpn", "ip_address")

with agent.redis_connect(privileged=True) as prdb:
    trx = prdb.pipeline()
    for name, port in (("imap", "143"), ("submission", "10587")):
        key = f"{agent_id}/srv/tcp/{name}"
        trx.delete(key).hset(key, mapping={
            "port": port, "host": node_address, "node": str(node_id),
            "user_domain": udomname, "module_uuid": module_uuid,
            "mail_hostname": hostname,
        })
    trx.publish(f"{agent_id}/event/mail-settings-changed", json.dumps({...}))
    trx.execute()
```

Rules:

- Publish on every configure, delete on destroy, and emit the change event.
- Consumers discover with
  `agent.list_service_providers(rdb, "submission", "tcp")` and validate
  `module_uuid` / `host` before use.
- Expose a **per-consumer** credential action (`register-mail-consumer` or the
  app's own) instead of sharing the postmaster password. Return
  `{host, port, username, password, tls}` and store the consumer in the
  provider's state.
- Bind submission/IMAP on the WireGuard mesh IP, not `0.0.0.0`.

Reference actions in `ns8-mail`: `add-domain`, `add-address`, `add-user-mailbox`,
`add-relay-rule`, `get-domain-dkim` / `set-domain-dkim`, `report-queue-status`,
`set-master-users`, `add-public-mailbox`. Read them before designing your own.

## 2. Advanced mail engine rules

From `ns8-mail`, `ns8-mailcow`, `ns8-postal` (local) and `ns8-kumomta`,
`ns8-carbonio-ce`:

- **Node-scoped ports** (`25`, `465`, `587`, `993`, `4190`, `110`): only one
  MTA per node can bind `25`. Count every port in
  `org.nethserver.tcp-ports-demand`, check availability in
  `configure-module`, and use a non-conflicting submission port on the VPN IP
  for an internal relay.
- **Queue and spool persistence**: keep queues on dedicated volumes; decide
  explicitly what is in `state-include.conf`. Back up DKIM keys, suppression
  lists and routing policy; leave transient queues out when they would bloat
  every snapshot.
- **DKIM**: generate a 2048-bit RSA (or Ed25519) key per sending domain, store
  the private key in `state/` (backed up), show the public TXT record, and
  publish it with dnshelper when available (`_domainkey`).
- **TLS**: STARTTLS on submission, implicit TLS on 465/993, certificates from
  Traefik or the module's own CA; never disable verification silently.
- **Smarthost compatibility**: a relay that speaks STARTTLS (587) cannot be
  used on an implicit-TLS port (465) and vice versa. The module reads the
  cluster smarthost at start and restarts when it changes (`ns8-copilot`
  documents that only STARTTLS works for it).
- **Filtering**: rspamd / clamav as sidecars with their own memory limits and
  persistent bayes/learning data.
- **Tracing and metrics**: postfix/kumomta logs to journald; queue depth as a
  Prometheus metric (see `ns8-observability-logs`).
- **Deliverability**: SPF, DMARC and rDNS are DNS/provider concerns; the module
  documents what it expects.

## 3. Multi-instance and separation of concerns

- One module per concern when the stack is large: MTA, store, webmail, filter.
  `ns8-carbonio-ce` and `ns8-nethvoice` split stateful engines from edge
  proxies for a reason - read their layout.
- Every key, volume, unit and container name is scoped by `MODULE_ID`.
- A consumer of your mail service keeps working (or fails clearly) when your
  module is backed up or restarted: retry with backoff, do not tight-loop.

## Checklist

- [ ] Service records published/deleted with the change event.
- [ ] Per-consumer credentials, no shared postmaster secret.
- [ ] Ports counted and checked; mesh binding.
- [ ] DKIM keys backed up; DNS records documented/published.
- [ ] Queue data policy explicit in `state-include.conf`.
- [ ] Metrics and log shipping optional but wired.
