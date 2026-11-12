---
id: software-raid
title: "Software RAID"
summary: "The Linux kernel's RAID, built and run with `mdadm`: what RAID 0, 1, 5, 6 and 10 trade between space, speed and safety, building a mirror and a RAID 5 with a spare, reading `/proc/mdstat`, failing a disk and rebuilding, and recording arrays in `mdadm.conf` so they come back under the same name."
minutes: 40
objectives:
  - Say what RAID 0, 1, 5, 6 and 10 give, how many disks each needs, and how many it survives losing
  - Build RAID 1 and RAID 5 arrays with `mdadm --create`, with a spare
  - Read an array's state in `/proc/mdstat` and `mdadm --detail`
  - Fail a disk, remove it, add a replacement, and watch the rebuild
  - Record arrays in `mdadm.conf`, and say what partition type `0xFD` was for
sources:
  - title: "mdadm(8)"
    url: https://man7.org/linux/man-pages/man8/mdadm.8.html
  - title: "mdadm.conf(5)"
    url: https://man7.org/linux/man-pages/man5/mdadm.conf.5.html
  - title: "md(4)"
    url: https://man7.org/linux/man-pages/man4/md.4.html
  - title: "Linux kernel: RAID arrays"
    url: https://docs.kernel.org/admin-guide/md.html
resources:
  - title: "Linux RAID wiki"
    url: https://raid.wiki.kernel.org/index.php/Linux_Raid
    kind: guide
    note: "The md developers' own wiki, including what to do when an array won't assemble."
  - title: "ArchWiki: RAID"
    url: https://wiki.archlinux.org/title/RAID
    kind: guide
    note: "Every level, with the `mdadm` commands for each."
---

## The setup

This lesson uses the virtual machine with five blank 1 GiB disks, `/dev/vdb` to `/dev/vdf`:

```console runnable
$ vm stop

$ vm boot --disk a:1G --disk b:1G --disk c:1G --disk d:1G --disk e:1G

$ vm run 'lsblk -d -o NAME,SIZE /dev/vd[b-f]'
NAME SIZE
vdb    1G
vdc    1G
vdd    1G
vde    1G
vdf    1G
```

## RAID levels

**RAID**, a redundant array of independent disks, makes several disks act as one, to be bigger, faster, survive a disk failing, or some of each. Linux does it in the kernel, with the **md** (multiple devices) driver; the arrays are `/dev/md0`, `/dev/md1` and so on, and **`mdadm`** builds and manages them. A hardware RAID card does the same in its own firmware and shows the system one disk.

```figure raid-levels
Five rows, one per RAID level, each showing data blocks A1, A2, A3 and so on laid across disks. RAID 0 over two disks: A1 on disk 1, A2 on disk 2, A3 on disk 1, alternating; no copies; lose one disk and everything is lost. RAID 1 over two disks: every block on both disks. RAID 5 over three disks: two data blocks and one parity block P per stripe, with the parity moving to a different disk each stripe; any one disk can be lost. RAID 6 over four disks: two data blocks and two parity blocks, P and Q, per stripe; any two disks can be lost. RAID 10 over four disks: two mirrored pairs, with blocks striped across the pairs.
```

| Level | How | Disks | Space you get from N disks | Survives losing |
| --- | --- | --- | --- | --- |
| **0**, striping | Blocks spread across the disks in turn | 2+ | N | Nothing: any disk lost loses all of it |
| **1**, mirroring | Every block on every disk | 2+ | 1 | N − 1 disks |
| **5**, striping with parity | Each stripe has one parity block, on a different disk each time | 3+ | N − 1 | One disk |
| **6**, double parity | Two parity blocks per stripe | 4+ | N − 2 | Any two disks |
| **10**, striped mirrors | Pairs of mirrors, striped | 4+ | N ÷ 2 | One per pair |

**Parity** is the XOR of the data blocks in a stripe: given all but one of the blocks in a stripe, XOR gives back the missing one. That's how RAID 5 rebuilds a lost disk from the others. It's also why a RAID 5 write costs more than a plain one: changing one block means reading the old block and the old parity, and writing both. A RAID 5 of large disks is risky, too, because rebuilding means reading every other disk in full, and a second failure or unreadable sector during that is the end of the array; RAID 6 is the usual answer.

