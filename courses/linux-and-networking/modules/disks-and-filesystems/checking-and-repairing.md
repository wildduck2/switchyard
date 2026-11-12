---
id: checking-and-repairing
title: "Checking and repairing"
summary: "Finding and fixing damage: `fsck` and `e2fsck` with their passes, options and exit codes, a lost superblock and its backups, tuning and reading ext4 with `tune2fs`, `dumpe2fs` and `debugfs`, XFS's `xfs_repair`, `xfs_db`, `xfs_info` and `xfs_fsr`, and watching a disk's own health with `smartctl` and `smartd`."
minutes: 50
objectives:
  - Say what `fsck` does, how it finds `fsck.ext4` and the others, and when it runs at boot
  - Check and repair ext4 with `e2fsck`, read its passes and exit codes, and recover from a lost superblock
  - Tune ext4 with `tune2fs`, and read its structure with `dumpe2fs` and `debugfs`
  - Check, repair and inspect XFS with `xfs_repair`, `xfs_db` and `xfs_info`, and defragment it with `xfs_fsr`
  - Dump and restore XFS with `xfsdump` and `xfsrestore`
  - Read a disk's health with `smartctl`, and watch it with `smartd`
sources:
  - title: "e2fsck(8)"
    url: https://man7.org/linux/man-pages/man8/e2fsck.8.html
  - title: "fsck(8)"
    url: https://man7.org/linux/man-pages/man8/fsck.8.html
  - title: "tune2fs(8)"
    url: https://man7.org/linux/man-pages/man8/tune2fs.8.html
  - title: "dumpe2fs(8)"
    url: https://man7.org/linux/man-pages/man8/dumpe2fs.8.html
  - title: "debugfs(8)"
    url: https://man7.org/linux/man-pages/man8/debugfs.8.html
  - title: "xfs_repair(8)"
    url: https://man7.org/linux/man-pages/man8/xfs_repair.8.html
  - title: "xfs_db(8)"
    url: https://man7.org/linux/man-pages/man8/xfs_db.8.html
  - title: "xfs_fsr(8)"
    url: https://man7.org/linux/man-pages/man8/xfs_fsr.8.html
  - title: "xfsdump(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/xfsdump.8.html
  - title: "smartctl(8)"
    url: https://www.smartmontools.org/browser/trunk/smartmontools/smartctl.8.in
resources:
  - title: "smartmontools"
    url: https://www.smartmontools.org/
    kind: tool
    note: "The project behind `smartctl` and `smartd`, with notes on what each attribute means."
  - title: "Backblaze: Hard Drive Stats"
    url: https://www.backblaze.com/cloud-storage/resources/hard-drive-test-data
    kind: article
    note: "Which SMART attributes really predict failure, measured over hundreds of thousands of drives."
---

## The setup

Boot the virtual machine with one disk of two partitions, and an NVMe disk for the last part of the lesson, then make an ext4 and an XFS filesystem:

```console runnable
$ vm stop

$ vm boot --disk data:4G --disk fast:1G:nvme

$ printf '%s\n' 'label: gpt' 'size=1GiB' 'size=1GiB' | vm run 'sfdisk -q /dev/vdb'

$ vm run 'mkfs.ext4 -q -L data /dev/vdb1; mkfs.xfs -q -L logs /dev/vdb2; udevadm settle; lsblk -no NAME,FSTYPE,LABEL /dev/vdb'
vdb
├─vdb1 ext4 data
└─vdb2 xfs  logs
```

## fsck

**`fsck`** checks a filesystem's structure: that every block in use belongs to exactly one file, every file is in a folder, every count agrees with what it counts. It doesn't look at your data. A file full of the wrong bytes is a perfectly consistent file.

Like `mkfs`, `fsck` is a front end that runs **`fsck (fsck.*)`**, a checker per filesystem type:

```console runnable
$ vm run 'cd /usr/sbin; echo fsck*'
fsck fsck.btrfs fsck.cramfs fsck.exfat fsck.ext2 fsck.ext3 fsck.ext4 fsck.fat fsck.minix fsck.msdos fsck.vfat fsck.xfs

$ vm run 'fsck -N /dev/vdb1'
fsck from util-linux 2.41.3
[/usr/sbin/fsck.ext4 (1) -- /dev/vdb1] fsck.ext4 /dev/vdb1
```

`-N` shows what it would run without running it. `fsck.ext2`, `fsck.ext3` and `fsck.ext4` are all `e2fsck`. `fsck.xfs` and `fsck.btrfs` are stubs that do nothing, because those filesystems have their own way of recovering, which this lesson comes to.

### Never on a mounted filesystem

A checker reads the structure, decides what's wrong and writes fixes. If the kernel is changing the structure at the same time, both are working from different pictures, and the "repair" does damage. `e2fsck` refuses:

```console runnable
$ vm run 'mount /dev/vdb1 /mnt; e2fsck /dev/vdb1; echo status $?; umount /mnt'
e2fsck 1.47.2 (1-Jan-2025)
/dev/vdb1 is mounted.
e2fsck: Cannot continue, aborting.


status 8
```

So the root filesystem is checked at boot, before it's mounted read-write. The sixth field of `fstab`, the *pass*, says which: 1 for `/`, 2 for the rest in parallel after it, 0 for never. On this systemd system, `systemd-fsck@.service` runs the check for each one.

### Exit codes

`fsck` and `e2fsck` add up these values into their exit status, which a script reads:

| Code | Meaning |
| --- | --- |
| 0 | No errors |
| 1 | Errors were corrected |
| 2 | Errors were corrected, and the system should be rebooted |
| 4 | Errors were left uncorrected |
| 8 | Operational error, such as the refusal above |
| 16 | Usage or syntax error |
| 32 | Cancelled by the user |
| 128 | Shared-library error |

Status 1 is success too: something was wrong, and it's been fixed. Status 4 is the one to worry about.

## e2fsck

**`e2fsck`** checks ext2, ext3 and ext4. The options you'll use:

| Option | Means |
| --- | --- |
| `-n` | Open read-only and answer *no* to every question. A safe look |
| `-p` | *Preen*: fix whatever is safe without asking, and stop if anything isn't. Boot uses this |
| `-y` | Answer *yes* to every question |
| `-f` | Check even if the filesystem says it's clean |
| `-b BLOCK` | Use the superblock backup at this block |
| `-c` | Run `badblocks` first, and avoid what it finds |

A clean check of a new filesystem shows its five passes:

```console runnable
$ vm run 'e2fsck -fn /dev/vdb1'
e2fsck 1.47.2 (1-Jan-2025)
Pass 1: Checking inodes, blocks, and sizes
Pass 2: Checking directory structure
Pass 3: Checking directory connectivity
Pass 4: Checking reference counts
Pass 5: Checking group summary information
data: 12/65536 files (0.0% non-contiguous), 13019/262144 blocks
```

| Pass | Checks |
| --- | --- |
| 1 | Every inode: its blocks are valid and no two inodes claim one |
| 2 | Every folder: its entries point at inodes that exist |
| 3 | Every folder can be reached from `/` |
| 4 | Each inode's link count equals the names pointing at it |
| 5 | The free-block and free-inode counts and bitmaps agree with what passes 1 to 4 found |

The last line counts files in use and blocks in use. `12/65536` is the reserved inodes and `lost+found` in an empty filesystem.

Without `-f`, `e2fsck` reads the superblock, sees `clean`, and trusts it:

```console runnable
$ vm run 'e2fsck -n /dev/vdb1'
e2fsck 1.47.2 (1-Jan-2025)
data: clean, 12/65536 files, 13019/262144 blocks
```

"Clean" means it was unmounted properly last time, nothing more. That's why the boot check is fast, and why `-f` exists.

### A damaged filesystem

`debugfs -w` writes to a filesystem directly. Its `clri` command wipes one inode, and inode 2 is the root folder. That's real damage, made on purpose:

```console runnable
$ vm run 'debugfs -w -R "clri <2>" /dev/vdb1'
debugfs 1.47.2 (1-Jan-2025)

$ vm run 'e2fsck -n /dev/vdb1'
e2fsck 1.47.2 (1-Jan-2025)
data: clean, 12/65536 files, 13019/262144 blocks
```

It's damaged, and the quick check still says clean, because nothing has marked it otherwise. Mount it now and it would fail to find its own root. `-f` reads everything:

```console runnable
$ vm run 'e2fsck -fy /dev/vdb1; echo status $?'
e2fsck 1.47.2 (1-Jan-2025)
Pass 1: Checking inodes, blocks, and sizes
Root inode is not a directory.  Clear? yes

Pass 2: Checking directory structure
Entry '..' in <2>/<11> (11) has deleted/unused inode 2.  Clear? yes

Pass 3: Checking directory connectivity
Root inode not allocated.  Allocate? yes

Unconnected directory inode 11 (was in /)
Connect to /lost+found? yes

/lost+found not found.  Create? yes

Pass 3A: Optimizing directories
Pass 4: Checking reference counts
Inode 11 ref count is 3, should be 2.  Fix? yes

Pass 5: Checking group summary information

data: ***** FILE SYSTEM WAS MODIFIED *****
data: 13/65536 files (0.0% non-contiguous), 13017/262144 blocks
status 1
```

Read the story it tells. Pass 1 found inode 2 wasn't a folder any more, and cleared it. Pass 2 found `lost+found` (inode 11) had a `..` pointing at the cleared inode. Pass 3 made a new root, found inode 11 was a folder no one could reach, and moved it into `lost+found`, which had to be created first. The old `lost+found` is now inside a new one, named after its inode number, `#11`. Pass 4 then set inode 11's link count, the number of names it has, to the 2 it now really has: its entry in the new `lost+found`, and its own `.`. A second run with `-f` finds nothing, so status 0. Always run it twice after a repair.

That's what `lost+found` is for: a file whose folder entry is gone has no name, so `e2fsck` gives it one, its inode number, in there. You'd look there after a repair for files that went missing. `mklost+found` recreates the folder if somebody deletes it, with blocks already allocated so a repair doesn't have to allocate under pressure.

### A lost superblock

The superblock records the filesystem's sizes and layout, and without it the rest can't even be found. Zero the first 8 KiB, where it and the group descriptors live:

```console runnable
$ vm run 'dd if=/dev/zero of=/dev/vdb1 bs=4096 count=2 conv=notrunc status=none; blkid /dev/vdb1; echo status $?'
/dev/vdb1: PARTUUID="6200b773-2e4b-4395-a4ce-d746edbfee43"
status 0

$ vm run 'mount /dev/vdb1 /mnt'
mount: /mnt: wrong fs type, bad option, bad superblock on /dev/vdb1, missing codepage or helper program, or other error.
       dmesg(1) may have more information after failed mount system call.
```

`blkid` finds no filesystem any more: no `TYPE`, no `LABEL`, no `UUID`. All it can still report is the `PARTUUID`, which is kept in the partition table, not in the partition. But `mke2fs` kept backups, and their locations follow from the size. Ask `mke2fs -n` where it *would* put them, and it tells you where it *did*, provided you give it the same size and options as the first time:

```console runnable
$ vm run 'mke2fs -n /dev/vdb1 2> /dev/null | grep -A1 backups'
Superblock backups stored on blocks:
	32768, 98304, 163840, 229376
```

`mke2fs -n` doesn't write. Without `-n` this would have made a new, empty filesystem over the old one, so be very sure of the `-n`. Then repair from the first backup, telling `e2fsck` the block size:

```console runnable
$ vm run 'e2fsck -b 32768 -B 4096 -fy /dev/vdb1; echo status $?'
e2fsck 1.47.2 (1-Jan-2025)
Pass 1: Checking inodes, blocks, and sizes
Pass 2: Checking directory structure
Pass 3: Checking directory connectivity
Pass 4: Checking reference counts
Pass 5: Checking group summary information
Free blocks count wrong for group #0 (28457, counted=28459).
Fix? yes

Free blocks count wrong (249125, counted=249127).
Fix? yes

Free inodes count wrong for group #0 (8180, counted=8179).
Fix? yes

Directories count wrong for group #0 (2, counted=3).
Fix? yes

Free inodes count wrong (65524, counted=65523).
Fix? yes

Padding at end of inode bitmap is not set. Fix? yes

Block bitmap differences: Group 0 block bitmap does not match checksum.
FIXED.

data: ***** FILE SYSTEM WAS MODIFIED *****
data: 13/65536 files (0.0% non-contiguous), 13017/262144 blocks
status 1

$ vm run 'blkid -s LABEL -s TYPE /dev/vdb1'
/dev/vdb1: LABEL="data" TYPE="ext4"
```

The repair wrote the backup's contents to the primary location. The label is back because it's in the superblock, and a backup is a full copy of it. Modern `e2fsck` tries the first backup by itself when the primary is unreadable, printing `Superblock invalid, trying backup blocks...`. You need `-b` when that one is damaged too, or when it wasn't made with the default block size.

## tune2fs

**`tune2fs`** changes settings of an unmounted, or often a mounted, ext filesystem. Its `-l` you've seen. These are what you'll change:

```console runnable
$ vm run 'tune2fs -c 30 -i 3m /dev/vdb1'
tune2fs 1.47.2 (1-Jan-2025)
Setting maximal mount count to 30
Setting interval between checks to 7776000 seconds

$ vm run 'tune2fs -e remount-ro /dev/vdb1'
tune2fs 1.47.2 (1-Jan-2025)
Setting error behavior to 2

$ vm run 'tune2fs -m 2 /dev/vdb1'
tune2fs 1.47.2 (1-Jan-2025)
Setting reserved blocks percentage to 2% (5242 blocks)
```

| Option | Sets |
| --- | --- |
| `-c N` | Force a full check after N mounts. `-1` turns it off, the default now |
| `-i 3m` | Force a check after this long: `d`, `w` or `m` |
| `-e continue`, `remount-ro`, `panic` | What the kernel does on finding an error while mounted |
| `-m PERCENT`, `-r BLOCKS` | Root's reserve |
| `-L NAME`, `-U UUID` | Label and UUID |
| `-O FEATURE`, `-O ^FEATURE` | Turns a feature on, or off with `^` |
| `-j` | Adds a journal, making ext2 into ext3 |
| `-o OPTION` | Sets a default mount option, stored in the superblock |

Error behaviour deserves a thought. `continue`, the default, keeps a damaged filesystem writable and lets damage spread. The root filesystem here was mounted with `errors=remount-ro` in `fstab`, which stops writes the moment the kernel sees a problem, so a running system can't make it worse. `panic` reboots, for clusters where another node should take over.

### e2undo

Changing a feature rewrites metadata across the whole disk, and it can't be undone by changing it back. `-z FILE` makes `tune2fs` save every block it's about to change, and **`e2undo`** puts them back:

```console runnable
$ vm run 'tune2fs -z /root/tune.e2undo -O ^metadata_csum /dev/vdb1'
tune2fs 1.47.2 (1-Jan-2025)
Overwriting existing filesystem; this can be undone using the command:
    e2undo /root/tune.e2undo /dev/vdb1


$ vm run 'e2undo /root/tune.e2undo /dev/vdb1; tune2fs -l /dev/vdb1 | grep -o metadata_csum$'
metadata_csum
```

`mke2fs`, `e2fsck` and `resize2fs` take `-z` too. It's insurance worth buying before anything risky.

## dumpe2fs

**`dumpe2fs`** prints the superblock, the same as `tune2fs -l` when given `-h`, and then every block group:

```console runnable
$ vm run 'dumpe2fs -h /dev/vdb1 2> /dev/null | grep -E "^(Errors behavior|Maximum mount count|Check interval|Next check after|Reserved block count)"'
Errors behavior:          Remount read-only
Reserved block count:     5242
Maximum mount count:      30
Check interval:           7776000 (3 months)
Next check after:         Sun Feb  7 12:24:57 2027

$ vm run 'dumpe2fs /dev/vdb1 2> /dev/null | sed -n "/^Group 0:/,/^Group 2:/p"'
Group 0: (Blocks 0-32767) csum 0x0a5f
  Primary superblock at 0, Group descriptors at 1-1
  Reserved GDT blocks at 2-128
  Block bitmap at 129 (+129), csum 0xcf8397b7
  Inode bitmap at 137 (+137), csum 0x0bc2b954
  Inode table at 145-656 (+145)
  28459 free blocks, 8179 free inodes, 3 directories, 8179 unused inodes
  Free blocks: 4243-4245, 4312-32767
  Free inodes: 14-8192
Group 1: (Blocks 32768-65535) csum 0xa3df [INODE_UNINIT]
  Backup superblock at 32768, Group descriptors at 32769-32769
  Reserved GDT blocks at 32770-32896
  Block bitmap at 130 (bg #0 + 130), csum 0xf6f32db8
  Inode bitmap at 138 (bg #0 + 138), csum 0x00000000
  Inode table at 657-1168 (bg #0 + 657)
  32639 free blocks, 8192 free inodes, 0 directories, 8192 unused inodes
  Free blocks: 32897-65535
  Free inodes: 8193-16384
Group 2: (Blocks 65536-98303) csum 0x58bd [INODE_UNINIT, BLOCK_UNINIT]
```

