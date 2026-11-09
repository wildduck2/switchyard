---
id: creating-filesystems
title: "Creating filesystems"
summary: "What a filesystem adds to a partition, how `mkfs` and `mke2fs` make ext2 and ext4, how `mkfs.xfs`, `mkfs.btrfs`, `mkfs.vfat` and `mkfs.exfat` differ, how to set labels and UUIDs, what each one offers, and what ZFS offers instead."
minutes: 40
objectives:
  - Say what `mkfs` does, and how it finds `mkfs.ext4` and the others
  - Make ext2 and ext4 filesystems with `mke2fs`, and read what it reports
  - Choose the inode count and block size, and say what you can't change afterwards
  - Make XFS, Btrfs, VFAT and exFAT filesystems, and read their reports
  - Set a filesystem's label and UUID
  - Compare what each filesystem offers, and say what ZFS offers instead
sources:
  - title: "mke2fs(8)"
    url: https://man7.org/linux/man-pages/man8/mke2fs.8.html
  - title: "mkfs(8)"
    url: https://man7.org/linux/man-pages/man8/mkfs.8.html
  - title: "mkfs.xfs(8)"
    url: https://man7.org/linux/man-pages/man8/mkfs.xfs.8.html
  - title: "mkfs.btrfs(8)"
    url: https://btrfs.readthedocs.io/en/latest/mkfs.btrfs.html
  - title: "btrfs-convert(8)"
    url: https://btrfs.readthedocs.io/en/latest/btrfs-convert.html
  - title: "ext4 data structures and algorithms"
    url: https://docs.kernel.org/filesystems/ext4/index.html
  - title: "OpenZFS documentation"
    url: https://openzfs.github.io/openzfs-docs/
  - title: "mkfs.fat(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/mkfs.fat.8.html
resources:
  - title: "Choosing an XFS or ext4 filesystem, Red Hat"
    url: https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/8/html/managing_file_systems/overview-of-available-file-systems_managing-file-systems
    kind: reference
    note: "A vendor's comparison, and what it recommends for which job."
  - title: "Ars Technica: Understanding ZFS"
    url: https://arstechnica.com/information-technology/2020/05/zfs-101-understanding-zfs-storage-and-performance/
    kind: article
    note: "How a pool of vdevs differs from the layered design of partitions, RAID and LVM."
---

## What a filesystem adds

A partition is a row of numbered sectors. A **filesystem** is a data structure written across those sectors that turns them into named files in folders, with owners and permissions, and a record of which sectors are free. Making one means writing that empty structure.

**`mkfs`** does that, and it isn't one program:

```console runnable
$ vm stop

$ vm boot --disk data:4G

$ vm run 'cd /usr/sbin; echo mkfs*'
mkfs mkfs.bfs mkfs.btrfs mkfs.cramfs mkfs.exfat mkfs.ext2 mkfs.ext3 mkfs.ext4 mkfs.fat mkfs.minix mkfs.msdos mkfs.ntfs mkfs.vfat mkfs.xfs

$ vm run 'mkfs -V -V -t ext4 /dev/vdb'
mkfs from util-linux 2.41.3
mkfs.ext4 /dev/vdb

$ vm run 'readlink /usr/sbin/mkfs.ext2 /usr/sbin/mkfs.ext3 /usr/sbin/mkfs.ext4'
mke2fs
mke2fs
mke2fs
```

`mkfs -t TYPE` is a small front end that runs `mkfs.TYPE`, and those are the real programs. `-V` once prints its version; twice, it prints the command it would run, and doesn't run it. `mkfs.ext2`, `mkfs.ext3` and `mkfs.ext4` are all one program, `mke2fs`, under different names: links to it, and the name it's called by picks the default settings.

Partition `/dev/vdb` for this lesson, with four small partitions:

```console runnable
$ printf '%s\n' 'label: gpt' 'size=1GiB' 'size=1GiB' 'size=1GiB' ',' | vm run 'sfdisk -q /dev/vdb; lsblk -no NAME,SIZE /dev/vdb'
vdb       4G
├─vdb1    1G
├─vdb2    1G
├─vdb3    1G
└─vdb4 1022M
```

## mke2fs and ext4

**ext4** is the default on most Linux systems. It has been stable for fifteen years and repairs itself well. Make one with `mke2fs`, or `mkfs.ext4`, which is the same program:

```console runnable
$ vm run 'mkfs.ext4 -L data /dev/vdb1'
mke2fs 1.47.2 (1-Jan-2025)
Discarding device blocks: done
Creating filesystem with 262144 4k blocks and 65536 inodes
Filesystem UUID: 9267bbd5-12c5-4c66-9e23-410df48ede02
Superblock backups stored on blocks:
	32768, 98304, 163840, 229376

Allocating group tables: done
Writing inode tables: done
Creating journal (8192 blocks): done
Writing superblocks and filesystem accounting information: done
```

Every line means something:

| Line | What it means |
| --- | --- |
| `Discarding device blocks` | It told the disk these sectors are all free, as you do on an SSD. Turn that off with `-E nodiscard` |
| `262144 4k blocks` | The filesystem's unit of allocation is 4096 bytes, even if the disk's sector is 512. The smallest file takes one block |
| `65536 inodes` | There's room for 65536 files and folders, no more. An **inode** is the record holding a file's owner, mode, size and where its blocks are. Its name isn't in it |
| `Filesystem UUID` | A random identity for this filesystem, which `fstab` can name |
| `Superblock backups` | The superblock is the master record of sizes and features. It's kept in several places because it's the one thing you can't lose. The lesson on repair uses them |
| `Creating journal` | Space for a log of changes, so a crash leaves something quick to repair |

The real size of the structure shows when you compare it with the disk: `blkid` has found a filesystem now, and 26 MiB has gone before you store anything, mostly the inode tables and the journal.

```console runnable
$ vm run 'blkid /dev/vdb1'
/dev/vdb1: LABEL="data" UUID="9267bbd5-12c5-4c66-9e23-410df48ede02" BLOCK_SIZE="4096" TYPE="ext4" PARTUUID="558bd9bb-ccab-471a-8d80-3aa0e1e3a1ab"

$ vm run 'tune2fs -l /dev/vdb1 | grep -E "^(Filesystem volume|Filesystem features|Inode count|Block count|Reserved block|Free blocks|Block size|Inode size)"'
Filesystem volume name:   data
Filesystem features:      has_journal ext_attr resize_inode dir_index orphan_file filetype extent 64bit flex_bg metadata_csum_seed sparse_super large_file huge_file dir_nlink extra_isize metadata_csum
Inode count:              65536
Block count:              262144
Reserved block count:     13107
Free blocks:              249125
Block size:               4096
Reserved blocks uid:      0 (user root)
Reserved blocks gid:      0 (group root)
Inode size:               256
```

`Reserved block count` is the 5% only `root` may use, 13107 of 262144, and `Reserved blocks uid` and `gid` say who that is. It keeps a full disk from locking out `root` and stopping the logging daemons, and it also reduces fragmentation, because the disk never quite fills. On a big data disk, 5% is a lot to reserve, and `-m 1` when making it, or `tune2fs -m 1` later, sets 1%.

### Choosing with options

The options decide things that are permanent, and you should know which those are:

| Option | Sets | Can it change later? |
| --- | --- | --- |
| `-t ext2`, `ext3`, `ext4` | The feature set | Features can be added with `tune2fs -O`. Going backwards is hard |
| `-L NAME` | The label, up to 16 characters | Yes, `e2label` or `tune2fs -L` |
| `-U UUID` | The UUID | Yes, unmounted, with `tune2fs -U` |
| `-b SIZE` | Block size, 1024, 2048 or 4096 | No |
| `-i BYTES` | One inode per this many bytes, 16384 by default | No |
| `-N NUMBER` | The number of inodes, directly | No |
| `-I SIZE` | Inode size, 256 by default | No |
| `-m PERCENT` | Reserved for root, 5 by default | Yes, `tune2fs -m` |
| `-n` | Changes nothing, only says what it would do | |

