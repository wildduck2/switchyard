---
id: copying-in-depth
title: Copying in depth
summary: "A copy is a new file, and cp decides what it takes from the old one. See what a plain copy keeps and what it sets anew, keep the mode, times and owner with -p, copy a whole tree as it is with -a, copy only what changed with -u, keep holes and clone blocks with --sparse and --reflink, keep a backup of each file you replace, place files with a mode and owner using install, and see why mv is a rename inside one filesystem and a copy across two."
minutes: 45
objectives:
  - Say what a plain `cp` keeps of a file and what it sets anew, and keep the mode, times and owner with `-p` and `--preserve`
  - Copy a tree with `cp -a` so that its symbolic links, hard links and times survive, and tell it from `cp -r` and `cp -rp`
  - Copy only the files that changed with `-u`, and refuse to replace any with `--update=none-fail`
  - Keep a sparse file's holes with `--sparse`, and say what `--reflink` clones and where it can
  - Keep a backup of each file a copy replaces, with `-b` and `--backup=numbered`
  - Place files with a mode and owner using `install`, and say why it can replace a running program when `cp` cannot
  - Tell a move inside one filesystem from a move across two, by the inode and by `mv -v`, and replace a file in one step with `mv`
sources:
  - title: "GNU coreutils: cp invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/cp-invocation.html
  - title: "GNU coreutils: install invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/install-invocation.html
  - title: "GNU coreutils: mv invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/mv-invocation.html
  - title: "GNU coreutils: Backup options"
    url: https://www.gnu.org/software/coreutils/manual/html_node/Backup-options.html
  - title: "rename(2)"
    url: https://man7.org/linux/man-pages/man2/rename.2.html
resources:
  - title: "ioctl_ficlone(2)"
    url: https://man7.org/linux/man-pages/man2/ioctl_ficlone.2.html
    kind: docs
    note: "The call behind cp --reflink: how one file is made to share another's blocks, and the errors a filesystem that cannot do it returns."
  - title: "Btrfs documentation: Reflink"
    url: https://btrfs.readthedocs.io/en/latest/Reflink.html
    kind: docs
    note: "What a clone shares with its original on Btrfs, what happens when either is written, and how it differs from a snapshot."
---

## What a plain copy keeps

[[getting-started]] copied files and directories with `cp`. A copy is a new file, and `cp` decides what it takes from the old one. Make a file with a mode and a time of its own, and copy it:

```console runnable
$ mkdir -p ~/lab/files-and-directories/copying-in-depth

$ cd ~/lab/files-and-directories/copying-in-depth

$ printf 'Buy milk\n' > note.txt

$ chmod 640 note.txt

$ touch -d '2025-06-01 09:00' note.txt

$ cp note.txt plain.txt

$ stat -c '%n %a %U %y' note.txt plain.txt
note.txt 640 learner 2025-06-01 09:00:00.000000000 +0000
plain.txt 640 learner 2026-10-28 01:47:44.928611001 +0000
```

`stat -c` prints the fields you name, as this module's lesson Listing in depth showed: **`%n`** the name, **`%a`** the mode in octal, **`%U`** the owner and **`%y`** the modification time. Line by line:

- **Contents**: the same, `Buy milk`.
- **Mode**: **`640`** on both. A copy gets its original's mode, less any bits your umask takes away; your umask here takes nothing from 640. [[users-and-permissions]] covers the umask.
- **Owner**: **`learner`**, you.
- **Modification time**: the original's is **`2025-06-01 09:00`**; the copy's is the moment you ran `cp`. The copy is a new file, written now.

The owner is you even when the original is someone else's:

```console runnable
$ cp /etc/hostname host.txt

$ stat -c '%n %U:%G' /etc/hostname host.txt
/etc/hostname root:root
host.txt learner:learner
```

**`%G`** is the group. `/etc/hostname` belongs to **`root:root`**; the copy belongs to **`learner:learner`**, because you made it.

## Keeping attributes: -p and --preserve

**`-p`**, *preserve*, keeps the mode, the owner and the times:

```console runnable
$ cp -p note.txt kept.txt

$ stat -c '%n %a %U %y' kept.txt
kept.txt 640 learner 2025-06-01 09:00:00.000000000 +0000
```

**`kept.txt`** has the original's **`2025-06-01 09:00`**, and its access time too. Now the owner:

```console runnable
$ cp -p /etc/hostname host-p.txt

$ stat -c '%n %U:%G' host-p.txt
host-p.txt learner:learner

$ sudo cp -p /etc/hostname host-root.txt

$ stat -c '%n %U:%G' host-root.txt
host-root.txt root:root

$ rm -f host-root.txt
```

