---
id: backup-strategies
title: "Backup strategies"
summary: "Deciding what a backup must hold and what it can leave out, full, differential and incremental backups and what each costs to take and to restore, disks, tape and optical media and the tape devices `/dev/st*` and `/dev/nst*` with `mt`, the 3-2-1 rule, retention, recovery point and recovery time objectives, and what Amanda, Bacula, Bareos and BackupPC are for."
minutes: 35
objectives:
  - Decide which directories a backup must include and which it can leave out
  - Tell full, differential and incremental backups apart, and say what each needs to restore
  - Choose between disk, tape, optical and remote storage, and drive a tape with `mt`
  - Plan copies and retention with the 3-2-1 rule and grandfather-father-son rotation
  - Say what recovery point and recovery time objectives are
  - Say what Amanda, Bacula, Bareos and BackupPC do
sources:
  - title: "GNU tar manual: Backups"
    url: https://www.gnu.org/software/tar/manual/html_node/Backups.html
  - title: "mt(1), GNU cpio"
    url: https://www.gnu.org/software/cpio/manual/html_node/mt-invocation.html
  - title: "Linux kernel: SCSI tape driver st"
    url: https://docs.kernel.org/scsi/st.html
  - title: "Filesystem Hierarchy Standard 3.0"
    url: https://refspecs.linuxfoundation.org/FHS_3.0/fhs/index.html
resources:
  - title: "Bareos documentation"
    url: https://docs.bareos.org/
    kind: reference
    note: "A network backup system's director, storage and file daemons, and its jobs and pools."
  - title: "BackupPC"
    url: https://backuppc.github.io/backuppc/
    kind: reference
    note: "Disk-based backups of many machines, pooled so identical files are stored once."
---

## What a backup is for

A backup is a copy kept apart from the original, so that what's lost can be put back: a file deleted by mistake, a disk that dies, a machine that's stolen, encrypted by ransomware or burnt. Each of those asks something different of the copy. A deleted file wants a copy from before it was deleted, so a backup keeps **versions** over time. A dead disk wants the copy on another disk. A fire wants it in another building. Ransomware wants a copy the infected machine can't reach to overwrite. Mirroring and RAID give none of these: they copy every change at once, including the deletion.

The work for this lesson goes in its own folder:

```console runnable
$ mkdir -p ~/lab/backup-and-recovery/backup-strategies

$ cd ~/lab/backup-and-recovery/backup-strategies
```

## What to back up

What a Linux machine holds that can't be got back another way is small. Its programs come from packages and can be installed again; what makes it this machine is its configuration, its data and its list of packages:

| Path | What it holds | Back up |
| --- | --- | --- |
| `/etc` | System configuration | Yes |
| `/home`, `/root` | Users' files and settings | Yes |
| `/var/lib` | Services' state: databases, package database, containers | Yes, and databases through their own dump (below) |
| `/var/spool` | Mail, print and cron queues | Yes |
| `/srv`, `/opt`, `/usr/local` | Sites, and software installed outside the package manager | Yes |
| `/var/log` | Logs | If they're needed for audits or investigation |
| `/var/cache`, `/var/tmp`, `/tmp` | Caches and temporary files | No |
| `/proc`, `/sys`, `/dev`, `/run` | Made by the kernel and systemd at each boot | Never |
| `/usr`, `/boot`, `/lib` | Installed packages | Only for a bare-metal image |

Leaving out the kernel's filesystems matters: `/proc/kcore` alone looks like a file as big as the machine's address space. Backup tools stay on one filesystem with an option such as `tar --one-file-system` or `rsync -x`, or name what to skip.

The list of packages is what puts `/usr` back. `apt-mark showmanual` lists the ones installed by name, as opposed to pulled in as dependencies:

```console runnable
$ apt-mark showmanual | head -5
acl
aide
anacron
apt
apt-utils

$ apt-mark showmanual | wc -l
175
```

175 names, alphabetical, out of the many hundred packages installed: whatever they depend on comes back with them. The count depends on what's been installed on this machine.

`dpkg --get-selections` writes every package and its state, in the form `dpkg --set-selections` reads back; then `apt-get dselect-upgrade` installs them on a new machine. RPM-based systems list theirs with `rpm -qa`.

A database's files can't be copied safely while it runs: the copy would catch some pages before a transaction and others after. Its own tool writes a consistent copy: `pg_dump` for PostgreSQL, `mysqldump --single-transaction` or `mariadb-backup` for MySQL and MariaDB, `.backup` for SQLite. The backup then takes the dump file. *Consistent snapshots* in this module freezes a whole filesystem for the same reason.

