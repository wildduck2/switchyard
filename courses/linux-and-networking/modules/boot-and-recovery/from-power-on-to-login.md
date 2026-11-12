---
id: from-power-on-to-login
title: "From power-on to login"
summary: "What happens between pressing the power button and a login prompt: firmware, bootloader, kernel, initramfs and init, each read from a real boot log, what each one hands to the next, and how to find what slowed a boot with systemd-analyze."
minutes: 40
objectives:
  - Name the five stages of a boot, and say what each one hands to the next
  - Read a boot on the serial console with `vm log`, and afterwards with `dmesg` and `journalctl -b`
  - Find the kernel's command line in `/proc/cmdline`, and say who wrote it
  - Say what the `init` process is and why its PID is 1
  - Find what slowed a boot with `systemd-analyze`, `blame` and `critical-chain`
sources:
  - title: "boot(7)"
    url: https://man7.org/linux/man-pages/man7/boot.7.html
  - title: "systemd-analyze(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-analyze.1.html
  - title: "Using the initial RAM disk (initrd), the kernel's documentation"
    url: https://docs.kernel.org/admin-guide/initrd.html
  - title: "journalctl(1)"
    url: https://man7.org/linux/man-pages/man1/journalctl.1.html
resources:
  - title: "bootup(7): the units a systemd boot passes through, drawn"
    url: https://man7.org/linux/man-pages/man7/bootup.7.html
    kind: reference
    note: "The chart of targets in this page is the one to keep open when reading a slow boot."
---

## A machine with its own kernel

Everything so far in this course ran on a kernel shared with other containers, so nothing could boot. A lesson's lab machine starts its own systemd, but not its own kernel. To watch a boot you need a machine that powers on, and from here on some lessons have one: a virtual machine, run by QEMU inside your node. The `vm` command works the way `lab` does:

```console runnable
$ vm boot

$ vm run 'uname -sr; systemd-detect-virt'
Linux 7.0.0-43-generic
qemu
```

- `vm boot` powers it on and returns once it answers on SSH. It takes a minute or two, because this PC is emulated instruction by instruction: there is no hardware acceleration in a container. That is also why it looks the same on every host. It is an x86_64 PC even when your own machine is an Arm Mac.
- `vm run COMMAND` runs a command in it as root and prints the result. The kernel it prints is the machine's own, not the node's.
- `systemd-detect-virt` says what the machine is running in, and `qemu` is the emulator.

`vm` alone opens a shell in it as `learner`. `vm stop` pulls the plug and throws away everything that changed, so nothing you do in it can hurt the next lesson, and that includes breaking it so badly that it no longer boots, which is what the last lesson of this module does.

## Five stages

Every Linux machine gets from power to login through the same five stages. Each one's job is to find the next one, load it into memory, and hand over control.

```figure boot-chain
A left-to-right chain of five boxes. Firmware, BIOS or UEFI, tests the hardware and finds a bootloader on a disk. The bootloader, GRUB, loads the kernel and the initramfs into memory and gives the kernel its command line. The kernel starts, finds the hardware, and runs /init from the initramfs. The initramfs loads the modules the disk needs, mounts the real root filesystem and switches to it. systemd, as PID 1, starts the services and getty, which prints the login prompt. Under each box is where you read about it afterwards: only the screen for the firmware and GRUB, dmesg for the kernel and the initramfs, journalctl for systemd.
```

The thing to hold on to is that each stage knows less than you would expect. The firmware knows nothing about Linux. The bootloader understands filesystems but not your hardware. The kernel has drivers, but it cannot load one that is a file on the disk it is trying to reach, and it cannot find a filesystem by its UUID. Both are jobs for the initramfs. Each stage does just enough to reach the next.

## Reading a boot as it happened

The firmware and the bootloader run before anything is logging. The only record of them is what they print on the screen. This machine has a screen, which nobody is looking at, and a serial port, which QEMU writes to a file. `vm log` prints that file: everything the serial console has said since power-on. It is long, so look at the start:

```console runnable
$ vm log | head -n 2
[    0.000000] Linux version 7.0.0-43-generic (buildd@lcy02-amd64-080) (x86_64-linux-gnu-gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, GNU ld (GNU Binutils for Ubuntu) 2.46) #43-Ubuntu SMP PREEMPT_DYNAMIC Fri Oct 23 13:25:25 UTC 2026 (Ubuntu 7.0.0-43.43-generic 7.0.14)
[    0.000000] Command line: BOOT_IMAGE=/vmlinuz-7.0.0-43-generic root=UUID=a9c87573-c170-44a0-8c14-09fcc03a56a9 ro console=tty1 console=ttyS0 crashkernel=2G-4G:320M,4G-32G:512M,32G-64G:1024M,64G-128G:2048M,128G-:4096M
```

The first line is already the kernel's. The firmware and GRUB both ran before it, and both printed, but only on the screen: nothing told them about the serial port. The kernel was told, by `console=ttyS0` in the second line, so from its first message on, everything it says is in the log. On a real server you ask for the same with a setting in the firmware, often called *console redirection*, and with `GRUB_TERMINAL=serial` in GRUB's settings, so that a machine you cannot see can still be watched from power-on.

What ran before that first line, unseen:

- **SeaBIOS** is the firmware of this machine: an open-source **BIOS**. A real PC's BIOS lives in a flash chip on the motherboard. It runs first, because the CPU starts executing at a fixed address that the chip is wired to. It tests the hardware (the *power-on self test*, or POST), then goes through its list of devices to boot from.
- From the first disk on the list, it reads the first sector into memory and jumps to it. It knows nothing about partitions or files, only that sector, and the code in that sector is the start of GRUB.

A BIOS finds its bootloader by reading the first sector, and a UEFI firmware reads a file from a special partition instead, which is the next lesson. Either way, the result is the same: a **bootloader** is running, and it loads the kernel.

The number in brackets is seconds since the kernel started: the kernel keeps its own clock from the moment it runs, which is why the first line reads `0.000000` however long the firmware took. The second line is what GRUB handed it.

## What the bootloader hands over

GRUB does three things. It loads the kernel file into memory. It loads the initramfs file beside it. And it passes one line of text, the **kernel command line**. The kernel keeps that line for as long as it runs:

```console runnable
$ vm run 'cat /proc/cmdline'
BOOT_IMAGE=/vmlinuz-7.0.0-43-generic root=UUID=a9c87573-c170-44a0-8c14-09fcc03a56a9 ro console=tty1 console=ttyS0 crashkernel=2G-4G:320M,4G-32G:512M,32G-64G:1024M,64G-128G:2048M,128G-:4096M

$ vm run 'ls -l /boot | grep -E "vmlinuz|initrd"'
lrwxrwxrwx 1 root root       27 Nov  9 19:56 initrd.img -> initrd.img-7.0.0-43-generic
-rw-r--r-- 1 root root 64397043 Nov  9 20:02 initrd.img-7.0.0-38-generic
-rw-r--r-- 1 root root 64457237 Nov  9 20:07 initrd.img-7.0.0-43-generic
lrwxrwxrwx 1 root root       27 Oct 16 16:30 initrd.img.old -> initrd.img-7.0.0-38-generic
lrwxrwxrwx 1 root root       24 Nov  9 19:56 vmlinuz -> vmlinuz-7.0.0-43-generic
-rw------- 1 root root 17320328 Sep  4 07:54 vmlinuz-7.0.0-38-generic
-rw------- 1 root root 17349000 Oct 23 12:03 vmlinuz-7.0.0-43-generic
lrwxrwxrwx 1 root root       24 Oct 16 16:30 vmlinuz.old -> vmlinuz-7.0.0-38-generic
```

Field by field, the line says:

| Word | What reads it | What it means |
| --- | --- | --- |
| `BOOT_IMAGE=/vmlinuz-…` | GRUB adds it, and nothing needs it | Which kernel file GRUB loaded |
| `root=UUID=a9c8…` | The initramfs | Where the real root filesystem is: the one whose UUID is this |
| `ro` | The initramfs and the kernel | Mount root read-only at first, so `fsck` can check it |
| `console=tty1 console=ttyS0` | The kernel | Print messages on the screen and on the first serial port |
| `crashkernel=2G-4G:320M,…` | The kernel | Memory to set aside for a second kernel that takes over after a crash: 320 MiB on a machine with 2 to 4 GiB, and so on. This one has 1 GiB, under the first range, so nothing is set aside. A later lesson uses it |