Only root can give a file to another user. So `cp -p` run by you keeps the mode and times and quietly makes you the owner, **`learner:learner`**, with no message and exit status 0. It keeps the group only when you are a member of it. Run by root through `sudo`, the same command keeps **`root:root`**. `rm -f` deletes the root-owned copy without asking: the file is root's, but the directory is yours, and removing a name changes the directory, not the file. `-f` skips the question `rm` asks before deleting a file you cannot write.

`-p` is short for **`--preserve=mode,ownership,timestamps`**. `--preserve` takes any of these, separated by commas:

| Attribute | What the copy keeps |
|---|---|
| `mode` | The permission bits, and any access control lists ([[users-and-permissions]]) |
| `ownership` | The owner and group, as far as you are allowed to set them |
| `timestamps` | The access and modification times |
| `links` | Hard links between the files copied: two names for one file stay two names for one file |
| `xattr` | Extended attributes, extra name and value pairs some programs attach to files |
| `context` | The SELinux security context, on a system that uses SELinux |
| `all` | Every one of these |

`--no-preserve=` takes the same names and drops them. Nothing keeps the change time: as Listing in depth showed, every change to a file sets it to now, and making the copy is one.

## Copying a tree as it is: cp -a

A tree has two kinds of thing a plain copy changes: two names for one file, and symbolic links. Make a small site with both:

```console runnable
$ mkdir site

$ echo 'Welcome' > site/index.html

$ ln site/index.html site/home.html

$ ln -s index.html site/start.html

$ touch -d '2025-03-01 12:00' site/index.html

$ ls -li site
total 8
664650 -rw-r--r-- 2 learner learner  8 Mar  1  2025 home.html
664650 -rw-r--r-- 2 learner learner  8 Mar  1  2025 index.html
664651 lrwxrwxrwx 1 learner learner 10 Oct 28 01:47 start.html -> index.html
```

- **`ln site/index.html site/home.html`** gives the file a second name, a *hard link*. Both names show the same inode number, **`664650`**, and the link count **`2`**: they are one file. `touch` set its time through one name, and both show **`Mar  1  2025`**.
- **`ln -s index.html site/start.html`** makes a *symbolic link*, a small file of type **`l`** that holds the name **`index.html`**, 10 bytes.

This module's lesson Links and inodes covers both kinds. Your inode numbers differ. Copy the site with `-r`:

```console runnable
$ cp -r site copy-r

$ ls -li copy-r
total 8
664654 -rw-r--r-- 1 learner learner  8 Oct 28 01:47 home.html
664653 -rw-r--r-- 1 learner learner  8 Oct 28 01:47 index.html
664655 lrwxrwxrwx 1 learner learner 10 Oct 28 01:47 start.html -> index.html
```

- **`home.html`** and **`index.html`** are now two files, inodes **`664654`** and **`664653`**, each with link count **`1`**. `cp -r` copied the one file twice. Change one now, and the other stays as it was.
- Both have the time of the copy.
- **`start.html`** is still a symbolic link to `index.html`. Copying a tree, `cp` copies each link as a link; it does not follow it.

Add `-p`:

```console runnable
$ cp -rp site copy-rp

$ ls -li copy-rp
total 8
664658 -rw-r--r-- 1 learner learner  8 Mar  1  2025 home.html
664657 -rw-r--r-- 1 learner learner  8 Mar  1  2025 index.html
664659 lrwxrwxrwx 1 learner learner 10 Oct 28 01:47 start.html -> index.html
```

The times are back, **`Mar  1  2025`**, but there are still two files, **`664658`** and **`664657`**. Now `-a`:

```console runnable
$ cp -a site copy-a

$ ls -li copy-a
total 8
664661 -rw-r--r-- 2 learner learner  8 Mar  1  2025 home.html
664661 -rw-r--r-- 2 learner learner  8 Mar  1  2025 index.html
664662 lrwxrwxrwx 1 learner learner 10 Oct 28 01:47 start.html -> index.html
```

One file with two names again, **`664661`** with link count **`2`**, and the old time. **`-a`**, *archive*, is **`-dR --preserve=all`**: `-R` is the same as `-r`; **`-d`** copies symbolic links as links and keeps hard links; `--preserve=all` keeps everything in the table above. Use `-a` for a backup, and whenever the copy should be the same tree:

| What the copy keeps | `cp -r` | `cp -rp` | `cp -a` |
|---|---|---|---|
| Contents | Yes | Yes | Yes |
| Symbolic links, as links | Yes | Yes | Yes |
| Mode | Less the umask | Yes | Yes |
| Times | No | Yes | Yes |
| Owner, when root copies | No | Yes | Yes |
| Hard links | No | No | Yes |
| Extended attributes and SELinux context | No | No | Yes |

A link you name on the command line is another matter:

```console runnable
$ cp site/start.html start-copy.html

$ cp -d site/start.html start-link.html

$ ls -l start-copy.html start-link.html
-rw-r--r-- 1 learner learner  8 Oct 28 01:47 start-copy.html
lrwxrwxrwx 1 learner learner 10 Oct 28 01:47 start-link.html -> index.html
```

