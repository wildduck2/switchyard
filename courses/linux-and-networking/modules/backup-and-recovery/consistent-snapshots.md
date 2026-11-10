---
id: consistent-snapshots
title: "Consistent backups of live data"
summary: "Backing up data that's being written: why a copy taken while files change can be torn, crash-consistent and application-consistent copies, a SQLite database whose committed rows are in a file the naive copy misses, the database's own backup, and on the virtual machine, freezing a filesystem with `fsfreeze`, backing up from an LVM snapshot, and Btrfs snapshots sent as full and incremental streams with `btrfs send` and `receive`."
minutes: 40
objectives:
  - Say why a copy of data that's being written can be torn, and what crash-consistent and application-consistent mean
  - Back up a live SQLite database with its own backup, and say what copying its file misses
  - Freeze and thaw a filesystem with `fsfreeze`, and say what blocks while it's frozen
  - Back up from an LVM snapshot, and say what `lvcreate` does to the filesystem as it takes one
  - Send Btrfs snapshots as full and incremental streams, and receive them on another filesystem
  - Order the steps of a backup that quiesces, snapshots, thaws, copies and cleans up
sources:
  - title: "fsfreeze(8)"
    url: https://man7.org/linux/man-pages/man8/fsfreeze.8.html
  - title: "SQLite: Write-Ahead Logging"
    url: https://www.sqlite.org/wal.html
  - title: "SQLite: Online Backup API"
    url: https://www.sqlite.org/backup.html
  - title: "btrfs-send(8)"
    url: https://btrfs.readthedocs.io/en/latest/btrfs-send.html
  - title: "btrfs-receive(8)"
    url: https://btrfs.readthedocs.io/en/latest/btrfs-receive.html
resources:
  - title: "PostgreSQL: Backup and Restore"
    url: https://www.postgresql.org/docs/current/backup.html
    kind: reference
    note: "SQL dumps, file system level backups, and continuous archiving, with what each guarantees."
  - title: "SQLite: How To Corrupt An SQLite Database File"
    url: https://www.sqlite.org/howtocorrupt.html
    kind: reference
    note: "Copying a database while it's in use is the first item on the list."
---

## A copy taken while things change

Every backup in this module so far copied files that nothing was writing. A real server's files are written all the time, and a backup takes a while: `tar` reads one file after another, `dd` reads a disk from start to end. Whatever changes while it reads ends up in the copy half before and half after. That's a **torn** copy.

At the file level, `tar` notices when a file's size or time changes while it reads it, says `file changed as we read it`, and exits with status 1, which a backup script must treat as a warning worth reading rather than as success. It can't notice the worse case: two files that belong together, such as a database's data and its log, copied a second apart, each one whole and the pair wrong. At the block level it's the same, with blocks for files: an image of a mounted filesystem holds metadata written at one moment and data written at another.

There are three grades of copy:

| Copy | What it holds | Restoring it is like |
| --- | --- | --- |
| **Inconsistent** | Parts from different moments | Nothing that ever existed |
| **Crash-consistent** | Everything as it was at one instant | Pulling the plug at that instant, then booting |
| **Application-consistent** | A state the program chose, with nothing in flight | A clean shutdown |

A crash-consistent copy is good enough for anything built to survive a power cut: a journalling filesystem replays its journal, and a database replays its log, as they would after a crash. An application-consistent one needs the program's help, and is the only kind that's correct for a program that wasn't built to survive crashes, or for one whose crash recovery you don't want to depend on. The tools of this lesson are the ways to get one or the other without stopping the service for the whole backup.

## A database's files are not its data

SQLite keeps a database in one file, which makes it look like something `cp` can back up. In its **write-ahead log** mode, WAL, it isn't: a committed transaction is written first to a second file, `NAME-wal`, and moved into the main file later, at a **checkpoint**, which happens when the log grows past a thousand pages or the last connection closes. Until then, the newest committed data is only in the log.

The lab is a program that keeps a database open, the way a service would, and a second one that counts what a database file holds. Python's standard library has SQLite built in, so neither needs anything installed:

```sh runnable
mkdir -p ~/lab/backup-and-recovery/consistent-snapshots
cd ~/lab/backup-and-recovery/consistent-snapshots
rm -f app.db* copy-*.db* backup-*.db* writer.pid
cat > writer.py <<'EOF'
import os, signal, sqlite3
db = sqlite3.connect("app.db")
db.execute("PRAGMA journal_mode=WAL")
db.execute("CREATE TABLE orders (id INTEGER PRIMARY KEY, item TEXT, qty INTEGER)")
with db:
    db.executemany("INSERT INTO orders (item, qty) VALUES (?, ?)",
                   [(f"item {i}", i % 7 + 1) for i in range(1, 1001)])
with open("writer.pid", "w") as f:
    f.write(f"{os.getpid()}\n")
signal.pause()
EOF
cat > count.py <<'EOF'
import sqlite3, sys
for name in sys.argv[1:]:
    try:
        db = sqlite3.connect(name)
        n = db.execute("SELECT count(*), sum(qty) FROM orders").fetchone()
        db.close()
    except sqlite3.Error as e:
        n = f"error: {e}"
    print(f"{name}: {n}")
EOF
```

`writer.py` switches the database to WAL, makes a table, inserts a thousand orders in one transaction and commits it, writes its process ID to `writer.pid`, and then waits for a signal with the database still open. `count.py` opens each file it's given and prints how many orders it holds and their total quantity, or SQLite's error.

The writer starts in the background, in a subshell so the shell doesn't print a job number, and the loop waits until it has written its PID, which is after the commit:

```console runnable
$ ( python3 writer.py & ); until [ -s writer.pid ]; do sleep 0.1; done

$ ls -l app.db*
-rw-r--r-- 1 learner learner  4096 Nov 10 20:55 app.db
-rw-r--r-- 1 learner learner 32768 Nov 10 20:55 app.db-shm
-rw-r--r-- 1 learner learner 37112 Nov 10 20:55 app.db-wal
```

The main file is one page, 4096 bytes: the header, which says the database is in WAL mode. The table and its thousand rows are in `app.db-wal`. `app.db-shm` is the **shared-memory index** of the log, which every connection maps to find pages in it; it's rebuilt from the log if it's missing, so it's never needed in a backup.

Two copies with `cp`: the main file alone, and both files:

```console runnable
$ cp app.db copy-main.db

$ cp app.db copy-both.db; cp app.db-wal copy-both.db-wal

$ python3 count.py app.db copy-main.db copy-both.db
app.db: (1000, 4003)
copy-main.db: error: no such table: orders
copy-both.db: (1000, 4003)
```

`count.py` prints a pair, the number of orders and the sum of their quantities, so two copies that agree on both hold the same rows. The copy of the main file has no table at all: every committed transaction is in the log it left behind. The copy of both files has everything, because SQLite, finding a log beside a database it opens, replays it, as it would after a crash. That copy is crash-consistent only because nothing was writing between the two `cp` commands. On a busy database the log changes between them, and the pair is torn.

The database's own backup is the right way. **`VACUUM INTO`** writes a new, compacted database file from a single consistent read, and the **backup API** copies the database page by page, starting again if a writer changes a page it has already copied. Both work while the writer is running, and both read the log the way any connection does:

```console runnable
$ python3 -c 'import sqlite3; sqlite3.connect("app.db").execute("VACUUM INTO ?", ("backup-vacuum.db",))'

$ python3 -c 'import sqlite3; s = sqlite3.connect("app.db"); d = sqlite3.connect("backup-api.db"); s.backup(d); d.close()'

$ ls -l backup-*.db* copy-both.db*
-rw-r--r-- 1 learner learner 28672 Nov 10 20:55 backup-api.db
-rw-r--r-- 1 learner learner 28672 Nov 10 20:55 backup-vacuum.db
-rw-r--r-- 1 learner learner 28672 Nov 10 20:55 copy-both.db

$ python3 count.py backup-vacuum.db backup-api.db
backup-vacuum.db: (1000, 4003)
backup-api.db: (1000, 4003)
```

Each backup is one file with every row, and nothing beside it. `copy-both.db` is the same 28672 bytes now, and its log is gone: `count.py` opening it replayed the log into the file and, closing the last connection, checkpointed and deleted it. With the `sqlite3` program, which isn't installed here, the same two backups are `sqlite3 app.db "VACUUM INTO 'backup.db'"` and `sqlite3 app.db ".backup backup.db"`.

