---
id: restore-drills
title: "Restore drills"
summary: "Proving a backup by restoring it: restoring somewhere other than the original, comparing trees with `diff -r`, checksum manifests made at backup time and checked with `sha256sum -c`, comparing owners, modes, times and hard links with `find -printf` and `rsync -n -i --checksum`, `tar --compare`, testing archives with `gzip -t`, restic's `restore --verify` and `check --read-data` on a damaged repository, and a drill script that checks a restore against its recovery point and recovery time objectives."
minutes: 40
objectives:
  - Restore a backup somewhere other than the original, and say why a drill never restores over it
  - Compare a restored tree with `diff -r`, and say what it doesn't compare
  - Make a checksum manifest at backup time and check a restore with `sha256sum -c`
  - Compare modes, times and hard links with `find -printf`, `rsync -n -i --checksum` and `tar --compare`
  - Test an archive with `gzip -t` and a restic repository with `check --read-data`, and say what each misses
  - Write a drill script that restores, verifies and checks the result against an RPO and an RTO
sources:
  - title: "sha256sum invocation (GNU coreutils)"
    url: https://www.gnu.org/software/coreutils/manual/html_node/sha2-utilities.html
  - title: "Comparing directories (GNU diffutils)"
    url: https://www.gnu.org/software/diffutils/manual/html_node/Comparing-Directories.html
  - title: "rsync(1)"
    url: https://download.samba.org/pub/rsync/rsync.1
  - title: "GNU tar: Comparing Archive Members with the File System"
    url: https://www.gnu.org/software/tar/manual/html_node/compare.html
  - title: "restic: Restoring from backup"
    url: https://restic.readthedocs.io/en/stable/050_restore.html
  - title: "restic: Troubleshooting"
    url: https://restic.readthedocs.io/en/stable/077_troubleshooting.html
resources:
  - title: "restic: Working with repositories, checking integrity"
    url: https://restic.readthedocs.io/en/stable/045_working_with_repos.html#checking-integrity-and-consistency
    kind: reference
    note: "What `check` reads, what `--read-data` and `--read-data-subset` add, and how often to run them."
---

## A backup nobody has restored

A backup that has never been restored is a hope. The job ran and exited 0, and that proves the program ran: not that it read every file, not that the files it wrote can be read back, not that the password to decrypt them is anywhere but on the machine that died. The only proof is a restore, and a **restore drill** is one done on purpose, before it's needed, and checked.

A drill answers five questions:

| Question | Checked by |
| --- | --- |
| Is every file there? | Comparing the restored tree's names with the original's or a manifest's |
| Are the bytes right? | Comparing contents, or checksums made at backup time |
| Are owners, modes, times and links right? | Comparing metadata |
| Is it recent enough? | The newest backup's age against the **RPO**, recovery point objective |
| Is it fast enough? | The restore's time against the **RTO**, recovery time objective |

This module's first lesson defined the RPO and RTO; this one measures them. There's a sixth question no command answers: whether whoever is on call can do it from the documentation, without the person who set it up.

A drill **never restores over the original**. If the backup turns out to be bad, the original is the only good copy; and comparing needs both. It restores to a new directory, or better, to another machine, which is also the only way to find out that the restore needs something only the first machine had.

## The lab

The tree to back up is small, with something of every kind a restore can get wrong: a hidden file, a name with a space, a file only its owner may read, an executable, two names for one file (a **hard link**), a symbolic link and an empty directory. Every time is set to one moment, so a time that changes shows. It's backed up three ways: a `tar` archive, a checksum manifest, and a restic repository, as in the lessons before this one:

```sh runnable
mkdir -p ~/lab/backup-and-recovery/restore-drills
cd ~/lab/backup-and-recovery/restore-drills
rm -rf site restore restore-cp repo r1 r2 pass.txt site.tar.gz damaged.tar.gz manifest.sha256 meta-*.txt drill.sh
mkdir -p site/docs site/img site/bin site/empty
printf 'quarterly plan\n' > site/docs/plan.txt
printf 'meeting notes\n' > 'site/docs/notes 2026.txt'
printf 'Deny from all\n' > site/.htaccess
seq 1 5000 | gzip -n > site/img/numbers.gz
printf '#!/bin/sh\necho deploying\n' > site/bin/deploy.sh
ln site/docs/plan.txt site/docs/plan-copy.txt
ln -s docs/plan.txt site/current-plan
chmod 750 site/bin/deploy.sh
chmod 600 'site/docs/notes 2026.txt'
find site -exec touch -h -d '2026-11-01 12:00' {} +
tar -czf site.tar.gz site
printf 'drill-pass\n' > pass.txt
restic -r repo -p pass.txt init -q
restic -r repo -p pass.txt backup -q site
```

`ln` without `-s` makes `plan-copy.txt` a second name for the same inode as `plan.txt`, so the two can never differ. `touch -h` sets the symbolic link's own time rather than its target's. `gzip -n` leaves the time out of the compressed file, so it's the same bytes every time.

## Restoring somewhere else

The archive is restored into a new directory, `restore`, where `tar` recreates `site` under it:

```console runnable
$ mkdir restore && tar -xzf site.tar.gz -C restore

$ ls -l restore/site
total 16
drwxr-xr-x 2 learner learner 4096 Nov  1 12:00 bin
lrwxrwxrwx 1 learner learner   13 Nov  1 12:00 current-plan -> docs/plan.txt
drwxr-xr-x 2 learner learner 4096 Nov  1 12:00 docs
drwxr-xr-x 2 learner learner 4096 Nov  1 12:00 empty
drwxr-xr-x 2 learner learner 4096 Nov  1 12:00 img
```

`ls -l` hides the dot file; the times are the archive's, 1 November, because `tar` restores them. Restoring as an ordinary user, `tar` gives every file to that user whatever owner the archive recorded; as root it restores the recorded owners, which is why a real restore runs as root, and why a drill should too.

## Comparing trees with diff -r

**`diff -r`** compares two trees: every name in both, and the contents of every file. It's silent and exits 0 when they're the same:

```console runnable
$ diff -r site restore/site; echo "status $?"
status 0
```

Four kinds of damage to the restored copy: a file with different contents, a missing file, a file that shouldn't be there, and a changed mode:

```console runnable
$ printf 'quarterly plan, v2\n' > restore/site/docs/plan.txt

$ rm restore/site/img/numbers.gz

$ echo stray > restore/site/docs/stray.txt

$ chmod 644 restore/site/bin/deploy.sh
```

**`-q`** reports only which files differ, not how:

```console runnable
$ diff -rq site restore/site; echo "status $?"
Files site/current-plan and restore/site/current-plan differ
Files site/docs/plan-copy.txt and restore/site/docs/plan-copy.txt differ
Files site/docs/plan.txt and restore/site/docs/plan.txt differ
Only in restore/site/docs: stray.txt
Only in site/img: numbers.gz
status 1
```

Exit status 1 means differences. Three things are worth reading. `plan-copy.txt` differs too, though nothing wrote to it: it's the same inode as `plan.txt`. `current-plan` differs because `diff` follows a symbolic link and compares what it points at; **`--no-dereference`** compares the links themselves, their targets as text. And the mode change isn't there at all: **`diff` compares names and contents, and nothing else**. Owners, modes, times and links are invisible to it. Here's the symbolic link pointed somewhere else, compared both ways:

```console runnable
$ ln -sfn 'docs/notes 2026.txt' restore/site/current-plan

$ diff -rq --no-dereference site restore/site
Symbolic links ‘site/current-plan’ -> ‘docs/plan.txt’ and ‘restore/site/current-plan’ -> ‘docs/notes 2026.txt’ differ
Files site/docs/plan-copy.txt and restore/site/docs/plan-copy.txt differ
Files site/docs/plan.txt and restore/site/docs/plan.txt differ
Only in restore/site/docs: stray.txt
Only in site/img: numbers.gz
```

`diff -r` needs the original, which a drill has. After a real loss it doesn't, and that's what a manifest is for.

## Checksum manifests

A **manifest** is a list of every file with a checksum of its contents, made when the backup is taken and kept with it. A restore is then checked against the manifest, with no need for the original. `sha256sum` writes the format, and reads it back with `-c`:

```console runnable
$ (cd site && find . -type f -print0 | sort -z | xargs -0 sha256sum) > manifest.sha256

$ cat manifest.sha256
ef94d4c2ac2a038b6c2ae673d9573333a0a20f7fac9e2d75af11c6c387a157a3  ./.htaccess
f06780cea5d2adda12fcadf13003031e1577023d11f2d6c0555862e7aed74561  ./bin/deploy.sh
2f961146136b3a277868c6769ff925bda87e49946e5e6b842ad359d6b27aada4  ./docs/notes 2026.txt
1755e6ec54f4892754c6c2fff9c17a65aac34fcae18a26b57fcafcba51eff76d  ./docs/plan-copy.txt
1755e6ec54f4892754c6c2fff9c17a65aac34fcae18a26b57fcafcba51eff76d  ./docs/plan.txt
5c24c3578aa4ca641dc3454d84d6f8c3fac2837e769d8bc8b8c3372386e4bec7  ./img/numbers.gz
```

The `cd` in a subshell makes the paths relative, `./docs/plan.txt` rather than a path that only exists on this machine, so the manifest can check a restore anywhere. `find -type f` takes regular files only, hidden ones included, which a shell glob would miss. `-print0` with `sort -z` and `xargs -0` passes names separated by a NUL byte, the one character a file name can't hold, so `notes 2026.txt` stays one name. Sorting makes the manifest the same every time for the same tree, so two manifests can be compared with `diff`. Each line is the 64-digit SHA-256, two spaces, and the name. The two hard links have the same checksum, as two names for one content must.

**`sha256sum -c`** reads a manifest, recomputes each file's checksum, and says whether it matches. It's run from the directory the paths are relative to:

```console runnable
$ cd restore/site

$ sha256sum -c ../../manifest.sha256; echo "status $?"
./.htaccess: OK
./bin/deploy.sh: OK
./docs/notes 2026.txt: OK
./docs/plan-copy.txt: FAILED
./docs/plan.txt: FAILED
sha256sum: ./img/numbers.gz: No such file or directory
./img/numbers.gz: FAILED open or read
sha256sum: WARNING: 1 listed file could not be read
sha256sum: WARNING: 2 computed checksums did NOT match
status 1
```