ext4 divides itself into **block groups** of 32768 blocks, 128 MiB each, so a 1 GiB filesystem has eight. Each has its bitmap of used blocks, its bitmap of used inodes, and its slice of the inode table. Group 0 holds the primary superblock, and group 1 one of the backups at 32768, the block you gave `e2fsck -b`. `(bg #0 + 130)` means group 1's bitmaps actually live in group 0: that's `flex_bg`, which packs the metadata of 16 groups together so the disk's head doesn't seek between them. `dumpe2fs | grep superblock` is the other way to find the backups.

## debugfs

**`debugfs`** opens an unmounted filesystem and lets you walk around inside it at the level of inodes. Without `-w` it's read-only and safe. Some of what it shows:

```console runnable
$ vm run 'debugfs -R "ls -l /" /dev/vdb1'
debugfs 1.47.2 (1-Jan-2025)
      2   40755 (2)      0      0    4096  9-Nov-2026 12:24 .
      2   40755 (2)      0      0    4096  9-Nov-2026 12:24 ..
     13   40700 (2)      0      0    4096  9-Nov-2026 12:24 lost+found

$ printf 'hello disk\n' | vm run 'cat > /root/hello.txt; debugfs -w -R "write /root/hello.txt hello.txt" /dev/vdb1'
debugfs 1.47.2 (1-Jan-2025)
Allocated inode: 14

$ vm run 'debugfs -R "stat /hello.txt" /dev/vdb1'
debugfs 1.47.2 (1-Jan-2025)
Inode: 14   Type: regular    Mode:  0644   Flags: 0x80000
Generation: 0    Version: 0x00000000:00000000
User:     0   Group:     0   Project:     0   Size: 11
File ACL: 0
Links: 1   Blockcount: 8
Fragment:  Address: 0    Number: 0    Size: 0
 ctime: 0x6af1bbc2:00000000 -- Mon Nov  9 12:25:38 2026
 atime: 0x6af1bbc2:00000000 -- Mon Nov  9 12:25:38 2026
 mtime: 0x6af1bbc2:00000000 -- Mon Nov  9 12:25:38 2026
crtime: 0x6af1bbc2:00000000 -- Mon Nov  9 12:25:38 2026
Size of extra inode fields: 32
Inode checksum: 0x6b0ff3df
EXTENTS:
(0):4243

$ vm run 'debugfs -R "cat /hello.txt" /dev/vdb1'
debugfs 1.47.2 (1-Jan-2025)
hello disk
```

`stat` shows the inode itself: its type and mode, owner, size, `Links: 1` (one name points at it), the four times, and under `EXTENTS` where its data is. `(0):4243` means logical block 0 of the file is block 4243 of the filesystem, the first of the free blocks `dumpe2fs` listed in group 0. `Blockcount: 8` counts 512-byte sectors, so it's one 4 KiB block for an 11-byte file.

A few more commands that come up:

| Command | Does |
| --- | --- |
| `stats` | The superblock and a line per group, like `dumpe2fs` |
| `ls -l PATH`, `stat PATH`, `cat PATH` | Lists, describes and prints, inside the filesystem |
| `dump PATH FILE` | Copies a file out of the filesystem, so you can rescue one without mounting |
| `lsdel` | Lists deleted inodes not yet reused |
| `undel <INODE> NAME` | Brings one back, on ext2 only. ext4 clears a deleted file's extents, so it's gone |
| `freefrag` | Free-space fragmentation, like `e2freefrag` |
| `-w` with `write`, `rm`, `clri`, `set_super_value` | Changes things. Dangerous on purpose |

`dump` is the one to remember: on a filesystem that won't mount, `debugfs -R "dump /etc/fstab /root/fstab.saved" DEVICE` can still fetch a file.

### Fragmentation, and bad blocks

**`e2freefrag`** shows how free space is broken up, and **`filefrag`** how one file is:

```console runnable
$ vm run 'e2freefrag /dev/vdb1 | sed -n 1,4p'
Device: /dev/vdb1
Blocksize: 4096 bytes
Total blocks: 262144
Free blocks: 249126 (95.0%)

$ vm run 'mount /dev/vdb1 /mnt; fallocate -l 64M /mnt/big; filefrag /mnt/big; e4defrag -c /mnt; umount /mnt'
/mnt/big: 1 extent found
e4defrag 1.47.2 (1-Jan-2025)
<Fragmented files>                             now/best       size/ext
1. /mnt/hello.txt                                1/1              4 KB
2. /mnt/big                                      1/1          65536 KB

 Total/best extents				2/2
 Average size per extent			32770 KB
 Fragmentation score				0
 [0-30 no problem: 31-55 a little bit fragmented: 56- needs defrag]
 This directory (/mnt) does not need defragmentation.
 Done.
```