**RAID isn't a backup.** Deleting a file, or a program writing nonsense, does it on every disk at once. RAID keeps a machine running through a disk failure; backups, two lessons on, bring back what was lost.

## A mirror

**`mdadm --create`** takes the array's device, its level, the number of active disks, and the disks:

```console runnable
$ vm run 'mdadm --create /dev/md0 --run --level=1 --raid-devices=2 /dev/vdb /dev/vdc'
mdadm: Note: this array has metadata at the start and
    may not be suitable as a boot device.  If you plan to
    store '/boot' on this device please ensure that
    your boot-loader understands md/v1.x metadata, or use
    --metadata=0.90
mdadm: Defaulting to version 1.2 metadata
mdadm: array /dev/md0 started.
```

`--run` answers the "Continue creating array?" question the note would otherwise ask. Each disk now starts with an md **superblock**, version 1.2, which records the array's UUID, its level, and this disk's place in it. The note is about booting: a boot loader reading one half of a mirror sees the superblock, not a filesystem, at the start. GRUB understands md, so it only matters for older loaders.

**`/proc/mdstat`** is the kernel's view of every array, and the first thing to look at:

```console runnable
$ vm run 'cat /proc/mdstat'
Personalities : [raid0] [raid1] [raid4] [raid5] [raid6] [raid10] [linear]
md0 : active raid1 vdc[1] vdb[0]
      1046528 blocks super 1.2 [2/2] [UU]

unused devices: <none>
```

| Part | Meaning |
| --- | --- |
| `Personalities` | RAID levels the kernel has loaded |
| `md0 : active raid1` | The array, its state and level |
| `vdc[1] vdb[0]` | Its disks, each with its slot number; `(F)` marks a failed one, `(S)` a spare |
| `1046528 blocks` | Its size in KiB |
| `[2/2]` | Disks it should have / disks working |
| `[UU]` | One letter per slot: `U` up, `_` missing |

A new mirror starts with a **resync**, the first pass making the two disks identical, and while it runs `/proc/mdstat` has a fourth line for it: a bar, `resync =` and a percentage, and an estimate of the time left. On these 1 GiB disks it was over before `cat` ran. The array is usable during the resync; it's just slower. `mdadm --wait /dev/md0` waits for it to finish. **`mdadm --detail`** says the same at length:

```console runnable
$ vm run 'mdadm --wait /dev/md0; mdadm --detail /dev/md0'
/dev/md0:
           Version : 1.2
     Creation Time : Mon Nov  9 15:36:26 2026
        Raid Level : raid1
        Array Size : 1046528 (1022.00 MiB 1071.64 MB)
     Used Dev Size : 1046528 (1022.00 MiB 1071.64 MB)
      Raid Devices : 2
     Total Devices : 2
       Persistence : Superblock is persistent

       Update Time : Mon Nov  9 15:36:35 2026
             State : clean
    Active Devices : 2
   Working Devices : 2
    Failed Devices : 0
     Spare Devices : 0

Consistency Policy : resync

              Name : vm:0  (local to host vm)
              UUID : 44fddd38:7ff20a7b:a1a7afa6:04f7d435
            Events : 17

    Number   Major   Minor   RaidDevice State
       0     253       16        0      active sync   /dev/vdb
       1     253       32        1      active sync   /dev/vdc
```

`Name` is the host and array number, `vm:0`; `UUID` identifies the array whatever its device is called. `mdadm --examine /dev/vdb` reads one disk's superblock, which is how you find out what a loose disk belonged to.

`/dev/md0` is a block device like any other: a filesystem, a PV for LVM, or swap.

```console runnable
$ vm run 'mkfs.ext4 -q /dev/md0; mkdir -p /srv/mirror; mount /dev/md0 /srv/mirror; seq 1 100000 > /srv/mirror/numbers; df -h /srv/mirror'
Filesystem      Size  Used Avail Use% Mounted on
/dev/md0        988M  852K  920M   1% /srv/mirror
```

Two 1 GiB disks give 1 GiB.

## mdadm.conf

