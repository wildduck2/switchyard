---
id: links-and-inodes
title: Links and inodes
summary: "A file is an inode, and a name in a directory is only a way to reach it. Read an inode with stat, give one file a second name with ln, and see why rm removes a name rather than a file; make symbolic links with ln -s, and predict what each kind does when its target is renamed, moved, deleted or replaced; follow a chain of links with readlink and realpath, take paths apart with basename and dirname, and merge duplicate files with hardlink."
minutes: 45
objectives:
  - Say what an inode holds and what a directory holds, and read an inode's number and link count with `ls -i` and `stat`
  - Give a file a second name with `ln` and `link`, remove one with `rm` and `unlink`, and say when the file itself goes
  - Name the three things a hard link cannot do, and why `sed -i` and many editors split two hard links apart
  - Make symbolic links with `ln -s`, relative or absolute, point them somewhere else with `ln -sfn`, and recognise a broken one
  - Predict what a hard link and a symbolic link each do when the target is renamed, moved, deleted or replaced
  - Follow a chain of links with `readlink` and `realpath`, and take a path apart with `basename` and `dirname`
  - Find identical files and turn them into hard links with `hardlink`
sources:
  - title: "GNU coreutils: ln invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/ln-invocation.html
  - title: "GNU coreutils: realpath invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/realpath-invocation.html
  - title: "inode(7)"
    url: https://man7.org/linux/man-pages/man7/inode.7.html
  - title: "symlink(7)"
    url: https://man7.org/linux/man-pages/man7/symlink.7.html
  - title: "hardlink(1)"
    url: https://man7.org/linux/man-pages/man1/hardlink.1.html
  - title: "Linux kernel documentation: /proc/sys/fs"
    url: https://docs.kernel.org/admin-guide/sysctl/fs.html
resources:
  - title: "path_resolution(7)"
    url: https://man7.org/linux/man-pages/man7/path_resolution.7.html
    kind: docs
    note: "How the kernel turns a path into an inode, one name at a time, following symbolic links on the way, and the limit on how many it follows."
---

## A name and an inode

Every file has an *inode*, a record the filesystem keeps for it, and a number that picks it out. Make a file and look:

```console runnable
$ mkdir -p ~/lab/files-and-directories/links-and-inodes

$ cd ~/lab/files-and-directories/links-and-inodes

$ echo 'Rent 900' > budget.txt

$ ls -i budget.txt
98838 budget.txt

$ stat budget.txt
  File: budget.txt
  Size: 9         	Blocks: 8          IO Block: 4096   regular file
Device: 0,122	Inode: 98838       Links: 1
Access: (0644/-rw-r--r--)  Uid: ( 1000/ learner)   Gid: ( 1000/ learner)
Access: 2026-10-28 02:00:56.538738007 +0000
Modify: 2026-10-28 02:00:56.538738007 +0000
Change: 2026-10-28 02:00:56.538738007 +0000
 Birth: 2026-10-28 02:00:56.538738007 +0000
```

**`ls -i`** prints the inode number in front of the name: **`98838`**. Your numbers differ. This module's lesson Listing in depth read every line of `stat`; three of them matter here:

- **`Inode: 98838`** is the number. It is unique on its filesystem, and only there.
- **`Device: 0,122`** is the filesystem the inode belongs to. A file is known by its device and its inode number together.
- **`Links: 1`** is how many names the file has.

The inode holds everything `stat` shows except the name: the type, the mode, the owner and group, the size, the times, the link count, and where on the disk the data is. The name is in the directory. A directory is a list of names, each with the inode number it stands for:

```figure inode-links
A directory, site, is a list of names, each with an inode number: index.html and home.html both have 664650, and start.html has 664651. Inode 664650 is the file: its type, a regular file, its mode 0644 and owner learner, its size of 8 bytes, its access, modification and change times, its link count of 2, and where its data is on the disk. Its data blocks hold Welcome. Inode 664651 is a symbolic link with a link count of 1, and all it holds is the name index.html, which is looked up in site again. A hard link is another name for an inode, on the same filesystem; rm takes away one name, and the file goes when no name is left. A symbolic link is a file of its own that holds a name; move or delete the target, and the link points at nothing.
```

A filesystem makes a fixed number of inodes, and every file takes one:

```console runnable
$ df -i . /dev/shm
Filesystem       Inodes  IUsed    IFree IUse% Mounted on
overlay        14966784 571057 14395727    4% /
shm              252489      1   252488    1% /dev/shm
```