## Full, differential and incremental

A **full** backup copies everything, every time. It's the simplest to restore, one set, and the most expensive to take: a week of full backups of 500 GiB is 3.5 TiB, mostly the same files over and over.

The other two copy only what changed, measured from a different point:

- An **incremental** backup copies what changed since the **last backup of any kind**. Each one is small. Restoring takes the last full backup and **every** incremental since, in order.
- A **differential** backup copies what changed since the **last full backup**. Each one is bigger than the one before, until the next full backup. Restoring takes the last full backup and **the last** differential.

```figure backup-week
A week of backups, Sunday to Saturday, in three rows. Top row, full: every day a full-height bar, the whole data set each time. Middle row, differential: a full bar on Sunday, then bars that grow each day from Monday to Saturday, since each copies everything changed since Sunday. Bottom row, incremental: a full bar on Sunday, then small bars of about the same size each day, since each copies only what changed since the day before. The bars a restore of Thursday needs are coloured and the rest grey, and on the right each row says what that restore takes: full, Thursday's set alone; differential, Sunday's full and Thursday's differential; incremental, Sunday's full and every incremental from Monday to Thursday.
```

Which files a backup takes is a question of times, and `find -newer` asks it the same way the tools do. Here's a week of changes to a small data set, with an empty file marking the moment each night's backup ran:

```sh runnable
mkdir -p ~/lab/backup-and-recovery/backup-strategies/week
cd ~/lab/backup-and-recovery/backup-strategies/week
rm -rf data stamps
mkdir -p data/docs data/photos stamps
for f in docs/plan.txt docs/budget.ods photos/cat.jpg photos/dog.jpg; do echo "$f" > "data/$f"; touch -d '2026-11-01 12:00' "data/$f"; done
touch -d '2026-11-01 23:00' stamps/sun
echo "v2" >> data/docs/plan.txt; touch -d '2026-11-02 14:00' data/docs/plan.txt
touch -d '2026-11-02 23:00' stamps/mon
echo "v2" >> data/photos/cat.jpg; touch -d '2026-11-03 10:00' data/photos/cat.jpg
echo "notes" > data/docs/notes.txt; touch -d '2026-11-03 11:00' data/docs/notes.txt
touch -d '2026-11-03 23:00' stamps/tue
echo "v3" >> data/docs/plan.txt; touch -d '2026-11-04 09:00' data/docs/plan.txt
echo "v2" >> data/docs/budget.ods; touch -d '2026-11-04 16:00' data/docs/budget.ods
```

Sunday's full backup ran at 23:00, and so did Monday's and Tuesday's. Wednesday's incremental takes what changed since Tuesday's backup:

```console runnable
$ cd ~/lab/backup-and-recovery/backup-strategies/week

$ find data -type f -newer stamps/tue | sort
data/docs/budget.ods
data/docs/plan.txt
```

Wednesday's differential takes what changed since Sunday's full one:

```console runnable
$ find data -type f -newer stamps/sun | sort
data/docs/budget.ods
data/docs/notes.txt
data/docs/plan.txt
data/photos/cat.jpg
```

Two files against four, and the gap grows each day of the week. `plan.txt` changed twice, and both kinds take only its latest version: a backup copies files as they are, not each change.

| | Full | Differential | Incremental |
| --- | --- | --- | --- |
| Each backup takes | Everything | Changes since the full | Changes since the last backup |
| Space over a week | Most | Middle, growing | Least |
| Restoring needs | One set | The full and the last differential | The full and every incremental since |
| Risk in a restore | Least | One extra set | A lost incremental breaks every later one |

The usual compromise is a weekly full backup and daily incrementals or differentials. Tools that keep a **synthetic full** combine the last full and the incrementals into a new full on the backup server, so the machine being backed up never sends everything again; rsync snapshots and restic, later in this module, work that way.

Numbered **levels** say the same thing more generally, the way `dump` and `xfsdump` count them: level 0 is a full backup, and a level *n* backup takes everything changed since the last backup at a level lower than *n*. Daily level 1 backups are differentials; levels 1, 2, 3 on successive days are incrementals.

## Where backups go

| Medium | Strengths | Weaknesses |
| --- | --- | --- |
| Another disk, local or a NAS | Fast to write and to restore any file | Same building; ransomware on the network can reach it |
| Tape (LTO) | Cheap per TiB, lasts decades, offline once ejected | Sequential: reading one file means winding to it |
| Optical (BD-R) | Write-once, so it can't be changed afterwards | Small, 25 to 100 GB a disc, and slow |
| Remote or cloud storage | Off site without carrying anything | Restoring a lot takes as long as the link does |