At boot, the system finds md superblocks on disks as they appear and assembles each array. Without being told, it can't know an array's name was `md0`, so it picks one counting down from `md127`, and an `/etc/fstab` line for `/dev/md0` fails. **`mdadm.conf`** says what each array is called. On Debian and Ubuntu it's `/etc/mdadm/mdadm.conf`; on Red Hat systems, `/etc/mdadm.conf`:

```console runnable
$ vm run 'grep -v "^#" /etc/mdadm/mdadm.conf | grep .'
HOMEHOST <system>
MAILADDR root

$ vm run 'mdadm --detail --scan'
ARRAY /dev/md0 metadata=1.2 UUID=44fddd38:7ff20a7b:a1a7afa6:04f7d435
```

**`mdadm --detail --scan`** prints an `ARRAY` line for each running array, in the file's own format, so it's appended as is. The initramfs has its own copy of `mdadm.conf`, used for arrays needed before the root filesystem is mounted, so rebuild it after changing the file:

```console runnable
$ vm run 'mdadm --detail --scan >> /etc/mdadm/mdadm.conf; update-initramfs -u 2>&1 | tail -1'
update-initramfs: Generating /boot/initrd.img-7.0.0-43-generic
```

| Line | Meaning |
| --- | --- |
| `ARRAY /dev/md0 UUID=…` | Assemble the array with this UUID as `/dev/md0` |
| `DEVICE partitions` | Which devices to look on; the default, every partition and disk |
| `HOMEHOST <system>` | Arrays whose name starts with this host's name are local |
| `MAILADDR root` | Where `mdadm --monitor` mails alerts |

An `/etc/fstab` line for the filesystem on it can use `/dev/md0` once `mdadm.conf` pins the name, or a `UUID=` of the filesystem, which works either way.

## Failing a disk

A disk that fails is marked faulty by the kernel when its I/O errors. **`mdadm --fail`** does the same by hand, which is how to rehearse a replacement:

```console runnable
$ vm run 'mdadm /dev/md0 --fail /dev/vdc; cat /proc/mdstat; tail -1 /srv/mirror/numbers'
Personalities : [raid0] [raid1] [raid4] [raid5] [raid6] [raid10] [linear]
md0 : active raid1 vdc[1](F) vdb[0]
      1046528 blocks super 1.2 [2/1] [U_]

unused devices: <none>
100000
```

`[2/1] [U_]`: one of two disks working, and slot 1 empty. The array is **degraded**, and the data is still all there. Take the failed disk out with `--remove`, put a new one in with `--add`, and the array rebuilds onto it:

```console runnable
$ vm run 'mdadm /dev/md0 --remove /dev/vdc; mdadm /dev/md0 --add /dev/vdd; cat /proc/mdstat'
mdadm: hot removed /dev/vdc from /dev/md0
mdadm: added /dev/vdd
Personalities : [raid0] [raid1] [raid4] [raid5] [raid6] [raid10] [linear]
md0 : active raid1 vdd[2] vdb[0]
      1046528 blocks super 1.2 [2/1] [U_]
      [>....................]  recovery =  0.2% (2880/1046528) finish=6.0min speed=2880K/sec

unused devices: <none>

$ vm run 'mdadm --wait /dev/md0; grep -A1 ^md0 /proc/mdstat'
md0 : active raid1 vdd[2] vdb[0]
      1046528 blocks super 1.2 [2/2] [UU]
```

`recovery` is a rebuild, where `resync` was the first pass. `vdd` got a new slot number, 2. The removed disk still has its superblock; before using `vdc` anywhere else, wipe it with **`mdadm --zero-superblock /dev/vdc`**, or the next boot may try to assemble it.

`mdadm --monitor`, run by `mdmonitor.service`, watches every array in `mdadm.conf` and mails `MAILADDR` when one degrades. A monthly check, from `mdcheck_start.timer` on Debian and Ubuntu, reads every block of every array to find unreadable sectors before a rebuild does; `echo check > /sys/block/md0/md/sync_action` starts one by hand.

## RAID 5 with a spare

A **spare** is a disk in the array that holds nothing until another fails, and then the array rebuilds onto it by itself. Stop the mirror and clear its disks, then build a RAID 5 from three disks with a fourth as spare:

```console runnable
$ vm run 'umount /srv/mirror; mdadm --stop /dev/md0; mdadm --zero-superblock /dev/vdb /dev/vdc /dev/vdd'
mdadm: stopped /dev/md0

$ vm run 'mdadm --create /dev/md1 --run --level=5 --raid-devices=3 --spare-devices=1 /dev/vdb /dev/vdc /dev/vdd /dev/vde 2>&1; mdadm --wait /dev/md1; grep -A1 ^md1 /proc/mdstat'
mdadm: Defaulting to version 1.2 metadata
mdadm: array /dev/md1 started.
md1 : active raid5 vdd[4] vde[3](S) vdc[1] vdb[0]
      2093056 blocks super 1.2 level 5, 512k chunk, algorithm 2 [3/3] [UUU]
```

Three 1 GiB disks give 2 GiB: one disk's worth goes to parity. `512k chunk` is how much goes on one disk before the stripe moves to the next. A new RAID 5 is built degraded, with the last disk added as if it were a replacement, because rebuilding one disk is faster than computing parity for all of them; that's why `vdd` has slot 4 and the spare, `vde`, has 3.

Fail a disk, and the spare takes its place without anyone doing anything:

```console runnable
$ vm run 'mdadm /dev/md1 --fail /dev/vdc; sleep 1; mdadm --wait /dev/md1; grep -A1 ^md1 /proc/mdstat'
md1 : active raid5 vdd[4] vde[3] vdc[1](F) vdb[0]
      2093056 blocks super 1.2 level 5, 512k chunk, algorithm 2 [3/3] [UUU]
```

`[3/3] [UUU]` again, with `vde` working and `vdc` failed. Remove `vdc`, add a new disk, and it becomes the new spare. `mdadm --grow` changes an array that exists: more disks, `--raid-devices=4`, or a new level.

## Partitions, and type 0xFD

An array can be built from whole disks, as here, or from partitions. Partitions have one advantage: a replacement disk of the same nominal size may be a few sectors smaller, and an array of partitions made slightly under the full size takes it.

On MBR disks, a RAID partition was given type **`0xFD`**, "Linux raid autodetect". The kernel itself, at boot, assembled every array it found on `0xFD` partitions, without `mdadm`. That autodetection works only with the old 0.90 superblock and only when md is built into the kernel, not a module, so it's no longer used: today `mdadm`, run by udev and in the initramfs, assembles arrays. The type survives as a label. On GPT the type is "Linux RAID", which `sfdisk` calls `raid`.

LVM can also build RAID itself, with `lvcreate --type raid1 -m 1` or `--type raid5`, using the same md code underneath. Putting LVM on top of an `mdadm` array is the older and still more common arrangement.

```quiz
id: rd-capacity
question: "Four 4 TB disks in RAID 5. How much space, and how many disk failures can it survive?"
options:
  - text: "12 TB; one disk"
    correct: true
  - text: "16 TB; one disk"
  - text: "8 TB; two disks"
  - text: "12 TB; two disks"
explain: "N − 1 disks of space, one disk's worth of parity. RAID 6 would give 8 TB and survive any two."
```

```quiz
id: rd-mdstat
question: "`/proc/mdstat` shows `md0 : active raid1 vdc[1](F) vdb[0]` and `[2/1] [U_]`. What's the state?"
options:
  - text: "Degraded: `vdc` failed, `vdb` is working, and all the data is still on `vdb`"
    correct: true
  - text: "Rebuilding onto `vdc`"
  - text: "`vdb` failed and `vdc` is a spare"
  - text: "The array is stopped"
explain: "`(F)` marks the failed disk, and `_` the empty slot. `--remove` it and `--add` a new one."
```

```quiz
id: rd-md127
question: "After a reboot, an array that was `/dev/md0` comes up as `/dev/md127`, and its `/etc/fstab` line fails. What was missing?"
options:
  - text: "Its `ARRAY` line in `mdadm.conf`, and the initramfs rebuilt with it"
    correct: true
  - text: "Partition type `0xFD` on its disks"
  - text: "`mdadm --zero-superblock`"
  - text: "A spare"
explain: "`mdadm --detail --scan` prints the line. Mounting by filesystem UUID avoids the problem too."
```

