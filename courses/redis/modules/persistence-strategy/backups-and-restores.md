---
id: backups-and-restores
title: Backups and restore drills
summary: "Back up a running server two ways: copy a fresh RDB snapshot, or, new in 8.10, freeze a consistent set of AOF files with BACKUP START, STATUS, SEAL, LIST and CLEANUP. Then do what most teams skip: restore each backup into a scratch server and prove the data is there."
minutes: 40
objectives:
  - 'Back up from RDB: trigger a snapshot, wait for it, copy it away with a timestamp'
  - Back up from the AOF with `BACKUP START`, `STATUS`, `SEAL`, `LIST` and `CLEANUP`
  - Abort a backup with `BACKUP ABORT`
  - Restore a backup into a scratch server and verify it
  - Plan retention and off-site copies
sources:
  - title: "Redis persistence"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/persistence/
  - title: "BACKUP START"
    url: https://redis.io/docs/latest/commands/backup-start/
---

## A server to back up

A private server on port 6435 with both persistence modes on and some data:

```console runnable
$ redis-cli -p 6435 SHUTDOWN NOSAVE 2> /dev/null; rm -rf ~/lab/prod ~/lab/backups && mkdir -p ~/lab/prod ~/lab/backups && redis-server --port 6435 --save '3600 1' --appendonly yes --dir ~/lab/prod --logfile ~/lab/prod/log --enable-debug-command local --daemonize yes; i=0; until [ "$(redis-cli -p 6435 PING 2> /dev/null)" = PONG ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done

$ redis-cli -p 6435 DEBUG POPULATE 50000 order 30 > /dev/null; redis-cli -p 6435 SET marker:1 before-backups
OK
```

## Backups from RDB

The simplest backup is a snapshot copied somewhere else. Trigger one, wait for it to finish, and copy the file with a timestamp in its name. Because the server writes a temporary file and renames it ([[rdb]]), `dump.rdb` is always complete:

```console runnable
$ redis-cli -p 6435 BGSAVE; i=0; until [ "$(redis-cli -p 6435 INFO persistence | sed -n 's/^rdb_bgsave_in_progress:\([0-9]\).*/\1/p')" = 0 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6435 INFO persistence | grep -E '^(rdb_bgsave_in_progress|rdb_last_bgsave_status|rdb_saves):'
Background saving started
rdb_bgsave_in_progress:0
rdb_last_bgsave_status:ok
rdb_saves:1

$ cp ~/lab/prod/dump.rdb ~/lab/backups/dump-$(date -u +%Y%m%dT%H%M%SZ).rdb; ls ~/lab/backups
dump-20261113T193627Z.rdb

$ redis-check-rdb ~/lab/backups/dump-*.rdb | tail -4 | head -1
[info] 50001 keys read
```

`BGSAVE` answers as soon as the child is forked, long before the file is written. Waiting for `rdb_bgsave_in_progress` to drop back to 0, then checking that `rdb_last_bgsave_status` says `ok`, makes sure the copy is the new snapshot and not the previous one, or no file at all on a fresh server. Two tempting signals do not work. `rdb_saves` grows when a snapshot *starts*, as soon as the child is forked, not when its file is written. `LASTSAVE` counts in whole seconds, so a fast snapshot can finish within the same second as the last one. In production a scheduled job does this hourly or daily, then sends the file to other storage, keeping, say, 48 hourly and 30 daily copies.

## Backups from the AOF: BACKUP

An RDB backup is only as recent as its snapshot. The AOF holds every write, but it is several files that change while you copy them. Redis 8.10's `BACKUP` commands freeze a consistent set:

```console runnable
$ redis-cli -p 6435 CONFIG GET backupdirname
1) "backupdirname"
2) "backupdir"

$ redis-cli -p 6435 BACKUP START
OK

$ i=0; until [ "$(redis-cli -p 6435 BACKUP STATUS | sed -n 2p)" = incrementing ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6435 BACKUP STATUS | head -2
state
incrementing

$ redis-cli -p 6435 SET marker:2 during-backup
OK

$ redis-cli -p 6435 BACKUP SEAL
OK

$ redis-cli -p 6435 BACKUP LIST
1) "/home/learner/lab/prod/backupdir/appendonly.aof.2.base.rdb"
2) "/home/learner/lab/prod/backupdir/appendonly.aof.2.incr.aof"
3) "/home/learner/lab/prod/backupdir/appendonly.aof.manifest"

$ redis-cli -p 6435 SET marker:3 after-seal
OK
```

