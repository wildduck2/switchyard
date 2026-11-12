---
id: the-initramfs
title: "The initramfs"
summary: "The small filesystem that gets a kernel to its real root: why it exists, what is in one, what its /init does, adding a module and rebuilding it with update-initramfs and mkinitramfs, stopping inside it with a break word, the old initrd, and what dracut and mkinitrd do on other distributions."
minutes: 40
objectives:
  - Say why the root filesystem needs an initramfs, and when it does not
  - List an initramfs with `lsinitramfs`, and unpack one with `unmkinitramfs`
  - Read its `/init`, and say what it does before the real init runs
  - Add a module with `/etc/initramfs-tools/modules`, and rebuild with `update-initramfs`
  - Build one to another file with `mkinitramfs`
  - Stop inside it with `break=`, and read the failure when it cannot find the root
  - Say how `initrd` differs, and what `dracut` and `mkinitrd` do on other distributions
sources:
  - title: "initramfs-tools(7)"
    url: https://manpages.ubuntu.com/manpages/resolute/man7/initramfs-tools.7.html
  - title: "update-initramfs(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/update-initramfs.8.html
  - title: "mkinitramfs(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/mkinitramfs.8.html
  - title: "lsinitramfs(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/lsinitramfs.8.html
  - title: "Ramfs, rootfs and initramfs, the kernel's documentation"
    url: https://docs.kernel.org/filesystems/ramfs-rootfs-initramfs.html
  - title: "dracut(8)"
    url: https://man7.org/linux/man-pages/man8/dracut.8.html
resources:
  - title: "Using the initial RAM disk (initrd)"
    url: https://docs.kernel.org/admin-guide/initrd.html
    kind: docs
    note: "The kernel's own account of the older mechanism, and how it mounts the root."
---

## Why it exists

The first lesson of this module put the problem in one line: the kernel must mount the root filesystem, and the driver for that disk may be a module, stored as a file on that same disk. It gets worse with everything modern. If the root is on LVM, then finding it means running `vgchange`. If it is on an encrypted disk, someone has to type a passphrase. If it is on a network, it needs an address first. A kernel cannot do any of that alone, since those are programs.

So the bootloader loads a small filesystem into memory beside the kernel, and the kernel runs one program from it. That filesystem is the **initramfs**. Its job ends when the real root is mounted, and then it removes itself.

A kernel with the disk and filesystem drivers built in, and a plain partition as root, does not need one. `root=/dev/vda1` is then all it takes, and many embedded systems boot like that. A distribution cannot ship a kernel with every driver built in, so it uses one.

## What is in one

It is an ordinary file in `/boot`, and `lsinitramfs` lists it. This lesson works in the virtual machine:

```console runnable
$ vm

$ ls -lh /boot/initrd.img-$(uname -r)
-rw-r--r-- 1 root root 62M Nov  9 20:07 /boot/initrd.img-7.0.0-43-generic

$ sudo lsinitramfs /boot/initrd.img-$(uname -r) | wc -l
1919

$ sudo lsinitramfs /boot/initrd.img-$(uname -r) | grep -E '^(init|bin|sbin|lib|etc|scripts|conf|run|usr/bin/kmod)$|/raid1.ko|/xfs.ko|bin/busybox$|sbin/lvm$' | sort
bin
conf
etc
init
lib
run
sbin
scripts
usr/bin/busybox
usr/bin/kmod
usr/lib/modules/7.0.0-43-generic/kernel/drivers/md/raid1.ko.zst
usr/lib/modules/7.0.0-43-generic/kernel/fs/xfs/xfs.ko.zst
usr/sbin/lvm
```

It holds a small Linux: `busybox` for a shell and the common tools, `kmod` to load modules, the `lvm` tools because this machine has them, and over a thousand modules, such as `raid1` for a mirrored disk and `xfs` for that filesystem. There is `init` at the top, which the kernel runs, and `scripts`, which that runs in turn.

Two modules are not in the list, though: `virtio_blk`, the driver for this machine's disk, and `ext4`, its root's filesystem. On this kernel they are not modules at all:

```console runnable
$ grep -E '^CONFIG_(VIRTIO_BLK|EXT4_FS)=' /boot/config-$(uname -r)
CONFIG_VIRTIO_BLK=y
CONFIG_EXT4_FS=y
```