**`df -i`** counts inodes instead of space: **`Inodes`** made, **`IUsed`** and **`IFree`**. A disk full of tiny files can run out of inodes while it still has space, and then no new file can be made; [[disks-and-filesystems]] covers how a filesystem sets the number.

Directories have inodes too, and their names in the listing are links like any other:

```console runnable
$ mkdir -p site/v1 site/v2

$ ls -ai site
98959 .  98835 ..  98960 v1  98961 v2

$ ls -di site site/v1/..
98959 site  98959 site/v1/..

$ stat -c '%h %n' site site/v1
4 site
2 site/v1
```

- **`.`** in `site` has `site`'s own number, **`98959`**, and **`..`** its parent's.
- **`-d`** shows a directory itself rather than what is in it. **`site`** and **`site/v1/..`** are the same inode: `..` in `v1` is a name for `site`.
- **`%h`** is the link count. `site` has **`4`** names: `site` in this directory, its own `.`, and the `..` in each of `v1` and `v2`. `v1` has **`2`**: `v1` and its `.`. A directory's link count is 2 plus the number of directories in it, which is what listing-in-depth's 4 for `photos` was. Directories that come with this sandbox's own files can show 1 instead, because of how its overlay filesystem works.

## Hard links: ln

**`ln`**, *link*, gives a file another name. The new name is a *hard link*:

```console runnable
$ ln budget.txt household.txt

$ ls -li
total 12
98838 -rw-r--r-- 2 learner learner    9 Oct 28 02:00 budget.txt
98838 -rw-r--r-- 2 learner learner    9 Oct 28 02:00 household.txt
98959 drwxr-xr-x 4 learner learner 4096 Oct 28 02:00 site
```

Both names show inode **`98838`** and link count **`2`**: one file, two names. `ln` copied nothing; it wrote a second name for the same inode into the directory. A change through one name is a change to the file:

```console runnable
$ echo 'Food 300' >> household.txt

$ cat budget.txt
Rent 900
Food 300
```

Neither name is the original. Delete the first one:

```console runnable
$ rm budget.txt

$ ls -li
total 8
98838 -rw-r--r-- 1 learner learner   18 Oct 28 02:00 household.txt
98959 drwxr-xr-x 4 learner learner 4096 Oct 28 02:00 site

$ cat household.txt
Rent 900
Food 300

$ ln -v household.txt budget.txt
'budget.txt' => 'household.txt'

$ ls -li
total 12
98838 -rw-r--r-- 2 learner learner   18 Oct 28 02:00 budget.txt
98838 -rw-r--r-- 2 learner learner   18 Oct 28 02:00 household.txt
98959 drwxr-xr-x 4 learner learner 4096 Oct 28 02:00 site
```

**`rm`** removes a name, not a file: the link count went down to **`1`**, and the data is still there under `household.txt`. The system frees a file's inode and blocks only when its link count reaches 0 and no running program has it open. `ln -v` names what it made, **`'budget.txt' => 'household.txt'`**, and the count is 2 again.

`link` and `unlink` are the bare forms, with no options:

```console runnable
$ link budget.txt third.txt

$ stat -c '%h %n' budget.txt
3 budget.txt

$ find . -samefile budget.txt
./third.txt
./household.txt
./budget.txt

$ unlink third.txt

$ stat -c '%h %n' budget.txt
2 budget.txt

$ unlink site
unlink: cannot unlink 'site': Is a directory
```

- **`link`** makes one hard link, and the count goes to **`3`**.
- **`find . -samefile budget.txt`** lists every name under `.` for the same inode. A link count tells you how many names there are; only a search finds where they are. This module's lesson Finding files covers `find`.
- **`unlink`** removes exactly one name, a file's, and never a directory: **`Is a directory`**.

### What a hard link cannot do

```console runnable
$ ln budget.txt /dev/shm/budget.txt
ln: failed to create hard link '/dev/shm/budget.txt' => 'budget.txt': Invalid cross-device link

$ ln site site-link
ln: site: hard link not allowed for directory

$ ls -l /etc/passwd
-rw-r--r-- 1 root root 890 Oct 18 14:35 /etc/passwd

$ ln /etc/passwd passwd-link
ln: failed to create hard link 'passwd-link' => '/etc/passwd': Operation not permitted

$ cat /proc/sys/fs/protected_hardlinks
1
```

