---
id: growing-and-moving
title: "Growing and moving volumes"
summary: "Resizing logical volumes and the filesystems on them while they're mounted, adding a disk to a full volume group, shrinking where a filesystem allows it, and moving every extent off a disk with `pvmove` so it can be taken out."
minutes: 35
objectives:
  - Grow a logical volume and then its ext4 or XFS filesystem, while mounted
  - Do both in one command with `lvextend -r`
  - Add a disk to a full volume group with `vgextend`
  - Shrink an ext4 volume in the right order, and say why XFS can't be shrunk
  - Move a disk's extents to another with `pvmove`, and take the disk out of the group
sources:
  - title: "lvextend(8)"
    url: https://man7.org/linux/man-pages/man8/lvextend.8.html
  - title: "pvmove(8)"
    url: https://man7.org/linux/man-pages/man8/pvmove.8.html
  - title: "resize2fs(8)"
    url: https://man7.org/linux/man-pages/man8/resize2fs.8.html
  - title: "xfs_growfs(8)"
    url: https://man7.org/linux/man-pages/man8/xfs_growfs.8.html
resources:
  - title: "Red Hat: Modifying the size of a logical volume"
    url: https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/configuring_and_managing_logical_volumes/modifying-the-size-of-a-logical-volume_configuring-and-managing-logical-volumes
    kind: guide
    note: "Growing and shrinking, with the order of the steps."
  - title: "Red Hat: Moving extents to a new disk"
    url: https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/configuring_and_managing_logical_volumes/managing-lvm-physical-volumes_configuring-and-managing-logical-volumes
    kind: guide
    note: "`pvmove`, `vgreduce` and `pvremove` together."
---

## The setup

This lesson uses the virtual machine with three blank 2 GiB disks. A volume group `data` is on the first, with an ext4 volume `web` and an XFS volume `db`, mounted and holding files:

```console runnable
$ vm stop

$ vm boot --disk a:2G --disk b:2G --disk c:2G

$ vm run 'pvcreate -q /dev/vdb; vgcreate -q data /dev/vdb; lvcreate -q -n web -L 1G data; lvcreate -q -n db -L 512M data; mkfs.ext4 -q /dev/data/web; mkfs.xfs -q /dev/data/db; mkdir -p /srv/web /srv/db; mount /dev/data/web /srv/web; mount /dev/data/db /srv/db; dd if=/dev/urandom of=/srv/web/big.bin bs=1M count=200 status=none; seq 1 100000 > /srv/db/numbers'
  Physical volume "/dev/vdb" successfully created.
  Volume group "data" successfully created
  Logical volume "web" created.
  Logical volume "db" created.

$ vm run 'lvs; df -h /srv/web /srv/db'
  LV   VG   Attr       LSize   Pool Origin Data%  Meta%  Move Log Cpy%Sync Convert
  db   data -wi-ao---- 512.00m
  web  data -wi-ao----   1.00g
Filesystem            Size  Used Avail Use% Mounted on
/dev/mapper/data-web  974M  201M  706M  23% /srv/web
/dev/mapper/data-db   448M   36M  413M   8% /srv/db
```

The `o` in the sixth place of `Attr` is open: something is using the volume, here a mounted filesystem.

## Two layers to grow

Growing a mounted volume is two steps, in this order: make the block device bigger, then tell the filesystem to use the new space. The first is LVM's, the second the filesystem's own tool.

**`lvextend`** takes the new size with `-L`, or the change with `-L +SIZE`:

```console runnable
$ vm run 'lvextend -L +256M data/web'
  Size of logical volume data/web changed from 1.00 GiB (256 extents) to 1.25 GiB (320 extents).
  Logical volume data/web successfully resized.

$ vm run 'blockdev --getsize64 /dev/data/web; df -h /srv/web'
1342177280
Filesystem            Size  Used Avail Use% Mounted on
/dev/mapper/data-web  974M  201M  706M  23% /srv/web
```

**`blockdev --getsize64`** reads the device's size in bytes: 1.25 GiB. The filesystem on it is still 974M, because nothing has told ext4 the device grew. **`resize2fs`** with no size grows ext4 to fill its device, and does it while mounted:

```console runnable
$ vm run 'resize2fs /dev/data/web'
resize2fs 1.47.2 (1-Jan-2025)
Filesystem at /dev/data/web is mounted on /srv/web; on-line resizing required
old_desc_blocks = 1, new_desc_blocks = 1
The filesystem on /dev/data/web is now 327680 (4k) blocks long.

$ vm run 'df -h /srv/web'
Filesystem            Size  Used Avail Use% Mounted on
/dev/mapper/data-web  1.2G  201M  948M  18% /srv/web
```

