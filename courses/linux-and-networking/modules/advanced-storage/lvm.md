---
id: lvm
title: "LVM"
summary: "The Logical Volume Manager: pooling disks into volume groups and carving logical volumes out of them, the `pv`, `vg` and `lv` commands that build, read, rename, activate and remove each layer, where the volumes appear under `/dev/mapper`, and what `lvm.conf` controls."
minutes: 40
objectives:
  - Say what physical volumes, volume groups, logical volumes and extents are
  - Build a volume group from two disks and logical volumes in it, and put filesystems on them
  - Read the layers with `pvs`, `vgs` and `lvs`, and their `display` forms
  - Find logical volumes under `/dev/mapper` and `/dev/VG`, and mount them from `/etc/fstab`
  - Rename, deactivate, activate and remove volumes and groups
  - Find what `lvm.conf` sets, and the metadata backups LVM keeps
sources:
  - title: "lvm(8)"
    url: https://man7.org/linux/man-pages/man8/lvm.8.html
  - title: "lvcreate(8)"
    url: https://man7.org/linux/man-pages/man8/lvcreate.8.html
  - title: "lvm.conf(5)"
    url: https://man7.org/linux/man-pages/man5/lvm.conf.5.html
  - title: "lvs(8)"
    url: https://man7.org/linux/man-pages/man8/lvs.8.html
  - title: "Red Hat: Configuring and managing logical volumes"
    url: https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/configuring_and_managing_logical_volumes/index
resources:
  - title: "ArchWiki: LVM"
    url: https://wiki.archlinux.org/title/LVM
    kind: guide
    note: "Every common operation, with the commands."
  - title: "LVM2 source and release notes"
    url: https://gitlab.com/lvmteam/lvm2
    kind: reference
    note: "Where the tools come from, and what each release changed."
---

## The setup

This lesson uses the virtual machine with three blank 2 GiB disks, which appear as `/dev/vdb`, `/dev/vdc` and `/dev/vdd`:

```console runnable
$ vm stop

$ vm boot --disk a:2G --disk b:2G --disk c:2G

$ vm run 'lsblk -o NAME,SIZE,TYPE /dev/vdb /dev/vdc /dev/vdd'
NAME SIZE TYPE
vdb    2G disk
vdc    2G disk
vdd    2G disk
```

`vm run 'COMMAND'` runs a command as root in the machine, and `vm` alone opens a shell there as `learner`. `vm stop` throws every change away.

## Why a layer between disks and filesystems

A partition is a fixed run of sectors on one disk. Making it bigger means the sectors after it have to be free; making a filesystem span two disks isn't possible at all. The **Logical Volume Manager**, LVM, puts a layer in between. Disks go into a pool, and volumes are cut from the pool in any size, grown later, moved between disks while in use, and snapshotted. Most servers installed with a distribution's default layout use it.

```figure lvm-layers
Three layers. At the bottom, two disks, /dev/vdb and /dev/vdc, each made a physical volume, PV, by pvcreate, and each divided into numbered extents of 4 MiB. In the middle, one volume group, VG, called data, made by vgcreate from both PVs: a single pool of all their extents. At the top, two logical volumes, LVs, made by lvcreate: web, 1 GiB, whose extents all come from vdb, and db, 1.5 GiB, whose extents come partly from vdb and partly from vdc. Above each LV is a filesystem, made by mkfs, and a mount point. The LVs appear as /dev/data/web and /dev/mapper/data-web.
```

Three words cover it:

| Term | What it is | Commands |
| --- | --- | --- |
| **Physical volume**, PV | A disk or partition prepared for LVM, with a small label and metadata area at its start | `pvcreate`, `pvs`, `pvdisplay`, `pvremove` |
| **Volume group**, VG | A pool made of one or more PVs | `vgcreate`, `vgs`, `vgdisplay`, `vgextend`, `vgreduce`, `vgrename`, `vgchange`, `vgremove` |
| **Logical volume**, LV | A block device cut from a VG, used like a partition | `lvcreate`, `lvs`, `lvdisplay`, `lvextend`, `lvrename`, `lvchange`, `lvremove` |

The unit LVM counts in is the **extent**, 4 MiB by default. A VG is a numbered list of extents from all its PVs, and an LV is a list of extents taken from the VG, from any PV, in any order. That's what makes an LV independent of where its sectors are.

