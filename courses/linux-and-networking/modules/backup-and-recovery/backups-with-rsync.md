---
id: backups-with-rsync
title: "Backups with rsync"
summary: "Mirroring a tree with `rsync -a`, what the trailing slash means, reading `--itemize-changes`, dry runs, `--delete` and keeping what it replaces with `--backup-dir`, excludes, checksums, dated snapshots that share their unchanged files with `--link-dest`, whole-system options, and rsync over SSH, restricted with `rrsync`, and as a daemon."
minutes: 40
objectives:
  - Mirror a tree with `rsync -a`, and say what a trailing slash on the source changes
  - Read `rsync -i` output, and check a run first with `-n`
  - Delete what's gone from the source with `--delete`, and keep it with `--backup-dir`
  - Leave files out with `--exclude`, and compare by content with `-c`
  - Keep dated snapshots with `--link-dest` that share their unchanged files
  - Back up over SSH, restrict a key with `rrsync`, and run an rsync daemon
sources:
  - title: "rsync(1)"
    url: https://download.samba.org/pub/rsync/rsync.1
  - title: "rsyncd.conf(5)"
    url: https://download.samba.org/pub/rsync/rsyncd.conf.5
  - title: "rrsync(1)"
    url: https://download.samba.org/pub/rsync/rrsync.1
resources:
  - title: "rsync-ssl(1)"
    url: https://download.samba.org/pub/rsync/rsync-ssl.1
    kind: reference
    note: "Reaching an rsync daemon over TLS, with openssl or stunnel."
---

## A mirror

`rsync` copies a tree to another place, on this machine or another one, and on later runs copies only what changed. That makes it the usual tool for keeping a backup copy up to date. Unlike `tar`, the copy is a plain tree of files, so restoring one is `cp`.

The work for this lesson goes in its own folder, with a small tree to back up. Every file gets the same time, so the output comes out the same each run:

```sh runnable
mkdir -p ~/lab/backup-and-recovery/backups-with-rsync
cd ~/lab/backup-and-recovery/backups-with-rsync
rm -rf src mirror copy filtered changed snap vault rsyncd.conf rsyncd.log rsyncd.pid
mkdir -p src/docs src/photos
printf 'plan\n' > src/docs/plan.txt
printf 'budget\n' > src/docs/budget.ods
seq 1 100000 > src/photos/numbers.raw
printf 'x\n' > src/scratch.tmp
find src -exec touch -d '2026-11-01 12:00' {} +
```

`-a`, archive, copies recursively and keeps links, permissions, times, the group, the owner and device files: it's `-rlptgoD` in one letter. `-i`, `--itemize-changes`, prints a line for each thing it changes:

```console runnable
$ rsync -ai src/ mirror/
created directory mirror
cd+++++++++ ./
>f+++++++++ scratch.tmp
cd+++++++++ docs/
>f+++++++++ docs/budget.ods
>f+++++++++ docs/plan.txt
cd+++++++++ photos/
>f+++++++++ photos/numbers.raw
```

`rsync` made `mirror`, and says so, then created `./`, the top of the destination, the two directories and the four files. In each directory it lists the files before the subdirectories.

The trailing `/` on `src/` means *the contents of `src`*. Without it, `rsync` copies the directory itself into the destination:

```console runnable
$ rsync -a src copy/

$ find mirror copy -maxdepth 2 | sort
copy
copy/src
copy/src/docs
copy/src/photos
copy/src/scratch.tmp
mirror
mirror/docs
mirror/docs/budget.ods
mirror/docs/plan.txt
mirror/photos
mirror/photos/numbers.raw
mirror/scratch.tmp
```

`mirror` holds the files; `copy` holds `src`. Only the source's slash matters: `mirror` and `mirror/` are the same destination, and `rsync` makes it if it's missing.

## Reading the changes

Each `-i` line is eleven characters and a name. The first says what happened, the second what kind of thing it is, and the rest which attributes differ:

| Position | Characters |
| --- | --- |
| 1, the update | `>` received, a file copied here; `c` created, such as a directory or link; `.` not copied, attributes only; `*` a message, such as `*deleting` |
| 2, the type | `f` file, `d` directory, `L` symbolic link, `D` device, `S` special file |
| 3 to 11 | `c` checksum, `s` size, `t` time, `p` permissions, `o` owner, `g` group, `u` access time, `a` ACL, `x` extended attributes |

`+++++++++` means the thing is new, so every attribute is. A `.` in a place means that attribute is the same.

