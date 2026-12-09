# Robot Framework patterns for complex NS8 modules

The best suites in the corpus - `ns8-kumomta` above all, then `ns8-netbox`,
`ns8-copilot` and `ns8-tacticalrmm` - share a structure. Copy the structure,
not just the tests.

## 1. One suite = one narrative

A suite installs once and walks a story: install, configure, feature A,
feature B, disable, remove. Tests share suite variables and run in order.
Do not reinstall per test.

```
Check if app is installed correctly
Check if app can be configured
Check if the configuration reads back without secrets
Check if the secrets are private files
Check if the listeners answer ...
Check if a wrong password is rejected
...
Check if app is removed correctly
```

Separate suites for separate concerns: `app.robot` and `app_cluster.robot`
(multi-node), with the cluster suite's `[Documentation]` describing the
scenario in prose before the code.

## 2. Abstract the actions into keywords

Every real action goes through one helper that checks the exit code and parses
the JSON, so a failure prints the action and its output:

```robot
Run action
    [Arguments]    ${action}    ${data}={}
    ${output}  ${rc} =    Execute Command    api-cli run module/${module_id}/${action} --data '${data}'
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}  0    ${action} failed: ${output}
    ${result} =    Evaluate    json.loads($output)    modules=json
    RETURN    ${result}

Configure
    [Arguments]    ${data}
    ${result} =    Run action    configure-module    ${data}
    RETURN    ${result}
```

Domain keywords then read like the feature: `Domain is queued`,
`Submission key exists`, `Smarthost providers`, `Action fails with`.

## 3. Variables are fixtures

Declare every host, user, password and fake endpoint at the top, with a
comment. Use the reserved `.test` TLD for names that must not resolve, and
TEST-NET-1 (`192.0.2.0/24`, RFC 5737) for a destination that must never answer:

```robot
${TEST_HOST}       mx.ns8-ci.test
${DEFER_DOMAIN}    defer.ns8-ci.test    # inbound route to TEST-NET-1: the message defers
${VAULT_TOKEN}     ci-dummy-vault-token-4242
```

## 4. Probes that mean something

An HTTP check is only useful if it distinguishes the states you care about:

| Status | Meaning |
| :--- | :--- |
| `000` | nothing answers (container down, port not published) |
| `404` | Traefik has no route (wrong host, route not created) |
| `502` / `503` | the app is not listening yet (migrations, crashed worker) |
| `401` / `403` | the app answers, auth is required (a pass for a UI probe) |
| `200` | ready |

Encode it explicitly:

```robot
Web UI answers
    # 2xx, 3xx, 401 and 403 mean the app answers. 000, 404, 5xx fail.
    ${status} =    Get HTTP status    ${HOST}    https://${HOST}/
    Should Match Regexp    ${status}    ^(2..|3..|401|403)$    The web UI answered HTTP ${status}
```

Other useful probes:

- SMTP banner and `RCPT TO` over a real socket (a Python helper),
- submission accepted after `AUTH` and queued (`get-queue-status`),
- unauthenticated relay denied,
- admin API and metrics endpoints require credentials,
- a page contains the application's name (frontend really served).

## 5. Negative and security tests are first-class

KumoMTA tests both the good and the bad path: wrong password rejected,
unauthenticated relaying denied, forged SRS rejected, unknown/disabled alias
rejected, a destination in use cannot be removed, a wrong integration
credential rejected, an unverified domain cannot send.

Security assertions that belong in every suite:

```robot
Check if the configuration reads back without secrets
    ${output}  ${rc} =    Execute Command    api-cli run module/${module_id}/get-configuration --data '{}'
    ...    return_rc=True
    ${secrets} =    Execute Command    runagent -m ${module_id} bash -c 'cat mysql.env minio.env secrets.env | cut -d= -f2- | grep -vx -e copilot -e ""'
    @{values} =    Split To Lines    ${secrets}
    Should Not Be Empty    ${values}
    FOR    ${value}    IN    @{values}
        Should Not Contain    ${output}    ${value}
    END

Check if the secrets stay out of the environment
    ${output}  ${rc} =    Execute Command    runagent -m ${module_id} bash -c 'grep -cE "PASSWORD|SECRET|ENCRYPTION_KEY" environment; stat -c %a mysql.env secrets.env'
    ...    return_rc=True
    Should Be Equal As Strings    ${output}    0\n600\n600
```

