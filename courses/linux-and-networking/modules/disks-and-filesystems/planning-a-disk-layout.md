---
id: planning-a-disk-layout
title: "Planning a disk layout"
summary: "Before any disk is touched: what each of `/`, `/boot`, the EFI system partition, `/var`, `/home` and swap holds, what goes wrong when they share a filesystem, and how to choose a layout for a real machine."
minutes: 25
objectives:
  - Read a machine's layout from its mount points and partitions
  - Say what `/`, `/boot`, the ESP, `/var`, `/home` and swap each hold, and how big each tends to be
  - Give the reason for putting `/var` or `/home` on a filesystem of its own, and the reason not to
  - Plan a layout for a given machine, and write it down
sources:
  - title: "Filesystem Hierarchy Standard 3.0"
    url: https://refspecs.linuxfoundation.org/FHS_3.0/fhs/index.html
  - title: "Ubuntu Server: Storage configuration"
    url: https://documentation.ubuntu.com/server/explanation/storage/
  - title: "file-hierarchy(7)"
    url: https://man7.org/linux/man-pages/man7/file-hierarchy.7.html
  - title: "Debian Administrator's Handbook: Partitioning"
    url: https://www.debian.org/doc/manuals/debian-handbook/sect.installation-steps.en.html
resources:
  - title: "Red Hat: Recommended partitioning scheme"
    url: https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/performing_a_standard_rhel_9_installation/partitioning-reference_rhel-installer
    kind: reference
    note: "A vendor's sizes for each partition, with its reasons."
---

## This module's machine

Everything in this module happens in the virtual machine from the part on booting. It has a kernel of its own and disks of its own, so nothing you do to a disk here can reach anything else.

```console runnable
$ vm boot --disk data:4G

$ vm run 'hostname; uname -r'
vm
7.0.0-43-generic
```

`vm boot --disk data:4G` powers it on with a blank 4 GiB disk added, which appears as `/dev/vdb`. `vm run 'COMMAND'` runs one command as root. `vm` alone opens a shell as `learner`, who has `sudo`. Everything you change is thrown away by `vm stop`, so try things freely.

## What is on a disk

A Linux system has one tree of files, starting at `/`. A disk has **partitions**, each a run of sectors that the partition table gives a start, a size and a type. A partition usually holds one filesystem. The **mount points** connect the two: each is a folder in the tree where a filesystem's contents appear.

Planning a disk layout means deciding how many filesystems the tree is built from, and where in the tree each one goes. Here is the layout this machine came with:

```console runnable
$ vm run 'lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT /dev/vda'
NAME     SIZE TYPE FSTYPE MOUNTPOINT
vda       16G disk
├─vda1  14.9G part ext4   /
├─vda13 1023M part ext4   /boot
├─vda14    4M part
└─vda15  106M part vfat   /boot/efi
```

| Column | What it says |
| --- | --- |
| `NAME` | The device under `/dev`. `vda` is the whole disk and `vda1` a partition of it; the tree lines show which belongs to which |
| `SIZE` | Its size. `14.9G` here is GiB, and `lsblk` rounds |
| `TYPE` | `disk`, `part`, and later `lvm`, `raid1` or `crypt` |
| `FSTYPE` | The filesystem found on it. Empty means none |
| `MOUNTPOINT` | Where it appears in the tree. Empty means nowhere |

Four partitions, three of them mounted. `vda14` has no filesystem at all. It is 4 MiB for the BIOS bootloader's own code, from the lesson on firmware. The partition numbers skip from 1 to 13: numbers are names, and this image's builder picked them.

The same thing, from the point of view of the tree:

```console runnable
$ vm run 'findmnt --real -o TARGET,SOURCE,FSTYPE'
TARGET        SOURCE     FSTYPE
/             /dev/vda1  ext4
└─/boot       /dev/vda13 ext4
  └─/boot/efi /dev/vda15 vfat
```

`--real` leaves out the kernel's virtual filesystems such as `proc`. `/boot/efi` hangs under `/boot`, because you can only mount onto a folder that already exists in the tree: `/` first, then `/boot`, then `/boot/efi` inside it.

Nothing here has `/var` or `/home` of its own. A cloud image can't know what you will run, so it keeps one big `/` and leaves the rest to you. Whether that's right for your machine is what this lesson is about.

