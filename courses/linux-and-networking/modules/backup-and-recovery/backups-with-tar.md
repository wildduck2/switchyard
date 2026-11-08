---
id: backups-with-tar
title: "Backups with tar"
summary: "Full archives with `tar` and its compressors, incremental and differential backups with `--listed-incremental` and its snapshot file, restoring a whole chain so deleted files stay deleted, restoring one file, comparing an archive with the disk, leaving out caches and version control, archives split into volumes, and archives on another machine."
minutes: 40
objectives:
  - Create, list and extract compressed archives with `tar`, and choose a compressor
  - Take full, incremental and differential backups with `--listed-incremental`
  - Restore a chain of incremental backups, and restore a single file from one
  - Compare an archive with the disk with `tar -d`
  - Leave caches, version control and patterns out of a backup
  - Split an archive into volumes, and write one to another machine
sources:
  - title: "GNU tar manual: Using tar to perform incremental dumps"
    url: https://www.gnu.org/software/tar/manual/html_node/Incremental-Dumps.html
  - title: "GNU tar manual: Excluding some files"
    url: https://www.gnu.org/software/tar/manual/html_node/exclude.html
  - title: "GNU tar manual: Using multiple tapes"
    url: https://www.gnu.org/software/tar/manual/html_node/Multi_002dVolume-Archives.html
  - title: "Cache Directory Tagging Specification"
    url: https://bford.info/cachedir/
resources:
  - title: "GNU tar manual: Snapshot files"
    url: https://www.gnu.org/software/tar/manual/html_node/Snapshot-Files.html
    kind: reference
    note: "What the snapshot file records about each directory, format by format."
---

## A full backup

`tar`, the tape archiver, writes a tree of files into one archive file, with each file's name, owner, permissions and times. Its archives are the oldest and most portable backup format on Unix: any machine can read one with nothing but `tar`.

The work for this lesson goes in its own folder, with a small tree to back up. Every file and directory gets the same time, so the listings below come out the same each time:

```sh runnable
mkdir -p ~/lab/backup-and-recovery/backups-with-tar
cd ~/lab/backup-and-recovery/backups-with-tar
rm -rf data restore plain one ex vol*.tar joined.tar big.txt *.tar *.tar.* *.snar *.snar.0
mkdir -p data/etc data/home data/www
printf 'port = 8080\nlog = info\n' > data/etc/app.conf
printf 'buy milk\n' > data/home/notes.txt
seq 1 20000 > data/home/numbers.txt
printf '<h1>Hello</h1>\n' > data/www/index.html
find data -exec touch -d '2026-11-01 12:00' {} +
```

`-c` creates an archive, `-z` passes it through `gzip`, and `-f` names the file. `-t` lists one, and `-v` lists it in full:

```console runnable
$ tar -czf full.tar.gz --sort=name data

$ tar -tzvf full.tar.gz
drwxr-xr-x learner/learner   0 2026-11-01 12:00 data/
drwxr-xr-x learner/learner   0 2026-11-01 12:00 data/etc/
-rw-r--r-- learner/learner  23 2026-11-01 12:00 data/etc/app.conf
drwxr-xr-x learner/learner   0 2026-11-01 12:00 data/home/
-rw-r--r-- learner/learner   9 2026-11-01 12:00 data/home/notes.txt
-rw-r--r-- learner/learner 108894 2026-11-01 12:00 data/home/numbers.txt
drwxr-xr-x learner/learner      0 2026-11-01 12:00 data/www/
-rw-r--r-- learner/learner     15 2026-11-01 12:00 data/www/index.html
```

Each line is one member: its type and permissions, owner and group, size in bytes, modification time and name. Each directory comes before what's in it, and ends in `/`. The names are relative, as they were given on the command line, so extracting puts them under whatever directory you're in.

`--sort=name` stores each directory's entries in name order. Without it, `tar` takes them in the order the filesystem lists them, which differs from one filesystem to another, so two archives of the same files can differ byte for byte.

Given an absolute path, `tar` strips the leading `/` and says so, so that extracting can't overwrite the machine's own files. It strips it from the targets of hard links too, and says that whether or not there are any:

```console runnable
$ tar -czf etc.tar.gz /etc/hostname /etc/hosts
tar: Removing leading `/' from member names
tar: Removing leading `/' from hard link targets

$ tar -tzf etc.tar.gz
etc/hostname
etc/hosts
```

`-C DIR` changes into DIR first, which gives the names you want without the warning: `tar -czf etc.tar.gz -C / etc/hostname etc/hosts` stores the same names.

## Choosing a compressor

The letter picks the compressor, or `-a` picks it from the archive's suffix:

| Option | Compressor | Suffix |
| --- | --- | --- |
| `-z` | `gzip` | `.tar.gz`, `.tgz` |
| `-j` | `bzip2` | `.tar.bz2` |
| `-J` | `xz` | `.tar.xz` |
| `--zstd` | `zstd` | `.tar.zst` |
| `-a` | Chosen by the suffix | |
| none | None | `.tar` |

```console runnable
$ tar -cf full.tar --sort=name data

$ tar -caf full.tar.bz2 --sort=name data

$ tar -caf full.tar.xz --sort=name data

$ tar -caf full.tar.zst --sort=name data

$ wc -c full.tar full.tar.gz full.tar.bz2 full.tar.xz full.tar.zst
122880 full.tar
 45565 full.tar.gz
 25633 full.tar.bz2
  5808 full.tar.xz
 27497 full.tar.zst
227383 total
```

The plain archive is bigger than the files in it: every member has a 512-byte header, and the archive is padded to a multiple of 10 KiB, a record size chosen for tape. All four compressors shrink it a lot, since `numbers.txt` is lines of digits. `xz` wins by far here, because its large window finds the long repeats in counting; on most data the gap is smaller. `xz` is also the slowest, `zstd` at its default level is the fastest by a long way and can be told to try harder with `--zstd` and `ZSTD_CLEVEL`, and `gzip` is the one every machine can read. Reading needs no letter: `tar -xf` recognises the compressor by itself.

## Incremental backups

`-g FILE`, `--listed-incremental`, makes `tar` keep a **snapshot file**. On the first run the file doesn't exist, so `tar` takes everything: a level 0, full backup. It then writes the snapshot file, recording the time the backup started and the contents of every directory:

```console runnable
$ tar -czf level0.tar.gz -g data.snar data

$ head -1 data.snar
GNU tar-1.35-2
```

The first line names the format, version 2 from GNU tar 1.35. The rest is NUL-separated records, one per directory, with its device and inode numbers so a renamed directory is recognised.

The next day, files change: one is edited, one deleted, one added and a new directory made:

```sh runnable
cd ~/lab/backup-and-recovery/backups-with-tar
printf 'port = 9090\nlog = info\n' > data/etc/app.conf
rm data/home/notes.txt
printf 'call mum\n' > data/home/todo.txt
mkdir data/www/img
printf 'GIF89a' > data/www/img/dot.gif
```

The same command, given the same snapshot file, takes only what changed since it was written, and updates it. A copy of the level 0 snapshot is kept first, for the differential backups below:

```console runnable
$ cp data.snar data.snar.0

$ tar -czf level1.tar.gz -g data.snar data

$ tar -tzf level1.tar.gz
data/
data/etc/
data/home/
data/www/
data/www/img/
data/etc/app.conf
data/home/todo.txt
data/www/img/dot.gif
```

Every directory is in the archive, changed or not, and only the three new or changed files: the ones whose modification time is after the time recorded in the snapshot file. In this mode `tar` sorts each directory's entries itself. The directories are there because each one carries a **dumpdir**, the list of what the directory held when this backup ran. Listing with `-G` and two `-v`s prints it under each directory's line, and `grep` keeps just the dumpdir of `data/home`:

```console runnable
$ tar -tzvv -G -f level1.tar.gz data/home/ | grep '^[YN] '
N numbers.txt
Y todo.txt
```

`Y` marks a file that's in this archive, `N` one that's in the directory but was saved in an earlier backup. `notes.txt` isn't in the list at all, and that's how a restore knows to delete it.

Another day, another change:

```sh runnable
cd ~/lab/backup-and-recovery/backups-with-tar
printf '<h1>Hello again</h1>\n' > data/www/index.html
```

The level 2 backup, taken with the updated snapshot file, holds only that file besides the directories:

```console runnable
$ tar -czf level2.tar.gz -g data.snar data

$ tar -tzf level2.tar.gz | grep -v '/$'
data/www/index.html
```

## Differential backups

A differential backup takes everything changed since the full one. The same option does it, given a fresh copy of the level 0 snapshot each time, so the full backup is always the reference:

```console runnable
$ cp data.snar.0 diff.snar

$ tar -czf diff2.tar.gz -g diff.snar data

$ tar -tzf diff2.tar.gz | grep -v '/$'
data/etc/app.conf
data/home/todo.txt
data/www/index.html
data/www/img/dot.gif
```

Four files against the incremental's one: both days' changes. A week of differentials is `cp data.snar.0 diff.snar` before each, and every Sunday a new level 0 with a new snapshot file.

`tar` has two older ways to choose files by time. `-N DATE`, `--newer`, takes files whose data or status changed after DATE, and `--newer-mtime DATE` only those whose data did; neither records deletions or renamed directories, which is why `-g` replaced them.

## Restoring a chain

Restoring incremental backups means extracting the level 0, then each later one in order. `-g /dev/null` tells `tar` they're incremental archives, and that matters:

```console runnable
$ mkdir restore

$ tar -xzf level0.tar.gz -g /dev/null -C restore

$ tar -xzf level1.tar.gz -g /dev/null -C restore

$ tar -xzf level2.tar.gz -g /dev/null -C restore

$ find restore -type f | sort
restore/data/etc/app.conf
restore/data/home/numbers.txt
restore/data/home/todo.txt
restore/data/www/img/dot.gif
restore/data/www/index.html

$ diff -r data restore/data && echo same
same
```

`notes.txt` is gone, as it is in `data`: extracting `level1.tar.gz` with `-g` compared each directory with its dumpdir and deleted what wasn't in it. Without `-g`, the same chain leaves it behind:

```console runnable
$ mkdir plain

$ tar -xzf level0.tar.gz -C plain && tar -xzf level1.tar.gz -C plain && tar -xzf level2.tar.gz -C plain

$ diff -r data plain/data
Only in plain/data/home: notes.txt
```

A plain extract only adds and overwrites, so a restore that should bring back last Tuesday brings back every file that ever existed. `diff -r` names the one that shouldn't be there.

Restoring a differential needs the level 0 and only the last differential: `level0.tar.gz`, then `diff2.tar.gz`.

## Restoring one file

Naming members after the archive extracts only those, with their directories:

```console runnable
$ mkdir one

$ tar -xzf level0.tar.gz -C one data/home/notes.txt

$ find one
one
one/data
one/data/home
one/data/home/notes.txt

$ tar -xzf level0.tar.gz -O data/etc/app.conf
port = 8080
log = info

$ tar -tzf level0.tar.gz --wildcards '*.txt'
data/home/notes.txt
data/home/numbers.txt
```

`-O` writes the member to standard output instead of a file, to read it or compare it without touching the disk. `--wildcards` lets a name be a pattern; quote it, so the shell doesn't expand it first. The file comes back with its time from the archive, 1 November, and owned by whoever extracts it: run as root, `tar` also restores the owner and the permissions exactly.

To find which archive holds a version of a file, list them all: `for a in level*.tar.gz; do echo "$a"; tar -tzvf "$a" data/etc/app.conf; done`.

## Comparing an archive with the disk

`-d`, `--diff`, reads the archive and compares every member with the file on disk:

```console runnable
$ tar -dzf full.tar.gz
data/etc/app.conf: Mod time differs
data/etc/app.conf: Contents differ
tar: data/home/notes.txt: Warning: Cannot stat: No such file or directory
data/www/index.html: Mod time differs
data/www/index.html: Size differs
```

`full.tar.gz` was taken before any of the changes. The edited files differ in time, and in size or, when the size is the same, in content; `notes.txt` is missing on disk. Files that are new on disk aren't mentioned, since `-d` only checks what's in the archive. It exits 1 when anything differs.