`vmlinuz` is the compressed kernel and `initrd.img` the initramfs: ordinary files in `/boot`, which is why a bootloader has to understand filesystems. There are two of each. The image came with `7.0.0-38`, and the update when this machine was prepared for the course installed `7.0.0-43`. Old kernels are kept, so that a bad new one leaves something to boot. `vmlinuz` and `initrd.img` are links to the newest, and the `.old` links to the one before, for bootloaders that load a fixed file name. GRUB lists every version it finds instead, and the kernel lesson returns to the names.

## The kernel

From the first line of the log, the kernel is on its own. It has one job at this stage: work out what hardware there is, and start one process. It records everything in a ring buffer in memory, which `dmesg` prints. Since nothing has been written to disk yet at this point, this buffer is the only place these lines exist, until the system's logger reads them later:

```console runnable
$ vm run 'dmesg | grep -E "DMI: QEMU|CPU0: |Memory: |unpack|Freeing initrd|Run /init|virtio_blk.*vda|EXT4-fs \(vda1\): mounted"'
[    0.000000] DMI: QEMU Standard PC (Q35 + ICH9, 2009), BIOS 1.17.0-debian-1.17.0-1ubuntu1 04/01/2014
[    0.631240] smpboot: CPU0: AMD QEMU TCG CPU version 2.5+ (family: 0x6, model: 0x6, stepping: 0x3)
[    0.802959] Memory: 333856K/1048040K available (23912K kernel code, 4961K rwdata, 16720K rodata, 5316K init, 5824K bss, 708084K reserved, 0K cma-reserved)
[    1.784283] Trying to unpack rootfs image as initramfs...
[    2.252592] virtio_blk virtio0: [vda] 33554432 512-byte logical blocks (17.2 GB/16.0 GiB)
[    5.466440] Freeing initrd memory: 62948K
[    6.706608] Run /init as init process
[   16.664849] EXT4-fs (vda1): mounted filesystem a9c87573-c170-44a0-8c14-09fcc03a56a9 ro with ordered data mode. Quota mode: none.
```

Read from the top, that is the whole story of the kernel's part:

- `DMI:` is what the firmware says this machine is. Under a real PC this names your motherboard, and here it names QEMU, and the SeaBIOS version.
- `CPU0:` shows the emulated processor. `QEMU TCG` means no real CPU's features are behind it.
- `Memory:` has the RAM it found as its second number, `1048040K`: the 1 GiB this machine was given.
- `Trying to unpack rootfs image as initramfs...` is the kernel unpacking the file GRUB loaded into a filesystem in memory.
- `virtio_blk` finding `vda` is the disk's driver, at 2.5 seconds. The kernel found the disk by itself.
- `Freeing initrd memory` means the compressed copy is done with.
- `Run /init as init process` is the moment it stops being only the kernel. It starts one user-space program, the `/init` it just unpacked, and that program is PID 1 from then on.
- `EXT4-fs (vda1): mounted` came ten seconds *after* `/init` started. The kernel had the disk, and still did not mount the root itself. That is the point of the next stage.

## The initramfs

```console runnable
$ vm run 'grep -E "^CONFIG_(VIRTIO_BLK|EXT4_FS)=" /boot/config-$(uname -r); ls /usr/share/initramfs-tools > /dev/null && echo "initramfs-tools"'
CONFIG_VIRTIO_BLK=y
CONFIG_EXT4_FS=y
initramfs-tools
```

The kernel needs to mount the root filesystem. `=y` in its build configuration means built in: on this machine the driver for the disk (`virtio_blk`) and the one for the filesystem (`ext4`) are part of the kernel itself. Many kernels have them only as modules, `=m`, and modules are files, on the disk the kernel cannot yet read.

Even with both built in, there is the `root=` word to understand. The kernel can find a partition by its name, such as `/dev/vda1`, or by its number in the partition table, but not a filesystem by the UUID inside it. That means opening every disk and reading its superblock, which is a program's job.

