---
id: btrfs
title: "Btrfs"
summary: "A filesystem that does its own volume management: making Btrfs and reading how it allocates space, subvolumes and the instant snapshots made from them, transparent compression, adding devices and converting to RAID 1 with a balance, checking every block's checksum with a scrub, and converting ext4 in place with `btrfs-convert`."
minutes: 40
objectives:
  - Make a Btrfs filesystem, and read its space with `btrfs filesystem usage` and `df`
  - Create subvolumes, mount one, and take and roll back read-only snapshots
  - Turn on compression, and see what it saves
  - Add a device, convert to RAID 1 with a balance, scrub, and remove a device
  - Convert ext4 to Btrfs with `btrfs-convert`, and roll back or make it final
sources:
  - title: "Btrfs documentation"
    url: https://btrfs.readthedocs.io/en/latest/
  - title: "btrfs-filesystem(8)"
    url: https://btrfs.readthedocs.io/en/latest/btrfs-filesystem.html
  - title: "btrfs-subvolume(8)"
    url: https://btrfs.readthedocs.io/en/latest/btrfs-subvolume.html
  - title: "btrfs-convert(8)"
    url: https://btrfs.readthedocs.io/en/latest/btrfs-convert.html
resources:
  - title: "Btrfs: Profiles and RAID status"
    url: https://btrfs.readthedocs.io/en/latest/Status.html
    kind: reference
    note: "Which features are stable, including why RAID 5 and 6 aren't recommended."
  - title: "ArchWiki: Btrfs"
    url: https://wiki.archlinux.org/title/Btrfs
    kind: guide
    note: "Subvolume layouts, snapshots, compression and maintenance."
---

## The setup

This lesson uses the virtual machine with three blank 2 GiB disks, `/dev/vdb`, `/dev/vdc` and `/dev/vdd`:

```console runnable
$ vm stop

$ vm boot --disk a:2G --disk b:2G --disk c:2G
```

## A filesystem that's also a volume manager

The last four lessons stacked layers: a disk, then RAID, then LVM for pooling and snapshots, then a filesystem on top. **Btrfs** puts all of that in the filesystem itself. One Btrfs filesystem can span several devices, keep two copies of everything across them, grow and shrink while mounted, take snapshots of any part of itself instantly, compress what it stores, and checksum every block so it can tell when a disk returns the wrong data. openSUSE and Fedora install on it by default.

It's **copy-on-write**: a block is never overwritten in place. A change is written somewhere new, and then the pointers to it are updated, all the way up to the top of the tree. That's what makes its snapshots free: a snapshot is a second pointer to the same tree, and the two only diverge as blocks change.

**`mkfs.btrfs`** makes one:

```console runnable
$ vm run 'mkfs.btrfs -L data /dev/vdb'
btrfs-progs v6.17.1
See https://btrfs.readthedocs.io for more information.

Performing full device TRIM /dev/vdb (2.00GiB) ...
Label:              data
UUID:               c4bf1586-e969-45db-b3b8-cf7261d169e3
Node size:          16384
Sector size:        4096	(CPU page size: 4096)
Filesystem size:    2.00GiB
Block group profiles:
  Data:             single            8.00MiB
  Metadata:         DUP             102.38MiB
  System:           DUP               8.00MiB
SSD detected:       no
Zoned device:       no
Features:           extref, skinny-metadata, no-holes, free-space-tree
Checksum:           crc32c
Number of devices:  1
Devices:
   ID        SIZE  PATH
    1     2.00GiB  /dev/vdb
```

The `TRIM` line is `mkfs.btrfs` telling the disk that every block is free, which it does when the disk supports discards; `-K` skips it. Btrfs stores three kinds of thing, each in its own **block groups**, or chunks, allocated from the devices as needed: **data**, the files' contents; **metadata**, the trees of names, inodes and checksums; and **system**, the map of where the chunks are. Each kind has a **profile** saying how it's stored. `single` is one copy. `DUP` is two copies on the same device, so a bad sector in the metadata doesn't lose the filesystem. With more devices come `RAID1`, `RAID10` and others. `crc32c` is the checksum every block gets.

## Reading its space