`-W`, `--verify`, does the same straight after writing, re-reading the archive to check it. It works only on uncompressed archives, since it has to seek back: `tar -cWf full.tar data`.

## Leaving things out

A small project shows the options for leaving things out:

```sh runnable
cd ~/lab/backup-and-recovery/backups-with-tar
mkdir -p ex/project/src ex/project/build ex/project/.git
printf 'int main(void) { return 0; }\n' > ex/project/src/main.c
printf 'x' > ex/project/src/main.o
printf 'ref: refs/heads/main\n' > ex/project/.git/HEAD
printf 'Signature: 8a477f597d28d172789f06886806bc55\n' > ex/project/build/CACHEDIR.TAG
printf 'x' > ex/project/build/app
printf 'x' > ex/project/notes.tmp
```

```console runnable
$ tar -cf ex.tar --sort=name --exclude='*.o' --exclude='*.tmp' --exclude-vcs --exclude-caches -C ex project

$ tar -tf ex.tar
project/
project/build/
project/build/CACHEDIR.TAG
project/src/
project/src/main.c
```

`--exclude PATTERN` matches names, with `*` crossing `/`. `--exclude-vcs` leaves out `.git`, `.svn`, `.hg` and their kind. `--exclude-caches` leaves out the contents of any directory holding a `CACHEDIR.TAG` whose first line is that exact signature, the Cache Directory Tagging convention that browsers, build tools and package caches follow; the directory and the tag stay, and with `-v` `tar` says which directory it skipped, as `contains a cache directory tag CACHEDIR.TAG; contents not dumped`. `--exclude-caches-all` leaves out the directory too.

Patterns can come from a file, one per line, with `-X FILE`. `--one-file-system` stays on the filesystems named, so backing up `/` skips `/proc`, `/sys` and anything mounted below.

Permissions and owners are always stored. ACLs, extended attributes and SELinux labels aren't, unless asked: `--acls --xattrs --selinux` on both create and extract.

## Archives in volumes

`-M`, multi-volume, splits an archive across several files or tapes, and `-L N` sets each volume's size in units of 1024 bytes. A 2 MB file split into 1 MiB volumes takes two:

```console runnable
$ seq 1 300000 > big.txt

$ tar -c -M -L 1024 -f vol1.tar -f vol2.tar big.txt

$ wc -c vol1.tar vol2.tar
1054720 vol1.tar
 942080 vol2.tar
1996800 total

$ tar -t -M -f vol1.tar -f vol2.tar
big.txt
```

Each volume is a little over 1 MiB, rounded up to whole 10 KiB records, and the second holds the rest. Each `-f` names the next volume. Given too few, `tar` asks for the next one and waits, which is how it works with a tape changer or a person swapping tapes. `-M` can't be used with compression. `tarcat`, a script from the `tar` package, joins the volumes into one ordinary archive, cutting the volume header off each one after the first with `dd`, whose report goes to `/dev/null` here:

```console runnable
$ tarcat vol1.tar vol2.tar > joined.tar 2> /dev/null

$ tar -tf joined.tar
big.txt
```

`split -b 1G` on a compressed archive is the more common way to cut it into pieces today; `cat` puts them back together before reading.

## Archives on another machine

An archive written to standard output, `-f -`, can go anywhere a pipe can, such as over SSH to a backup server:

```console
$ tar -czf - data | ssh backup@vault 'cat > /srv/backups/data.tar.gz'
$ ssh backup@vault 'cat /srv/backups/data.tar.gz' | tar -tzf - | head -3
data/
data/etc/
data/home/
```

`tar` can also write to another machine's file or tape itself, given a name of the form `host:path`. It runs `rmt`, the remote magnetic tape server, on that host, over `ssh` when `--rsh-command` says so:

```console
$ tar -cf backup@vault:/dev/nst0 --rsh-command=/usr/bin/ssh data
```

Here `rmt` is GNU tar's own:

```console runnable
$ readlink -f "$(command -v rmt)"
/usr/sbin/rmt-tar
```