**Tape** is still how large sites keep years of backups. An LTO-9 cartridge holds 18 TB uncompressed. The kernel's `st` driver gives each drive two devices: **`/dev/st0`** rewinds the tape when it's closed, and **`/dev/nst0`**, non-rewinding, leaves it where it is, so several archives can be written one after another. Neither exists here, since this machine has no tape drive:

```console runnable
$ ls -l /dev/st0 /dev/nst0
ls: cannot access '/dev/st0': No such file or directory
ls: cannot access '/dev/nst0': No such file or directory
```

**`mt`**, magnetic tape, moves the tape and reports where it is. This session is from a machine with an LTO-6 drive:

```console
$ mt -f /dev/nst0 status
drive type = 114
drive status = 1509949440
sense key error = 0
residue count = 0
file number = 0
block number = 0

$ tar -cf /dev/nst0 /etc
tar: Removing leading `/' from member names

$ tar -cf /dev/nst0 /home
tar: Removing leading `/' from member names

$ mt -f /dev/nst0 status | grep number
file number = 2
block number = 0

$ mt -f /dev/nst0 rewind

$ mt -f /dev/nst0 fsf 1

$ tar -tf /dev/nst0 | head -3
home/
home/learner/
home/learner/.profile

$ mt -f /dev/nst0 eod

$ mt -f /dev/nst0 offline
```

Each `tar` wrote one tape file, and the non-rewinding device left the tape after it, so the status says the tape is at file 2, the start of the third. `rewind` goes back to the start; `fsf 1` skips forward one file, so the next `tar` reads the second archive, `/home`. `eod` goes to the end of the recorded data, where the next archive should be appended; `offline` rewinds and ejects. GNU `mt`'s status is numbers: `drive type` 114 is a SCSI-2 tape, and `drive status` holds the density code in its top byte, 0x5a for LTO-6. On Debian and Ubuntu, GNU `mt` is installed as `mt-gnu`, from the `cpio` package, and `mt` is an alternatives link to it; `mt-st`, the other `mt`, reports the same in words.

| Command | What it does |
| --- | --- |
| `mt -f DEV status` | Where the tape is, and the drive's state |
| `mt -f DEV rewind` | Back to the start |
| `mt -f DEV fsf N`, `bsf N` | Forward or back N files |
| `mt -f DEV eod` | To the end of the data, to append |
| `mt -f DEV erase` | Erases the whole tape |
| `mt -f DEV offline` | Rewinds and ejects |

`$TAPE` names the default device, so `mt status` and `tar -c` with no `-f` use it.

## How many copies, and how long

The **3-2-1 rule**: keep **3** copies of the data, the original and two backups, on **2** different kinds of storage, with **1** of them off site. A later form adds **1** copy offline or immutable, which ransomware can't reach, and **0** errors in a tested restore.

**Retention** says how long each backup is kept. Keeping every daily backup forever costs too much, and keeping only a week loses anything noticed late. **Grandfather-father-son** rotation keeps dailies (sons) for a week, weeklies (fathers) for a month and monthlies (grandfathers) for a year or more, so there are many recent restore points and fewer old ones. A task below applies one.

Two numbers make the plan concrete:

- **RPO**, recovery point objective: how much data you can afford to lose, measured in time. Nightly backups give an RPO of a day; anything written since the last one is gone.
- **RTO**, recovery time objective: how long you can afford to be down. Restoring 2 TB from a remote site over 100 Mbit/s takes about two days, whatever the RPO.

A backup that has never been restored is a hope. *Restore drills*, the last lesson in this module, proves one.

## Backup systems

For one machine, the tools in the next lessons are enough: `tar`, `rsync` and `restic`, run by a timer. Many machines, tapes and retention rules call for a backup system with a server that schedules jobs and keeps a catalogue of what's on which medium:

| System | What it is |
| --- | --- |
| **Amanda** | The Advanced Maryland Automatic Network Disk Archiver: a server that backs up many clients to tape or disk using `tar` and `dump`, and plans each night's mix of full and incremental backups to fill a tape |
| **Bacula** | A director that schedules jobs, storage daemons that write to tape or disk, a file daemon on each client, and a catalogue in a database |
| **Bareos** | A fork of Bacula, the same design, maintained in the open |
| **BackupPC** | Disk-only, over `rsync` or SMB, with no client software; identical files from every machine are stored once in a pool, and users restore their own files from a web page |

```quiz
id: bs-diff-inc
question: "Wednesday's backup should take everything changed since Sunday's full backup. Which kind is it?"
options:
  - text: "Differential"
    correct: true
  - text: "Incremental"
  - text: "Full"
  - text: "Synthetic full"
explain: "An incremental would take only what changed since Tuesday's backup."
```

