---
id: snapshots-and-thin-pools
title: "Snapshots and thin pools"
summary: "LVM snapshots as a frozen view of a volume to back up from, or to roll back to; how a classic snapshot stores only what changed and what happens when it fills; `e2scrub`, which checks a mounted ext4 through a snapshot; and thin pools, which hand out more space than they have and make snapshots cheap."
minutes: 40
objectives:
  - Take a snapshot of a mounted volume, and back up from it while the volume keeps changing
  - Read a snapshot's use in `lvs`, and say what happens when it fills
  - Roll a volume back to a snapshot with `lvconvert --merge`
  - Check a mounted ext4 volume with `e2scrub`, and say what `e2scrub_all` runs
  - Make a thin pool and thin volumes bigger than it, take thin snapshots, and give space back with `fstrim`
sources:
  - title: "lvmthin(7)"
    url: https://man7.org/linux/man-pages/man7/lvmthin.7.html
  - title: "lvcreate(8), snapshots"
    url: https://man7.org/linux/man-pages/man8/lvcreate.8.html
  - title: "lvconvert(8), --merge"
    url: https://man7.org/linux/man-pages/man8/lvconvert.8.html
  - title: "e2scrub(8)"
    url: https://man7.org/linux/man-pages/man8/e2scrub.8.html
resources:
  - title: "Red Hat: Snapshot of logical volumes"
    url: https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/configuring_and_managing_logical_volumes/snapshot-of-logical-volumes_configuring-and-managing-logical-volumes
    kind: guide
    note: "Classic and thin snapshots, merging, and automatic extension."
  - title: "Red Hat: Creating and managing thin-provisioned volumes"
    url: https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/configuring_and_managing_logical_volumes/creating-and-managing-thin-provisioned-volumes_configuring-and-managing-logical-volumes
    kind: guide
    note: "Pools, metadata, and what to monitor."
---

## The setup

This lesson uses the virtual machine with three blank 2 GiB disks. A volume group `data` is on the first two, with an ext4 volume `web` mounted at `/srv/web`:

```console runnable
$ vm stop

$ vm boot --disk a:2G --disk b:2G --disk c:2G

$ vm run 'pvcreate -q /dev/vdb /dev/vdc; vgcreate -q data /dev/vdb /dev/vdc; lvcreate -q -n web -L 1G data; mkfs.ext4 -q /dev/data/web; mkdir -p /srv/web; mount /dev/data/web /srv/web; echo "version 1" > /srv/web/index.html; vgs data'
  Physical volume "/dev/vdb" successfully created.
  Physical volume "/dev/vdc" successfully created.
  Volume group "data" successfully created
  Logical volume "web" created.
  VG   #PV #LV #SN Attr   VSize VFree
  data   2   1   0 wz--n- 3.99g 2.99g
```

## A frozen view

A backup of a filesystem that's in use is never quite right: files change while the backup reads them, and a database's files read one after another don't belong to the same moment. A **snapshot** is a second volume that shows the first as it was at one instant, and stays that way while the first carries on. Back up the snapshot, and the backup is of one moment.

**`lvcreate -s`** makes one. A classic snapshot needs a size, `-L`, for the space to keep changes in:

```console runnable
$ vm run 'lvcreate -s -n web-snap -L 256M data/web'
  Logical volume "web-snap" created.

$ vm run 'lvs data'
  LV       VG   Attr       LSize   Pool Origin Data%  Meta%  Move Log Cpy%Sync Convert
  web      data owi-aos---   1.00g
  web-snap data swi-a-s--- 256.00m      web    0.01
```

`web` is now an **origin**, `o` in the first place of `Attr`, and `web-snap` a **snapshot**, `s`, with `Origin web`. The snapshot is 256 MiB, but shows all 1 GiB of `web`. It's **copy-on-write**: it starts empty, and the first time each block of `web` is about to change, the block's old contents are copied into the snapshot first. Reading the snapshot gives the copy for blocks that have changed, and the origin's block for the rest. `Data%` is how full the change space is.