Every one of these commands is the same program:

```console runnable
$ vm run 'readlink /sbin/pvcreate /sbin/vgs /sbin/lvremove'
lvm
lvm
lvm
```

`lvm` looks at the name it was run as. `lvm` alone opens its own shell, and `lvm pvs` is the same as `pvs`.

## Physical volumes

**`pvcreate`** writes the LVM label to whole disks, or to partitions:

```console runnable
$ vm run 'pvcreate /dev/vdb /dev/vdc'
  Physical volume "/dev/vdb" successfully created.
  Physical volume "/dev/vdc" successfully created.

$ vm run 'pvs'
  PV         VG Fmt  Attr PSize PFree
  /dev/vdb      lvm2 ---  2.00g 2.00g
  /dev/vdc      lvm2 ---  2.00g 2.00g
```

LVM's tools indent everything by two spaces. **`pvs`** lists PVs one per line: `VG` is empty because neither is in a group yet, `Fmt lvm2` is the metadata format, `PSize` the size and `PFree` what's unallocated. Sizes use binary units with a lower-case letter: `g` is GiB.

Using a whole disk, as here, is simplest. On a disk that also holds other partitions, make a partition with the type `lvm` in `sfdisk` (`8e` on MBR, `E6D6D379-…` on GPT) and give `pvcreate` the partition. The type is a label for people and tools; LVM finds PVs by the label `pvcreate` writes, which `blkid` reports too:

```console runnable
$ vm run 'blkid -o value -s TYPE /dev/vdb'
LVM2_member
```

## A volume group

**`vgcreate NAME PV…`** makes a group:

```console runnable
$ vm run 'vgcreate data /dev/vdb /dev/vdc'
  Volume group "data" successfully created

$ vm run 'vgs'
  VG   #PV #LV #SN Attr   VSize VFree
  data   2   0   0 wz--n- 3.99g 3.99g
```

| Column | Meaning |
| --- | --- |
| `#PV`, `#LV`, `#SN` | PVs, LVs and snapshots in it |
| `Attr` | `w` writeable, `z` resizeable, `n` normal allocation; the other places are for exported, partial and clustered groups |
| `VSize`, `VFree` | Total and unallocated |

3.99g, not 4: each PV keeps 1 MiB at its start for the label and metadata, so each 2 GiB disk holds 511 whole extents of 4 MiB, not 512. The long form shows the extents:

```console runnable
$ vm run 'vgdisplay data | grep -E "PE Size|Total PE|Free  PE"'
  PE Size               4.00 MiB
  Total PE              1022
  Free  PE / Size       1022 / 3.99 GiB
```

`PE` is physical extent. `vgcreate -s 16M` picks a different size; it matters little except that every LV's size is a whole number of extents.

## Logical volumes

**`lvcreate`** cuts an LV from a group. `-n` names it, and its size is `-L` in units or `-l` in extents or percentages:

```console runnable
$ vm run 'lvcreate -n web -L 1G data'
  Logical volume "web" created.

$ vm run 'lvcreate -n db -l 100%FREE data'
  Logical volume "db" created.

$ vm run 'lvs'
  LV   VG   Attr       LSize Pool Origin Data%  Meta%  Move Log Cpy%Sync Convert
  db   data -wi-a----- 2.99g
  web  data -wi-a----- 1.00g
```

`100%FREE` is all that was left after `web`: 766 extents. Other forms are `-l 50%FREE` for half of it, `-l 20%VG` for a fifth of the whole group, and `-l 256` for 256 extents. `Attr` has ten places, and these are the ones to read: the first is the type, `-` for a plain volume, then `w` for writeable, `i` for inherited allocation, and the fifth, `a`, for active. The other columns fill in for snapshots, thin volumes, mirrors and moves, in the lessons that follow.

Where did the extents come from? `-o` picks columns, and `devices` shows which PV and from which extent:

```console runnable
$ vm run 'lvs -o lv_name,lv_size,devices data'
  LV   LSize Devices
  db   2.99g /dev/vdc(0)
  db   2.99g /dev/vdb(256)
  web  1.00g /dev/vdb(0)
```

`web` is extents 0 to 255 of `vdb`. `db` is all of `vdc`, from extent 0, and then the rest of `vdb`, from extent 256: one LV, two disks. LVM filled the emptier disk first. `lsblk` shows the same thing as a tree, with `db` under both disks:

```console runnable
$ vm run 'lsblk -o NAME,SIZE,TYPE /dev/vdb /dev/vdc'
NAME       SIZE TYPE
vdb          2G disk
├─data-web   1G lvm
└─data-db    3G lvm
vdc          2G disk
└─data-db    3G lvm
```

`db` spans two disks only because it had to. Asked for less, `-l 50%FREE`, LVM puts it on `vdc` alone: it keeps an LV in one piece when one PV has the room. `-i contiguous` and other allocation policies, or naming PVs after the group (`lvcreate -n web -L 1G data /dev/vdc`), control where extents go. Usually you don't care, which is the point.

## Where the volumes appear

An LV is a **device-mapper** device: the kernel's general way of making a block device whose sectors are mapped onto other devices. Each one is a `dm-N` device, with names to find it by:

```console runnable
$ vm run 'ls -l /dev/mapper /dev/data'
/dev/data:
total 0
lrwxrwxrwx 1 root root 7 Nov  9 16:04 db -> ../dm-1
lrwxrwxrwx 1 root root 7 Nov  9 16:04 web -> ../dm-0

/dev/mapper:
total 0
crw------- 1 root root 10, 236 Nov  9 16:03 control
lrwxrwxrwx 1 root root       7 Nov  9 16:04 data-db -> ../dm-1
lrwxrwxrwx 1 root root       7 Nov  9 16:04 data-web -> ../dm-0
```

| Name | Made by | Use it |
| --- | --- | --- |
| `/dev/dm-0` | The kernel, in the order volumes are activated | Never: the number can change at the next boot |
| `/dev/mapper/data-web` | udev, from the device-mapper name `VG-LV` | Yes: what `mount` and `df` print |
| `/dev/data/web` | udev, for LVM volumes only | Yes: easiest to type |

A hyphen in a VG or LV name is doubled in the mapper name, so `my-vg/my-lv` becomes `/dev/mapper/my--vg-my--lv`. `/dev/mapper/control` is the device the LVM tools talk to the kernel's device mapper through. `dmsetup ls` lists every mapped device, LVM's or not.

## Filesystems on the volumes

An LV is used exactly like a partition:

```console runnable
$ vm run 'mkfs.ext4 -q /dev/data/web; mkfs.xfs -q /dev/data/db; mkdir -p /srv/web /srv/db; mount /dev/data/web /srv/web; mount /dev/data/db /srv/db; df -h /srv/web /srv/db'
Filesystem            Size  Used Avail Use% Mounted on
/dev/mapper/data-web  974M  280K  906M   1% /srv/web
/dev/mapper/data-db   3.0G   90M  2.9G   3% /srv/db
```

In `/etc/fstab`, a mapper or `/dev/VG/LV` name is stable, unlike `dm-N`, so it's as good as a UUID, and better in one way: it still names the right volume after the filesystem on it is made again.

```console runnable
$ vm run 'printf "%s\n" "/dev/data/web /srv/web ext4 defaults 0 2" "/dev/data/db /srv/db xfs defaults 0 2" >> /etc/fstab; systemctl daemon-reload; umount /srv/web /srv/db; mount -a; findmnt -n -o TARGET,SOURCE /srv/web; findmnt -n -o TARGET,SOURCE /srv/db'
/srv/web /dev/mapper/data-web
/srv/db /dev/mapper/data-db
```

At boot, udev sees each PV appear, and when a VG's PVs are all there, LVM activates its LVs, so the mounts in `fstab` find them. The initramfs does the same for a root filesystem on LVM.

## The long forms

Each layer has a `display` command with one field per line, for reading by eye:

```console runnable
$ vm run 'lvdisplay data/web'
  --- Logical volume ---
  LV Path                /dev/data/web
  LV Name                web
  VG Name                data
  LV UUID                mlDEqu-4yEy-CpWL-18KV-xMGf-6iFH-ao3C3W
  LV Write Access        read/write
  LV Creation host, time vm, 2026-11-09 16:04:18 +0000
  LV Status              available
  # open                 1
  LV Size                1.00 GiB
  Current LE             256
  Segments               1
  Allocation             inherit
  Read ahead sectors     auto
  - currently set to     16384
  Block device           252:0
```