```quiz
id: tar-g-null
question: "Why extract a chain of `--listed-incremental` archives with `-g /dev/null`?"
options:
  - text: "So each archive's dumpdirs are applied, and files deleted since the last backup are deleted again"
    correct: true
  - text: "So `tar` doesn't overwrite the snapshot file"
  - text: "So the archives are read faster"
  - text: "It isn't needed; the deletions happen anyway"
explain: "Without it, a plain extract only adds and overwrites, and deleted files come back."
```

```quiz
id: tar-differential
question: "How do you take a differential rather than an incremental backup with `-g`?"
options:
  - text: "Give it a fresh copy of the level 0 snapshot file each time"
    correct: true
  - text: "Add `--differential`"
  - text: "Give it `-g /dev/null`"
  - text: "Use `-N` with the date of the last backup"
explain: "Each run updates the snapshot it was given; a copy keeps the level 0 one as the reference."
```

```quiz
id: tar-dirs-in-incremental
question: "A level 1 archive holds every directory even though only three files changed. Why?"
options:
  - text: "Each directory carries a dumpdir, the list of what it held, which a restore uses to delete files"
    correct: true
  - text: "`tar` can't tell whether a directory changed"
  - text: "Directories are always stored with `-z`"
  - text: "It's a bug in GNU tar"
explain: "`tar -tvv -G` shows the dumpdir: `Y` for files in this archive, `N` for files saved earlier."
```

```quiz
id: tar-o
question: "What does `tar -xzf backup.tar.gz -O data/etc/app.conf` do?"
options:
  - text: "Writes that one file's contents to standard output, without creating it on disk"
    correct: true
  - text: "Overwrites `data/etc/app.conf` on disk"
  - text: "Extracts everything except that file"
  - text: "Lists the file's owner"
explain: "`-O` is `--to-stdout`."
```

```quiz
id: tar-d
question: "`tar -dzf full.tar.gz` prints nothing about a file created after the archive. Why?"
options:
  - text: "`-d` only compares the members the archive holds"
    correct: true
  - text: "New files aren't different"
  - text: "`-d` ignores files in subdirectories"
  - text: "It needs `-v` to report them"
explain: "It reports members that differ or are missing on disk."
```

```quiz
id: tar-cachedir
question: "What does `--exclude-caches` look for?"
options:
  - text: "A `CACHEDIR.TAG` file starting with the cache directory signature; that directory's contents are left out"
    correct: true
  - text: "Directories named `cache`"
  - text: "Files bigger than a limit"
  - text: "The `/var/cache` directory only"
explain: "The directory and the tag are kept; `--exclude-caches-all` leaves out the directory too."
```

```quiz
id: tar-leading-slash
question: "Why does `tar` print \"Removing leading `/' from member names\"?"
options:
  - text: "It stores absolute paths as relative ones, so extracting can't overwrite the machine's own files"
    correct: true
  - text: "It can't read files under `/`"
  - text: "The archive would be too big"
  - text: "It's an error and the archive is empty"
explain: "`-C /` with relative names stores the same names without the message."
```

## The commands

| Command | What it does |
| --- | --- |
| `tar -czf A DIR` | Creates a gzip archive; `-j`, `-J`, `--zstd` or `-a` for others |
| `tar -tzvf A` | Lists it in full |
| `tar -xzf A -C DIR` | Extracts it into DIR |
| `tar -czf A -g SNAR DIR` | Incremental: everything the first time, changes since after |
| `tar -xzf A -g /dev/null` | Extracts an incremental archive, deleting what was deleted |
| `tar -tzvv -G -f A` | Lists an incremental archive with its dumpdirs |
| `tar -xzf A NAME`, `-O`, `--wildcards` | Extracts one file, or prints it |
| `tar -dzf A` | Compares the archive with the disk |
| `--exclude`, `-X`, `--exclude-vcs`, `--exclude-caches` | Leaves things out |
| `tar -c -M -L N -f V1 -f V2` | Splits into volumes; `tarcat` joins them |
| `tar -cf host:path --rsh-command=/usr/bin/ssh` | Writes through `rmt` on another machine |

```mistakes
- **Extracting incrementals without `-g /dev/null`.** Deleted files come back.
- **Running a differential on the real snapshot file.** It updates it, and the next one is an incremental.
- **Losing the snapshot file.** The next run takes everything again: a new level 0.
- **Unquoted `--wildcards` patterns.** The shell expands `*.txt` against the current directory first.
- **Extracting as a user and expecting owners back.** Only root restores owners.
- **Expecting ACLs and attributes without `--acls --xattrs`.** They aren't stored by default.
```

## Practice

```task
id: tar-full
title: A full backup that leaves things out
goal: |
  `~/lab/backup-and-recovery/backups-with-tar/site/` is a web project. In `~/lab/backup-and-recovery/backups-with-tar/`, write `site.tar.xz`, an `xz`-compressed archive of it whose member names start with `site/`, leaving out:

  - the `.git` directory;
  - every file ending in `.tmp`;
  - the contents of `site/cache`, which holds a `CACHEDIR.TAG`, but not the directory itself or its tag.