`FAILED` is different contents, `FAILED open or read` a file that isn't there, and the warnings at the end, on standard error, count each. The exit status is 1 if anything failed. **`--quiet`** leaves out the `OK` lines, which on a real tree of a million files is the difference between a report and a scroll:

```console runnable
$ sha256sum -c --quiet ../../manifest.sha256 2> /dev/null; echo "status $?"
./docs/plan-copy.txt: FAILED
./docs/plan.txt: FAILED
./img/numbers.gz: FAILED open or read
status 1

$ cd ../..
```

A manifest has blind spots. It lists files, so `stray.txt`, which isn't in it, isn't checked; a restore with extra files passes. It says nothing about modes, owners, times, empty directories or symbolic links. And it's only as trustworthy as where it's kept: one stored beside the backup, and changed along with it, proves nothing, which is why manifests for downloads are signed, and why a backup's should be copied somewhere the backup's own credentials can't write. `--ignore-missing` checks only the files that are there, for checking part of a restore; `b2sum` and `md5sum` take the same `-c`, MD5 being fine for finding damage and useless against someone making a file match on purpose.

## Comparing metadata

`find -printf` prints whatever a file's inode holds, in any format, which makes metadata comparable with `diff`. Here: `%y` the type, `%m` the mode in octal, `%n` the number of hard links, `%TF %TR` the modification date and time, `%p` the path and `%l` a symbolic link's target. A fresh restore from the archive, and a copy made with `cp -r`, which is what people reach for when they "restore" by hand:

```console runnable
$ rm -rf restore && mkdir restore && tar -xzf site.tar.gz -C restore

$ cp -r site restore-cp

$ (cd site && find . -printf '%y %m %n %TF %TR %p %l\n' | sort) > meta-site.txt

$ (cd restore/site && find . -printf '%y %m %n %TF %TR %p %l\n' | sort) > meta-tar.txt

$ (cd restore-cp && find . -printf '%y %m %n %TF %TR %p %l\n' | sort) > meta-cp.txt

$ cat meta-site.txt
d 755 2 2026-11-01 12:00 ./bin
d 755 2 2026-11-01 12:00 ./docs
d 755 2 2026-11-01 12:00 ./empty
d 755 2 2026-11-01 12:00 ./img
d 755 6 2026-11-01 12:00 .
f 600 1 2026-11-01 12:00 ./docs/notes 2026.txt
f 644 1 2026-11-01 12:00 ./.htaccess
f 644 1 2026-11-01 12:00 ./img/numbers.gz
f 644 2 2026-11-01 12:00 ./docs/plan-copy.txt
f 644 2 2026-11-01 12:00 ./docs/plan.txt
f 750 1 2026-11-01 12:00 ./bin/deploy.sh
l 777 1 2026-11-01 12:00 ./current-plan docs/plan.txt

$ diff meta-site.txt meta-tar.txt; echo "status $?"
status 0

$ diff meta-site.txt meta-cp.txt | grep '^>'
> d 755 2 2026-11-08 00:11 ./bin
> d 755 2 2026-11-08 00:11 ./docs
> d 755 2 2026-11-08 00:11 ./empty
> d 755 2 2026-11-08 00:11 ./img
> d 755 6 2026-11-08 00:11 .
> f 600 1 2026-11-08 00:11 ./docs/notes 2026.txt
> f 644 1 2026-11-08 00:11 ./.htaccess
> f 644 1 2026-11-08 00:11 ./docs/plan-copy.txt
> f 644 1 2026-11-08 00:11 ./docs/plan.txt
> f 644 1 2026-11-08 00:11 ./img/numbers.gz
> f 750 1 2026-11-08 00:11 ./bin/deploy.sh
> l 777 1 2026-11-08 00:11 ./current-plan docs/plan.txt
```

The `tar` restore is the original, metadata and all. The `cp -r` copy has the right modes, because `cp` keeps the permission bits, but every time is now, and the two hard links are two separate files, each with a link count of 1: change one and the other no longer follows. `cp -a`, archive, keeps times, links and, as root, owners. A directory's link count is 2 plus its subdirectories, which is why `.` has 6. Owners belong in the format too, `%u %g`, for a restore run as root.

## rsync as a comparer

`rsync -n`, a dry run, copies nothing and lists what it would copy, which makes it a comparer that sees metadata too. Its usual test is quick, though: it skips any file whose size and modification time match. That's the case it can't see, a file whose bytes changed and whose size and time didn't, which is what a failing disk or a bad cable produces. A byte of the restored `plan.txt`, changed the way bit rot would change it:

```console runnable
$ printf 'Q' | dd of=restore/site/docs/plan.txt bs=1 conv=notrunc status=none

$ touch -d '2026-11-01 12:00' restore/site/docs/plan.txt

$ cat restore/site/docs/plan.txt
Quarterly plan

$ rsync -n -a -i site/ restore/site/; echo "status $?"
status 0
```