`# open 1` says something has it open: the mounted filesystem. `Current LE` is its size in logical extents. `pvdisplay` and `vgdisplay` are the same for the other layers. In scripts, use `pvs`, `vgs` and `lvs` with `--noheadings` and `-o`, which print exactly the fields asked for:

```console runnable
$ vm run 'vgs --noheadings -o vg_free_count data; lvs --noheadings --units m -o lv_size data/web'
     0
  1024.00m
```

`pvs -o help` lists every field name. `pvscan`, `vgscan` and `lvscan` are older commands that list what's found on the disks; they still work and you'll see them in scripts.

## Renaming

**`vgrename`** and **`lvrename`** rename a group or a volume, even one in use. The device names change at once:

```console runnable
$ vm run 'vgrename data store; lvrename store web site; ls /dev/mapper'
  Volume group "data" successfully renamed to "store"
  Renamed "web" to "site" in volume group "store"
control
store-db
store-site
```

LVM doesn't mind that the volumes are mounted, but systemd does. It tracks every mount as a unit, `srv-web.mount`, that requires its device's unit, `dev-mapper-data\x2dweb.device`. The rename takes that name away, so systemd stops the mount, and stopping a mount unmounts it:

```console runnable
$ vm run 'findmnt /srv/web || echo "not mounted"; journalctl -b -o cat -u srv-web.mount | tail -3'
not mounted
Unmounting srv-web.mount - /srv/web...
srv-web.mount: Deactivated successfully.
Unmounted srv-web.mount - /srv/web.
```

It happens just the same with a `UUID=` line in `fstab`, since systemd follows the device by the name it was mounted from. So a rename on a systemd machine is: unmount, rename, change `fstab`, mount again. `fstab` here still says `/dev/data/web`, which no longer exists:

```console runnable
$ vm run 'sed -i "s|^/dev/data/web /srv/web|/dev/store/site /srv/web|; s|^/dev/data/db |/dev/store/db |" /etc/fstab; systemctl daemon-reload; mount -a; grep /srv/ /etc/fstab; findmnt -n -o TARGET,SOURCE /srv/web; findmnt -n -o TARGET,SOURCE /srv/db'
/dev/store/site /srv/web ext4 defaults 0 2
/dev/store/db /srv/db xfs defaults 0 2
/srv/web /dev/mapper/store-site
/srv/db /dev/mapper/store-db
```

## Activating and deactivating

An LV has to be **active** to have a device node. **`vgchange -an`** deactivates every LV in a group, and **`-ay`** activates them; **`lvchange`** does the same for one LV. A mounted LV can't be deactivated:

```console runnable
$ vm run 'vgchange -an store'
  Logical volume store/site contains a filesystem in use.
  Can't deactivate volume group "store" with 2 open logical volume(s)

$ vm run 'umount /srv/web /srv/db; vgchange -an store; lvs -o lv_name,lv_attr store; ls /dev/mapper'
  0 logical volume(s) in volume group "store" now active
  LV   Attr
  db   -wi-------
  site -wi-------
control

$ vm run 'vgchange -ay store; mount -a; ls /dev/mapper'
  2 logical volume(s) in volume group "store" now active
control
store-db
store-site
```

The `a` in the fifth place of `Attr` is gone while inactive, and the device nodes go with it. You deactivate a group before unplugging its disks, or before moving them to another machine with `vgexport` and `vgimport`.

## Removing

Taking things apart goes top down: unmount the filesystem, **`lvremove`** the LV, **`vgremove`** the group once it's empty, and **`pvremove`** the label off the disks. `-y` answers the question `lvremove` asks about an active volume:

```console runnable
$ vm run 'umount /srv/db; lvremove -y store/db'
  Logical volume "db" successfully removed.
```

**`vgreduce`** takes an unused PV out of a group, which is how a disk leaves while the group carries on. `db` was the only LV with extents on `vdc`, so `vdc` is now free:

```console runnable
$ vm run 'pvs -o pv_name,vg_name,pv_used'
  PV         VG    Used
  /dev/vdb   store 1.00g
  /dev/vdc   store    0

$ vm run 'vgreduce store /dev/vdc; pvremove /dev/vdc; pvs'
  Removed "/dev/vdc" from volume group "store"
  Labels on physical volume "/dev/vdc" successfully wiped.
  PV         VG    Fmt  Attr PSize  PFree
  /dev/vdb   store lvm2 a--  <2.00g 1020.00m
```