setup: |
  mkdir -p /home/learner/lab/backup-and-recovery/backups-with-tar
  cd /home/learner/lab/backup-and-recovery/backups-with-tar && rm -rf site site.tar.xz && mkdir -p site/pages site/cache/img site/.git && printf '<h1>Home</h1>\n' > site/index.html && printf '<h1>About</h1>\n' > site/pages/about.html && printf 'draft\n' > site/pages/about.tmp && printf 'x\n' > site/upload.tmp && printf 'ref: refs/heads/main\n' > site/.git/HEAD && printf 'Signature: 8a477f597d28d172789f06886806bc55\n' > site/cache/CACHEDIR.TAG && printf 'x' > site/cache/img/thumb.png && printf 'x' > site/cache/page.html
hints:
  - '`-J` or `-a` with a `.tar.xz` name makes an `xz` archive.'
  - '`--exclude-vcs`, `--exclude=''*.tmp''` and `--exclude-caches`.'
  - 'Run it from `~/lab/backup-and-recovery/backups-with-tar` so the names start with `site/`.'
checks:
  - name: it's an xz archive
    run: cd /home/learner/lab/backup-and-recovery/backups-with-tar && xz -t site.tar.xz 2>&1 && echo xz
    expect: xz
  - name: what it holds
    run: cd /home/learner/lab/backup-and-recovery/backups-with-tar && tar -tJf site.tar.xz 2>&1 | sort
    expect: |
      site/
      site/cache/
      site/cache/CACHEDIR.TAG
      site/index.html
      site/pages/
      site/pages/about.html
solution: |
  cd ~/lab/backup-and-recovery/backups-with-tar
  tar -cJf site.tar.xz --exclude-vcs --exclude='*.tmp' --exclude-caches site
```

```task
id: tar-incr
title: Take the next incremental
goal: |
  `~/lab/backup-and-recovery/backups-with-tar/docs` was backed up last night as a level 0 into `docs-0.tar.gz`, with the snapshot file `docs.snar`, and has changed since. In `~/lab/backup-and-recovery/backups-with-tar/`, write `docs-1.tar.gz`, a gzip-compressed level 1 backup of `docs` holding only what changed, and leave `docs.snar` ready for a level 2.
setup: |
  mkdir -p /home/learner/lab/backup-and-recovery/backups-with-tar
  cd /home/learner/lab/backup-and-recovery/backups-with-tar && rm -f docs-1.tar.gz && { [ -f docs-0.tar.gz ] && [ -f .docs.snar.orig ] || { rm -rf docs docs.snar && mkdir -p docs/guides docs/old && printf 'intro\n' > docs/README && printf 'install\n' > docs/guides/install.md && printf 'usage\n' > docs/guides/usage.md && printf 'v1\n' > docs/old/v1.md && tar -czf docs-0.tar.gz -g docs.snar docs && cp docs.snar .docs.snar.orig && printf 'install, updated\n' > docs/guides/install.md && printf 'faq\n' > docs/guides/faq.md && rm docs/old/v1.md; }; } && cp .docs.snar.orig docs.snar
hints:
  - 'The same command as the level 0, with the same `-g docs.snar`, takes only the changes and updates the snapshot.'
  - '`tar -tzf docs-1.tar.gz` should list the directories and two files.'
