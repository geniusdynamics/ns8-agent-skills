*** Settings ***
Library           SSHLibrary
Library           Collections
Library           String
Suite Setup       Connect To NS8 Node
Suite Teardown    Close All Connections
Test Teardown     Run Keyword If Test Failed    Collect Module Diagnostics

*** Variables ***
${SSH_HOST}           127.0.0.1
${SSH_PORT}           2222
${SSH_USER}           root
${SSH_KEY}            ~/.ssh/id_rsa
# The module image under test (passed by test-module.sh on the command line)
${IMAGE_URL}          ghcr.io/geniusdynamics/myapp:0.0.0-dev.1
${MODULE_FQDN}        myapp.example.org
${SERVICE_NAME}       myapp
${BACKUP_REPO_NAME}   local-test-backup
${BACKUP_PATH}        /var/lib/nethserver/backup-test

*** Test Cases ***
Verify Cluster Readiness
    [Documentation]    NS8 cluster Redis, WireGuard and Traefik are healthy before testing.
    ${out}    ${rc} =    Execute Command    api-cli run cluster/get-cluster-status    return_rc=True
    Should Be Equal As Integers    ${rc}    0    msg=Cluster status check failed: ${out}

Install Module Instance
    [Documentation]    Install the module from the built container image.
    ${out}    ${rc} =    Execute Command    api-cli run cluster/add-module --data '{"image":"${IMAGE_URL}","node":1}'    return_rc=True
    Should Be Equal As Integers    ${rc}    0    msg=add-module failed: ${out}
    ${json} =    Evaluate    json.loads('''${out}''')    modules=json
    Set Suite Variable    ${MODULE_ID}    ${json['module_id']}
    Log    Installed module instance: ${MODULE_ID}    console=True

Configure Module And Verify Convergence
    [Documentation]    configure-module returns 0 and the rootless units converge.
    ${payload} =    Set Variable    {"host":"${MODULE_FQDN}","http2https":true,"lets_encrypt":false}
    ${out}    ${rc} =    Execute Command    api-cli run module/${MODULE_ID}/configure-module --data '${payload}'    return_rc=True
    Should Be Equal As Integers    ${rc}    0    msg=configure-module failed: ${out}
    Wait Until Keyword Succeeds    2 min    5 sec    Service Should Be Active    ${MODULE_ID}    ${SERVICE_NAME}
    Wait Until Keyword Succeeds    1 min    5 sec    HTTP Endpoint Should Respond    ${MODULE_FQDN}

Verify Secrets Are Not Exposed
    [Documentation]    No secret in the configuration output, the environment or a readable file.
    ${out}    ${rc} =    Execute Command    api-cli run module/${MODULE_ID}/get-configuration --data '{}'    return_rc=True
    Should Be Equal As Integers    ${rc}    0    msg=get-configuration failed: ${out}
    # Every value of every env file must be absent from the output
    ${secrets} =    Execute Command    runagent -m ${MODULE_ID} bash -c 'cat *.env 2>/dev/null | cut -d= -f2- | grep -vx -e "" | sort -u'
    @{values} =    Split To Lines    ${secrets}
    Should Not Be Empty    ${values}
    FOR    ${value}    IN    @{values}
        Should Not Contain    ${out}    ${value}
    END
    # No credential in the module environment (Redis)
    ${leaks} =    Execute Command    runagent -m ${MODULE_ID} bash -c 'grep -cE "PASSWORD|SECRET|TOKEN|ENCRYPTION_KEY" environment || true'
    Should Be Equal As Strings    ${leaks.strip()}    0
    # Every env file is private
    ${modes} =    Execute Command    runagent -m ${MODULE_ID} bash -c 'stat -c %a *.env 2>/dev/null | sort -u'
    Should Be Equal As Strings    ${modes.strip()}    600