- Without `-r`, `cp` follows a link it is given. **`start-copy.html`** is a regular file of **8** bytes, a copy of what `index.html` holds.
- **`-d`** copies the link itself. **`start-link.html`** holds the name **`index.html`**, and a link's name is looked up in the directory the link is in. There is no `index.html` beside it, so this link points at nothing: a copied link only works where the name it holds still means something.

Three more options set which links `cp` follows: **`-L`** follows every link, even inside a tree, **`-P`** follows none, and **`-H`** follows only the links named on the command line.

## Copying only what changed: -u

A backup made last week is out of date, but only some files in it. Make a folder of documents and an older backup of it:

```console runnable
$ mkdir docs docs-backup

$ echo 'Plan v2' > docs/plan.txt

$ echo 'Budget v1' > docs/budget.txt

$ echo 'Team list' > docs/team.txt

$ echo 'Plan v1' > docs-backup/plan.txt

$ echo 'Budget v1, fixed' > docs-backup/budget.txt

$ touch -d '2026-02-02 18:00' docs/plan.txt

$ touch -d '2026-02-03 09:00' docs/budget.txt docs/team.txt

$ touch -d '2026-02-02 09:00' docs-backup/plan.txt

$ touch -d '2026-02-03 20:00' docs-backup/budget.txt

$ ls -l docs docs-backup
docs:
total 12
-rw-r--r-- 1 learner learner 10 Feb  3  2026 budget.txt
-rw-r--r-- 1 learner learner  8 Feb  2  2026 plan.txt
-rw-r--r-- 1 learner learner 10 Feb  3  2026 team.txt

docs-backup:
total 8
-rw-r--r-- 1 learner learner 17 Feb  3  2026 budget.txt
-rw-r--r-- 1 learner learner  8 Feb  2  2026 plan.txt
```

`ls -l` shows the day; the `touch` lines set the hours:

| File | In `docs` | In `docs-backup` |
|---|---|---|
| `plan.txt` | `Plan v2`, 2 February 18:00 | `Plan v1`, 2 February 09:00: older |
| `budget.txt` | `Budget v1`, 3 February 09:00 | `Budget v1, fixed`, 3 February 20:00: newer, fixed in the backup |
| `team.txt` | `Team list`, 3 February 09:00 | Missing |

A plain `cp docs/* docs-backup/` would copy all three, and lose the fix. **`-u`**, *update*:

```console runnable
$ cp -uv docs/* docs-backup/
'docs/plan.txt' -> 'docs-backup/plan.txt'
'docs/team.txt' -> 'docs-backup/team.txt'

$ cat docs-backup/plan.txt docs-backup/budget.txt
Plan v2
Budget v1, fixed
```

`-u` copies a file only when the destination is missing or older than the source, by modification time. `-v` names each copy: **`plan.txt`**, older in the backup, and **`team.txt`**, missing from it. **`budget.txt`** is newer in the backup, so `cp` left it, and the fix is still there. Now look at the times:

```console runnable
$ ls -l docs-backup
total 12
-rw-r--r-- 1 learner learner 17 Feb  3  2026 budget.txt
-rw-r--r-- 1 learner learner  8 Oct 28 01:47 plan.txt
-rw-r--r-- 1 learner learner 10 Oct 28 01:47 team.txt

$ cp -uv docs/* docs-backup/
```

The two copies have today's time, **`Oct 28 01:47`**: `-u` on its own makes new files, as a plain copy does. The backup now says `plan.txt` was last changed today, which is not true. The second `cp -uv` copies nothing, since every file in the backup is now newer than its original. Use **`cp -au`** instead, or **`cp -pu`**: the copies keep their originals' times, and the next run still copies nothing, because `-u` leaves a file of the same age alone.

`-u` is short for **`--update=older`**. `--update` takes four values:

| `--update=` | An existing file is replaced |
|---|---|
| `all` | Always. What `cp` does with no `--update` |
| `older` | When it is older than the source. What `-u` means |
| `none` | Never, and `cp` says nothing ([[getting-started]]) |
| `none-fail` | Never, and `cp` reports it and fails |

```console runnable
$ cp --update=none-fail docs/budget.txt docs-backup/
cp: not replacing 'docs-backup/budget.txt'

$ echo $?
1
```

**`none-fail`** says **`not replacing`** and exits **`1`**, so a script that must never overwrite a file finds out when it was about to. `-u` trusts the times: a file whose time was set back, or that came from a machine with a wrong clock, can be skipped although its contents changed. `rsync` compares sizes as well, or whole contents, and can delete what the source no longer has; [[backup-and-recovery]] uses it for backups.

## Holes and clones: --sparse and --reflink

Listing in depth made a *sparse* file, one whose length is mostly holes that take no space. Copy one two ways:

```console runnable
$ truncate -s 64M disk.img

$ cp disk.img disk-copy.img

$ cat disk.img > disk-cat.img

$ stat -c '%n %s %b' disk.img disk-copy.img disk-cat.img
disk.img 67108864 0
disk-copy.img 67108864 0
disk-cat.img 67108864 131072
```

**`%s`** is the size in bytes and **`%b`** the blocks of 512 bytes the file takes.

- **`disk-copy.img`** takes **`0`** blocks, like the original. `cp` finds the holes and leaves them as holes in the copy: **`--sparse=auto`**, its default.
- **`disk-cat.img`** takes **`131072`** blocks, all 64 MiB. `cat` reads the holes as zero bytes and writes every one of them. On some runs the count is a few blocks more, which the filesystem takes for its own record of where the data is.

```console runnable
$ cp --sparse=always disk-cat.img disk-holes.img

$ stat -c '%n %s %b' disk-holes.img
disk-holes.img 67108864 0

$ rm disk-cat.img
```

**`--sparse=always`** turns every long run of zero bytes into a hole, even when the source has none, so **`disk-holes.img`** takes **`0`** blocks again. **`--sparse=never`** writes every byte. This matters for disk images, virtual machine disks and database files, which are often mostly empty.

A *clone*, or *reflink*, goes further: the copy shares the original's blocks on the disk. Nothing is copied, so a copy of 50 GB finishes at once and takes no more space; when either file is later written, the filesystem copies only the blocks that change, and the other file keeps its own. This is called *copy on write*, and only some filesystems can do it: Btrfs and XFS on Linux, and APFS on a Mac.

```console runnable
$ cp --reflink=always note.txt clone.txt
cp: failed to clone 'clone.txt' from 'note.txt': Operation not supported

$ echo $?
1

$ cp --reflink=auto note.txt clone.txt

$ echo $?
0
```

- **`--reflink=always`** clones or fails. The filesystem this sandbox runs on cannot clone, so it fails with **`Operation not supported`** and exit **`1`**.
- **`--reflink=auto`** clones when it can and copies when it cannot, and exits **`0`** here. Since GNU coreutils 9.0 it is what `cp` and `install` do by default, so on Btrfs a plain `cp` already clones.
- **`--reflink=never`** always copies the data.

## Keeping what a copy replaces: backups

`cp` replaces a file without a word. **`-b`**, *backup*, keeps the old one first:

```console runnable
$ cp -b note.txt plain.txt

$ ls plain.txt*
plain.txt  plain.txt~

$ cp --backup=numbered note.txt plain.txt

$ cp --backup=numbered note.txt plain.txt

$ ls plain.txt*
plain.txt  plain.txt.~1~  plain.txt.~2~  plain.txt~
```

- **`-b`** renamed the old `plain.txt` to **`plain.txt~`**, then copied. Another `-b` would replace that one backup.
- **`--backup=numbered`** keeps every backup, numbered: **`plain.txt.~1~`**, then **`plain.txt.~2~`**.

**`--backup=existing`** makes numbered backups of a file that already has some, and a single `~` backup otherwise, and it is what `-b` does unless the `VERSION_CONTROL` variable says otherwise. **`--suffix=.bak`** puts `.bak` where the `~` goes. Every one of these names ends in `~`, so `ls -B`, from Listing in depth, hides them all. `mv` and `install` take `-b` and `--backup` too.

## Placing files: install

**`install`** copies files and sets their mode, owner and group as it goes, and makes the directories they go in. It is what a program's `make install` runs, and what deploy scripts use, to put each file in place. Write a small script and install it:

```console runnable
$ printf '#!/bin/sh\necho "Backing up"\n' > backup.sh

$ ls -l backup.sh
-rw-r--r-- 1 learner learner 28 Oct 28 01:47 backup.sh

$ install backup.sh tools/bin/backup
install: cannot create regular file 'tools/bin/backup': No such file or directory

$ install -D backup.sh tools/bin/backup

$ ls -l tools/bin/backup
-rwxr-xr-x 1 learner learner 28 Oct 28 01:47 tools/bin/backup

$ tools/bin/backup
Backing up
```

- **`backup.sh`** is a script: its first line, `#!/bin/sh`, says which program runs it, and [[scripting-basics]] covers the rest. Its mode is **`-rw-r--r--`**, so nobody can run it.
- Like `cp`, `install` needs the directory to exist: **`No such file or directory`**. **`-D`** makes every directory leading to the file.
- The copy is **`-rwxr-xr-x`**, 755, although the original was 644. `install` gives every file 755 unless you say otherwise, because it is mostly used for programs. It runs, and prints **`Backing up`**.

`-m` sets the mode, and `-d` makes directories:

```console runnable
$ install -D -m 640 note.txt tools/etc/backup.conf

$ install -d -m 700 tools/var/backup

$ stat -c '%a %n' tools tools/bin tools/bin/backup tools/etc/backup.conf tools/var tools/var/backup
755 tools
755 tools/bin
755 tools/bin/backup
640 tools/etc/backup.conf
755 tools/var
700 tools/var/backup
```

- **`-m 640`** sets the mode the way `chmod` does: **`640`** for a settings file, which nobody needs to run and others need not read.
- **`-d`** treats every argument as a directory to make, like `mkdir -p`. The mode goes on the directories you name, **`tools/var/backup`** **`700`**; the ones made on the way, like `tools/var`, are **`755`**, as are those `-D` makes.

`-o` and `-g` set the owner and group, so one `install` does what `cp`, `chown` and `chmod` do together. Giving a file to root needs root:

```console runnable
$ sudo install -o root -g root -m 755 backup.sh /usr/local/bin/backup

$ ls -l /usr/local/bin/backup
-rwxr-xr-x 1 root root 28 Oct 28 01:47 /usr/local/bin/backup

$ backup
Backing up

$ sudo rm /usr/local/bin/backup
```

**`/usr/local/bin/backup`** belongs to **`root root`**, mode 755. This module's lesson The filesystem hierarchy showed that `/usr/local/bin` is where an administrator's own programs go, and it is on the search path, so **`backup`** runs by its name alone. `sudo rm` takes it away again.

### Replacing a program that is running

`install` also replaces a file differently from `cp`, which matters when the file is a program that is running. Copy `sleep`, a program that waits as many seconds as you give it, under a name of its own, and start it in the background:

```console runnable
$ install /usr/bin/sleep tools/bin/nap

$ tools/bin/nap 300 &
[1] 11143

$ ls -i tools/bin/nap
664689 tools/bin/nap

$ cp /usr/bin/sleep tools/bin/nap
cp: cannot create regular file 'tools/bin/nap': Text file busy

$ install /usr/bin/sleep tools/bin/nap

$ ls -i tools/bin/nap
664690 tools/bin/nap

$ kill %1

$ jobs
[1]+  Terminated                 tools/bin/nap 300
```

- **`&`** runs `nap 300` in the background and gives you the prompt back at once. **`[1]`** is its job number, and **`11143`** its process ID; [[processes]] covers jobs.
- **`cp`** opens the existing file and writes the new contents into it. Linux does not let anything write into a program while it runs, and says **`Text file busy`**.
- **`install`** removes the old name first and writes a new file in its place: **`ls -i`** shows a new inode, **`664690`**. The running `nap` keeps the old file, which the system frees when the last program using it ends; the next `tools/bin/nap` starts the new one.
- **`kill %1`** stops job 1, and **`jobs`** shows it **`Terminated`**.

Package managers replace files in a third way, the way the next section ends with.

## Moving inside one filesystem and across two

[[getting-started]] said a move inside one filesystem is instant. See why, with a 20 MiB file:

```console runnable
$ head -c 20M /dev/zero > big.bin

$ ls -i big.bin
664689 big.bin

$ mv -v big.bin moved.bin
renamed 'big.bin' -> 'moved.bin'

$ ls -i moved.bin
664689 moved.bin
```

`head -c 20M /dev/zero` writes 20 MiB of zero bytes, a file with real blocks, not holes. Its inode, **`664689`**, is the number `nap`'s old file had: the system freed that file when `nap` ended, and gave its number to the next new one. `mv -v` says **`renamed`**, and the inode is the same, **`664689`**: the same file, under a new name in the directory. Nothing of its data was read or written, so 20 GB would move as fast. The sandbox has a second filesystem:

```console runnable
$ df -h . /dev/shm
Filesystem      Size  Used Avail Use% Mounted on
overlay         224G   23G  190G  11% /
shm              64M     0   64M   0% /dev/shm

$ stat -c '%d %n' . /dev/shm
122 .
165 /dev/shm

$ stat -f -c '%T %n' . /dev/shm
overlayfs .
tmpfs /dev/shm
```

- **`df`**, *disk free*, shows the filesystem each path is on, its size and how full it is; [[disks-and-filesystems]] covers it. The working directory is on **`overlay`**, mounted on **`/`**, the sandbox's own disk. **`/dev/shm`** is a filesystem of its own, **`64M`**. Your sizes differ.
- **`%d`** is the number of the device a file is on: **`122`** and **`165`**, two filesystems.
- **`stat -f`** reports on the filesystem rather than the file, and **`%T`** is its type. `/dev/shm` is **`tmpfs`**, a filesystem kept in memory.

Move the file there and back:

```console runnable
$ mv -v moved.bin /dev/shm/
copied 'moved.bin' -> '/dev/shm/moved.bin'
removed 'moved.bin'

$ ls -i /dev/shm/moved.bin
5 /dev/shm/moved.bin

$ mv -v /dev/shm/moved.bin .
copied '/dev/shm/moved.bin' -> './moved.bin'
removed '/dev/shm/moved.bin'
```