checks:
  - name: the files in docs-1.tar.gz
    run: cd /home/learner/lab/backup-and-recovery/backups-with-tar && tar -tzf docs-1.tar.gz 2>&1 | grep -v '/$' | sort
    expect: |
      docs/guides/faq.md
      docs/guides/install.md
  - name: restoring both, as a chain, deletes the deleted file
    run: |
      cd /home/learner/lab/backup-and-recovery/backups-with-tar && d=$(mktemp -d) && tar -xzf docs-0.tar.gz -g /dev/null -C "$d" && tar -xzf docs-1.tar.gz -g /dev/null -C "$d" 2>&1 && (cd "$d" && find docs -type f | sort); rm -rf "$d"
    expect: |
      docs/README
      docs/guides/faq.md
      docs/guides/install.md
      docs/guides/usage.md
  - name: docs.snar was updated, so a level 2 now takes nothing
    run: |
      cd /home/learner/lab/backup-and-recovery/backups-with-tar && cp docs.snar /tmp/tar-incr-check.snar && tar -czf /tmp/tar-incr-check.tar.gz -g /tmp/tar-incr-check.snar docs && tar -tzf /tmp/tar-incr-check.tar.gz | grep -vc '/$'; rm -f /tmp/tar-incr-check.snar /tmp/tar-incr-check.tar.gz
    expect: "0"
solution: |
  cd ~/lab/backup-and-recovery/backups-with-tar
  tar -czf docs-1.tar.gz -g docs.snar docs
```

```task
id: tar-restore
title: Restore a chain
goal: |
  `~/lab/backup-and-recovery/backups-with-tar/chain/` holds `mail-0.tar.gz`, a level 0 backup of a `mail` directory, and `mail-1.tar.gz` and `mail-2.tar.gz`, the incrementals taken after it. Restore them into `~/lab/backup-and-recovery/backups-with-tar/chain/restored/`, so that `restored/mail` is the directory as it was at the last backup: with the files deleted since the level 0 gone.
setup: |
  mkdir -p /home/learner/lab/backup-and-recovery/backups-with-tar/chain
  cd /home/learner/lab/backup-and-recovery/backups-with-tar/chain && rm -rf restored && { [ -f mail-0.tar.gz ] && [ -f mail-1.tar.gz ] && [ -f mail-2.tar.gz ] || { rm -rf mail mail.snar mail-0.tar.gz mail-1.tar.gz mail-2.tar.gz && mkdir -p mail/inbox mail/sent && printf 'hi\n' > mail/inbox/1.eml && printf 'spam\n' > mail/inbox/2.eml && printf 'reply\n' > mail/sent/1.eml && tar -czf mail-0.tar.gz -g mail.snar mail && rm mail/inbox/2.eml && printf 'news\n' > mail/inbox/3.eml && tar -czf mail-1.tar.gz -g mail.snar mail && mkdir mail/archive && mv mail/inbox/1.eml mail/archive/ && printf 'reply 2\n' > mail/sent/2.eml && tar -czf mail-2.tar.gz -g mail.snar mail && rm -rf mail mail.snar; }; }
hints:
  - 'Make `restored`, then extract the three in order with `-C restored`.'
  - '`-g /dev/null` on each extract makes `tar` delete what was deleted.'
checks:
  - name: what restored/mail holds
    run: cd /home/learner/lab/backup-and-recovery/backups-with-tar/chain && find restored -type f 2>&1 | sort
    expect: |
      restored/mail/archive/1.eml
      restored/mail/inbox/3.eml
      restored/mail/sent/1.eml
      restored/mail/sent/2.eml
  - name: the moved file's contents
    run: cat /home/learner/lab/backup-and-recovery/backups-with-tar/chain/restored/mail/archive/1.eml 2>&1
    expect: hi
solution: |
  cd ~/lab/backup-and-recovery/backups-with-tar/chain
  mkdir restored
  tar -xzf mail-0.tar.gz -g /dev/null -C restored
  tar -xzf mail-1.tar.gz -g /dev/null -C restored
  tar -xzf mail-2.tar.gz -g /dev/null -C restored
```
