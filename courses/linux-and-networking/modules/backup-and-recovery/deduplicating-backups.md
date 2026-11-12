---
id: deduplicating-backups
title: "Deduplicating backups"
summary: "Backups that store each piece of data once, with `restic`: an encrypted repository and its password, snapshots, what content-defined chunking saves when a big file changes, listing, finding, comparing and dumping, restoring a whole snapshot or one file, tags, retention policies with `forget` and `prune`, checking a repository, keys, and the places a repository can live."
minutes: 40
objectives:
  - Create an encrypted restic repository, and say what its password protects
  - Back up to it, and read what each backup added
  - Say how content-defined chunking finds the unchanged parts of a changed file
  - List, search, compare and dump snapshots, and restore one or one file from it
  - Apply a retention policy with `forget` and `prune`
  - Check a repository, manage its keys, and choose where it lives
sources:
  - title: "restic documentation"
    url: https://restic.readthedocs.io/en/stable/
  - title: "restic: Removing backup snapshots"
    url: https://restic.readthedocs.io/en/stable/060_forget.html
  - title: "restic: Design"
    url: https://restic.readthedocs.io/en/stable/design.html
resources:
  - title: "restic: Preparing a new repository"
    url: https://restic.readthedocs.io/en/stable/030_preparing_a_new_repo.html
    kind: reference
    note: "Every backend: SFTP, the REST server, S3, B2, Azure, Google Cloud and rclone."
  - title: "BorgBackup documentation"
    url: https://borgbackup.readthedocs.io/
    kind: reference
    note: "The other widely used deduplicating backup program, with the same ideas over SSH."
---

## Storing each piece once

The backups so far work file by file. A `tar` incremental or an `rsync` snapshot copies a changed file whole, so a 20 GB virtual machine image that changed by one block is 20 GB more each night, and the same file in two places is stored twice.

A **deduplicating** backup program splits every file into **chunks**, names each chunk by a hash of its contents, and stores each chunk once. A file is then a list of chunk names, and a snapshot is a tree of such lists. A chunk that's already stored, from this file, another file, another snapshot or another machine, costs nothing again. Every snapshot is a full backup, ready to restore by itself, and takes only the space of what's new.

**restic** is one such program: a single binary, with repositories on a local disk, over SFTP or in cloud storage, and everything in them encrypted. BorgBackup and Kopia work the same way.

```console runnable
$ restic version
restic 0.18.1 compiled with go1.25.0 on linux/arm64
```

## A repository

The work for this lesson goes in its own folder, with data to back up: two small files, a counting file of 1.3 MB, and 20 MB of random bytes standing for a video, which no compressor can shrink. The password goes in a file only its owner can read:

```sh runnable
mkdir -p ~/lab/backup-and-recovery/deduplicating-backups
cd ~/lab/backup-and-recovery/deduplicating-backups
rm -rf repo data restore restore2
mkdir -p data/docs data/media
printf 'plan\n' > data/docs/plan.txt
seq 1 200000 > data/docs/numbers.txt
head -c 20000000 /dev/urandom > data/media/video.bin
printf 'correct horse battery staple\n' > pass.txt
chmod 600 pass.txt
```

`-r` names the repository, and `-p`, `--password-file`, the file holding its password. `init` makes it:

```console runnable
$ restic -r repo -p pass.txt init
created restic repository 7c9afce511 at repo

Please note that knowledge of your password is required to access
the repository. Losing your password means that your data is
irrecoverably lost.
```

The ten hex digits are the start of the repository's random ID, so yours differ. The warning means what it says: everything in the repository is encrypted with a key that only the password unlocks, and there's no way back without it. Keep a copy of the password somewhere other than the machine being backed up.