`-n` is how you see a choice's effect:

```console runnable
$ vm run 'mke2fs -n -t ext4 -q /dev/vdb1'
Creating filesystem with 262144 4k blocks and 65536 inodes
Filesystem UUID: 15d95544-176f-49c9-af3b-05324687b06f
Superblock backups stored on blocks:
	32768, 98304, 163840, 229376

$ vm run 'mke2fs -n -t ext4 -q -i 4096 /dev/vdb1'
Creating filesystem with 262144 4k blocks and 262144 inodes
Filesystem UUID: cf524ba6-a041-41a4-ae9a-20e17213b284
Superblock backups stored on blocks:
	32768, 98304, 163840, 229376

$ vm run 'mke2fs -n -t ext4 -q -b 1024 /dev/vdb1'
Creating filesystem with 1048576 1k blocks and 65536 inodes
Filesystem UUID: 88f79ac1-c41c-41fc-9e79-1a5be87a7e5f
Superblock backups stored on blocks:
	8193, 24577, 40961, 57345, 73729, 204801, 221185, 401409, 663553,
	1024001
```

The second is the one you'd want for a mail spool or a cache holding millions of tiny files: an inode for each block. Running out of inodes with free blocks left is a real failure, the lesson on disk usage reproduces it, and on ext4 the count can't be changed afterwards. That's why the choice is here. A disk of large videos might go the other way with `-T largefile`.

### ext2

**ext2** is ext4's ancestor with no journal. Without a journal, a crash means a full check of the disk, which grows with its size. So it's only for small things where writes are rare, or for flash where you'd rather not write a journal:

```console runnable
$ vm run 'mke2fs -q -t ext2 -L old /dev/vdb2; blkid -s TYPE -s LABEL /dev/vdb2'
/dev/vdb2: LABEL="old" TYPE="ext2"

$ vm run 'tune2fs -l /dev/vdb2 | grep features'
Filesystem features:      ext_attr resize_inode dir_index filetype sparse_super large_file
```

`has_journal` is gone, and `extent` with it. **ext3** is ext2 plus `has_journal`, and it survives mostly as a mount type. Nothing new is made with it, though `tune2fs -j` turns ext2 into ext3 in place.

## XFS

**XFS** came from SGI in the 1990s for very large files on many disks, and it's the default on Red Hat's systems. Its report is laid out quite differently:

```console runnable
$ vm run 'mkfs.xfs -L logs /dev/vdb2'
mkfs.xfs: /dev/vdb2 appears to contain an existing filesystem (ext2).
mkfs.xfs: Use the -f option to force overwrite.

$ vm run 'mkfs.xfs -f -L logs /dev/vdb2'
meta-data=/dev/vdb2              isize=512    agcount=4, agsize=65536 blks
         =                       sectsz=512   attr=2, projid32bit=1
         =                       crc=1        finobt=1, sparse=1, rmapbt=1
         =                       reflink=1    bigtime=1 inobtcount=1 nrext64=1
         =                       exchange=0   metadir=0
data     =                       bsize=4096   blocks=262144, imaxpct=25
         =                       sunit=0      swidth=0 blks
naming   =version 2              bsize=4096   ascii-ci=0, ftype=1, parent=0
log      =internal log           bsize=4096   blocks=16384, version=2
         =                       sectsz=512   sunit=0 blks, lazy-count=1
realtime =none                   extsz=4096   blocks=0, rtextents=0
         =                       rgcount=0    rgsize=0 extents
         =                       zoned=0      start=0 reserved=0
Discarding blocks...Done.
```