Running it again copies nothing, so it prints nothing:

```console runnable
$ rsync -ai src/ mirror/
```

`rsync` decides that a file is unchanged when its size and modification time match, its **quick check**, without reading it. Now the source changes: one file grows, one only gets a new time, one gets new permissions, and one is new:

```sh runnable
cd ~/lab/backup-and-recovery/backups-with-rsync
printf 'plan, revised\n' > src/docs/plan.txt
touch -d '2026-11-02 09:00' src/docs/budget.ods
chmod 600 src/photos/numbers.raw
printf 'notes\n' > src/docs/notes.txt
touch -d '2026-11-02 09:00' src/docs src/docs/plan.txt src/docs/notes.txt
```

`-n`, `--dry-run`, shows what a run would do and does nothing. It's worth doing before any run with `--delete`:

```console runnable
$ rsync -ain src/ mirror/
.d..t...... docs/
>f..t...... docs/budget.ods
>f+++++++++ docs/notes.txt
>f.st...... docs/plan.txt
.f...p..... photos/numbers.raw
```

`docs/` gets a new time, `t`, since a file was added to it. `budget.ods` is the same size with a new time, so it's copied, and `rsync` sends only the parts that differ, which here is none. `notes.txt` is new; `plan.txt` changed in size and time; `numbers.raw` only in permissions, so `.` says nothing is copied and `p` says the permissions are set. The real run prints the same:

```console runnable
$ rsync -ai src/ mirror/
.d..t...... docs/
>f..t...... docs/budget.ods
>f+++++++++ docs/notes.txt
>f.st...... docs/plan.txt
.f...p..... photos/numbers.raw
```

## Deleting, and keeping what's deleted

A plain `rsync` never deletes, so a file removed from the source stays in the copy. `--delete` removes it:

```console runnable
$ rm src/scratch.tmp

$ rsync -ai --delete src/ mirror/
*deleting   scratch.tmp
.d..t...... ./
```

`./` gets a new time too, because removing a file from `src` changed `src`'s own time. That's a true mirror, and a mirror is only a backup of the present: a file deleted by mistake is deleted from the mirror at the next run. `--backup` with `--backup-dir=DIR` moves every file the run would delete or overwrite into DIR instead, so each run keeps what it replaced. A relative DIR is taken from the destination:

```sh runnable
cd ~/lab/backup-and-recovery/backups-with-rsync
printf 'plan, final\n' > src/docs/plan.txt
rm src/docs/budget.ods
```

```console runnable
$ rsync -ai --delete --backup --backup-dir=../changed/2026-11-03 src/ mirror/
*deleting   docs/budget.ods
.d..t...... docs/
>f.st...... docs/plan.txt

$ find changed -type f | sort
changed/2026-11-03/docs/budget.ods
changed/2026-11-03/docs/plan.txt

$ cat changed/2026-11-03/docs/plan.txt
plan, revised
```

Deleting `budget.ods` changed `docs`' time, hence the `docs/` line. The old `plan.txt` and the deleted `budget.ods` are in `changed/2026-11-03`, with their paths. A dated directory a night keeps every version that was replaced.

## Leaving things out

`--exclude PATTERN` leaves out matching names. A pattern with a trailing `/` matches only directories, and one starting with `/` is anchored at the top of the transfer instead of matching anywhere:

```console runnable
$ rsync -ai --exclude='*.tmp' --exclude=photos/ src/ filtered/
created directory filtered
cd+++++++++ ./
cd+++++++++ docs/
>f+++++++++ docs/notes.txt
>f+++++++++ docs/plan.txt
```

`--exclude-from=FILE` reads patterns from a file, one a line. With `--delete`, excluded files in the destination are kept, unless `--delete-excluded` is given too. `--filter` rules can include and exclude in order, `+ docs/***` then `- *`, and `-F` reads per-directory `.rsync-filter` files.

## When the quick check isn't enough

The quick check trusts size and time. A file whose contents changed and whose size and time didn't, such as one corrupted on the backup disk, looks unchanged:

```console runnable
$ printf 'PLAN, FINAL\n' > mirror/docs/plan.txt

$ touch -r src/docs/plan.txt mirror/docs/plan.txt

$ rsync -ai src/ mirror/

$ rsync -aic src/ mirror/
>fc........ docs/plan.txt
```

`touch -r` copied the source's time onto the changed copy, so the plain run saw nothing to do. `-c`, `--checksum`, reads every file on both sides and compares checksums, and the `c` in the third place says it found the file different. It costs a full read of both trees, so it's for a periodic check, not every night.

