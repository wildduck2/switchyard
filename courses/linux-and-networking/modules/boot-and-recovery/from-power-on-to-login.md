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
Linux 7.0.0-38-generic
qemu

$ uname -sr
Linux 6.12.76-linuxkit
```

- `vm boot` powers it on and returns once it answers on SSH. It takes a minute or two, because this PC is emulated instruction by instruction: there is no hardware acceleration in a container. That is also why it looks the same on every host. It is an x86_64 PC even when your own machine is an Arm Mac.
- `vm run COMMAND` runs a command in it as root and prints the result. The kernel it prints is the machine's own, not the node's.
- `systemd-detect-virt` says what the machine is running in, and `qemu` is the emulator.

`vm` alone opens a shell in it as `learner`. `vm stop` pulls the plug and throws away everything that changed, so nothing you do in it can hurt the next lesson, and that includes breaking it so badly that it no longer boots, which is what the last lesson of this module does.

## Five stages

Every Linux machine gets from power to login through the same five stages. Each one's job is to find the next one, load it into memory, and hand over control.

```figure boot-chain
A left-to-right chain of five boxes. Firmware, BIOS or UEFI, tests the hardware and finds a bootloader on a disk. The bootloader, GRUB, loads the kernel and the initramfs into memory and gives the kernel its command line. The kernel starts, finds the hardware, and runs /init from the initramfs. The initramfs loads the modules the disk needs, mounts the real root filesystem and switches to it. systemd, as PID 1, starts the services and getty, which prints the login prompt. Under each box is where you read about it afterwards: nothing or vm log for the firmware and GRUB, dmesg for the kernel and the initramfs, journalctl for systemd.
```

The thing to hold on to is that each stage knows less than you would expect. The firmware knows nothing about Linux. The bootloader understands filesystems but not your hardware. The kernel has drivers but cannot read a disk whose driver is a module on that same disk, which is the whole reason the initramfs exists. Each stage does just enough to reach the next.

## Reading a boot as it happened

The firmware and the bootloader run before anything is logging. The only record of them is what they print on the screen. This machine sends that to its serial console, and `vm log` prints everything the console has said since power-on. It is long, so look at the start:

```console runnable
$ vm log | head -n 12
SeaBIOS (version 1.16.3-debian-1.16.3-2)