327680 blocks of 4 KiB is 1.25 GiB. The block groups `mkfs` didn't make are added at the end, which is why growing ext4 online is safe and quick.

XFS has its own tool, **`xfs_growfs`**, which takes the **mount point**, not the device, because XFS can only be grown while mounted:

```console runnable
$ vm run 'lvextend -q -L +128M data/db; xfs_growfs /srv/db | tail -1'
  Size of logical volume data/db changed from 512.00 MiB (128 extents) to 640.00 MiB (160 extents).
  Logical volume data/db successfully resized.
data blocks changed from 131072 to 163840
```

The rest of `xfs_growfs`'s output is the filesystem's geometry, the same table `xfs_info` prints.

## Both at once

**`lvextend -r`**, or `--resizefs`, grows the volume and then runs the right filesystem tool itself, so you can't forget the second step:

```console runnable
$ vm run 'lvextend -r -L +64M data/web'
  File system ext4 found on data/web mounted at /srv/web.
  Size of logical volume data/web changed from 1.25 GiB (320 extents) to 1.31 GiB (336 extents).
  Extending file system ext4 to 1.31 GiB (1409286144 bytes) on data/web...
resize2fs /dev/data/web
resize2fs 1.47.2 (1-Jan-2025)
Filesystem at /dev/data/web is mounted on /srv/web; on-line resizing required
old_desc_blocks = 1, new_desc_blocks = 1
The filesystem on /dev/data/web is now 344064 (4k) blocks long.

resize2fs done
  Extended file system ext4 on data/web.
  Logical volume data/web successfully resized.
```

It works for ext4 and XFS, and for a few others. Use it every time; there is no reason to grow a volume and not its filesystem.

## When the group is full

The group is one 2 GiB disk, and most of it is now used:

```console runnable
$ vm run 'vgs data'
  VG   #PV #LV #SN Attr   VSize  VFree
  data   1   2   0 wz--n- <2.00g 60.00m

$ vm run 'lvextend -r -L +512M data/web'
  File system ext4 found on data/web mounted at /srv/web.
  Insufficient free space: 128 extents needed, but only 15 available
```

`lvextend` refuses before it changes anything. **`vgextend`** adds a PV to the group. `vgextend` runs `pvcreate` itself when the disk isn't a PV yet:

```console runnable
$ vm run 'vgextend data /dev/vdc'
  Physical volume "/dev/vdc" successfully created.
  Volume group "data" successfully extended

$ vm run 'vgs data; lvextend -q -r -L +512M data/web > /dev/null; lvs -o lv_name,lv_size,devices data/web'
  VG   #PV #LV #SN Attr   VSize VFree
  data   2   2   0 wz--n- 3.99g 2.05g
resize2fs 1.47.2 (1-Jan-2025)
  LV   LSize Devices
  web  1.81g /dev/vdb(0)
  web  1.81g /dev/vdb(384)
  web  1.81g /dev/vdb(480)
  web  1.81g /dev/vdc(0)
```

`web` is now four runs of extents: its first 256 on `vdb`, then 64 after `db`'s first 128, then the last 31 on `vdb`, and 113 at the start of `vdc`. Where two additions were next to each other on a disk, LVM made them one run. The filesystem knows none of this; it sees one device of 1.81 GiB. That's the whole value of the layer.

On a cloud machine or a virtual machine, a disk is more often made bigger than added. After the disk grows, grow the partition the PV is on, if it's on one (`growpart DISK N`, from the cloud-guest-utils package), then **`pvresize PV`**, which tells LVM the PV is bigger. The new extents are free in the group, and `lvextend -r` takes them as above. That's how a cloud server's root volume is grown without a reboot.

## Shrinking

Shrinking is the same two steps the other way round, and the order matters more: shrink the filesystem **first**, so nothing is stored in the part of the device that's about to go, then shrink the volume. Getting it backwards cuts the end off the filesystem.

ext4 can shrink, but only while unmounted, and `resize2fs` wants a fresh check first:

```console runnable
$ vm run 'umount /srv/web; e2fsck -f -p /dev/data/web; resize2fs /dev/data/web 900M'
/dev/data/web: 13/122880 files (0.0% non-contiguous), 67946/475136 blocks
resize2fs 1.47.2 (1-Jan-2025)
Resizing the filesystem on /dev/data/web to 230400 (4k) blocks.
The filesystem on /dev/data/web is now 230400 (4k) blocks long.
```