```console runnable
$ ls repo
config  data  index  keys  locks  snapshots

$ ls repo/data | wc -l
256

$ restic -r repo -p pass.txt cat config
repository 7c9afce5 opened (version 2, compression level auto)
created new cache in /home/learner/.cache/restic
{
  "version": 2,
  "id": "7c9afce511a443c4e0589c8eb3c678b6012948283c62c0804f5869ed114cb37f",
  "chunker_polynomial": "36ef907278c2e3"
}
```

| Directory | What it holds |
| --- | --- |
| `config` | The repository's version and ID, encrypted |
| `keys` | One file per password, each holding the master key encrypted with that password |
| `data` | **Pack files** of chunks, spread over 256 subdirectories by the first two hex digits of their name |
| `index` | Which chunk is in which pack |
| `snapshots` | One small file per snapshot |
| `locks` | Locks taken by running commands, so `prune` can't remove what a backup is writing |

From here on, each command that opens the repository says so first, with the repository's ID, and the first one made a **cache** in `~/.cache/restic`: a local copy of the index and the snapshot list, so later commands needn't download them. `cat config` decrypts the config: version 2 is the format with compression, and the chunker polynomial is chosen at random for each repository, so chunk boundaries don't give away anything about the files. Every file is encrypted with AES-256 and authenticated with Poly1305, and each one's name is the SHA-256 of its contents, so a damaged file can be detected by its name alone.

## The first backup

```console runnable
$ restic -r repo -p pass.txt backup data
repository 7c9afce5 opened (version 2, compression level auto)
no parent snapshot found, will read all files
[0:00]          0 index files loaded

Files:           3 new,     0 changed,     0 unmodified
Dirs:            3 new,     0 changed,     0 unmodified
Added to the repository: 20.306 MiB (19.158 MiB stored)

processed 3 files, 20.303 MiB in 0:00
snapshot 102936c0 saved
```

There was no earlier snapshot of these paths to compare with, so `restic` read every file, and it loaded the index, empty so far. Three files and three directories are new. The repository grew by about 20 MiB, and the figure in brackets is what that took after compression: the counting file shrank, the random bytes didn't. The last line is the snapshot's short ID, which differs each time.

## What deduplication saves

A copy of the video, in another directory or under another name, is the same chunks:

```console runnable
$ cp data/media/video.bin data/media/video-copy.bin

$ restic -r repo -p pass.txt backup data
repository 7c9afce5 opened (version 2, compression level auto)
using parent snapshot 102936c0
[0:00] 100.00%  1 / 1 index files loaded

Files:           1 new,     0 changed,     3 unmodified
Dirs:            0 new,     2 changed,     1 unmodified
Added to the repository: 3.470 KiB (1.438 KiB stored)

processed 4 files, 39.376 MiB in 0:00
snapshot 6901f515 saved
```

`restic` used the last snapshot as its **parent**: files whose size, time and inode match the parent's are taken as unchanged without being read, which is why the three old ones are `unmodified`. The new file was read and chunked, and every chunk was already in the repository, so 20 MB of new data added a few KiB: the new directory listings.

Splitting files into chunks of a fixed size would make that work for copies, and fail as soon as bytes are inserted: everything after the insertion moves, so every later chunk is new. `restic` cuts chunks where a rolling hash of the last 64 bytes matches a pattern, **content-defined chunking**, so the cuts move with the data. Six bytes added to the front of the video show it:

```console runnable
$ { printf 'HEADER'; cat data/media/video.bin; } > new.bin && mv new.bin data/media/video.bin

$ restic -r repo -p pass.txt backup --tag nightly data
repository 7c9afce5 opened (version 2, compression level auto)
using parent snapshot 6901f515
[0:00] 100.00%  2 / 2 index files loaded

Files:           0 new,     1 changed,     3 unmodified
Dirs:            0 new,     2 changed,     1 unmodified
Added to the repository: 639.902 KiB (638.007 KiB stored)

processed 4 files, 39.376 MiB in 0:00
snapshot c669844b saved
```