`=y` is built into the kernel, and `=m` would be a module, from the options file in `/boot` that the GRUB lesson listed. So this kernel can read its own disk without help. It still needs the initramfs, because of how GRUB names the root: `root=UUID=a9c87573-…` is the *filesystem's* UUID, and finding which device holds it takes a program, `blkid`, reading every disk. The kernel alone understands only a device name, `root=/dev/vda1`, or a partition's own UUID from the partition table, `root=PARTUUID=…`.

To read the files themselves, unpack one, with `unmkinitramfs`, which knows the format:

```console runnable
$ mkdir -p ~/boot/ramfs; cd ~/boot/ramfs; sudo unmkinitramfs /boot/initrd.img-$(uname -r) .

$ ls
bin  conf  etc  init  lib  lib64  run  sbin  scripts  usr  var

$ ls scripts
functions  init-bottom  init-premount  init-top  local  local-block  local-bottom  local-premount  local-top  nfs  panic
```

The file is two archives, one after the other, and plain `cpio`, which stops at the end of the first, shows what that one holds:

```console runnable
$ sudo cpio -t < /boot/initrd.img-$(uname -r) 2>/dev/null | grep -c '\.ko'
1106

$ sudo lsinitramfs /boot/initrd.img-$(uname -r) | grep -c '\.ko'
1106
```

Every module is in the first. Each one is a `.ko.zst`, compressed already, so compressing them again would gain nothing and cost time at every boot: they go in front, uncompressed, and everything else follows in a second archive compressed with `zstd`. The kernel unpacks them one after another into the same place, and so does `unmkinitramfs`, which is why `ls` showed a single tree. On a machine with the CPU microcode packages there is one more in front of both, which the kernel reads before anything else.

An initramfs is a **cpio** archive, usually compressed. That is the format from the last lesson, where `find | cpio -o -H newc | gzip` built a small one by hand. That is all it is.

## What /init does

`init` is a shell script of a few hundred lines. The main path through it is what any initramfs must do:

```console runnable
$ wc -l init; grep -nE '^(\. |for x in|maybe_break|run_scripts|load_modules|mountroot|exec run-init|mount -t)|^export ROOT=|^\s*ROOT=' init | cut -c1-76
391 init
17:mount -t sysfs -o nodev,noexec,nosuid sysfs /sys
18:mount -t proc -o nodev,noexec,nosuid proc /proc
21:for x in $(cat /proc/cmdline); do
40:mount -t devtmpfs -o nosuid,mode=0755 udev /dev
49:mount -t devpts -o noexec,nosuid,gid=5,mode=0600 devpts /dev/pts || true
53:. /conf/arch.conf
59:export ROOT=
93:. /conf/initramfs.conf
97:. /scripts/functions
101:for x in $(cat /proc/cmdline); do
107:		ROOT=${x#root=}
256:mount -t tmpfs -o "nodev,noexec,nosuid,size=${RUNSIZE:-10%},mode=0755" t
264:maybe_break top
267:run_scripts /scripts/init-top
269:maybe_break modules
272:load_modules
279:maybe_break premount
281:run_scripts /scripts/init-premount
284:maybe_break mount
288:. /scripts/local
289:. /scripts/nfs
290:. "/scripts/${BOOT}"
292:maybe_break mountroot
295:mountroot
321:maybe_break bottom
324:run_scripts /scripts/init-bottom
351:maybe_break init
389:exec run-init ${drop_caps} "${rootmnt}" "${init}" "$@" <"${rootmnt}/dev/
```

Read those lines in order, and they are the entire stage:

1. **Mount `/sys` and `/proc`**, lines 17 and 18. Nothing has yet, and every program after needs them. The loop at 21 reads only `quiet` from the command line, to know whether to print as it goes, and then `/dev` and `/dev/pts` are mounted.
2. **Read its own settings.** `/conf/initramfs.conf` is a copy of the file of that name that the next section edits, taken when this initramfs was built, and `/scripts/functions` defines everything the rest calls.
3. **Read `/proc/cmdline`**, the loop at 101. The `root=` word goes in `$ROOT`, at 107, and `init=`, `break=` and the rest are read in the same loop.
4. **`init-top`** scripts run after `/run` is mounted, and udev, which one of them starts, loads the drivers the hardware asks for.
5. **`load_modules`** loads what `/conf/modules` lists, the ones nothing asked for, as the next block shows.
6. **`mountroot`**, from `/scripts/local` for a root on a disk or `/scripts/nfs` for one over the network, waits for the device in `$ROOT`, checks it with `fsck` if needed, and mounts it read-only on `/root`.
7. **`init-bottom`** scripts clean up. udev stops here, and its `/dev` moves under `/root`.
8. **`run-init`** makes `/root` the new `/`, deletes everything in the old one to free the memory, and `exec`s the real init, keeping PID 1.