One extent is a file in one piece. `e4defrag` defragments a mounted ext4 filesystem, and `-c` only reports: each file's extents now and at best, then a score for the whole folder. A score under 30 means there's nothing to do, which on ext4 is nearly always the case.

**`badblocks`** reads, or with `-w` writes and reads, every block of a device and lists those that fail:

```console runnable
$ vm run 'badblocks -sv /dev/vdb2'
Checking blocks 0 to 1048575
Checking for bad blocks (read-only test): done
Pass completed, 0 bad blocks found. (0/0/0 errors)
```

`-w` destroys everything on the device. Modern disks remap their own bad sectors before you'd ever see them, so `badblocks` finding something on a new disk means the disk has run out of spares and should be replaced, not worked around. SMART, at the end of this lesson, is the better way to watch for that.

## XFS

XFS doesn't use `fsck`. Its log is replayed when it's mounted, which handles a crash, and anything worse needs its own tools: **`xfs_info, xfs_check, xfs_repair, xfsdump and xfsrestore`**, plus `xfs_db` and `xfs_fsr`. `xfs_check` was the old checker, and it's been removed from xfsprogs. `xfs_repair -n` does its job now.

### xfs_info

**`xfs_info`** prints the geometry `mkfs.xfs` printed when it made the filesystem, given a mount point. The copy of `/etc/services` is there for the tools further on to find:

```console runnable
$ vm run 'mount /dev/vdb2 /srv; cp /etc/services /srv; xfs_info /srv | sed -n 1,2p; xfs_info /srv | grep ^data'
meta-data=/dev/vdb2              isize=512    agcount=4, agsize=65536 blks
         =                       sectsz=512   attr=2, projid32bit=1
data     =                       bsize=4096   blocks=262144, imaxpct=25
```

### xfs_repair

**`xfs_repair`** takes an unmounted filesystem, like `e2fsck`. `-n` checks without changing anything:

```console runnable
$ vm run 'umount /srv; xfs_repair -n /dev/vdb2; echo status $?'
Phase 1 - find and verify superblock...
Phase 2 - using internal log
        - zero log...
        - scan filesystem freespace and inode maps...
        - found root inode chunk
Phase 3 - for each AG...
        - scan (but don't clear) agi unlinked lists...
        - process known inodes and perform inode discovery...
        - agno = 0
        - agno = 1
        - agno = 2
        - agno = 3
        - process newly discovered inodes...
Phase 4 - check for duplicate blocks...
        - setting up duplicate extent list...
        - check for inodes claiming duplicate blocks...
        - agno = 0
        - agno = 1
        - agno = 2
        - agno = 3
No modify flag set, skipping phase 5
Phase 6 - check inode connectivity...
        - traversing filesystem ...
        - traversal finished ...
        - moving disconnected inodes to lost+found ...
Phase 7 - verify link counts...
No modify flag set, skipping filesystem flush and exiting.
status 0
```

Its seven phases match `e2fsck`'s five, done per allocation group (`agno = 0` to `3`), which is why XFS checks can run in parallel. Status 0 is clean and 1 is damage found. Phase 5, which rebuilds the trees, is skipped under `-n`.

Damage the primary superblock by overwriting its magic number, `XFSB`:

```console runnable
$ vm run 'printf XXXX | dd of=/dev/vdb2 conv=notrunc status=none; xfs_repair -n /dev/vdb2; echo status $?'
Phase 1 - find and verify superblock...
bad primary superblock - bad magic number !!!

attempting to find secondary superblock...
.found candidate secondary superblock...
verified secondary superblock...
would write modified primary superblock
Primary superblock would have been modified.
Cannot proceed further in no_modify mode.
Exiting now.
status 1

$ vm run 'xfs_repair /dev/vdb2 > /dev/null 2>&1; echo status $?; xfs_repair -n /dev/vdb2 > /dev/null 2>&1; echo status $?; blkid -s LABEL /dev/vdb2'
status 0
status 0
/dev/vdb2: LABEL="logs"
```

Each allocation group starts with a copy of the superblock, so XFS has as many backups as groups, and `xfs_repair` finds them by itself. There's no `-b`.

One XFS rule matters more than the rest: if `xfs_repair` says the log is dirty, **mount the filesystem first** so the kernel replays the log, unmount it, and then repair. `xfs_repair -L` zeroes the log instead, throwing away the last changes, and is a last resort for a filesystem that can't be mounted at all.

### xfs_db

**`xfs_db`** is XFS's `debugfs`. `-r` opens it read-only, and `-c` gives commands:

```console runnable
$ vm run 'xfs_db -r -c "sb 0" -c "p magicnum blocksize dblocks agcount icount ifree fdblocks" /dev/vdb2'
magicnum = 0x58465342
blocksize = 4096
dblocks = 262144
agcount = 4
icount = 64
ifree = 60
fdblocks = 245720

$ vm run 'xfs_db -r -c frag /dev/vdb2'
actual 1, ideal 1, fragmentation factor 0.00%
Note, this number is largely meaningless.
Files on this filesystem average 1.00 extents per file
```

`sb 0` picks the superblock of group 0, and `p` prints fields. `0x58465342` is `XFSB` in ASCII, the magic number just repaired. `icount` and `ifree` show XFS's inodes are made on demand: 64 made so far, 60 free. `frag` measures how many extents files have against the ideal, and the program's own note is honest about how little that number means.

### xfs_fsr

**`xfs_fsr`** reorganises fragmented files on a mounted XFS filesystem, by copying each one into fewer extents and swapping it in:

```console runnable
$ vm run 'mount /dev/vdb2 /srv; xfs_fsr -v /srv; xfs_fsr -v /srv/services; umount /srv; journalctl -q -b -t fsr -o cat'
/srv start inode=0
/srv/services
/srv/services already fully defragmented.
```

