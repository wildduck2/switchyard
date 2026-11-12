---
id: block-devices-and-partitions
title: "Block devices and partitions"
summary: "What a disk looks like to the kernel: sectors and major and minor numbers, what `lsblk`, `blkid`, `/sys/block` and `/dev/disk` each tell you, the difference between GPT and MBR, and partitioning a disk with `fdisk`, `gdisk`, `sfdisk` and `parted`."
minutes: 45
objectives:
  - List disks and partitions with `lsblk`, and find what is on them with `blkid`
  - Read a disk's size and sectors under `/sys/block`, and its stable names under `/dev/disk`
  - Say how GPT and MBR differ, and what a protective MBR is for
  - Partition a disk with `fdisk`, `gdisk`, `sfdisk` and `parted`
  - Save a partition table to a file with `sfdisk -d`, restore it, and wipe one with `wipefs`
sources:
  - title: "lsblk(8)"
    url: https://man7.org/linux/man-pages/man8/lsblk.8.html
  - title: "blkid(8)"
    url: https://man7.org/linux/man-pages/man8/blkid.8.html
  - title: "fdisk(8)"
    url: https://man7.org/linux/man-pages/man8/fdisk.8.html
  - title: "sfdisk(8)"
    url: https://man7.org/linux/man-pages/man8/sfdisk.8.html
  - title: "gdisk(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/gdisk.8.html
  - title: "GNU Parted manual"
    url: https://www.gnu.org/software/parted/manual/parted.html
  - title: "wipefs(8)"
    url: https://man7.org/linux/man-pages/man8/wipefs.8.html
  - title: "partx(8)"
    url: https://man7.org/linux/man-pages/man8/partx.8.html
resources:
  - title: "Rod Smith: GPT fdisk Tutorial"
    url: https://www.rodsbooks.com/gdisk/
    kind: guide
    note: "A long, careful account of GPT, by the author of `gdisk`."
  - title: "UEFI Specification: GUID Partition Table Disk Layout"
    url: https://uefi.org/specs/UEFI/2.10/05_GUID_Partition_Table_Format.html
    kind: spec
    note: "Where the GPT layout is defined, sector by sector."
---

## A block device

A disk, to the kernel, is a **block device**: a numbered row of fixed-size sectors that can be read or written in any order. `lsblk` lists them. Boot the machine with one blank disk:

```console runnable
$ vm stop

$ vm boot --disk data:4G

$ vm run lsblk
NAME    MAJ:MIN RM  SIZE RO TYPE MOUNTPOINTS
sr0      11:0    1 1024M  1 rom
vda     253:0    0   16G  0 disk
├─vda1  253:1    0 14.9G  0 part /
├─vda13 253:13   0 1023M  0 part /boot
├─vda14 253:14   0    4M  0 part
└─vda15 253:15   0  106M  0 part /boot/efi
vdb     253:16   0    4G  0 disk
```

| Column | What it says |
| --- | --- |
| `NAME` | The name under `/dev`. The letters come from the driver: `vd` is virtio, `sd` is SATA, SCSI and USB, `nvme0n1` is NVMe |
| `MAJ:MIN` | The major and minor device numbers, which are what a device file really points at. The major names the driver |
| `RM` | 1 if it's removable |
| `SIZE` | Its size, in powers of 1024 |
| `RO` | 1 if it's read-only |
| `TYPE` | `disk`, `part`, `rom`, and later `lvm`, `raid1` or `crypt` |
| `MOUNTPOINTS` | Where it's mounted, which may be several places |

`vdb` is the blank disk. `sr0` is the CD drive QEMU gives a machine unless told not to, with no disc in it, and it's nothing to do with this lesson. A partition's number is in its minor number too: `vda13` is `253:13`, the disk's own minor plus 13.

`lsblk` with `-f` shows filesystems instead, and `-d` shows only disks. `-o` picks columns, and `lsblk --help` lists them all:

```console runnable
$ vm run 'lsblk -f /dev/vda'
NAME    FSTYPE FSVER LABEL           UUID                                 FSAVAIL FSUSE% MOUNTPOINTS
vda
├─vda1  ext4   1.0   cloudimg-rootfs a9c87573-c170-44a0-8c14-09fcc03a56a9   11.8G    18% /
├─vda13 ext4   1.0   BOOT            a09eb40e-ee73-47d1-816b-80e2c7f3791e  731.9M    19% /boot
├─vda14
└─vda15 vfat   FAT32 UEFI            1709-D254                              98.1M     6% /boot/efi

$ vm run 'lsblk -do NAME,SIZE,ROTA,PHY-SEC,LOG-SEC,MODEL,SERIAL'
NAME  SIZE ROTA PHY-SEC LOG-SEC MODEL        SERIAL
sr0  1024M    0     512     512 QEMU DVD-ROM QM00005
vda    16G    1     512     512
vdb     4G    1     512     512              data
```