The video changed, and `restic` stored one chunk of it again: the first, which now holds the six extra bytes. From the first cut on, the bytes are the same, so the cuts fall at the same places and the chunks have the same names. Chunks are between 512 KiB and 8 MiB, about 1 MiB on average, and where the cuts fall depends on the repository's random polynomial, so how much this adds differs from one repository to another; it's one chunk, not 20 MB. `--tag` labelled the snapshot.

## Snapshots

```console runnable
$ restic -r repo -p pass.txt snapshots --compact
repository 7c9afce5 opened (version 2, compression level auto)
ID        Time                 Host   Tags     Size
---------------------------------------------------------
102936c0  2026-11-07 23:36:55  node1           20.303 MiB
6901f515  2026-11-07 23:36:56  node1           39.376 MiB
c669844b  2026-11-07 23:36:57  node1  nightly  39.376 MiB
---------------------------------------------------------
3 snapshots
```

Each row is a snapshot: its ID, when it was taken, the host, its tags and the size of the files it holds. Without `--compact` there's a column for the paths each was taken of too, here a long one. Each is a complete backup: the third holds 39 MiB of files and added one chunk. `latest` names the newest, and `--host`, `--path` and `--tag` choose among them.

```console runnable
$ restic -r repo -p pass.txt ls latest
repository 7c9afce5 opened (version 2, compression level auto)
[0:00] 100.00%  3 / 3 index files loaded
snapshot c669844b of [/home/learner/lab/backup-and-recovery/deduplicating-backups/data] at 2026-11-07 23:36:57.620176091 +0000 UTC by learner@node1 filtered by []:
/data
/data/docs
/data/docs/numbers.txt
/data/docs/plan.txt
/data/media
/data/media/video-copy.bin
/data/media/video.bin

$ restic -r repo -p pass.txt find numbers.txt
repository 7c9afce5 opened (version 2, compression level auto)
[0:00] 100.00%  3 / 3 index files loaded
Found matching entries in snapshot c669844b from 2026-11-07 23:36:57
/data/docs/numbers.txt

Found matching entries in snapshot 6901f515 from 2026-11-07 23:36:56
/data/docs/numbers.txt

Found matching entries in snapshot 102936c0 from 2026-11-07 23:36:55
/data/docs/numbers.txt
```

A snapshot of the path `data` holds `/data` at its root. `find` searches every snapshot, newest first, which is how to find when a file last existed.

`diff` compares two snapshots. `snapshots --json` gives IDs a script can use; `jq` takes the second and third:

```console runnable
$ restic -r repo -p pass.txt diff $(restic -r repo -p pass.txt snapshots --json | jq -r '.[1].short_id, .[2].short_id')
repository 7c9afce5 opened (version 2, compression level auto)
comparing snapshot 6901f515 to c669844b:

[0:00] 100.00%  3 / 3 index files loaded
M    /data/media/video.bin

Files:           0 new,     0 removed,     1 changed
Dirs:            0 new,     0 removed
Others:          0 new,     0 removed
Data Blobs:      1 new,     0 removed
Tree Blobs:      3 new,     3 removed
  Added:   639.902 KiB
  Removed: 3.470 KiB
```

`M` marks a modified file; `+` and `-` mark added and removed ones. One data chunk is new; the three tree blobs are the directory listings from `/data` down to the changed file, each replaced.

`dump` writes one file from a snapshot to standard output, and `stats` measures the repository two ways:

```console runnable
$ restic -r repo -p pass.txt dump latest /data/docs/plan.txt
repository 7c9afce5 opened (version 2, compression level auto)
[0:00] 100.00%  3 / 3 index files loaded
plan

$ restic -r repo -p pass.txt stats
repository 7c9afce5 opened (version 2, compression level auto)
[0:00] 100.00%  3 / 3 index files loaded
scanning...
Stats in restore-size mode:
     Snapshots processed:  3
        Total File Count:  20
              Total Size:  99.055 MiB

$ restic -r repo -p pass.txt stats --mode raw-data
repository 7c9afce5 opened (version 2, compression level auto)
[0:00] 100.00%  3 / 3 index files loaded
scanning...
Stats in raw-data mode:
     Snapshots processed:  3
        Total Blob Count:  27
 Total Uncompressed Size:  20.935 MiB
              Total Size:  19.781 MiB
    Compression Progress:  100.00%
       Compression Ratio:  1.06x
Compression Space Saving:  5.51%
```