The first thing it did was refuse. `mkfs.xfs` looks before it writes, and `-f` is what you say when you meant it. `mke2fs` asks the same question at a terminal.

The lines that matter:

| Field | What it means |
| --- | --- |
| `isize=512` | Inode size |
| `agcount=4, agsize=65536 blks` | XFS divides itself into **allocation groups**, here 4, each with its own free space and inodes, so many threads can allocate at once. That's its main idea |
| `crc=1` | Metadata has checksums |
| `reflink=1` | Files can share blocks, so copying with `cp --reflink` is instant |
| `bsize=4096`, `blocks=262144` | Block size and count |
| `imaxpct=25` | Up to 25% of the space may become inodes. There's no fixed inode count, so unlike ext4 it can't run out with space free |
| `log =internal log` | The journal, inside the filesystem. An external log on a faster disk is possible |
| `sunit`, `swidth` | Stripe sizes, which it reads from RAID so its writes line up |

Two things you can't do to XFS: **shrink it**, ever, and repair it with `fsck`, because `fsck.xfs` is an empty program that does nothing and exits. XFS's own tools are in the lesson on checking. Growing happens while mounted, with `xfs_growfs`.

## Btrfs

**Btrfs** is a *copy-on-write* filesystem. It doesn't overwrite a block; it writes the new version elsewhere and changes the pointer. That makes snapshots nearly free, and it checksums data as well as metadata. It has its own volume manager too, so it can span disks:

```console runnable
$ vm run 'mkfs.btrfs -L pool /dev/vdb3'
btrfs-progs v6.17.1
See https://btrfs.readthedocs.io for more information.

Performing full device TRIM /dev/vdb3 (1.00GiB) ...
Label:              pool
UUID:               a821ca6f-5d46-476c-b462-0925c3607ec8
Node size:          16384
Sector size:        4096	(CPU page size: 4096)
Filesystem size:    1.00GiB
Block group profiles:
  Data:             single            8.00MiB
  Metadata:         DUP              51.19MiB
  System:           DUP               8.00MiB
SSD detected:       no
Zoned device:       no
Features:           extref, skinny-metadata, no-holes, free-space-tree
Checksum:           crc32c
Number of devices:  1
Devices:
   ID        SIZE  PATH
    1     1.00GiB  /dev/vdb3

```

- **`Node size`** is the size of its B-tree nodes. Everything in Btrfs is a B-tree.
- **`Metadata: DUP`** keeps two copies of all metadata, even on one disk, since a checksum that fails is only useful if there's a second copy to read.
- **`Data: single`** has one copy, since a second would halve your space.
- **`Checksum: crc32c`** is what lets it say a file is wrong, where ext4 would hand back the bad bytes.

```console runnable
$ vm run 'btrfs filesystem show /dev/vdb3'
Label: 'pool'  uuid: a821ca6f-5d46-476c-b462-0925c3607ec8
	Total devices 1 FS bytes used 144.00KiB
	devid    1 size 1.00GiB used 126.38MiB path /dev/vdb3

```

The next module has a whole lesson on Btrfs, covering subvolumes, snapshots and RAID. For creating, there's one more tool: **btrfs, btrfs-convert** turns an existing ext4 filesystem into Btrfs in place, keeping the old one's metadata in a saved image you can roll back to with `btrfs-convert -r`. Take a backup anyway, because it's the rare case where you're rewriting a filesystem under its own data.

## VFAT and exFAT

These two aren't for Linux systems. They're for moving files between Linux and everything else, and the first one is what UEFI requires:

```console runnable
$ vm run 'mkfs.vfat -F 32 -n USBKEY /dev/vdb4'
mkfs.fat 4.2 (2021-01-31)

$ vm run 'blkid /dev/vdb4'
/dev/vdb4: LABEL_FATBOOT="USBKEY" LABEL="USBKEY" UUID="7034-19ED" BLOCK_SIZE="512" TYPE="vfat" PARTUUID="5980c6b1-31c7-46c2-925a-9ecea047135f"

$ vm run 'mkfs.exfat -L CAMERA /dev/vdb4'
exfatprogs version : 1.3.2
Discarding blocks: done
Creating exFAT filesystem(/dev/vdb4, cluster size=32768)

Writing volume boot record: done
Writing backup volume boot record: done
Fat table creation: done
Allocation bitmap creation: done
Upcase table creation: done
Writing root directory entry: done
Synchronizing...

exFAT format complete!

$ vm run 'blkid /dev/vdb4'
/dev/vdb4: LABEL="CAMERA" UUID="FEF7-F70E" BLOCK_SIZE="512" TYPE="exfat" PARTUUID="5980c6b1-31c7-46c2-925a-9ecea047135f"
```

- **`-F 32`** chooses FAT32 over FAT12 or FAT16. `mkfs.vfat` picks by size otherwise, and for an ESP you want 32.
- **The UUID is short**, `7034-19ED`, 32 bits. It's really a serial number, so it can clash, and it's what shows in `fstab` for an ESP.
- **`LABEL_FATBOOT`** is a second copy of the label, in the boot sector.
- **The label is uppercase** only because that's what was asked for. FAT and exFAT store case but compare without it, and neither has Unix owners or permissions. Mount options set them for the whole filesystem instead.
- **The `PARTUUID` hasn't changed**: that's the partition's, in the table, and `mkfs` doesn't touch it.
- **FAT32's largest file is 4 GiB minus a byte.** exFAT has no such limit, which is why it's what cameras and big USB sticks use.
- **Neither has a journal.** Pull the stick out early and you risk the file table.

## Labels and UUIDs, after the fact

Each family has its own tool. All of them work on an unmounted filesystem, and some on a mounted one:

| Filesystem | Label | UUID |
| --- | --- | --- |
| ext2, ext3, ext4 | `e2label DEVICE NAME` or `tune2fs -L NAME DEVICE` | `tune2fs -U random DEVICE` |
| XFS | `xfs_admin -L NAME DEVICE` | `xfs_admin -U generate DEVICE` |
| Btrfs | `btrfs filesystem label DEVICE NAME` | `btrfstune -u DEVICE` |
| VFAT | `fatlabel DEVICE NAME` | `mkfs.vfat -i ID`, when making it |
| exFAT | `tune.exfat -L NAME DEVICE` | `tune.exfat -I ID DEVICE` |

```console runnable
$ vm run 'e2label /dev/vdb1; e2label /dev/vdb1 archive; e2label /dev/vdb1'
data
archive

$ vm run 'tune2fs -U 11111111-2222-3333-4444-555555555555 /dev/vdb1'
tune2fs 1.47.2 (1-Jan-2025)

$ vm run 'blkid -s LABEL -s UUID /dev/vdb1'
/dev/vdb1: LABEL="archive" UUID="11111111-2222-3333-4444-555555555555"

$ vm run 'xfs_admin -lu /dev/vdb2'
label = "logs"
UUID = 1de38667-06b8-47a4-80f7-88722210313e

$ vm run 'findfs LABEL=archive'
/dev/vdb1
```

The reason to change a UUID is when you've cloned a disk. Two filesystems with the same UUID on one machine makes `mount UUID=…` take whichever it sees first, and XFS flatly refuses to mount the second of a pair.

## What each one offers