```quiz
id: bs-restore-set
question: "A full backup runs on Sunday and an incremental every other night. The disk dies on Friday morning. What does the restore need?"
options:
  - text: "Sunday's full backup and the incrementals of Monday to Thursday, in order"
    correct: true
  - text: "Sunday's full backup and Thursday's incremental"
  - text: "Thursday's incremental alone"
  - text: "Sunday's full backup alone"
explain: "Each incremental holds only one day's changes, so every one since the full is needed."
```

```quiz
id: bs-nst
question: "Why write several archives to `/dev/nst0` rather than `/dev/st0`?"
options:
  - text: "`nst0` doesn't rewind when it's closed, so each archive goes after the last one instead of over it"
    correct: true
  - text: "`nst0` is faster"
  - text: "`nst0` compresses"
  - text: "`st0` is read-only"
explain: "`mt fsf` then skips between them when reading."
```

```quiz
id: bs-321
question: "What does the 3-2-1 rule ask for?"
options:
  - text: "Three copies, on two kinds of storage, one of them off site"
    correct: true
  - text: "Three backups a day, kept for two weeks, one checked"
  - text: "Three disks in RAID, two spare, one hot"
  - text: "Three full backups, two differentials, one incremental"
explain: "RAID counts as none of the copies: it's one copy on several disks."
```

```quiz
id: bs-skip
question: "Which of these should a file-level backup leave out?"
options:
  - text: "`/proc` and `/sys`, which the kernel makes at each boot"
    correct: true
  - text: "`/etc`"
  - text: "`/var/lib`"
  - text: "`/home`"
explain: "`tar --one-file-system` and `rsync -x` stay on one filesystem, which skips them."
```

```quiz
id: bs-rpo
question: "Backups run every night at 23:00. What's the recovery point objective they can meet?"
options:
  - text: "A day: what's written after one backup and lost before the next is gone"
    correct: true
  - text: "An hour"
  - text: "However long the restore takes"
  - text: "Zero"
explain: "RTO is the other number: how long the restore takes."
```

```quiz
id: bs-database
question: "Why back up a running database with its own dump tool rather than copying its files?"
options:
  - text: "A copy of the files catches some pages before a transaction and others after, which may not open; the dump is consistent"
    correct: true
  - text: "Database files can't be read while it runs"
  - text: "The dump is always smaller"
  - text: "`tar` can't read database files"
explain: "`pg_dump`, `mysqldump --single-transaction` and SQLite's `.backup` each write a consistent copy."
```

## The commands

| Command | What it does |
| --- | --- |
| `find DIR -newer FILE` | Files changed since FILE was last changed |
| `apt-mark showmanual` | Packages installed by name |
| `dpkg --get-selections`, `--set-selections` | Saves and restores the list of packages |
| `mt -f /dev/nst0 status`, `rewind`, `fsf`, `eod`, `offline` | Drives a tape |

```mistakes
- **Counting RAID or a sync as a backup.** They copy deletions and corruption at once.
- **Keeping every copy in one place.** One fire, theft or ransomware attack takes them all.
- **Copying a running database's files.** Use its dump tool.
- **Writing a second archive to `/dev/st0`.** It rewound, and the second archive replaced the first.
- **Losing one incremental.** Every later one depends on it.
- **Never restoring.** A backup is only known to work once it's been restored.
```

## Practice