The states:

1. **`BACKUP START`** begins a backup into `backupdirname`, a folder under `dir`. The server first rewrites the AOF, so the backup starts from a fresh base: the state is `snapshotting`.
2. When the rewrite is done, the state is **`incrementing`**: writes keep going into the backup's incremental file, so the backup follows the live data.
3. **`BACKUP SEAL`** freezes it: base, incremental file and manifest, as of that moment. `marker:2`, written before the seal, is in it; `marker:3` is not.
4. **`BACKUP LIST`** prints the frozen files' full paths, inside `backupdirname` under `dir`. Copy them away now.
5. **`BACKUP CLEANUP`** deletes the sealed files and returns to `idle`. Until then the sealed backup blocks the next one: `BACKUP START` answers `ERR A sealed backup exists, CLEANUP it first`.

```console runnable
$ mkdir -p ~/lab/backups/aof-1 && cp $(redis-cli -p 6435 BACKUP LIST) ~/lab/backups/aof-1/; ls ~/lab/backups/aof-1
appendonly.aof.2.base.rdb  appendonly.aof.2.incr.aof  appendonly.aof.manifest

$ redis-cli -p 6435 BACKUP CLEANUP; redis-cli -p 6435 BACKUP STATUS | head -2
OK
state
idle
```

A backup that is no longer wanted, or is taking too long, is cancelled with `BACKUP ABORT`, in either the `snapshotting` or the `incrementing` state. The state becomes `failed`, with the reason in `error`, and a new `BACKUP START` may follow at once:

```console runnable
$ redis-cli -p 6435 BACKUP START; redis-cli -p 6435 BACKUP ABORT; redis-cli -p 6435 BACKUP STATUS | head -4
OK
OK
state
failed
error
aborted by user
```

The live server's own AOF is untouched throughout: the backup files are separate, so copying them takes as long as it likes.

## Restore drills

A backup nobody has restored is a hope. Restore each into a scratch server on another port, and check it:

```console runnable
$ mkdir -p ~/lab/restore-rdb && cp ~/lab/backups/dump-*.rdb ~/lab/restore-rdb/dump.rdb && redis-server --port 6436 --save '' --dir ~/lab/restore-rdb --logfile ~/lab/restore-rdb/log --daemonize yes; i=0; until [ "$(redis-cli -p 6436 PING 2> /dev/null)" = PONG ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6436 DBSIZE; redis-cli -p 6436 MGET marker:1 marker:2 marker:3
(integer) 50001
1) "before-backups"
2) (nil)
3) (nil)

$ mkdir -p ~/lab/restore-aof && cp -r ~/lab/backups/aof-1 ~/lab/restore-aof/appendonlydir && redis-server --port 6437 --save '' --appendonly yes --dir ~/lab/restore-aof --logfile ~/lab/restore-aof/log --daemonize yes; i=0; until [ "$(redis-cli -p 6437 PING 2> /dev/null)" = PONG ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6437 DBSIZE; redis-cli -p 6437 MGET marker:1 marker:2 marker:3
(integer) 50002
1) "before-backups"
2) "during-backup"
3) (nil)

$ for p in 6435 6436 6437; do redis-cli -p $p SHUTDOWN NOSAVE; done
```

The RDB backup restored the data as of its snapshot. The AOF backup, placed as an `appendonlydir` in a scratch server's `dir`, restored everything up to the seal, including `marker:2`. Neither has `marker:3`, written after both backups. A drill like this, run on a schedule, catches the backups that would have failed when needed: an empty file, a wrong path, a version that cannot load it.

Two practices complete the picture:

- **Back up from a replica** when one exists, so the fork and disk work land away from the primary.
- **Keep copies off the machine**, in another place, so one disaster cannot take the server and its backups together.

```mistakes
- **Copying appendonlydir while the server writes to it.** The files can be inconsistent; use BACKUP START and SEAL.
- **Copying dump.rdb before BGSAVE has finished.** You get the previous snapshot, or none; wait for `rdb_bgsave_in_progress` to return to 0.
- **Forgetting BACKUP CLEANUP.** The sealed files stay in backupdirname, using disk.
- **Never restoring.** Prove each backup in a scratch server.
```

## Practice