- **Not across filesystems.** A directory entry holds an inode number, and that number means something only on its own filesystem. `/dev/shm` is another one, so **`Invalid cross-device link`**.
- **Not to a directory.** A second name for a directory could make a loop that programs walking the tree would never leave, so Linux refuses: **`hard link not allowed for directory`**. Directories get their extra names, `.` and `..`, from the filesystem alone.
- **Not to a file you could not change.** `/etc/passwd` is root's, and you can read it but not write it, so **`Operation not permitted`**. **`protected_hardlinks`** is **`1`**: you can hard-link only a file you own, or one you can read and write. Without it, a user could keep a name of their own for a root file, such as an old version of a program that the administrator has upgraded to fix a security hole.

### Programs that replace a file

A hard link stays in step only while every program writes into the same file. Many do not:

```console runnable
$ sed -i 's/900/950/' budget.txt

$ ls -li budget.txt household.txt
98962 -rw-r--r-- 1 learner learner 18 Oct 28 02:00 budget.txt
98838 -rw-r--r-- 1 learner learner 18 Oct 28 02:00 household.txt

$ cat budget.txt household.txt
Rent 950
Food 300
Rent 900
Food 300
```

**`sed -i`** edits a file in place, which [[text-processing]] covers. It writes the edited text to a new file and renames it over `budget.txt`, the way the lesson Copying in depth replaced `app.conf`. So `budget.txt` is now a new inode, **`98962`**, with **`950`**, and `household.txt` is the old one, still **`900`**. Both counts are back to 1. Many editors save the same way. To join the two names again, **`ln -f`** replaces a name that exists:

```console runnable
$ ln -f budget.txt household.txt

$ ls -li budget.txt household.txt
98962 -rw-r--r-- 2 learner learner 18 Oct 28 02:00 budget.txt
98962 -rw-r--r-- 2 learner learner 18 Oct 28 02:00 household.txt
```

`household.txt` is a name for **`98962`** again, and the old `900` file, with no name left, is gone. The order matters: `ln -f` makes the second name point at the first's file, so the first must be the one you want to keep.

## Symbolic links: ln -s

**`ln -s`** makes a *symbolic link*, or *symlink*: a small file of its own that holds a name.

```console runnable
$ ln -s budget.txt current.txt

$ ls -li budget.txt current.txt
98962 -rw-r--r-- 2 learner learner 18 Oct 28 02:00 budget.txt
98838 lrwxrwxrwx 1 learner learner 10 Oct 28 02:00 current.txt -> budget.txt

$ cat current.txt
Rent 950
Food 300

$ readlink current.txt
budget.txt

$ stat current.txt | head -3
  File: current.txt -> budget.txt
  Size: 10        	Blocks: 0          IO Block: 4096   symbolic link
Device: 0,122	Inode: 98838       Links: 1
```

- **`current.txt`** has its own inode, **`98838`**, the number the old `900` file had, free again. Its type is **`l`**, and `ls -l` shows what it holds after **`->`**.
- Its size, **`10`**, is the length of the name **`budget.txt`**. It takes **`0`** blocks: a name this short fits inside the inode.
- Its mode is always **`rwxrwxrwx`**, and means nothing. What you may do through a link is decided by the target's mode.
- **`cat current.txt`** reads `budget.txt`: most commands *follow* a link to what it names. **`readlink`** prints the name it holds.

Commands that report on files show the link itself unless told to follow it:

```console runnable
$ stat -L -c '%i %F %n' current.txt
98962 regular file current.txt

$ ls -lL current.txt
-rw-r--r-- 2 learner learner 18 Oct 28 02:00 current.txt
```

**`-L`** follows the link: `stat -L` reports the target's inode, **`98962`**, a **`regular file`**, and `ls -lL` shows its mode, link count and size. **`%F`** is the file's type in words.

### A link whose target is gone

A symbolic link holds a name, and finds the file by that name each time it is used. Rename the target:

```console runnable
$ mv budget.txt budget-2026.txt

$ ls -l current.txt
lrwxrwxrwx 1 learner learner 10 Oct 28 02:00 current.txt -> budget.txt

$ cat current.txt
cat: current.txt: No such file or directory

$ file current.txt
current.txt: broken symbolic link to budget.txt

$ test -e current.txt; echo $?
1

$ test -L current.txt; echo $?
0

$ mv budget-2026.txt budget.txt

$ cat current.txt
Rent 950
Food 300
```

- The link still holds **`budget.txt`**, and nothing has that name now, so the link is *broken*, or *dangling*. `cat` follows it and finds **`No such file or directory`**, though `ls` lists the link.
- **`file`** says **`broken symbolic link to budget.txt`**.
- **`test -e`** asks whether a path exists, following links, and answers no, exit status **`1`**. **`test -L`** asks whether the path is a symbolic link, and answers yes, **`0`**. [[scripting-basics]] covers `test`.
- Give the target its name back, and the link works again: it never knew the file, only the name.