The filesystem is shrunk to a little under the target, then the volume to the target, and then the filesystem is grown to fill exactly what's left. That way a rounding difference between the two tools can't cut anything off:

```console runnable
$ vm run 'lvreduce -L 1G data/web'
  File system ext4 found on data/web.
  File system size (900.00 MiB) is smaller than the requested size (1.00 GiB).
  File system reduce is not needed, skipping.
  Size of logical volume data/web changed from 1.81 GiB (464 extents) to 1.00 GiB (256 extents).
  Logical volume data/web successfully resized.

$ vm run 'resize2fs /dev/data/web 2>&1 | grep now; mount /dev/data/web /srv/web; ls -s --block-size=M /srv/web/big.bin'
The filesystem on /dev/data/web is now 262144 (4k) blocks long.
200 /srv/web/big.bin
```

`lvreduce` checks the filesystem's size before it cuts, and would have refused if the filesystem were bigger than the new size. Older LVM versions didn't check, and asked "Do you really want to reduce?" instead. `lvreduce -r` does all of it in one go, unmounting if it must; doing it by hand once shows what it's doing.

**XFS can't be shrunk at all.** Its allocation groups and log are laid out for the size it was made at, and there is no tool to move data out of the end. To make an XFS filesystem smaller, make a new, smaller one and copy the data across, with `xfsdump` and `xfsrestore` or `rsync`. Pick ext4 for a volume you might need to shrink.

## Moving data off a disk

**`pvmove`** moves extents from one PV to others in the same group, while the volumes on them are in use. It's how a disk that is failing, or slow, or going back to the storage team is emptied without downtime. Here `vdb` is leaving: add `vdd` and move everything that's on `vdb` there:

```console runnable
$ vm run 'vgextend -q data /dev/vdd; md5sum /srv/web/big.bin > /root/big.md5'
  Physical volume "/dev/vdd" successfully created.
  Volume group "data" successfully extended

$ vm run 'pvmove /dev/vdb /dev/vdd'
  /dev/vdb: Moved: 6.01%
  /dev/vdb: Moved: 61.54%
  /dev/vdb: Moved: 92.31%
  /dev/vdb: Moved: 100.00%
```

It prints its progress every 15 seconds, so how many lines you see depends on how fast the disks are.

The second argument names where to; without it, `pvmove` uses any PV in the group with room. While it runs, `lvs` shows a temporary volume called `pvmove0`, and the `Move` and `Cpy%Sync` columns fill in. It works by making each segment a temporary mirror, copying, then switching the volume to the new copy, so the volume stays usable throughout. If it's interrupted, by a reboot say, `pvmove` with no arguments carries on where it stopped.

```console runnable
$ vm run 'pvs -o pv_name,vg_name,pv_size,pv_used; md5sum -c /root/big.md5'
  PV         VG   PSize  Used
  /dev/vdb   data <2.00g    0
  /dev/vdc   data <2.00g    0
  /dev/vdd   data <2.00g 1.62g
/srv/web/big.bin: OK
```

Nothing is on `vdb` now (and `vdc` was emptied when `web` shrank), and the file's checksum still matches. `pvmove -n web /dev/vdb` would move only one volume's extents. With `vdb` empty, take it out of the group and wipe its label:

```console runnable
$ vm run 'vgreduce data /dev/vdb; pvremove /dev/vdb; vgs data'
  Removed "/dev/vdb" from volume group "data"
  Labels on physical volume "/dev/vdb" successfully wiped.
  VG   #PV #LV #SN Attr   VSize VFree
  data   2   2   0 wz--n- 3.99g <2.37g
```

The filesystems stayed mounted the whole time.

```quiz
id: gm-order
question: "What is the order for growing and for shrinking a volume with a filesystem on it?"
options:
  - text: "Grow: the volume, then the filesystem. Shrink: the filesystem, then the volume"
    correct: true
  - text: "Grow: the filesystem, then the volume. Shrink: the volume, then the filesystem"
  - text: "Always the volume first"
  - text: "Always the filesystem first"
explain: "The filesystem must always fit inside the device. Shrinking the volume first cuts off the end of the filesystem."
```

```quiz
id: gm-df-same
question: "`lvextend -L +256M data/web` succeeded, but `df` shows the same size as before. Why?"
options:
  - text: "The device grew but the filesystem wasn't told; run `resize2fs` or `xfs_growfs`, or use `lvextend -r` next time"
    correct: true
  - text: "`df` needs the filesystem remounted to see a new size"
  - text: "The extents aren't allocated until data is written"
  - text: "`lvextend` only takes effect at the next boot"
explain: "`blockdev --getsize64` shows the device's new size at once."
```