So GRUB gave it a small filesystem as well. The kernel unpacks that **initramfs** into memory and runs `/init` from it, which here is a shell script from `initramfs-tools`, Debian's and Ubuntu's builder. The script loads whatever modules this machine's disk needs, waits for the device from the `root=` word to appear (here, a filesystem with that UUID), and mounts it, at 17 seconds above. Then it switches to it: it makes the real filesystem `/`, frees the memory, and replaces itself with the real init, which keeps PID 1. The same small filesystem is where a root on LVM, RAID or an encrypted disk gets put together before it can be mounted. A lesson of its own opens this file up later in this module.

## init: PID 1

The first process in the real system starts everything else. Find it:

```console runnable
$ vm run 'ps -p 1 -o pid,ppid,comm,args'
    PID    PPID COMMAND         COMMAND
      1       0 systemd         /sbin/init

$ vm run 'ls -l /sbin/init'
lrwxrwxrwx 1 root root 22 Jul 27 20:44 /sbin/init -> ../lib/systemd/systemd
```

Its parent is 0, because the kernel started it and no process did. The kernel looks for a program called `init` and runs the first it finds: `/sbin/init`, `/etc/init`, `/bin/init`, `/bin/sh`. On this machine that is a symbolic link to systemd, and on an older system, or a small one such as Alpine, it is another program, SysV init or BusyBox's. That is why the program is called **init** in every book whichever one a machine runs: it is the job's name. If it ever exits, the kernel panics, because every other process has lost the thing that stood behind them.

systemd then works out which units to start and in what order, by aiming for one *default target*:

```console runnable
$ vm run 'systemctl get-default'
graphical.target

$ vm run 'systemctl list-dependencies --no-pager --plain multi-user.target | grep -E "ssh|getty|cron|systemd-logind"'
  cron.service
  systemd-logind.service
  ssh.socket
  sshd-unix-local.socket
  systemd-logind-varlink.socket
  getty.target
  getty-static.service
  getty@tty1.service
  serial-getty@ttyS0.service
```

The default target is the destination, and its dependencies are what has to happen on the way. The lesson on targets returns to these. Two things in the list are worth a look now. SSH is there as `ssh.socket`, not as a service: systemd itself listens on port 22, and starts the SSH server only when the first connection comes in, which is a faster boot for something most boots never use. And for the login prompt, the one to look at is `getty.target`, with a getty under it for each terminal.

## getty and login

A *getty* is the program that puts a login prompt on a terminal. It opens the terminal, prints `/etc/issue` and `login:`, reads one line, and turns into `login`, which asks for a password and turns into your shell.

```console runnable
$ vm run 'systemctl list-units --no-pager --plain --no-legend "*getty*.service"'
getty@tty1.service         loaded active running Getty on tty1
serial-getty@ttyS0.service loaded active running Serial Getty on ttyS0

$ vm run 'ps -C agetty -o pid,tty,args'
    PID TT       COMMAND
    902 ttyS0    /usr/sbin/agetty --noreset --noclear --issue-file=/etc/issue:/etc/issue.d:/run/issue.d:/usr/lib/issue.d --keep-baud 115200,57600,38400,9600 - vt220
    907 tty1     /usr/sbin/agetty --noreset --noclear --issue-file=/etc/issue:/etc/issue.d:/run/issue.d:/usr/lib/issue.d - linux
```

`agetty` is the Linux program, and `getty` is the old name for the same job. There is one on the first screen, `tty1`, and one on the serial port, `ttyS0`, whose `--keep-baud` list is the line speeds it tries. `--issue-file` names what it prints above the prompt: `/etc/issue`, then any files in those folders. The serial one's words are in the log:

```console runnable
$ vm log | grep -o -E "Ubuntu [0-9.]+ LTS vm ttyS0|vm login:"
Ubuntu 26.04.1 LTS vm ttyS0
vm login:
```

The first line is `/etc/issue`, with the system's name, the machine's name and the terminal filled in, and the second is the prompt. That is the end of the chain. Power on to `login:`, and every step from the kernel on recorded somewhere.

## Reading a boot afterwards

`vm log` only exists because this machine's console is a file. On a real machine you read a boot later from two other places. `dmesg` is the kernel's ring buffer, as above: fixed in size, so a long-running machine loses its oldest lines. Add `-T` for clock times instead of seconds since boot:

```console runnable
$ vm run 'dmesg -T | head -n 1 | cut -c1-70'
[Mon Nov  9 21:45:54 2026] Linux version 7.0.0-43-generic (buildd@lcy0

$ vm run 'who -b; uptime -s'
         system boot  2026-11-09 21:46
2026-11-09 21:45:54
```