### Where a relative link points

A link's name is looked up from the directory the link is in, not from where you ran `ln`:

```console runnable
$ mkdir -p project/data project/links

$ echo 'colour=blue' > project/data/settings.conf

$ ln -s settings.conf project/links/wrong

$ ln -s ../data/settings.conf project/links/rel

$ ln -sr project/data/settings.conf project/links/auto

$ ln -s "$PWD/project/data/settings.conf" project/links/abs

$ ls -l project/links
total 4
lrwxrwxrwx 1 learner learner 83 Oct 28 02:00 abs -> /home/learner/lab/files-and-directories/links-and-inodes/project/data/settings.conf
lrwxrwxrwx 1 learner learner 21 Oct 28 02:00 auto -> ../data/settings.conf
lrwxrwxrwx 1 learner learner 21 Oct 28 02:00 rel -> ../data/settings.conf
lrwxrwxrwx 1 learner learner 13 Oct 28 02:00 wrong -> settings.conf

$ cat project/links/wrong
cat: project/links/wrong: No such file or directory

$ cat project/links/rel project/links/auto project/links/abs
colour=blue
colour=blue
colour=blue
```

- **`wrong`** holds `settings.conf`, which means `project/links/settings.conf`, and there is no such file. `ln -s` stores the name exactly as you typed it, and does not check it.
- **`rel`** holds **`../data/settings.conf`**: up from `links` to `project`, then into `data`.
- **`-r`**, *relative*, works that path out for you: you name the target from where you are, and **`auto`** holds the same **`../data/settings.conf`**.
- **`abs`** holds an absolute path. **`$PWD`** is the shell's working directory, so the link holds the whole of **`/home/learner/lab/…/settings.conf`**, 83 bytes.

Move the whole project:

```console runnable
$ mv project project-old

$ cat project-old/links/rel
colour=blue

$ cat project-old/links/abs
cat: project-old/links/abs: No such file or directory
```

The relative link moved with its target, and **`../data/settings.conf`** still leads there. The absolute one still names `/home/learner/lab/…/project/data/settings.conf`, which is gone. A relative link survives moving the tree it is in; an absolute link survives moving the link itself, but not its target.

### Links to directories

A symbolic link can name a directory, and is how a "current version" is usually kept:

```console runnable
$ mkdir -p releases/v1 releases/v2

$ echo 1 > releases/v1/VERSION

$ echo 2 > releases/v2/VERSION

$ ln -s releases/v1 live

$ cat live/VERSION
1

$ ln -sf releases/v2 live

$ ls -l live releases/v1
lrwxrwxrwx 1 learner learner   11 Oct 28 02:00 live -> releases/v1

releases/v1:
total 4
-rw-r--r-- 1 learner learner  2 Oct 28 02:00 VERSION
lrwxrwxrwx 1 learner learner 11 Oct 28 02:00 v2 -> releases/v2
```

`-f` replaces a name that exists, so **`ln -sf releases/v2 live`** looks like it points `live` at `v2`. It does not: `live` still says **`releases/v1`**. `ln`, like `cp`, puts a new name *inside* a directory it is given as the last argument, and it follows `live` to the directory `releases/v1`. So it made **`releases/v1/v2`**, a link holding `releases/v2`, which from inside `v1` leads nowhere. Take it away, and use **`-n`**, which treats a link to a directory as a plain name:

```console runnable
$ rm releases/v1/v2

$ ln -sfn releases/v2 live

$ ls -l live
lrwxrwxrwx 1 learner learner 11 Oct 28 02:00 live -> releases/v2

$ cat live/VERSION
2

$ ls -l live/
total 4
-rw-r--r-- 1 learner learner 2 Oct 28 02:00 VERSION

$ rm live/
rm: cannot remove 'live/': Is a directory
```

- **`ln -sfn`** replaced `live` itself: **`live -> releases/v2`**, and `live/VERSION` says **`2`**. Use `-sfn` whenever you point a directory link somewhere new.
- A slash after a link's name means the directory it leads to. **`ls -l live`** shows the link, and **`ls -l live/`** what is in `v2`.
- **`rm live/`** names the directory, and `rm` will not delete one: **`Is a directory`**. **`rm live`**, without the slash, removes the link and leaves `v2` alone.

Inside a linked directory, the shell remembers the way you came:

```console runnable
$ ln -s /var/log logs

$ cd logs

$ pwd
/home/learner/lab/files-and-directories/links-and-inodes/logs

$ pwd -P
/var/log

$ cd -
/home/learner/lab/files-and-directories/links-and-inodes
```

