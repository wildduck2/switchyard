---
id: the-kernel
title: "The kernel"
summary: "What the kernel is and does, reading its version and command line with uname and /proc, its build options in /boot/config, what vmlinuz, zImage and bzImage are and how they are compressed, the other files in /boot, and where the source and its documentation live."
minutes: 35
objectives:
  - Say what the kernel does, and name its main subsystems
  - Read its version, architecture and command line with `uname`, `arch` and `/proc`
  - Read how it was built from `/boot/config-*`, and tell `=y` from `=m`
  - Tell `vmlinux`, `vmlinuz`, `zImage` and `bzImage` apart, and find a kernel's compression
  - Say what each file in `/boot` is for
  - Find the source in `/usr/src/linux/`, and its documentation in `/usr/src/linux/Documentation/` and online
sources:
  - title: "The Linux kernel documentation"
    url: https://docs.kernel.org/
  - title: "The kernel's README, for installing and building"
    url: https://docs.kernel.org/admin-guide/README.html
  - title: "uname(1)"
    url: https://man7.org/linux/man-pages/man1/uname.1.html
  - title: "proc(5)"
    url: https://man7.org/linux/man-pages/man5/proc.5.html
  - title: "The Linux/x86 boot protocol"
    url: https://docs.kernel.org/arch/x86/boot.html
resources:
  - title: "Ubuntu's kernel version numbers"
    url: https://ubuntu.com/kernel
    kind: docs
    note: "What the numbers after the upstream version mean, and how Ubuntu's kernels move."
---

## What it is

The kernel is the one program that talks to the hardware. Every other program on the machine, even one running as root, runs inside a process the kernel made, in memory the kernel gave it, and gets anything done by asking the kernel through a system call. The earlier module on the inside of a process traced those calls with `strace`, from the outside. This module looks from the other side.

```figure kernel-subsystems
Programs at the top, in user space, making system calls through a line that separates user space from the kernel. Below the line, the kernel's main subsystems side by side: the process scheduler, memory management, the virtual filesystem above the real filesystems, and the network stack. Below those, the device drivers, and at the bottom the hardware: CPU, memory, disks, network cards. An arrow from the drivers to a box at the side labelled modules shows that drivers can be loaded while the system runs.
```

Linux is a **monolithic** kernel: all those parts run in one address space, with full access to everything, so a bug in a driver can bring down the whole machine, as this module's troubleshooting lesson shows. What keeps it from being a fixed block is **modules**, pieces of the kernel loaded while it runs.

This whole module runs in the virtual machine, so that everything here is that machine's own kernel, and not the one all the course's other containers share. As in the boot module, `vm` opens a shell in it, and `vm run` runs one command as root. It takes a while to boot.

```console runnable
$ vm
```

## Which kernel is this?

`uname` asks the kernel about itself, and `-a` gives everything:

```console runnable
$ uname -a
Linux vm 7.0.0-43-generic #43-Ubuntu SMP PREEMPT_DYNAMIC Fri Oct 23 13:25:25 UTC 2026 x86_64 GNU/Linux

$ uname -s; uname -n; uname -r; uname -v; uname -m; arch
Linux
vm
7.0.0-43-generic
#43-Ubuntu SMP PREEMPT_DYNAMIC Fri Oct 23 13:25:25 UTC 2026
x86_64
x86_64
```

| Option | Field | Here |
| --- | --- | --- |
| `-s` | Kernel name | `Linux` |
| `-n` | Node, the hostname | `vm` |
| `-r` | Release: the version | `7.0.0-43-generic` |
| `-v` | The build: a counter, options and date | `#43-Ubuntu SMP …` |
| `-m` | Machine: the architecture | `x86_64` |

`arch` is `uname -m` under another name. `uname -r` is the one to know, as so many paths have it in them, and read it from left to right:

- `7.0.0` is the **upstream version**, from kernel.org. `7` is the major number and `0` the minor, and the last digit is a stable release number. Ubuntu's stays at 0, since its fixes are numbered next.
- `43` is **Ubuntu's own** number. It rises with every set of fixes, and modules are built for one number only.
- `generic` is the **flavour**, as one source tree is built in several ways.

Those words in `-v` are real settings: `SMP` means it can use more than one CPU, and `PREEMPT_DYNAMIC` means how readily it interrupts itself for a waiting task, which can be chosen at boot.

Everything a kernel knows about itself is also in `/proc`, which is not a set of files at all but a view into the kernel's state:

```console runnable
$ cat /proc/version | cut -c1-58
Linux version 7.0.0-43-generic (buildd@lcy02-amd64-080) (x

$ cat /proc/sys/kernel/osrelease
7.0.0-43-generic

$ cat /proc/cmdline
BOOT_IMAGE=/vmlinuz-7.0.0-43-generic root=UUID=a9c87573-c170-44a0-8c14-09fcc03a56a9 ro console=tty1 console=ttyS0 crashkernel=2G-4G:320M,4G-32G:512M,32G-64G:1024M,64G-128G:2048M,128G-:4096M
```

`/proc/cmdline` is the words the bootloader passed, and that is how you check what a machine really booted with, regardless of what GRUB's files say now. GRUB names the root by its filesystem's UUID, which stays the same whatever the disk is called. The long `crashkernel=` word is Ubuntu's, from its kdump package: how much memory to set aside for a crash kernel, by the size of the machine, from 320 MB on one of 2 to 4 GB. This one has 1 GiB, below the first range, so nothing is set aside, and the troubleshooting lesson of this module gives it a value of its own.

## How it was built

A kernel is built from about 20,000 yes-or-no questions, and the answers are saved in a text file. Distributions keep a copy in `/boot`:

```console runnable
$ ls -l /boot/config-$(uname -r)
-rw-r--r-- 1 root root 308652 Oct 23 11:56 /boot/config-7.0.0-43-generic

$ grep -c '^CONFIG_' /boot/config-$(uname -r)
10293

$ grep -E '^CONFIG_(EXT4_FS|XFS_FS|VIRTIO_BLK|DUMMY|HZ)=' /boot/config-$(uname -r)
CONFIG_HZ=1000
CONFIG_VIRTIO_BLK=y
CONFIG_DUMMY=m
CONFIG_EXT4_FS=y
CONFIG_XFS_FS=m

$ grep -E 'CONFIG_(NTFS_FS|REISERFS_FS)\b' /boot/config-$(uname -r)
CONFIG_NTFS_FS=m
```

NTFS is a module, and ReiserFS has no line at all: it was taken out of the kernel in 6.13, so nothing is left to ask about it. Each line is one setting, and there are three kinds of answer:

| Line | Meaning |
| --- | --- |
| `CONFIG_EXT4_FS=y` | Built in: part of the kernel file, always there |
| `CONFIG_XFS_FS=m` | Built as a module: a separate file, loaded when needed |
| `# CONFIG_NAME is not set` | Asked, and answered no: not built at all |
| `CONFIG_HZ=1000` | Some take a value: this one is the timer's rate |

So before you hunt for a module, that file answers whether there can be one. "Why is there no `dummy.ko`?" is answered by the line for it. `/proc/config.gz` is the same data, stored in the kernel itself, on kernels built with `CONFIG_IKCONFIG_PROC`, and read with `zcat`. Ubuntu's are not.

## The kernel file

Look in `/boot`:

```console runnable
$ ls -l /boot | tail -n +2 | tr -s " " | cut -d" " -f5-
11028836 Sep 4 07:31 System.map-7.0.0-38-generic
10891106 Oct 23 11:56 System.map-7.0.0-43-generic
308501 Sep 4 07:31 config-7.0.0-38-generic
308652 Oct 23 11:56 config-7.0.0-43-generic
512 Jan 1 1970 efi
4096 Nov 10 11:16 grub
27 Nov 10 11:04 initrd.img -> initrd.img-7.0.0-43-generic
64378987 Nov 10 11:08 initrd.img-7.0.0-38-generic
64441560 Nov 10 11:13 initrd.img-7.0.0-43-generic
27 Oct 16 16:30 initrd.img.old -> initrd.img-7.0.0-38-generic
16384 Oct 16 16:31 lost+found
24 Nov 10 11:04 vmlinuz -> vmlinuz-7.0.0-43-generic
17320328 Sep 4 07:54 vmlinuz-7.0.0-38-generic
17349000 Oct 23 12:03 vmlinuz-7.0.0-43-generic
24 Oct 16 16:30 vmlinuz.old -> vmlinuz-7.0.0-38-generic

$ sudo file /boot/vmlinuz-$(uname -r) | cut -c1-110
/boot/vmlinuz-7.0.0-43-generic: Linux kernel x86 boot executable, bzImage, version 7.0.0-43-generic (buildd@lc
```

| File | What it is |
| --- | --- |
| `vmlinuz-VERSION` | The kernel itself, compressed: this is what GRUB loads |
| `initrd.img-VERSION` | The initramfs, from the last module |
| `config-VERSION` | The build's answers |
| `System.map-VERSION` | Every kernel symbol and its address, for reading crash reports |
| `vmlinuz`, `initrd.img` | Links to the newest, for tools that want a fixed name |
| `vmlinuz.old`, `initrd.img.old` | Links to the one before, to fall back on |

There are two kernels here: `-38`, which the cloud image came with, and `-43`, which an update of the course's packages brought in when the machine was made. An update installs the new kernel next to the old one and moves the links, and the old one stays on GRUB's menu, under "Advanced options", until it is removed. `efi` is where the ESP is mounted, and its date of 1970 is the FAT root folder's, which has none.

Several names are used for a kernel file, and they refer to the steps of its build:

- **`vmlinux`** is the kernel as the linker first made it: an ordinary ELF file, uncompressed, about 60 MB here, with symbols. Debuggers use it, and it is not what boots. The `vm` stands for virtual memory, added to the name `linux` when Unix first got it.
- **`bzImage`** is that, compressed, with a small piece of code on the front that unpacks it and jumps in. The `bz` stands for "big zImage", and it has nothing to do with `bzip2`: it means it is loaded above the first megabyte of memory, as a large kernel must be.
- **`zImage`** is the older form, which had to fit below the first 640 KB of memory. Nothing that size could hold a modern x86 kernel, and it survives on other architectures: 32-bit Arm's kernels are still `zImage` files.
- **`vmlinuz`** is the name a distribution gives the file it installs. It is a `bzImage`, as `file` says just above, under a name that says nothing about format. The `z` means compressed.

Which compression is a build choice, one of gzip, bzip2, LZMA, xz, LZO, LZ4 or zstd, with a trade-off of size against unpacking time, and modern systems pick zstd:

```console runnable
$ grep -E '^CONFIG_KERNEL_[A-Z0-9]+=y' /boot/config-$(uname -r)
CONFIG_KERNEL_ZSTD=y

$ sudo LC_ALL=C grep -acP '\x28\xB5\x2F\xFD' /boot/vmlinuz-$(uname -r)
2
```

`28 b5 2f fd` is the first four bytes of any zstd file, a *magic number*, and `grep` finds it inside the kernel file. `-c` counts the "lines" with a match, and in a binary file a line is whatever lies between two newline bytes, so the number says it is there, and not how many times. That is how the kernel's own `scripts/extract-vmlinux` finds the part to unpack.

## The source

Kernel source is a big tar file from `kernel.org`, or a package from your distribution. Tradition puts it at **`/usr/src/linux/`**, often as a link to `/usr/src/linux-VERSION`. Books and old documents say this path all the time, so know it. This machine has only part of it:

```console runnable
$ ls /usr/src
linux-headers-7.0.0-38  linux-headers-7.0.0-38-generic  linux-headers-7.0.0-43  linux-headers-7.0.0-43-generic

$ ls /usr/src/linux-headers-$(uname -r) | head -n 8
Documentation
Kbuild
Kconfig
Makefile
Module.symvers
arch
block
certs

$ ls -l /lib/modules/$(uname -r)/build | cut -d" " -f9-
/lib/modules/7.0.0-43-generic/build -> /usr/src/linux-headers-7.0.0-43-generic
```

That is the **headers**, enough to build a module for this kernel, with no driver code in it. The `build` link is how a module's build finds them. On Ubuntu, `apt install linux-source` gets the whole of it, as a tar file at `/usr/src/linux-source-VERSION.tar.bz2`. A later lesson builds one from `kernel.org`.

A full tree has this layout at the top:

| Folder | What it holds |
| --- | --- |
| `arch/` | Code for each CPU family, including `arch/x86/boot/bzImage` after a build |
| `drivers/` | Device drivers, and most of the code |
| `fs/`, `net/`, `mm/`, `kernel/` | Filesystems, networking, memory, and the scheduler and core |
| `include/` | Headers |
| **`Documentation/`** | The kernel's own documents, in text form |

`/usr/src/linux/Documentation/` is the source of the site at `docs.kernel.org`, and the two are the same text. It is where to go when a manual page does not say enough. `admin-guide/kernel-parameters.txt` lists every word the kernel accepts on its command line, and `admin-guide/sysctl/` every setting in `/proc/sys`. Those two are the most useful files there.

```console runnable
$ exit
logout
```

```quiz
id: kn-y-m
question: "`/boot/config-…` has `CONFIG_XFS_FS=m` and `CONFIG_EXT4_FS=y`. What can you say about each?"
options:
  - text: "XFS is a module file, loaded when needed; ext4 is built into the kernel file, and can never be missing or unloaded"
    correct: true
  - "XFS is disabled, and ext4 is on"
  - "Both are modules, and y means it loads at boot"
  - "m means it needs a manual mount"
explain: "y is built in, m is a module, and `is not set` means not built at all. That is why a root on ext4 here needs no driver from the initramfs."
```

```quiz
id: kn-bz
question: "What is the `bz` in `bzImage`?"
options:
  - "It is compressed with bzip2"
  - text: "Big zImage: it loads above the first megabyte, where a modern kernel fits, and can use any compression"
    correct: true
  - "Boot zone"
  - "It marks a 64-bit kernel"
explain: "It is a matter of where it loads, not how it is packed. This one is compressed with zstd, as CONFIG_KERNEL_ZSTD=y says."
```

```quiz
id: kn-vmlinux
question: "Which of these does GRUB load on this machine?"
options:
  - "`vmlinux`"
  - text: "`vmlinuz-7.0.0-43-generic`, a compressed bzImage"
    correct: true
  - "`System.map-7.0.0-43-generic`"
  - "`/proc/config.gz`"
explain: "vmlinux is the uncompressed ELF file, which debuggers read. System.map lists symbols for reading crash reports."
```

```quiz
id: kn-version
question: "In `7.0.0-43-generic`, what does the `43` change?"
options:
  - "The upstream version, from kernel.org"
  - text: "Ubuntu's own build number, and modules are built for one number exactly"
    correct: true
  - "The CPU family"
  - "How much memory it supports"
explain: "7.0.0 is upstream, 43 is Ubuntu's set of fixes, and generic is the flavour. A module for -43 does not load in -44, which is why dkms exists."
```

## The commands

| Command | What it does |
| --- | --- |
| `uname -a`, `-r`, `-m` | Print the kernel's version and architecture |
| `arch` | Prints the architecture |
| `cat /proc/cmdline` | Shows the words this boot was given |
| `cat /proc/version` | Shows who built it, with what |
| `grep CONFIG_X /boot/config-$(uname -r)` | Shows how an option was built |
| `zcat /proc/config.gz` | The same, on kernels that keep it inside |
| `file /boot/vmlinuz-*` | Says what kind of kernel file it is |