Killing the writer is the crash:

```console runnable
$ kill "$(cat writer.pid)"

$ ls -l app.db*
-rw-r--r-- 1 learner learner  4096 Nov 10 20:55 app.db
-rw-r--r-- 1 learner learner 32768 Nov 10 20:55 app.db-shm
-rw-r--r-- 1 learner learner 37112 Nov 10 20:55 app.db-wal

$ python3 count.py app.db
app.db: (1000, 4003)

$ ls -l app.db*
-rw-r--r-- 1 learner learner 28672 Nov 10 20:55 app.db
```

`kill` sends `SIGTERM`, which ends Python without closing the database, so nothing checkpointed: the log and the index are still there. The next connection replays the log, and closing it checkpoints, so `app.db` is now a whole database in one file. No committed row was lost, because the log is what makes SQLite crash-safe. What a backup must not do is separate the log from the database.

Every database with a log works this way, and every one has a tool that gives a consistent copy from a running server:

| Database | Consistent backup while it runs |
| --- | --- |
| SQLite | `.backup`, `VACUUM INTO`, the backup API |
| PostgreSQL | `pg_dump`, one transaction's snapshot; `pg_basebackup`, the files plus the WAL to make them consistent |
| MySQL, MariaDB | `mysqldump --single-transaction` for InnoDB; `mariabackup`, Percona XtraBackup |
| Redis | `BGSAVE`, a forked copy of memory written to an RDB file |
| OpenLDAP | `slapcat`, an LDIF of the whole directory |
| etcd | `etcdctl snapshot save` |

A dump is application-consistent and needs no help from the filesystem. The file-level tools that follow are for everything else: services that have no backup command, and backups of whole machines.

```quiz
id: cs-wal
question: "A SQLite database is in WAL mode and a service has it open. Why does `cp app.db backup.db` lose committed data?"
options:
  - text: "Committed transactions are in `app.db-wal` until a checkpoint moves them into `app.db`"
    correct: true
  - text: "`cp` can't read a file that another process has open"
  - text: "SQLite locks the file, and `cp` reads zeros"
  - text: "It doesn't: a commit always writes `app.db`"
explain: "The copy of the main file alone had no table at all; the database's own backup reads the log as any connection does."
```

```quiz
id: cs-grades
question: "What is a crash-consistent copy?"
options:
  - text: "Everything as it was at a single instant, as the disk would be after a power cut then"
    correct: true
  - text: "A copy taken after the program was shut down cleanly"
  - text: "A copy whose files were each copied whole, at different times"
  - text: "A copy that has been checked with `fsck`"
explain: "Journalling filesystems and logging databases recover from it as from a crash; an application-consistent copy needs no recovery."
```

```quiz
id: cs-tar-changed
question: "`tar` says `file changed as we read it` and exits with status 1. What does that mean for the backup?"
options:
  - text: "The archive holds that file torn, half before and half after the change, and needs a look"
    correct: true
  - text: "`tar` left the file out"
  - text: "`tar` read the file again and the archive is fine"
  - text: "The archive is corrupt and can't be read"
explain: "Status 1 is a warning, not a failure; the file in the archive is whatever `tar` read."
```

## Freezing a filesystem

For everything that has no backup command of its own, the copy has to come from a filesystem that holds still. **Freezing** one does that without unmounting it: the kernel writes out every dirty page and the journal, so the filesystem on the disk is complete and clean, and then makes every new write wait until it's thawed. Reads go on as usual. It's a feature of the filesystem, and ext4, XFS, Btrfs and most others have it.

The rest of the lesson uses the virtual machine, with four blank 1 GiB disks:

```console runnable
$ vm stop

$ vm boot --disk a:1G --disk b:1G --disk c:1G --disk d:1G

$ vm run 'lsblk -o NAME,SIZE,TYPE /dev/vdb /dev/vdc /dev/vdd /dev/vde'
NAME SIZE TYPE
vdb    1G disk
vdc    1G disk
vdd    1G disk
vde    1G disk
```

`vm run 'COMMAND'` runs a command as root in the machine, and `vm stop` throws every change away. An XFS filesystem on the first disk, with a file:

```console runnable
$ vm run 'mkfs.xfs -q -L data /dev/vdb && mkdir -p /srv/data && mount /dev/vdb /srv/data && echo before > /srv/data/note.txt'
```

**`fsfreeze -f`** freezes a mounted filesystem, named by its mount point, and **`fsfreeze -u`** thaws it. Here a write starts in the background while it's frozen, a read happens beside it, and then the thaw:

```console runnable
$ vm run 'fsfreeze -f /srv/data; (echo during > /srv/data/note.txt; echo written) & sleep 2; echo "still frozen: $(cat /srv/data/note.txt)"; fsfreeze -u /srv/data; wait; cat /srv/data/note.txt'
still frozen: before
written
during
```

The read answered at once with the old contents. The write waited two seconds, until the thaw, and only then printed `written`. A process waiting on a frozen filesystem sleeps in state `D`, uninterruptible, and not even `kill -9` ends it before the thaw. That's the danger of freezing: freeze `/`, or the filesystem the shell's own history or log is on, and the shell that would type `fsfreeze -u` waits too. Freeze only a data filesystem, from a script that thaws it whatever happens, and keep the freeze short.

The use of a freeze is a copy in between. An image taken while it's frozen has everything written in its place:

```console runnable
$ vm run 'fsfreeze -f /srv/data; dd if=/dev/vdb of=/root/data.img bs=4M status=none; fsfreeze -u /srv/data'

$ vm run 'mount -o ro,norecovery,loop,nouuid /root/data.img /mnt && cat /mnt/note.txt && umount /mnt'
during
```

`;` rather than `&&` before `fsfreeze -u`, so a failed copy still thaws. **`nouuid`** lets XFS mount the image although the original, with the same UUID, is mounted. **`norecovery`** is needed too. A freeze writes everything out to its place, but it doesn't mark the log clean the way an unmount does, so the copy asks for its log to be replayed. XFS can't replay a log on a read-only device, so without `norecovery` this mount fails with `cannot mount /dev/loop0 read-only`. Skipping the replay is safe here, because the freeze had already written out everything the log holds. A copy taken without a freeze makes no such promise. `xfs_freeze` is the same thing under XFS's name, kept for old scripts.

A freeze makes the filesystem consistent, not the programs using it: a database that has half a transaction in its own memory has half a transaction on the disk, frozen. That's still crash-consistent, which a database recovers from. Hypervisors freeze guests the same way before a snapshot: the QEMU guest agent's `guest-fsfreeze-freeze` freezes every filesystem in the guest, and runs the scripts in `/etc/qemu/fsfreeze-hook.d` first, which is where a database is told to flush.

## Backing up from an LVM snapshot

A freeze holds writes up for as long as the copy takes, which for a big filesystem is too long. A **snapshot** needs the freeze only for an instant: the filesystem is frozen, the snapshot taken, and it's thawed again, and the backup then reads the snapshot at its own pace while the original goes on changing. The [[advanced-storage]] module covers LVM snapshots in full; here is the backup they're for:

```console runnable
$ vm run 'pvcreate -q /dev/vdc && vgcreate -q data /dev/vdc && lvcreate -q -n web -L 256M data && mkfs.ext4 -q /dev/data/web && mkdir -p /srv/web && mount /dev/data/web /srv/web && echo v1 > /srv/web/index.html'
  Physical volume "/dev/vdc" successfully created.
  Volume group "data" successfully created
  Logical volume "web" created.

$ vm run 'lvcreate -q -s -n web-snap -L 64M data/web && mkdir -p /mnt/snap && mount -o ro /dev/data/web-snap /mnt/snap'
  Logical volume "web-snap" created.

$ vm run 'echo v2 > /srv/web/index.html; cat /srv/web/index.html /mnt/snap/index.html'
v2
v1

$ vm run 'tar -czf /root/web.tar.gz -C /mnt/snap . && umount /mnt/snap && lvremove -q -y data/web-snap && tar -xzOf /root/web.tar.gz ./index.html'
  Logical volume "web-snap" successfully removed.
v1
```

Even with `-q`, each LVM command prints a line saying what it made or removed.