**`pwd`** prints the path through the link, **`…/logs`**, and **`pwd -P`**, *physical*, the directory you are really in, **`/var/log`**. **`cd -`** goes back to the directory before, and prints it.

## Following links: readlink and realpath

The system is full of links. A link can name another link, and the kernel follows the chain to the end:

```console runnable
$ ls -l /usr/bin/editor /etc/alternatives/editor
lrwxrwxrwx 1 root root  9 Jun  3 22:46 /etc/alternatives/editor -> /bin/nano
lrwxrwxrwx 1 root root 24 Jun  3 22:46 /usr/bin/editor -> /etc/alternatives/editor

$ readlink /usr/bin/editor
/etc/alternatives/editor

$ readlink -f /usr/bin/editor
/usr/bin/nano

$ realpath /usr/bin/editor
/usr/bin/nano
```

- **`/usr/bin/editor`**, the command that opens this system's chosen editor, is a link to **`/etc/alternatives/editor`**, which is a link to **`/bin/nano`**. Debian and Ubuntu keep each choice of this kind as a link in `/etc/alternatives`; [[software-and-packages]] changes them.
- **`readlink`** prints one step, what the link holds.
- **`readlink -f`** and **`realpath`** follow every step and print the absolute path at the end: **`/usr/bin/nano`**, not `/bin/nano`, because `/bin` is a link too.

```console runnable
$ ls -l /bin /usr/bin/ls
lrwxrwxrwx 1 root root 7 Apr 20  2026 /bin -> usr/bin
lrwxrwxrwx 1 root root 5 Mar 30  2026 /usr/bin/ls -> gnuls

$ dpkg -S /usr/bin/ls /usr/bin/gnuls
coreutils-from-gnu: /usr/bin/ls
gnu-coreutils: /usr/bin/gnuls

$ ls -l /usr/lib/*/libz.so.1*
lrwxrwxrwx 1 root root     13 Aug 25 10:41 /usr/lib/aarch64-linux-gnu/libz.so.1 -> libz.so.1.3.1
-rw-r--r-- 1 root root 133544 Aug 25 10:41 /usr/lib/aarch64-linux-gnu/libz.so.1.3.1
```

Three common uses:

- **`/bin -> usr/bin`**: the old top-level directories are links into `/usr`, so scripts that name `/bin/sh` still work, as this module's lesson The filesystem hierarchy showed.
- **`/usr/bin/ls -> gnuls`**: on Ubuntu 26.04, `ls`, `cp` and the other basic commands are links. Package **`coreutils-from-gnu`** owns the links and **`gnu-coreutils`** the programs, so the system can switch every one of them to another implementation by installing a package that changes only the links.
- **`libz.so.1 -> libz.so.1.3.1`**: a program asks for a library by its major version, `libz.so.1`, and the link leads to the exact version installed. An upgrade installs a new file and moves the link. The glob `*` matches the directory named for the machine's architecture, here **`aarch64-linux-gnu`**.

`realpath` also works out paths that are not links:

```console runnable
$ realpath -e nope.txt
realpath: nope.txt: No such file or directory

$ realpath nope.txt
/home/learner/lab/files-and-directories/links-and-inodes/nope.txt

$ realpath --relative-to=/var /var/log/dpkg.log
log/dpkg.log

$ realpath logs
/var/log

$ realpath -s logs
/home/learner/lab/files-and-directories/links-and-inodes/logs
```

- With no option, `realpath` prints the absolute path of a name even when nothing has that name yet. **`-e`** requires that it exists, and fails if not.
- **`--relative-to=/var`** prints the path as seen from `/var`: **`log/dpkg.log`**.
- `realpath logs` follows the link, **`/var/log`**. **`-s`** follows no links and only makes the path absolute.

`readlink -f` does the same as plain `realpath`; `readlink -e` the same as `realpath -e`.

## Taking paths apart: basename and dirname

Scripts often need the name or the directory from a path:

```console runnable
$ basename /var/log/dpkg.log
dpkg.log

$ basename /var/log/dpkg.log .log
dpkg

$ dirname /var/log/dpkg.log
/var/log

$ dirname dpkg.log
.

$ basename -a /var/log/dpkg.log /etc/hostname
dpkg.log
hostname

$ basename -s .txt notes.txt plan.txt
notes
plan
```