The default mode adds up every file in every snapshot: what restoring them all would write, 99 MiB. `raw-data` counts what's stored, each chunk and directory listing once: a few dozen blobs, a little over 20 MiB before compression and a little less after, since only the counting file compresses. Three full backups of 20 to 39 MiB each cost hardly more than the first.

## Restoring

`restore` writes a snapshot under `--target`. `SNAPSHOT:PATH` restores from a directory inside it, so the files land directly in the target:

```console runnable
$ restic -r repo -p pass.txt restore latest:/data --target restore
repository 7c9afce5 opened (version 2, compression level auto)
[0:00] 100.00%  3 / 3 index files loaded
restoring snapshot c669844b of [/home/learner/lab/backup-and-recovery/deduplicating-backups/data] at 2026-11-07 23:36:57.620176091 +0000 UTC by learner@node1 to restore
Summary: Restored 6 files/dirs (39.376 MiB) in 0:00

$ diff -r data restore && echo same
same
```

`--include` restores only matching paths, as they're named in the snapshot, with their directories:

```console runnable
$ restic -r repo -p pass.txt restore latest --target restore2 --include /data/docs/plan.txt
repository 7c9afce5 opened (version 2, compression level auto)
[0:00] 100.00%  3 / 3 index files loaded
restoring snapshot c669844b of [/home/learner/lab/backup-and-recovery/deduplicating-backups/data] at 2026-11-07 23:36:57.620176091 +0000 UTC by learner@node1 to restore2
Summary: Restored 3 / 1 files/dirs (5 B / 5 B) in 0:00

$ find restore2 -type f
restore2/data/docs/plan.txt
```

`3 / 1` is three files and directories looked at, one restored. `restic mount DIR` shows every snapshot as a directory tree through FUSE, to browse and copy from; it needs FUSE, which this machine hasn't got.

## Keeping fewer snapshots

Snapshots pile up. `forget` removes snapshots by a **policy**, and `prune` deletes the data no snapshot uses any more:

| Option | Keeps |
| --- | --- |
| `--keep-last N` | The N newest |
| `--keep-hourly`, `--keep-daily`, `--keep-weekly`, `--keep-monthly`, `--keep-yearly N` | The newest in each of the last N hours, days, weeks, months or years that have one |
| `--keep-within 30d` | Every snapshot from the last 30 days |
| `--keep-tag TAG` | Every snapshot with that tag |

The options add up: `--keep-daily 7 --keep-weekly 4 --keep-monthly 12` is the grandfather-father-son rotation from the first lesson of this module. Snapshots are grouped by host and paths, so one machine's policy doesn't remove another's. `--dry-run` shows what would go:

```console runnable
$ restic -r repo -p pass.txt forget --keep-last 2 --compact --dry-run
repository 7c9afce5 opened (version 2, compression level auto)
Applying Policy: keep 2 latest snapshots
keep 2 snapshots:
ID        Time                 Host   Tags     Size
---------------------------------------------------------
6901f515  2026-11-07 23:36:56  node1           39.376 MiB
c669844b  2026-11-07 23:36:57  node1  nightly  39.376 MiB
---------------------------------------------------------
2 snapshots

remove 1 snapshots:
ID        Time                 Host   Tags    Size
--------------------------------------------------------
102936c0  2026-11-07 23:36:55  node1          20.303 MiB
--------------------------------------------------------
1 snapshots

Would have removed the following snapshots:
{102936c0}
```

Without `--compact`, a `Reasons` column says which rule kept each snapshot. Run for real with `--prune`:

```console runnable
$ restic -r repo -p pass.txt forget --keep-last 2 --compact --prune
repository 7c9afce5 opened (version 2, compression level auto)
Applying Policy: keep 2 latest snapshots
keep 2 snapshots:
ID        Time                 Host   Tags     Size
---------------------------------------------------------
6901f515  2026-11-07 23:36:56  node1           39.376 MiB
c669844b  2026-11-07 23:36:57  node1  nightly  39.376 MiB
---------------------------------------------------------
2 snapshots

remove 1 snapshots:
ID        Time                 Host   Tags    Size
--------------------------------------------------------
102936c0  2026-11-07 23:36:55  node1          20.303 MiB
--------------------------------------------------------
1 snapshots

[0:00] 100.00%  1 / 1 files deleted
1 snapshots have been removed, running prune
loading indexes...
[0:00] 100.00%  3 / 3 index files loaded
loading all snapshots...
finding data that is still in use for 2 snapshots
[0:00] 100.00%  2 / 2 snapshots
searching used packs...
collecting packs for deletion and repacking
[0:00] 100.00%  6 / 6 packs processed

to repack:             4 blobs / 1.797 KiB
this removes:          3 blobs / 1.278 KiB
to delete:             0 blobs / 0 B
total prune:           3 blobs / 1.278 KiB
remaining:            24 blobs / 19.780 MiB
unused size after prune: 0 B (0.00% of remaining size)

repacking packs
[0:00] 100.00%  1 / 1 packs repacked
rebuilding index
[0:00] 100.00%  4 / 4 indexes processed
[0:00] 100.00%  4 / 4 old indexes deleted
removing 1 old packs
[0:00] 100.00%  1 / 1 files deleted
done
```

`forget` deleted the snapshot's file, then `prune` loaded every remaining snapshot and found three blobs none of them use, the first snapshot's directory listings, which shared a pack with blobs still in use; so it repacked that pack without them, rebuilt the index, and deleted the old pack. The video's original first chunk survives: the copy in `video-copy.bin` still uses it. `prune` takes an exclusive lock, so it waits for backups to finish, and it's the one command that deletes data, so it's worth running on its own schedule.

Changing a snapshot's tags gives it a new ID, since a snapshot's ID is the hash of its contents: `restic tag --add keep latest` replaces it with a new snapshot file.

## Checking a repository

`check` reads the structure: every snapshot, every tree, and that every chunk they name is in the index and in a pack. It uses a new, temporary cache, so it reads the repository itself rather than trusting the local copy. `--read-data` also reads and decrypts every pack, which proves the data is there and intact, at the cost of downloading all of it:

```console runnable
$ restic -r repo -p pass.txt check
using temporary cache in /tmp/restic-check-cache-353981383
create exclusive lock for repository
repository 7c9afce5 opened (version 2, compression level auto)
created new cache in /tmp/restic-check-cache-353981383
load indexes
[0:00] 100.00%  1 / 1 index files loaded
check all packs
check snapshots, trees and blobs
[0:00] 100.00%  2 / 2 snapshots
no errors were found

$ restic -r repo -p pass.txt check --read-data
using temporary cache in /tmp/restic-check-cache-592455492
create exclusive lock for repository
repository 7c9afce5 opened (version 2, compression level auto)
created new cache in /tmp/restic-check-cache-592455492
load indexes
[0:00] 100.00%  1 / 1 index files loaded
check all packs
check snapshots, trees and blobs
[0:00] 100.00%  2 / 2 snapshots
read all data
[0:00] 100.00%  6 / 6 packs
no errors were found
```

`--read-data-subset=1/10` reads a tenth of the packs, a different tenth each time with `1/10`, `2/10` and so on, so a month of nightly checks reads everything.

## Keys

Each password is a **key**, a file in `keys` holding the repository's master key encrypted with that password. Several people or machines can have their own:

```console runnable
$ restic -r repo -p pass.txt key list
repository 7c9afce5 opened (version 2, compression level auto)
 ID        User     Host   Created
----------------------------------------------
*ed10505f  learner  node1  2026-11-07 23:36:53
----------------------------------------------
```

`*` marks the key this command used. `key add --new-password-file FILE` adds one, `key remove ID` removes one, and `key passwd` changes this one's password. Changing a password never re-encrypts the data, since the master key stays the same; so a leaked master key, as opposed to a password, means a new repository.

## Where a repository lives

The repository name says where it is:

| `-r` | Where |
| --- | --- |
| `/srv/backups` | A local path, such as a USB disk |
| `sftp:backup@vault:/srv/restic` | Over SSH, with the server's `sftp` |
| `rest:https://vault:8000/laptop` | restic's REST server, which can run `--append-only` |
| `s3:s3.amazonaws.com/bucket`, `b2:bucket`, `azure:container`, `gs:bucket` | Cloud object storage |
| `rclone:remote:path` | Anything `rclone` reaches |

An **append-only** REST server accepts new snapshots and refuses to delete anything, so ransomware on the machine being backed up can't destroy its own backups; `forget` and `prune` run from a trusted machine with full access.

A nightly job sets the repository and the password file in its environment instead of on each command line:

```ini
# /etc/systemd/system/restic-backup.service
[Service]
Type=oneshot
Environment=RESTIC_REPOSITORY=sftp:backup@vault:/srv/restic/laptop
Environment=RESTIC_PASSWORD_FILE=/etc/restic/password
ExecStart=/usr/bin/restic backup --one-file-system --exclude-caches /etc /home /var/lib
ExecStartPost=/usr/bin/restic forget --keep-daily 7 --keep-weekly 4 --keep-monthly 12
```

with a `restic-backup.timer` beside it. `--exclude-caches` and `--one-file-system` mean what they mean for `tar`.

```quiz
id: dd-copy
question: "A 20 MB file is copied to a new name, and the next backup adds a few KiB. Why so little?"
options:
  - text: "Every chunk of the copy is already stored, under the hash of its contents; only the directory listing is new"
    correct: true
  - text: "`restic` skipped the copy because its time matched"
  - text: "The copy was compressed to 3 KiB"
  - text: "The backup failed"
explain: "Chunks are named by their SHA-256, so identical data is stored once."
```

```quiz
id: dd-cdc
question: "Six bytes are inserted at the start of a 20 MB file. Why does `restic` store only one new chunk?"
options:
  - text: "It cuts chunks where a rolling hash of the data matches, so the cuts after the insertion fall where they did"
    correct: true
  - text: "It stores only the first megabyte of each file"
  - text: "It compares the file with its parent byte by byte"
  - text: "Its chunks are 6 bytes long"
explain: "With fixed-size chunks every chunk after the insertion would shift and be new."
```

```quiz
id: dd-password
question: "What happens if a restic repository's every password is lost?"
options:
  - text: "The data can't be decrypted; it's lost"
    correct: true
  - text: "`restic key passwd` resets it"
  - text: "Root can read the repository anyway"
  - text: "`restic check` recovers it"
explain: "Each key file holds the master key encrypted with a password; without one, nothing opens."
```

```quiz
id: dd-forget-prune
question: "What does `forget` without `--prune` do?"
options:
  - text: "Removes snapshot files, leaving the data they used in the repository until `prune` runs"
    correct: true
  - text: "Deletes the oldest data"
  - text: "Nothing until confirmed"
  - text: "Removes the repository's keys"
explain: "`prune` finds and deletes the blobs no snapshot uses."
```

```quiz
id: dd-full
question: "Snapshot three added one chunk. What does restoring it need?"
options:
  - text: "Only snapshot three: every snapshot is complete"
    correct: true
  - text: "Snapshots one, two and three, in order"
  - text: "Snapshot one and snapshot three"
  - text: "The parent snapshot and a diff"
explain: "Snapshots share chunks, but each names every chunk it needs."
```