`ROTA` is 1 for a spinning disk, and a virtual disk just reports what QEMU told it. `PHY-SEC` and `LOG-SEC` are the sector sizes, which this lesson comes back to.

## What the kernel knows, under /sys

`lsblk` reads most of that from `/sys/block`, which holds a folder per disk. `loop0` to `loop7` are loop devices, each able to make a file look like a disk, and the kernel makes eight before anyone asks for one:

```console runnable
$ vm run 'ls /sys/block'
loop0
loop1
loop2
loop3
loop4
loop5
loop6
loop7
sr0
vda
vdb

$ vm run 'cd /sys/block/vdb; cat size; cat queue/logical_block_size; cat queue/physical_block_size; cat queue/rotational; cat ro; cat removable; cat dev'
8388608
512
512
1
0
0
253:16
```

- **`size`** is in 512-byte sectors, always, whatever the disk's real sector size. 8388608 × 512 = 4294967296 bytes, which is 4 GiB.
- **`logical_block_size`** is the smallest unit you can address. Software sees this one.
- **`physical_block_size`** is the smallest unit the disk really writes. Modern drives often have 4096 here with 512 above ("512e"), and writing across a physical sector boundary makes them read, change and rewrite it. That's why partitions start on a boundary of 1 MiB (next section).
- **`dev`** is the major and minor number again.

`blockdev` asks the kernel the same questions through its ioctl interface, and the next module uses it to change some of these. `/sys/block/vda/vda1/` is the same idea for a partition, with `start` and `size`:

```console runnable
$ vm run 'cat /sys/block/vda/vda1/start /sys/block/vda/vda1/size'
2324480
31229919
```

## Names that stay put

`vdb` is only "the disk found second". udev makes stable names as symbolic links under `/dev/disk`:

```console runnable
$ vm run 'ls /dev/disk'
by-designator
by-diskseq
by-id
by-label
by-partlabel
by-partuuid
by-path
by-uuid

$ vm run 'find /dev/disk/by-id -type l -printf "%f -> %l\n" | sort'
ata-QEMU_DVD-ROM_QM00005 -> ../../sr0
virtio-data -> ../../vdb

$ vm run 'find /dev/disk/by-label -type l -printf "%f -> %l\n" | sort'
BOOT -> ../../vda13
UEFI -> ../../vda15
cloudimg-rootfs -> ../../vda1
```

| Folder | Named after | Survives |
| --- | --- | --- |
| `by-id` | The disk's model and serial number | Moving it to another port, but not replacing it |
| `by-path` | The bus and slot it's plugged into | Replacing the disk, but not moving it |
| `by-uuid` | The filesystem's UUID | Everything, until you `mkfs` |
| `by-label` | The filesystem's label | The same, but you choose it, so it can clash |
| `by-partuuid`, `by-partlabel` | The GPT partition's own UUID and name | `mkfs`, since they're in the table |
| `by-designator` | What a partition of the disk the system booted from is for, read from its GPT type: here `root`, `esp` and `xbootldr`, the last being `/boot` | Replacing the disk, if the new partitions get the same types |
| `by-diskseq` | A number the kernel gives each disk as it appears, never reused before a reboot | Nothing: a disk that comes back gets a new number |

## blkid: what is on it

`blkid` reads the start of a device and says what it finds:

```console runnable
$ vm run 'blkid /dev/vda1 /dev/vda15 /dev/vdb; echo status $?'
/dev/vda1: LABEL="cloudimg-rootfs" UUID="a9c87573-c170-44a0-8c14-09fcc03a56a9" BLOCK_SIZE="4096" TYPE="ext4" PARTLABEL="cloudimg-rootfs" PARTUUID="2029472a-290f-42d4-b2ff-800373e9aa97"
/dev/vda15: LABEL_FATBOOT="UEFI" LABEL="UEFI" UUID="1709-D254" BLOCK_SIZE="512" TYPE="vfat" PARTUUID="cf77c2f0-fae4-4654-b834-b6388d9692fe"
status 0
```

`vdb` printed nothing, and yet the status is 0 because the others matched. Alone, it would be status 2, which is how a script tells that a disk is blank. `blkid -o value -s UUID /dev/vda1` prints a single value, and `findfs LABEL=BOOT` goes the other way, from a label or UUID to the device.

## Two partition tables

There are two kinds of table in use.

**MBR**, also called `dos` or `msdos`, dates from 1983. It's 64 bytes inside the disk's first sector. It has room for four *primary* partitions, and each entry stores its start and length in 32 bits, so with 512-byte sectors it can't reach past 2 TiB. If you want more than four, one primary is made *extended*, a container for *logical* partitions, which are numbered from 5 and linked in a chain. Each partition's type is one byte, such as `83` for Linux.