There's no `fsfreeze` in it, because `lvcreate -s` does it: it suspends the origin volume in the device mapper, and a suspend freezes the filesystem on it first. The snapshot's 64 MiB is room for the blocks the origin changes while the backup runs; if they outgrow it the snapshot becomes invalid, and the backup reads errors, which is why the snapshot is removed as soon as the copy is done. An XFS snapshot mounts with `-o ro,norecovery,nouuid`, as the image did.

## Btrfs: snapshots sent as streams

On Btrfs a snapshot is a subvolume that shares every block with its source, made in an instant with nothing to size. It's on the same disks, so it isn't a backup until it's copied somewhere else, and **`btrfs send`** is the copy: it turns a read-only snapshot into a **stream**, a list of operations that build the subvolume, which **`btrfs receive`** plays back on any other Btrfs filesystem. A Btrfs filesystem on the third disk, with a subvolume and two files:

```console runnable
$ vm run 'mkfs.btrfs -q -L pool /dev/vdd && mkdir -p /srv/pool && mount /dev/vdd /srv/pool && btrfs subvolume create /srv/pool/docs'
Create subvolume '/srv/pool/docs'

$ vm run 'echo plan > /srv/pool/docs/plan.txt && head -c 50M /dev/urandom > /srv/pool/docs/big.bin'

$ vm run 'btrfs subvolume snapshot -r /srv/pool/docs /srv/pool/docs@1'
Create readonly snapshot of '/srv/pool/docs' in '/srv/pool/docs@1'

$ vm run 'btrfs send -f /root/docs-1.stream /srv/pool/docs@1 && du -h /root/docs-1.stream'
At subvol /srv/pool/docs@1
51M	/root/docs-1.stream
```

**`-r`** makes the snapshot read-only, which `send` requires, since a stream of something changing would be torn. **`-f`** writes the stream to a file; without it, `send` writes to its standard output for a pipe. `At subvol` is `send` saying which subvolume it's sending, on standard error. The stream holds everything: 50 MiB of data and the rest.

A day's changes, a second snapshot, and an **incremental** stream: **`-p`** names a parent snapshot that the receiving side already has, and the stream holds only the difference:

```console runnable
$ vm run 'echo "plan, revised" > /srv/pool/docs/plan.txt && echo todo > /srv/pool/docs/todo.txt'

$ vm run 'btrfs subvolume snapshot -r /srv/pool/docs /srv/pool/docs@2 && btrfs send -p /srv/pool/docs@1 -f /root/docs-2.stream /srv/pool/docs@2 && du -h /root/docs-2.stream'
Create readonly snapshot of '/srv/pool/docs' in '/srv/pool/docs@2'
At subvol /srv/pool/docs@2
4.0K	/root/docs-2.stream
```

4 KiB, because Btrfs compares the two snapshots' trees and finds which parts differ without reading the 50 MiB that didn't change. **`btrfs receive --dump`** prints what a stream would do, one operation per line, here with the first two columns:

```console runnable
$ vm run "btrfs receive --dump -f /root/docs-2.stream | awk '{print \$1, \$2}'"
snapshot ./docs@2
write ./docs@2/plan.txt
utimes ./docs@2/plan.txt
mkfile ./docs@2/o259-11-0
rename ./docs@2/o259-11-0
write ./docs@2/todo.txt
chown ./docs@2/todo.txt
chmod ./docs@2/todo.txt
utimes ./docs@2/todo.txt
utimes ./docs@2/
```

An incremental stream starts with `snapshot`, which tells `receive` to begin from its copy of the parent; a full one starts with `subvol`. The changed file gets only its new bytes, a `write` over the old ones; a file that got shorter would get a `truncate` too. A new file is made under a temporary name, `o` followed by its inode number and generation, renamed into place, and then given its owner, mode and times. The last line sets the times of the directory itself, which changed when `todo.txt` was added to it.

The fourth disk stands for the backup server. Receiving the full stream and then the incremental one rebuilds both snapshots there:

```console runnable
$ vm run 'mkfs.btrfs -q -L backup /dev/vde && mkdir -p /srv/backup && mount /dev/vde /srv/backup'

$ vm run 'btrfs receive -f /root/docs-1.stream /srv/backup && btrfs receive -f /root/docs-2.stream /srv/backup'
At subvol docs@1
At snapshot docs@2

$ vm run 'btrfs subvolume list /srv/backup | cut -d" " -f9; cat /srv/backup/docs@2/plan.txt'
docs@1
docs@2
plan, revised
```