```console runnable
$ vm run 'mkdir -p /srv/data; mount /dev/vdb /srv/data; btrfs filesystem show /srv/data'
Label: 'data'  uuid: c4bf1586-e969-45db-b3b8-cf7261d169e3
	Total devices 1 FS bytes used 144.00KiB
	devid    1 size 2.00GiB used 228.75MiB path /dev/vdb
```

`used 228.75MiB` is how much of the device is **allocated** to chunks: 8 MiB of data, two copies of 102.38 MiB of metadata and two of 8 MiB of system. `FS bytes used` is what's stored in them. The two differ, and so `df`, which has one number for each, is only an estimate on Btrfs. **`btrfs filesystem usage`** is the real account:

```console runnable
$ vm run 'btrfs filesystem usage /srv/data'
Overall:
    Device size:		   2.00GiB
    Device allocated:		 228.75MiB
    Device unallocated:		   1.78GiB
    Device missing:		     0.00B
    Device slack:		     0.00B
    Used:			 288.00KiB
    Free (estimated):		   1.78GiB	(min: 917.62MiB)
    Free (statfs, df):		   1.78GiB
    Data ratio:			      1.00
    Metadata ratio:		      2.00
    Global reserve:		   5.50MiB	(used: 0.00B)
    Multiple profiles:		        no

Data,single: Size:8.00MiB, Used:0.00B (0.00%)
   /dev/vdb	   8.00MiB

Metadata,DUP: Size:102.38MiB, Used:128.00KiB (0.12%)
   /dev/vdb	 204.75MiB

System,DUP: Size:8.00MiB, Used:16.00KiB (0.20%)
   /dev/vdb	  16.00MiB

Unallocated:
   /dev/vdb	   1.78GiB
```

| Line | Meaning |
| --- | --- |
| `Device allocated`, `unallocated` | How much of the devices is in chunks, and how much isn't yet |
| `Used` | Bytes stored, counting every copy: metadata counts twice here |
| `Free (estimated)` | What can still be written, assuming new data gets the data profile; `min` assumes the worst |
| `Data ratio`, `Metadata ratio` | Copies kept: 2.00 for `DUP` or `RAID1` |
| `Global reserve` | Metadata space kept back so a full filesystem can still delete files |
| `Data,single: Size:… Used:…` | Each profile's chunks, and how full they are |

A Btrfs can report "No space left on device" with `df` showing free space, when every device is allocated and the metadata chunks are full. **`btrfs balance start -dusage=50 /srv/data`** rewrites half-empty data chunks into fewer, giving the space back to unallocated, so new metadata chunks can be made.

## Subvolumes

A **subvolume** is a part of the filesystem with its own tree of files: it looks like a directory, but can be mounted on its own, snapshotted, and given its own settings. Every Btrfs starts with one, the top level, ID 5, which is what a plain mount shows.

```console runnable
$ vm run 'btrfs subvolume create /srv/data/home; btrfs subvolume create /srv/data/logs; mkdir /srv/data/plain; btrfs subvolume list /srv/data'
Create subvolume '/srv/data/home'
Create subvolume '/srv/data/logs'
ID 256 gen 9 top level 5 path home
ID 257 gen 9 top level 5 path logs
```

`plain` is a directory and isn't listed. `gen` is the transaction generation when the subvolume last changed. A subvolume is mounted by name or ID with the `subvol=` option, which is how a distribution installed on Btrfs mounts `/` and `/home` from the same filesystem, from subvolumes named `@` and `@home`:

```console runnable
$ vm run 'echo "a note" > /srv/data/home/notes.txt; mkdir -p /mnt/home; mount -o subvol=home /dev/vdb /mnt/home; ls /mnt/home; findmnt -n -o SOURCE /mnt/home'
notes.txt
/dev/vdb[/home]
```

`findmnt` shows the subvolume in brackets after the device. In `/etc/fstab`, a line looks like `UUID=… /home btrfs subvol=@home,defaults 0 0`.

## Snapshots

**`btrfs subvolume snapshot`** makes a new subvolume that shares every block with the old one. It takes no time and no space whatever the size, and `-r` makes it read-only, which is what a snapshot to keep or back up should be:

```console runnable
$ vm run 'mkdir /srv/data/.snapshots; btrfs subvolume snapshot -r /srv/data/home /srv/data/.snapshots/home-1; echo "a change" >> /srv/data/home/notes.txt; cat /srv/data/home/notes.txt; echo ---; cat /srv/data/.snapshots/home-1/notes.txt'
Create readonly snapshot of '/srv/data/home' in '/srv/data/.snapshots/home-1'
a note
a change
---
a note
```