The journal keeps the same kernel lines and everything from systemd and the services after them, on disk, across boots:

```console runnable
$ vm run 'journalctl --list-boots --no-pager'
IDX BOOT ID                          FIRST ENTRY                 LAST ENTRY
 -1 e0253fb01fa346c7810323f4acf60fcc Mon 2026-11-09 19:40:46 UTC Mon 2026-11-09 20:11:42 UTC
  0 c3d2398138534590b3ac0d1aafc312d1 Mon 2026-11-09 21:46:22 UTC Mon 2026-11-09 21:48:14 UTC

$ vm run 'journalctl -b --no-pager -o short-monotonic | grep -E "kernel: (Linux version|Run /init)|systemd\[1\]: Reached target (basic|multi-user)" | cut -c1-74'
[   27.433423] vm kernel: Linux version 7.0.0-43-generic (buildd@lcy02-amd
[   30.580142] vm kernel: Run /init as init process
[   51.072070] vm systemd[1]: Reached target basic.target - Basic System.
[   69.505924] vm systemd[1]: Reached target multi-user.target - Multi-Use
```

There are two boots. `-1` is this machine's first, when its image was prepared for the course, and `0` is this one: every `vm boot` starts again from the disk as it was after that first boot.

`-b` means this boot, and `-b -1` would be the one before it. `-o short-monotonic` prints seconds since the kernel started, and the two `systemd[1]` lines are when PID 1 reached each target. Compare the kernel's two lines with `dmesg` above, though: there they were at `0.000000` and about `6.7`. The journal stamps an entry with the time it *received* it, and the journal's own service, `systemd-journald`, starts only after systemd does, outside the initramfs. It then reads the kernel's whole buffer at once. So for the kernel's own timing, `dmesg` is the clock to read, and the journal is for everything after. The numbers are large because this machine is emulated. A real one does all of it in seconds.

A problem from the last boot, before a crash, is exactly what `journalctl -b -1` is for, as long as the journal is kept on disk. The lesson on the journal showed how.

## What slowed it down

systemd measures its own boot. `systemd-analyze` prints the totals:

```console runnable
$ vm run 'systemd-analyze'
Startup finished in 17.770s (kernel) + 51.744s (userspace) = 1min 9.514s
graphical.target reached after 51.738s in userspace.
```

- `kernel`: from the kernel starting to systemd starting. Here that includes the initramfs, from `/init` at 6.7 seconds to the root mounted at 16.7. Ubuntu's initramfs is a shell script, and systemd cannot see into it. A distribution whose initramfs runs systemd too, as Fedora's and Red Hat's do, gets a third term, `initrd`, between the two.
- `userspace`: systemd's work, up to its default target.
- The firmware and GRUB are not in it, since nothing measured them. A bootloader that records its times for systemd, such as `systemd-boot`, adds `firmware` and `loader` terms in front.

`blame` lists the units by how long each took to start, slowest first:

```console runnable
$ vm run 'systemd-analyze blame --no-pager | head -n 6'
15.191s dev-vda1.device
14.532s networkd-dispatcher.service
10.400s apparmor.service
 9.205s systemd-udev-trigger.service
 9.139s rsyslog.service
 8.466s udisks2.service
```

The top line is not a program: `dev-vda1.device` is a *device unit*, and its time is how long systemd waited for udev to report the root's partition as ready. The rest are services.

`blame` is the first place to look, and also a trap: units start in parallel, so a unit can take many seconds without delaying anything, while a shorter one holds up everything behind it. `critical-chain` prints the sequence that really set the finishing time, each unit waiting on the one below:

```console runnable
$ vm run 'systemd-analyze critical-chain --no-pager | head -n 8'
The time when unit became active or started is printed after the "@" character.
The time the unit took to start is printed after the "+" character.

graphical.target @51.738s
└─multi-user.target @51.735s
  └─apport.service @45.676s +6.048s
    └─remote-fs.target @45.644s
      └─remote-fs-pre.target @45.639s
```