`receive` found `docs@1` for the incremental stream by its **received UUID**: every subvolume made by `receive` records the UUID of the snapshot it came from, which `btrfs subvolume show` prints, and the stream names its parent by that. Delete `docs@1` from either side and the next incremental needs another common parent, or a full send. Over a network it's a pipe, `btrfs send -p OLD NEW | ssh backup btrfs receive /srv/backup`; `btrbk` and Snapper schedule the snapshots, the sends and the retention. ZFS does the same with `zfs snapshot`, `zfs send -i` and `zfs receive`.

```console runnable
$ vm stop
```

## Putting it together

A backup of live data runs in this order: make the data hold still, take a snapshot, let the data go again, copy from the snapshot at leisure, and remove the snapshot. The third and fifth steps must happen even if a step between fails, or a service stays stopped or a snapshot fills its volume. A script for a service with no backup command of its own, on LVM:

```sh
#!/bin/sh
# Back up /srv/app from an LVM snapshot, with the service stopped only for the snapshot
set -eu
resume() { systemctl start app.service; }
cleanup() {
    umount /mnt/app-snap 2>/dev/null || true
    lvremove -q -y data/app-snap 2>/dev/null || true
}
trap 'resume; cleanup' EXIT

systemctl stop app.service
lvcreate -q -s -n app-snap -L 2G data/app
resume
mount -o ro /dev/data/app-snap /mnt/app-snap
restic -r /srv/repo --password-file /root/restic.pass backup --tag app /mnt/app-snap
```

`set -e` ends the script at the first failure, and the `EXIT` trap runs on the way out however it ends, so the service is started and the snapshot removed whether the backup worked or not. Starting a running service again does nothing, which makes calling `resume` twice harmless. Stopping the service gives an application-consistent snapshot; leaving it running gives a crash-consistent one, which is enough for anything that survives a power cut. For a database, its own dump replaces all of it.

```quiz
id: cs-freeze-writes
question: "While `/srv/data` is frozen with `fsfreeze -f`, what happens to a process that writes to it?"
options:
  - text: "It waits, uninterruptibly, until the filesystem is thawed"
    correct: true
  - text: "Its write fails with `EROFS`"
  - text: "Its write goes to memory and is lost on thaw"
  - text: "It's killed"
explain: "Reads go on; writes sleep in state D, which is why freezing the root filesystem hangs the shell that would thaw it."
```

```quiz
id: cs-lvcreate-freeze
question: "Why does a backup from an LVM snapshot need no `fsfreeze` before `lvcreate -s`?"
options:
  - text: "`lvcreate` suspends the origin in the device mapper, which freezes its filesystem for the instant of the snapshot"
    correct: true
  - text: "LVM snapshots copy the whole volume, so nothing can change"
  - text: "The snapshot is taken while the volume is unmounted"
  - text: "A snapshot is never consistent, so it doesn't matter"
explain: "The freeze lasts only as long as taking the snapshot; the backup then reads the snapshot at its own pace."
```

```quiz
id: cs-send-p
question: "What does `btrfs send -p docs@1 docs@2` produce, and what must the receiving side have?"
options:
  - text: "A stream of only the differences from `docs@1`; the receiver must have its own copy of `docs@1`, received earlier"
    correct: true
  - text: "A full copy of `docs@2`; the receiver needs nothing"
  - text: "Both snapshots in one stream"
  - text: "A stream of the differences; the receiver needs `docs@2`"
explain: "`receive` finds the parent by its received UUID, and the stream starts with `snapshot` rather than `subvol`."
```

```quiz
id: cs-trap
question: "In a backup script, why do the service start and the snapshot removal go in an `EXIT` trap?"
options:
  - text: "So they happen even when a step between fails and `set -e` ends the script"
    correct: true
  - text: "So they run before the backup"
  - text: "Because `systemctl` can only run from a trap"
  - text: "So the script exits with status 0"
explain: "A failed backup otherwise leaves the service stopped, or a snapshot that fills and stops working."
```