**GPT**, the GUID Partition Table, comes with UEFI. Sector 0 still holds an MBR, but one with a single entry covering the whole disk. That's the **protective MBR**, and it's there so an old tool sees the disk as full rather than empty, and doesn't "helpfully" format it. The real table starts in sector 1:

| | MBR | GPT |
| --- | --- | --- |
| Where | Sector 0 | Header in sector 1, entries in sectors 2–33, and a backup copy at the end of the disk |
| Largest disk | 2 TiB with 512-byte sectors | 8 ZiB |
| Partitions | 4 primary, or 3 and any number of logical | 128 by default |
| Partition type | One byte, `83` | A 16-byte GUID, `0FC63DAF-…` |
| Partition identity | Disk ID and a number | A UUID and a name of its own |
| Damage to the table | No copy | A backup, and checksums |

Use GPT on anything new. Meet MBR on older machines and on small USB sticks.

## fdisk

`fdisk` is interactive, and its changes stay in memory until you press `w`. It reads and writes both kinds of table. Try it, and see what you'd do by hand. A typed session looks like this:

```console
$ sudo fdisk /dev/vdb

Welcome to fdisk (util-linux 2.41.3).
Changes will remain in memory only, until you decide to write them.
Be careful before using the write command.

Device does not contain a recognized partition table.
Created a new DOS (MBR) disklabel with disk identifier 0x1f35401a.

Command (m for help): g
Created a new GPT disklabel (GUID: BDCFB877-CAC5-4D8D-A98D-46A386BDD867).

Command (m for help): n
Partition number (1-128, default 1):
First sector (2048-8388574, default 2048):
Last sector, +/-sectors or +/-size{K,M,G,T,P} (2048-8388574, default 8388574): +1G

Created a new partition 1 of type 'Linux filesystem' and of size 1 GiB.

Command (m for help): w
The partition table has been altered.
Calling ioctl() to re-read partition table.
Syncing disks.
```

The commands you need:

| Key | What it does |
| --- | --- |
| `m` | Prints the help |
| `p` | Prints the table as it is now in memory |
| `g` | Starts a new empty GPT table |
| `o` | Starts a new empty MBR table |
| `n` | Adds a partition |
| `d` | Deletes one |
| `t` | Changes a partition's type |
| `l` | Lists the types |
| `w` | Writes and quits |
| `q` | Quits without writing anything |

`fdisk -l` just prints a table. On a blank disk there is nothing under the header:

```console runnable
$ vm run 'fdisk -l /dev/vdb'
Disk /dev/vdb: 4 GiB, 4294967296 bytes, 8388608 sectors
Units: sectors of 1 * 512 = 512 bytes
Sector size (logical/physical): 512 bytes / 512 bytes
I/O size (minimum/optimal): 512 bytes / 512 bytes
```

## sfdisk: a table as a script

`sfdisk` does the same work from text, and that's what you want on a machine you can't sit in front of, or when you need the same layout ten times. It reads a description on standard input:

```sh runnable
cat > /tmp/layout <<'EOF'
label: gpt
name=boot, size=512MiB, type=uefi
name=root, size=2GiB, type=linux
name=swap, size=512MiB, type=swap
name=data, type=linux
EOF
```

```console runnable
$ vm run 'sfdisk /dev/vdb' < /tmp/layout
Checking that no-one is using this disk right now ... OK

Disk /dev/vdb: 4 GiB, 4294967296 bytes, 8388608 sectors
Units: sectors of 1 * 512 = 512 bytes
Sector size (logical/physical): 512 bytes / 512 bytes
I/O size (minimum/optimal): 512 bytes / 512 bytes

>>> Script header accepted.
>>> Created a new GPT disklabel (GUID: 9C88D9C1-3E90-4D6F-8D97-DC3065FDBB50).
/dev/vdb1: Created a new partition 1 of type 'EFI System' and of size 512 MiB.
/dev/vdb2: Created a new partition 2 of type 'Linux filesystem' and of size 2 GiB.
/dev/vdb3: Created a new partition 3 of type 'Linux swap' and of size 512 MiB.
/dev/vdb4: Created a new partition 4 of type 'Linux filesystem' and of size 1022 MiB.
/dev/vdb5: Done.

New situation:
Disklabel type: gpt
Disk identifier: 9C88D9C1-3E90-4D6F-8D97-DC3065FDBB50

Device       Start     End Sectors  Size Type
/dev/vdb1     2048 1050623 1048576  512M EFI System
/dev/vdb2  1050624 5244927 4194304    2G Linux filesystem
/dev/vdb3  5244928 6293503 1048576  512M Linux swap
/dev/vdb4  6293504 8386559 2093056 1022M Linux filesystem

The partition table has been altered.
Calling ioctl() to re-read partition table.
Syncing disks.
```