So the program the kernel started never exits. It turns into the next program, and systemd's PID is 1 for that reason. `maybe_break` between the steps is the subject of a section below. The list for `load_modules`:

```console runnable
$ xargs < conf/modules
linear multipath raid0 raid1 raid456 raid5 raid6 raid10 efivarfs
```

The RAID levels are there so that a root on a software array can be put together before it is mounted, and `efivarfs` is the filesystem the firmware's boot entries are read through, as the firmware lesson's `efibootmgr` did.

The folders under `scripts` are where packages hook in: `cryptroot` drops a script in `local-top` to ask for a passphrase, `lvm2` one in `local-block`, and the order those run in is set by their names and dependencies.

## Adding a module, rebuilding

The initramfs is generated. Its settings are in `/etc/initramfs-tools`:

```console runnable
$ ls /etc/initramfs-tools /etc/initramfs-tools/conf.d
/etc/initramfs-tools:
conf.d  hooks  initramfs.conf  modules  scripts  update-initramfs.conf

/etc/initramfs-tools/conf.d:

$ grep -vE '^#|^$' /etc/initramfs-tools/initramfs.conf
MODULES=most
BUSYBOX=auto
COMPRESS=zstd
DEVICE=
NFSROOT=auto
RUNSIZE=10%
FSTYPE=auto
```

`initramfs.conf` holds the settings, and a file in `conf.d`, empty here, would change one of them without editing it, as `/etc/default/grub.d` does for GRUB. `COMPRESS=zstd` is how the file is compressed. The setting that matters most is **`MODULES`**, which says which modules go in:

| Value | What goes in |
| --- | --- |
| `most` | Most disk, filesystem and network drivers, so it boots on other hardware too |
| `dep` | Only what this machine appears to need right now |
| `netboot` | What a network root needs |
| `list` | Only what `/etc/initramfs-tools/modules` names |

`most` is why `xfs` was in it already, on a machine with no XFS, and the RAID list in `/conf/modules` is why `raid1` was, whatever the value. `/etc/initramfs-tools/modules` is how you add to that list: one module name per line, copied in whichever value is set, and loaded by `load_modules` before the root is mounted. Say this machine's root will be reached over the network, through two network cards joined in a bond, as [[virtual-networks]] builds. The bonding driver must then be there before the root is. Is it now?

```console runnable
$ sudo lsinitramfs /boot/initrd.img-$(uname -r) | grep -c '/bonding.ko'
0

$ echo bonding | sudo tee -a /etc/initramfs-tools/modules
bonding

$ sudo update-initramfs -u -k $(uname -r) 2>&1 | tail -n 1
update-initramfs: Generating /boot/initrd.img-7.0.0-43-generic

$ sudo lsinitramfs /boot/initrd.img-$(uname -r) | grep '/bonding.ko'
usr/lib/modules/7.0.0-43-generic/kernel/drivers/net/bonding/bonding.ko.zst
```

It takes a while, in an emulated machine a minute or more, since it compresses every file. **`update-initramfs`** is the tool to use on Debian and Ubuntu, and kernel packages call it for you. The options:

| Option | What it does |
| --- | --- |
| `-u` | Updates an existing one |
| `-c` | Creates a new one, for a kernel that has none |
| `-d` | Deletes one |
| `-k VERSION` | For this kernel, or `all`; with no `-k`, the newest it finds |
| `-v` | Says every step |

Everything in the module's folder, `/etc/initramfs-tools/hooks`, runs while it is being built, which is how a program of yours gets copied in, and files in `/etc/initramfs-tools/scripts/*` run during the boot itself. A hook is a few lines, and the one rule is that it has to answer the `prereqs` question first:

```console
#!/bin/sh
# /etc/initramfs-tools/hooks/my-tool
PREREQ=""
prereqs() { echo "$PREREQ"; }
case $1 in prereqs) prereqs; exit 0 ;; esac
. /usr/share/initramfs-tools/hook-functions
copy_exec /usr/local/bin/my-tool /usr/bin
```

`copy_exec` copies the program with the libraries it links, which is why you should not use a plain `cp`.

**`mkinitramfs`** is the program below it. It writes where you tell it and touches nothing else, so it is how to build one to look at without replacing what the machine boots from:

```console runnable
$ sudo mkinitramfs -o ~/boot/try.img -v $(uname -r) > ~/boot/try.log 2>&1; ls -lh ~/boot/try.img | cut -d" " -f5-
62M Nov  9 23:21 /home/learner/boot/try.img

$ grep -E "cp .*/bonding\.ko|^Calling hook (mdadm|lvm2)$|^Building cpio" ~/boot/try.log | cut -d"'" -f1-2
dracut-install: cp '/lib/modules/7.0.0-43-generic/kernel/drivers/net/bonding/bonding.ko.zst
Calling hook mdadm
Calling hook lvm2
Building cpio /home/learner/boot/try.img initramfs

$ cut -d" " -f1-2 ~/boot/try.log | sort | uniq -c | sort -rn | head -n 6
   1107 dracut-install: cp
    367 dracut-install: mkdir
    186 dracut-install: Missing
     87 Adding binary
     39 Adding binary-link
     36 dracut-install: Failed

$ grep -m 1 "Missing firmware" ~/boot/try.log; grep -m 1 "Failed to find" ~/boot/try.log
dracut-install: Missing firmware kaweth/trigger_code_fix.bin for kernel module kaweth
dracut-install: Failed to find module 'analogix-anx6345'
```

`-v` says every step, nearly two thousand lines, so they went to a file to read. The first lines are what this lesson added and what it read about: `bonding` is copied in, the hooks of `mdadm` and `lvm2` run among the others, each a script in `/usr/share/initramfs-tools/hooks` that a package installed, and the archive is written where `-o` said, and nowhere else.

Counted by their first two words, the lines show who does the work. Every module is copied by **`dracut-install`**, a program from dracut, the other initramfs builder below, which `initramfs-tools` now calls to copy a module with the modules and firmware it needs: the two tools share that part. `Missing firmware` is a driver whose firmware file is not on this machine, as a cloud image leaves the firmware package out, and `Failed to find` is a name on the `most` list that this kernel does not have as a module, built in or for another kind of machine. Neither stops the build, and neither matters for a disk that boots here.

The `mdadm` hook is also where `/conf/modules` got its RAID lines and `efivarfs`, with the `force_load` that `/etc/initramfs-tools/modules` goes through as well.

## Stopping inside it

A word on the kernel's command line stops the script at any of those `maybe_break` points, and gives a shell there: `break=top`, `modules`, `premount`, `mount`, `mountroot`, `bottom` or `init`, the names on the `maybe_break` lines above. `break` alone is `premount`, and `mount` stops before the scripts that find the root are even read in, `mountroot` just after. This is the first thing to try when a machine will not reach its root: you are in BusyBox, in memory, with the disk's state in front of you.

`vm boot --append` boots with the words you give it, as typing them at GRUB's menu would:

```console runnable
$ exit
logout

$ vm shutdown

$ vm boot --no-wait --append 'root=LABEL=cloudimg-rootfs ro console=ttyS0 break=mount'

$ until vm log | grep -q '(initramfs)'; do sleep 2; done; vm log | tail -n 5; echo

BusyBox v1.37.0 (Ubuntu 1:1.37.0-7ubuntu1) built-in shell (ash)
Enter 'help' for a list of built-in commands.

(initramfs)
```

`vm console` attaches you to that prompt to type by hand. `vm type` sends one line, for use in a script, and you read the answer in the log:

```console runnable
$ vm type 'ls /dev/vda*; wc -l < /proc/modules'

$ vm type 'echo "ROOT is $ROOT"; ls /root | wc -l'

$ sleep 2; vm log | tail -n 7; echo
(initramfs) ls /dev/vda*; wc -l < /proc/modules
/dev/vda15  /dev/vda14  /dev/vda13  /dev/vda1   /dev/vda
20
(initramfs) echo "ROOT is $ROOT"; ls /root | wc -l
ROOT is LABEL=cloudimg-rootfs
0
(initramfs)
```