```figure storage-stack
A stack read from bottom to top. A block device, /dev/vdb, is a numbered row of sectors. A partition table at its start divides the sectors into partitions, /dev/vdb1 and /dev/vdb2. A filesystem on a partition turns its sectors into files and folders. A mount attaches that filesystem to a folder in the one tree of files, /var or /home. Each layer has its own tools: lsblk and sfdisk for the device and table, mkfs for the filesystem, mount and fstab for the mount.
```

The whole of this module is that picture, layer by layer: `lsblk` and `fdisk` for the bottom two, `mkfs` for the third, `mount` for the top, and after that the tools that check and watch the result.

## What each one holds

### The / (root) filesystem

The **/ (root) filesystem** holds everything that nothing else claims, and everything needed to get as far as mounting the rest: `/etc`, `/usr`, `/bin`, `/lib`, `/sbin` (the last three are symbolic links into `/usr` here). It is the one filesystem a machine can't do without. A server with no large data needs 10–30 GiB, and a desktop more, because applications live in `/usr`.

### The /boot filesystem

The **/boot filesystem** holds kernels, initramfs images and the GRUB configuration. A kernel plus its initramfs is about 100 MiB, and a machine keeps two or three: this one holds two in its 190 MiB. So 1 GiB is the usual size.

It gets a partition of its own when the bootloader can't read what `/` is on. GRUB has no way to reach inside an encrypted volume that uses LUKS2, and limited ways into some software RAID and LVM layouts. So a machine with an encrypted root has a plain `/boot` beside it, unencrypted, or it couldn't start. That's the real reason for the separate partition. On a plain ext4 root it isn't strictly needed, and it's kept mostly by habit.

The most common way a separate `/boot` hurts is that it fills with old kernels, and the next package upgrade fails while building a new initramfs.

### The EFI System Partition (ESP)

The **EFI System Partition (ESP)** is a FAT partition with a special type code, read by the firmware. It holds `.efi` files and nothing else, usually at `/boot/efi`. A machine that boots with UEFI must have one, and one machine needs only one even with several operating systems. Installers make it 100–550 MiB. FAT is required by the UEFI specification, which is why it is `vfat` when everything else is `ext4`. A BIOS machine doesn't need one.

### The /var filesystem

The **/var filesystem** is where programs write while running: logs, mail queues, databases in `/var/lib`, package caches, print spools, the journal. It is the part of the tree that grows on its own, with no one typing anything.

That's the reason to separate it. If `/var` is part of `/`, a runaway log can fill `/`, and then nothing on the machine can write anything: no new logins with a lock file, no package installs, no editing of `/etc`. With a separate `/var`, the runaway log fills `/var`, and the machine stays up and reachable while you deal with it.

### The /home filesystem

The **/home filesystem** holds users' own files. Separating it has two benefits: one user can't fill the system, and you can reinstall the operating system without touching their data. On a server with no human users it might hold nothing at all, which is a reason not to bother.

### Swap space

**Swap space** is disk the kernel can move pages of memory to. It can be a partition, or a file on an existing filesystem. It is the one thing in this list with no mount point, because it holds no files. Old advice said twice the machine's memory, and that advice belongs to machines with 64 MiB. Today it is often 1–4 GiB, or the same as RAM if the machine must hibernate, since hibernation writes all of memory to it. The lesson on swap comes later in this module.

### The others

Some installations also separate `/tmp` (often a `tmpfs` in memory now), `/var/log` and `/var/lib/postgresql` (so a database and the logs about it cannot starve each other), and `/srv` or `/opt` for data and third-party software. The same reasoning applies to all of them.

## Why not split everything

Every separate filesystem has a price: you have to guess its size today, and you'll guess wrong. A machine with a 10 GiB `/var` that needs 30 and an 80 GiB `/home` with 2 GiB in it is out of space with most of its disk free. Moving a partition's boundary is awkward; fixing that is much of what LVM, in the next module, is for.

So modern layouts are a balance:

| Machine | Usual layout | Why |
| --- | --- | --- |
| Cloud VM, container host | ESP, `/`; no swap, or a small file | Disks are cheap to replace, and sizes are unknowable. Data goes on an attached volume |
| Laptop or desktop | ESP, `/boot`, encrypted `/` (with `/home` in it), a swap file | Encryption forces the plain `/boot`. Splitting `/home` costs more than it saves |
| Web or mail server | ESP, `/boot`, `/`, `/var` on LVM | Keeps logs and queues from filling `/`. LVM lets you resize later |
| Database server | ESP, `/`, a fast separate disk at `/var/lib/postgresql` | The data gets its own disk, for speed, for backups and for growth |
| Shared system with many users | ESP, `/`, `/var`, `/home` with quotas | The boundaries protect users from each other |

These are the questions to answer, in order:

1. **UEFI or BIOS?** UEFI needs an ESP; BIOS on GPT needs a small BIOS boot partition.
2. **Is `/` encrypted, or on something the bootloader can't read?** Then `/boot` is separate.
3. **What grows without anyone asking?** That's usually `/var`, or a part of it.
4. **Can anything here be replaced with no loss?** Separating data from the system makes rebuilds easy.
5. **How sure am I of the sizes?** Not at all, usually. So leave part of the disk unallocated, or use LVM, or keep fewer partitions.

```quiz
id: pl-why-var
question: "A mail server's queue fills its disk overnight. With a separate `/var`, what is different the next morning?"
options:
  - text: "`/` still has room, so you can log in, edit configuration and install tools to deal with it"
    correct: true
  - text: "No mail is lost, because the kernel moves the overflow onto `/`"
  - text: "The machine has rebooted itself, because `/var` is required to run"
  - text: "Nothing differs; a full filesystem stops the whole machine whichever one it is"
explain: "A full `/var` stops what writes to `/var`, which may be bad enough, but the rest of the tree still takes writes. The kernel never spills one filesystem into another."
```

## Reading your own numbers

Before you plan, measure. `df` shows how full each filesystem is, and `du` shows what fills it. Both get a lesson of their own later in this module.

```console runnable
$ vm run 'df -h --output=target,fstype,size,used,avail -x tmpfs -x devtmpfs -x efivarfs'
Mounted on Type  Size  Used Avail
/          ext4   15G  2.7G   12G
/boot      ext4  989M  190M  732M
/boot/efi  vfat  105M  6.3M   99M

$ vm run 'du -xsh /usr /var /etc /home /boot 2>/dev/null'
2.3G	/usr
381M	/var
6.6M	/etc
32K	/home
190M	/boot
```

`-x tmpfs` on `df` hides a filesystem type. `-x` on `du` means something else: stay on the filesystem of the folder you started in, so `/boot` above doesn't include the ESP mounted inside it.

This machine's whole system fits in under 3 GiB, of which `/usr` is most. That's a useful number. A server's `/` of 20 GiB is generous, and what makes a machine big is its data.

## A device's name is not its identity

One thing to settle before writing anything down. The name `/dev/vdb` belongs to whichever disk the kernel found second during this boot. Add a disk, or change a cable, and it can change. So a plan names disks by what they are, and the configuration names filesystems by what is on them:

```console runnable
$ vm run 'lsblk -o NAME,SERIAL,UUID,LABEL /dev/vda1 /dev/vda15 /dev/vdb'
NAME  SERIAL UUID                                 LABEL
vda1         a9c87573-c170-44a0-8c14-09fcc03a56a9 cloudimg-rootfs
vda15        1709-D254                            UEFI
vdb   data
```

`SERIAL` here is `data`, the name you gave it on `vm boot`. Real disks have a manufacturer's serial number. `UUID` and `LABEL` are written into the filesystem when it's made, so they follow it wherever the disk goes. You will use them in `/etc/fstab` in the lesson on mounting.

## Writing a plan down

A plan is a table you can check against what you have. Here it is for a 100 GiB disk in a small web and mail server that boots with UEFI:

| Mount point | Size | Filesystem | Why |
| --- | --- | --- | --- |
| `/boot/efi` | 512 MiB | vfat | Firmware needs it |
| `/boot` | 1 GiB | ext4 | Room for three kernels |
| `/` | 25 GiB | ext4 | The system, with room for updates |
| `/var` | 40 GiB | xfs | Logs, mail, the website's data |
| (swap) | 2 GiB | swap | A cushion against memory spikes |
| (unallocated) | the rest | | For whichever guess turns out wrong |