| | ext4 | XFS | Btrfs | VFAT | exFAT |
| --- | --- | --- | --- | --- | --- |
| Journal or equivalent | Journal | Journal | Copy-on-write | None | None |
| Largest file | 16 TiB | 8 EiB | 16 EiB | 4 GiB | 16 EiB |
| Largest filesystem | 1 EiB | 8 EiB | 16 EiB | 2 TiB | 128 PiB |
| Inodes | Fixed when made | Grow as needed | Grow as needed | n/a | n/a |
| Can shrink | Yes, unmounted | No | Yes, mounted | No | No |
| Can grow | Yes, mounted | Yes, mounted | Yes, mounted | Hardly | No |
| Snapshots | No, use LVM | No, use LVM | Yes | No | No |
| Checksums on data | No | No | Yes | No | No |
| Unix owners and modes | Yes | Yes | Yes | No | No |
| Use it for | General use, and when unsure | Large files, many threads | Snapshots, one-machine multi-disk | The ESP, old USB | Big USB, cameras |

If you have no reason to choose, choose ext4. If you've got a specific need, the table says what to look at.

## What ZFS offers instead

**ZFS** does what the whole of this and the next module's stack does, as one piece of software. Rather than a partition and an LVM volume and a filesystem, you have a **pool** made of disks, and any number of **datasets** that share its space with no fixed size. It checksums everything, and on redundant disks it repairs bad blocks as it reads them, where RAID has no idea which copy is right. Snapshots, clones, compression and replication with `zfs send` are built in.

Ubuntu packages it, but it isn't part of the kernel's own source, because its CDDL licence and the kernel's GPL are widely held to clash. That's the reason it comes as an out-of-tree module, and it's why you'd want to check what your distribution supports before relying on it. It also wants memory and plenty of it for its cache, and adding to a pool is more restricted than growing LVM. Its use is big storage servers, and this course won't go past this paragraph.

```quiz
id: cf-inode-count
question: "An ext4 filesystem holds millions of 1 KiB files and reports `No space left on device` with half its blocks free. What decided that, and when?"
options:
  - text: "The inode count, fixed by `-i` or `-N` when the filesystem was made"
    correct: true
  - text: "The reserved block count, which `tune2fs -m 0` would fix"
  - text: "The block size, which is too large at 4096"
  - text: "The journal, which has filled up"
explain: "ext4 sets its inode count when it's made, and every file needs one. XFS and Btrfs make them as needed, so they don't fail this way."
```

```quiz
id: cf-mkfs
question: "What's `mkfs.ext4`?"
options:
  - text: "`mke2fs` under another name, with ext4's defaults picked by that name"
    correct: true
  - text: "A wrapper that calls `mkfs -t ext4`"
  - text: "A separate program that's replaced `mke2fs`"
  - text: "A script around `tune2fs`"
explain: "It's the other way about: `mkfs -t ext4` is the wrapper, which runs `mkfs.ext4`, which is `mke2fs`."
```

```quiz
id: cf-fsck-xfs
question: "What does `fsck.xfs` do?"
options:
  - text: "Nothing: it's a stub that exits, because XFS replays its log at mount and repair is `xfs_repair`"
    correct: true
  - text: "It runs `xfs_repair` with the safe options"
  - text: "It checks XFS's journal, and the rest is left to `xfs_db`"
  - text: "It converts XFS's report into `e2fsck`'s format"
explain: "It exists only so the boot-time `fsck` machinery has something to call. The next lessons use the real tools."
```

```quiz
id: cf-uuid
question: "You've copied a disk with `dd`, and now both copies are in one machine. What should you do first?"
options:
  - text: "Give the copy's filesystem a new UUID, since a UUID that's on two disks makes mounting by UUID unpredictable"
    correct: true
  - text: "Nothing: the kernel gives each disk its own UUID at boot"
  - text: "Reformat the copy, as a copied filesystem can't be mounted"
  - text: "Change the label; the UUID is derived from it"
explain: "UUIDs are written once and copied byte for byte. `tune2fs -U random` or `xfs_admin -U generate` fix it."
```