A name in a directory can only point at a file on the same filesystem, so `mv` cannot rename here. It copies the file, all 20 MiB, then deletes the original: **`copied`**, then **`removed`**. The result is a new file, inode **`5`** on the tmpfs. The time this takes grows with the file, and `mv` keeps the mode, times and, where it can, the owner, as `cp -a` does. A directory moves the same way:

```console runnable
$ mv -v docs /dev/shm/
created directory '/dev/shm/docs'
copied 'docs/plan.txt' -> '/dev/shm/docs/plan.txt'
copied 'docs/budget.txt' -> '/dev/shm/docs/budget.txt'
copied 'docs/team.txt' -> '/dev/shm/docs/team.txt'
removed 'docs/team.txt'
removed 'docs/plan.txt'
removed 'docs/budget.txt'
removed directory 'docs'

$ mv -v /dev/shm/docs .
created directory './docs'
copied '/dev/shm/docs/plan.txt' -> './docs/plan.txt'
copied '/dev/shm/docs/budget.txt' -> './docs/budget.txt'
copied '/dev/shm/docs/team.txt' -> './docs/team.txt'
removed '/dev/shm/docs/team.txt'
removed '/dev/shm/docs/budget.txt'
removed '/dev/shm/docs/plan.txt'
removed directory '/dev/shm/docs'
```

`mv` copies the whole tree first, and deletes the originals only after every copy is made. That order matters when there is not room for the copy:

```console runnable
$ head -c 100M /dev/zero > big.bin

$ mv big.bin /dev/shm/
mv: error writing '/dev/shm/big.bin': No space left on device

$ ls -l big.bin /dev/shm/big.bin
-rw------- 1 learner learner  67108864 Oct 28 01:48 /dev/shm/big.bin
-rw-r--r-- 1 learner learner 104857600 Oct 28 01:48 big.bin

$ rm big.bin /dev/shm/big.bin
```

100 MiB does not fit in 64M, and `mv` stops with **`No space left on device`**. The original is whole, **`104857600`** bytes. But the copy it gave up on is still on the other side: **`67108864`** bytes, the 64 MiB that fit, with mode **`-rw-------`**, because `mv` keeps a copy private until it is finished and never got that far. A failed move across filesystems leaves you a partial file to delete.

### Replacing a file in one step

Inside one filesystem, a rename is *atomic*: at every moment the name means the old file or the new one, never something between.

```console runnable
$ printf 'port=8080\n' > app.conf

$ printf 'port=9090\n' > app.conf.new

$ mv app.conf.new app.conf

$ cat app.conf
port=9090
```

A program that opens `app.conf` while this happens reads the whole old file or the whole new one. Had you written into `app.conf` with `>`, it could have read the file half-written, or empty. So to replace a file something else reads, write the new version beside it, in the same directory so it is on the same filesystem, and `mv` it into place. That is the package managers' way: `dpkg` writes each new file it installs as `NAME.dpkg-new`, then renames it over `NAME`.

**`--exchange`** swaps two names in one step:

```console runnable
$ echo 'old site' > live.txt

$ echo 'new site' > next.txt

$ mv --exchange live.txt next.txt

$ cat live.txt next.txt
new site
old site
```

**`live.txt`** now holds **`new site`**, and **`next.txt`** the old one, with no moment when either name was missing. It came with GNU coreutils 9.5, works only inside one filesystem that supports it, and wants `-T` when the two are directories.

## Saying where a copy goes: -t and --parents

```console runnable
$ mkdir collected

$ cp -t collected note.txt kept.txt

$ ls collected
kept.txt  note.txt

$ cp --parents tools/etc/backup.conf collected

$ find collected
collected
collected/tools
collected/tools/etc
collected/tools/etc/backup.conf
collected/kept.txt
collected/note.txt
```

- **`-t collected`**, *target directory*, names where the copies go first, so every other argument is something to copy. That helps when the list of files comes from another command, as with `find` in this module's lesson Finding files. `mv -t` does the same.
- **`--parents`** keeps the source's path under the destination: **`collected/tools/etc/backup.conf`**, with the two directories made on the way. `find collected` lists the whole tree.

`cp` can also make links instead of copies: **`-l`** a hard link and **`-s`** a symbolic link. This module's next lesson, Links and inodes, explains both.

```quiz
id: copy-rp-links
question: "A tree holds report.pdf and latest.pdf, two names for one file: ls -li shows one inode number for both and the link count 2. You copy the tree with cp -rp. What is true in the copy?"
options:
  - text: "report.pdf and latest.pdf are two files, with the same contents and times, and link count 1 each"
    correct: true
  - "They are one file with two names, as in the original"
  - "latest.pdf is a symbolic link to report.pdf"
  - "They have today's time, since -p keeps only the mode"
explanation: "-p keeps the mode, owner and times, but not hard links, so cp -rp copies the one file once for each name. --preserve=links keeps them, and -a includes it."
```