Read upwards. `+6.048s` is how long `apport.service`, Ubuntu's crash reporter, itself took, and `@45.676s` when it started. The two targets under it took no time of their own: a target is only a point to wait for. And `networkd-dispatcher.service`, the slowest service in `blame`, is not on the chain at all: the boot did not wait for it. To speed the boot up, you have to shorten something on this chain.

```console runnable
$ vm run 'systemd-analyze plot > /home/learner/boot.svg; ls -l /home/learner/boot.svg | cut -d" " -f5-'
220709 Nov  9 21:49 /home/learner/boot.svg
```

`plot` draws the whole boot as an SVG, one bar a unit, which is the clearest picture when the chain alone does not explain it.

```quiz
id: pl-root
question: "The kernel has the driver for ext4 only as a module, and the module is a file on the ext4 root. How does the kernel get the module?"
options:
  - "It reads the module from the disk with a built-in simple reader"
  - text: "From the initramfs, a small filesystem in memory that the bootloader loaded beside the kernel"
    correct: true
  - "The firmware passes it to the kernel"
  - "systemd loads it once it starts"
explain: "That is what the initramfs is for. GRUB loads it with the kernel. Its /init loads the modules the disk needs, mounts the real root and switches to it. systemd only starts after that."
```

```quiz
id: pl-uptime
question: "`dmesg` shows `[ 0.000000] Linux version ...`, though the machine took 20 seconds in its firmware and menu. Why is the first number zero?"
options:
  - "The firmware resets the machine's clock"
  - text: "The kernel's timestamps count from when the kernel started, so nothing before it is on that clock"
    correct: true
  - "dmesg rounds small numbers down"
  - "It is a clock time, and it is midnight"
explain: "The stamps are seconds since the kernel's own start. Firmware and bootloader time is invisible on that clock, and on a BIOS machine systemd-analyze does not count it either."
```

```quiz
id: pl-blame
question: "`systemd-analyze blame` lists `networkd-dispatcher.service` at 14.5 seconds. Will the boot be 14.5 seconds shorter without it?"
options:
  - "Yes, its time is simply added to the total"
  - text: "Not necessarily: units run in parallel, so only time on the critical chain sets the finish"
    correct: true
  - "No, because blame measures only CPU time"
  - "Yes, unless it has a timer"
explain: "A slow unit that nothing waits for delays nothing. `systemd-analyze critical-chain` shows what the finishing time was waiting on."
```

```quiz
id: pl-init
question: "On this machine, `ps -p 1` shows `systemd` and `ls -l /sbin/init` a link to it. What makes it PID 1?"
options:
  - "systemd asks the kernel for that number"
  - "The bootloader starts it"
  - text: "The kernel runs one user-space program, called init, as its first process, and the first process has PID 1"
    correct: true
  - "getty starts it after the first login"
explain: "After the initramfs hands over, the process with PID 1 becomes the real init. The word init names the job. The program behind it here is systemd."
```

## The commands

| Command | What it does |
| --- | --- |
| `vm boot` | Powers the virtual machine on, and waits until it answers SSH |
| `vm run COMMAND` | Runs a command in it as root |
| `vm` | Opens a shell in it as `learner` |
| `vm log` | Prints what its serial console has said since power-on |
| `vm reboot` | Reboots it and waits until it is back |
| `vm stop` | Pulls the plug, and discards every change |
| `cat /proc/cmdline` | The kernel's command line, as the bootloader passed it |
| `dmesg`, `dmesg -T` | The kernel's ring buffer, in seconds since boot or clock times |
| `journalctl -b`, `-b -1` | This boot's journal, or the last one's |
| `journalctl --list-boots` | The boots the journal remembers |
| `who -b`, `uptime -s` | When this boot began |
| `systemctl get-default` | The target a boot aims for |
| `systemd-analyze` | The time of each stage of the last boot |
| `systemd-analyze blame` | Units by how long each took to start |
| `systemd-analyze critical-chain` | The chain of units that set the finishing time |
| `systemd-analyze plot` | The whole boot as an SVG |

