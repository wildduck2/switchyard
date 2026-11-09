---
id: disk-usage
title: "Disk usage"
summary: "Finding what fills a disk: `df` for whole filesystems and `du` for folders, why the two disagree, sparse files and hard links, a deleted file that still holds its space, and a filesystem that's full with blocks to spare because it's out of inodes."
minutes: 35
objectives:
  - Read how full each filesystem is with `df`, in blocks and in inodes
  - Find what fills a filesystem with `du`, `sort` and `find`
  - Explain why `du` and `ls` disagree on sparse files and hard links
  - Find space held by a deleted file that a process still has open, and free it
  - Recognise a filesystem that's out of inodes, and deal with it
sources:
  - title: "df(1)"
    url: https://man7.org/linux/man-pages/man1/df.1.html
  - title: "du(1)"
    url: https://man7.org/linux/man-pages/man1/du.1.html
  - title: "GNU Coreutils: Disk usage"
    url: https://www.gnu.org/software/coreutils/manual/html_node/Disk-usage.html
  - title: "lsof(8)"
    url: https://man7.org/linux/man-pages/man8/lsof.8.html
  - title: "proc_pid_fd(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html
resources:
  - title: "ncdu"
    url: https://dev.yorhel.nl/ncdu
    kind: tool
    note: "An interactive `du` you can walk around in, for when you have a terminal and time."
---

## The setup

Boot the virtual machine with a disk, and make two small filesystems on it, mounted at `/srv/small` and `/srv/tiny`. The second is made with only 64 inodes, for later:

```console runnable
$ vm stop

$ vm boot --disk data:4G

$ printf '%s\n' 'label: gpt' 'size=100MiB' 'size=100MiB' | vm run 'sfdisk -q /dev/vdb'

$ vm run 'mkfs.ext4 -q /dev/vdb1; mkfs.ext4 -q -N 64 /dev/vdb2; mkdir -p /srv/small /srv/tiny; mount /dev/vdb1 /srv/small; mount /dev/vdb2 /srv/tiny'
```

## df: how full is each filesystem

**`df`** asks each mounted filesystem for its totals, which is instant whatever the size:

```console runnable
$ vm run 'df -h'
Filesystem      Size  Used Avail Use% Mounted on
tmpfs            96M  1.1M   95M   2% /run
/dev/vda1        15G  2.6G   12G  19% /
tmpfs           478M     0  478M   0% /dev/shm
none            1.0M     0  1.0M   0% /run/credentials/systemd-journald.service
tmpfs           478M     0  478M   0% /tmp
none            1.0M     0  1.0M   0% /run/credentials/systemd-resolved.service
/dev/vda13      989M  190M  732M  21% /boot
/dev/vda15      105M  6.3M   99M   7% /boot/efi
none            1.0M     0  1.0M   0% /run/credentials/systemd-networkd.service
none            1.0M     0  1.0M   0% /run/credentials/serial-getty@ttyS0.service
none            1.0M     0  1.0M   0% /run/credentials/getty@tty1.service
tmpfs            96M  4.0K   96M   1% /run/user/1000
/dev/vdb1        90M  152K   83M   1% /srv/small
/dev/vdb2        96M  152K   89M   1% /srv/tiny
```

| Column | Meaning |
| --- | --- |
| `Filesystem` | What's mounted: a device, or a name like `tmpfs` |
| `Size` | The filesystem's size, less what its own structures take |
| `Used` | In use |
| `Avail` | What an ordinary user can still write |
| `Use%` | `Used` as a share of `Used + Avail`, rounded up |
| `Mounted on` | Where |

Most of the lines aren't disks. `tmpfs` is a filesystem kept in memory: `/run`, `/dev/shm`, and on this release `/tmp` too. The `none` lines under `/run/credentials` are small memory filesystems systemd makes to hand a service its credentials, one per service that has some; `-x tmpfs` below leaves all of them out.

Look at the two new ones. `Size` is 90M on a 100 MiB partition, because the inode tables and the journal took the rest; `/srv/tiny` has 64 inodes instead of 25,600, so its inode table is smaller and its `Size` larger. And `Used + Avail` is well short of `Size`: 152K plus 83M isn't 90M. The difference is space ordinary users can't have: root's 5% reserve, and on ext4 a further 2% (at most 16 MiB) the filesystem keeps back for itself. So `Use%` reaches 100% for a user while root can still write, which is the point of the reserve.