## Backing up from it

The snapshot is a block device with the same filesystem on it as `web` had at that instant. Mount it read-only, somewhere else:

```console runnable
$ vm run 'mkdir -p /mnt/snap; mount -o ro /dev/data/web-snap /mnt/snap; echo "version 2" > /srv/web/index.html; cat /srv/web/index.html /mnt/snap/index.html'
version 2
version 1
```

The volume moved on; the snapshot didn't. The `-` in the name is doubled in the mapper name, so it's `/dev/mapper/data-web--snap`. Two warnings about mounting it:

- The filesystem was mounted when the snapshot was taken, so the snapshot looks like a filesystem that was never cleanly unmounted. ext4 replays its journal into the snapshot as it's mounted, which is a write, and a classic snapshot is writeable, so that's fine.
- It has the same UUID as the origin. ext4 doesn't mind; XFS refuses to mount two filesystems with one UUID, so an XFS snapshot needs `mount -o ro,nouuid`.

Every change to `web` now costs space in the snapshot:

```console runnable
$ vm run 'dd if=/dev/urandom of=/srv/web/data.bin bs=1M count=100 status=none; sync; lvs -o lv_name,data_percent data/web-snap'
  LV       Data%
  web-snap 39.26
```

100 MiB written to `web` copied about 100 MiB of old blocks into the 256 MiB snapshot. A tar of `/mnt/snap` to another machine, then removing the snapshot, is the whole backup:

```console runnable
$ vm run 'tar -C /mnt/snap -czf /root/web-backup.tar.gz .; tar -tzf /root/web-backup.tar.gz | sort; umount /mnt/snap; lvremove -y data/web-snap'
./
./index.html
./lost+found/
  Logical volume "web-snap" successfully removed.
```

No `data.bin` in the backup: it didn't exist at the snapshot's moment.

## When a snapshot fills

A classic snapshot is only good while its change space has room. When the origin has changed more than the snapshot can hold, the snapshot is **invalid**: it can't show the old blocks any more, so it shows nothing. The origin is fine; only the snapshot is lost:

```console runnable
$ vm run 'lvcreate -q -s -n tiny -L 64M data/web; dd if=/dev/urandom of=/srv/web/data.bin bs=1M count=100 status=none conv=notrunc; sync; lvs -o lv_name,lv_attr,data_percent data/tiny'
  Logical volume "tiny" created.
  LV   Attr       Data%
  tiny swi-I-s--- 100.00

$ vm run 'mount -o ro /dev/data/tiny /mnt/snap; lvremove -y data/tiny'
mount: /mnt/snap: can't read superblock on /dev/mapper/data-tiny.
       dmesg(1) may have more information after failed mount system call.
  Logical volume "tiny" successfully removed.
```

The `I` in the fifth place of `Attr` is invalid. Size a snapshot for the changes expected while it exists, and keep it no longer than the backup takes. LVM can grow a snapshot by itself as it fills: set `activation/snapshot_autoextend_threshold` in `lvm.conf` below 100, say 70, and `snapshot_autoextend_percent` to how much to add. The monitoring that does it is `dmeventd`, which `lvm2-monitor.service` starts.

Every write to the origin also costs a read and a write to the snapshot, so a classic snapshot slows the volume down while it exists. That's another reason they're short-lived.

## Rolling back

A snapshot is also an undo point: take one before an upgrade, and if the upgrade goes wrong, put the volume back to how it was. **`lvconvert --merge`** copies the snapshot's old blocks back into the origin and removes the snapshot:

```console runnable
$ vm run 'echo good > /srv/web/config; lvcreate -q -s -n before -L 256M data/web; echo broken > /srv/web/config'
  Logical volume "before" created.

$ vm run 'lvconvert --merge data/before'
  Delaying merge since origin is open.
  Merging of snapshot data/before will occur on next activation of data/web.
```