```quiz
id: rd-backup
question: "Why isn't a RAID 1 mirror a backup?"
options:
  - text: "A deleted or overwritten file is deleted or overwritten on both disks at once"
    correct: true
  - text: "The two disks are written at different times"
  - text: "It survives only one failure"
  - text: "It can't be read while degraded"
explain: "RAID protects against a disk failing. Backups protect against everything else."
```

```quiz
id: rd-zero
question: "A disk removed from an array will be used for something else. What do you run on it first?"
options:
  - text: "`mdadm --zero-superblock`, so nothing tries to assemble it into an array again"
    correct: true
  - text: "`mdadm --stop`"
  - text: "`mdadm --fail`"
  - text: "Nothing: removing it cleared it"
explain: "The superblock stays on the disk after `--remove`."
```

```quiz
id: rd-fd
question: "What did MBR partition type `0xFD` do?"
options:
  - text: "Told the kernel to assemble arrays from those partitions at boot, which works only with 0.90 superblocks and a built-in md driver"
    correct: true
  - text: "Made the partition hidden from Windows"
  - text: "Is required on every RAID member today"
  - text: "Marked a partition as a RAID spare"
explain: "Today `mdadm` assembles arrays from udev and the initramfs; the type is only a label."
```

## The commands

| Command | What it does |
| --- | --- |
| `mdadm --create /dev/mdN --level=L --raid-devices=N DEV…`, `--spare-devices=N`, `--run` | Builds an array |
| `cat /proc/mdstat` | Every array, its disks and any rebuild |
| `mdadm --detail /dev/mdN` | One array, at length |
| `mdadm --examine DEV` | One disk's superblock |
| `mdadm --detail --scan` | `ARRAY` lines for `mdadm.conf` |
| `mdadm /dev/mdN --fail DEV`, `--remove DEV`, `--add DEV` | Replaces a disk |
| `mdadm --wait /dev/mdN` | Waits for a resync or rebuild |
| `mdadm --stop /dev/mdN`, `mdadm --assemble --scan` | Stops an array, or assembles every one found |
| `mdadm --zero-superblock DEV` | Wipes a disk's md superblock |
| `mdadm --grow /dev/mdN --raid-devices=N` | Reshapes an array |
| `update-initramfs -u` | Copies the new `mdadm.conf` into the initramfs |

```mistakes
- **Treating RAID as a backup.** It isn't one.
- **Not recording the array in `mdadm.conf`.** It comes back as `md127`.
- **Not rebuilding the initramfs after changing `mdadm.conf`.** The old copy there names the arrays at boot.
- **Not watching for a degraded array.** The second failure is the one that loses the data. Set `MAILADDR` and keep `mdmonitor` running.
- **Reusing a removed disk without `--zero-superblock`.** It can be assembled back into the old array.
- **Large disks in RAID 5.** A rebuild reads every other disk in full; RAID 6 survives an error during it.
```

## Practice

These tasks use the virtual machine with five blank 1 GiB disks, `/dev/vdb` to `/dev/vdf`.

```task
id: rd-mirror
title: Build a mirror
goal: |
  In the virtual machine:

  - Build a RAID 1 array `/dev/md0` from `/dev/vdb` and `/dev/vdc`.
  - Put ext4 on it and mount it at `/srv/mirror`.
  - Record it in `/etc/mdadm/mdadm.conf`.
setup: |
  vm stop
  vm boot --disk a:1G --disk b:1G --disk c:1G --disk d:1G --disk e:1G
hints:
  - '`mdadm --create /dev/md0 --run --level=1 --raid-devices=2 /dev/vdb /dev/vdc`.'
  - '`mdadm --detail --scan >> /etc/mdadm/mdadm.conf`.'
checks:
  - name: md0 is a RAID 1 of two disks
    run: |
      vm run 'mdadm --detail /dev/md0 | sed -n "s/^ *\(Raid Level\|Raid Devices\) : //p"'
    expect: |
      raid1
      2
    timeout: 300
  - name: mdadm.conf has its ARRAY line
    run: |
      vm run 'grep "^ARRAY" /etc/mdadm/mdadm.conf | grep -c "$(mdadm --detail /dev/md0 | awk "/UUID/ {print \$3}")"'
    expect: "1"
  - name: it's mounted at /srv/mirror
    run: |
      vm run 'findmnt -n -o SOURCE,FSTYPE /srv/mirror'
    expect: /dev/md0 ext4
solution: |
  vm run 'mdadm --create /dev/md0 --run --level=1 --raid-devices=2 /dev/vdb /dev/vdc; mkfs.ext4 -q /dev/md0; mkdir -p /srv/mirror; mount /dev/md0 /srv/mirror; mdadm --detail --scan >> /etc/mdadm/mdadm.conf'
```