A PV with extents in use can't leave until they're moved, which is `pvmove`, in the next lesson. The `a` in the PV's `Attr` is allocatable: new LVs may take extents from it. The `<` in `<2.00g` says the real value is a little under what's shown: in a group, a PV's size is its whole extents, 511 of them, which is 2044 MiB.

## Metadata backups and lvm.conf

Every command that changes a group first saves its metadata, as text, in `/etc/lvm/backup/VG`, and keeps older versions in `/etc/lvm/archive`:

```console runnable
$ vm run 'ls /etc/lvm/backup; grep -m1 -A2 "^store {" /etc/lvm/backup/store'
store
store {
	id = "whpf0s-io66-6QYh-txCq-Dxow-pAN2-jG42zn"
	seqno = 7
```

`seqno` counts the changes. If a group's metadata on disk is damaged, **`vgcfgrestore`** writes a saved version back; `vgcfgbackup` saves one by hand. A copy of the metadata is also on every PV in the group, so it's rarely needed.

**`/etc/lvm/lvm.conf`** configures all the tools. It's long and nearly all comments, so read the values with **`lvmconfig`**, which prints the setting as the tools will use it:

```console runnable
$ vm run 'lvmconfig --typeconfig full backup/backup backup/archive backup/retain_days'
backup=1
archive=1
retain_days=30
```

`--typeconfig full` prints the value whether it's set in the file or is the built-in default; without it, `lvmconfig` prints only what the file sets. `lvmconfig --typeconfig default --withcomments devices/filter` prints a setting's documentation.

| Setting | What it does |
| --- | --- |
| `devices/filter`, `devices/global_filter` | Patterns of devices to accept or reject when looking for PVs, such as `[ "a|^/dev/vd|", "r|.*|" ]` |
| `devices/use_devicesfile` | When 1, only devices listed in `/etc/lvm/devices/system.devices` are used; `lvmdevices` edits the list |
| `activation/auto_activation_volume_list` | Which groups and volumes activate on their own at boot |
| `backup/backup`, `backup/archive` | Whether to keep the metadata copies above |
| `allocation/…` | Defaults for where extents go |

A filter is how you stop LVM from finding PVs inside a virtual machine's disk image, or on a disk that belongs to a storage array's other path. After changing `lvm.conf` for something the initramfs needs, rebuild it, as the module on boot showed.

```quiz
id: lv-extent
question: "A volume group has 4 MiB extents. Why can't an LV in it be exactly 10 MiB?"
options:
  - text: "An LV is a whole number of extents, so 10 MiB is rounded up to 12 MiB, three extents"
    correct: true
  - text: "LVs must be a power of two in size"
  - text: "An LV must be at least 1 GiB"
  - text: "The metadata takes 2 MiB of every LV"
explain: "`lvcreate` says it's rounding up. A smaller extent size gives finer steps."
```

```quiz
id: lv-spans
question: "`lvs -o +devices` shows one LV twice, with `/dev/vdb(256)` and `/dev/vdc(0)`. What does that mean?"
options:
  - text: "Its extents come from both disks: `vdc` from extent 0, and `vdb` from extent 256"
    correct: true
  - text: "It's mirrored on both disks"
  - text: "It was moved from `vdb` to `vdc`"
  - text: "It has a snapshot on `vdc`"
explain: "Without RAID, losing either disk loses the LV. LVM pools space; it doesn't protect it unless you ask."
```

```quiz
id: lv-names
question: "Which name for a logical volume should not go in `/etc/fstab`?"
options:
  - text: "`/dev/dm-0`"
    correct: true
  - text: "`/dev/mapper/data-web`"
  - text: "`/dev/data/web`"
  - text: "`UUID=` of its filesystem"
explain: "The `dm-N` numbers are given in the order volumes are activated, which can change."
```

```quiz
id: lv-rename-fstab
question: "On a systemd machine, you rename a volume group from `data` to `store` while its volumes are mounted. What happens?"
options:
  - text: "systemd unmounts them, and an `/etc/fstab` line naming `/dev/data/…` can't mount them again"
    correct: true
  - text: "Nothing until the next boot: the mounts carry on under the new names"
  - text: "Nothing: the old names are kept as links"
  - text: "The filesystems' UUIDs change"
explain: "Device names follow the group's name at once. systemd's mount units require the old device units, so it stops them, which unmounts the filesystems. UUIDs belong to the filesystems and don't change."
```