The disk and its partitions are there, and the modules udev loaded for the hardware are counted in `/proc/modules`, 20 of them by this point: BusyBox in an initramfs has no `lsmod`, and that file is what `lsmod` reads anyway. `ROOT` has been read from the command line, still as it was written: `LABEL=` becomes a device only inside `mountroot`, which this shell stopped just before, so `/root` is still an empty folder. Leaving the shell resumes the boot:

```console runnable
$ vm type exit

$ until vm log | tail -n 1 | grep -q 'login:'; do sleep 2; done; vm log | tail -n 1; echo
vm login:
```

## When it cannot find the root

Boot with a `root=` that is wrong, and the failure is the initramfs's, and it says so:

```console runnable
$ vm shutdown

$ vm boot --no-wait --append 'root=LABEL=no-such-disk ro console=ttyS0 rootdelay=3'

$ until vm log | grep -q '(initramfs)'; do sleep 2; done; vm log | tail -n 14 | grep -vE '^$' | cut -c1-72
mdadm: No arrays found in config file or automatically
mdadm: No arrays found in config file or automatically
done.
Gave up waiting for root file system device.  Common problems:
 - Boot args (cat /proc/cmdline)
   - Check rootdelay= (did the system wait long enough?)
 - Missing modules (cat /proc/modules; ls /dev)
ALERT!  LABEL=no-such-disk does not exist.  Dropping to a shell!
BusyBox v1.37.0 (Ubuntu 1:1.37.0-7ubuntu1) built-in shell (ash)
Enter 'help' for a list of built-in commands.
(initramfs)
```

The `mdadm` lines come first: that package's `local-block` script runs each time the wait goes round, to put together an array that might hold the root, and finds none, which has nothing to do with the failure. The message after them is the whole diagnosis. Either the word on the command line is wrong, or the driver for the disk is not in the initramfs, in which case `ls /dev` shows no disk at all. The kernel itself has a different failure if there is no initramfs at all and it has no driver for the disk, and it cannot give you a shell:

```console
Kernel panic - not syncing: VFS: Unable to mount root fs on unknown-block(0,0)
```

`unknown-block(0,0)` means the kernel never found that disk at all. Seeing it on a machine that used to boot usually means a new kernel with no initramfs built for it, and `update-initramfs -c -k VERSION` from a rescue boot fixes that.

```console runnable
$ vm stop
```

## initrd and initramfs

The two words are used for one idea, and the files on Ubuntu are still called `initrd.img-…`, but they name two mechanisms:

| | `initrd` (old) | initramfs |
| --- | --- | --- |
| Format | A filesystem image, ext2 usually, in a RAM *block device* | A cpio archive, unpacked into a tmpfs |
| Needs | The driver for that filesystem built into the kernel | Nothing: the kernel always has cpio |
| Runs | `/linuxrc` | `/init` |
| Handover | `pivot_root`, then the old root can be unmounted | `switch_root` or `run-init`: delete everything, `exec` |

Linux kept the name. Every current distribution uses the cpio form.

## On other distributions

The idea is the same everywhere, and the tools are not:

- **`dracut`** builds the initramfs on the Red Hat family, SUSE, and more and more others. The files are `/boot/initramfs-VERSION.img`. It has modules of its own in `/usr/lib/dracut/modules.d`, and works in a very different way: its image runs systemd itself, not a shell script.

  ```console
  $ sudo dracut --force                         # rebuilds the one for the running kernel
  $ sudo dracut --force --add-drivers raid1 /boot/initramfs-$(uname -r).img $(uname -r)
  $ lsinitrd /boot/initramfs-$(uname -r).img | head
  ```

  Its settings are in `/etc/dracut.conf` and `/etc/dracut.conf.d/`. The stop word is `rd.break`, not `break`.

- **`mkinitrd`** is the old name for this job, from when it made an `initrd`. On old Red Hat systems and SUSE it built the file: `mkinitrd /boot/initrd-VERSION.img VERSION`, with a `--with=MODULE` option to add one. On current Red Hat systems it survives as a small wrapper around `dracut`, for scripts that still call it. SUSE's is the same.

- **`mkinitcpio`** does this job on Arch Linux.

