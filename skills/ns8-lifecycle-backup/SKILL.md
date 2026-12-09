---
name: ns8-lifecycle-backup
description: Implements the full NS8 module lifecycle - create, configure, destroy, backup/restore, clone, update - with state-include.conf, database dumps, restore hooks, versioned migrations and upgrade coordination. Use when a module holds state, must survive a restore on another node, or needs an update path.
---

# NS8 lifecycle, backup, restore and upgrades

## 1. The action set

| Action | When | Typical steps |
| :--- | :--- | :--- |
| `create-module` | install | generate secrets, bind domains, grant roles |
| `configure-module` | settings save, restore, clone | validate input, write env files, render config, routes, start services |
| `destroy-module` | removal | unlink providers, delete routes, clean DNS, remove public services |
| `restore-module` | backup restore | read the saved environment, restore volumes/DB, configure again with `lets_encrypt: false` |
| `clone-module` | duplicate instance | like restore but the new `MODULE_ID`/`MODULE_UUID` is already set |
| `update-module.d/` | module update | migrate state, restart units |

Steps inside one action are numbered scripts (`10configure`, `50traefik`,
`80start_services`...), run in order; each reads the action JSON on stdin.

## 2. What is backed up

Restic saves exactly what `imageroot/etc/state-include.conf` lists
(glob patterns, relative to the module state directory):

```
state/passwords.env
state/graylog.env
volumes/mongodb-data
volumes/datanode-data
```

Rules:

- Every persistent secret file and every volume whose data matters.
- Not transient queues, caches or buffer files.
- `module-dump-state` runs **before** Restic: dump the database there
  (`mongodump`, `pg_dump`, `sqlite3 .dump`) so the backup is consistent;
  `module-cleanup-state` removes the temporary dump afterwards.
- A backup of a live database volume is only acceptable when the app can
  recover from its crash state; otherwise dump.

## 3. restore-module

1. Read the saved environment (`state/environment` from the backup) and copy
   the keys the module needs (`06copyenv`).
2. Restore the volumes/DB (NS8 restores what was in the snapshot; extra
   hooks only if you transform it).
3. Run `configure-module` again with the restored values, but
   `lets_encrypt: false`: DNS may not point to the new node yet.
4. Reapply routes, re-bind domains, re-register with providers if their UUID
   changed.
5. Start services.

`clone-module` is the same, but from a running instance: secrets are copied,
routes are recreated, and the clone must not reuse the original's node IDs,
ports or provider credentials without re-registration.

## 4. Updates and migrations

- `imageroot/update-module.d/*` runs on module update: restart units, migrate
  config, and be idempotent (it can run again after a failure).
- Version the state: keep a `state/version` or infer from the presence of a
  file, and migrate forward only.
- Never delete data in a migration; move it to a `.bak` path.
- If the upstream app needs a database migration, run it once with a bounded
  timeout and log the result.
- Restart every unit explicitly (pod + children): restarting the pod alone
  does not restart its containers.

## 5. Feature profiles and selective services

Some modules bundle several roles (directory, MTA, web, proxy, backup) and a
deployment needs only some of them. `ns8-carbonio-ce` is the reference: read
its `configure-module` and unit files to see how roles are toggled.

Rules:

- **One schema**: a `profiles` / `features` object in `validate-input.json`,
  with defaults and at least one required entry (`minProperties: 1`).
- **One mapping table** in the code, not scattered `if`s:

  ```python
  PROFILES = {
      "directory": ["carbonio-directory.service"],
      "mail": ["carbonio-mta.service", "carbonio-imap.service"],
      "web": ["carbonio-web.service"],
  }
  REQUIRED = {"web": ["directory"], "mail": ["directory"]}
  ```

- **Explicit enable/disable**: `systemctl --user enable --now` for new
  profiles, `disable --now` for removed ones - never leave an orphan unit
  enabled after its profile is off.
- **Validate dependencies**: a profile that requires another is rejected with
  a field error (`{"field": "profiles", "error": "profile_requires_directory"}`),
  not a traceback.
- **Ports and firewall**: publish only the ports of enabled profiles. The
  reserved port demand stays (changing it needs a module update), but the
  public service lists only what runs.
- **No data loss**: disabling a profile stops services, it never deletes its
  volume or state; re-enabling restores it.
- **Backup and restore**: the enabled profile set lives in `state/` and is
  reapplied on restore.
- **UI**: checkboxes with a one-line description and a confirmation when
  disabling a profile that is serving traffic.

## 6. Coordination with other modules

- A provider backs up its databases; a consumer backs up its env file (the
  credential can be re-issued, the data cannot).
- After a restore, a consumer whose provider UUID changed must re-register
  (`register-consumer`), not reuse the old credential.
- On destroy, unlink in `try/except` so removal survives a missing provider.

## 6. Test it in QEMU

The Robot template in `ns8-repo-publisher/assets/test-module.robot` runs
backup -> remove -> restore -> verify. Read `read-backup-snapshots` patience:
a restore is slow; use `Wait Until Keyword Succeeds`, never an unbounded wait.

## Checklist

- [ ] `state-include.conf` covers every persisted secret and volume.
- [ ] Database dumped before Restic (if live-volume backup is unsafe).
- [ ] `restore-module` reconfigures with `lets_encrypt: false`.
- [ ] Provider links re-established after a restore.
- [ ] `update-module.d` migrations idempotent, non-destructive.
- [ ] Every unit restarted explicitly.
- [ ] Backup/restore exercised by the Robot suite.