## Snapshots that share their files

A mirror keeps one copy; a backup should keep many. A full copy every night costs the whole size every night. **`--link-dest=DIR`** compares the source with DIR, an earlier snapshot: an unchanged file isn't copied but hard linked to DIR's copy, and only changed files take new space. Every snapshot is a complete tree, and they share whatever didn't change:

```console runnable
$ mkdir snap

$ rsync -a src/ snap/2026-11-04/

$ printf 'plan, after the meeting\n' > src/docs/plan.txt

$ rsync -a --link-dest=../2026-11-04 src/ snap/2026-11-05/

$ stat -c '%h %n' snap/*/docs/plan.txt snap/*/photos/numbers.raw
1 snap/2026-11-04/docs/plan.txt
1 snap/2026-11-05/docs/plan.txt
2 snap/2026-11-04/photos/numbers.raw
2 snap/2026-11-05/photos/numbers.raw

$ [ snap/2026-11-04/photos/numbers.raw -ef snap/2026-11-05/photos/numbers.raw ] && echo "same file"
same file
```

`%h` is the number of hard links. `numbers.raw` didn't change, so both snapshots name the same file, which has two links; `-ef` is true when two names are the same file. `plan.txt` changed, so each snapshot has its own, with one link. Like `--backup-dir`, a relative `--link-dest` is taken from the destination. `rsync` makes only the last directory of a destination, which is why `snap` was made first; `--mkpath` makes the whole path.

`du` counts a file with several names once, under the first name it meets, so it shows what each snapshot really adds:

```console runnable
$ du -sb snap/2026-11-04 snap/2026-11-05
588913	snap/2026-11-04
24	snap/2026-11-05

$ du -sb snap/2026-11-05
588925	snap/2026-11-05
```

`-b` counts bytes of content. Measured together, the second snapshot adds 24 bytes, its own `plan.txt`, against 588,913 for the first. Measured alone, it's the whole tree, which is what restoring from it gives. Deleting an old snapshot is `rm -rf`: a file shared with a later one stays as long as one name is left.

A nightly script names each snapshot by date and keeps `latest` pointing at the newest, so the next run links against it:

```sh
#!/bin/sh
# /usr/local/sbin/snapshot: run nightly by a timer
set -e
today=$(date +%F)
cd /srv/backups/laptop
rsync -a --delete --link-dest=../latest /home/ "$today/"
ln -sfn "$today" latest
```

On the first night `latest` doesn't exist; `rsync` warns that the link directory is missing and copies everything. This is how `rsnapshot` and Apple's Time Machine work.

## Backing up a whole system

For a whole machine, `-a` isn't enough on its own:

| Option | What it keeps or does |
| --- | --- |
| `-H` | Hard links, as links rather than separate copies |
| `-A` | ACLs |
| `-X` | Extended attributes, including SELinux labels and capabilities |
| `-x` | Stays on one filesystem, skipping `/proc`, `/sys` and mounts |
| `--numeric-ids` | Owners by number, not name, so a restore on another machine can't remap them |
| `-S` | Sparse files stay sparse |
| `--partial`, `--info=progress2` | Keeps a half-sent file to resume, and shows overall progress |
| `--bwlimit=RATE` | Limits the speed, in KiB/s, or with a unit such as `5m` |

```console
$ sudo rsync -aHAXx --numeric-ids --delete --exclude=/var/cache --exclude=/tmp / /mnt/backup/root/
```

Only root can set owners: as a user, `-o` and `-g` keep only what the user may set.

## Over SSH

Given a destination of the form `host:path`, `rsync` runs `ssh host rsync --server` and talks to the copy at the other end, which compares and sends only the differences:

```console
$ rsync -a --delete ~/ backup@vault:/srv/backups/laptop/
$ rsync -a -e 'ssh -p 2222' ~/ backup@vault:/srv/backups/laptop/
```

The backup server's account should do nothing but take backups. **`rrsync`**, restricted rsync, is a script for the server's `~/.ssh/authorized_keys` that limits a key to rsync in one directory:

```console runnable
$ rrsync -h
usage: rrsync [-ro | -wo] [-munge] [-no-del] [-no-lock] [-no-overwrite] [-help] DIR

Use "man rrsync" to learn how to restrict ssh users to using a restricted rsync command.

positional arguments:
  DIR            The restricted directory to use.

options:
  -ro            Allow only reading from the DIR. Implies -no-del and -no-lock.
  -wo            Allow only writing to the DIR.
  -munge         Enable rsync's --munge-links on the server side.
  -no-del        Disable rsync's --delete* and --remove* options.
  -no-lock       Avoid the single-run (per-user) lock check.
  -no-overwrite  Prevent overwriting existing files by enforcing --ignore-existing
  -help, -h      Output this help message and exit.
```