```quiz
id: ir-why
question: "Which kernel can boot without an initramfs?"
options:
  - text: "One with the disk and filesystem drivers built in, whose root is a plain partition named on the command line"
    correct: true
  - "Any kernel, as long as GRUB is installed"
  - "One whose root is on an encrypted LVM volume"
  - "One with all its drivers as modules"
explain: "Without an initramfs, nothing can load a module or run a program. So it needs everything built in, and no step that takes a program, such as unlocking a disk or activating LVM."
```

```quiz
id: ir-regen
question: "You add `bonding` to `/etc/initramfs-tools/modules`, and reboot. `lsinitramfs` still has no bonding. What is missing?"
options:
  - text: "`update-initramfs -u`: that file is read only when an initramfs is built"
    correct: true
  - "`grub-mkconfig`: the initramfs is listed in the menu"
  - "`depmod`: the module is unknown"
  - "`modprobe bonding`: it has to be loaded first"
explain: "The boot reads what is in the file in /boot. Editing the settings changes nothing until it is rebuilt. The menu names the file, so it needs no change."
```

```quiz
id: ir-pid
question: "If the initramfs's `/init` is the first program, why does systemd end up with PID 1?"
options:
  - "The kernel restarts PID numbering after the switch"
  - "systemd asks the kernel to hand it PID 1"
  - text: "`/init` ends by `exec`ing it: exec keeps the process and its PID, and only replaces the program"
    correct: true
  - "/init was really PID 2"
explain: "run-init is exec'd, it deletes the old root, and it execs the real init. The process is the same one the whole way, and only the program it runs changes."
```

```quiz
id: ir-panic
question: "A machine's new kernel stops at `VFS: Unable to mount root fs on unknown-block(0,0)`, and the old one boots fine. What is the likely cause?"
options:
  - "The filesystem is damaged"
  - text: "The new kernel has no initramfs, so it has no disk driver, and never saw the disk"
    correct: true
  - "root= has a typo"
  - "fstab is wrong"
explain: "A typo in root= with an initramfs gives a shell at (initramfs). A panic with unknown-block(0,0) means the kernel alone could not find anything. The old kernel working rules out the disk and the command line."
```

## The commands

| Command | What it does |
| --- | --- |
| `lsinitramfs FILE` | Lists the files in an initramfs |
| `unmkinitramfs FILE DIR` | Unpacks one into a folder |
| `update-initramfs -u -k VERSION` | Rebuilds it in `/boot` for that kernel |
| `update-initramfs -c -k VERSION` | Creates one for a kernel that has none |
| `update-initramfs -d -k VERSION` | Deletes one |
| `mkinitramfs -o FILE VERSION` | Builds one to a file of your choice |
| `dracut --force` | Rebuilds it on Red Hat and SUSE family systems |
| `lsinitrd FILE` | Lists one built by dracut |
| `mkinitrd` | The old name for the job, now a wrapper for dracut |
| `vm boot --append WORDS` | Boots the machine's kernel with these words |
| `vm type TEXT` | Types a line at its serial console |

```mistakes
- **Changing a setting and not rebuilding.** Nothing under `/etc/initramfs-tools` matters until `update-initramfs -u` has run.
- **Rebuilding for the wrong kernel.** With no `-k`, it acts on the newest in `/boot`, which may not be the one running. Name it with `-k $(uname -r)` or `-k all`.
- **Rebuilding on a full `/boot`.** It can leave a cut-off file behind, and that kernel will not boot. Check `df /boot`, and keep the old file.
- **A plain `cp` in a hook.** A program without its libraries fails at boot, when you least want it to. `copy_exec` brings them.
- **Using `break=` under dracut.** Its word is `rd.break`. Each tool has its own.
- **Expecting `cat` to read one.** It is a compressed cpio, and sometimes several joined. Use `lsinitramfs` and `unmkinitramfs`.
```

## Practice

Each task's setup stops the virtual machine first, so the first check boots it again. A rebuild takes a minute or more here, as it would not on a real machine.