`cat > /tmp/layout` wrote the file in the node, and `vm run` passes its standard input through to the command. Read the result:

- **`label: gpt`** chooses the table. `label: dos` would make an MBR.
- **`name=`** is the GPT partition's own name, and it's not the filesystem's label.
- **`type=`** is a short name: `uefi`, `linux`, `swap`, `lvm`, `raid`. `sfdisk --list-types` lists them, or you can give the full GUID.
- **A line with no `size=`** takes the rest of the disk.
- **`/dev/vdb5: Done.`** isn't a partition. It's `sfdisk` reporting at the prompt for the next one, with no next one to make.
- **Start 2048** means the first partition starts 1 MiB in. That's the alignment rule: 1 MiB is a multiple of every physical sector size and every SSD erase block size you'll meet.
- **End 8386559 of 8388607** leaves about 1 MiB free at the end. The backup GPT takes 33 sectors, and the rest is alignment.

### Saving and restoring a table

`sfdisk -d` prints a table in the same form it reads, so the table of a disk can live in a file, or in version control:

```console runnable
$ vm run 'sfdisk -d /dev/vdb' | tee /tmp/vdb.table
label: gpt
label-id: 9C88D9C1-3E90-4D6F-8D97-DC3065FDBB50
device: /dev/vdb
unit: sectors
first-lba: 2048
last-lba: 8388574
sector-size: 512

/dev/vdb1 : start=        2048, size=     1048576, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, uuid=CAA6E48B-8352-40A5-8CA1-B6301DD3827F, name="boot"
/dev/vdb2 : start=     1050624, size=     4194304, type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, uuid=878B63A6-BCFB-4B4F-BD96-6A59436EEB92, name="root"
/dev/vdb3 : start=     5244928, size=     1048576, type=0657FD6D-A4AB-43C4-84E5-0933C84B4F4F, uuid=ED6B73F1-21C5-474C-9D4B-62009945A017, name="swap"
/dev/vdb4 : start=     6293504, size=     2093056, type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, uuid=A72F53DE-039C-475F-9D89-0A31838AD6C4, name="data"
```

Those four GUIDs mean exactly what the names you gave them meant: `C12A7328-…` is the EFI system type, and `0FC63DAF-…` is a Linux filesystem, on any operating system. Feeding that file back to `sfdisk` restores the table exactly, including the UUIDs. It's a small file, and it's the difference between a five-minute repair and data recovery on the day a table gets overwritten. `sgdisk --backup=FILE` does the same for a GPT, in a binary form.

`sfdisk` can also answer single questions and do single jobs:

```console runnable
$ vm run 'sfdisk --verify /dev/vdb'
/dev/vdb:
No errors detected.
Header version: 1.0
Using 4 out of 128 partitions.
A total of 2015 free sectors is available in 1 segment.

$ vm run 'sfdisk --part-type /dev/vdb 1'
C12A7328-F81F-11D2-BA4B-00A0C93EC93B

$ vm run 'sfdisk --part-label /dev/vdb 2'
root

$ vm run 'sfdisk --part-label /dev/vdb 2 system'
Partition name changed from 'root' to 'system'.

The partition table has been altered.
Calling ioctl() to re-read partition table.
Syncing disks.
```

## gdisk

`gdisk` looks like `fdisk`, but it only does GPT. Its partition types are four hex digits, a shorthand it invents: `8300` for a Linux filesystem, `EF00` for the ESP, `8200` for swap, `8E00` for LVM. Its `-l` shows you what the first look at the disk found, which is worth reading:

```console runnable
$ vm run 'gdisk -l /dev/vdb'
GPT fdisk (gdisk) version 1.0.10

Partition table scan:
  MBR: protective
  BSD: not present
  APM: not present
  GPT: present

Found valid GPT with protective MBR; using GPT.
Disk /dev/vdb: 8388608 sectors, 4.0 GiB
Sector size (logical/physical): 512/512 bytes
Disk identifier (GUID): 9C88D9C1-3E90-4D6F-8D97-DC3065FDBB50
Partition table holds up to 128 entries
Main partition table begins at sector 2 and ends at sector 33
First usable sector is 2048, last usable sector is 8388574
Partitions will be aligned on 2048-sector boundaries
Total free space is 2015 sectors (1007.5 KiB)

Number  Start (sector)    End (sector)  Size       Code  Name
   1            2048         1050623   512.0 MiB   EF00  boot
   2         1050624         5244927   2.0 GiB     8300  system
   3         5244928         6293503   512.0 MiB   8200  swap
   4         6293504         8386559   1022.0 MiB  8300  data
```

