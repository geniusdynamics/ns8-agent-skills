# Database upgrade paths

A database major version is a schema and on-disk-format change, not a bigger
number. The only safe universal migration is: back up, dump, restore into the
new version, verify, then switch. This file explains where "in place" is
allowed and where it is not.

## The rule for every database

1. **Take a dump, not only a volume copy.** `mysqldump`/`pg_dump` produce a
   logical backup the new major can import; a raw data directory often cannot
   be read by the new server.
2. **Restore the dump into the new version once, somewhere scratch**, before
   the real upgrade. A dump that has never been restored is a hope.
3. **Read the upstream upgrade notes for every intermediate major.** Databases
   support specific paths and refuse others.
4. **Keep the old image and a copy of the old data** until the app has run on
   the new one and the data has been checked.
5. **Downgrades are not supported.** Rollback means old image + old data copy.

## MariaDB / MySQL

- Version series change system tables and defaults. Upgrades are supported one
  major at a time and need the server's own upgrade tool
  (`mariadb-upgrade` for MariaDB, `mysql_upgrade` before 8.0, automatic in
  MySQL 8.0+).
- Dump: `mariadb-dump --single-transaction --routines --triggers --events
  --all-databases > all.sql` (or per database).
- Restore with the *new* client if the old one cannot read the new dump (and
  the reverse: an old client may not understand new syntax).
- Check `innodb_page_size`: a dump restores across page sizes, a raw data
  directory does not.
- Grants moved into `mysql.global_priv` in 10.4. Old dumps are upgraded by
  `mariadb-upgrade`; skipping it leaves users without passwords.
- Character set and collation defaults changed several times. After the
  upgrade, check `SHOW VARIABLES LIKE 'character_set%'` and the collation of
  critical tables.
- A MariaDB server and a MySQL client usually interoperate; a MySQL server and
  a MariaDB client often do not. Check what each image actually ships.

## PostgreSQL

- The major is the first number (16 → 17). Minor releases are in-place and
  safe; majors need `pg_upgrade` or dump/restore.
- Dump: `pg_dumpall -U postgres > all.sql`, or per database
  `pg_dump -Fc -d <db> > db.dump`.
- Extensions must exist for the new major (`pgvector`, `postgis`, ...): check
  the image really ships them before the switch.
- Check collation/ICU: an OS or glibc change can silently change sort order;
  reindex after the upgrade when that is possible.
- The NS8 `ns8-postgresql` module can provide the database to other modules;
  if this module only consumes it, the provider decides the version.

## MongoDB

- Each major upgrade requires the feature compatibility version (FCV) of the
  previous one: upgrade one major, then raise FCV, then upgrade again.
- `mongodump` first. MongoDB is often configuration data (Graylog uses it), so
  losing it hurts even when the app data is elsewhere.
- Check the app's supported Mongo range: an app upgrade and a Mongo upgrade in
  the same step make failures impossible to attribute.

## OpenSearch / Elasticsearch

- Take a snapshot into a repository before any change; that is the only real
  rollback.
- Within a major: rolling upgrade. Across majors: full restart upgrade, and
  read the breaking changes.
- Dashboards must match the engine's major; plugins (security) must match too.
- Graylog's Data Node is a wrapper: follow Graylog's release notes, not raw
  OpenSearch advice.

## Redis / Valkey

- Short-lived caches can simply be dropped. Session stores and queues cannot.
- RDB/AOF files are usually forward-compatible, but a major can change the
  format. Copy the data file, then check the new server loads it.
- A full dump/restore is cheap here; do it when in doubt.

## SQLite

- Copy the database *with* its `-wal` and `-shm` files, or use
  `sqlite3 db ".backup copy.db"`.
- App schema migrations run at start; keep the copy until the app answers.

## The migration checklist

```
[ ] Read the target version's upgrade guide and every intermediate one
[ ] List the data: volumes (labels), DB, uploads, config, state
[ ] Module backup, or DB dump + data copy
[ ] Restore test of the dump in a scratch container
[ ] Upgrade images and start
[ ] Health check: app responds, login works, row counts / file counts match
[ ] Keep old image + old data until the above passed
```