The unallocated space is the most useful line in that table. It costs nothing, and it pays for the first wrong guess.

```quiz
id: pl-efi-fat
question: "Why is the ESP `vfat` when everything else on the disk is `ext4`?"
options:
  - text: "The firmware reads it, and the UEFI specification requires a FAT filesystem"
    correct: true
  - text: "FAT is faster for small files, and kernels load quickly from it"
  - text: "ext4 can't hold a file ending in `.efi`"
  - text: "It was a limit of old installers; any filesystem works now"
explain: "The firmware runs before any kernel exists, so it reads the partition with its own small FAT driver. It has no driver for ext4."
```

```quiz
id: pl-boot
question: "A laptop's root filesystem is encrypted with LUKS2. Why does it have a separate, unencrypted `/boot`?"
options:
  - text: "The bootloader has to read the kernel and initramfs before anything can unlock the root"
    correct: true
  - text: "Kernels can't be stored on an encrypted disk because they would run too slowly"
  - text: "It gives the bootloader somewhere to keep the disk's password"
  - text: "It's only a habit; `/boot` could be inside the encrypted root"
explain: "Unlocking happens in the initramfs, so the initramfs must be readable before unlocking. The password is typed, never stored in `/boot`."
```

```quiz
id: pl-mount
question: "`lsblk` shows `vda14`, 4 MiB, with no filesystem and no mount point. What is that?"
options:
  - text: "The BIOS boot partition, raw space where GRUB keeps its core image on a GPT disk"
    correct: true
  - text: "A damaged partition that should be removed"
  - text: "Free space the partition table hasn't assigned"
  - text: "The swap partition, since swap has no mount point"
explain: "A partition doesn't have to hold a filesystem. Swap would say `swap` under `FSTYPE`, and free space isn't a partition at all."
```

```quiz
id: pl-swap-size
question: "Which machine actually needs swap at least as big as its memory?"
options:
  - text: "One that hibernates, since hibernation writes memory out to swap"
    correct: true
  - text: "Every machine, by the rule of twice the RAM"
  - text: "A database server, so that it can't run out of memory"
  - text: "A container host, because containers can't share memory"
explain: "The two-times rule dates from machines with very little memory. Beyond hibernation, swap is a cushion and is usually small."
```

```quiz
id: pl-identity
question: "Why should a plan or a configuration not rely on the name `/dev/vdb`?"
options:
  - text: "The name belongs to whichever disk the kernel found second this boot, and it can change"
    correct: true
  - text: "Names beginning with `vd` are only valid in a virtual machine"
  - text: "Device names can't be used by `mount`"
  - text: "It would stop working as soon as the disk is partitioned"
explain: "Names follow discovery order. UUIDs and labels are written into the filesystem and go wherever it goes."
```

## The commands

| Command | What it does |
| --- | --- |
| `lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT` | Shows disks, partitions and where each is mounted |
| `lsblk -o NAME,SERIAL,UUID,LABEL` | Shows what identifies each one |
| `findmnt --real` | Shows the tree of real mounted filesystems |
| `df -h` | Shows how full each filesystem is |
| `du -xsh FOLDER` | Adds up a folder, staying on its filesystem |
| `vm boot --disk NAME:SIZE` | Boots the machine with a blank disk added |

```mistakes
- **Treating two times RAM as a rule.** It comes from machines with far less memory. Size swap for what the machine does.
- **Splitting by habit.** Five partitions sized by guesswork waste space and get full one at a time. Split for a reason you can state.
- **Sizing `/boot` too tightly.** It holds several kernels and initramfs images, and a full `/boot` breaks kernel upgrades. Give it 1 GiB.
- **Formatting the ESP on a machine with another system.** There is one ESP, and every system's bootloader is on it.
- **Allocating every sector on day one.** Free space can be claimed later. Space given to the wrong partition is much harder to move.
```

## Practice

These tasks use the virtual machine. Each setup stops it and boots it fresh, which takes a minute or two. The first check of a task allows for that.