**`-i`**, itemize, prints a line per difference, and there are none: size and time match. **`--checksum`**, `-c`, reads every file on both sides and compares checksums instead, which costs reading everything and finds it:

```console runnable
$ rsync -n -a -i --checksum site/ restore/site/
>fc........ docs/plan-copy.txt
>fc........ docs/plan.txt
```

Each itemized line is eleven characters and a name. The first says what rsync would do, `>` send a file; the second the type, `f` file, `d` directory, `L` symbolic link; then one letter per attribute that differs, in fixed places: `c` checksum, `s` size, `t` time, `p` permissions, `o` owner, `g` group, and a dot for each that's the same. Against the `cp -r` copy, with **`-H`** to compare hard links and **`--delete`** to report files only the copy has:

```console runnable
$ rsync -n -a -i -H --checksum --delete site/ restore-cp/
.d..t...... ./
.f..t...... .htaccess
.L..t...... current-plan -> docs/plan.txt
.d..t...... bin/
.f..t...... bin/deploy.sh
.d..t...... docs/
.f..t...... docs/notes 2026.txt
.f..t...... docs/plan-copy.txt
hf..t...... docs/plan.txt => docs/plan-copy.txt
.d..t...... empty/
.d..t...... img/
.f..t...... img/numbers.gz
```

A `.` first means nothing to send, only attributes to fix, here `t` on every entry. `h` with `=>` is a hard link rsync would make. A file only the copy had would show as `*deleting`. Trailing slashes on both paths compare the trees' contents, as in this module's rsync lesson.

## Comparing against an archive

**`tar --compare`**, `-d`, reads an archive and compares each member with the file of that name on disk, contents, size, mode, owner and time, without extracting anything. With `-C`, the names are looked up under that directory. One more change to the restored copy first, a mode:

```console runnable
$ chmod 700 restore/site/bin/deploy.sh

$ tar -dzf site.tar.gz -C restore; echo "status $?"
site/docs/plan-copy.txt: Contents differ
site/bin/deploy.sh: Mode differs
status 1
```

Two of the three differences. `plan.txt` changed too, but the archive holds it as a hard link to `plan-copy.txt`, the name `tar` met first, and for a link member `--compare` checks only that it's still a link to the same file, which it is. `-v` lists every member as it's compared.

## Testing an archive without restoring it

A compressed archive carries its own check: `gzip` stores a CRC-32 of the uncompressed data and its length at the end, and **`gzip -t`** decompresses to nowhere and compares both. A copy of the archive with four bytes overwritten in the middle:

```console runnable
$ cp site.tar.gz damaged.tar.gz

$ printf 'XXXX' | dd of=damaged.tar.gz bs=1 seek=600 conv=notrunc status=none

$ gzip -t site.tar.gz; echo "status $?"
status 0

$ gzip -t damaged.tar.gz; echo "status $?"

gzip: damaged.tar.gz: invalid compressed data--crc error

gzip: damaged.tar.gz: invalid compressed data--length error
status 1
```

`tar -tzf`, listing the archive, reads it all too, and the order of what it prints is the lesson:

```console runnable
$ tar -tzf damaged.tar.gz; echo "status $?"

gzip: stdin: invalid compressed data--crc error

gzip: stdin: invalid compressed data--length error
site/
site/.htaccess
site/docs/
site/docs/notes 2026.txt
site/docs/plan-copy.txt
site/docs/plan.txt
site/bin/
site/bin/deploy.sh
site/empty/
site/current-plan
site/img/
site/img/numbers.gz
tar: Skipping to next header
tar: Child returned status 1
tar: Error is not recoverable: exiting now
status 2
```

Every name is listed, because the damage landed inside a file's data, and the CRC and length are only checked at the end; `Skipping to next header` is `tar` finding the last block it was given isn't a header; the errors go to standard error, which the terminal shows as soon as they arrive, so the order on screen is not the order of events. A listing that looks complete proves nothing: only the exit status does. `xz -t`, `bzip2 -t` and `zstd -t` do the same for their formats. A plain `.tar` has no checksum of its data at all, only of each header, so damage inside a file isn't found until something compares the contents.

## restic: verify the restore, read the data

restic can check its own restore: **`--verify`** reads every restored file back and compares it with the snapshot:

```console runnable
$ restic -r repo -p pass.txt restore latest --target r1 --verify
repository 34244aa3 opened (version 2, compression level auto)
[0:00] 100.00%  1 / 1 index files loaded
restoring snapshot 31164db3 of [/home/learner/lab/backup-and-recovery/restore-drills/site] at 2026-11-08 00:11:35.910774386 +0000 UTC by learner@node1 to r1
Summary: Restored 12 files/dirs (10.921 KiB) in 0:00
verifying files in r1
[0:00] 100.00%  5 / 5 files verified
finished verifying 5 files in r1 (took 0s)
```

`5 files` for six regular files, because restic restores the two hard links as one file with two names, and checks it once. The restored tree is `r1/site`, the path the backup was given, under the target.

## A drill script