## The commands

| Command | What it does |
| --- | --- |
| `VACUUM INTO 'F'`, `.backup F` | A consistent copy of a live SQLite database |
| `pg_dump`, `mysqldump --single-transaction` | A consistent dump of a live database server |
| `fsfreeze -f MNT`, `fsfreeze -u MNT` | Freezes and thaws a mounted filesystem |
| `mount -o ro,norecovery,nouuid` | Mounts a frozen XFS copy beside its original |
| `lvcreate -s -n SNAP -L SIZE VG/LV` | A snapshot, freezing the filesystem for the instant |
| `btrfs subvolume snapshot -r SRC DST` | A read-only Btrfs snapshot |
| `btrfs send [-p PARENT] [-f FILE] SNAP` | A full or incremental stream of a snapshot |
| `btrfs receive [-f FILE] DIR`, `--dump` | Plays a stream back; prints what it would do |

```mistakes
- **Copying a database's files while it runs.** Its log may hold the newest commits; use its own backup.
- **Treating `tar`'s status 1 as success.** A file changed while it was read.
- **Freezing `/`.** Every write waits, including the shell's that would thaw it.
- **`fsfreeze -f X && copy && fsfreeze -u X`.** A failed copy leaves it frozen; thaw with `;`, or in a trap.
- **Leaving a classic LVM snapshot after the backup.** It fills, and stops working.
- **Deleting the last snapshot both sides share.** The next Btrfs send must be a full one.
```

## Practice

```task
id: cs-sqlite
title: Back up a database that's in use
goal: |
  `~/lab/backup-and-recovery/consistent-snapshots/shop/live/` holds the files of a SQLite database, `app.db`, as a service that has it open leaves them, log and all. In `~/lab/backup-and-recovery/consistent-snapshots/shop/`, write `backup.db`: one file, holding every committed row, made with SQLite's own backup rather than by copying files.
setup: |
  mkdir -p /home/learner/lab/backup-and-recovery/consistent-snapshots/shop
  cd /home/learner/lab/backup-and-recovery/consistent-snapshots/shop && rm -rf live backup.db backup.db-wal backup.db-shm && { [ -f .live/app.db ] && [ -f .live/app.db-wal ] || { rm -rf .live .make && mkdir .live .make && python3 -c 'import shutil, sqlite3; db = sqlite3.connect(".make/app.db"); db.execute("PRAGMA journal_mode=WAL"); db.execute("CREATE TABLE orders (id INTEGER PRIMARY KEY, item TEXT, qty INTEGER)"); db.execute("CREATE TABLE customers (id INTEGER PRIMARY KEY, name TEXT)"); db.executemany("INSERT INTO orders (item, qty) VALUES (?, ?)", [("item %d" % i, i % 5 + 1) for i in range(1, 751)]); db.executemany("INSERT INTO customers (name) VALUES (?)", [("customer %d" % i,) for i in range(1, 41)]); db.commit(); shutil.copy(".make/app.db", ".live/app.db"); shutil.copy(".make/app.db-wal", ".live/app.db-wal")' && rm -rf .make; }; } && cp -r .live live
hints:
  - '`ls -l live` shows where the data is: the main file is one page.'
  - 'Python''s `sqlite3` has the backup API: `sqlite3.connect("live/app.db").backup(sqlite3.connect("backup.db"))`, or `VACUUM INTO`.'
checks:
  - name: backup.db alone holds every order and customer
    run: |
      cd /home/learner/lab/backup-and-recovery/consistent-snapshots/shop && t=$(mktemp -d) && cp backup.db "$t"/ && python3 -c 'import sqlite3, sys; db = sqlite3.connect(sys.argv[1]); print(db.execute("SELECT count(*), sum(qty) FROM orders").fetchone(), db.execute("SELECT count(*) FROM customers").fetchone()[0])' "$t/backup.db" 2>&1 | tail -1; rm -rf "$t"
    expect: (750, 2250) 40
  - name: it passes SQLite's integrity check
    run: |
      cd /home/learner/lab/backup-and-recovery/consistent-snapshots/shop && [ -f backup.db ] && python3 -c 'import sqlite3; print(sqlite3.connect("file:backup.db?mode=ro", uri=True).execute("PRAGMA integrity_check").fetchone()[0])' 2>&1 | tail -1
    expect: ok
solution: |
  cd ~/lab/backup-and-recovery/consistent-snapshots/shop
  python3 -c 'import sqlite3; s = sqlite3.connect("live/app.db"); d = sqlite3.connect("backup.db"); s.backup(d); d.close()'
```