On `vault`, the laptop's key goes in with a forced command, so whatever the laptop asks for, `rrsync` runs instead and checks it:

```text
command="rrsync -wo /srv/backups/laptop",restrict ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExample laptop-backup
```

`-wo` lets the key write and not read, so a stolen laptop can't download the other machines' backups; with `-no-del` it can't delete them either. Paths the client gives become relative to `/srv/backups/laptop`.

## An rsync daemon

`rsync --daemon` serves named directories, **modules**, on port 873, reached as `rsync://host/module`. No SSH and no shell accounts are involved; it's how public mirrors serve Linux distributions. Its configuration is `rsyncd.conf`. This one serves a module from the lab folder on port 8873, since only root may use ports below 1024:

```sh runnable
cd ~/lab/backup-and-recovery/backups-with-rsync
mkdir -p vault
cat > rsyncd.conf <<EOF
pid file = $HOME/lab/backup-and-recovery/backups-with-rsync/rsyncd.pid
log file = $HOME/lab/backup-and-recovery/backups-with-rsync/rsyncd.log
use chroot = no
[backups]
    path = $HOME/lab/backup-and-recovery/backups-with-rsync/vault
    comment = Nightly backups
    read only = no
EOF
rsync --daemon --config=rsyncd.conf --port=8873
```

`use chroot = no` is needed because only root can `chroot`. The daemon goes into the background and writes its process ID to the pid file. Asking for `rsync://host/` with no module lists the modules, and pushing to one works like any destination:

```console runnable
$ rsync rsync://localhost:8873/
backups        	Nightly backups

$ rsync -a src/ rsync://localhost:8873/backups/laptop/

$ find vault -type f | sort
vault/laptop/docs/notes.txt
vault/laptop/docs/plan.txt
vault/laptop/photos/numbers.raw

$ kill "$(cat rsyncd.pid)"
```

A real daemon runs as root from `rsync.service`, with `/etc/rsyncd.conf`, and each module sets `uid`, `gid`, `hosts allow`, and `auth users` with a `secrets file` of `user:password` lines. Its traffic isn't encrypted. **`rsync-ssl`** reaches a daemon through TLS, on port 874, using `openssl s_client` or `stunnel`: `rsync-ssl -a src/ rsync://vault/backups/` once the server has a TLS proxy in front of its daemon.

```quiz
id: rs-slash
question: "What does `rsync -a docs backup/` do that `rsync -a docs/ backup/` doesn't?"
options:
  - text: "Copies the directory itself, making `backup/docs`"
    correct: true
  - text: "Deletes `backup` first"
  - text: "Copies only the top-level files"
  - text: "Nothing; they're the same"
explain: "A trailing slash on the source means its contents."
```

```quiz
id: rs-itemize
question: "What does `>f.st...... report.txt` mean in `rsync -i` output?"
options:
  - text: "The file was copied because its size and time differed"
    correct: true
  - text: "The file is new"
  - text: "Only the permissions changed"
  - text: "The file was deleted"
explain: "`>` received, `f` file, `s` size, `t` time; a new file shows `+++++++++`."
```

```quiz
id: rs-delete
question: "Why isn't a mirror made with `rsync -a --delete` enough as a backup on its own?"
options:
  - text: "A file deleted by mistake is deleted from the mirror at the next run"
    correct: true
  - text: "It doesn't copy permissions"
  - text: "It can't be restored"
  - text: "`--delete` removes files from the source"
explain: "`--backup-dir` or `--link-dest` snapshots keep earlier versions."
```

```quiz
id: rs-link-dest
question: "What does `--link-dest=../2026-11-04` do for files that haven't changed since that snapshot?"
options:
  - text: "Hard links them to the copies in `2026-11-04`, instead of copying them again"
    correct: true
  - text: "Skips them, so the new snapshot is missing them"
  - text: "Makes symbolic links to them"
  - text: "Moves them out of `2026-11-04`"
explain: "Each snapshot is a complete tree; unchanged files share one copy on disk."
```