```quiz
id: lv-deactivate
question: "`vgchange -an store` says it can't deactivate the group with open logical volumes. What do you do?"
options:
  - text: "Unmount the filesystems on its LVs, or stop whatever has them open, and run it again"
    correct: true
  - text: "Use `vgchange -an --force`"
  - text: "Run `pvremove` on its disks"
  - text: "Run `vgreduce`"
explain: "An inactive LV has no device node, so nothing may be using it."
```

```quiz
id: lv-backup
question: "Where does LVM keep a copy of a group's metadata in text form, made before each change?"
options:
  - text: "`/etc/lvm/backup/VG`, with older copies in `/etc/lvm/archive`"
    correct: true
  - text: "`/etc/lvm/lvm.conf`"
  - text: "`/dev/mapper/control`"
  - text: "Only on the PVs themselves"
explain: "`vgcfgrestore` writes a saved copy back. Every PV also holds the metadata, so losing one copy isn't fatal."
```

## The commands

| Command | What it does |
| --- | --- |
| `pvcreate DEV…`, `pvremove DEV…` | Writes or wipes the LVM label |
| `vgcreate VG PV…`, `vgremove VG` | Makes or removes a group |
| `vgextend VG PV`, `vgreduce VG PV` | Adds or takes out a PV |
| `lvcreate -n LV -L SIZE VG`, `-l EXTENTS`, `-l 50%FREE` | Makes an LV |
| `lvremove VG/LV` | Removes an LV |
| `pvs`, `vgs`, `lvs`, with `-o FIELDS`, `--noheadings`, `--units` | One line per item |
| `pvdisplay`, `vgdisplay`, `lvdisplay` | One field per line |
| `pvscan`, `vgscan`, `lvscan` | The older listings |
| `vgrename OLD NEW`, `lvrename VG OLD NEW` | Renames |
| `vgchange -ay`, `-an VG`, `lvchange -ay`, `-an VG/LV` | Activates or deactivates |
| `vgcfgbackup`, `vgcfgrestore VG` | Saves or restores metadata |
| `lvmconfig SECTION/KEY` | The value a setting in `lvm.conf` has |
| `dmsetup ls` | Every device-mapper device |

```mistakes
- **Putting `/dev/dm-N` in `/etc/fstab`.** Use `/dev/VG/LV`, the mapper name, or a UUID.
- **Renaming a group and not `/etc/fstab`.** The next boot stops at the mount.
- **Thinking an LV on two disks is safer.** It's less safe: losing either disk loses it. Use RAID for safety.
- **`pvcreate` on a disk with something on it.** It asks before wiping a known signature, but `-y` or `-ff` skip the question. Check with `lsblk -f` first.
- **`lvremove` without checking the name.** There's no undo except a metadata restore, and only if nothing was written since.
```

## Practice

These tasks use the virtual machine with three blank 2 GiB disks, `/dev/vdb`, `/dev/vdc` and `/dev/vdd`.

```task
id: lv-build
title: Build a volume group and a volume
goal: |
  In the virtual machine:

  - Make a volume group called `vault` from `/dev/vdb` and `/dev/vdc`.
  - Make a logical volume called `files` in it, 1.5 GiB.
  - Put an ext4 filesystem on it, and mount it at `/srv/files` from `/etc/fstab`.
setup: |
  vm stop
  vm boot --disk a:2G --disk b:2G --disk c:2G
hints:
  - '`pvcreate`, then `vgcreate vault /dev/vdb /dev/vdc`.'
  - '`lvcreate -n files -L 1.5G vault`.'
  - 'In `fstab`, `/dev/vault/files /srv/files ext4 defaults 0 2`; then `systemctl daemon-reload` and `mount /srv/files`.'
checks:
  - name: vault has two physical volumes
    run: |
      vm run 'echo $(vgs --noheadings -o pv_count vault 2>&1)'
    expect: "2"
    timeout: 300
  - name: files is 1.5 GiB
    run: |
      vm run 'echo $(lvs --noheadings --units m -o lv_size vault/files 2>&1)'
    expect: 1536.00m
  - name: /srv/files mounts it from /etc/fstab
    run: |
      vm run 'umount /srv/files 2> /dev/null; mount /srv/files && findmnt -n -o SOURCE,FSTYPE /srv/files'
    expect: /dev/mapper/vault-files ext4
solution: |
  vm run 'pvcreate /dev/vdb /dev/vdc; vgcreate vault /dev/vdb /dev/vdc; lvcreate -n files -L 1.5G vault; mkfs.ext4 -q /dev/vault/files'
  vm run 'mkdir -p /srv/files; echo "/dev/vault/files /srv/files ext4 defaults 0 2" >> /etc/fstab; systemctl daemon-reload; mount /srv/files'
```