```quiz
id: gm-xfs-shrink
question: "How do you make an XFS filesystem on a logical volume smaller?"
options:
  - text: "You can't shrink XFS: make a new, smaller filesystem and copy the data across"
    correct: true
  - text: "`xfs_growfs` with a smaller size"
  - text: "`lvreduce -r`"
  - text: "Unmount it and run `resize2fs`"
explain: "`xfs_growfs` only grows. That's a reason to pick ext4 where a volume may need to shrink."
```

```quiz
id: gm-insufficient
question: "`lvextend` says `Insufficient free space: 128 extents needed, but only 15 available`. What's the fix that keeps everything mounted?"
options:
  - text: "Add a disk to the group with `vgextend`, then extend again"
    correct: true
  - text: "Run `pvmove` to make space"
  - text: "Use `lvextend --force`"
  - text: "Make the extent size bigger with `vgchange -s`"
explain: "`pvmove` moves extents around, but the group's total stays the same."
```

```quiz
id: gm-pvmove
question: "While `pvmove /dev/vdb /dev/vdd` runs, what happens to the filesystems on volumes with extents on `vdb`?"
options:
  - text: "They stay mounted and usable; each segment is mirrored to `vdd`, then switched over"
    correct: true
  - text: "They're remounted read-only until it finishes"
  - text: "They have to be unmounted first"
  - text: "They're unavailable, but come back in the same place"
explain: "That's why it's the way to empty a disk without downtime."
```

```quiz
id: gm-pvresize
question: "A cloud provider made a VM's 20 GiB disk 40 GiB. Its root volume is an LV on partition 3 of the disk. What's the sequence?"
options:
  - text: "Grow partition 3 with `growpart`, `pvresize` the partition, then `lvextend -r` the root volume"
    correct: true
  - text: "`vgextend` the disk, then `lvextend -r`"
  - text: "`lvextend -r` alone; LVM sees the new space"
  - text: "`resize2fs` on the disk"
explain: "Each layer has to be told about the one below it: partition, PV, LV, filesystem."
```

## The commands

| Command | What it does |
| --- | --- |
| `lvextend -L +SIZE VG/LV`, `-l +EXTENTS`, `-l +100%FREE` | Grows a volume |
| `lvextend -r …`, `lvreduce -r …`, `lvresize -r …` | Also resizes the filesystem |
| `lvreduce -L SIZE VG/LV` | Shrinks a volume; checks the filesystem first |
| `resize2fs DEV`, `resize2fs DEV SIZE` | Grows ext4 to fill the device, or resizes it to SIZE |
| `xfs_growfs MOUNTPOINT` | Grows XFS to fill the device |
| `blockdev --getsize64 DEV` | A block device's size in bytes |
| `vgextend VG PV`, `vgreduce VG PV` | Adds a disk to, or takes an empty one out of, a group |
| `pvresize PV` | Tells LVM a PV grew |
| `pvmove PV`, `pvmove PV DEST`, `pvmove -n LV PV` | Moves extents off a PV while in use |
| `growpart DISK N` | Grows partition N to the end of the disk |

```mistakes
- **Growing the volume and forgetting the filesystem.** Use `lvextend -r`.
- **Shrinking the volume before the filesystem.** The end of the filesystem is cut off. `lvreduce` checks now, but older versions only asked.
- **Running `xfs_growfs` on the device.** It takes the mount point.
- **Planning to shrink XFS later.** It can't be done; choose ext4 where that may happen.
- **`vgreduce` on a disk that still holds extents.** It refuses; `pvmove` them off first.
- **Pulling a disk before `vgreduce`.** The group goes partial and the volumes on it can't activate.
```

## Practice

These tasks use the virtual machine with three blank 2 GiB disks, `/dev/vdb`, `/dev/vdc` and `/dev/vdd`.