A Btrfs snapshot isn't the LVM kind. It needs no space set aside and can't fill up and go invalid, it doesn't slow down writes to the original, and it's a subvolume like any other, so it can have snapshots of its own. To roll back, replace the subvolume with a writeable snapshot of the snapshot:

```console runnable
$ vm run 'umount /mnt/home; btrfs subvolume delete /srv/data/home; btrfs subvolume snapshot /srv/data/.snapshots/home-1 /srv/data/home; cat /srv/data/home/notes.txt'
Delete subvolume 256 (no-commit): '/srv/data/home'
Create snapshot of '/srv/data/.snapshots/home-1' in '/srv/data/home'
a note
```

`no-commit` means the delete returns before the space is freed; a background cleaner frees it. A snapshot is still on the same disks, so it isn't a backup by itself. **`btrfs send`** turns a read-only snapshot into a stream, and **`btrfs receive`** turns the stream back into a subvolume on another Btrfs, on another machine if piped through `ssh`; with `-p` and an older snapshot, it sends only what changed since. Tools like Snapper and btrbk schedule snapshots and sends.

A single file can get the same sharing: **`cp --reflink`** makes a copy that shares the original's blocks until one of them changes.

## Compression

Btrfs can compress data as it's written, with `zlib`, `lzo` or `zstd`, chosen by the `compress` mount option for the whole filesystem or a property per file or directory:

```console runnable
$ vm run 'mount -o remount,compress=zstd /srv/data; yes "the same log line, again and again" | head -c 100M > /srv/data/logs/app.log; sync; ls -lh /srv/data/logs/app.log; btrfs filesystem df /srv/data | head -1'
-rw-r--r-- 1 root root 100M Nov  9 15:47 /srv/data/logs/app.log
Data, single: total=216.00MiB, used=3.13MiB
```

A 100 MiB file in about 3 MiB of data: text this repetitive compresses about thirty times. `total` grew to 216 MiB all the same: Btrfs reserves space for writes at their full size, before it knows they'll compress, and allocated data chunks for that; they stay data chunks, mostly free. Compression is per 128 KiB piece of a file, and Btrfs gives up on a file whose first pieces don't shrink, so already-compressed data like video costs nothing. `compress-force=zstd` compresses everything regardless. Files keep their full size for `ls`, `du` and programs; only the space used is less. Data written before the option was set stays as it was until `btrfs filesystem defragment -r -czstd` rewrites it.

## Several devices

A device joins a mounted filesystem with **`btrfs device add`**, which discards the new disk first, as `mkfs` did. The new space is unallocated, and the existing chunks stay where they are, with the same profiles:

```console runnable
$ vm run 'btrfs device add /dev/vdc /srv/data; btrfs filesystem show /srv/data'
Performing full device TRIM /dev/vdc (2.00GiB) ...
Label: 'data'  uuid: c4bf1586-e969-45db-b3b8-cf7261d169e3
	Total devices 2 FS bytes used 3.46MiB
	devid    1 size 2.00GiB used 436.75MiB path /dev/vdb
	devid    2 size 2.00GiB used 0.00B path /dev/vdc
```

**`btrfs balance`** rewrites chunks, and its `convert` filters change their profiles on the way. This makes data and metadata RAID 1, a copy on each device:

```console runnable
$ vm run 'btrfs balance start -dconvert=raid1 -mconvert=raid1 /srv/data'
Done, had to relocate 4 out of 4 chunks

$ vm run 'btrfs filesystem df /srv/data'
Data, RAID1: total=832.00MiB, used=3.13MiB
System, RAID1: total=32.00MiB, used=16.00KiB
Metadata, RAID1: total=512.00MiB, used=336.00KiB
GlobalReserve, single: total=5.50MiB, used=0.00B
```

Btrfs RAID 1 means two copies on two different devices, whatever the number of devices, so three disks of different sizes work. Since each block has a checksum, Btrfs can tell which copy is right when they differ, which `mdadm` can't. **`btrfs scrub`** reads every block, checks it, and repairs a bad copy from the good one:

```console runnable
$ vm run 'btrfs scrub start -B /srv/data | grep -E "Status|Total to scrub|Error summary"'
Status:           finished
Total to scrub:   6.95MiB
Error summary:    no errors found
```

`-B` waits for it to finish. Running it monthly finds bad sectors before they're needed. `btrfs device stats /srv/data` counts errors per device since the filesystem was made.

RAID 1 can't go below two devices, so removing one first needs a profile that fits on one:

```console runnable
$ vm run 'btrfs device remove /dev/vdc /srv/data'
ERROR: error removing device '/dev/vdc': unable to go below two devices on raid1

$ vm run 'btrfs balance start -f -dconvert=single -mconvert=dup /srv/data > /dev/null; btrfs device remove /dev/vdc /srv/data; btrfs filesystem show /srv/data | grep -c devid'
1
```

`-f` is needed to reduce the metadata's redundancy. `btrfs device remove` moves everything off the device first, like `pvmove`. The RAID 5 and 6 profiles exist, but the Btrfs documentation still advises against them: a crash during a write can leave a stripe's parity wrong.

## Converting ext4

**`btrfs-convert`** turns an unmounted ext2, ext3 or ext4 filesystem into Btrfs in place. It builds Btrfs metadata in the ext4's free space, pointing at the same data blocks, and keeps the original ext4 metadata as a file, so the conversion can be undone:

```console runnable
$ vm run 'mkfs.ext4 -q -L old /dev/vdd; mkdir -p /srv/old; mount /dev/vdd /srv/old; mkdir /srv/old/docs; seq 1 1000 > /srv/old/docs/numbers; umount /srv/old'

$ vm run 'btrfs-convert /dev/vdd'
btrfs-convert from btrfs-progs v6.17.1

Source filesystem:
  Type:           ext2
  Label:          old
  Blocksize:      4096
  UUID:           af207ab5-ca2f-4d05-895a-5ee3f1945708
Target filesystem:
  Label:
  Blocksize:      4096
  Nodesize:       16384
  UUID:           76389798-bcc1-4fe6-9176-1b9c80750c6f
  Checksum:       crc32c
  Features:       extref, skinny-metadata, no-holes, free-space-tree (default)
    Data csum:    yes
    Inline data:  yes
    Copy xattr:   yes
Reported stats:
  Total space:      2147483648
  Free space:       1877213184 (87.41%)
  Inode count:          131072
  Free inodes:          131058
  Block count:          524288
Create initial btrfs filesystem
Create ext2 image file
Create btrfs metadata
Copy inodes [o] [         0/        14]
Free space cache cleared
Conversion complete
```

`Type: ext2` is how `btrfs-convert` names all three, since it reads them with the ext2 library. The label isn't carried over unless `-L` asks for it, which is why the target's is empty. Mounted, the files are there, and so is a subvolume called `ext2_saved`, holding `image`, the old filesystem as one file:

```console runnable
$ vm run 'mount /dev/vdd /srv/old; ls /srv/old; tail -1 /srv/old/docs/numbers; btrfs subvolume list /srv/old'
docs
ext2_saved
lost+found
1000
ID 256 gen 3 top level 5 path ext2_saved
```

While `ext2_saved` exists, **`btrfs-convert -r`** on the unmounted device rolls back to the ext4 exactly as it was, losing anything written since. Once the Btrfs is working, delete it to free its space and make the conversion final:

```console runnable
$ vm run 'btrfs subvolume delete /srv/old/ext2_saved; btrfs balance start -m /srv/old > /dev/null; blkid -o value -s TYPE /dev/vdd'
Delete subvolume 256 (no-commit): '/srv/old/ext2_saved'
btrfs
```

The balance rewrites the metadata `btrfs-convert` placed wherever ext4 had room, so it's laid out the way Btrfs would have. Converting is quick and keeps the data in place, but back up first all the same.

```quiz
id: bt-cow
question: "Why does a Btrfs snapshot take no time and no space when it's made?"
options:
  - text: "Btrfs never overwrites a block in place, so a snapshot is a second reference to the same tree; the two diverge only as blocks change"
    correct: true
  - text: "It copies the files in the background"
  - text: "It only records the names of the files"
  - text: "It's compressed"
explain: "Copy-on-write is the whole filesystem's design, not something added for snapshots."
```