A drill done once is a demonstration; one done every month by a timer is a measurement. The script restores the newest snapshot into a new temporary directory, checks the snapshot's age against the RPO, the files against the manifest, and the time it took against the RTO, and says which failed:

```sh runnable
cat > drill.sh <<'EOF'
#!/bin/sh
# Restore the newest snapshot somewhere new, and prove it against the manifest
repo=$1 rto=60 rpo=86400
manifest=$(pwd)/manifest.sha256
start=$(date +%s)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

newest=$(restic -r "$repo" -p pass.txt snapshots --latest 1 --json | jq -r '.[0].time')
if [ $(( start - $(date -d "$newest" +%s) )) -gt "$rpo" ]; then
    echo "FAIL: the newest snapshot is older than ${rpo}s"; exit 1
fi
if ! restic -r "$repo" -p pass.txt restore latest --target "$dir" --verify -q > /dev/null; then
    echo "FAIL: the restore"; exit 1
fi
if ! (cd "$dir/site" && sha256sum -c --quiet "$manifest"); then
    echo "FAIL: files differ from the manifest"; exit 1
fi
if [ $(( $(date +%s) - start )) -gt "$rto" ]; then
    echo "FAIL: the restore took longer than ${rto}s"; exit 1
fi
echo "OK: restored and verified within ${rto}s"
EOF
```

`rto` and `rpo` are in seconds: a minute to restore, a day for the newest backup's age. `snapshots --latest 1 --json` prints the newest snapshot as JSON, and `jq` takes its time, which `date -d` turns into seconds since 1970. The `trap` removes the temporary directory however the script ends. The restore's own output goes to `/dev/null`; its errors still reach the terminal. Each check exits 1 with its reason, so a timer that runs it, or the monitoring that watches the timer, sees a failure as a failure:

```console runnable
$ sh drill.sh repo; echo "status $?"
OK: restored and verified within 60s
status 0
```

## When the drill fails

Damage that lands in a repository's data, simulated by overwriting four bytes of its biggest pack file, the one that holds the files' contents. restic makes its files read-only, so the write needs `chmod` first:

```console runnable
$ ls -l repo/data/*/*
-r-------- 1 learner learner 6088 Nov  8 00:11 repo/data/3b/3b15b390a172452357adc31c88cadd604e3a1583ca73f329deeda826002a8b34
-r-------- 1 learner learner 2023 Nov  8 00:11 repo/data/bd/bdce881d9089fcccbad1bc740a1db1a7e930cbfe265aca3d665e63697a842cec

$ p=$(ls -S repo/data/*/* | head -1); chmod u+w "$p"; printf 'XXXX' | dd of="$p" bs=1 seek=200 conv=notrunc status=none
```

`ls -S` sorts by size, largest first. **`restic check`**, with its temporary cache lines left out:

```console runnable
$ restic -r repo -p pass.txt check 2>&1 | grep -v cache
create exclusive lock for repository
load indexes
check all packs
check snapshots, trees and blobs
[0:00] 100.00%  1 / 1 snapshots
no errors were found
```

`no errors were found`. `check` reads the index, the snapshots and the trees, and checks that every pack the index names exists with the right size; it doesn't read the packs' contents, and the damaged pack is still the right size. **`--read-data`** reads and decrypts every pack, and every blob in it carries an authentication tag that four changed bytes can't match:

```console runnable
$ restic -r repo -p pass.txt check --read-data 2>&1 | grep -v cache
create exclusive lock for repository
load indexes
check all packs
check snapshots, trees and blobs
[0:00] 100.00%  1 / 1 snapshots
read all data
pack 3b15b390a172452357adc31c88cadd604e3a1583ca73f329deeda826002a8b34 contains 2 errors: [blob ef94d4c2ac2a038b6c2ae673d9573333a0a20f7fac9e2d75af11c6c387a157a3: decrypting blob <data/ef94d4c2> from 3b15b390 failed: ciphertext verification failed unexpected pack id 201157675248b34396ddbd91c27c0ae9f96c7fb656e424ff81c896d1d46a7902]
[0:00] 100.00%  2 / 2 packs

The repository contains damaged pack files. These damaged files must be removed to repair the repository. This can be done using the following commands. Please read the troubleshooting guide at https://restic.readthedocs.io/en/stable/077_troubleshooting.html first.

restic repair packs 3b15b390a172452357adc31c88cadd604e3a1583ca73f329deeda826002a8b34
restic repair snapshots --forget

Damaged pack files can be caused by backend problems, hardware problems or bugs in restic. Please open an issue at https://github.com/restic/restic/issues/new/choose for further troubleshooting!
Fatal: repository contains errors
```

`ciphertext verification failed` is the tag not matching. The ID after `<data/` is the blob's, which is the SHA-256 of its plain contents, so it's the first digits of the damaged file's line in the manifest. Which file the four bytes land in depends on the order restic packed the blobs, which differs from run to run. restic says what to do: `restic repair packs` salvages what it can from the damaged pack and removes it, and `repair snapshots --forget` rewrites the snapshots that needed the lost blobs. A backup run afterwards uploads the file again, if the original still exists. The drill:

```console runnable
$ sh drill.sh repo; echo "status $?"
ignoring error for /site/.htaccess: decrypting blob <data/ef94d4c2> from 3b15b390 failed: ciphertext verification failed
ignoring error for /site/.htaccess: lchown /tmp/tmp.fvsJfMAEAO/site/.htaccess: no such file or directory
Fatal: There were 2 errors

FAIL: the restore
status 1
```

restic restored what it could, said on standard error which file it couldn't, and exited 1, and the script stopped there with its reason. The second error is a consequence of the first: the file was never written, so its owner couldn't be set.

`check --read-data` reads the whole repository, which for a big one in the cloud is a download bill. `--read-data-subset=1/30`, with the day of the month in place of `1`, reads a thirtieth a day and everything in a month. And the cache matters in a second way: restic keeps copies of the trees in `~/.cache/restic`, so damage in a repository's trees can go unnoticed by a restore on the machine that took the backups, and break the restore on any other. That's another reason to drill on another machine, or with **`--no-cache`**.

## The rest of a drill

What the commands don't check:

- **The keys.** The repository's password, a cloud account's credentials, an encryption key: if they're only on the machine being restored, the backup can't be read. A drill run from another machine, with only what's written down, finds out.
- **The order.** A service needs its configuration, its data and its database, restored in some order and started in another. A drill that restores only files hasn't restored a service.
- **Databases.** A dump is checked by loading it into a scratch database and querying it: `createdb scratch && pg_restore -d scratch dump.pgdump`, then counting rows in a table that should never be empty. A dump that loads is a backup; one that hasn't been loaded is a file.
- **The record.** Each drill's date, what was restored, how long it took and what failed, written down. The time it took is the RTO the business actually has, whatever the plan says.

```quiz
id: rd-diff
question: "`diff -r site restore/site` is silent and exits 0. What has that proved?"
options:
  - text: "Both trees have the same names and every file has the same contents; nothing about modes, owners, times or hard links"
    correct: true
  - text: "The two trees are identical in every way"
  - text: "The restore is identical to the backup"
  - text: "Only that the two directories exist"
explain: "`diff` compares names and contents. A mode or time changed by the restore is invisible to it."
```

```quiz
id: rd-manifest-paths
question: "Why make a manifest from inside the tree, `cd site && find . -type f ...`, rather than with `find /srv/site ...`?"
options:
  - text: "So the paths are relative, and the manifest can check a restore wherever it's restored"
    correct: true
  - text: "Because `sha256sum` can't read absolute paths"
  - text: "So hidden files are included"
  - text: "So the checksums are shorter"
explain: "`sha256sum -c` opens each path as written; relative ones resolve against wherever it runs."
```

```quiz
id: rd-manifest-blind
question: "A restore passes `sha256sum -c --quiet manifest.sha256` with no output. What can still be wrong?"
options:
  - text: "Extra files, modes, owners, times, links and empty directories: the manifest only lists files and their contents"
    correct: true
  - text: "Nothing; a manifest checks everything"
  - text: "A file's contents, if its size didn't change"
  - text: "A missing file, since `--quiet` hides it"
explain: "A missing file is reported, `FAILED open or read`. What isn't in the manifest isn't checked."
```

```quiz
id: rd-rsync-checksum
question: "A restored file's bytes are damaged, its size and time are unchanged. Which finds it?"
options:
  - text: "`rsync -n -a -i --checksum`, which reads both sides"
    correct: true
  - text: "`rsync -n -a -i`, which compares size and time"
  - text: "`ls -l` of both files"
  - text: "`find -printf '%s %T+'` on both trees"
explain: "rsync's quick check skips any file whose size and time match; only reading the contents finds bit rot."
```

```quiz
id: rd-cp-r
question: "A tree is restored by `cp -r` from a mounted backup. What does it get wrong?"
options:
  - text: "Times, which are all now, and hard links, which become separate files"
    correct: true
  - text: "File contents"
  - text: "Modes, which all become 644"
  - text: "Nothing, `cp -r` is a full copy"
explain: "`cp` keeps permission bits; `cp -a` would also keep times, links and, as root, owners."
```

```quiz
id: rd-tar-t
question: "`tar -tzf backup.tar.gz` lists every file and then prints a CRC error. What does that mean?"
options:
  - text: "The archive is damaged; the CRC is checked only at the end, after every name has been read"
    correct: true
  - text: "The archive is fine; only the listing failed"
  - text: "Only the last file is damaged"
  - text: "The archive is fine, but gzip is out of date"
explain: "The damage can be inside any file's data. Only the exit status says whether the whole thing read cleanly."
```

```quiz
id: rd-check-read-data
question: "`restic check` finds no errors, and `restic check --read-data` reports a damaged pack. Why the difference?"
options:
  - text: "Plain `check` checks the structure and that every pack exists at the right size; only `--read-data` decrypts the contents"
    correct: true
  - text: "Plain `check` uses an older index"
  - text: "The damage happened between the two runs"
  - text: "`--read-data` is stricter about permissions"
explain: "Damaged bytes inside a pack of the right size pass the structural check. Every blob's authentication tag fails when it's read."
```