```task
id: ir-module
title: Put a module in, for the boot
goal: |
  This machine's early boot is going to need a RAM disk, which the module `brd` provides, and the initramfs does not have it.

  In the virtual machine, make the running kernel's initramfs in `/boot` contain the module `brd`, added the way that lasts through later rebuilds.
setup: |
  vm stop
hints:
  - 'One module name per line in `/etc/initramfs-tools/modules`.'
  - '`update-initramfs -u -k "$(uname -r)"`, and then `lsinitramfs` to see it.'
checks:
  - name: the settings name the module
    run: |
      vm run 'grep -cx brd /etc/initramfs-tools/modules'
    expect: "1"
    timeout: 300
  - name: the initramfs in /boot holds it
    run: |
      vm run 'lsinitramfs /boot/initrd.img-$(uname -r) | grep -c "/brd.ko"'
    expect: "1"
    timeout: 120
solution: |
  vm run 'echo brd >> /etc/initramfs-tools/modules'
  vm run 'update-initramfs -u -k "$(uname -r)" 2> /dev/null'
```

```task
id: ir-hook
title: One more program in the initramfs
goal: |
  In the virtual machine, make a hook that copies the program `/usr/bin/xxd` into the initramfs as `/usr/bin/xxd`, and build the result to the file `/root/with-xxd.img` with `mkinitramfs`, leaving the initramfs in `/boot` as it was.

  The hook is `/etc/initramfs-tools/hooks/xxd`, and has to be executable.
setup: |
  vm stop
  vm run 'sha256sum /boot/initrd.img-$(uname -r) > /root/before.sum'
hints:
  - 'A hook begins with the `PREREQ`, `prereqs` and `case` lines from the lesson, then sources `/usr/share/initramfs-tools/hook-functions`.'
  - 'The last line is `copy_exec /usr/bin/xxd /usr/bin`. Then `mkinitramfs -o /root/with-xxd.img "$(uname -r)"`.'
checks:
  - name: the hook is executable
    run: |
      vm run 'test -x /etc/initramfs-tools/hooks/xxd && echo yes'
    expect: "yes"
    timeout: 300
  - name: the new file holds the program
    run: |
      vm run 'lsinitramfs /root/with-xxd.img | grep -cx "usr/bin/xxd"'
    expect: "1"
    timeout: 120
  - name: the initramfs in /boot did not change
    run: |
      vm run 'sha256sum -c --quiet /root/before.sum && echo same'
    expect: same
solution: |
  vm run 'printf "%s\n" "#!/bin/sh" "PREREQ=\"\"" "prereqs() { echo \"\$PREREQ\"; }" "case \$1 in prereqs) prereqs; exit 0 ;; esac" ". /usr/share/initramfs-tools/hook-functions" "copy_exec /usr/bin/xxd /usr/bin" > /etc/initramfs-tools/hooks/xxd; chmod 755 /etc/initramfs-tools/hooks/xxd'
  vm run 'mkinitramfs -o /root/with-xxd.img "$(uname -r)" 2> /dev/null'
```

```task
id: ir-break
title: Read the root from inside
goal: |
  Boot the machine so that it stops in the initramfs shell just before it mounts the root, and in that shell write the value of `$ROOT` onto the disk, or rather read it: type `echo "ROOT is $ROOT"` at the prompt, so that it appears in the console log, and let it continue the boot.

  From the node, `vm boot --no-wait --append 'WORDS'` boots with those words, `vm type TEXT` types a line at the prompt, and `vm log` shows what it answered. You need `root=LABEL=cloudimg-rootfs ro console=ttyS0` and a word to stop at the mount step.
setup: |
  vm stop
hints:
  - 'The word is `break=mount`. `vm boot` does nothing to a machine that is already running, so `vm stop` it first.'
  - 'Wait for the prompt with `until vm log | grep -q "(initramfs)"; do sleep 2; done`, before you type. Type `exit` to go on.'
checks:
  - name: the log shows the shell answering with the root it was given
    run: |
      vm log | grep -c "^ROOT is LABEL=cloudimg-rootfs"
    expect: "1"
  - name: it stopped because of the break word
    run: |
      vm log | grep -c "Command line:.*break=mount"
    expect: "1"
  - name: and the boot went on to a system that answers
    run: |
      vm log | grep -q "^ROOT is" && vm run 'systemctl is-system-running --wait > /dev/null; test -d /run/systemd/system && echo up'
    expect: up
    timeout: 300
solution: |
  vm stop
  vm boot --no-wait --append 'root=LABEL=cloudimg-rootfs ro console=ttyS0 break=mount'
  until vm log | grep -q "(initramfs)"; do sleep 2; done
  sleep 1
  vm type 'echo "ROOT is $ROOT"'
  sleep 1
  vm type exit
```