The origin is mounted, so the merge waits for it to be closed and activated again; for a root filesystem that's the next boot. Here, unmount it and deactivate and activate it:

```console runnable
$ vm run 'umount /srv/web; lvchange -an data/web; lvchange -ay data/web; mount /dev/data/web /srv/web; cat /srv/web/config; lvs -o lv_name data'
good
  LV
  web
```

The snapshot is gone, merged into `web`, and the file is as it was. The merge runs in the background, but the volume shows the merged contents from the moment it's active.

A snapshot isn't a backup by itself: it's on the same disks as the origin, and most of what it shows *is* the origin's blocks. Lose the disk and both are gone.

## Checking ext4 while it's mounted

`e2fsck` wants a filesystem unmounted. **`e2scrub`** checks one that's mounted, if it's on LVM: it takes a snapshot, runs `e2fsck` on the snapshot, removes it, and reports. A clean result also records the check in the filesystem's superblock, so the next boot's `fsck` has less reason to run:

```console runnable
$ vm run 'e2scrub /dev/data/web'
dumpe2fs 1.47.2 (1-Jan-2025)
  Logical volume "web.e2scrub" created.
e2fsck 1.47.2 (1-Jan-2025)
Pass 1: Checking inodes, blocks, and sizes
Pass 2: Checking directory structure
Pass 3: Checking directory connectivity
Pass 4: Checking reference counts
Pass 5: Checking group summary information
/dev/data/web.e2scrub: 15/65536 files (0.0% non-contiguous), 38621/262144 blocks
/dev/data/web: Scrub succeeded.
tune2fs 1.47.2 (1-Jan-2025)
Setting current mount count to 0
Setting time filesystem last checked to Mon Nov  9 15:33:46 2026

  Logical volume "web.e2scrub" successfully removed.
```

`dumpe2fs`'s version line at the top is `e2scrub` reading the filesystem's settings before it starts, and the `tune2fs` lines at the end are the record of a clean check: the mount count goes back to 0 and the last-checked time to now. The snapshot needs free space in the group, 256 MiB by default, set by `snap_size_mb` in `/etc/e2scrub.conf`. If the check finds errors, `e2scrub` marks the filesystem as having errors and says to unmount it and run `e2fsck`; it never repairs anything itself.

**`e2scrub_all`** runs `e2scrub` on every ext2, ext3 and ext4 filesystem on LVM. The e2fsprogs package installs a timer for it, `e2scrub_all.timer`, which runs it weekly where it's enabled; `systemctl list-timers e2scrub_all.timer` shows whether it is. `e2scrub_all -n` prints what it would check, without checking.

## Thin pools

Every volume so far has had all its extents allocated the moment it was made, whether or not anything was ever written to it. A **thin pool** is a volume that hands out space only as it's written. A **thin volume** made from it has a size, the **virtual size**, but takes nothing from the pool until written to, and then only what's written. The total of the thin volumes' sizes can be more than the pool, which is called **over-provisioning**:

```console runnable
$ vm run 'lvcreate -q --type thin-pool -L 1G -n pool data; lvcreate -V 5G -T data/pool -n vol1'
  Thin pool volume with chunk size 64.00 KiB can address at most <15.88 TiB of data.
  Logical volume "pool" created.
  WARNING: You have not turned on protection against thin pools running out of space.
  WARNING: Set activation/thin_pool_autoextend_threshold below 100 to trigger automatic extension of thin pools before they get full.
  WARNING: Sum of all thin volume sizes (5.00 GiB) exceeds the size of thin pool data/pool and the size of whole volume group (3.99 GiB).
  Logical volume "vol1" created.
```