The other two tasks use the virtual machine.

```task
id: cs-freeze
title: Image a mounted filesystem, frozen
goal: |
  In the virtual machine, `/srv/data` is an XFS filesystem on `/dev/vdb`, mounted and in use. Write an image of `/dev/vdb` to `/root/data.img`, with the filesystem frozen while it's copied, and leave it thawed.
setup: |
  vm stop
  vm boot --disk a:1G
  vm run 'mkfs.xfs -q -L data /dev/vdb && mkdir -p /srv/data && mount /dev/vdb /srv/data && echo ledger > /srv/data/ledger.txt'
hints:
  - '`fsfreeze -f /srv/data`, then `dd`, then `fsfreeze -u /srv/data`.'
  - 'Put `;` before the thaw, so it happens even if the copy fails.'
checks:
  - name: the image mounts read-only, with its file
    run: |
      vm run 'mkdir -p /mnt/check && mount -o ro,norecovery,loop,nouuid /root/data.img /mnt/check && cat /mnt/check/ledger.txt; umount /mnt/check 2> /dev/null'
    expect: ledger
    timeout: 300
  - name: /srv/data is thawed
    run: |
      vm run 'fsfreeze -u /srv/data 2> /dev/null && echo was frozen || echo thawed'
    expect: thawed
solution: |
  vm run 'fsfreeze -f /srv/data; dd if=/dev/vdb of=/root/data.img bs=4M; fsfreeze -u /srv/data'
```

```task
id: cs-btrfs
title: Send an incremental snapshot
goal: |
  In the virtual machine, `/srv/pool/docs` is a Btrfs subvolume. Last night's read-only snapshot of it, `/srv/pool/docs@1`, was sent as a full stream to `/root/docs-1.stream`, and it has changed since. Take a read-only snapshot `/srv/pool/docs@2`, and write `/root/docs-2.stream`, an incremental stream of it against `docs@1`.
setup: |
  vm stop
  vm boot --disk a:1G --disk b:1G
  vm run 'mkfs.btrfs -q /dev/vdb && mkdir -p /srv/pool && mount /dev/vdb /srv/pool && btrfs -q subvolume create /srv/pool/docs && echo v1 > /srv/pool/docs/plan.txt && btrfs -q subvolume snapshot -r /srv/pool/docs /srv/pool/docs@1 && btrfs -q send -f /root/docs-1.stream /srv/pool/docs@1 && echo v2 > /srv/pool/docs/plan.txt && echo todo > /srv/pool/docs/todo.txt'
hints:
  - '`btrfs subvolume snapshot -r`.'
  - '`btrfs send -p /srv/pool/docs@1 -f /root/docs-2.stream /srv/pool/docs@2`.'
checks:
  - name: docs@2 is read-only
    run: |
      vm run 'btrfs property get -ts /srv/pool/docs@2 ro'
    expect: ro=true
    timeout: 300
  - name: the stream is incremental
    run: |
      vm run "btrfs receive --dump -f /root/docs-2.stream | awk 'NR == 1 {print \$1, \$2}'"
    expect: snapshot ./docs@2
  - name: both streams rebuild docs@2 on another disk
    run: |
      vm run 'mkfs.btrfs -q -f /dev/vdc && mkdir -p /mnt/r && mount /dev/vdc /mnt/r && btrfs -q receive -f /root/docs-1.stream /mnt/r && btrfs -q receive -f /root/docs-2.stream /mnt/r && cat /mnt/r/docs@2/plan.txt /mnt/r/docs@2/todo.txt; umount /mnt/r'
    expect: |
      v2
      todo
solution: |
  vm run 'btrfs subvolume snapshot -r /srv/pool/docs /srv/pool/docs@2 && btrfs send -p /srv/pool/docs@1 -f /root/docs-2.stream /srv/pool/docs@2'
```