```quiz
id: dd-read-data
question: "What does `restic check --read-data` prove that `restic check` doesn't?"
options:
  - text: "That every pack can be read and decrypted, so the data itself is intact"
    correct: true
  - text: "That the password is right"
  - text: "That the snapshots are listed"
  - text: "Nothing more"
explain: "Plain `check` reads the structure; `--read-data` downloads and decrypts everything."
```

```quiz
id: dd-append-only
question: "Why back up to a REST server running `--append-only`?"
options:
  - text: "Ransomware on the client can add snapshots but can't delete the repository's data"
    correct: true
  - text: "It's faster"
  - text: "It doesn't need a password"
  - text: "It deduplicates across repositories"
explain: "`forget` and `prune` then run from a separate, trusted machine."
```

## The commands

| Command | What it does |
| --- | --- |
| `restic -r REPO -p FILE init` | Makes a repository |
| `restic backup PATH`, `--tag T`, `--exclude-caches` | Takes a snapshot |
| `restic snapshots`, `ls`, `find`, `diff`, `dump` | Looks into snapshots |
| `restic restore SNAP[:PATH] --target DIR`, `--include` | Restores |
| `restic stats`, `--mode raw-data` | What the snapshots hold, and what's stored |
| `restic forget --keep-... --prune`, `--dry-run` | Applies a retention policy |
| `restic check`, `--read-data` | Checks the repository |
| `restic key list`, `add`, `remove`, `passwd` | Manages passwords |
| `RESTIC_REPOSITORY`, `RESTIC_PASSWORD_FILE` | Set them for scripts |

```mistakes
- **Keeping the only copy of the password on the machine being backed up.** When the machine is lost, so is the repository.
- **`forget` without `--prune`.** The space isn't freed.
- **Trusting `check` alone.** Run `--read-data`, or subsets of it, now and then.
- **Letting the client delete its own backups.** Use an append-only server and prune from elsewhere.
- **Running `forget` with no `--dry-run` first.** A wrong policy removes snapshots for good.
```

## Practice

```task
id: dd-start
title: A first repository
goal: |
  In `~/lab/backup-and-recovery/deduplicating-backups/start/`, make a restic repository named `vault` whose password is the one in `key.txt` there, and back up the `photos` folder beside it into it as a snapshot tagged `first`.
setup: |
  mkdir -p /home/learner/lab/backup-and-recovery/deduplicating-backups/start
  cd /home/learner/lab/backup-and-recovery/deduplicating-backups/start && rm -rf vault photos && mkdir -p photos/2026 && seq 1 5000 > photos/2026/beach.raw && seq 5001 9000 > photos/2026/hills.raw && printf 'albums\n' > photos/index.txt && printf 'tr0ub4dor&3\n' > key.txt && chmod 600 key.txt
hints:
  - '`restic -r vault -p key.txt init`.'
  - '`restic -r vault -p key.txt backup --tag first photos`.'
checks:
  - name: the snapshots, with their tags and paths
    run: |
      cd /home/learner/lab/backup-and-recovery/deduplicating-backups/start && restic -r vault -p key.txt --no-cache snapshots --json 2>&1 | jq -r '.[] | (.tags // [] | join(",")) + " " + (.paths | join(","))'
    expect: first /home/learner/lab/backup-and-recovery/deduplicating-backups/start/photos
  - name: what the snapshot holds
    run: |
      cd /home/learner/lab/backup-and-recovery/deduplicating-backups/start && restic -r vault -p key.txt --no-cache ls latest 2>&1 | tail -n +2
    expect: |
      /photos
      /photos/2026
      /photos/2026/beach.raw
      /photos/2026/hills.raw
      /photos/index.txt
solution: |
  cd ~/lab/backup-and-recovery/deduplicating-backups/start
  restic -r vault -p key.txt init
  restic -r vault -p key.txt backup --tag first photos
```