A 5 GiB volume from a 1 GiB pool, in a group of 4 GiB. LVM makes it, and says why it's a risk. The first line is about the pool's **chunk size**, the unit it hands space out in: with 64 KiB chunks a pool can address up to about 16 TiB, and a bigger pool needs bigger chunks. `lvs -a` shows all of it, including the hidden volumes in brackets:

```console runnable
$ vm run 'lvs -a -o lv_name,lv_attr,lv_size,pool_lv,data_percent,metadata_percent data'
  LV              Attr       LSize Pool Data%  Meta%
  [lvol0_pmspare] ewi------- 4.00m
  pool            twi-aotz-- 1.00g      0.00   11.04
  [pool_tdata]    Twi-ao---- 1.00g
  [pool_tmeta]    ewi-ao---- 4.00m
  vol1            Vwi-a-tz-- 5.00g pool 0.00
  web             -wi-ao---- 1.00g
```

| Volume | What it is |
| --- | --- |
| `pool`, `t` | The thin pool |
| `[pool_tdata]` | Its data: where thin volumes' blocks actually live |
| `[pool_tmeta]` | Its metadata: which block of which thin volume is where in the data |
| `[lvol0_pmspare]` | A spare the size of the metadata, for repairing it |
| `vol1`, `V` | A thin volume; `Data%` is how much of its virtual size has been written |

The pool's `Meta%` matters as much as its `Data%`: a pool whose metadata fills stops just as surely. `thin_check` and `thin_dump`, from the thin-provisioning-tools package, are what LVM uses to check and repair the metadata.

Writing to the thin volume takes space from the pool:

```console runnable
$ vm run 'mkfs.ext4 -q /dev/data/vol1; mkdir -p /srv/vol1; mount /dev/data/vol1 /srv/vol1; dd if=/dev/urandom of=/srv/vol1/big.bin bs=1M count=300 status=none; sync; lvs -o lv_name,lv_size,data_percent data/pool data/vol1; df -h /srv/vol1'
  LV   LSize Data%
  pool 1.00g 43.80
  vol1 5.00g 8.76
Filesystem             Size  Used Avail Use% Mounted on
/dev/mapper/data-vol1  4.9G  302M  4.3G   7% /srv/vol1
```

300 MiB of file took about 450 MiB of the pool: the rest is the filesystem's own, its 64 MiB journal and the inode tables, which ext4 writes out in the background after the first mount. `df` sees a 4.9G filesystem with 4.3G free; the pool has about 575 MiB left. That gap is the risk. When a pool fills, writes to every thin volume in it stop: by default they wait for 60 seconds for someone to grow the pool, then fail with errors, and the filesystems on them go read-only or worse. Over-provisioning is safe only with monitoring: `thin_pool_autoextend_threshold` and `thin_pool_autoextend_percent` in `lvm.conf` grow a pool from the group's free space as it fills, which is what the second warning was about, and an alert on `Data%` and `Meta%` for when the group is full too.

## Giving space back

Deleting a file frees its blocks in the filesystem, but the pool doesn't know: the blocks were written, so they stay allocated. **`fstrim`** tells the device which blocks the filesystem isn't using, and a thin volume returns them to the pool:

```console runnable
$ vm run 'rm /srv/vol1/big.bin; sync; lvs --noheadings -o data_percent data/pool; fstrim -v /srv/vol1; lvs --noheadings -o data_percent data/pool'
  43.80
/srv/vol1: 4.8 GiB (5195046912 bytes) trimmed
  14.50
```

What stays allocated, about 150 MiB, is that journal and those inode tables, which the filesystem keeps using. The same `fstrim` tells an SSD which blocks are free, which is the last lesson of this module. Mounting with `-o discard` does it at every delete instead, which costs a little on every delete; most systems run `fstrim` weekly from `fstrim.timer`.

## Thin snapshots

A snapshot of a thin volume is another thin volume in the same pool that starts by sharing every block with its origin. It needs no size, costs nothing until one of them changes, and doesn't slow the origin down the way a classic snapshot does:

```console runnable
$ vm run 'echo v1 > /srv/vol1/app.conf; lvcreate -s -n vol1-snap data/vol1; lvs -o lv_name,lv_attr,origin,data_percent data/vol1-snap'
  WARNING: Sum of all thin volume sizes (10.00 GiB) exceeds the size of thin pool data/pool and the size of whole volume group (3.99 GiB).
  WARNING: You have not turned on protection against thin pools running out of space.
  WARNING: Set activation/thin_pool_autoextend_threshold below 100 to trigger automatic extension of thin pools before they get full.
  Logical volume "vol1-snap" created.
  LV        Attr       Origin Data%
  vol1-snap Vwi---tz-k vol1
```

The warnings come back: the snapshot is another 5 GiB of promises from the same pool, 10 GiB in all. The `k` at the end of `Attr` is **activation skip**: a thin snapshot isn't activated with the rest of the group, so it can't be mounted by mistake. Activate it on purpose with `-K`, which ignores the flag:

```console runnable
$ vm run 'echo v2 > /srv/vol1/app.conf; lvchange -ay -K data/vol1-snap; mkdir -p /mnt/thin; mount -o ro /dev/data/vol1-snap /mnt/thin; cat /srv/vol1/app.conf /mnt/thin/app.conf'
v2
v1
```

Thin snapshots can have snapshots of their own, and can be merged back with `lvconvert --merge` like classic ones. Since they cost little, taking one every hour and keeping a day of them is reasonable, as long as the pool is watched.

```quiz
id: sn-cow
question: "A 256 MiB classic snapshot of a 1 GiB volume was just made. What's in its 256 MiB?"
options:
  - text: "Nothing yet; old copies of the origin's blocks go there the first time each one changes"
    correct: true
  - text: "The first 256 MiB of the origin"
  - text: "A compressed copy of the whole origin"
  - text: "The origin's metadata"
explain: "Copy-on-write: unchanged blocks are read from the origin. That's why it can be smaller than what it shows."
```

```quiz
id: sn-invalid
question: "The origin changed more than its classic snapshot could hold. What happens?"
options:
  - text: "The snapshot becomes invalid, `I` in `Attr`, and can't be read; the origin is unaffected"
    correct: true
  - text: "The origin stops accepting writes"
  - text: "LVM always grows the snapshot by itself"
  - text: "The oldest changes are dropped from the snapshot"
explain: "LVM grows it only if `snapshot_autoextend_threshold` is below 100 and `dmeventd` is monitoring."
```

```quiz
id: sn-merge-later
question: "`lvconvert --merge data/before` says `Delaying merge since origin is open.` When does it happen?"
options:
  - text: "The next time the origin is activated: after unmounting and `lvchange -an` then `-ay`, or at the next boot"
    correct: true
  - text: "When the snapshot fills"
  - text: "Never; the origin has to be unmounted first and the command run again"
  - text: "In the background, while it stays mounted"
explain: "For a root volume, merging at the next boot is the normal way to roll back an upgrade."
```

```quiz
id: sn-not-backup
question: "Why isn't an LVM snapshot a backup?"
options:
  - text: "It's on the same disks, and its unchanged blocks are the origin's blocks; lose the disks and both are gone"
    correct: true
  - text: "It can't be mounted"
  - text: "It's deleted at the next reboot"
  - text: "It doesn't include file permissions"
explain: "It's what you back up *from*, so the copy is of one moment."
```

```quiz
id: sn-pool-full
question: "A thin pool with 5 GiB of thin volumes in 1 GiB of pool reaches 100% `Data%`. What happens?"
options:
  - text: "Writes to every thin volume in the pool stop, wait, then fail, unless the pool is grown"
    correct: true
  - text: "Only the volume that wrote last is affected"
  - text: "The pool grows into the group's free space unless told not to"
  - text: "The oldest thin snapshots are deleted to make room"
explain: "Autoextension is off until `thin_pool_autoextend_threshold` is set below 100."
```