Without a terminal, as under `vm run` or from a timer, `xfs_fsr` writes its report to the system log, tagged `fsr`, rather than to its output, so `journalctl -t fsr` reads it. Given a filesystem it works through every file from the first inode; given a file, only that one. With no arguments it works through every mounted XFS filesystem for two hours, resuming where it left off next time. Ubuntu doesn't schedule it, and Red Hat used to. Like `e4defrag`, it's rarely needed.

### xfsdump and xfsrestore

**`xfsdump`** backs up an XFS filesystem with all its metadata, including extended attributes and quota information, as a full dump (level 0) or an incremental one (levels 1 to 9). **`xfsrestore`** reads it back:

```console runnable
$ vm run 'mount /dev/vdb2 /srv; echo kept > /srv/note; xfsdump -l 0 -L monday -M none -f /root/srv.dump /srv > /dev/null 2>&1; echo status $?'
status 0

$ vm run 'xfsrestore -t -f /root/srv.dump | grep -v "^xfsrestore:"'
services
note

$ vm run 'rm /srv/note; xfsrestore -f /root/srv.dump /srv > /dev/null 2>&1; cat /srv/note; umount /srv'
kept
```

`-l 0` is the level, `-L` the session's label and `-M` the media's label, which it would otherwise ask for. `xfsrestore -t` lists the dump's contents, among two dozen lines of its own about the dump; those all start `xfsrestore:` and go to standard output as well, so `grep -v` leaves just the list. The module on backups comes back to dump levels.

## SMART: the disk's own view

A filesystem check tells you whether the structure is consistent. It doesn't tell you whether the disk is failing. Disks keep their own counts of errors, remapped sectors, temperature and hours, through **SMART**, and **`smartd, smartctl`** are the tools that read them. A virtio disk has no SMART, but the NVMe disk this machine booted with does, because QEMU emulates it:

```console runnable
$ vm run 'smartctl -i /dev/vdb'
smartctl 7.5 2025-04-30 r5714 [x86_64-linux-7.0.0-43-generic] (local build)
Copyright (C) 2002-25, Bruce Allen, Christian Franke, www.smartmontools.org

/dev/vdb: Unable to detect device type
Please specify device type with the -d option.

Use smartctl -h to get a usage summary


$ vm run 'smartctl -H /dev/nvme0n1 | tail -2'
SMART overall-health self-assessment test result: PASSED


$ vm run 'smartctl -A /dev/nvme0n1 | sed -n "/^Critical/,/^Media/p"'
Critical Warning:                   0x00
Temperature:                        50 Celsius
Available Spare:                    0%
Available Spare Threshold:          0%
Percentage Used:                    0%
Data Units Read:                    5 [2.56 MB]
Data Units Written:                 0
Host Read Commands:                 130
Host Write Commands:                0
Controller Busy Time:               0
Power Cycles:                       0
Power On Hours:                     0
Unsafe Shutdowns:                   0
Media and Data Integrity Errors:    0
Critical Comp. Temperature Time:    0
```

`-i` identifies a disk, `-H` gives the drive's own verdict, `-A` its attributes, and `-a` everything. QEMU's numbers are made up, so read the names and not the values. On a real disk, the ones that matter:

| Attribute | Worry when |
| --- | --- |
| NVMe `Critical Warning` | It's anything but `0x00` |
| NVMe `Available Spare` under `Available Spare Threshold` | The drive is out of spare blocks |
| NVMe `Percentage Used` | It approaches 100, the drive's rated wear |
| NVMe `Media and Data Integrity Errors` | It's rising |
| SATA 5 `Reallocated_Sector_Ct` | It's above zero and rising |
| SATA 197 `Current_Pending_Sector` | It's above zero: sectors that couldn't be read |
| SATA 198 `Offline_Uncorrectable` | It's above zero |

`PASSED` is the drive grading itself, and drives are generous: plenty fail with `PASSED` showing. The rising counts above are better evidence. `smartctl -t short DEVICE` starts the drive's own self-test, and `smartctl -l selftest DEVICE` reads the result.

**`smartd`** is the daemon that checks every disk periodically and reports changes to the journal, or by mail. Its configuration is `/etc/smartd.conf`, where one line, `DEVICESCAN -a -m root`, means "watch every disk that supports SMART, all attributes, and mail root". It's turned off in this virtual machine, because a virtual disk has nothing worth watching, but on any physical server it should run.

```quiz
id: cr-clean
question: "`e2fsck -n` reports `clean` for a filesystem you suspect is damaged. What does that tell you?"
options:
  - text: "Only that it was unmounted properly; `-f` is needed to actually check the structure"
    correct: true
  - text: "That every inode and block has been checked and is consistent"
  - text: "That `-n` prevented the check from running"
  - text: "That the damage is in the data, which `e2fsck` never checks"
explain: "Without `-f`, `e2fsck` trusts the superblock's state field and stops. The `clri` damage above showed exactly that."
```

```quiz
id: cr-status
question: "A script runs `fsck -p` at boot and it exits with status 1. What should the script do?"
options:
  - text: "Carry on: errors were found and corrected"
    correct: true
  - text: "Stop the boot: status 1 means errors remain"
  - text: "Reboot: status 1 asks for one"
  - text: "Run it again with `-y`, since `-p` couldn't fix anything"
explain: "The codes add up: 1 corrected, 2 reboot needed, 4 uncorrected, 8 operational error. Only 4 and above need someone to look."
```