```quiz
id: rd-elsewhere
question: "Why should a drill restore on a machine other than the one that took the backups?"
options:
  - text: "To find out what the restore depends on that only that machine has: keys, a cache, configuration, a tool"
    correct: true
  - text: "Because restic can't restore to the machine that took the backup"
  - text: "It's faster"
  - text: "To avoid overwriting the backup"
explain: "restic's cache can hide damaged trees, and a password kept only on the server is lost with it."
```

```quiz
id: rd-rto
question: "A drill restores everything correctly in four hours. The plan's RTO is one hour. What has the drill found?"
options:
  - text: "That the real recovery time is four hours, and the plan has to change: faster restores, or a different RTO"
    correct: true
  - text: "Nothing; the files are correct"
  - text: "That the RPO is four hours"
  - text: "That the backup is damaged"
explain: "A drill measures the RTO the business actually has; the plan's number is a wish until a drill confirms it."
```

## The commands

| Command | What it does |
| --- | --- |
| `diff -r A B`, `-q`, `--no-dereference` | Compares two trees' names and contents |
| `find . -type f -print0 \| sort -z \| xargs -0 sha256sum` | Makes a checksum manifest |
| `sha256sum -c FILE`, `--quiet`, `--ignore-missing` | Checks files against a manifest |
| `find . -printf '%y %m %n %u %g %TF %TR %p %l\n'` | Prints metadata in a comparable form |
| `rsync -n -a -i -H --checksum --delete A/ B/` | Lists every difference, metadata included |
| `tar -d -f ARCHIVE -C DIR` | Compares an archive with the files on disk |
| `gzip -t`, `xz -t`, `bzip2 -t`, `zstd -t` | Tests a compressed file |
| `tar -tzf ARCHIVE` | Lists an archive, reading all of it |
| `restic restore --verify` | Restores and reads the files back |
| `restic check --read-data`, `--read-data-subset=N/M` | Reads and decrypts the repository's data |
| `restic repair packs`, `repair snapshots --forget` | Removes damaged packs, and the snapshots' references to them |

```mistakes
- **Counting a job that exited 0 as a backup.** Only a restore proves one.
- **Restoring over the original to test.** A bad backup then takes the only good copy with it.
- **Trusting `diff -r` for metadata.** It never looks at modes, owners, times or links.
- **Checking with `rsync` without `--checksum`.** Damage with the same size and time is invisible.
- **Reading a `tar -t` listing instead of its exit status.** The CRC is checked at the end.
- **Running only `restic check`.** It doesn't read the data; schedule `--read-data-subset`.
- **Keeping the password only on the server.** The backup dies with it.
```

## Practice

```task
id: rd-manifest
title: Write a manifest
goal: |
  In `~/lab/backup-and-recovery/restore-drills/manifest/`, write `manifest.sha256`: a SHA-256 manifest of every regular file under `site/`, hidden ones included, with paths relative to `site`, so that `sha256sum -c ../manifest.sha256` run inside `site` checks them all.
setup: |
  mkdir -p /home/learner/lab/backup-and-recovery/restore-drills/manifest
  cd /home/learner/lab/backup-and-recovery/restore-drills/manifest && rm -rf site manifest.sha256 && mkdir -p site/css site/js 'site/annual reports' && printf 'body { margin: 0 }\n' > site/css/main.css && printf 'console.log(1)\n' > site/js/app.js && printf 'RewriteEngine On\n' > site/.htaccess && printf 'revenue up\n' > 'site/annual reports/2025.txt' && printf '<h1>home</h1>\n' > site/index.html && ln -s index.html site/home.html
hints:
  - '`find . -type f` from inside `site` finds every regular file, dot files too, with paths starting `./`.'
  - 'Names with spaces need `-print0` and `xargs -0`: `(cd site && find . -type f -print0 | sort -z | xargs -0 sha256sum) > manifest.sha256`.'
checks:
  - name: every file in site matches it
    run: |
      cd /home/learner/lab/backup-and-recovery/restore-drills/manifest/site && sha256sum -c --quiet ../manifest.sha256 2>&1 && echo verified
    expect: verified
  - name: it names every regular file and nothing else
    run: |
      cd /home/learner/lab/backup-and-recovery/restore-drills/manifest/site && [ "$(find . -type f | sed 's|^\./||' | sort)" = "$(cut -c67- ../manifest.sha256 | sed 's|^\./||' | sort)" ] && echo every file
    expect: every file
  - name: it catches a changed file
    run: |
      t=$(mktemp -d) && cp -a /home/learner/lab/backup-and-recovery/restore-drills/manifest/site/. "$t" && printf x >> "$t/annual reports/2025.txt" && cd "$t" && sha256sum -c --quiet /home/learner/lab/backup-and-recovery/restore-drills/manifest/manifest.sha256 2> /dev/null | sed 's|^\./||'; rm -rf "$t"
    expect: "annual reports/2025.txt: FAILED"
solution: |
  cd ~/lab/backup-and-recovery/restore-drills/manifest
  (cd site && find . -type f -print0 | sort -z | xargs -0 sha256sum) > manifest.sha256
```