```quiz
id: cf-partuuid
question: "After `mkfs.exfat` over a VFAT filesystem on a partition, `blkid` shows a new `UUID` and the same `PARTUUID`. Why?"
options:
  - text: "`PARTUUID` is in the partition table, and `mkfs` writes only inside the partition"
    correct: true
  - text: "exFAT reuses the UUID of the filesystem before it"
  - text: "`blkid` caches `PARTUUID` until reboot"
  - text: "`PARTUUID` is calculated from the partition's start sector"
explain: "A filesystem's identity is inside it, and a partition's is in the table. That's why `fstab` and bootloaders can use either, with different effects."
```

```quiz
id: cf-zfs
question: "What's ZFS's main structural difference from the ext4-on-LVM-on-RAID stack?"
options:
  - text: "One system does the job of all three: a pool of disks and datasets that share its space, with checksums used to repair"
    correct: true
  - text: "It needs no disks of its own, since it stores data in files on ext4"
  - text: "It's a kernel feature that LVM and RAID are built on"
  - text: "It has no snapshots, relying on the layers under it"
explain: "Because it knows both the data and the disks, it can tell which copy is right and repair it. A plain RAID below a filesystem can't."
```

## The commands

| Command | What it does |
| --- | --- |
| `mkfs -t TYPE DEVICE` | Runs `mkfs.TYPE` |
| `mke2fs -t ext4 -L NAME DEVICE`, `mkfs.ext4` | Makes ext4 |
| `mke2fs -t ext2 DEVICE` | Makes ext2, with no journal |
| `mke2fs -n …` | Reports what it would do, changing nothing |
| `mke2fs -i BYTES`, `-N COUNT`, `-b SIZE`, `-m PERCENT` | Sets inode density, inode count, block size, root's reserve |
| `mkfs.xfs -L NAME DEVICE`, `-f` | Makes XFS, and `-f` overwrites what's there |
| `mkfs.btrfs -L NAME DEVICE` | Makes Btrfs |
| `btrfs-convert DEVICE`, `btrfs-convert -r DEVICE` | Converts ext4 to Btrfs, and rolls it back |
| `btrfs filesystem show` | Shows Btrfs filesystems |
| `mkfs.vfat -F 32 -n NAME DEVICE` | Makes FAT32 |
| `mkfs.exfat -L NAME DEVICE` | Makes exFAT |
| `e2label DEVICE [NAME]`, `tune2fs -L NAME DEVICE` | Reads or sets an ext label |
| `tune2fs -U random DEVICE` | Gives an ext filesystem a new UUID |
| `xfs_admin -lu`, `-L NAME`, `-U generate` | Reads or sets an XFS label and UUID |
| `tune2fs -l DEVICE` | Lists an ext filesystem's settings |
| `blkid`, `findfs` | Identifies what's on a device, or finds a device by name |

```mistakes
- **`mkfs` on the wrong device.** It doesn't always ask. Read `lsblk` first, and note that `mke2fs` only asks at a terminal, so a script gets no warning.
- **Making a filesystem on the whole disk when a partition is there.** `mkfs /dev/vdb` overwrites the table. Mean `/dev/vdb1`.
- **Taking ext4's inode default for a mail spool.** One inode per 16 KiB runs out with tiny files, and it can't be fixed without remaking the filesystem. Use `-i` or `-N`.
- **Picking XFS for a volume you might shrink.** It can't, ever. If shrinking is part of the plan, use ext4.
- **`fsck.xfs` and assuming the job's done.** It does nothing and says nothing. Use `xfs_repair`.
- **Using VFAT for a file over 4 GiB.** The copy fails partway. Use exFAT.
```

## Practice

These tasks use the virtual machine with a blank disk. Each setup boots it fresh, and partitions it.