```quiz
id: cr-backup-sb
question: "An ext4 filesystem won't mount and `blkid` sees nothing on it. How do you find where its backup superblocks are?"
options:
  - text: "`mke2fs -n` on the device with the options it was made with, which reports the locations without writing"
    correct: true
  - text: "`mke2fs` on the device, which rebuilds the superblock from the backups"
  - text: "`tune2fs -l`, which reads the backups when the primary is gone"
  - text: "They're always at block 1, 2 and 3"
explain: "The locations follow from the size and block size. Without `-n`, `mke2fs` makes a new empty filesystem, so that one character matters."
```

```quiz
id: cr-xfs-log
question: "`xfs_repair` complains that a filesystem's log has unwritten changes. What do you try first?"
options:
  - text: "Mount and unmount it, so the kernel replays the log, then repair"
    correct: true
  - text: "`xfs_repair -L`, which clears the log"
  - text: "`fsck.xfs`, which handles logs"
  - text: "`xfs_repair -n`, which replays it safely"
explain: "`-L` throws away the most recent changes. Use it only when the filesystem can't be mounted to replay the log."
```

```quiz
id: cr-lostfound
question: "After a repair, `lost+found` holds a file called `#4183`. What is it?"
options:
  - text: "A file whose folder entry was lost, named after its inode number"
    correct: true
  - text: "A damaged copy of a file that's still in its folder"
  - text: "A temporary file `e2fsck` will delete on the next check"
  - text: "The 4183rd bad block found by `badblocks`"
explain: "Its contents are intact, but its name was in a folder the repair couldn't save. You decide what it was by looking inside, with `file` and `head`."
```

```quiz
id: cr-smart
question: "`smartctl -H` says `PASSED`, but `Current_Pending_Sector` has grown from 0 to 40 in a week. What's the right reading?"
options:
  - text: "The disk is failing; plan to replace it, since rising counts outweigh the drive's own verdict"
    correct: true
  - text: "The disk is healthy, as `PASSED` is the manufacturer's judgement"
  - text: "Run `badblocks -w` to fix the pending sectors"
  - text: "Run `e2fsck -c` and the count will return to 0"
explain: "The overall verdict uses thresholds that drives rarely cross before they fail. Rising error counts are the earlier signal."
```

## The commands

| Command | What it does |
| --- | --- |
| `fsck DEVICE`, `fsck -N DEVICE` | Runs the right checker, or shows which it would |
| `e2fsck -fn DEVICE` | Checks ext2/3/4 fully without changing anything |
| `e2fsck -fy DEVICE`, `e2fsck -p DEVICE` | Repairs, answering yes, or only what's safe |
| `e2fsck -b BLOCK -B SIZE DEVICE` | Repairs using a backup superblock |
| `mke2fs -n DEVICE` | Shows where the backup superblocks are, writing nothing |
| `tune2fs -c N -i PERIOD -e BEHAVIOUR -m PERCENT DEVICE` | Sets check schedule, error behaviour, reserve |
| `tune2fs -z FILE …`, `e2undo FILE DEVICE` | Saves what a change overwrites, and puts it back |
| `dumpe2fs -h DEVICE`, `dumpe2fs DEVICE` | Prints the superblock, and every group |
| `debugfs -R "COMMAND" DEVICE` | Runs one `debugfs` command, read-only |
| `debugfs -R "dump PATH FILE" DEVICE` | Rescues a file from an unmountable filesystem |
| `e2freefrag DEVICE`, `filefrag FILE`, `e4defrag -c FOLDER` | Measures fragmentation |
| `badblocks -sv DEVICE` | Reads every block, reporting failures |
| `mklost+found` | Recreates `lost+found` in the current folder |
| `xfs_info MOUNTPOINT` | Shows an XFS filesystem's geometry |
| `xfs_repair -n DEVICE`, `xfs_repair DEVICE` | Checks, or repairs, XFS |
| `xfs_db -r -c "sb 0" -c "p FIELD" DEVICE` | Reads XFS's structures |
| `xfs_fsr MOUNTPOINT` | Defragments XFS files |
| `xfsdump -l 0 -f FILE MOUNTPOINT`, `xfsrestore -f FILE FOLDER` | Dumps and restores XFS |
| `smartctl -H`, `-A`, `-a`, `-t short` DEVICE | Health verdict, attributes, everything, a self-test |
| `/etc/smartd.conf` | What `smartd` watches, and whom it tells |

```mistakes
- **Checking a mounted filesystem.** `e2fsck` refuses, and forcing it corrupts. Unmount, or check `/` from a rescue system or at boot.
- **Trusting "clean".** Without `-f`, nothing was checked.
- **Leaving out `-n` from `mke2fs` while looking for backups.** That makes a new empty filesystem over your data.
- **Running `xfs_repair -L` first.** It discards the log's last changes. Mount to replay the log, and use `-L` only when that's impossible.
- **Using `fsck` on XFS and believing it.** `fsck.xfs` does nothing. Use `xfs_repair -n`.
- **`badblocks -w` on a disk with data.** The write test overwrites every block.
- **Trusting `PASSED`.** Watch the rising counts, and run `smartd` so somebody is told.
```

## Practice

These tasks use the virtual machine. Each setup boots it fresh with a partitioned disk and does the damage described.

```task
id: cr-superblock
title: Bring back a filesystem with no superblock
goal: |
  `/dev/vdb1` held an ext4 filesystem labelled `data` with one file on it, `/report.txt`. Something has zeroed the start of the partition, and it won't mount.

  In the virtual machine:

  - Repair it from a backup superblock, so that a full check (`e2fsck -fn`) finds nothing.
  - Mount it at `/srv/data`.