```task
id: rd-replace
title: Replace a failing disk
goal: |
  The mirror `/dev/md0`, on `/dev/vdb` and `/dev/vdc`, is mounted at `/srv/mirror`. `/dev/vdc` is failing. In the virtual machine:

  - Mark `/dev/vdc` failed and take it out of the array.
  - Add `/dev/vdd` in its place, and let it rebuild.
  - Wipe the md superblock off `/dev/vdc`.
setup: |
  vm stop
  vm boot --disk a:1G --disk b:1G --disk c:1G --disk d:1G --disk e:1G
  vm run 'mdadm --create /dev/md0 --run --level=1 --raid-devices=2 /dev/vdb /dev/vdc 2> /dev/null; mdadm --wait /dev/md0; mkfs.ext4 -q /dev/md0; mkdir -p /srv/mirror; mount /dev/md0 /srv/mirror; seq 1 100000 > /srv/mirror/numbers'
hints:
  - '`mdadm /dev/md0 --fail /dev/vdc`, then `--remove /dev/vdc`, then `--add /dev/vdd`.'
  - '`mdadm --zero-superblock /dev/vdc`.'
checks:
  - name: the array is whole again
    run: |
      vm run 'mdadm --wait /dev/md0; grep -A1 "^md0" /proc/mdstat | awk "NR == 2 {print \$NF}"'
    expect: "[UU]"
    timeout: 300
  - name: its disks are vdb and vdd
    run: |
      vm run 'mdadm --detail /dev/md0 | awk "/active sync/ {print \$NF}" | sort'
    expect: |
      /dev/vdb
      /dev/vdd
  - name: vdc has no md superblock
    run: |
      vm run 'mdadm --examine /dev/vdc > /dev/null 2>&1 && echo superblock || echo clear'
    expect: clear
  - name: the data is intact
    run: |
      vm run 'tail -1 /srv/mirror/numbers'
    expect: "100000"
solution: |
  vm run 'mdadm /dev/md0 --fail /dev/vdc; mdadm /dev/md0 --remove /dev/vdc; mdadm /dev/md0 --add /dev/vdd; mdadm --zero-superblock /dev/vdc'
```

```task
id: rd-raid5
title: Build RAID 5 with a spare
goal: |
  In the virtual machine, build a RAID 5 array `/dev/md1` from `/dev/vdb`, `/dev/vdc` and `/dev/vdd`, with `/dev/vde` as a spare.
setup: |
  vm stop
  vm boot --disk a:1G --disk b:1G --disk c:1G --disk d:1G --disk e:1G
hints:
  - '`--level=5 --raid-devices=3 --spare-devices=1`, then the four disks, the spare last.'
checks:
  - name: md1 is RAID 5 of three disks and a spare
    run: |
      vm run 'mdadm --wait /dev/md1; mdadm --detail /dev/md1 | sed -n "s/^ *\(Raid Level\|Raid Devices\|Spare Devices\) : //p"'
    expect: |
      raid5
      3
      1
    timeout: 300
  - name: it holds two disks' worth
    run: |
      vm run 'echo $(blockdev --getsize64 /dev/md1)'
    expect: "2143289344"
  - name: vde is the spare
    run: |
      vm run 'mdadm --detail /dev/md1 | awk "/spare/ {print \$NF}"'
    expect: /dev/vde
solution: |
  vm run 'mdadm --create /dev/md1 --run --level=5 --raid-devices=3 --spare-devices=1 /dev/vdb /dev/vdc /dev/vdd /dev/vde'
```