```quiz
id: rs-checksum
question: "A backup file was corrupted on disk, with its size and time unchanged. Which run notices?"
options:
  - text: "`rsync -aic`, which compares checksums instead of size and time"
    correct: true
  - text: "`rsync -ai`"
  - text: "`rsync -ain`"
  - text: "`rsync -ai --delete`"
explain: "The quick check only compares size and modification time."
```

```quiz
id: rs-rrsync
question: "What does `command=\"rrsync -wo /srv/backups/laptop\"` in `authorized_keys` do?"
options:
  - text: "Lets that key only write with rsync, and only below `/srv/backups/laptop`"
    correct: true
  - text: "Lets that key log in with a shell"
  - text: "Runs a backup whenever the key logs in"
  - text: "Encrypts the backups"
explain: "`-ro` would allow only reading; `-no-del` forbids deletes."
```

## The commands

| Command | What it does |
| --- | --- |
| `rsync -a SRC/ DEST/` | Copies SRC's contents, keeping links, permissions, times, owners and devices |
| `rsync -ai`, `-ain` | Itemizes the changes; `-n` only shows them |
| `--delete`, `--backup --backup-dir=DIR` | Deletes what's gone, and keeps what's replaced |
| `--exclude`, `--exclude-from`, `--filter` | Leaves things out |
| `-c` | Compares by checksum |
| `--link-dest=DIR` | Hard links unchanged files to an earlier snapshot |
| `-aHAXx --numeric-ids` | A whole system |
| `rsync -a SRC/ host:DEST/` | Over SSH |
| `rrsync -ro`, `-wo DIR` | Restricts an SSH key to rsync in one directory |
| `rsync --daemon`, `rsync rsync://host/` | Serves modules, and lists them |
| `rsync-ssl` | Reaches a daemon over TLS |

```mistakes
- **Forgetting the trailing slash, or adding one.** `src` and `src/` copy to different places.
- **Running `--delete` without `-n` first.** A wrong destination is emptied.
- **Calling a mirror a backup.** It copies deletions; keep versions with `--backup-dir` or `--link-dest`.
- **Trusting the quick check to find corruption.** Only `-c` reads the contents.
- **Backing up a system with `-a` alone.** Hard links, ACLs and attributes need `-HAX`.
- **An absolute `--link-dest` that doesn't exist.** `rsync` warns and copies everything.
```

## Practice

```task
id: rs-mirror
title: Mirror a site
goal: |
  `~/lab/backup-and-recovery/backups-with-rsync/task/backup/` is an out-of-date copy of `~/lab/backup-and-recovery/backups-with-rsync/task/site/`. Update it with `rsync` so it's an exact mirror of `site`, with the same times and permissions, and with nothing in it that `site` hasn't got, except that files ending in `.log` are left out.
setup: |
  mkdir -p /home/learner/lab/backup-and-recovery/backups-with-rsync/task
  cd /home/learner/lab/backup-and-recovery/backups-with-rsync/task && rm -rf site backup && mkdir -p site/css site/blog backup/css && printf '<h1>Home</h1>\n' > site/index.html && printf 'body{}\n' > site/css/main.css && printf 'post\n' > site/blog/first.html && printf 'GET /\n' > site/access.log && printf '<h1>Old home</h1>\n' > backup/index.html && printf 'old\n' > backup/old.html && printf 'body{}\n' > backup/css/main.css && find site backup -exec touch -d '2026-11-01 12:00' {} + && touch -d '2026-11-03 08:00' site/index.html
hints:
  - '`rsync -a site/ backup/`: the slash after `site` copies its contents.'
  - '`--delete` removes `old.html`, and `--exclude=''*.log''` leaves the log out.'
  - '`-n -i` first shows what it would do.'
checks:
  - name: nothing left to copy or delete
    run: cd /home/learner/lab/backup-and-recovery/backups-with-rsync/task && rsync -ain --delete --exclude='*.log' site/ backup/ 2>&1 | wc -l
    expect: "0"
  - name: no log files in the backup
    run: cd /home/learner/lab/backup-and-recovery/backups-with-rsync/task && find backup -name '*.log' 2>&1 | wc -l
    expect: "0"
  - name: index.html is the new one
    run: cat /home/learner/lab/backup-and-recovery/backups-with-rsync/task/backup/index.html 2>&1
    expect: <h1>Home</h1>
solution: |
  cd ~/lab/backup-and-recovery/backups-with-rsync/task
  rsync -a --delete --exclude='*.log' site/ backup/
```