```quiz
id: sn-trim
question: "A 300 MiB file on a thin volume was deleted, but the pool's `Data%` didn't go down. What gives the space back?"
options:
  - text: "`fstrim` on the filesystem, or mounting it with `-o discard`"
    correct: true
  - text: "`lvreduce` on the thin volume"
  - text: "`e2fsck -f`"
  - text: "Nothing; thin pools never shrink"
explain: "The pool only knows blocks were written. A discard tells it they're free."
```

```quiz
id: sn-e2scrub
question: "What does `e2scrub /dev/data/web` do to check a mounted ext4 filesystem?"
options:
  - text: "Snapshots the volume, runs `e2fsck` on the snapshot, removes it, and records the result"
    correct: true
  - text: "Remounts it read-only and runs `e2fsck`"
  - text: "Runs `e2fsck -n` on the mounted device"
  - text: "Repairs errors while it's mounted"
explain: "It needs free space in the group for the snapshot, and it never repairs."
```

## The commands

| Command | What it does |
| --- | --- |
| `lvcreate -s -n NAME -L SIZE VG/LV` | A classic snapshot with SIZE for changes |
| `lvcreate -s -n NAME VG/THINLV` | A thin snapshot |
| `lvconvert --merge VG/SNAP` | Rolls the origin back to the snapshot |
| `lvcreate --type thin-pool -L SIZE -n POOL VG` | A thin pool |
| `lvcreate -V SIZE -T VG/POOL -n NAME` | A thin volume |
| `lvchange -ay -K VG/LV` | Activates a volume with activation skip set |
| `lvs -a`, `-o data_percent,metadata_percent` | Hidden volumes, and how full things are |
| `e2scrub DEV`, `e2scrub_all` | Checks mounted ext4 on LVM through a snapshot |
| `fstrim -v MOUNTPOINT` | Tells the device which blocks are free |

```mistakes
- **Keeping a classic snapshot around.** It slows every write to the origin, and invalidates itself when it fills.
- **Calling a snapshot a backup.** Copy it somewhere else; then it's a backup.
- **Mounting an XFS snapshot without `-o nouuid`.** It refuses, because the origin has the same UUID.
- **Over-provisioning a thin pool with no autoextend and no alert.** When it fills, every volume in it stops.
- **Watching `Data%` and not `Meta%`.** A full metadata volume stops the pool too.
```

## Practice

These tasks use the virtual machine with three blank 2 GiB disks, `/dev/vdb`, `/dev/vdc` and `/dev/vdd`.

```task
id: sn-backup
title: Mount a snapshot to back up from
goal: |
  The volume `data/web` is mounted at `/srv/web`. In the virtual machine:

  - Take a classic snapshot of it called `web-snap`, with 256 MiB for changes.
  - Mount the snapshot read-only at `/mnt/snap`.
setup: |
  vm stop
  vm boot --disk a:2G --disk b:2G --disk c:2G
  vm run 'pvcreate -q /dev/vdb /dev/vdc; vgcreate -q data /dev/vdb /dev/vdc; lvcreate -q -n web -L 1G data; mkfs.ext4 -q /dev/data/web; mkdir -p /srv/web /mnt/snap; mount /dev/data/web /srv/web; echo "version 1" > /srv/web/index.html'
hints:
  - '`lvcreate -s -n web-snap -L 256M data/web`.'
  - 'A `-` in a name is doubled in the mapper name.'
checks:
  - name: web-snap is a snapshot of web
    run: |
      vm run 'echo $(lvs --noheadings --units m -o origin,lv_size data/web-snap 2>&1)'
    expect: web 256.00m
    timeout: 300
  - name: it's mounted read-only at /mnt/snap
    run: |
      vm run 'findmnt -n -o SOURCE /mnt/snap; findmnt -n -o OPTIONS /mnt/snap | cut -d, -f1'
    expect: |
      /dev/mapper/data-web--snap
      ro
  - name: it shows the volume as it was, not as it is now
    run: |
      vm run 'cat /mnt/snap/index.html; echo new > /srv/web/probe.$$; test -e /mnt/snap/probe.$$ && echo "the snapshot shows a file written after it"; rm -f /srv/web/probe.$$'
    expect: version 1
solution: |
  vm run 'lvcreate -s -n web-snap -L 256M data/web; mount -o ro /dev/data/web-snap /mnt/snap'
```