- **`basename`** prints the last part, **`dpkg.log`**. A second argument is a suffix to take off: **`dpkg`**.
- **`dirname`** prints everything before the last part, **`/var/log`**. A name with no slash is in the working directory, so **`.`**.
- `basename` takes one path, unless **`-a`**, *all*, says each argument is a path, or **`-s`**, *suffix*, names the suffix and takes all the rest as paths.

Neither command looks at the disk; they only cut text at slashes.

## Merging duplicates: hardlink

**`hardlink`**, from util-linux, finds files with the same contents and turns them into hard links to one file, which frees the space the copies took. Make some copies:

```console runnable
$ mkdir photos

$ printf 'JPEG data\n' > photos/beach.jpg

$ touch -d '2025-08-14 10:00' photos/beach.jpg

$ cp -p photos/beach.jpg photos/beach-copy.jpg

$ cp photos/beach.jpg photos/beach-again.jpg

$ printf 'other\n' > photos/hike.jpg

$ ls -li photos
total 16
98982 -rw-r--r-- 1 learner learner 10 Oct 28 02:00 beach-again.jpg
98981 -rw-r--r-- 1 learner learner 10 Aug 14  2025 beach-copy.jpg
98980 -rw-r--r-- 1 learner learner 10 Aug 14  2025 beach.jpg
98983 -rw-r--r-- 1 learner learner  6 Oct 28 02:00 hike.jpg
```

Three files hold `JPEG data`: `beach.jpg`, `beach-copy.jpg`, made with `cp -p` so it keeps the time, and `beach-again.jpg`, made with plain `cp`, so it has today's.

```console runnable
$ hardlink -n -v photos
cannot initialize sha256 method, use 'memcmp' fallback
[DryRun] Linking /home/learner/lab/files-and-directories/links-and-inodes/photos/beach.jpg to /home/learner/lab/files-and-directories/links-and-inodes/photos/beach-copy.jpg (-10 B)
Mode:                     dry-run
Method:                   memcmp
Files:                    4
Linked:                   1 files
Compared:                 0 xattrs
Compared:                 1 files
Saved:                    10 B
Duration:                 0.000070 seconds

$ hardlink -v photos
cannot initialize sha256 method, use 'memcmp' fallback
Linking /home/learner/lab/files-and-directories/links-and-inodes/photos/beach.jpg to /home/learner/lab/files-and-directories/links-and-inodes/photos/beach-copy.jpg (-10 B)
Mode:                     real
Method:                   memcmp
Files:                    4
Linked:                   1 files
Compared:                 0 xattrs
Compared:                 1 files
Saved:                    10 B
Duration:                 0.000282 seconds

$ ls -li photos
total 16
98982 -rw-r--r-- 1 learner learner 10 Oct 28 02:00 beach-again.jpg
98980 -rw-r--r-- 2 learner learner 10 Aug 14  2025 beach-copy.jpg
98980 -rw-r--r-- 2 learner learner 10 Aug 14  2025 beach.jpg
98983 -rw-r--r-- 1 learner learner  6 Oct 28 02:00 hike.jpg
```

- **`cannot initialize sha256 method`**: `hardlink` would compare files by a checksum the kernel computes, and cannot get one in this sandbox, so it compares the bytes themselves, **`memcmp`**. The answer is the same.
- **`-n`**, *dry run*, changes nothing, and **`-v`** names each link it would make: **`Linking …/beach.jpg to …/beach-copy.jpg`**, meaning `beach-copy.jpg` becomes another name for `beach.jpg`'s file, saving **`10 B`**.
- By default, `hardlink` links only files whose mode, owner and modification time match as well as their contents. `beach-again.jpg` has a different time, so it is left alone.
- Without `-n` it does it: `beach.jpg` and `beach-copy.jpg` are now inode **`98980`**, with link count **`2`**.

```console runnable
$ hardlink -c -v photos
cannot initialize sha256 method, use 'memcmp' fallback
Linking /home/learner/lab/files-and-directories/links-and-inodes/photos/beach-again.jpg to /home/learner/lab/files-and-directories/links-and-inodes/photos/beach.jpg (-10 B)
Linking /home/learner/lab/files-and-directories/links-and-inodes/photos/beach-again.jpg to /home/learner/lab/files-and-directories/links-and-inodes/photos/beach-copy.jpg (-10 B)
Mode:                     real
Method:                   memcmp
Files:                    4
Linked:                   2 files
Compared:                 0 xattrs
Compared:                 1 files
Saved:                    10 B
Duration:                 0.000148 seconds

$ ls -li photos
total 16
98982 -rw-r--r-- 3 learner learner 10 Oct 28 02:00 beach-again.jpg
98982 -rw-r--r-- 3 learner learner 10 Oct 28 02:00 beach-copy.jpg
98982 -rw-r--r-- 3 learner learner 10 Oct 28 02:00 beach.jpg
98983 -rw-r--r-- 1 learner learner  6 Oct 28 02:00 hike.jpg
```