setup: |
  vm stop
  vm boot --disk data:4G
  printf '%s\n' 'label: gpt' 'size=1GiB' 'size=1GiB' | vm run 'sfdisk -q /dev/vdb'
  vm run 'mkfs.ext4 -q -L data /dev/vdb1; mount /dev/vdb1 /mnt; echo quarterly > /mnt/report.txt; umount /mnt'
  vm run 'dd if=/dev/zero of=/dev/vdb1 bs=4096 count=2 conv=notrunc status=none'
hints:
  - '`mke2fs -n /dev/vdb1` lists where the backups are. It must have `-n`.'
  - '`e2fsck -b 32768 -B 4096 -fy /dev/vdb1`, then make the folder and mount it.'
checks:
  - name: the filesystem is recognised again
    run: |
      vm run 'echo $(blkid -o value -s LABEL -s TYPE /dev/vdb1)'
    expect: data ext4
    timeout: 300
  - name: it is mounted at /srv/data
    run: |
      vm run 'findmnt -no SOURCE /srv/data'
    expect: /dev/vdb1
  - name: the file survived
    run: |
      vm run 'cat /srv/data/report.txt'
    expect: quarterly
  - name: a full check finds nothing
    run: |
      vm run 'umount /srv/data && e2fsck -fn /dev/vdb1 > /dev/null 2>&1; s=$?; mount /dev/vdb1 /srv/data; echo $s'
    expect: "0"
solution: |
  vm run 'e2fsck -b 32768 -B 4096 -fy /dev/vdb1 > /dev/null; e2fsck -fy /dev/vdb1 > /dev/null; true'
  vm run 'mkdir -p /srv/data; mount /dev/vdb1 /srv/data'
```

```task
id: cr-tune
title: Make a filesystem safer
goal: |
  `/dev/vdb1` is an ext4 filesystem. In the virtual machine, change its settings so that:

  - the kernel remounts it read-only when it finds an error,
  - a full check is forced every 25 mounts and every 2 months,
  - 1% is reserved for root,
  - its label is `archive`.
setup: |
  vm stop
  vm boot --disk data:4G
  printf '%s\n' 'label: gpt' 'size=1GiB' 'size=1GiB' | vm run 'sfdisk -q /dev/vdb'
  vm run 'mkfs.ext4 -q -L data /dev/vdb1'
hints:
  - '`tune2fs` takes them all at once: `-e`, `-c`, `-i`, `-m`, `-L`.'
  - 'Two months is `-i 2m`. Check with `tune2fs -l /dev/vdb1`.'
checks:
  - name: errors remount it read-only
    run: |
      vm run 'tune2fs -l /dev/vdb1 | sed -n "s/^Errors behavior: *//p"'
    expect: Remount read-only
    timeout: 300
  - name: a check every 25 mounts
    run: |
      vm run 'tune2fs -l /dev/vdb1 | sed -n "s/^Maximum mount count: *//p"'
    expect: "25"
  - name: a check every two months
    run: |
      vm run 'tune2fs -l /dev/vdb1 | sed -n "s/^Check interval: *\([0-9]*\).*/\1/p"'
    expect: "5184000"
  - name: 1% reserved
    run: |
      vm run 't=$(tune2fs -l /dev/vdb1 | awk "/^Block count/ {print \$3}"); r=$(tune2fs -l /dev/vdb1 | awk "/^Reserved block count/ {print \$4}"); echo $(((r * 100 + t / 2) / t))'
    expect: "1"
  - name: labelled archive
    run: |
      vm run 'e2label /dev/vdb1'
    expect: archive
solution: |
  vm run 'tune2fs -e remount-ro -c 25 -i 2m -m 1 -L archive /dev/vdb1'
```

```task
id: cr-xfs
title: Repair an XFS filesystem
goal: |
  `/dev/vdb2` holds an XFS filesystem labelled `logs`, with one file, `/app.log`. Its primary superblock has been damaged, and it won't mount.

  In the virtual machine, repair it with the XFS tools, and mount it at `/srv/logs`.
setup: |
  vm stop
  vm boot --disk data:4G
  printf '%s\n' 'label: gpt' 'size=1GiB' 'size=1GiB' | vm run 'sfdisk -q /dev/vdb'
  vm run 'mkfs.xfs -q -L logs /dev/vdb2; mount /dev/vdb2 /mnt; echo started > /mnt/app.log; umount /mnt'
  vm run 'printf XXXX | dd of=/dev/vdb2 conv=notrunc status=none'
hints:
  - '`xfs_repair -n /dev/vdb2` shows what is wrong. `fsck` won''t help.'
  - '`xfs_repair /dev/vdb2` finds a secondary superblock by itself.'
checks:
  - name: a check finds nothing
    run: |
      vm run 'if mountpoint -q /srv/logs; then umount /srv/logs; fi; xfs_repair -n /dev/vdb2 > /dev/null 2>&1; s=$?; mkdir -p /srv/logs; mount /dev/vdb2 /srv/logs 2> /dev/null; echo $s'
    expect: "0"
    timeout: 300
  - name: it is mounted at /srv/logs as XFS
    run: |
      vm run 'findmnt -no SOURCE,FSTYPE /srv/logs'
    expect: /dev/vdb2 xfs
  - name: the file survived
    run: |
      vm run 'cat /srv/logs/app.log'
    expect: started
solution: |
  vm run 'xfs_repair /dev/vdb2 > /dev/null 2>&1; mkdir -p /srv/logs; mount /dev/vdb2 /srv/logs'
```