```quiz
id: copy-install-mode
question: "deploy.sh has mode 644, and /srv/app exists. You run  install deploy.sh /srv/app/deploy . What mode does /srv/app/deploy get?"
options:
  - "644, the mode of deploy.sh"
  - text: "755"
    correct: true
  - "644 less the umask"
  - "600, until you set one with chmod"
explanation: "install gives every file rwxr-xr-x, 755, unless -m sets another mode, whatever the original had. That suits a program, and is wrong for a settings file or a secret: install those with -m 640 or -m 600."
```

```quiz
id: copy-mv-no-room
question: "You run  mv film.mkv /media/usb/  and it stops with No space left on device. The USB stick is a different filesystem from your home. What is left?"
options:
  - text: "film.mkv, whole, where it was, and a partial copy of it on the USB stick"
    correct: true
  - "Nothing on either side: the file was lost"
  - "film.mkv where it was, and nothing on the USB stick, since mv cleans up"
  - "Part of film.mkv in each place"
explanation: "Across filesystems, mv copies the file and deletes the original only once the copy is complete. When the copy fails, the original is untouched, but the part already written stays on the other filesystem until you delete it."
```

```mistakes
- **Backing up with `cp -r`.** It gives every copy today's time and copies one file once for each of its names. Use `cp -a`.
- **Expecting `cp -p` to keep owners.** Only root can give a file to another user; run by you, `-p` makes you the owner without a word.
- **Copying over a running program.** `cp` writes into the file and fails with `Text file busy`. Use `install`, or write a new file and `mv` it into place.
- **Forgetting `-m` with `install`.** Every file gets 755, settings files and secrets too.
- **Taking every `mv` for a rename.** Across filesystems it is a copy: it takes time, needs room on the other side, and leaves a partial file when it fails.
- **Writing in place a file that something reads.** A reader can see it half-written. Write the new version beside it and `mv` it over.
- **Trusting `-u` to find every change.** It compares modification times only.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/files-and-directories/copying-in-depth`.

```task
id: copy-mirror
title: A copy that is the same tree
goal: |
  `~/lab/files-and-directories/copying-in-depth/album` holds photos from 2025, a symbolic link `latest` to its `2025` directory, and `best.jpg`, a second name for `2025/beach.jpg`. Copy it to `~/lab/files-and-directories/copying-in-depth/album-copy` so that every file keeps its modification time, `latest` stays a symbolic link, and `best.jpg` and `2025/beach.jpg` stay two names for one file. Leave `album` where it is.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/copying-in-depth
  cd /home/learner/lab/files-and-directories/copying-in-depth && rm -rf album album-copy && mkdir -p album/2025 && printf 'beach\n' > album/2025/beach.jpg && printf 'hike\n' > album/2025/hike.jpg && printf 'Summer 2025\n' > album/notes.txt && ln album/2025/beach.jpg album/best.jpg && ln -s 2025 album/latest && touch -d '2025-08-14 10:00' album/2025/beach.jpg && touch -d '2025-09-02 16:30' album/2025/hike.jpg && touch -d '2025-12-31 23:00' album/notes.txt
hints:
  - '`cp -r` copies the tree, but gives every copy the time it was made, and copies `best.jpg` and `2025/beach.jpg` as two files.'
  - '`-p` keeps the times, but not the two names for one file.'
  - 'One option keeps all of it: it is `-dR --preserve=all`.'
checks:
  - name: album-copy/latest is a symbolic link to 2025, and album is still there
    run: cd /home/learner/lab/files-and-directories/copying-in-depth && stat -c %N album/latest album-copy/latest
    expect: |
      'album/latest' -> '2025'
      'album-copy/latest' -> '2025'
  - name: the copies keep their modification times
    run: cd /home/learner/lab/files-and-directories/copying-in-depth/album-copy && for f in 2025/beach.jpg 2025/hike.jpg notes.txt; do echo "$f $(stat -c %y "$f" | cut -c1-16)"; done
    expect: |
      2025/beach.jpg 2025-08-14 10:00
      2025/hike.jpg 2025-09-02 16:30
      notes.txt 2025-12-31 23:00
  - name: best.jpg and 2025/beach.jpg are one file in the copy
    run: cd /home/learner/lab/files-and-directories/copying-in-depth/album-copy && a=$(stat -c %i best.jpg) && b=$(stat -c %i 2025/beach.jpg) && if [ "$a" = "$b" ]; then echo one file; else echo two files; fi
    expect: one file
solution: |
  cd ~/lab/files-and-directories/copying-in-depth
  cp -a album album-copy
  ls -li album-copy
```