- **`-c`**, *content*, compares only the contents, so `beach-again.jpg` matches now.
- Among equal files, `hardlink` keeps the newest. `beach-again.jpg` has today's time, so its file stays, and `beach.jpg` and `beach-copy.jpg` become names for it: three names for **`98982`**, all with today's time. **`-O`**, *keep oldest*, keeps the oldest instead.
- It changed **`2 files`** but **`Saved`** only **`10 B`**: `beach.jpg` and `beach-copy.jpg` were one file already, so only one copy of the data was freed.

That is the catch: after `hardlink`, changing one name changes them all. Use it on files nobody edits, such as old backups and photo archives.

## Hard or symbolic

| | Hard link | Symbolic link |
|---|---|---|
| What it is | Another name for the same inode | A file of its own that holds a name |
| In `ls -li` | The same inode number, a link count above 1 | Type `l`, and `->` with the name it holds |
| Across filesystems | No | Yes |
| To a directory | No | Yes |
| Target renamed or moved | Still works: it is the file | Breaks |
| Target deleted | The file stays while a name is left | Breaks |
| Target replaced by a new file of the same name, as `sed -i` does | Still shows the old file | Shows the new file |
| Permissions | The file's own | Always `rwxrwxrwx`; the target's decide |

Use a symbolic link to point at whatever a name means now: a current version, a chosen program, a directory somewhere else. Use a hard link to keep the same data under two names on one filesystem without a second copy, as backup tools do. The lesson Copying in depth showed `cp -l` and `cp -s`, which make the two kinds instead of copies.

```quiz
id: link-rm-hard
question: "ls -li shows report.txt with link count 2. You run  rm report.txt . What happens to the file's data?"
options:
  - text: "It stays on the disk, reachable through the other name, and the link count is now 1"
    correct: true
  - "It is deleted, and the other name now leads nowhere"
  - "rm refuses, because the file has another name"
  - "It is moved to the other name's directory"
explanation: "A hard link is a name, and rm removes one name. The file goes only when its last name is removed and no program has it open. A symbolic link to report.txt, unlike the other hard link, would now be broken."
```

```quiz
id: link-sf-directory
question: "live is a symbolic link to releases/v1, a directory. You run  ln -sf releases/v2 live . What does live point at afterwards?"
options:
  - text: "Still releases/v1; ln made a new link called v2 inside releases/v1"
    correct: true
  - "releases/v2"
  - "Nothing; -f deleted it"
  - "ln fails, because live exists"
explanation: "ln follows live to the directory releases/v1 and puts the new link inside it, as cp does with a directory. -n treats live as a plain name, so ln -sfn releases/v2 live replaces the link itself."
```

```quiz
id: link-move-tree
question: "In ~/project, links/rel holds ../data/settings.conf and links/abs holds /home/learner/project/data/settings.conf. You run  mv ~/project ~/project-old . Which links still work?"
options:
  - text: "Only links/rel"
    correct: true
  - "Only links/abs"
  - "Both"
  - "Neither"
explanation: "A link's name is looked up each time it is used. ../data/settings.conf is worked out from the link's own directory, which moved with the target. The absolute path names a directory that no longer exists."
```

```mistakes
- **Taking a hard link for a copy.** It is the same file: a change through one name shows through every name.
- **Thinking `rm` deletes a file.** It removes a name. The data goes when the last name does and no program has the file open.
- **Expecting a hard link to stay in step.** `sed -i` and many editors write a new file and rename it, and the two names split. A symbolic link follows the name.
- **Writing a relative link's target from where you are.** It is looked up from the link's directory. Use `ln -sr`, or work the path out from there.
- **`ln -sf` on a link to a directory.** It puts a new link inside the directory. Use `ln -sfn`.
- **`rm link/` with a slash.** The slash names the directory the link leads to. `rm link` removes the link.
- **Hard links across filesystems or to directories.** Neither is allowed; use a symbolic link.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/files-and-directories/links-and-inodes`.