`-h` uses powers of 1024; `-H` uses 1000, like a disk's label. The options to know:

```console runnable
$ vm run 'df -hT -x tmpfs'
Filesystem     Type  Size  Used Avail Use% Mounted on
/dev/vda1      ext4   15G  2.7G   12G  19% /
/dev/vda13     ext4  989M  190M  732M  21% /boot
/dev/vda15     vfat  105M  6.3M   99M   7% /boot/efi
/dev/vdb1      ext4   90M  152K   83M   1% /srv/small
/dev/vdb2      ext4   96M  152K   89M   1% /srv/tiny

$ vm run 'df -h /var/log'
Filesystem      Size  Used Avail Use% Mounted on
/dev/vda1        15G  2.7G   12G  19% /

$ vm run 'df --output=target,pcent,ipcent /srv/small /srv/tiny'
Mounted on Use% IUse%
/srv/small   1%    1%
/srv/tiny    1%   19%
```

`-T` adds the type, and `-x TYPE` hides one. Given a path, `df` reports the filesystem that path is on, which answers "which disk is `/var/log` on?". `--output` picks columns, in the order you name them.

`IUse%` is how many of the filesystem's inodes are in use, and `/srv/tiny` has used 19% of its inodes without storing anything. That's the 64-inode filesystem: twelve inodes belong to the filesystem itself (ten reserved ones, `lost+found`, and the orphan file ext4 keeps for files being deleted). `-i` shows inodes in full:

```console runnable
$ vm run 'df -i /srv/small /srv/tiny'
Filesystem     Inodes IUsed IFree IUse% Mounted on
/dev/vdb1       25600    12 25588    1% /srv/small
/dev/vdb2          64    12    52   19% /srv/tiny
```

## du: what fills it

`df` says a filesystem is full, and **`du`** says by what. It walks the folders and adds up the blocks each file uses, so on a big tree it takes a while. Put some files on `/srv/small` to look for:

```console runnable
$ vm run 'cd /srv/small; mkdir photos mail logs; dd if=/dev/zero of=photos/2025.tar bs=1M count=12 status=none; dd if=/dev/zero of=mail/inbox bs=1M count=3 status=none; dd if=/dev/zero of=logs/app.log bs=1M count=25 status=none'

$ vm run 'du -sh /srv/small/photos'
13M	/srv/small/photos

$ vm run 'du -h -d1 /srv/small | sort -h'
16K	/srv/small/lost+found
3.1M	/srv/small/mail
13M	/srv/small/photos
26M	/srv/small/logs
41M	/srv/small
```

| Option | Means |
| --- | --- |
| `-s` | One total per argument, not a line per folder |
| `-h` | Sizes in K, M, G, rounded up |
| `-d N`, `--max-depth=N` | Only print folders this deep |
| `-a` | Files too, not only folders |
| `-x` | Stay on one filesystem, skipping what's mounted inside |
| `-c` | A grand total at the end |
| `--exclude=PATTERN` | Skip what matches |
| `--apparent-size` | Add up file sizes, not blocks used |

`photos` is 13M for a 12 MiB file because the folder itself takes a 4 KiB block, and `-h` rounds up. `sort -h` sorts human-readable sizes properly, so `2.0G` comes after `900M`, and the biggest are at the end. That pipeline is the one you'll type most. On a real machine, start at the top of the full filesystem with `-x`, so `du` doesn't wander into `/proc` and other mounts, and go down into the biggest folder each time:

```console
$ sudo du -xh -d1 / 2> /dev/null | sort -h | tail
```

To find large single files, `find` is quicker to read than `du -a`. `-xdev` is its version of `-x`:

```console runnable
$ vm run 'find /srv/small -xdev -type f -size +10M -exec ls -sh {} +'
25M /srv/small/logs/app.log
12M /srv/small/photos/2025.tar
```

## Hidden under a mount point

`du` only counts what it can reach by a path. Files in a folder that something else is later mounted on are hidden, as the lesson on mounting showed, but they still take space on the filesystem underneath. Make some:

```console runnable
$ vm run 'mkdir /srv/old; dd if=/dev/zero of=/srv/old/archive bs=1M count=30 status=none; mount -t tmpfs tmpfs /srv/old; du -sh /srv/old'
0	/srv/old
```

The 30 MiB still counts in `df /`, and `du -x /` can't find it. A **bind mount** of `/` shows the root filesystem a second time, with nothing mounted on it, so what's underneath is visible there:

```console runnable
$ vm run 'mkdir -p /mnt/root; mount --bind / /mnt/root; du -sh /mnt/root/srv/old; umount /mnt/root'
31M	/mnt/root/srv/old

$ vm run 'umount /srv/old; rm -r /srv/old'
```

When `df` and `du` disagree about `/` by an amount nobody can find, this is one of the two usual answers. The other is in a moment.

## When du and ls disagree

`ls -l` shows a file's **size**: how many bytes you'd read. `du` shows its **disk usage**: how many blocks it occupies. Usually they're close, and two cases make them far apart.

### Sparse files

A file can have *holes*, ranges never written that read back as zeros and take no blocks:

```console runnable
$ vm run 'cd /srv/small; truncate -s 100M sp; fallocate -l 20M fa; dd if=/dev/zero of=dd1 bs=1M count=10 status=none; ls -lhs sp fa dd1'
10M -rw-r--r-- 1 root root  10M Nov  9 11:28 dd1
20M -rw-r--r-- 1 root root  20M Nov  9 11:28 fa
  0 -rw-r--r-- 1 root root 100M Nov  9 11:28 sp

$ vm run 'cd /srv/small; du -h sp fa dd1; du -h --apparent-size sp fa dd1'
0	sp
20M	fa
10M	dd1
100M	sp
20M	fa
10M	dd1
```

`ls -s` puts disk usage in the first column. `sp` is 100M long and uses nothing: `truncate` sets the length and writes no data, and it fits on a 90M filesystem. `fa` has 20M reserved by `fallocate`. `dd1` was written byte by byte. `du --apparent-size` adds lengths, like `ls`, so it's useless for finding what fills a disk and useful for knowing what a copy will be. Virtual machine disks and database files are often sparse, which is why a "100 GB" disk image may take 3 GB, until something copies it without `cp --sparse=always`.

### Hard links

A file with two names is one inode, and `du` counts it once:

```console runnable
$ vm run 'cd /srv/small; mkdir a; dd if=/dev/zero of=a/x bs=1M count=3 status=none; ln a/x a/y; du -sh a; du -sh --count-links a; ls -l a | tail -2'
3.1M	a
6.1M	a
-rw-r--r-- 2 root root 3145728 Nov  9 11:28 x
-rw-r--r-- 2 root root 3145728 Nov  9 11:28 y
```

`ls` shows two 3 MiB files, and the `2` is their link count. `du` counted one: it's one set of blocks. `--count-links` counts each name, which is wrong for disk usage but explains the difference. Backup tools that use hard links between snapshots rely on this, as the module on backups shows.

Clear `/srv/small` for the next part:

```console runnable
$ vm run 'cd /srv/small; rm -r photos mail logs sp fa dd1 a; ls'
lost+found
```

## The deleted file that's still there

This is the classic: `df` says the disk is filling, and `du` can't find what's filling it. A program has a log file open, someone deletes the file to free space, and nothing is freed. Deleting removes a *name*. The inode and its blocks stay until the last name is gone **and** the last process has closed it.

Set one up: a process holds a 60 MiB file open, and the file is deleted. `holdlog` is a copy of `sleep` under another name, so it's easy to pick out; it inherits the open file from the shell that starts it. The copy is of `gnusleep`, GNU's `sleep`: Ubuntu's `/bin/sleep` is one program that acts as many commands and picks which by the name it's run under, so a copy named `holdlog` refuses to run, while `gnusleep` is a program of its own:

```console runnable
$ vm run 'cp /usr/bin/gnusleep /usr/local/bin/holdlog; setsid -f sh -c "exec 3>> /srv/small/app.log; dd if=/dev/zero bs=1M count=60 status=none >&3; exec /usr/local/bin/holdlog 3600" < /dev/null > /dev/null 2>&1; sleep 2; rm /srv/small/app.log'

$ vm run 'df -h /srv/small; du -sh /srv/small'
Filesystem      Size  Used Avail Use% Mounted on
/dev/vdb1        90M   61M   23M  73% /srv/small
20K	/srv/small
```

`df` says 61M used. `du` finds 20K: the root folder and `lost+found`. The other 60M is the deleted file, and no path leads to it, so `du` can't see it.

`lsof` lists open files. `+L1` selects those with a link count below one, so no names left, and `-a` means "and", so only those on `/srv/small`; without it, `lsof` lists either:

```console runnable
$ vm run 'lsof -a +L1 /srv/small'
COMMAND  PID USER FD   TYPE DEVICE SIZE/OFF NLINK NODE NAME
holdlog 3621 root 3w   REG 253,17 62914560     0   13 /srv/small/app.log (deleted)
```

`FD 3w` is file descriptor 3, open for writing. `NLINK 0` is no names left, and `(deleted)` says the same. Every process's open files are links under `/proc/PID/fd`, which is where `lsof` reads them:

```console runnable
$ vm run 'readlink /proc/$(pgrep -x holdlog)/fd/3'
/srv/small/app.log (deleted)
```

Two ways to get the space back:

1. **Restart or signal the program**, so it closes and reopens its log. Log rotation sends a signal for exactly this reason.
2. **Truncate it through `/proc`**, when the program can't be stopped. `/proc/PID/fd/3` opens the same file, deleted or not, and emptying it frees the blocks:

```console runnable
$ vm run ': > /proc/$(pgrep -x holdlog)/fd/3; df -h /srv/small'
Filesystem      Size  Used Avail Use% Mounted on
/dev/vdb1        90M  152K   83M   1% /srv/small

$ vm run 'pkill -x holdlog'
```

`:` is the shell's do-nothing command, and `> FILE` opens a file for writing and truncates it, so together they empty a file. The process keeps running and can keep writing.

The lesson from this: to free space held by a log, truncate it with `: > file` rather than deleting it, and the program writing it won't notice.

## Out of inodes

`/srv/tiny` has 52 free inodes, and every file and folder takes one, however small:

```console runnable
$ vm run 'cd /srv/tiny; mkdir cache; for i in $(seq 1 60); do touch cache/f$i 2> /dev/null || { echo "failed at $i"; break; }; done'
failed at 52

$ vm run 'touch /srv/tiny/one-more'
touch: cannot touch '/srv/tiny/one-more': No space left on device

$ vm run 'df -h /srv/tiny; df -i /srv/tiny'
Filesystem      Size  Used Avail Use% Mounted on
/dev/vdb2        96M  156K   89M   1% /srv/tiny
Filesystem     Inodes IUsed IFree IUse% Mounted on
/dev/vdb2          64    64     0  100% /srv/tiny
```

The message is `No space left on device`, the same as for full blocks, and `df -h` shows 1% used. Only `df -i` shows the truth. The `cache` folder took one inode, and 51 empty files the rest.

On a real system, this is a mail queue, a session folder, or a cache of millions of tiny files. Finding which folder holds the most *files*, not bytes, is `du --inodes`, which counts each folder and everything under it:

```console runnable
$ vm run 'du --inodes -x -d1 /srv/tiny | sort -n'
1	/srv/tiny/lost+found
52	/srv/tiny/cache
54	/srv/tiny
```

The fixes are: delete the files that aren't needed, or move them, or, if this is how the filesystem will always be used, remake it with more inodes, as the lesson on creating filesystems showed. On ext4 the inode count can't be raised in place. XFS and Btrfs make inodes as they need them and don't run out this way.

```console runnable
$ vm run 'rm -r /srv/tiny/cache; df -i /srv/tiny | tail -1'
/dev/vdb2          64    12    52   19% /srv/tiny
```

```quiz
id: du-df-differ
question: "`df` says `/srv` is 94% used, and `du -sh /srv` adds up to half that. Which two explanations fit?"
options:
  - text: "A deleted file still held open, or files hidden under a mount point inside `/srv`"
    correct: true
  - text: "`du` rounds down and `df` rounds up"
  - text: "Sparse files, which `df` counts at their full length"
  - text: "Hard links, which `df` counts twice"
explain: "`df` counts blocks in use on the filesystem. `du` can only count files it reaches by a path. `lsof -a +L1` finds the first, and a bind mount the second."
```

```quiz
id: du-avail
question: "`df -h` on a large ext4 filesystem shows Size 100G, Used 90G, Avail 5G. Where are the other 5G?"
options:
  - text: "Reserved for root, 5% by default on ext4"
    correct: true
  - text: "Used by the journal"
  - text: "Lost to fragmentation"
  - text: "In the page cache, waiting to be written"
explain: "`Avail` is what an ordinary user can write. `tune2fs -m` changes the reserve."
```