`MBR: protective` and `GPT: present` is the healthy GPT disk. Three cases deserve care:

- **`MBR: MBR only`, `GPT: not present`.** An old-style disk. `gdisk` offers to convert it in memory, and it's safe until you press `w`.
- **`MBR: hybrid`.** Both kinds of table describe the disk, usually a trick for a very old OS. Avoid it.
- **`GPT: damaged`.** One copy is bad, and `gdisk` offers to rebuild from the other. Its recovery menu is under `r`.

The line `Partitions will be aligned on 2048-sector boundaries` is the 1 MiB rule again. `sgdisk` is the scripted version: `sgdisk -n 1:0:+1G -t 1:8300 -c 1:data /dev/vdb`.

## parted

`parted` works from command-line arguments, and it speaks in sizes rather than sectors. It works with all sizes in the units you pick, and it writes each change as you make it, with no `w` and no second chance:

```console runnable
$ vm run 'wipefs -q -a /dev/vdb; parted -s /dev/vdb mklabel gpt'
/dev/vdb: calling ioctl to re-read partition table: Success

$ vm run 'parted -s /dev/vdb mkpart boot fat32 1MiB 513MiB'

$ vm run 'parted -s /dev/vdb set 1 esp on'

$ vm run 'parted -s /dev/vdb mkpart root ext4 513MiB 100%'

$ vm run 'parted -s /dev/vdb print'
Model: Virtio Block Device (virtblk)
Disk /dev/vdb: 4295MB
Sector size (logical/physical): 512B/512B
Partition Table: gpt
Disk Flags:

Number  Start   End     Size    File system  Name  Flags
 1      1049kB  538MB   537MB                boot  boot, esp
 2      538MB   4294MB  3756MB               root

$ vm run 'parted -s /dev/vdb unit MiB print | tail -4'
Number  Start    End      Size     File system  Name  Flags
 1      1.00MiB  513MiB   512MiB                boot  boot, esp
 2      513MiB   4095MiB  3582MiB               root

$ vm run 'parted -s /dev/vdb align-check optimal 1 && echo aligned'
aligned
```

`-s` means don't ask anything, which is what makes it scriptable. `parted` works in decimal MB by default, so `538MB` isn't `513MiB` with a mistake. It's the same place, in a different unit. Say which unit you mean, as above. `fat32` and `ext4` on `mkpart` set a type hint in the table, and they don't make a filesystem. `File system` in the print stays empty until there is one.

`parted` can also grow a partition, which `fdisk` can only do by deleting and recreating it with the same start:

```console runnable
$ vm run 'parted -s /dev/vdb rm 2; parted -s /dev/vdb resizepart 1 1025MiB; parted -s /dev/vdb print | tail -3'
Number  Start   End     Size    File system  Name  Flags
 1      1049kB  1075MB  1074MB               boot  boot, esp

```

Growing a partition doesn't grow the filesystem inside it. That's a second step, which comes up in the next module.

## MBR, and the odd numbering of logical partitions

Old-style tables are still everywhere, and the last table type to see is an extended one:

```sh runnable
cat > /tmp/mbr <<'EOF'
label: dos
size=1GiB, type=83, bootable
size=1GiB, type=82
type=f
size=500MiB, type=83
type=83
EOF
```

```console runnable
$ vm run 'wipefs -q -a /dev/vdb; sfdisk -q /dev/vdb; fdisk -l /dev/vdb' < /tmp/mbr
/dev/vdb: calling ioctl to re-read partition table: Success
Disk /dev/vdb: 4 GiB, 4294967296 bytes, 8388608 sectors
Units: sectors of 1 * 512 = 512 bytes
Sector size (logical/physical): 512 bytes / 512 bytes
I/O size (minimum/optimal): 512 bytes / 512 bytes
Disklabel type: dos
Disk identifier: 0x01c904d9

Device     Boot   Start     End Sectors  Size Id Type
/dev/vdb1  *       2048 2099199 2097152    1G 83 Linux
/dev/vdb2       2099200 4196351 2097152    1G 82 Linux swap / Solaris
/dev/vdb3       4196352 8388607 4192256    2G  f W95 Ext'd (LBA)
/dev/vdb5       4198400 5222399 1024000  500M 83 Linux
/dev/vdb6       5224448 8388607 3164160  1.5G 83 Linux
```

`Boot` with `*` is the *bootable* flag, a marker only old BIOS boot code looks at. `Id` is the one-byte type. There's no `vdb4` because primaries take 1–4 and logical partitions always start at 5. `vdb3`, the extended partition, can't hold a filesystem: it's a container, and it spans `vdb5` and `vdb6`. The sectors between `vdb5` and `vdb6` hold the chain's next link.

## Telling the kernel, and starting over