```task
id: gm-grow
title: Grow a mounted ext4 volume
goal: |
  The ext4 volume `data/web` is 1 GiB and mounted at `/srv/web`. In the virtual machine, grow it and its filesystem to 1.5 GiB, without unmounting it.
setup: |
  vm stop
  vm boot --disk a:2G --disk b:2G --disk c:2G
  vm run 'pvcreate -q /dev/vdb; vgcreate -q data /dev/vdb; lvcreate -q -n web -L 1G data; mkfs.ext4 -q /dev/data/web; mkdir -p /srv/web; mount /dev/data/web /srv/web; seq 1 50000 > /srv/web/numbers'
hints:
  - '`lvextend -r` grows the volume and the filesystem.'
  - '`-L 1.5G` is the new size; `-L +512M` is the change.'
checks:
  - name: the volume is 1.5 GiB
    run: |
      vm run 'echo $(lvs --noheadings --units m -o lv_size data/web 2>&1)'
    expect: 1536.00m
    timeout: 300
  - name: the filesystem fills it
    run: |
      vm run 'tune2fs -l /dev/data/web | awk "/^Block count/ {print \$3}"'
    expect: "393216"
  - name: it's still mounted, with its file
    run: |
      vm run 'findmnt -n -o SOURCE /srv/web; tail -1 /srv/web/numbers'
    expect: |
      /dev/mapper/data-web
      50000
solution: |
  vm run 'lvextend -r -L 1.5G data/web'
```

```task
id: gm-add-disk
title: Add a disk and grow XFS
goal: |
  The volume group `data` is full: its one volume, the XFS volume `db` mounted at `/srv/db`, takes all of `/dev/vdb`. In the virtual machine:

  - Add `/dev/vdc` to the group.
  - Grow `db` by exactly 1 GiB, with its filesystem, while it stays mounted.
setup: |
  vm stop
  vm boot --disk a:2G --disk b:2G --disk c:2G
  vm run 'pvcreate -q /dev/vdb; vgcreate -q data /dev/vdb; lvcreate -q -n db -l 100%FREE data; mkfs.xfs -q /dev/data/db; mkdir -p /srv/db; mount /dev/data/db /srv/db; seq 1 50000 > /srv/db/numbers'
hints:
  - '`vgextend data /dev/vdc`.'
  - '`lvextend -r -L +1G data/db`, or `lvextend` then `xfs_growfs /srv/db`.'
checks:
  - name: the group has two disks
    run: |
      vm run 'echo $(vgs --noheadings -o pv_count data 2>&1)'
    expect: "2"
    timeout: 300
  - name: db is 1 GiB bigger
    run: |
      vm run 'echo $(lvs --noheadings --units m -o lv_size data/db 2>&1)'
    expect: 3068.00m
  - name: the filesystem fills it
    run: |
      vm run 'xfs_info /srv/db | sed -n "s/^data .* blocks=\([0-9]*\),.*/\1/p"'
    expect: "785408"
  - name: its file is intact
    run: |
      vm run 'tail -1 /srv/db/numbers'
    expect: "50000"
solution: |
  vm run 'vgextend data /dev/vdc; lvextend -r -L +1G data/db'
```

```task
id: gm-evacuate
title: Empty a disk and take it out
goal: |
  The volume group `data` is on `/dev/vdb` and `/dev/vdc`, and `/dev/vdb` has to go. In the virtual machine:

  - Move everything on `/dev/vdb` onto `/dev/vdd`.
  - Take `/dev/vdb` out of the group and wipe its LVM label.
  - Keep `/srv/app` mounted throughout, and its file intact.
setup: |
  vm stop
  vm boot --disk a:2G --disk b:2G --disk c:2G
  vm run 'pvcreate -q /dev/vdb /dev/vdc; vgcreate -q data /dev/vdb /dev/vdc; lvcreate -q -n app -L 2.5G data; mkfs.ext4 -q /dev/data/app; mkdir -p /srv/app; mount /dev/data/app /srv/app; seq 1 200000 > /srv/app/numbers'
hints:
  - '`vgextend data /dev/vdd` first, so there is somewhere to move to.'
  - '`pvmove /dev/vdb /dev/vdd`, then `vgreduce` and `pvremove`.'
checks:
  - name: the group is on vdc and vdd
    run: |
      vm run 'echo $(pvs --noheadings -o pv_name,vg_name 2>&1)'
    expect: /dev/vdc data /dev/vdd data
    timeout: 300
  - name: /dev/vdb has no LVM label
    run: |
      vm run 'blkid -p -o value -s TYPE /dev/vdb || echo none'
    expect: none
  - name: /srv/app is mounted, with its file
    run: |
      vm run 'findmnt -n -o SOURCE /srv/app; tail -1 /srv/app/numbers'
    expect: |
      /dev/mapper/data-app
      200000
solution: |
  vm run 'vgextend data /dev/vdd; pvmove /dev/vdb /dev/vdd; vgreduce data /dev/vdb; pvremove /dev/vdb'
```