```quiz
id: du-sparse
question: "A 100 GB virtual disk image shows `3.1G` with `du` and `100G` with `ls -l`. Copying it to another disk fills that disk. Why?"
options:
  - text: "It's sparse, and the copy wrote its holes out as real zeros"
    correct: true
  - text: "`du` is wrong; the file really uses 100 GB"
  - text: "The copy included the image's snapshots"
  - text: "The other disk has a larger block size"
explain: "`cp --sparse=always` or `rsync --sparse` keep holes as holes. A plain copy may not."
```

```quiz
id: du-deleted
question: "A log file of 20 GB was deleted, and `df` didn't change. What's the cleanest fix that keeps the program running?"
options:
  - text: "Truncate it through `/proc/PID/fd/N`, which empties the same file"
    correct: true
  - text: "Run `sync`, which releases deleted files"
  - text: "Delete it again with `rm -f`"
  - text: "Unmount and remount the filesystem"
explain: "The file has no name, so only its open descriptor reaches it. Next time, truncate with `: > file` instead of deleting it."
```

```quiz
id: du-no-inodes
question: "`touch` fails with `No space left on device`, and `df -h` shows 1% used. What should you run next?"
options:
  - text: "`df -i`, to see whether the filesystem is out of inodes"
    correct: true
  - text: "`du -sh`, to find the large files"
  - text: "`fsck`, as the free count must be corrupt"
  - text: "`tune2fs -m 0`, to release the reserve"
explain: "Every file needs an inode. When they're all used, there's no room for a new file whatever the free blocks say."
```

```quiz
id: du-links
question: "`ls -l` shows two 3 MiB files in a folder, and `du -sh` on the folder says 3.1M. Why?"
options:
  - text: "They're one file with two names, a hard link, and `du` counts its blocks once"
    correct: true
  - text: "`du` compresses identical files"
  - text: "One of them is sparse"
  - text: "`du` only counts the first file of each size"
explain: "The link count in `ls -l` is 2. `du --count-links` counts each name, which gives the sum `ls` suggests."
```

## The commands

| Command | What it does |
| --- | --- |
| `df -h`, `df -hT`, `df -h PATH` | How full each filesystem is, with types, or the one a path is on |
| `df -i` | Inodes in use and free |
| `df --output=…` | Chosen columns |
| `du -sh FOLDER` | A folder's total |
| `du -xh -d1 FOLDER \| sort -h \| tail` | The biggest folders one level down, on one filesystem |
| `du --apparent-size`, `du --count-links` | Lengths instead of blocks, every name of a hard link |
| `du --inodes -x -d1 FOLDER` | Which folders hold the most files |
| `find PATH -xdev -type f -size +50M` | Large files on one filesystem |
| `ls -lhs` | Size and disk usage side by side |
| `lsof -a +L1 MOUNTPOINT` | Open files with no name left, on one filesystem |
| `readlink /proc/PID/fd/N` | What one of a process's descriptors is open on |
| `: > /proc/PID/fd/N` | Empties a file through a process's descriptor |
| `mount --bind / /mnt/root` | Shows what's hidden under mount points on `/` |

```mistakes
- **Deleting a log a program has open.** The space isn't freed until it closes it. Truncate with `: > file`.
- **`du /` without `-x`.** It wanders into `/proc`, every mount and network shares, slowly and misleadingly.
- **Reading `df -h` alone on a full-but-empty filesystem.** Check `df -i` too.
- **Trusting `ls -l` for disk usage.** Sparse files look huge and use nothing; hard links look doubled.
- **`lsof +L1 /srv` without `-a`.** It lists deleted files everywhere *or* open files on `/srv`, not both at once.
- **Freeing space by setting the reserve to 0 on `/`.** That leaves root nowhere to work when it fills again. Find what's growing.
```

## Practice

These tasks use the virtual machine. Each setup boots it fresh and makes small filesystems.

```task
id: du-find
title: Find what fills a filesystem
goal: |
  `/srv/small` is filling up. In the virtual machine, find which folder directly under `/srv/small` uses the most disk space, and write its name alone (such as `photos`) to `/home/learner/biggest.txt` in the node.

  Then delete that folder.
setup: |
  vm stop
  vm boot --disk data:4G
  printf '%s\n' 'label: gpt' 'size=100MiB' | vm run 'sfdisk -q /dev/vdb'
  vm run 'mkfs.ext4 -q /dev/vdb1; mkdir -p /srv/small; mount /dev/vdb1 /srv/small; cd /srv/small; mkdir reports thumbs exports; dd if=/dev/zero of=reports/r bs=1M count=8 status=none; truncate -s 500M thumbs/t; dd if=/dev/zero of=exports/e bs=1M count=20 status=none'
  rm -f /home/learner/biggest.txt
hints:
  - '`du -sh /srv/small/*` or `du -h -d1 /srv/small | sort -h`.'
  - '`ls -l` may mislead you: one of these files is sparse.'
checks:
  - name: biggest.txt names the folder that uses the most disk
    run: cat /home/learner/biggest.txt
    expect: exports
    timeout: 300
  - name: that folder is gone and the others are not
    run: |
      vm run 'echo $(ls /srv/small)'
    expect: lost+found reports thumbs
solution: |
  vm run 'du -s /srv/small/* | sort -n | tail -1 | cut -f2' | sed 's|.*/||' > /home/learner/biggest.txt
  vm run 'rm -r /srv/small/exports'