```task
id: dd-recover
title: Get back Monday's version
goal: |
  `~/lab/backup-and-recovery/deduplicating-backups/recover/repo` is a restic repository, with its password in `pass.txt` beside it. It holds two snapshots of a `notes` folder, tagged `monday` and `tuesday`, and `todo.txt` changed between them. Put Monday's `todo.txt` at `~/lab/backup-and-recovery/deduplicating-backups/recover/todo-monday.txt`.
setup: |
  mkdir -p /home/learner/lab/backup-and-recovery/deduplicating-backups/recover
  cd /home/learner/lab/backup-and-recovery/deduplicating-backups/recover && rm -f todo-monday.txt && { [ -f repo/config ] || { rm -rf repo notes && printf 'secret staple\n' > pass.txt && chmod 600 pass.txt && mkdir notes && printf 'call the plumber\nbuy paint\n' > notes/todo.txt && printf 'ideas\n' > notes/ideas.txt && restic -r repo -p pass.txt --no-cache init > /dev/null && restic -r repo -p pass.txt --no-cache backup --tag monday notes > /dev/null && printf 'paint the hall\n' > notes/todo.txt && restic -r repo -p pass.txt --no-cache backup --tag tuesday notes > /dev/null && rm -rf notes; }; }
hints:
  - '`restic -r repo -p pass.txt snapshots` shows the two, and `ls` shows the path: `/notes/todo.txt`.'
  - '`dump` writes a file to standard output; `--tag monday` with `latest` picks the newest Monday snapshot.'
checks:
  - name: todo-monday.txt
    run: cat /home/learner/lab/backup-and-recovery/deduplicating-backups/recover/todo-monday.txt 2>&1
    expect: |
      call the plumber
      buy paint
solution: |
  cd ~/lab/backup-and-recovery/deduplicating-backups/recover
  restic -r repo -p pass.txt dump --tag monday latest /notes/todo.txt > todo-monday.txt
```

```task
id: dd-retention
title: Apply a retention policy
goal: |
  `~/lab/backup-and-recovery/deduplicating-backups/retain/repo`, with its password in `pass.txt` beside it, holds five snapshots, tagged `day1` to `day5`. Keep only the two newest, and free the space the others used, so that a `prune` would find nothing left to remove.
setup: |
  mkdir -p /home/learner/lab/backup-and-recovery/deduplicating-backups/retain
  cd /home/learner/lab/backup-and-recovery/deduplicating-backups/retain && { [ -f repo/config ] || { rm -rf repo work && printf 'five days\n' > pass.txt && chmod 600 pass.txt && mkdir work && restic -r repo -p pass.txt --no-cache init > /dev/null && for i in 1 2 3 4 5; do seq "$i" 7 40000 > work/log.txt && restic -r repo -p pass.txt --no-cache backup --tag "day$i" work > /dev/null; done && rm -rf work; }; }
hints:
  - '`forget --keep-last 2` removes the other snapshots; try `--dry-run` first.'
  - '`--prune`, or a separate `prune`, deletes the data no snapshot uses.'
checks:
  - name: the snapshots left
    run: |
      cd /home/learner/lab/backup-and-recovery/deduplicating-backups/retain && restic -r repo -p pass.txt --no-cache snapshots --json 2>&1 | jq -r '.[].tags[]'
    expect: |
      day4
      day5
  - name: nothing left to prune
    run: |
      cd /home/learner/lab/backup-and-recovery/deduplicating-backups/retain && restic -r repo -p pass.txt --no-cache prune --dry-run 2>&1 | grep '^total prune'
    expect: "total prune:           0 blobs / 0 B"
  - name: the repository checks clean
    run: |
      cd /home/learner/lab/backup-and-recovery/deduplicating-backups/retain && restic -r repo -p pass.txt --no-cache check 2>&1 | tail -1
    expect: no errors were found
solution: |
  cd ~/lab/backup-and-recovery/deduplicating-backups/retain
  restic -r repo -p pass.txt forget --keep-last 2 --prune
```