## 6. Fakes for external services

When the module talks to OpenBao, rspamd, a webhook or an SMTP relay, run a
**real HTTP/TCP server** in the VM - never monkeypatch the module code.
`ns8-kumomta/tests/fake_openbao.py` is a 80-line in-memory KV v2 server:
`GET/POST /v1/<mount>/data/<path>` with `X-Vault-Token`. Start it on a
loopback port, point the module at it, assert what it received
(`fake_webhook.py` writes a JSONL file), stop it.

Why: the fake exercises the same client code as production (URL building,
auth header, JSON shape), and it can be used to test failure modes (wrong
token -> 403).

## 7. Cluster tests on one VM

`ns8-kumomta/tests/kumomta_cluster.robot` runs two instances of the module on
a single test node:

- a throwaway shared store (Valkey) bound to the VPN address, with the ACL of a
  real client (`+@all -@admin -@dangerous`);
- the second instance joins the first (`cluster_join`), without restarting it;
- checks: shared throttle store, per-IP limits, DKIM imported from a peer and
  never regenerated, revocation blocks further joins, a store outage falls
  back to local throttles and keeps sending, an instance leaves the cluster,
  then a real `ns8-valkey` is used through `grant-client`.

Lesson: multi-node behavior can be tested meaningfully on one VM by running
two instances and a real shared service. Do not claim HA is tested - claim
what you tested.

## 8. The upgrade scenario

```robot
${SCENARIO}    install
Check if a populated standalone instance survives the update
```

Keep the state populated before the update, run the update, then re-check the
features. `ns8-kumomta` uses the `${SCENARIO}` variable for this; a suite that
never reads it runs the install leg on every distro.

## 9. Bounded waits and diagnostics

```robot
Wait Until Keyword Succeeds    15 min    10 sec    Web UI answers
```

- Never an unbounded wait, never `Sleep` as the only synchronization.
- Put a diagnostic teardown on failure: `systemctl --user status`,
  `journalctl`, `podman ps -a`, `podman logs`, written to the Robot log.
- Upload `tests/output/`, `log.html`, `report.html` and the VM journal as CI
  artifacts.

## 10. Robot gotchas

- `%{...}` is an environment variable in Robot. A shell format such as
  `curl -w '%{http_code}'` must be escaped as `\%{http_code}` (the NetBox and
  TacticalRMM suites do this), or avoided entirely by checking curl's exit
  code. `%{HOME}` in `__init__.robot` is legitimate.
- `Execute Command ... return_rc=True` returns `[stdout, rc]`: unpack it
  (`${out} ${rc} =`) before string matching.
- Quote JSON payloads carefully: `json.loads($output)` works when the JSON has
  no spaces; `json.loads(r'''${output}''')` is safer.
- `Set Suite Variable` for the module id, `Set Global Variable` if a keyword
  in another suite file needs it.

## 11. UI screenshots

NetBox and TacticalRMM take screenshots of the module pages with the Browser
(Playwright) library:

```robot
Take screenshots
    [Tags]    ui
    Import Library    Browser
    New Browser    chromium    headless=True
    New Context    ignoreHTTPSErrors=True
    Login to cluster-admin
    Go To    https://${NODE_ADDR}/cluster-admin/#/apps/${module_id}
    Wait For Elements State    iframe >>> h2 >> text="Status"    visible    timeout=10s
    Sleep    5s
    Take Screenshot    filename=${OUTPUT DIR}/browser/screenshot/1._Status.png
```

Tag it `ui` so the headless part of CI can skip it, and store the screenshots
where the workflow uploads them (they can feed the Software Center listing).

## 12. Checklist

- [ ] One install per suite, tests ordered as a story.
- [ ] Every action through a checked helper.
- [ ] Fixtures declared as variables; `.test` hosts.
- [ ] HTTP probes distinguish 000/404/5xx/401/200.
- [ ] At least one negative test per feature and the security assertions
      (no secret in output, no secret in environment, 0600 files).
- [ ] Fakes as real local servers for external dependencies.
- [ ] Cluster suite for multi-node behavior (two instances, shared store).
- [ ] Upgrade scenario keeps a populated instance.
- [ ] Bounded waits; diagnostics and artifacts on failure.
- [ ] No `%{...}` in commands (or escaped `\%{...}`).