```task
id: cf-make
title: Make three filesystems
goal: |
  `/dev/vdb` has three partitions. In the virtual machine:

  - Make `/dev/vdb1` ext4, labelled `data`, with 1% reserved for root.
  - Make `/dev/vdb2` XFS, labelled `logs`.
  - Make `/dev/vdb3` FAT32, labelled `USBKEY`.

  Then write to `/home/learner/uuid.txt` in the node the UUID of `/dev/vdb1`, alone.
setup: |
  vm stop
  vm boot --disk data:4G
  printf '%s\n' 'label: gpt' 'size=1GiB' 'size=1GiB' 'size=1GiB' | vm run 'sfdisk -q /dev/vdb'
  rm -f /home/learner/uuid.txt
hints:
  - '`mkfs.ext4 -L data -m 1 /dev/vdb1`. Through `vm run` it is not at a terminal, so it does not ask.'
  - '`blkid -o value -s UUID /dev/vdb1` prints the UUID alone.'
checks:
  - name: vdb1 is ext4 labelled data
    run: |
      vm run 'echo $(blkid -o value -s TYPE -s LABEL /dev/vdb1)'
    expect: data ext4
    timeout: 300
  - name: its reserve is 1%
    run: |
      vm run 't=$(tune2fs -l /dev/vdb1 | awk "/^Block count/ {print \$3}"); r=$(tune2fs -l /dev/vdb1 | awk "/^Reserved block count/ {print \$4}"); echo $(((r * 100 + t / 2) / t))'
    expect: "1"
  - name: vdb2 is XFS labelled logs
    run: |
      vm run 'echo $(blkid -o value -s TYPE -s LABEL /dev/vdb2)'
    expect: logs xfs
  - name: vdb3 is FAT32 labelled USBKEY
    run: |
      vm run 'echo $(blkid -o value -s LABEL -s TYPE /dev/vdb3)'
    expect: USBKEY vfat
  - name: uuid.txt holds vdb1's UUID
    run: |
      vm run 'blkid -o value -s UUID /dev/vdb1' | cmp - /home/learner/uuid.txt && echo same
    expect: same
solution: |
  vm run 'mkfs.ext4 -q -L data -m 1 /dev/vdb1'
  vm run 'mkfs.xfs -q -L logs /dev/vdb2'
  vm run 'mkfs.vfat -F 32 -n USBKEY /dev/vdb3'
  vm run 'blkid -o value -s UUID /dev/vdb1' > /home/learner/uuid.txt
```

```task
id: cf-inodes
title: Make a filesystem for many small files
goal: |
  `/dev/vdb1` is a 1 GiB partition that will hold about 200000 very small files. The default of one inode per 16 KiB gives about 65000 inodes.

  - Make it ext4, labelled `spool`, with at least 200000 inodes.
  - Write its inode count, as `tune2fs -l` reports it, to `/home/learner/inodes.txt` in the node, as a number alone.
setup: |
  vm stop
  vm boot --disk data:4G
  printf '%s\n' 'label: gpt' 'size=1GiB' | vm run 'sfdisk -q /dev/vdb'
  rm -f /home/learner/inodes.txt
hints:
  - '`-N` sets the count directly, and `-i` sets the ratio. `mke2fs -n` shows the result without doing it.'
  - '`tune2fs -l /dev/vdb1 | awk ''/^Inode count/ {print $3}''`.'
checks:
  - name: vdb1 is ext4 labelled spool
    run: |
      vm run 'echo $(blkid -o value -s TYPE -s LABEL /dev/vdb1)'
    expect: spool ext4
    timeout: 300
  - name: it has at least 200000 inodes
    run: |
      vm run 'n=$(tune2fs -l /dev/vdb1 | awk "/^Inode count/ {print \$3}"); [ "$n" -ge 200000 ] && echo enough'
    expect: enough
  - name: inodes.txt holds the count
    run: |
      vm run 'tune2fs -l /dev/vdb1 | awk "/^Inode count/ {print \$3}"' | cmp - /home/learner/inodes.txt && echo same
    expect: same
solution: |
  vm run 'mkfs.ext4 -q -L spool -N 200000 /dev/vdb1'
  vm run 'tune2fs -l /dev/vdb1 | awk "/^Inode count/ {print \$3}"' > /home/learner/inodes.txt
```