```task
id: sn-rollback
title: Roll back to a snapshot
goal: |
  The snapshot `data/before` was taken of `data/app` while `/srv/app/config` said `good`. Since then it was changed. In the virtual machine:

  - Roll `data/app` back to the snapshot.
  - Leave `data/app` mounted at `/srv/app`.
setup: |
  vm stop
  vm boot --disk a:2G --disk b:2G --disk c:2G
  vm run 'pvcreate -q /dev/vdb; vgcreate -q data /dev/vdb; lvcreate -q -n app -L 512M data; mkfs.ext4 -q /dev/data/app; mkdir -p /srv/app; mount /dev/data/app /srv/app; echo good > /srv/app/config; sync; lvcreate -q -s -n before -L 256M data/app; echo broken > /srv/app/config'
hints:
  - '`lvconvert --merge data/before`.'
  - 'The merge waits until `data/app` is closed: unmount it, `lvchange -an` and `-ay`, and mount it again.'
checks:
  - name: the config is back
    run: |
      vm run 'cat /srv/app/config'
    expect: good
    timeout: 300
  - name: the snapshot was merged
    run: |
      vm run 'for i in $(seq 60); do [ "$(lvs --noheadings -o lv_name data | wc -l)" = 1 ] && break; sleep 1; done; echo $(lvs --noheadings -o lv_name data 2>&1)'
    expect: app
  - name: app is mounted at /srv/app
    run: |
      vm run 'findmnt -n -o SOURCE /srv/app'
    expect: /dev/mapper/data-app
solution: |
  vm run 'lvconvert --merge data/before; umount /srv/app; lvchange -an data/app; lvchange -ay data/app; mount /dev/data/app /srv/app'
```

```task
id: sn-thin
title: Over-provision a thin pool
goal: |
  In the virtual machine, in the volume group `data`:

  - Make a thin pool called `pool`, 1 GiB.
  - Make a thin volume called `big` in it, 3 GiB.
  - Put ext4 on `big` and mount it at `/srv/big`.
setup: |
  vm stop
  vm boot --disk a:2G --disk b:2G --disk c:2G
  vm run 'pvcreate -q /dev/vdb; vgcreate -q data /dev/vdb; mkdir -p /srv/big'
hints:
  - '`lvcreate --type thin-pool -L 1G -n pool data`.'
  - '`lvcreate -V 3G -T data/pool -n big`.'
checks:
  - name: pool is a 1 GiB thin pool
    run: |
      vm run 'echo $(lvs --noheadings --units m -o segtype,lv_size data/pool 2>&1)'
    expect: thin-pool 1024.00m
    timeout: 300
  - name: big is a 3 GiB thin volume in it
    run: |
      vm run 'echo $(lvs --noheadings --units m -o segtype,lv_size,pool_lv data/big 2>&1)'
    expect: thin 3072.00m pool
  - name: big is mounted at /srv/big
    run: |
      vm run 'findmnt -n -o SOURCE,FSTYPE /srv/big'
    expect: /dev/mapper/data-big ext4
solution: |
  vm run 'lvcreate --type thin-pool -L 1G -n pool data; lvcreate -V 3G -T data/pool -n big; mkfs.ext4 -q /dev/data/big; mount /dev/data/big /srv/big'
```