```

```task
id: du-held
title: Free space a deleted file still holds
goal: |
  `/srv/small` is mostly full, and nothing on it is big. A program called `holdlog` is still writing to a log that someone deleted.

  In the virtual machine, free the space **without stopping `holdlog`**, so that `/srv/small` is under 10% used.
setup: |
  vm stop
  vm boot --disk data:4G
  printf '%s\n' 'label: gpt' 'size=100MiB' | vm run 'sfdisk -q /dev/vdb'
  vm run 'mkfs.ext4 -q /dev/vdb1; mkdir -p /srv/small; mount /dev/vdb1 /srv/small; cp /usr/bin/gnusleep /usr/local/bin/holdlog'
  vm run 'setsid -f sh -c "exec 3>> /srv/small/app.log; dd if=/dev/zero bs=1M count=70 status=none >&3; exec /usr/local/bin/holdlog 3600" < /dev/null > /dev/null 2>&1; for i in $(seq 100); do pgrep -x holdlog > /dev/null && break; sleep 0.1; done; rm -f /srv/small/app.log'
hints:
  - '`lsof -a +L1 /srv/small` shows which process and which descriptor.'
  - 'Truncate it through `/proc`: `: > /proc/$(pgrep -x holdlog)/fd/3`.'
checks:
  - name: holdlog is still running
    run: |
      vm run 'pgrep -cx holdlog'
    expect: "1"
    timeout: 300
  - name: /srv/small is under 10% used
    run: |
      vm run 'p=$(df --output=pcent /srv/small | tail -1 | tr -dc 0-9); [ "$p" -lt 10 ] && echo ok || echo "$p%"'
    expect: ok
solution: |
  vm run ': > /proc/$(pgrep -x holdlog)/fd/3'
```

```task
id: du-inodes
title: Find the filesystem that's out of inodes
goal: |
  Two filesystems are mounted at `/srv/a` and `/srv/b`. Creating a file on one of them fails with `No space left on device`, though `df -h` shows both nearly empty.

  In the virtual machine:

  - Write the mount point of the one that's out of inodes (such as `/srv/x`) to `/home/learner/full.txt` in the node.
  - Free it by deleting the files in its `sessions` folder, keeping the folder.
setup: |
  vm stop
  vm boot --disk data:4G
  printf '%s\n' 'label: gpt' 'size=100MiB' 'size=100MiB' | vm run 'sfdisk -q /dev/vdb'
  vm run 'mkfs.ext4 -q /dev/vdb1; mkfs.ext4 -q -N 64 /dev/vdb2; mkdir -p /srv/a /srv/b; mount /dev/vdb1 /srv/a; mount /dev/vdb2 /srv/b; mkdir /srv/a/sessions /srv/b/sessions; for i in $(seq 1 60); do touch /srv/b/sessions/s$i /srv/a/sessions/s$i 2> /dev/null; done; true'
  rm -f /home/learner/full.txt
hints:
  - '`df -i /srv/a /srv/b` shows inodes.'
  - '`find /srv/b/sessions -type f -delete` keeps the folder.'
checks:
  - name: full.txt names the filesystem out of inodes
    run: cat /home/learner/full.txt
    expect: /srv/b
    timeout: 300
  - name: its sessions folder is empty and still there
    run: |
      vm run 'test -d /srv/b/sessions && ls -A /srv/b/sessions | wc -l'
    expect: "0"
  - name: a new file can be made on it
    run: |
      vm run 'touch /srv/b/probe && rm /srv/b/probe && echo ok'
    expect: ok
solution: |
  echo /srv/b > /home/learner/full.txt
  vm run 'find /srv/b/sessions -type f -delete'
```