```quiz
id: br-lastsave
question: Why wait for rdb_bgsave_in_progress to return to 0 before copying dump.rdb?
options:
  - The file is locked during a save
  - text: Until then, dump.rdb is still the previous snapshot, or missing
    correct: true
  - The wait writes the file
  - To slow the copy down
explain: The child writes a temporary file and renames it over dump.rdb only when it finishes.
```

```quiz
id: br-saves
question: Right after BGSAVE, rdb_saves has grown by one. Is the new snapshot on disk?
options:
  - Yes, rdb_saves counts finished snapshots
  - text: Not necessarily; rdb_saves counts a snapshot when it starts
    correct: true
  - Only if LASTSAVE changed too
  - Only with appendonly on
explain: The counter grows at the fork; rdb_bgsave_in_progress is still 1 while the child writes.
```

```quiz
id: br-states
question: In which BACKUP state does the backup follow new writes?
options:
  - snapshotting
  - text: incrementing
    correct: true
  - sealed
  - idle
explain: SEAL freezes it.
```

```quiz
id: br-seal
question: A key is written after BACKUP SEAL. Is it in the backup?
options:
  - Yes
  - text: No; the seal froze the backup's files
    correct: true
  - Only in the base
  - Only after CLEANUP
explain: marker:3 was missing from both restores.
```

```quiz
id: br-restore
question: How do you restore a sealed AOF backup?
options:
  - BACKUP RESTORE
  - text: Place its files as appendonlydir in a server's dir and start it with appendonly yes
    correct: true
  - Run redis-check-aof --fix on it
  - Load it with DEBUG RELOAD
explain: The manifest tells the server what to load.
```

```task
id: br-task
title: A sealed AOF backup
goal: |
  A private server on port 6438 has the AOF on and holds the key `ledger:balance`. Take a backup with the `BACKUP` commands, seal it, copy its files to `/home/learner/lab/aof-backup`, and clean up the server's backup folder so its backup state is `idle` again.
setup: |
  redis-cli -p 6438 SHUTDOWN NOSAVE >/dev/null 2>&1 || true
  rm -rf /tmp/bk-task /home/learner/lab/aof-backup
  mkdir -p /tmp/bk-task /home/learner/lab
  chmod 755 /tmp/bk-task
  chown learner:learner /home/learner/lab
  redis-server --port 6438 --save '' --appendonly yes --dir /tmp/bk-task --logfile /tmp/bk-task/log --daemonize yes
  i=0; until [ "$(redis-cli -p 6438 PING 2>/dev/null)" = PONG ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
  redis-cli -p 6438 SET ledger:balance 1250 >/dev/null
hints:
  - "`redis-cli -p 6438 BACKUP START`, then wait until `BACKUP STATUS` shows `incrementing`, then `BACKUP SEAL`."
  - "`BACKUP LIST` prints full paths: `mkdir -p ~/lab/aof-backup && cp $(redis-cli -p 6438 BACKUP LIST) ~/lab/aof-backup/`, then `BACKUP CLEANUP`."
checks:
  - name: the backup files were copied
    run: ls /home/learner/lab/aof-backup | grep -c 'manifest\|base\|incr'
    expect: "3"
  - name: the copy restores the key
    run: rm -rf /tmp/bk-check && mkdir -p /tmp/bk-check && cp -r /home/learner/lab/aof-backup /tmp/bk-check/appendonlydir && redis-server --port 6439 --save '' --appendonly yes --dir /tmp/bk-check --logfile /tmp/bk-check/log --daemonize yes; i=0; until [ "$(redis-cli -p 6439 PING 2>/dev/null)" = PONG ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6439 GET ledger:balance; redis-cli -p 6439 SHUTDOWN NOSAVE > /dev/null 2>&1
    expect: "1250"
  - name: the server is idle again
    run: redis-cli -p 6438 BACKUP STATUS | sed -n 2p
    expect: idle
solution: |
  redis-cli -p 6438 BACKUP START
  i=0; until [ "$(redis-cli -p 6438 BACKUP STATUS | sed -n 2p)" = incrementing ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done
  redis-cli -p 6438 BACKUP SEAL
  mkdir -p ~/lab/aof-backup && cp $(redis-cli -p 6438 BACKUP LIST) ~/lab/aof-backup/
  redis-cli -p 6438 BACKUP CLEANUP
  redis-cli -p 6438 BACKUP STATUS | head -2
```
