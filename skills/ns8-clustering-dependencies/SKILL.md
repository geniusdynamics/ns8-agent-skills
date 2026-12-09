---
name: ns8-clustering-dependencies
description: Implements multi-node clustering, shared service discovery, consumer-provider dependency tracking (modeled on ns8-opensearch, ns8-postgresql, ns8-openbao and ns8-mail) and multi-instance separation of concerns. Use when a module provides a service to other modules, consumes one, runs on several nodes, or must coordinate backup/update across instances.
---

# NS8 clustering & dependency tracking

## 1. Cross-node networking

- Internal services bind to `127.0.0.1` **and** the node's WireGuard mesh IP,
  never `0.0.0.0` on a public interface.
- Get the mesh IP from the cluster data, not from `hostname -I`:

  ```python
  rdb = agent.redis_connect(use_replica=True)
  vpn_ip = rdb.hget(f"node/{os.environ['NODE_ID']}/vpn", "ip_address")
  ```

- Firewall: internal mesh traffic is already inside the VPN; public ports are
  opened with `agent.add_public_service` and a `node:fwadm` authorization.

### Reaching the host from a rootless pod

Some apps must talk to a service on the node itself. Rootless Podman's
slirp4netns does not route to the host loopback by default; a pod can opt in:

```ini
ExecStartPre=/usr/bin/podman pod create ... \
    --network=slirp4netns:allow_host_loopback=true
```

(`ns8-termix` does exactly this.) Inside, the host loopback is reachable at
`10.0.2.2` (also `host.containers.internal`). Use it only when the app
genuinely needs a host service: it exposes the pod to everything the module
user can reach on the host. Prefer a dedicated port published on
`127.0.0.1` and documented in `environment`.

## 2. Service records (how modules discover each other)

A provider publishes a hash in Redis under its agent ID, then fires an event:

```python
with agent.redis_connect(privileged=True) as rdb:
    key = agent_id + "/srv/tcp/submission"
    rdb.hset(key, mapping={
        "port": "10587",
        "host": node_address,          # VPN IP
        "node": str(node_id),
        "user_domain": udomname,
        "module_uuid": module_uuid,
    })
    rdb.publish(agent_id + "/event/mail-settings-changed", json.dumps({...}))
```

(That is the real `ns8-mail` pattern; `ns8-opensearch` publishes
`<agent_id>/srv/tcp/opensearch` the same way.)

Consumers list records with:

```python
providers = agent.list_service_providers(rdb, "opensearch", "tcp")
# [{'module_id': 'opensearch1', 'module_uuid': ..., 'host': '10.5.4.1', 'port': '9200', ...}]
```

To enumerate every installed module (and its node), read the cluster hash -
it is a hash, not a key per module:

```python
for module_id, node_id in (rdb.hgetall("cluster/module_node") or {}).items():
    ...
```

(`ns8-mailcow`, `ns8-postal` and `ns8-warpgate` do this.)

Rules:

- Discover at configure time **and** handle the provider's
  `service-<name>-changed` event; a provider can move or be reconfigured.
- Validate the record (host, port, module_uuid) before using it; a starting
  provider may publish a partial record.
- Delete the service hash on destroy and publish the change event.

## 3. Consumer/provider linking

The `ns8-opensearch` contract is the reference implementation:

**Provider side** (`register-consumer` / `unregister-consumer` actions):

- Input: `consumer_module_id` (defaults to the caller), optional
  `consumer_module_uuid` (checked against the cluster), `index_prefix`.
- Create an isolated database/index prefix and a least-privilege user for the
  consumer; never return the admin credential.
- Return at least: `host`, `port`, `protocol`, `username`, `password`,
  `index_prefix`, `provider_module_id`, `provider_module_uuid`.
- Track the link (Redis set/hash under the provider) so the UI can list
  consumers and block an accidental uninstall.
- Grant the consumer role to the caller (`redis-exec SADD
  "${AGENT_ID}/roles/consumer" ...`) instead of trusting the payload.

**Consumer side** (`configure-module` and `destroy-module`):

1. Discover providers and list them in `get-configuration` for the UI.
2. On configure: reuse stored credentials when the provider did not change,
   otherwise call `register-consumer` and store the result in a 0600 env file
   (`search.env`, `db.env`).
3. On destroy: call `unregister-consumer` in `try/except` (the provider may
   already be gone), and drop the consumer-side dependency key in `finally`.

Asset: `assets/register-dependency.py`.

## 4. Multi-instance separation of concerns

From `ns8-carbonio-ce`, `ns8-nethvoice` and the mail stack:

- **One concern per module**: stateful engine (DB, search, object storage),
  stateless workers, and edge proxy can be separate modules on separate nodes.
- **Instance isolation**: every Redis key, volume, unit and container name is
  scoped by `MODULE_ID` (and `%N` / `%t` in systemd). Never a global name.
- **Coordinated lifecycle**: a consumer must survive the provider's backup,
  update and restart. Prefer retrying/backoff in the consumer over a tight
  restart loop, and pause workers during a provider backup window if needed.
- **Placement**: document which instance should live on a high-IOPS node;
  `org.nethserver.max-per-node` if only one instance per node makes sense.

## 5. Backup / restore / update across modules

- Back up each module's own state and volumes; the provider backs up its
  databases, the consumer backs up its env file (the credential can be
  re-issued, the data cannot).
- On restore, the consumer re-registers if its stored credential no longer
  works (provider UUID changed).
- After a provider update, re-read the service record before assuming the
  endpoint is unchanged.

## Checklist

- [ ] Internal ports bound to loopback + VPN IP only.
- [ ] Service record published/deleted with an event.
- [ ] Consumer registers once, stores a 0600 credential, unlinks on destroy.
- [ ] Provider tracks consumers and refuses unsafe removal.
- [ ] Every key and name scoped by `MODULE_ID`.
- [ ] Restore with a changed provider UUID handled.