```task
id: copy-update
title: Bring a backup up to date
goal: |
  `~/lab/files-and-directories/copying-in-depth/notes` holds this week's notes, and `notes-backup` an older copy of them. Since the backup was made, `monday.txt` was rewritten in `notes`, `wednesday.txt` was added to `notes`, and someone fixed a typo in `notes-backup/tuesday.txt`. Copy into `notes-backup` only the files that are missing there or older there than in `notes`, so the fix survives, and keep the modification time of every file you copy.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/copying-in-depth
  cd /home/learner/lab/files-and-directories/copying-in-depth && rm -rf notes notes-backup && mkdir notes notes-backup && echo 'Monday, second draft' > notes/monday.txt && echo 'Tuesday' > notes/tuesday.txt && echo 'Wednesday' > notes/wednesday.txt && echo 'Monday, first draft' > notes-backup/monday.txt && echo 'Tuesday, typo fixed' > notes-backup/tuesday.txt
  cd /home/learner/lab/files-and-directories/copying-in-depth && touch -d '2026-02-02 18:00' notes/monday.txt && touch -d '2026-02-03 09:00' notes/tuesday.txt && touch -d '2026-02-04 09:00' notes/wednesday.txt && touch -d '2026-02-02 09:00' notes-backup/monday.txt && touch -d '2026-02-03 20:00' notes-backup/tuesday.txt
hints:
  - '`-u` copies a file only when the destination is missing or older than the source.'
  - 'On its own, `-u` gives each copy the time it was made; add `-p`, or use `-a`.'
  - '`ls -l --full-time notes notes-backup` shows which side is newer, file by file.'
checks:
  - name: notes-backup/monday.txt is the second draft, with its time
    run: f=/home/learner/lab/files-and-directories/copying-in-depth/notes-backup/monday.txt; cat "$f" && stat -c %y "$f" | cut -c1-16
    expect: |
      Monday, second draft
      2026-02-02 18:00
  - name: wednesday.txt was added, with its time, and tuesday.txt keeps the fix
    run: cd /home/learner/lab/files-and-directories/copying-in-depth/notes-backup && cat wednesday.txt && stat -c %y wednesday.txt | cut -c1-16 && cat tuesday.txt
    expect: |
      Wednesday
      2026-02-04 09:00
      Tuesday, typo fixed
solution: |
  cd ~/lab/files-and-directories/copying-in-depth
  cp -auv notes/* notes-backup/
  cat notes-backup/tuesday.txt
```

```task
id: copy-install
title: Lay out a program's files
goal: |
  `~/lab/files-and-directories/copying-in-depth/release` holds a program, `greet`, and its settings, `greet.conf`. Under `~/lab/files-and-directories/copying-in-depth/stage`, which does not exist yet, lay them out as a package would:

  - `stage/usr/local/bin/greet`, a copy of `greet` that anyone can run: mode 755.
  - `stage/etc/greet/greet.conf`, a copy of `greet.conf` that its owner can read and write, its group can read, and others cannot touch: mode 640.
  - `stage/var/lib/greet`, an empty directory only its owner can use: mode 700.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/copying-in-depth
  cd /home/learner/lab/files-and-directories/copying-in-depth && rm -rf release stage && mkdir release && printf '#!/bin/sh\necho "Hello from greet"\n' > release/greet && printf 'greeting=Hello\n' > release/greet.conf && chmod 644 release/greet && chmod 664 release/greet.conf
hints:
  - '`install -D` makes the directories leading to the file it copies.'
  - '`install` gives every file mode 755 unless `-m` says otherwise.'
  - '`install -d -m 700` makes a directory with that mode.'
checks:
  - name: the three have modes 755, 640 and 700
    run: cd /home/learner/lab/files-and-directories/copying-in-depth/stage && stat -c '%a %n' usr/local/bin/greet etc/greet/greet.conf var/lib/greet
    expect: |
      755 usr/local/bin/greet
      640 etc/greet/greet.conf
      700 var/lib/greet
  - name: greet and greet.conf are copies of the ones in release, and greet runs
    run: cd /home/learner/lab/files-and-directories/copying-in-depth && cmp release/greet stage/usr/local/bin/greet && cmp release/greet.conf stage/etc/greet/greet.conf && stage/usr/local/bin/greet
    expect: Hello from greet
  - name: stage/var/lib/greet is an empty directory
    run: cd /home/learner/lab/files-and-directories/copying-in-depth/stage && test -d var/lib/greet && ls -A var/lib/greet | wc -l
    expect: "0"
solution: |
  cd ~/lab/files-and-directories/copying-in-depth
  install -D -m 755 release/greet stage/usr/local/bin/greet
  install -D -m 640 release/greet.conf stage/etc/greet/greet.conf
  install -d -m 700 stage/var/lib/greet
  stat -c '%a %n' stage/usr/local/bin/greet stage/etc/greet/greet.conf stage/var/lib/greet
```