```mistakes
- **Treating `blame` as the answer.** Units run in parallel. A slow unit nothing waits for costs nothing. Read `critical-chain`.
- **Reading `blame` before the boot has finished.** SSH answers while later units are still starting, and `blame` lists only the units that have finished. The slow one is missing until it's done. `systemctl is-system-running --wait` returns when the boot has finished.
- **Looking in the journal for the firmware or GRUB.** They ran before anything logged. If they failed, you find out on the screen, or the serial console.
- **Thinking `dmesg` keeps everything.** It is a fixed-size ring in memory. On a long-running machine the boot lines scroll out. The journal keeps them on disk.
- **Reading the `[ 0.000000]` stamp as the start of the boot.** The firmware and bootloader may have taken a minute before it. The stamp starts when the kernel does.
- **Calling a broken boot "a kernel problem" before finding the stage.** Each stage fails differently: no GRUB menu is the firmware or the MBR, `VFS: Unable to mount root` is the initramfs or `root=`, and a hung unit is systemd. Find the stage first.
```

## Practice

These tasks work in the virtual machine. Each one's setup stops it first, so the first check boots it again and can take a couple of minutes. `vm run` runs a line as root, and `vm` opens a shell in it; the home folder inside is its own, not the node's.

```task
id: pl-read
title: Read this boot's chain
goal: |
  Read three facts from the running machine, and write each to a file in `/home/learner` **in the virtual machine**:

  - `root-arg.txt`: the value of the `root=` word on the kernel's command line, with no `root=` in front.
  - `default-target.txt`: the target a boot aims for, as `systemctl get-default` prints it.
  - `pid1.txt`: the name of the program running as PID 1, as `ps -p 1 -o comm=` prints it.
setup: |
  vm stop
hints:
  - '`tr " " "\n" < /proc/cmdline` puts each word on its own line, and `sed -n "s/^root=//p"` keeps the value.'
  - 'Write with a redirect inside the quotes: `vm run ''systemctl get-default > /home/learner/default-target.txt''`.'
checks:
  - name: root-arg.txt holds the value of root= on the command line
    run: |
      vm run 'tr " " "\n" < /proc/cmdline | sed -n "s/^root=//p" | cmp - /home/learner/root-arg.txt && echo same'
    expect: same
    timeout: 300
  - name: default-target.txt holds the default target
    run: |
      vm run 'systemctl get-default | cmp - /home/learner/default-target.txt && echo same'
    expect: same
  - name: pid1.txt holds PID 1's name
    run: |
      vm run 'cat /home/learner/pid1.txt'
    expect: systemd
solution: |
  vm run 'tr " " "\n" < /proc/cmdline | sed -n "s/^root=//p" > /home/learner/root-arg.txt'
  vm run 'systemctl get-default > /home/learner/default-target.txt'
  vm run 'ps -p 1 -o comm= > /home/learner/pid1.txt'
```

```task
id: pl-slow
title: Find what slowed the boot, and stop it
goal: |
  This machine has a service that holds up its boot by half a minute. Reboot it, find the service with `systemd-analyze blame`, and turn it off so that later boots do not run it.

  - Write the unit's full name, such as `example.service`, to `/home/learner/slowest.txt` in the virtual machine.
  - The unit must be disabled.

  Reboot from the node with `vm reboot`, which waits until it is back.
setup: |
  vm stop
  vm run 'printf "%s\n" "[Unit]" "Description=Warm the cache" "Before=multi-user.target" "[Service]" "Type=oneshot" "ExecStart=/usr/bin/sleep 30" "RemainAfterExit=yes" "[Install]" "WantedBy=multi-user.target" > /etc/systemd/system/warm-cache.service; systemctl enable warm-cache.service 2>/dev/null'
hints:
  - '`vm run ''systemd-analyze blame --no-pager | head -n 3''` lists the slowest three. Run `vm run ''systemctl is-system-running --wait''` first: until the boot has finished, a unit that is still starting is not in the list.'
  - '`systemctl disable NAME` stops later boots from starting it.'
checks:
  - name: slowest.txt names the service
    run: |
      vm run 'cat /home/learner/slowest.txt'
    expect: warm-cache.service
    timeout: 300
  - name: the service is disabled
    run: |
      vm run 'systemctl is-enabled warm-cache.service'
    expect: disabled
solution: |
  vm reboot
  vm run 'systemctl is-system-running --wait; systemd-analyze blame --no-pager | grep -m1 -o "warm-cache.service" > /home/learner/slowest.txt'
  vm run 'systemctl disable warm-cache.service'
```