```task
id: rd-find-corrupt
title: Find what a restore got wrong
goal: |
  `~/lab/backup-and-recovery/restore-drills/check/restored/` is last night's backup, restored, and `manifest.sha256` beside it was made when the backup was taken. Write `damaged.txt` in `~/lab/backup-and-recovery/restore-drills/check/`: the files that are missing from the restore or whose contents don't match, one per line, sorted, each named exactly as the manifest names it.
setup: |
  mkdir -p /home/learner/lab/backup-and-recovery/restore-drills/check
  cd /home/learner/lab/backup-and-recovery/restore-drills/check && rm -rf restored manifest.sha256 damaged.txt && mkdir -p restored/docs restored/img restored/etc && printf 'id,amount\n1,250\n2,975\n' > restored/docs/budget.csv && printf 'agenda\n' > restored/docs/agenda.txt && seq 1 3000 | gzip -n > restored/img/chart.gz && printf 'port=8080\n' > restored/etc/app.conf && printf 'secret\n' > restored/etc/.env && find restored -exec touch -d '2026-11-01 12:00' {} + && (cd restored && find . -type f -print0 | sort -z | xargs -0 sha256sum) > manifest.sha256 && printf '9' | dd of=restored/docs/budget.csv bs=1 seek=12 conv=notrunc status=none && touch -d '2026-11-01 12:00' restored/docs/budget.csv && rm restored/etc/.env && printf 'notes\n' > restored/docs/notes.txt
hints:
  - 'One of the damaged files has its original size and time; only its contents show it.'
  - '`sha256sum -c --quiet` prints only the failures, as `NAME: FAILED` or `NAME: FAILED open or read`, on standard output.'
checks:
  - name: damaged.txt names both, as the manifest does
    run: |
      cat /home/learner/lab/backup-and-recovery/restore-drills/check/damaged.txt 2>&1
    expect: |
      ./docs/budget.csv
      ./etc/.env
solution: |
  cd ~/lab/backup-and-recovery/restore-drills/check/restored
  sha256sum -c --quiet ../manifest.sha256 2> /dev/null | sed 's/: FAILED.*//' | sort > ../damaged.txt
```

```task
id: rd-drill
title: Write a restore drill
goal: |
  In `~/lab/backup-and-recovery/restore-drills/drill/`, `repo` is a restic repository whose password is in `pass.txt`, holding snapshots of `site`, and `manifest.sha256` is the manifest of `site` made at the newest backup, paths relative to `site`. Write `drill.sh`, run as `sh drill.sh REPO` from that directory, which restores REPO's newest snapshot into a new temporary directory, checks every file against `manifest.sha256`, removes the temporary directory, and exits 0 if everything matched and 1 if the restore failed or anything didn't match.
setup: |
  mkdir -p /home/learner/lab/backup-and-recovery/restore-drills/drill
  cd /home/learner/lab/backup-and-recovery/restore-drills/drill && rm -f drill.sh && printf 'drill-pass\n' > pass.txt && { [ -d repo ] && [ -d .repo-other ] && [ -f manifest.sha256 ] || { rm -rf repo .repo-other site manifest.sha256 && mkdir -p site/docs && printf 'v1\n' > site/docs/plan.txt && printf 'contacts\n' > site/docs/contacts.txt && restic -r repo -p pass.txt init -q && restic -r .repo-other -p pass.txt init -q && restic -r .repo-other -p pass.txt backup -q site && printf 'v2\n' > site/docs/plan.txt && restic -r repo -p pass.txt backup -q site && (cd site && find . -type f -print0 | sort -z | xargs -0 sha256sum) > manifest.sha256 && rm -rf site; }; }
hints:
  - '`restic -r "$1" -p pass.txt restore latest --target "$dir"` restores the snapshot as `$dir/site`.'
  - 'Take the manifest''s full path before changing directory: `m=$(pwd)/manifest.sha256`.'
  - '`trap ''rm -rf "$dir"'' EXIT` removes the directory however the script ends; the script''s last command''s status is its own.'
checks:
  - name: it passes a good repository
    run: |
      cd /home/learner/lab/backup-and-recovery/restore-drills/drill && sh drill.sh repo > /dev/null 2>&1; echo "status $?"
    expect: status 0
  - name: it fails a repository whose newest snapshot doesn't match
    run: |
      cd /home/learner/lab/backup-and-recovery/restore-drills/drill && sh drill.sh .repo-other > /dev/null 2>&1; echo "status $?"
    expect: status 1
  - name: it fails a repository it can't read
    run: |
      cd /home/learner/lab/backup-and-recovery/restore-drills/drill && sh drill.sh no-such-repo > /dev/null 2>&1; echo "status $?"
    expect: status 1
solution: |
  cd ~/lab/backup-and-recovery/restore-drills/drill
  printf '%s\n' '#!/bin/sh' 'm=$(pwd)/manifest.sha256' 'dir=$(mktemp -d)' 'trap "rm -rf $dir" EXIT' 'restic -r "$1" -p pass.txt restore latest --target "$dir" -q > /dev/null || exit 1' 'cd "$dir/site" && sha256sum -c --quiet "$m" > /dev/null 2>&1 || exit 1' > drill.sh
```