iPXE (https://ipxe.org) 00:03.0 CA00 PCI2.10 PnP PMM+7EFC7AD0+7EF07AD0 CA00



Booting from Hard Disk...
GRUB loading.
Welcome to GRUB!

```

Three programs have already spoken before the kernel has started:

- **SeaBIOS** is the firmware of this machine: an open-source **BIOS**. A real PC's BIOS lives in a flash chip on the motherboard. It runs first, because the CPU starts executing at a fixed address that the chip is wired to. It tests the hardware (the *power-on self test*, or POST), then goes through its list of devices.
- **iPXE** is the network card's boot ROM, offering to boot over the network. It has nothing to boot here, so the firmware moves on.
- `Booting from Hard Disk...` is the firmware reading the first sector of the disk into memory and jumping to it. It knows nothing about partitions or files, only that sector. `GRUB loading.` is that sector's code running.

A BIOS finds its bootloader by reading the first sector, and a UEFI firmware reads a file from a special partition instead, which is the next lesson. Either way, the result is the same: a **bootloader** is running.

GRUB's menu is hidden on this image, so it goes straight to loading the kernel. Find where the kernel takes over:

```console runnable
$ vm log | grep -n -m1 'Linux version'
21:[    0.000000] Linux version 7.0.0-38-generic (buildd@lcy02-amd64-012) (x86_64-linux-gnu-gcc-15 (Ubuntu 15.2.0-16ubuntu1) 15.2.0, GNU ld (GNU Binutils for Ubuntu) 2.46) #38-Ubuntu SMP PREEMPT_DYNAMIC Thu Oct  8 11:02:14 UTC 2026 (Ubuntu 7.0.0-38.38-generic 7.0.0)

$ vm log | sed -n '22p'
[    0.000000] Command line: BOOT_IMAGE=/vmlinuz-7.0.0-38-generic root=LABEL=cloudimg-rootfs ro console=tty1 console=ttyS0
```

The number in brackets is seconds since the kernel started: the kernel keeps its own clock from the moment it runs, which is why the first line reads `0.000000` however long the firmware took. The second line is what GRUB handed it.

## What the bootloader hands over

GRUB does three things. It loads the kernel file into memory. It loads the initramfs file beside it. And it passes one line of text, the **kernel command line**. The kernel keeps that line for as long as it runs:

```console runnable
$ vm run 'cat /proc/cmdline'
BOOT_IMAGE=/vmlinuz-7.0.0-38-generic root=LABEL=cloudimg-rootfs ro console=tty1 console=ttyS0

$ vm run 'ls -l /boot | grep -E "vmlinuz|initrd"'
lrwxrwxrwx 1 root root       27 Oct 16 09:48 initrd.img -> initrd.img-7.0.0-38-generic
-rw-r--r-- 1 root root 74168320 Nov  7 09:12 initrd.img-7.0.0-38-generic
lrwxrwxrwx 1 root root       24 Oct 16 09:48 vmlinuz -> vmlinuz-7.0.0-38-generic
-rw------- 1 root root 15851912 Oct  8 11:40 vmlinuz-7.0.0-38-generic
```

Field by field, the line says:

| Word | What reads it | What it means |
| --- | --- | --- |
| `BOOT_IMAGE=/vmlinuz-…` | GRUB adds it, and nothing needs it | Which kernel file GRUB loaded |
| `root=LABEL=cloudimg-rootfs` | The initramfs | Where the real root filesystem is |
| `ro` | The initramfs and the kernel | Mount root read-only at first, so `fsck` can check it |
| `console=tty1 console=ttyS0` | The kernel | Print messages on the screen and on the first serial port |

`vmlinuz` is the compressed kernel and `initrd.img` the initramfs: two ordinary files in `/boot`, which is why a bootloader has to understand filesystems. The kernel lesson returns to the names.

## The kernel

From the first line of the log, the kernel is on its own. It has one job at this stage: work out what hardware there is, and start one process. It records everything in a ring buffer in memory, which `dmesg` prints. Since nothing has been written to disk yet at this point, this buffer is the only place these lines exist, until the system's logger reads them later:

```console runnable
$ vm run 'dmesg | grep -E "DMI:|CPU0: |Memory: |Unpack|Freeing initrd|Run /init|virtio_blk.*vda|EXT4-fs \(vda1\): mounted"'
[    0.000000] DMI: QEMU Standard PC (Q35 + ICH9, 2009), BIOS 1.16.3-debian-1.16.3-2 04/01/2014
[    0.180214] Memory: 1892104K/2096628K available (22528K kernel code, 4464K rwdata, 15708K rodata, 5124K init, 5672K bss, 204268K reserved, 0K cma-reserved)
[    1.284931] CPU0: QEMU TCG CPU version 2.5+ (family: 0xf, model: 0x6b, stepping: 0x1)
[    5.611845] Trying to unpack rootfs image as initramfs...
[    9.230117] Freeing initrd memory: 72428K
[   11.402211] Run /init as init process
[   14.872093] virtio_blk virtio2: [vda] 33554432 512-byte logical blocks (17.2 GB/16.0 GiB)
[   22.905812] EXT4-fs (vda1): mounted filesystem 0b4a7e9c-4f70-4a52-9f0e-7c0d7a5e6c11 ro with ordered data mode. Quota mode: none.
```

Read from the top, that is the whole story of the kernel's part:

- `DMI:` is what the firmware says this machine is. Under a real PC this names your motherboard, and here it names QEMU.
- `Memory:` is how much it found, out of the 2 GB this machine was given.
- `CPU0:` shows the emulated processor. `QEMU TCG` means no real CPU's features are behind it.
- `Trying to unpack rootfs image as initramfs...` is the kernel unpacking the file GRUB loaded into a filesystem in memory.
- `Freeing initrd memory` means the compressed copy is done with.
- `Run /init as init process` is the moment it stops being only the kernel. It starts one user-space program, the `/init` it just unpacked, and that program is PID 1 from then on.
- `virtio_blk` finding `vda` and `EXT4-fs` mounting it happened *after* `/init` started, and that is the point of the next stage.

## The initramfs

The kernel needs to mount the root filesystem. But on this machine the driver for the disk (`virtio_blk`) and the one for the filesystem (`ext4`) are modules, and modules are files, and the files are on the disk it cannot yet read.

So GRUB gave it a small filesystem as well. The kernel unpacks that **initramfs** into memory and runs `/init` from it, which is a shell script here. The script loads whatever modules this machine's disk needs, finds the device from the `root=` word (here by waiting for a filesystem labelled `cloudimg-rootfs`), and mounts it. Then it switches to it: it makes the real filesystem `/`, frees the memory, and replaces itself with the real init, which keeps PID 1. A lesson of its own opens this file up later in this module.

## init: PID 1

The first process in the real system starts everything else. Find it:

```console runnable
$ vm run 'ps -p 1 -o pid,ppid,comm,args'
    PID    PPID COMMAND         COMMAND
      1       0 systemd         /sbin/init

$ vm run 'ls -l /sbin/init'
lrwxrwxrwx 1 root root 22 Oct  8 11:40 /sbin/init -> ../lib/systemd/systemd
```

Its parent is 0, because the kernel started it and no process did. The kernel looks for a program called `init` and runs the first it finds: `/sbin/init`, `/etc/init`, `/bin/init`, `/bin/sh`. On this machine that is a symbolic link to systemd, and on an older system, or a small one such as Alpine, it is another program, SysV init or BusyBox's. That is why the program is called **init** in every book whichever one a machine runs: it is the job's name. If it ever exits, the kernel panics, because every other process has lost the thing that stood behind them.

systemd then works out which units to start and in what order, by aiming for one *default target*:

```console runnable
$ vm run 'systemctl get-default'
graphical.target

$ vm run 'systemctl list-dependencies --no-pager --plain multi-user.target | grep -E "ssh|getty|cron|systemd-logind"'
cron.service
getty.target
ssh.service
systemd-logind.service
```

The default target is the destination, and its dependencies are what has to happen on the way. The lesson on targets returns to these. For the login prompt, the one to look at is `getty.target`.

## getty and login

A *getty* is the program that puts a login prompt on a terminal. It opens the terminal, prints `/etc/issue` and `login:`, reads one line, and turns into `login`, which asks for a password and turns into your shell.

```console runnable
$ vm run 'systemctl list-units --no-pager --plain --no-legend "*getty*.service"'
getty@tty1.service        loaded active running Getty on tty1
serial-getty@ttyS0.service loaded active running Serial Getty on ttyS0

$ vm run 'ps -C agetty -o pid,tty,args'
    PID TT       COMMAND
    812 tty1     /sbin/agetty -o -- \u --noreset --noclear - linux
    806 ttyS0    /sbin/agetty -o -- \u --noreset --noclear --keep-baud 115200,57600,38400,9600 - vt220
```

`agetty` is the Linux program, and `getty` is the old name for the same job. There is one on the first screen and one on the serial port, and the last lines the console said are the second one's:

```console runnable
$ vm log | tail -n 3

Ubuntu 26.04 LTS vm ttyS0

vm login:
```

That is the end of the chain. Power on to `login:`, and every step recorded somewhere.

## Reading a boot afterwards

`vm log` only exists because this machine's console is a file. On a real machine you read a boot later from two other places. `dmesg` is the kernel's ring buffer, as above: fixed in size, so a long-running machine loses its oldest lines. Add `-T` for clock times instead of seconds since boot:

```console runnable
$ vm run 'dmesg -T | head -n 1 | cut -c1-70'
[Sat Nov  7 09:31:04 2026] Linux version 7.0.0-38-generic (buildd@lcy02-

$ vm run 'who -b; uptime -s'
         system boot  2026-11-07 09:31
2026-11-07 09:31:04
```

The journal keeps the same kernel lines and everything from systemd and the services after them, on disk, across boots:

```console runnable
$ vm run 'journalctl --list-boots --no-pager'
IDX BOOT ID                          FIRST ENTRY                 LAST ENTRY
  0 8f1d2c0a7b6e4f3e9c1a5d2b7e904c31 Sat 2026-11-07 09:31:04 UTC Sat 2026-11-07 09:33:40 UTC

$ vm run 'journalctl -b --no-pager -o short-monotonic | grep -E "Linux version|Run /init|Reached target (Basic System|Multi-User System)" | cut -c1-74'
[    0.000000] vm kernel: Linux version 7.0.0-38-generic (buildd@lcy02-am
[   11.402211] vm kernel: Run /init as init process
[   41.774033] vm systemd[1]: Reached target Basic System.
[   73.109456] vm systemd[1]: Reached target Multi-User System.
```

`-b` means this boot, and `-b -1` would be the one before it. `-o short-monotonic` prints seconds since the kernel started, so those four lines are the same stopwatch from the kernel to the end. The numbers are large because this machine is emulated. A real one does all of it in seconds.

A problem from the last boot, before a crash, is exactly what `journalctl -b -1` is for, as long as the journal is kept on disk. The lesson on the journal showed how.

## What slowed it down

systemd measures its own boot. `systemd-analyze` prints the totals:

```console runnable
$ vm run 'systemd-analyze'
Startup finished in 6.102s (kernel) + 31.884s (initrd) + 35.123s (userspace) = 1min 13.110s
graphical.target reached after 34.870s in userspace.
```

- `kernel`: from the kernel starting to `/init` starting. The firmware and GRUB are not in it on a BIOS machine, since nothing measured them. On a UEFI machine it adds `firmware` and `loader` terms.
- `initrd`: the initramfs's work, up to switching to the real root.
- `userspace`: systemd's work, up to its default target.

`blame` lists the units by how long each took to start, slowest first:

```console runnable
$ vm run 'systemd-analyze blame --no-pager | head -n 6'
12.481s cloud-init-local.service
 8.209s dev-vda1.device
 6.117s systemd-networkd-wait-online.service
 4.802s apparmor.service
 3.910s systemd-udev-trigger.service
 2.504s ssh.service
```

`blame` is the first place to look, and also a trap: units start in parallel, so a unit can take twelve seconds without delaying anything, while another of two seconds holds up everything behind it. `critical-chain` prints the sequence that really set the finishing time, each unit waiting on the one below:

```console runnable
$ vm run 'systemd-analyze critical-chain --no-pager | head -n 8'
The time when unit became active or started is printed after the "@" character.
The time the unit took to start is printed after the "+" character.

graphical.target @34.870s
└─multi-user.target @34.866s
  └─ssh.service @32.361s +2.504s
    └─network.target @32.309s
      └─systemd-networkd.service @30.841s +1.455s
```

Read upwards. `+2.504s` is how long `ssh.service` itself took, and `@32.361s` when it started. To speed the boot up, you have to shorten something on this chain.

```console runnable
$ vm run 'systemd-analyze plot > /home/learner/boot.svg; ls -l /home/learner/boot.svg | cut -d" " -f5-'
152304 Nov  7 09:34 /home/learner/boot.svg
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
question: "`systemd-analyze blame` puts `cloud-init-local.service` first at 12 seconds. Will the boot be 12 seconds shorter without it?"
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
  - '`vm run ''systemd-analyze blame --no-pager | head -n 3''` lists the slowest three.'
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
  vm run 'systemd-analyze blame --no-pager | grep -m1 -o "warm-cache.service" > /home/learner/slowest.txt'
  vm run 'systemctl disable warm-cache.service'
```
