# CLI and API introspection (zero guessing)

Never invent a flag, an environment variable or an endpoint. Discover it once,
then encode it. This is how the reference modules do it, and how the Graylog
preflight was reverse-engineered in practice.

## 1. The container's own surface

```bash
# What does the image run, and with which env?
podman inspect docker.io/graylog/graylog:6.1.16 --format '{{.Config.Entrypoint}} {{.Config.Cmd}} {{json .Config.Env}}'

# The binary's real flags (run it inside the image)
podman run --rm --entrypoint=/bin/sh docker.io/graylog/graylog:6.1.16 \
    -c 'graylog.jar help; graylog.jar server --help 2>&1 | head -40'

# What is baked into the config template?
podman run --rm --entrypoint=/bin/sh docker.io/graylog/graylog:6.1.16 \
    -c 'grep -nE "^#?(root_password_sha2|password_secret|mongodb_uri)" /usr/share/graylog/data/config/graylog.conf'
```

`podman inspect` and `--help` are cheap; a guessed env var is expensive
(Graylog silently ignores `GRAYLOG_ROOT_PASSWORD_SHA2` during the preflight and
prints a generated password instead).

## 2. Databases and sidecars

```bash
# Mongo: which collections does the app use?
podman exec mongodb-app mongosh --quiet graylog --eval 'db.getCollectionNames()'

# OpenSearch: is the API up, what indices exist?
podman exec opensearch-app curl -s http://127.0.0.1:9200/_cat/indices

# Any HTTP service: headers and status before body
podman exec graylog-app curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:9000/
```

## 3. The app's HTTP API

- Look for an OpenAPI document first: `/api/docs`, `/openapi.json`, `/api/swagger.json`,
  `/redoc`.
- If the app ships a web UI, its JavaScript bundle lists the endpoints it calls:

  ```bash
  curl -s -u admin:<pw> http://127.0.0.1:9000/ | grep -oE 'src="[^"]+\.js"'
  curl -s -u admin:<pw> http://127.0.0.1:9000/preflight.<hash>.js > /tmp/app.js
  grep -oE '"/api/[a-z0-9_/-]+"' /tmp/app.js | sort -u
  ```

  This found the Graylog preflight endpoints (`/api/ca/create`, `/api/generate`,
  `/api/renewal_policy`, `/api/status/finish-config`).
- State-changing calls often need a CSRF header: Graylog returns
  `CSRF protection header is missing` until you send `X-Requested-By`.
  Discover it from the error, then encode it in the helper.

## 4. NS8's own contracts

```bash
# What can this agent do, and with which schema?
api-cli run list-actions
api-cli run module/<module_id>/<action> --data '{}'   # schema errors show the expected input

# On the node: the action's JSON schemas
ls /var/lib/nethserver/<module>/actions/<action>/
cat /var/lib/nethserver/<module>/actions/<action>/validate-input.json

# What is actually configured (never guess env names):
runagent -m <module_id> env | sort
runagent -m <module_id> systemctl --user list-units
```

In Python actions, prefer the `agent` helpers over shell pipelines:
`os.environ`, `agent.set_env`, `agent.read_envfile`, `agent.write_envfile`,
`agent.tasks.run`, `agent.list_service_providers`, `agent.get_route`,
`agent.set_route`, `agent.bind_user_domains`, `agent.ldapproxy`.

## 5. Discovery before integration

When a feature depends on another module (`opensearch`, `openbao`, `oidc`,
`dns`, `metrics`):

```python
import agent
rdb = agent.redis_connect(use_replica=True)
providers = agent.list_service_providers(rdb, "opensearch", "tcp")
```

Then read the provider's schema before calling it:

```bash
gh api repos/<org>/<provider>/contents/imageroot/actions/register-consumer/validate-input.json --jq .content | base64 -d
```

or, if it is installed locally:

```bash
cat ~/.config/containers/... 2>/dev/null || true
api-cli run module/<provider>/register-consumer --data '{}'   # validation error lists the accepted fields
```

## 6. Record what you found

If a module like `ns8-casdoor` or `ns8-wikijs` is cloned in your workspace,
read how its actions call the upstream CLI from inside the container: the
principle is to use the app's own CLI or API instead of hand-writing its
configuration files.

Write the discovered contract in your module's `docs/` (endpoint, header,
payload, version/date). The next agent should not have to reverse-engineer it
again - and the next upstream release is where it will break.