```task
id: rs-snapshot
title: Tonight's snapshot
goal: |
  `~/lab/backup-and-recovery/backups-with-rsync/nightly/snap/2026-11-07/` is last night's snapshot of `~/lab/backup-and-recovery/backups-with-rsync/nightly/data/`, and one file in `data` has changed since. Make tonight's snapshot, `snap/2026-11-08/`, a complete copy of `data` in which every file that hasn't changed is a hard link to last night's copy.
setup: |
  mkdir -p /home/learner/lab/backup-and-recovery/backups-with-rsync/nightly
  cd /home/learner/lab/backup-and-recovery/backups-with-rsync/nightly && rm -rf data snap && mkdir -p data/db data/conf snap && seq 1 50000 > data/db/orders.csv && printf 'port 5432\n' > data/conf/db.conf && printf 'readme\n' > data/README && find data -exec touch -d '2026-11-06 12:00' {} + && rsync -a data/ snap/2026-11-07/ && printf 'port 6432\n' > data/conf/db.conf && touch -d '2026-11-07 18:00' data/conf/db.conf
hints:
  - '`rsync -a --link-dest=DIR data/ snap/2026-11-08/`.'
  - 'A relative `--link-dest` is taken from the destination, so last night is `../2026-11-07`.'
  - '`stat -c %h` shows how many names a file has.'
checks:
  - name: tonight's snapshot matches data
    run: cd /home/learner/lab/backup-and-recovery/backups-with-rsync/nightly && test -d snap/2026-11-08 && rsync -ain data/ snap/2026-11-08/ 2>&1 | wc -l
    expect: "0"
  - name: the unchanged files are shared with last night
    run: |
      cd /home/learner/lab/backup-and-recovery/backups-with-rsync/nightly/snap && for f in db/orders.csv README; do if [ 2026-11-07/$f -ef 2026-11-08/$f ]; then echo "$f linked"; else echo "$f copied"; fi; done
    expect: |
      db/orders.csv linked
      README linked
  - name: the changed file is tonight's own
    run: |
      cd /home/learner/lab/backup-and-recovery/backups-with-rsync/nightly/snap && if [ 2026-11-07/conf/db.conf -ef 2026-11-08/conf/db.conf ]; then echo linked; else cat 2026-11-07/conf/db.conf 2026-11-08/conf/db.conf; fi
    expect: |
      port 5432
      port 6432
solution: |
  cd ~/lab/backup-and-recovery/backups-with-rsync/nightly
  rsync -a --link-dest=../2026-11-07 data/ snap/2026-11-08/
```

```task
id: rs-keep
title: Update a mirror and keep what it replaces
goal: |
  `~/lab/backup-and-recovery/backups-with-rsync/keep/mirror/` is a copy of `~/lab/backup-and-recovery/backups-with-rsync/keep/work/` from yesterday. Since then one file in `work` was edited and one deleted. Update `mirror` so it matches `work` exactly, deletions included, and have every file the update deletes or overwrites moved into `~/lab/backup-and-recovery/backups-with-rsync/keep/old/`, with its path.
setup: |
  mkdir -p /home/learner/lab/backup-and-recovery/backups-with-rsync/keep
  cd /home/learner/lab/backup-and-recovery/backups-with-rsync/keep && rm -rf work mirror old && mkdir -p work/src && printf 'v1\n' > work/src/app.c && printf 'helpers\n' > work/src/util.c && printf 'todo\n' > work/TODO && find work -exec touch -d '2026-11-06 12:00' {} + && rsync -a work/ mirror/ && printf 'v2\n' > work/src/app.c && touch -d '2026-11-07 10:00' work/src/app.c && rm work/TODO
hints:
  - '`--delete` removes `TODO` from the mirror.'
  - '`--backup --backup-dir=../old` moves what''s deleted or overwritten into `old`, which is taken from the destination when relative.'
checks:
  - name: mirror matches work
    run: cd /home/learner/lab/backup-and-recovery/backups-with-rsync/keep && rsync -ain --delete work/ mirror/ 2>&1 | wc -l
    expect: "0"
  - name: what old holds
    run: cd /home/learner/lab/backup-and-recovery/backups-with-rsync/keep && find old -type f 2>&1 | sort
    expect: |
      old/TODO
      old/src/app.c
  - name: the old version of app.c
    run: cat /home/learner/lab/backup-and-recovery/backups-with-rsync/keep/old/src/app.c 2>&1
    expect: v1
solution: |
  cd ~/lab/backup-and-recovery/backups-with-rsync/keep
  rsync -a --delete --backup --backup-dir=../old work/ mirror/
```