```quiz
id: bt-subvol
question: "What can a subvolume do that a directory can't?"
options:
  - text: "Be mounted on its own with `subvol=`, and be snapshotted"
    correct: true
  - text: "Hold more than 65,536 files"
  - text: "Have its own permissions"
  - text: "Be on a different filesystem"
explain: "A distribution on Btrfs mounts `/` and `/home` from subvolumes `@` and `@home` of one filesystem."
```

```quiz
id: bt-usage
question: "`df` says a Btrfs has 900 MiB free, but writes fail with `No space left on device`. What's likely, and what helps?"
options:
  - text: "Every device is allocated to chunks and the metadata chunks are full; `btrfs filesystem usage` shows it, and a balance with `-dusage=` frees half-empty data chunks"
    correct: true
  - text: "The inodes have run out; `mkfs` again with more"
  - text: "`df` is wrong; nothing needs doing"
  - text: "A snapshot is full"
explain: "Btrfs allocates space in two steps, so one number in `df` can't describe it."
```

```quiz
id: bt-raid1
question: "A Btrfs RAID 1 on three disks of 2, 2 and 4 TB. How much can it hold?"
options:
  - text: "4 TB: every block is on two different devices, wherever there's room"
    correct: true
  - text: "2 TB, the smallest disk"
  - text: "8 TB"
  - text: "It can't: RAID 1 needs disks the same size"
explain: "Btrfs RAID 1 is two copies, not a mirror of whole disks."
```

```quiz
id: bt-scrub
question: "What can `btrfs scrub` do on RAID 1 that an `mdadm` check can't?"
options:
  - text: "Tell which copy is right when they differ, from the checksum, and repair the wrong one"
    correct: true
  - text: "Run while mounted"
  - text: "Find unreadable sectors"
  - text: "Rebuild a failed disk"
explain: "md RAID 1 knows two copies differ, but not which is correct."
```

```quiz
id: bt-convert
question: "After `btrfs-convert`, what does the `ext2_saved` subvolume allow, and when do you delete it?"
options:
  - text: "`btrfs-convert -r` back to the original ext4; delete it once the Btrfs works, to free its space"
    correct: true
  - text: "Mounting the filesystem as ext4 and Btrfs at once"
  - text: "Nothing; it's a log of the conversion"
  - text: "Converting back later at any time"
explain: "A rollback loses everything written since the conversion."
```

## The commands

| Command | What it does |
| --- | --- |
| `mkfs.btrfs -L LABEL DEV…`, `-d PROFILE -m PROFILE` | Makes a Btrfs on one or more devices |
| `btrfs filesystem show`, `usage`, `df` | Devices, allocation, and use per profile |
| `btrfs subvolume create`, `list`, `delete`, `show` | Manages subvolumes |
| `btrfs subvolume snapshot [-r] SRC DEST` | A snapshot, read-only with `-r` |
| `mount -o subvol=NAME`, `compress=zstd` | Mounts a subvolume; compresses new data |
| `btrfs device add DEV MNT`, `remove DEV MNT`, `stats MNT` | Changes and checks devices |
| `btrfs balance start -dconvert=P -mconvert=P MNT`, `-dusage=N` | Changes profiles; compacts chunks |
| `btrfs scrub start -B MNT` | Checks every block against its checksum |
| `btrfs send`, `btrfs receive` | Copies snapshots to another Btrfs |
| `btrfs-convert DEV`, `-r DEV` | Converts ext2/3/4 in place, and rolls back |
| `cp --reflink` | Copies a file sharing its blocks |

```mistakes
- **Trusting `df` on Btrfs.** Use `btrfs filesystem usage`.
- **Calling snapshots backups.** `btrfs send` them to another disk.
- **RAID 5 or 6 profiles for data you care about.** The documentation still advises against them.
- **Never running a scrub.** Checksums only help if something reads the blocks.
- **Keeping `ext2_saved` forever.** It holds a copy of the old metadata and pins the space.
- **Lots of snapshots of a busy subvolume.** Each one keeps every block that's changed since; delete old ones.
```

## Practice

These tasks use the virtual machine with three blank 2 GiB disks, `/dev/vdb`, `/dev/vdc` and `/dev/vdd`.