```mistakes
- **Trusting `grub.cfg` to say what is running.** It says what the next boot would do. `/proc/cmdline` says what this one did.
- **Looking for a module whose option is `=y`.** It is in the kernel, so it will not be in `lsmod`, or have a `.ko` file.
- **Thinking `bzImage` means bzip2.** Read `CONFIG_KERNEL_*`.
- **Reading `/usr/src/linux/` in an old guide, and finding nothing.** It is a convention. Most machines have only `/usr/src/linux-headers-*`.
- **Deleting `System.map` to save space.** It takes little space, and tools read it when something goes wrong.
```

## Practice

Each task's setup stops the machine, so the first check boots it again, and that can take a couple of minutes.

```task
id: kn-facts
title: A kernel's particulars
goal: |
  In the virtual machine, write a file `/home/learner/kernel.txt` with four lines, in this order, using the commands and files from this lesson:

  1. The kernel's release.
  2. Its architecture.
  3. The value after `root=` in this boot's command line.
  4. How `CONFIG_TMPFS` was built: `y`, `m` or `not set`.
setup: |
  vm stop
hints:
  - '`uname -r`, then `uname -m`.'
  - '`tr " " "\n" < /proc/cmdline` puts each word on its own line, and `sed -n "s/^root=//p"` takes the value.'
  - '`grep "^CONFIG_TMPFS=" /boot/config-$(uname -r)`.'
checks:
  - name: the release and architecture
    run: |
      vm run '[ "$(head -n 2 /home/learner/kernel.txt | tr "\n" " ")" = "$(uname -r) $(uname -m) " ] && echo same'
    expect: same
    timeout: 300
  - name: the root
    run: |
      vm run '[ "$(sed -n 3p /home/learner/kernel.txt)" = "$(tr " " "\n" < /proc/cmdline | sed -n "s/^root=//p")" ] && echo same'
    expect: same
  - name: the build option
    run: |
      vm run 'sed -n 4p /home/learner/kernel.txt'
    expect: "y"
solution: |
  vm run 'uname -r > /home/learner/kernel.txt'
  vm run 'uname -m >> /home/learner/kernel.txt'
  vm run 'tr " " "\n" < /proc/cmdline | sed -n "s/^root=//p" >> /home/learner/kernel.txt'
  vm run 'grep "^CONFIG_TMPFS=" /boot/config-$(uname -r) | cut -d= -f2 >> /home/learner/kernel.txt'
```

```task
id: kn-compare
title: Built in, a module, or absent
goal: |
  In the virtual machine, `/home/learner/options.txt` lists kernel options, one per line, with no `CONFIG_`.

  Write `/home/learner/answers.txt`, with a line for each, in the same order, of the option's name, a space, and one of `builtin`, `module` or `absent`, as this kernel's config has it. `absent` means the `# … is not set` line, or no line at all.
setup: |
  vm stop
  vm run 'printf "%s\n" EXT4_FS XFS_FS DUMMY NO_SUCH_OPTION > /home/learner/options.txt; chown learner: /home/learner/options.txt'
hints:
  - 'A small `while read` loop works, with `grep "^CONFIG_$o=" FILE`.'
  - '`case` on what comes after the `=` gives the word.'
checks:
  - name: the answers match the config
    run: |
      vm run 'c=/boot/config-$(uname -r); while read o; do v=$(sed -n "s/^CONFIG_$o=//p" $c); case "$v" in y) w=builtin;; m) w=module;; *) w=absent;; esac; echo "$o $w"; done < /home/learner/options.txt > /tmp/want; cmp /tmp/want /home/learner/answers.txt && wc -l < /home/learner/answers.txt'
    expect: "4"
    timeout: 300
solution: |
  vm run 'cd /home/learner; c=/boot/config-$(uname -r); while read o; do v=$(sed -n "s/^CONFIG_$o=//p" $c); case "$v" in y) w=builtin;; m) w=module;; *) w=absent;; esac; echo "$o $w"; done < options.txt > answers.txt'
```