```task
id: pl-read
title: Read this machine's layout
goal: |
  From the machine's own commands, write these into `/home/learner/layout` in the node (not in the virtual machine):

  - `root-device.txt`: the device mounted at `/`, such as `/dev/vda9`.
  - `esp-device.txt`: the device mounted at `/boot/efi`.
  - `no-fs.txt`: the name of the partition of `vda` that has no filesystem on it, such as `vda9`.
  - `root-type.txt`: the filesystem type of `/`.
setup: |
  vm stop
  vm boot
  rm -rf /home/learner/layout
  mkdir -p /home/learner/layout
hints:
  - '`vm run ''findmnt -no SOURCE /''` prints the device on its own, and its output can go into a file in the node: `vm run ''...'' > /home/learner/layout/root-device.txt`.'
  - '`findmnt -no FSTYPE /` prints the type. For the partition with no filesystem, `lsblk -nro NAME,FSTYPE /dev/vda` and look for a line with only one word, ignoring the disk itself.'
checks:
  - name: root-device.txt names the root's device
    run: |
      vm run 'findmnt -no SOURCE /' | cmp - /home/learner/layout/root-device.txt && echo same
    expect: same
    timeout: 300
  - name: esp-device.txt names the ESP's device
    run: |
      vm run 'findmnt -no SOURCE /boot/efi' | cmp - /home/learner/layout/esp-device.txt && echo same
    expect: same
  - name: no-fs.txt names the partition with no filesystem
    run: cat /home/learner/layout/no-fs.txt
    expect: vda14
  - name: root-type.txt holds the type
    run: cat /home/learner/layout/root-type.txt
    expect: ext4
solution: |
  vm run 'findmnt -no SOURCE /' > /home/learner/layout/root-device.txt
  vm run 'findmnt -no SOURCE /boot/efi' > /home/learner/layout/esp-device.txt
  vm run 'lsblk -nro NAME,FSTYPE /dev/vda' | awk 'NF == 1 && $1 != "vda"' > /home/learner/layout/no-fs.txt
  vm run 'findmnt -no FSTYPE /' > /home/learner/layout/root-type.txt
```

```task
id: pl-plan
title: Write a plan
goal: |
  A machine is about to be installed: a 200 GiB disk, booting with UEFI, with an encrypted root, serving a busy website whose logs have filled its disk before.

  Write `/home/learner/plan/layout.txt` with one line per filesystem, in the form `MOUNTPOINT SIZE-IN-GIB TYPE`, such as `/data 10 ext4`. Use a `swap` line as `swap 2 swap`. The plan must:

  - have a `/boot/efi` line of type `vfat`, under 1 GiB (write `0.5`),
  - have a `/boot` line that is not encrypted (write `ext4`) and at least 1 GiB,
  - have a `/` line,
  - keep the logs from filling `/`,
  - leave at least 20 GiB of the disk unallocated.
setup: |
  rm -rf /home/learner/plan
  mkdir -p /home/learner/plan
hints:
  - 'What fills a disk with logs is `/var`, or `/var/log` alone. Either one, as its own line, keeps them from `/`.'
  - 'Add up the sizes column with `awk ''{s+=$2} END {print s}''`, and keep it at 180 or under.'
checks:
  - name: the ESP is vfat and under 1 GiB
    run: awk '$1 == "/boot/efi" && $2 < 1 && $3 == "vfat" {print "ok"}' /home/learner/plan/layout.txt
    expect: ok
  - name: /boot is ext4 and at least 1 GiB
    run: awk '$1 == "/boot" && $2 >= 1 && $3 == "ext4" {print "ok"}' /home/learner/plan/layout.txt
    expect: ok
  - name: there is a root line
    run: awk '$1 == "/" {print "ok"}' /home/learner/plan/layout.txt
    expect: ok
  - name: /var or /var/log has its own line
    run: awk '$1 == "/var" || $1 == "/var/log" {print "ok"; exit}' /home/learner/plan/layout.txt
    expect: ok
  - name: at least 20 GiB is left unallocated
    run: |
      awk '{s += $2} END {print (s > 0 && s <= 180) ? "ok" : "over"}' /home/learner/plan/layout.txt
    expect: ok
solution: |
  printf '%s\n' '/boot/efi 0.5 vfat' '/boot 1 ext4' '/ 40 ext4' '/var 100 xfs' 'swap 4 swap' > /home/learner/plan/layout.txt
```