```task
id: bt-snapshot
title: A subvolume and its snapshot
goal: |
  A Btrfs is mounted at `/srv/data`. In the virtual machine:

  - Create a subvolume `/srv/data/home`, and in it a file `notes.txt` holding `v1`.
  - Take a read-only snapshot of it at `/srv/data/home-snap`.
setup: |
  vm stop
  vm boot --disk a:2G --disk b:2G --disk c:2G
  vm run 'mkfs.btrfs -q -L data /dev/vdb; mkdir -p /srv/data; mount /dev/vdb /srv/data'
hints:
  - '`btrfs subvolume create /srv/data/home`.'
  - '`btrfs subvolume snapshot -r /srv/data/home /srv/data/home-snap`.'
checks:
  - name: home-snap is a read-only snapshot of home
    run: |
      vm run 'btrfs property get /srv/data/home-snap ro; [ "$(btrfs subvolume show /srv/data/home-snap | awk "/Parent UUID/ {print \$3}")" = "$(btrfs subvolume show /srv/data/home | awk "\$1 == \"UUID:\" {print \$2}")" ] && echo snapshot-of-home'
    expect: |
      ro=true
      snapshot-of-home
    timeout: 300
  - name: the snapshot holds notes.txt
    run: |
      vm run 'cat /srv/data/home-snap/notes.txt'
    expect: v1
solution: |
  vm run 'btrfs subvolume create /srv/data/home; echo v1 > /srv/data/home/notes.txt; btrfs subvolume snapshot -r /srv/data/home /srv/data/home-snap'
```

```task
id: bt-mirror
title: Add a device and convert to RAID 1
goal: |
  A Btrfs on `/dev/vdb` is mounted at `/srv/data`. In the virtual machine, add `/dev/vdc` to it, and convert its data and metadata to RAID 1.
setup: |
  vm stop
  vm boot --disk a:2G --disk b:2G --disk c:2G
  vm run 'mkfs.btrfs -q -L data /dev/vdb; mkdir -p /srv/data; mount /dev/vdb /srv/data; seq 1 100000 > /srv/data/numbers'
hints:
  - '`btrfs device add /dev/vdc /srv/data`.'
  - '`btrfs balance start -dconvert=raid1 -mconvert=raid1 /srv/data`.'
checks:
  - name: two devices
    run: |
      vm run 'btrfs filesystem show /srv/data | grep -c devid'
    expect: "2"
    timeout: 300
  - name: everything is RAID 1
    run: |
      vm run 'btrfs filesystem df /srv/data | cut -d: -f1'
    expect: |
      Data, RAID1
      System, RAID1
      Metadata, RAID1
      GlobalReserve, single
  - name: the data is intact
    run: |
      vm run 'tail -1 /srv/data/numbers'
    expect: "100000"
solution: |
  vm run 'btrfs device add /dev/vdc /srv/data; btrfs balance start -dconvert=raid1 -mconvert=raid1 /srv/data'
```

```task
id: bt-from-ext4
title: Convert ext4 for good
goal: |
  `/dev/vdd` holds an unmounted ext4 filesystem with a file `docs/numbers`. In the virtual machine:

  - Convert it to Btrfs and mount it at `/srv/old`.
  - Make the conversion final, so the old ext4 can't be rolled back to.
setup: |
  vm stop
  vm boot --disk a:2G --disk b:2G --disk c:2G
  vm run 'mkfs.ext4 -q -L old /dev/vdd; mkdir -p /srv/old; mount /dev/vdd /srv/old; mkdir /srv/old/docs; seq 1 1000 > /srv/old/docs/numbers; umount /srv/old'
hints:
  - '`btrfs-convert /dev/vdd`, then mount it.'
  - 'Delete the `ext2_saved` subvolume.'
checks:
  - name: /srv/old is Btrfs
    run: |
      vm run 'findmnt -n -o SOURCE,FSTYPE /srv/old'
    expect: /dev/vdd btrfs
    timeout: 300
  - name: the file came across
    run: |
      vm run 'tail -1 /srv/old/docs/numbers'
    expect: "1000"
  - name: the saved ext4 image is gone
    run: |
      vm run 'btrfs subvolume list /srv/old | grep -c ext2_saved'
    expect: "0"
solution: |
  vm run 'btrfs-convert /dev/vdd; mount /dev/vdd /srv/old; btrfs subvolume delete /srv/old/ext2_saved'
```