```task
id: bs-select
title: What Thursday's backups take
goal: |
  `~/lab/backup-and-recovery/backup-strategies/project/` holds a data set in `data` and, in `stamps`, an empty file for each night's backup: `sun` for Sunday's full backup, then `mon`, `tue` and `wed`. In that folder, write:

  - `incremental.txt`: the files Thursday's incremental backup takes;
  - `differential.txt`: the files Thursday's differential backup takes.

  One file per line, sorted, as `find data` names them.
setup: |
  mkdir -p /home/learner/lab/backup-and-recovery/backup-strategies/project
  cd /home/learner/lab/backup-and-recovery/backup-strategies/project && rm -rf data stamps incremental.txt differential.txt && mkdir -p data/src data/assets stamps && for f in src/main.c src/util.c assets/logo.png README; do echo "$f" > "data/$f"; touch -d '2026-11-01 09:00' "data/$f"; done && touch -d '2026-11-01 22:00' stamps/sun && echo 2 >> data/src/main.c && touch -d '2026-11-02 10:00' data/src/main.c && touch -d '2026-11-02 22:00' stamps/mon && echo 2 >> data/README && touch -d '2026-11-03 15:00' data/README && touch -d '2026-11-03 22:00' stamps/tue && echo 2 >> data/src/util.c && touch -d '2026-11-04 11:00' data/src/util.c && touch -d '2026-11-04 22:00' stamps/wed && echo 3 >> data/src/main.c && touch -d '2026-11-05 08:00' data/src/main.c && echo new > data/src/net.c && touch -d '2026-11-05 13:00' data/src/net.c
hints:
  - 'Thursday''s incremental takes what changed since Wednesday''s backup: `find data -type f -newer stamps/wed`.'
  - 'Its differential takes what changed since Sunday''s full one.'
  - 'Pipe into `sort` and redirect into the file.'
checks:
  - name: incremental.txt
    run: cat /home/learner/lab/backup-and-recovery/backup-strategies/project/incremental.txt 2>&1
    expect: |
      data/src/main.c
      data/src/net.c
  - name: differential.txt
    run: cat /home/learner/lab/backup-and-recovery/backup-strategies/project/differential.txt 2>&1
    expect: |
      data/README
      data/src/main.c
      data/src/net.c
      data/src/util.c
solution: |
  cd ~/lab/backup-and-recovery/backup-strategies/project
  find data -type f -newer stamps/wed | sort > incremental.txt
  find data -type f -newer stamps/sun | sort > differential.txt
```

```task
id: bs-rotate
title: Apply a retention policy
goal: |
  `~/lab/backup-and-recovery/backup-strategies/archive/` holds one backup a day, `backup-2026-10-01.tar` to `backup-2026-11-07.tar`. Delete every one except:

  - the last seven daily backups;
  - the backups of the last four Sundays;
  - the backups taken on the first of each month.

  1 November 2026 was a Sunday.
setup: |
  mkdir -p /home/learner/lab/backup-and-recovery/backup-strategies
  cd /home/learner/lab/backup-and-recovery/backup-strategies && rm -rf archive && mkdir archive && d=2026-10-01 && while [ "$d" != 2026-11-08 ]; do : > "archive/backup-$d.tar"; d=$(date -d "$d + 1 day" +%F); done
hints:
  - 'The last seven are 1 to 7 November.'
  - 'Count the Sundays back from 1 November, a week at a time.'
  - 'Move the ones to keep into a folder, delete the rest, and move them back.'
checks:
  - name: the backups left
    run: ls /home/learner/lab/backup-and-recovery/backup-strategies/archive 2>&1
    expect: |
      backup-2026-10-01.tar
      backup-2026-10-11.tar
      backup-2026-10-18.tar
      backup-2026-10-25.tar
      backup-2026-11-01.tar
      backup-2026-11-02.tar
      backup-2026-11-03.tar
      backup-2026-11-04.tar
      backup-2026-11-05.tar
      backup-2026-11-06.tar
      backup-2026-11-07.tar
solution: |
  cd ~/lab/backup-and-recovery/backup-strategies/archive
  mkdir keep
  mv backup-2026-11-0?.tar backup-2026-10-01.tar backup-2026-10-11.tar backup-2026-10-18.tar backup-2026-10-25.tar keep/
  rm backup-*.tar
  mv keep/* .
  rmdir keep
```

```task
id: bs-packages
title: Save the list of packages
goal: |
  A backup of `/etc` and `/home` needs the package list to rebuild the machine. In `~/lab/backup-and-recovery/backup-strategies/`, write:

  - `manual.txt`: the packages installed by name, as `apt-mark` lists them;
  - `selections.txt`: every package and its selection state, in the form `dpkg --set-selections` reads.
setup: |
  mkdir -p /home/learner/lab/backup-and-recovery/backup-strategies
  rm -f /home/learner/lab/backup-and-recovery/backup-strategies/manual.txt /home/learner/lab/backup-and-recovery/backup-strategies/selections.txt
hints:
  - '`apt-mark showmanual`.'
  - '`dpkg --get-selections`.'
checks:
  - name: manual.txt is the list of manual packages
    run: |
      cd /home/learner/lab/backup-and-recovery/backup-strategies && test -s manual.txt && apt-mark showmanual | cmp -s - manual.txt && echo same
    expect: same
  - name: selections.txt is dpkg's selections
    run: |
      cd /home/learner/lab/backup-and-recovery/backup-strategies && test -s selections.txt && dpkg --get-selections | cmp -s - selections.txt && echo same
    expect: same
solution: |
  cd ~/lab/backup-and-recovery/backup-strategies
  apt-mark showmanual > manual.txt
  dpkg --get-selections > selections.txt
```