The kernel keeps its own copy of the partition list, read at boot. `fdisk`, `sfdisk` and `parted` ask it to re-read after writing, and it refuses while any partition of that disk is in use. `partx` and `partprobe` ask again, and `partx -s` just reads the table:

```console runnable
$ vm run 'partx -s /dev/vdb'
NR   START     END SECTORS SIZE NAME UUID
 1    2048 2099199 2097152   1G      01c904d9-01
 2 2099200 4196351 2097152   1G      01c904d9-02
 3 4196352 8388607 4192256   2G      01c904d9-03
 5 4198400 5222399 1024000 500M      01c904d9-05
 6 5224448 8388607 3164160 1.5G      01c904d9-06

$ vm run 'partx -u /dev/vdb; echo status $?'
status 0
```

`partx -u` updates the kernel's list. If you've changed a table and `lsblk` still shows the old one, this is what to run.

**`wipefs`** lists and removes signatures, the magic numbers `blkid` looks for. With no options, it only lists:

```console runnable
$ vm run 'wipefs /dev/vdb'
DEVICE OFFSET TYPE UUID LABEL
vdb    0x1fe  dos

$ vm run 'wipefs -a /dev/vdb'
/dev/vdb: 2 bytes were erased at offset 0x000001fe (dos): 55 aa
/dev/vdb: calling ioctl to re-read partition table: Success

$ vm run 'lsblk -n /dev/vdb; fdisk -l /dev/vdb | grep -c Disklabel'
vdb 253:16  0    4G 0 disk
0
```

Two bytes erased, and all the partitions are gone from the kernel's view. The data is still there, every sector of it, so `wipefs` doesn't erase a disk in any security sense. It's the clean, fast way to make a tool stop complaining that a disk holds an old filesystem. On a GPT disk, it erases the main table, the backup and the protective MBR, one entry each.

```quiz
id: bd-size
question: "`/sys/block/vdb/size` holds `8388608`, and the disk's physical sector size is 4096. What is the disk's size?"
options:
  - text: "4 GiB, because this file always counts 512-byte sectors"
    correct: true
  - text: "32 GiB, 8388608 × 4096"
  - text: "8 MiB, since the number is in bytes"
  - text: "It can't be told without the logical sector size"
explain: "The `size` file is in units of 512 bytes on every disk, by the kernel's definition, regardless of sector size."
```

```quiz
id: bd-protective
question: "Why does a GPT disk have an MBR in sector 0?"
options:
  - text: "It claims the whole disk, so old tools see it as full rather than empty"
    correct: true
  - text: "UEFI reads the partition list from it"
  - text: "It holds the backup copy of the GPT"
  - text: "It holds the first four partitions, with the rest in the GPT"
explain: "That's the protective MBR. The backup GPT is at the disk's end, and UEFI reads the GPT itself."
```

```quiz
id: bd-logical
question: "An MBR disk has `vda1`, `vda2`, `vda3`, `vda5`. Where's `vda4`?"
options:
  - text: "There isn't one: primaries take 1 to 4, and logical partitions start at 5 whatever came before"
    correct: true
  - text: "It's been deleted, and the kernel left a gap"
  - text: "It's the extended partition, hidden from `lsblk`"
  - text: "It's beyond the 2 TiB limit"
explain: "One of the primaries, `vda3` here, is the extended container, and `vda5` is logical inside it."
```

```quiz
id: bd-wipefs
question: "`wipefs -a` reports `2 bytes were erased` on a 4 GiB disk. What's happened to the data?"
options:
  - text: "It's all still there; only the signature that identified the table is gone"
    correct: true
  - text: "The disk has been zeroed, and the message counts only the last write"
  - text: "It's unreadable, because the partition offsets were part of the signature"
  - text: "The data's been moved to the disk's end"
explain: "`wipefs` removes magic numbers so tools stop recognising them, and nothing else. Destroying data takes a tool that overwrites it."
```

```quiz
id: bd-parted-write
question: "What's the difference between `parted` and `fdisk` when you've made a change?"
options:
  - text: "`parted` has already written it, while `fdisk` holds changes in memory until `w`"
    correct: true
  - text: "`fdisk` has already written it, while `parted` needs `quit`"
  - text: "Both hold changes until you confirm them"
  - text: "Neither writes to the disk until the next reboot"
explain: "That's why `fdisk`'s `q` is an escape hatch and `parted` has none. `sfdisk` writes when its input ends."
```

```quiz
id: bd-stable
question: "A disk may be replaced, and the new one must take over from the old with no change to configuration. Which name keeps pointing at the same slot?"
options:
  - text: "`/dev/disk/by-path/…`"
    correct: true
  - text: "`/dev/disk/by-id/…`"
  - text: "`/dev/disk/by-uuid/…`"
  - text: "`/dev/sdb`"
explain: "`by-id` follows the disk's serial, so it changes on replacement. `by-uuid` follows a filesystem, which a new disk doesn't have until you make one. `by-path` follows the port."
```