Verify Backup And Restore Lifecycle
    [Documentation]    Back up, remove, restore and verify the module serves again.
    # The backup path of an instance is <module id>/<module uuid>: read the
    # UUID from the module environment instead of guessing it.
    ${uuid} =    Execute Command    bash -c "runagent -m ${MODULE_ID} env | grep '^MODULE_UUID=' | cut -d= -f2"
    ${backup_path} =    Set Variable    ${MODULE_ID}/${uuid}

    ${repo_out}    ${repo_rc} =    Execute Command
    ...    api-cli run cluster/add-backup-repository --data '{"name":"${BACKUP_REPO_NAME}","provider":"local","url":"${BACKUP_PATH}","password":"TestBackupPassword123!"}'
    ...    return_rc=True
    Should Be Equal As Integers    ${repo_rc}    0    msg=Cannot create the backup repository: ${repo_out}
    ${repo_json} =    Evaluate    json.loads('''${repo_out}''')    modules=json
    Set Suite Variable    ${REPO_ID}    ${repo_json['id']}

    ${bkp_out}    ${bkp_rc} =    Execute Command
    ...    api-cli run cluster/add-backup --data '{"name":"ci-backup","repository":"${REPO_ID}","schedule":"daily","schedule_hint":"0 2 * * *","retention":1,"instances":["${MODULE_ID}"],"enabled":true}'
    ...    return_rc=True
    Should Be Equal As Integers    ${bkp_rc}    0    msg=Cannot add the backup job: ${bkp_out}
    ${bkp_json} =    Evaluate    json.loads('''${bkp_out}''')    modules=json
    ${backup_id} =    Set Variable    ${bkp_json['id']}

    ${run_out}    ${run_rc} =    Execute Command    api-cli run cluster/run-backup --data '{"id":"${backup_id}"}'    return_rc=True
    Should Be Equal As Integers    ${run_rc}    0    msg=run-backup failed: ${run_out}

    ${rm_out}    ${rm_rc} =    Execute Command    api-cli run cluster/remove-module --data '{"module_id":"${MODULE_ID}","preserve_data":false}'    return_rc=True
    Should Be Equal As Integers    ${rm_rc}    0    msg=remove-module failed: ${rm_out}

    ${snap_out}    ${snap_rc} =    Execute Command    api-cli run cluster/read-backup-snapshots --data '{"repository":"${REPO_ID}","path":"${backup_path}"}'    return_rc=True
    Should Be Equal As Integers    ${snap_rc}    0    msg=read-backup-snapshots failed: ${snap_out}
    ${snaps} =    Evaluate    json.loads('''${snap_out}''')    modules=json
    ${snapshot_id} =    Set Variable    ${snaps[-1]['id']}

    ${rest_out}    ${rest_rc} =    Execute Command
    ...    api-cli run cluster/restore-module --data '{"repository":"${REPO_ID}","path":"${backup_path}","snapshot":"${snapshot_id}","node":1,"replace":false}'
    ...    return_rc=True
    Should Be Equal As Integers    ${rest_rc}    0    msg=restore-module failed: ${rest_out}
    ${rest_json} =    Evaluate    json.loads('''${rest_out}''')    modules=json
    Set Suite Variable    ${RESTORED_MODULE_ID}    ${rest_json['module_id']}

    Wait Until Keyword Succeeds    2 min    5 sec    Service Should Be Active    ${RESTORED_MODULE_ID}    ${SERVICE_NAME}
    Wait Until Keyword Succeeds    1 min    5 sec    HTTP Endpoint Should Respond    ${MODULE_FQDN}

Clean Up Restored Module
    [Documentation]    Clean uninstallation of the restored instance.
    ${out}    ${rc} =    Execute Command    api-cli run cluster/remove-module --data '{"module_id":"${RESTORED_MODULE_ID}","preserve_data":false}'    return_rc=True
    Should Be Equal As Integers    ${rc}    0    msg=Cleanup remove-module failed: ${out}

*** Keywords ***
Connect To NS8 Node
    Open Connection    ${SSH_HOST}    port=${SSH_PORT}    timeout=30s
    Login With Public Key    ${SSH_USER}    ${SSH_KEY}

Service Should Be Active
    [Arguments]    ${mod_id}    ${svc_name}
    ${out}    ${rc} =    Execute Command    runagent -m ${mod_id} systemctl --user is-active ${svc_name}    return_rc=True
    Should Be Equal As Integers    ${rc}    0    msg=Service ${svc_name} is not active in ${mod_id}: ${out}

# No %{...} in the command: Robot would read it as an environment variable.
# curl -f fails on an HTTP error, so the exit code is enough.
HTTP Endpoint Should Respond
    [Arguments]    ${fqdn}
    ${out}    ${rc} =    Execute Command    curl -k -s -o /dev/null -f --resolve ${fqdn}:443:127.0.0.1 https://${fqdn}/    return_rc=True
    Should Be Equal As Integers    ${rc}    0    msg=No HTTP answer from https://${fqdn}/: ${out}

Collect Module Diagnostics
    [Documentation]    Dump systemd, journal and rootless podman state when a test fails.
    Log    === COLLECTING QEMU FAILURE DIAGNOSTICS ===    level=WARN    console=True
    ${target_id} =    Get Variable Value    ${RESTORED_MODULE_ID}    default=${EMPTY}
    ${target_id} =    Set Variable If    '${target_id}' == ''    ${MODULE_ID}    ${target_id}
    Return From Keyword If    '${target_id}' == ''

    ${units} =    Execute Command    runagent -m ${target_id} systemctl --user --no-pager --full list-units --all
    Log    --- SYSTEMD UNITS (${target_id}) ---\n${units}    level=WARN

    ${journal} =    Execute Command    journalctl --no-pager -n 150 _UID=$(id -u ${target_id})
    Log    --- SYSTEMD JOURNAL (${target_id}) ---\n${journal}    level=WARN

    ${ps} =    Execute Command    runagent -m ${target_id} podman ps -a --format "table {{.Names}}\t{{.Status}}\t{{.Image}}"
    Log    --- PODMAN CONTAINERS (${target_id}) ---\n${ps}    level=WARN

    ${ctr_logs} =    Execute Command    runagent -m ${target_id} podman logs --tail 100 ${SERVICE_NAME}
    Log    --- CONTAINER LOGS (${SERVICE_NAME}) ---\n${ctr_logs}    level=WARN