```task
id: lv-rename
title: Rename a group and a volume
goal: |
  A volume group `old` holds a volume `tmp`, mounted at `/srv/site` from `/etc/fstab`. In the virtual machine:

  - Rename the group to `projects` and the volume to `site`.
  - Leave it mounted at `/srv/site` from `/etc/fstab`, under its new name.
setup: |
  vm stop
  vm boot --disk a:2G --disk b:2G --disk c:2G
  vm run 'pvcreate -q /dev/vdb; vgcreate -q old /dev/vdb; lvcreate -q -n tmp -L 512M old; mkfs.ext4 -q /dev/old/tmp; mkdir -p /srv/site; echo "/dev/old/tmp /srv/site ext4 defaults 0 2" >> /etc/fstab; systemctl daemon-reload; mount /srv/site; echo hello > /srv/site/index.html'
hints:
  - '`vgrename` and `lvrename` work while the volume is mounted, and systemd unmounts it straight after, since its device name has gone. Mount it again from the new name.'
  - 'Change the device in `/etc/fstab` to `/dev/projects/site`, then `systemctl daemon-reload`.'
checks:
  - name: projects/site exists
    run: |
      vm run 'echo $(lvs --noheadings -o vg_name,lv_name 2>&1)'
    expect: projects site
    timeout: 300
  - name: it is mounted at /srv/site under its new name
    run: |
      vm run 'findmnt -n -o SOURCE /srv/site'
    expect: /dev/mapper/projects-site
  - name: /etc/fstab mounts it at /srv/site, with its file
    run: |
      vm run 'umount /srv/site; mount /srv/site && findmnt -n -o SOURCE /srv/site && cat /srv/site/index.html'
    expect: |
      /dev/mapper/projects-site
      hello
solution: |
  vm run 'vgrename old projects; lvrename projects tmp site'
  vm run 'sed -i "s|^/dev/old/tmp |/dev/projects/site |" /etc/fstab; systemctl daemon-reload; mount /srv/site'
```

```task
id: lv-shrink-vg
title: Take a disk out of a group
goal: |
  The volume group `scratch` is on `/dev/vdb` and `/dev/vdc`. Its volume `keep` holds data; its volume `junk` doesn't matter. In the virtual machine:

  - Remove `junk`.
  - Take `/dev/vdc` out of the group, and remove its LVM label, so the disk is free.
  - Leave `keep` and its data as they are.
setup: |
  vm stop
  vm boot --disk a:2G --disk b:2G --disk c:2G
  vm run 'pvcreate -q /dev/vdb /dev/vdc; vgcreate -q scratch /dev/vdb /dev/vdc; lvcreate -q -n keep -L 1G scratch /dev/vdb; lvcreate -q -n junk -L 1G scratch /dev/vdc; mkfs.ext4 -q /dev/scratch/keep; mkdir -p /srv/keep; mount /dev/scratch/keep /srv/keep; echo important > /srv/keep/data.txt'
hints:
  - '`lvs -o +devices` shows which disk each volume is on.'
  - '`lvremove -y`, then `vgreduce`, then `pvremove`.'
checks:
  - name: only keep is left
    run: |
      vm run 'echo $(lvs --noheadings -o lv_name scratch 2>&1)'
    expect: keep
    timeout: 300
  - name: the group is on /dev/vdb alone
    run: |
      vm run 'echo $(pvs --noheadings -o pv_name,vg_name 2>&1)'
    expect: /dev/vdb scratch
  - name: /dev/vdc has no LVM label
    run: |
      vm run 'blkid -p -o value -s TYPE /dev/vdc || echo none'
    expect: none
  - name: keep's data is still there
    run: |
      vm run 'cat /srv/keep/data.txt'
    expect: important
solution: |
  vm run 'lvremove -y scratch/junk; vgreduce scratch /dev/vdc; pvremove /dev/vdc'
```