## The commands

| Command | What it does |
| --- | --- |
| `lsblk`, `lsblk -f`, `lsblk -do …` | Lists block devices, their filesystems, or chosen columns of whole disks |
| `blkid DEVICE` | Prints what's on a device; status 2 means nothing it recognises |
| `findfs LABEL=X`, `findfs UUID=X` | Goes from a name to the device |
| `fdisk DEVICE`, `fdisk -l DEVICE` | Edits a table interactively, or prints it |
| `gdisk DEVICE`, `gdisk -l DEVICE` | The same, for GPT only, with a health scan |
| `sgdisk -n N:START:END -t N:CODE DEVICE` | Makes a GPT partition without a dialogue |
| `sfdisk DEVICE < FILE` | Writes a table from a description |
| `sfdisk -d DEVICE` | Prints the table in that form, for saving |
| `sfdisk --verify DEVICE` | Checks a table |
| `sfdisk --part-type`, `--part-label` | Reads or sets a partition's type or name |
| `parted -s DEVICE mklabel gpt` | Starts a new GPT |
| `parted -s DEVICE mkpart NAME FS START END` | Makes a partition |
| `parted -s DEVICE set N FLAG on` | Sets a flag such as `esp` |
| `parted -s DEVICE unit MiB print` | Prints the table in MiB |
| `parted -s DEVICE resizepart N END` | Moves a partition's end |
| `partx -s DEVICE`, `partx -u DEVICE` | Reads a table, or updates the kernel's copy |
| `wipefs DEVICE`, `wipefs -a DEVICE` | Lists signatures, or erases them |
| `/sys/block/DISK/size` | Its size, in 512-byte sectors |

```mistakes
- **Working on the wrong disk.** Names move between boots. Run `lsblk` and read the size and the serial before any tool that writes. `fdisk /dev/vda` here would be this machine's own root disk.
- **Reading `parted` sizes as MiB.** Its default `MB` is 1000000 bytes. Set `unit MiB`, or partitions look misaligned that aren't.
- **Thinking a partition's type or name is its filesystem.** `type=swap` writes a line in the table and doesn't create any swap. `mkswap` or `mkfs` still has to run.
- **Starting a partition before 1 MiB, or on an odd sector.** Writes then cross physical sector boundaries and get slower. Every modern tool defaults to 2048; don't type a start unless you have to.
- **Editing a table on a disk in use.** The kernel refuses to re-read it, and the old list stays until a reboot. Unmount first, and use `partx -u` to see whether it worked.
- **Assuming `wipefs` destroyed the data.** It only removes signatures. Anyone can restore the table and read everything.
```

## Practice

These tasks use the virtual machine with a blank 4 GiB disk at `/dev/vdb`. Each setup stops and boots it, and that takes a minute or two.

```task
id: bd-gpt
title: Build a GPT with sfdisk
goal: |
  In the virtual machine, give `/dev/vdb` a GPT with three partitions, in this order:

  1. name `esp`, 256 MiB, of the EFI system type
  2. name `logs`, 1 GiB, of the Linux filesystem type
  3. name `rest`, of the Linux filesystem type, taking all the remaining space

  Then save the table as `sfdisk -d` prints it, in the node, at `/home/learner/vdb.table`.
setup: |
  vm stop
  vm boot --disk data:4G
  rm -f /home/learner/vdb.table
hints:
  - 'The input for `sfdisk` is one line per partition: `name=esp, size=256MiB, type=uefi`. The first line is `label: gpt`.'
  - '`printf ''%s\n'' ''label: gpt'' ''name=esp, size=256MiB, type=uefi'' ... | vm run ''sfdisk /dev/vdb''`, and standard input reaches the command.'
  - 'A partition line with no `size` takes the rest. Then `vm run ''sfdisk -d /dev/vdb'' > /home/learner/vdb.table`.'
checks:
  - name: the table is GPT
    run: |
      vm run 'sfdisk -d /dev/vdb | sed -n "s/^label: //p"'
    expect: gpt
    timeout: 300
  - name: the three partitions have their names in order
    run: |
      vm run 'echo $(sfdisk --part-label /dev/vdb 1) $(sfdisk --part-label /dev/vdb 2) $(sfdisk --part-label /dev/vdb 3)'
    expect: esp logs rest
  - name: partition 1 is an ESP of 256 MiB
    run: |
      vm run 'test "$(sfdisk --part-type /dev/vdb 1)" = C12A7328-F81F-11D2-BA4B-00A0C93EC93B && test "$(blockdev --getsize64 /dev/vdb1)" = 268435456 && echo ok'
    expect: ok
  - name: partition 3 runs to the end of the usable disk
    run: |
      vm run 'test $(($(cat /sys/block/vdb/vdb3/start) + $(cat /sys/block/vdb/vdb3/size))) -ge 8386000 && echo ok'
    expect: ok
  - name: the saved table is this disk's
    run: |
      vm run 'sfdisk -d /dev/vdb' | cmp - /home/learner/vdb.table && echo same
    expect: same
solution: |
  printf '%s\n' 'label: gpt' 'name=esp, size=256MiB, type=uefi' 'name=logs, size=1GiB, type=linux' 'name=rest, type=linux' | vm run 'sfdisk -q /dev/vdb'
  vm run 'sfdisk -d /dev/vdb' > /home/learner/vdb.table
```