```task
id: link-rejoin
title: Join two names again
goal: |
  `~/lab/files-and-directories/links-and-inodes/config/app.conf` and `~/lab/files-and-directories/links-and-inodes/backup/app.conf` were one file with two names, until a tool rewrote `config/app.conf` as a new file. Make `backup/app.conf` a second name for `config/app.conf` again, so both names lead to one file with the new settings in it.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/links-and-inodes
  cd /home/learner/lab/files-and-directories/links-and-inodes && rm -rf config backup && mkdir config backup && printf 'port=8080\n' > backup/app.conf && printf 'port=9090\n' > config/app.conf && touch -d '2026-01-15 10:00' backup/app.conf && touch -d '2026-03-01 10:00' config/app.conf
hints:
  - '`ls -li config/app.conf backup/app.conf` shows two inode numbers, and which file is newer.'
  - '`ln -f TARGET NAME` replaces NAME with a new name for TARGET''s file.'
  - 'The file to keep is the first argument: the one with the new settings.'
checks:
  - name: config/app.conf and backup/app.conf are one file
    run: cd /home/learner/lab/files-and-directories/links-and-inodes && a=$(stat -c %i config/app.conf) && b=$(stat -c %i backup/app.conf) && if [ "$a" = "$b" ] && [ ! -L backup/app.conf ]; then echo one file; else echo two files; fi
    expect: one file
  - name: it holds the new settings and has two names
    run: cd /home/learner/lab/files-and-directories/links-and-inodes && cat backup/app.conf && stat -c %h config/app.conf
    expect: |
      port=9090
      2
solution: |
  cd ~/lab/files-and-directories/links-and-inodes
  ln -f config/app.conf backup/app.conf
  ls -li config/app.conf backup/app.conf
```

```task
id: link-repoint
title: Point a link at the new release
goal: |
  In `~/lab/files-and-directories/links-and-inodes/site`, the symbolic link `current` points at `releases/v1`. Point it at `releases/v2` instead, as a relative link, without leaving anything new inside `releases/v1`.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/links-and-inodes
  cd /home/learner/lab/files-and-directories/links-and-inodes && rm -rf site && mkdir -p site/releases/v1 site/releases/v2 && echo 1 > site/releases/v1/VERSION && echo 2 > site/releases/v2/VERSION && ln -s releases/v1 site/current
hints:
  - '`ln -sf` alone follows `current` into `releases/v1` and makes the new link there.'
  - '`-n` treats a link to a directory as a plain name.'
  - 'A relative target is looked up from `site`, where the link is: `releases/v2`.'
checks:
  - name: current holds releases/v2, and releases/v1 holds only VERSION
    run: cd /home/learner/lab/files-and-directories/links-and-inodes/site && readlink current && ls -A releases/v1
    expect: |
      releases/v2
      VERSION
  - name: current/VERSION reads 2
    run: cat /home/learner/lab/files-and-directories/links-and-inodes/site/current/VERSION
    expect: "2"
solution: |
  cd ~/lab/files-and-directories/links-and-inodes/site
  ln -sfn releases/v2 current
  ls -l current
```

```task
id: link-broken
title: Clear out broken links
goal: |
  `~/lab/files-and-directories/links-and-inodes/bin` holds a `README` and five symbolic links, some of them broken. Delete every broken link in `bin`, and nothing else.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/links-and-inodes
  cd /home/learner/lab/files-and-directories/links-and-inodes && rm -rf bin tools && mkdir bin tools && printf '#!/bin/sh\necho backup\n' > tools/backup.sh && printf '#!/bin/sh\necho notes\n' > tools/notes.sh && printf 'Programs for this lab\n' > bin/README
  cd /home/learner/lab/files-and-directories/links-and-inodes/bin && ln -s ../tools/backup.sh backup && ln -s ../tools/report.sh report && ln -s /opt/deploy/run deploy && ln -s ../tools/notes.sh notes && ln -s ../tools/sync-old.sh sync
hints:
  - '`ls -l bin` shows what each link holds; `file bin/*` says which ones are broken.'
  - 'A link is broken when nothing has the name it holds, looked up from `bin`.'
  - '`rm` on a link removes the link, not what it names.'
checks:
  - name: report, deploy and sync are gone
    run: cd /home/learner/lab/files-and-directories/links-and-inodes/bin && for f in report deploy sync; do if [ -e "$f" ] || [ -L "$f" ]; then echo "$f is still there"; fi; done; echo checked
    expect: checked
  - name: bin still holds README, and backup and notes as working links
    run: cd /home/learner/lab/files-and-directories/links-and-inodes/bin && LC_ALL=C ls -A && for f in backup notes; do test -L "$f" && test -e "$f" && echo "$f works"; done
    expect: |
      README
      backup
      notes
      backup works
      notes works
solution: |
  cd ~/lab/files-and-directories/links-and-inodes/bin
  file *
  rm report deploy sync
  ls -l
```