```task
id: bd-restore
title: Recover a table you saved
goal: |
  Someone ran `wipefs -a /dev/vdb` on this disk, and its partitions are gone. Before they did, they saved the table to `/home/learner/saved.table` in the node.

  Put the table back, so the partition names and UUIDs are what they were. Don't make any new partitions by hand.
setup: |
  vm stop
  vm boot --disk data:4G
  printf '%s\n' 'label: gpt' 'label-id: 11111111-2222-4333-8444-555555555555' 'unit: sectors' 'sector-size: 512' '' '/dev/vdb1 : start=2048, size=2097152, type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, uuid=AAAAAAAA-2222-4333-8444-000000000001, name="alpha"' '/dev/vdb2 : start=2099200, size=2097152, type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, uuid=AAAAAAAA-2222-4333-8444-000000000002, name="beta"' > /home/learner/saved.table
  vm run 'sfdisk -q /dev/vdb' < /home/learner/saved.table
  vm run 'wipefs -q -a /dev/vdb'
hints:
  - '`sfdisk` reads what `sfdisk -d` prints, including the UUIDs.'
  - '`vm run ''sfdisk /dev/vdb'' < /home/learner/saved.table`.'
checks:
  - name: the disk has a table again
    run: |
      vm run 'sfdisk -d /dev/vdb | sed -n "s/^label: //p"'
    expect: gpt
    timeout: 300
  - name: the first partition's UUID is back
    run: |
      vm run 'sfdisk --part-uuid /dev/vdb 1'
    expect: AAAAAAAA-2222-4333-8444-000000000001
  - name: the second partition's name and start are back
    run: |
      vm run 'echo $(sfdisk --part-label /dev/vdb 2) $(cat /sys/block/vdb/vdb2/start)'
    expect: beta 2099200
solution: |
  vm run 'sfdisk -q /dev/vdb' < /home/learner/saved.table
```

```task
id: bd-parted
title: Partition a disk with parted
goal: |
  In the virtual machine, use `parted` to give `/dev/vdb` an **MBR** table (`msdos` is its word for it) with two primary partitions:

  - the first from 1 MiB to 1025 MiB, with its `boot` flag set
  - the second from 1025 MiB to the end of the disk

  Then write the type byte of the second partition, as `sfdisk --part-type` prints it, to `/home/learner/type.txt` in the node.
setup: |
  vm stop
  vm boot --disk data:4G
  rm -f /home/learner/type.txt
hints:
  - '`parted -s /dev/vdb mklabel msdos`, then `mkpart primary 1MiB 1025MiB`, then `set 1 boot on`.'
  - 'For "the end of the disk", write `100%`.'
checks:
  - name: the table is MBR
    run: |
      vm run 'sfdisk -d /dev/vdb | sed -n "s/^label: //p"'
    expect: dos
    timeout: 300
  - name: the first partition is 1 GiB from 1 MiB, and bootable
    run: |
      vm run 'test $(cat /sys/block/vdb/vdb1/start) = 2048 && test $(cat /sys/block/vdb/vdb1/size) = 2097152 && sfdisk -d /dev/vdb | grep -c "vdb1 .*bootable"'
    expect: "1"
  - name: the second partition reaches the end
    run: |
      vm run 'test $(($(cat /sys/block/vdb/vdb2/start) + $(cat /sys/block/vdb/vdb2/size))) -ge 8386000 && echo ok'
    expect: ok
  - name: type.txt holds its type
    run: cat /home/learner/type.txt
    expect: "83"
solution: |
  vm run 'parted -s /dev/vdb mklabel msdos'
  vm run 'parted -s /dev/vdb mkpart primary 1MiB 1025MiB'
  vm run 'parted -s /dev/vdb set 1 boot on'
  vm run 'parted -s /dev/vdb mkpart primary 1025MiB 100%'
  vm run 'sfdisk --part-type /dev/vdb 2' > /home/learner/type.txt
```
