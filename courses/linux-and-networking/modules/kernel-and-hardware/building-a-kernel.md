---
id: building-a-kernel
title: "Building a kernel"
summary: "From a source tree to a booted kernel: the .config file and the make targets that write it, building the kernel and modules, installing them with modules_install and installkernel, packaging with deb-pkg and rpm-pkg, an initramfs for your kernel, booting the result in the virtual machine, and keeping an out-of-tree module across upgrades with dkms."
minutes: 55
sandbox: { addons: [linux-kernel-src] }
objectives:
  - Unpack a source tree, and say what `/usr/src/linux/.config` is
  - Make a configuration with `make defconfig`, `menuconfig`, `oldconfig` and `olddefconfig`, and change one with `scripts/config`
  - Build the kernel and modules, and say what each `make` target makes
  - Install them with `make modules_install` and `make install`, and say what `installkernel` and `kernel-install` do
  - Build packages with `make bindeb-pkg`, `deb-pkg`, `rpm-pkg` and `binrpm-pkg`
  - Make an initramfs, and boot the result
  - Keep an out-of-tree module across kernel upgrades with `dkms`
sources:
  - title: "The kernel's README: installing and building"
    url: https://docs.kernel.org/admin-guide/README.html
  - title: "Kconfig: make targets and configuration"
    url: https://docs.kernel.org/kbuild/kconfig.html
  - title: "Building external modules"
    url: https://docs.kernel.org/kbuild/modules.html
  - title: "kernel-install(8)"
    url: https://man7.org/linux/man-pages/man8/kernel-install.8.html
  - title: "dkms(8)"
    url: https://manpages.ubuntu.com/manpages/noble/man8/dkms.8.html
resources:
  - title: "Debian's kernel handbook: common tasks"
    url: https://kernel-team.pages.debian.net/kernel-handbook/ch-common-tasks.html
    kind: guide
    note: "How a distribution's own build differs from this one."
  - title: "The Linux kernel archives"
    url: https://www.kernel.org/
    kind: tool
    note: "Where the source comes from, with its signatures."
---

## Why anyone still does this

Almost nobody needs to, as a distribution's kernel works and its security team watches it. People build a kernel for a new driver or fix that has not reached them yet, for a small kernel for an appliance, or for a patch of their own. Reading a `.config` and an `Unknown symbol` error also needs what this lesson shows, and that is true even if you never build another.

## The plan, and where things run

A kernel build is long. On this course's emulated x86 machine it would take many hours, so it runs in the **node**, where it has real CPUs, and it uses a **cross compiler**, which makes code for x86_64 whatever the host is. This lesson's add-on brought one, with the kernel source. The result is then booted in the **virtual machine**, where you see it work. A cross build differs from a normal one by two words on the `make` line:

```text
make ARCH=x86_64 CROSS_COMPILE=x86_64-linux-gnu- …
```

If you were doing this on an x86 machine, you would leave those out. The rest of the lesson is the same either way.

Unpack it, in a folder of your own. By tradition, source lives at `/usr/src/linux/`, usually as a link to `/usr/src/linux-VERSION`, but it does not have to, and building as an ordinary user is better:

```console runnable
$ mkdir -p ~/lab/kernel; cd ~/lab/kernel; tar -xf /usr/src/linux-7.0.14.tar.xz; cd linux-7.0.14; ls
COPYING  Documentation  Kconfig   MAINTAINERS  README  block  crypto   fs       init      ipc     lib  net   samples  security  tools  virt
CREDITS  Kbuild         LICENSES  Makefile     arch    certs  drivers  include  io_uring  kernel  mm   rust  scripts  sound     usr

$ sed -n 2,5p Makefile
VERSION = 7
PATCHLEVEL = 0
SUBLEVEL = 14
EXTRAVERSION =

$ du -sh .
1.7G	.
```

Everything from here on runs in that folder, and `make` reads that `Makefile`. To save typing the two words, the next lines use a small shell function, and from here on `m` means `make` for this cross build:

```console runnable
$ m() { make ARCH=x86_64 CROSS_COMPILE=x86_64-linux-gnu- "$@"; }

$ m kernelversion
7.0.14
```

## Making a .config

All the build's choices are in one text file, **`.config`**, at the top of the tree. So in the usual layout it is at `/usr/src/linux/.config`. It is the same file you read in `/boot` in the first lesson, and the options are its lines. Nothing can be built until it exists, and there are several ways to write it:

| Target | What it does |
| --- | --- |
| `make config` | Asks every question, one line at a time. Nobody uses it |
| `make menuconfig` | A full-screen menu in the terminal, needing `ncurses` |
| `make xconfig`, `make gconfig` | The same menu in a window, Qt or GTK |
| `make defconfig` | Writes the architecture's defaults |
| `make oldconfig` | Starts from an existing `.config`, and asks **only about new options** |
| `make olddefconfig` | The same, but takes the default for each new one, with no questions |
| `make localmodconfig` | Starts from this config, and keeps only modules now loaded |
| `make mrproper` | Removes everything built, and the `.config` too |
| `make clean` | Removes what was built, and keeps `.config` |

`menuconfig` is what most people use by hand, so try it in a real terminal. It is a menu you move around with arrows, where `/` searches, `y` builds in, `m` builds as a module, `n` leaves out, and `?` shows help for the highlighted line. A course's scripts cannot drive that, so this lesson makes changes with `scripts/config`, which edits the same file by name.

A common path for upgrading is to copy your running config over `.config`, and then run `make oldconfig`. That is how to keep every old choice, answering only for what is new.

Here, start small. `defconfig` gives a kernel for a typical machine, and `kvm_guest.config` adds what a virtual machine needs, built in:

```console runnable
$ m x86_64_defconfig 2>&1 | grep written
# configuration written to .config

$ m kvm_guest.config 2>&1 | grep written
# merged configuration written to .config (needs make)
# configuration written to .config

$ grep -c '^CONFIG_' .config
1761

$ grep -E '^CONFIG_(VIRTIO_BLK|VIRTIO_NET|EXT4_FS|LOCALVERSION)=' .config
CONFIG_LOCALVERSION=""
CONFIG_VIRTIO_BLK=y
CONFIG_VIRTIO_NET=y
CONFIG_EXT4_FS=y
```

"(needs make)" is the merge saying it added lines without checking them. The target runs `olddefconfig` straight after, which checks them, and that is the second line. Ubuntu's own config sets over 10,000 options, so this one is about a sixth of it, and the root disk's driver and filesystem are `y`, so it can reach its root with no initramfs at all. Now make a change. `scripts/config` edits by name, and `olddefconfig` tidies up after it, as an option may need others:

```console runnable
$ scripts/config --set-str LOCALVERSION -mine

$ scripts/config --module DUMMY

$ scripts/config --enable IKCONFIG --enable IKCONFIG_PROC

$ m olddefconfig 2>&1 | grep written
# configuration written to .config

$ grep -E '^CONFIG_(LOCALVERSION|DUMMY|IKCONFIG|IKCONFIG_PROC)=' .config
CONFIG_LOCALVERSION="-mine"
CONFIG_IKCONFIG=y
CONFIG_IKCONFIG_PROC=y
CONFIG_DUMMY=m
```

`LOCALVERSION` is added to the version's name, and that is what keeps your kernel's `/lib/modules/` folder from colliding with any other's. Without one, a rebuild of the same version would overwrite the modules of the kernel you may be running.

## Building

The main targets are these:

| Target | What it makes |
| --- | --- |
| `make all`, or `make` | Everything the config asks for |
| `make bzImage` | Just the compressed kernel, `arch/x86/boot/bzImage` |
| `make zImage` | The old form, for the architectures that still use it |
| `make modules` | Just the modules, as `.ko` files beside their source |
| `make modules_install` | Copies the modules to `/lib/modules/VERSION/`, and runs `depmod` |
| `make install` | Copies the kernel to `/boot`, and calls the installer |
| `make deb-pkg`, `make bindeb-pkg` | Debian packages, with or without a source package |
| `make rpm-pkg`, `make binrpm-pkg` | RPM packages, with or without a source package |
| `make help` | Lists all of them |

`-jN` runs N jobs, and the usual number is one per CPU. This next line took 13 minutes when this lesson was written, and it prints a line for each file as it goes. **`setsid -f`** starts it on its own, away from this terminal, so you have the terminal back and the build goes on even if you close it. The output goes to a file, as nobody is there to read it. The `m` function is only in this shell, so the line spells out `make`. `tail -f build.log` follows it, and `Ctrl-C` stops only `tail`:

```console runnable
$ setsid -f sh -c 'make ARCH=x86_64 CROSS_COMPILE=x86_64-linux-gnu- -j4 bzImage modules > build.log 2>&1; echo "finished: $?" >> build.log'

$ sleep 5; tail -n 2 build.log | cut -c1-60
  HOSTCC  scripts/tracepoint-update.o
  INSTALL /home/learner/lab/kernel/linux-7.0.14/tools/objtoo
```

While that runs, look at what a build line says: `CC` is a compile, `LD` a link, `AR` an archive, and `HOSTCC` a tool for the build itself. A line that begins `error:` is what you search the log for when it stops. When a build fails on an option you just changed, turn that option off, or look at what its Kconfig file says it depends on.

When it has finished, the last lines say so:

```console runnable
$ until grep -q '^finished:' build.log; do sleep 10; done; tail -n 4 build.log | cut -c1-70
  OBJCOPY arch/x86/boot/setup.bin
  BUILD   arch/x86/boot/bzImage
Kernel: arch/x86/boot/bzImage is ready  (#1)
finished: 0

$ ls -l vmlinux arch/x86/boot/bzImage | cut -d" " -f5,9
14791680 arch/x86/boot/bzImage
52746464 vmlinux

$ file arch/x86/boot/bzImage | cut -c1-85
arch/x86/boot/bzImage: Linux kernel x86 boot executable, bzImage, version 7.0.14-mine
```

There are `vmlinux` and `bzImage`, from the first lesson, side by side. The build also wrote its own copy of the configuration, and `make kernelrelease` reads that one, so it prints the full name only from now on:

```console runnable
$ m kernelrelease
7.0.14-mine
```

## Installing

On a machine of the same architecture, the last steps need root, and run in this order:

```text
sudo make modules_install
sudo make install
```

**`make modules_install`** copies each `.ko` to **`/lib/modules/kernel-version/`**, and runs `depmod`, from an earlier lesson. **`make install`** calls `installkernel`, a short script from the system, which copies `bzImage`, `System.map` and `.config` to `/boot`, under names with the version, and runs the hooks that build an initramfs and update GRUB. On a system with `systemd`'s newer boot layout, it calls **`kernel-install`** to do the same job.

You cannot run those here as written, because this tree is for another machine, and the node is not the machine you will boot. `INSTALL_MOD_PATH` puts modules anywhere you choose, and the same goes for strip, to save space:

```console runnable
$ m INSTALL_MOD_PATH=$PWD/out INSTALL_MOD_STRIP=1 modules_install 2>&1 | tail -n 1 | sed "s|$PWD/||"
  DEPMOD  out/lib/modules/7.0.14-mine

$ ls out/lib/modules/7.0.14-mine
build   modules.alias      modules.builtin            modules.builtin.bin      modules.dep      modules.devname  modules.softdep  modules.symbols.bin
kernel  modules.alias.bin  modules.builtin.alias.bin  modules.builtin.modinfo  modules.dep.bin  modules.order    modules.symbols  modules.weakdep

$ find out -name '*.ko*' | wc -l
10

$ command -v installkernel kernel-install
/usr/sbin/installkernel
/usr/bin/kernel-install
```

`10` modules, because defconfig builds almost everything in, with `y`. A distribution's kernel turns most things into modules, and has thousands of them.

## Packages

If you run your own kernel on more than one machine, build a package. Then `apt` or `dnf` tracks it, and you remove it the same way as any other:

| Target | Result |
| --- | --- |
| `make bindeb-pkg` | `linux-image-*.deb`, `linux-headers-*.deb`, `linux-libc-dev-*.deb` |
| `make deb-pkg` | The same, with a source package too |
| `make rpm-pkg` | RPM binary and source packages, for Fedora or RHEL |
| `make binrpm-pkg` | RPM binary packages only |

`bindeb-pkg` hands the work to `dpkg-buildpackage`, Debian's package builder, and the first thing that does is check that everything the build needs is installed. Here it stops at that check:

```console runnable
$ m -j4 bindeb-pkg > deb.log 2>&1; echo "said $?"; grep -o "unmet build dependencies: .*" deb.log
said 2
unmet build dependencies: build-essential:native libssl-dev
```

The check asks the package system, not the disk. `build-essential` is the package that stands for a C compiler, `make` and the C library's headers, and `:native` means for the machine doing the build. This node has all of those, installed one by one, but not that package. A name with no `:native`, like `libssl-dev` here, means the one for the machine the kernel is for. With module signing turned on, the headers package carries a program for that machine that links OpenSSL, and an arm64 node cannot install the x86_64 `libssl-dev` beside its own. On an x86_64 machine building for itself, the two are the same, and `sudo apt install build-essential libssl-dev libdw-dev` settles the whole list.

When you know the tools are there, as here, you can tell it to skip the check. `DPKG_FLAGS` passes options on to `dpkg-buildpackage`, and `-d` is the one that skips it. The kernel is already built, so this only packs it:

```console runnable
$ m -j4 bindeb-pkg DPKG_FLAGS=-d > deb.log 2>&1; echo "said $?"; ls .. | grep -E '\.deb$' | cut -d_ -f1,2
said 0
linux-headers-7.0.14-mine_7.0.14-3
linux-image-7.0.14-mine_7.0.14-3
linux-libc-dev_7.0.14-3

$ dpkg-deb -c ../linux-image-7.0.14-mine_*.deb | awk '{print $6}' | grep -E '^./boot/'
./boot/
./boot/System.map-7.0.14-mine
./boot/config-7.0.14-mine
./boot/vmlinuz-7.0.14-mine
```

The number after the version is the package's revision. `bindeb-pkg` takes it from a counter in the tree, the file `.version`, and adds one each time it runs, so the run that stopped at the check counted too. `linux-image` is the kernel and its modules. `linux-headers` is what a module from outside the tree builds against, on the machine that runs this kernel. `linux-libc-dev` is the kernel's interface for programs, the headers under `/usr/include/linux`.

The headers package was the hard one to cross-build. It is for building modules on the target machine, so its own tools, `fixdep` and `modpost`, are built a second time, for x86_64, and that needs the x86_64 C library's headers. On this arm64 node they come from `libc6-dev-amd64-cross`, which the add-on installed. Without that package the headers fail with `sys/types.h: No such file or directory`, and the other two are still built:

```console runnable
$ dpkg-deb -x ../linux-headers-7.0.14-mine_*.deb hdr; file hdr/usr/src/linux-headers-7.0.14-mine/scripts/basic/fixdep | cut -d, -f1,2; rm -rf hdr
hdr/usr/src/linux-headers-7.0.14-mine/scripts/basic/fixdep: ELF 64-bit LSB pie executable, x86-64
```

With a package, the kernel is ready for `sudo dpkg -i`, and the package has hooks in it that make an initramfs and update GRUB. `apt remove` takes it away again.

## Booting it

`vm boot --kernel` boots a kernel file directly, as the bootloader lessons did. Stop the machine first, then boot with this tree's kernel. It has virtio and ext4 built in, so it can reach the root with nothing else, and that means this one needs no initramfs. With no initramfs, though, the root has to be named in a way the kernel understands by itself: `/dev/vda1`, `PARTUUID=…` or `PARTLABEL=…`. `LABEL=` and `UUID=` name a filesystem, and it is a program in the initramfs that looks those up, so they do not work here:

```console runnable
$ vm stop; vm boot --kernel arch/x86/boot/bzImage --append 'root=/dev/vda1 ro console=ttyS0'

$ vm run 'uname -r; cat /proc/cmdline; zcat /proc/config.gz | grep -E "^CONFIG_LOCALVERSION="'
7.0.14-mine
root=/dev/vda1 ro console=ttyS0
CONFIG_LOCALVERSION="-mine"
```

That is your kernel, running the same Ubuntu disk as before. `/proc/config.gz` exists only because you turned on `IKCONFIG_PROC`. But there are no modules yet, and asking for one shows what `modules_install` is for:

```console runnable
$ vm run 'modprobe dummy; echo "said $?"; ls /lib/modules'
said 1
modprobe: FATAL: Module dummy not found in directory /lib/modules/7.0.14-mine
7.0.0-38-generic
7.0.0-43-generic

$ cat out/lib/modules/7.0.14-mine/kernel/drivers/net/dummy.ko | vm run 'mkdir -p /lib/modules/$(uname -r)/kernel/drivers/net; cat > /lib/modules/$(uname -r)/kernel/drivers/net/dummy.ko; depmod; modprobe dummy; lsmod | cut -d" " -f1 | grep dummy'
depmod: WARNING: could not open modules.order at /lib/modules/7.0.14-mine: No such file or directory
depmod: WARNING: could not open modules.builtin at /lib/modules/7.0.14-mine: No such file or directory
depmod: WARNING: could not open modules.builtin.modinfo at /lib/modules/7.0.14-mine: No such file or directory
dummy
```

That pipes one module into the machine, with `vm run`'s input as the file, and it is `modules_install` by hand: the module in the right folder, then `depmod`, then `modprobe`. `depmod` warns about three files it expected, `modules.order`, `modules.builtin` and `modules.builtin.modinfo`, which `modules_install` would have copied from the build. It writes `modules.dep` anyway, and that is all `modprobe` needs. The files in `/etc/modprobe.d` and `/usr/lib/modprobe.d` belong to the disk, not to a kernel, so systemd's `numdummies=0` from the modules lesson still applies, and `dummy` makes no interface of its own here either.

## An initramfs

This kernel did not need an initramfs, since its root driver was built in. A kernel whose root driver is a module does. `mkinitramfs`, which you met in the boot module, makes one for a named kernel, as long as its modules are in `/lib/modules`:

```console runnable
$ vm run 'cd /tmp; mkinitramfs -o /tmp/initrd-mine 7.0.14-mine 2>&1 | grep -v "^W:" | head -n 2; ls -l /tmp/initrd-mine | cut -d" " -f5; lsinitramfs /tmp/initrd-mine | grep -c "^usr/lib/modules/7.0.14-mine"'
cat: /var/tmp/mkinitramfs_jiFPHk/lib/modules/7.0.14-mine/modules.builtin: No such file or directory
depmod: WARNING: could not open modules.order at /var/tmp/mkinitramfs_jiFPHk/lib/modules/7.0.14-mine: No such file or directory
29516957
12
```

`mkinitramfs` misses the same files, and says so, then goes on. The image is about 28 MB, and 12 of its entries are under this kernel's module folder. So in the normal order of things, the steps for a new kernel are: `make modules_install`, then `make install`, which runs this for you, then reboot. The boot module's lesson on the initramfs has the rest.

## Modules from outside the tree

A module that is not in the kernel's source, such as a vendor's driver, is built against a kernel's headers. Its `Makefile` is short, and asks the kernel's own build to do the work. Boot the distribution's kernel again, as that is what the headers are for:

```console runnable
$ vm stop

$ vm run 'mkdir -p /usr/src/hello-1.0; printf "%s\n" "#include <linux/module.h>" "static int __init hello_init(void) { pr_info(\"hello: loaded\\n\"); return 0; }" "static void __exit hello_exit(void) { pr_info(\"hello: unloaded\\n\"); }" "module_init(hello_init);" "module_exit(hello_exit);" "MODULE_LICENSE(\"GPL\");" > /usr/src/hello-1.0/hello.c; echo "obj-m := hello.o" > /usr/src/hello-1.0/Makefile; cat /usr/src/hello-1.0/hello.c'
#include <linux/module.h>
static int __init hello_init(void) { pr_info("hello: loaded\n"); return 0; }
static void __exit hello_exit(void) { pr_info("hello: unloaded\n"); }
module_init(hello_init);
module_exit(hello_exit);
MODULE_LICENSE("GPL");

$ vm run 'cd /usr/src/hello-1.0; make -s -C /lib/modules/$(uname -r)/build M=$PWD modules 2>&1 | tail -n 1; ls *.ko; modinfo -F vermagic hello.ko; insmod hello.ko; dmesg | tail -n 2 | cut -d"]" -f2; rmmod hello; make -s -C /lib/modules/$(uname -r)/build M=$PWD clean'
Skipping BTF generation for hello.ko due to unavailability of vmlinux
hello.ko
7.0.0-43-generic SMP preempt mod_unload modversions
 hello: module verification failed: signature and/or required key missing - tainting kernel
 hello: loaded
```

`make -C …/build M=$PWD modules` goes into the headers' tree, and comes back to compile this folder. The one line it prints is about **BTF**, a description of the module's types that BPF tools read. It is built from the kernel's own `vmlinux` file, which Ubuntu's headers leave out, and the module works without it. The kernel's line, `module verification failed`, says the module has no signature. Ubuntu signs its own modules, and this kernel checks, but only warns: it loads the module and marks itself **tainted**, which the troubleshooting lesson reads. With Secure Boot on, it would refuse the module. `obj-m := hello.o` says what to build. That `vermagic` line means it fits this kernel and no other. When the distribution moves to `-44`, the module no longer loads, and you would have to build it again.

## dkms

**`dkms`**, Dynamic Kernel Module Support, is what does that again for you: it keeps a module's source, and rebuilds it whenever a new kernel is installed. It needs one more small file, **`dkms.conf`**, next to the source, and the source must be in `/usr/src/NAME-VERSION`:

```console runnable
$ vm run 'printf "%s\n" "PACKAGE_NAME=hello" "PACKAGE_VERSION=1.0" "BUILT_MODULE_NAME[0]=hello" "DEST_MODULE_LOCATION[0]=/updates/dkms" "AUTOINSTALL=yes" > /usr/src/hello-1.0/dkms.conf; dkms add hello/1.0; dkms status'
Creating symlink /var/lib/dkms/hello/1.0/source -> /usr/src/hello-1.0
hello/1.0: added

$ vm run 'dkms build hello/1.0 2>&1 | tail -n 1; dkms status; dkms install hello/1.0 2>&1 | tail -n 1; dkms status'
Signing module /var/lib/dkms/hello/1.0/build/hello.ko
hello/1.0, 7.0.0-43-generic, x86_64: built
Running depmod............ done.
hello/1.0, 7.0.0-43-generic, x86_64: installed

$ vm run 'modinfo -n hello; modprobe hello; lsmod | grep -c hello; modprobe -r hello'
/lib/modules/7.0.0-43-generic/updates/dkms/hello.ko.zst
1
```

`dkms` signed the module as it built it, with a key of its own that it made in `/var/lib/dkms`. With Secure Boot on, that key has to be enrolled with `mokutil --import` before the kernel trusts it. Three states are shown by `dkms status`: **added**, **built**, **installed**. `AUTOINSTALL=yes` is the line that matters. A package hook runs `dkms autoinstall` whenever a kernel is installed, and every module that has this is rebuilt for the new kernel, as long as its headers are there. `dkms remove hello/1.0 --all` undoes it. This is the way the VirtualBox guest drivers and Nvidia's drivers survive an upgrade.

```console runnable
$ vm run 'dkms remove hello/1.0 --all > /dev/null; dkms status | wc -l'
0

$ vm stop; cd; rm -rf ~/lab/kernel
```

```quiz
id: bk-oldconfig
question: "You are moving from 6.12 to 7.0, and want to keep every choice in your old `.config`. What do you run?"
options:
  - "`make mrproper`"
  - "`make defconfig`"
  - text: "Copy the old file to `.config`, then `make oldconfig`, which asks only about options that are new"
    correct: true
  - "`make config`"
explain: "`olddefconfig` does the same and takes the default for each new option, with no questions. `defconfig` throws your choices away, and `mrproper` deletes .config."
```

```quiz
id: bk-mrproper
question: "`make clean` against `make mrproper`?"
options:
  - "They are the same"
  - text: "clean removes built files and keeps `.config`. mrproper removes those and `.config` too"
    correct: true
  - "mrproper only removes modules"
  - "clean also removes the source"
explain: "That is why mrproper is what to run before starting from another configuration, and why copying .config somewhere first matters."
```

```quiz
id: bk-localversion
question: "Why give your kernel a `LOCALVERSION`?"
options:
  - "A kernel will not build without one"
  - text: "It makes the version name different, so its `/lib/modules/` folder and `/boot` files do not overwrite another kernel's"
    correct: true
  - "It enables signing"
  - "It sets the compression"
explain: "Rebuilding a version you are running, under the same name, overwrites the modules you need if the new kernel does not boot."
```

```quiz
id: bk-initramfs
question: "This lesson's kernel booted with no initramfs. Why could it?"
options:
  - "Initramfs is optional on all kernels, with any setup"
  - "`vm boot` supplies one"
  - text: "The disk driver and the filesystem were built in with `=y`, and the root was named so the kernel could find it"
    correct: true
  - "The disk had no partitions"
explain: "An initramfs exists to bring what the kernel needs to find its root: modules, and tools for things such as LVM and LUKS. With all of it built in and a simple root, it is not needed."
```

```quiz
id: bk-dkms
question: "What does `AUTOINSTALL=yes` in `dkms.conf` do?"
options:
  - "Installs the module right now"
  - text: "Has the module rebuilt automatically when a new kernel is installed"
    correct: true
  - "Loads it at every boot"
  - "Installs the module's package dependencies"
explain: "A kernel package's hook calls `dkms autoinstall`. Loading at boot is the job of /etc/modules-load.d, or of the hardware's alias."
```

## The commands

| Command | What it does |
| --- | --- |
| `make defconfig`, `olddefconfig`, `oldconfig`, `menuconfig` | Write `.config` |
| `scripts/config --enable X`, `--module X`, `--set-str X V` | Edit `.config` by name |
| `make -jN`, `bzImage`, `modules` | Build |
| `sudo make modules_install` | Copies modules to `/lib/modules/VERSION/` and runs `depmod` |
| `sudo make install` | Copies the kernel to `/boot`, and calls `installkernel` |
| `make bindeb-pkg`, `make rpm-pkg` | Build packages |
| `make clean`, `make mrproper` | Remove built files, and `.config` as well with the second |
| `make kernelrelease` | Prints the version it will build |
| `mkinitramfs -o FILE VERSION` | Makes an initramfs for a kernel |
| `make -C /lib/modules/$(uname -r)/build M=$PWD modules` | Builds a module from outside the tree |
| `dkms add`, `build`, `install`, `remove`, `status` | Manage a module across kernels |

```mistakes
- **Building as root.** Nothing in `make bzImage` needs it, and a mistake in a big `Makefile` is costly. Only the install steps do.
- **Rebuilding without a new `LOCALVERSION`.** It replaces the modules of the kernel running now.
- **Removing the old kernel straight after the new one boots once.** Keep one known-good kernel, always, and in GRUB's menu.
- **`make mrproper` in a tree with a `.config` you meant to keep.** It deletes it. Copy it first.
- **Unsigned kernels and Secure Boot.** A kernel you built is not signed, and under Secure Boot it will not boot. Either sign it with your own key, as the boot module described, or turn it off.
- **Missing headers for `dkms`.** Without `linux-headers-VERSION`, the rebuild fails during the upgrade, and the module is just missing at the next boot. Read what the kernel package printed.
```

## Practice

The first two tasks take a minute or so. The third builds a real kernel, and needs about 10 minutes.

```task
id: bk-config
title: A config with your choices
goal: |
  In `/home/learner/lab/kernel-cfg/linux-7.0.14`, which the setup has unpacked, make a `.config` for `x86_64` with these choices:

  - Start from `x86_64_defconfig` and add `kvm_guest.config`.
  - The version's local part is `-task`.
  - `DUMMY` is built as a module.
  - `IKCONFIG` and `IKCONFIG_PROC` are built in.
  
  Finish so the file is consistent: `make … olddefconfig`, run on it once more, would change nothing.

  Pass `ARCH=x86_64 CROSS_COMPILE=x86_64-linux-gnu-` to `make` each time.
setup: |
  [ -d /home/learner/lab/kernel-cfg/linux-7.0.14 ] || { mkdir -p /home/learner/lab/kernel-cfg; tar -C /home/learner/lab/kernel-cfg -xf /usr/src/linux-7.0.14.tar.xz; }
  rm -f /home/learner/lab/kernel-cfg/linux-7.0.14/.config
hints:
  - '`make ARCH=x86_64 CROSS_COMPILE=x86_64-linux-gnu- x86_64_defconfig kvm_guest.config`.'
  - '`scripts/config --set-str LOCALVERSION -task --module DUMMY --enable IKCONFIG --enable IKCONFIG_PROC`.'
  - 'Then `make … olddefconfig`, to tidy up.'
checks:
  - name: the file is consistent
    run: |
      cd /home/learner/lab/kernel-cfg/linux-7.0.14 && cp .config /tmp/bk-cfg && make -s ARCH=x86_64 CROSS_COMPILE=x86_64-linux-gnu- KCONFIG_CONFIG=/tmp/bk-cfg olddefconfig > /dev/null 2>&1 && cmp -s .config /tmp/bk-cfg && echo consistent; rm -f /tmp/bk-cfg /tmp/bk-cfg.old
    expect: consistent
    timeout: 120
  - name: the choices
    run: |
      grep -E '^CONFIG_(DUMMY|IKCONFIG|IKCONFIG_PROC|LOCALVERSION|VIRTIO_BLK)=' /home/learner/lab/kernel-cfg/linux-7.0.14/.config | sort
    expect: |
      CONFIG_DUMMY=m
      CONFIG_IKCONFIG=y
      CONFIG_IKCONFIG_PROC=y
      CONFIG_LOCALVERSION="-task"
      CONFIG_VIRTIO_BLK=y
solution: |
  cd /home/learner/lab/kernel-cfg/linux-7.0.14
  make -s ARCH=x86_64 CROSS_COMPILE=x86_64-linux-gnu- x86_64_defconfig kvm_guest.config
  scripts/config --set-str LOCALVERSION -task --module DUMMY --enable IKCONFIG --enable IKCONFIG_PROC
  make -s ARCH=x86_64 CROSS_COMPILE=x86_64-linux-gnu- olddefconfig
  cd
```

```task
id: bk-follow
title: A module that follows the kernel
goal: |
  In the virtual machine, the source of a small module is in `/usr/src/greet-2.0`, with `greet.c` and a `Makefile`. Set it up in `dkms`:

  1. Add a `dkms.conf` beside the source, so that it is rebuilt automatically for each new kernel, and the module lands in `updates/dkms`.
  2. Add, build and install it, so that `dkms status` says `installed`.
  3. Load it.
setup: |
  vm stop
  vm run 'dkms remove greet/2.0 --all > /dev/null 2>&1; rm -rf /usr/src/greet-2.0; mkdir -p /usr/src/greet-2.0; printf "%s\n" "#include <linux/module.h>" "static int __init g_init(void) { pr_info(\"greet: hello\\n\"); return 0; }" "static void __exit g_exit(void) { }" "module_init(g_init);" "module_exit(g_exit);" "MODULE_LICENSE(\"GPL\");" > /usr/src/greet-2.0/greet.c; echo "obj-m := greet.o" > /usr/src/greet-2.0/Makefile'
hints:
  - '`dkms.conf` has lines for `PACKAGE_NAME`, `PACKAGE_VERSION`, `BUILT_MODULE_NAME[0]`, `DEST_MODULE_LOCATION[0]` and `AUTOINSTALL`.'
  - '`dkms add greet/2.0`, then `build`, then `install`.'
  - '`modprobe greet` finds it, once installed.'
checks:
  - name: dkms says it is installed
    run: |
      vm run 'dkms status | cut -d: -f2'
    expect: " installed"
    timeout: 300
  - name: it rebuilds for new kernels
    run: |
      vm run 'grep -cx "AUTOINSTALL=\"\?yes\"\?" /usr/src/greet-2.0/dkms.conf'
    expect: "1"
  - name: the module is in its place, and loaded
    run: |
      vm run 'modinfo -n greet | grep -c /updates/dkms/; lsmod | cut -d" " -f1 | grep -cx greet'
    expect: |
      1
      1
solution: |
  vm run 'printf "%s\n" "PACKAGE_NAME=greet" "PACKAGE_VERSION=2.0" "BUILT_MODULE_NAME[0]=greet" "DEST_MODULE_LOCATION[0]=/updates/dkms" "AUTOINSTALL=yes" > /usr/src/greet-2.0/dkms.conf'
  vm run 'dkms add greet/2.0 && dkms build greet/2.0 && dkms install greet/2.0'
  vm run 'modprobe greet'
```

```task
id: bk-boot
title: Build one, and boot it
goal: |
  Build a kernel from `/home/learner/lab/kernel-boot/linux-7.0.14`, which the setup has unpacked, and boot the virtual machine with it, so that `uname -r` in the machine prints `7.0.14-built`.

  - Use `x86_64_defconfig` and `kvm_guest.config`, with `-built` as the local part of the version.
  - Leave out what this machine has no use for, which also makes the build shorter: turn off `DRM`, `SOUND`, `USB_SUPPORT`, `WIRELESS`, `WLAN`, `NETFILTER` and `NFS_FS`.
  - Boot with `vm boot --kernel FILE --append 'root=/dev/vda1 ro console=ttyS0'`, after `vm stop`.

  The build takes about 9 minutes. The solution starts it in the background, with the boot to follow when it has finished, and the checks wait for it while a build or a boot is still going.
setup: |
  vm stop
  [ -d /home/learner/lab/kernel-boot/linux-7.0.14 ] || { mkdir -p /home/learner/lab/kernel-boot; tar -C /home/learner/lab/kernel-boot -xf /usr/src/linux-7.0.14.tar.xz; }
  rm -f /home/learner/lab/kernel-boot/linux-7.0.14/arch/x86/boot/bzImage /home/learner/lab/kernel-boot/linux-7.0.14/build.log
hints:
  - 'The steps for `.config` are the same as in the lesson: `scripts/config --set-str LOCALVERSION -built`, and `--disable` for each of the seven.'
  - '`make ARCH=x86_64 CROSS_COMPILE=x86_64-linux-gnu- -j4 bzImage` is enough here. No modules are needed for this.'
  - 'The file is `arch/x86/boot/bzImage`.'
checks:
  - name: the kernel is built, with your choices
    run: |
      cd /home/learner/lab/kernel-boot/linux-7.0.14 && timeout 290 sh -c 'until file arch/x86/boot/bzImage 2>/dev/null | grep -q "version 7.0.14-built "; do pgrep -x make > /dev/null || break; sleep 5; done'; file arch/x86/boot/bzImage | grep -o "version [^ ]*"; grep -cE '^CONFIG_(DRM|SOUND|USB_SUPPORT|WIRELESS|WLAN|NETFILTER|NFS_FS)=' .config
    expect: |
      version 7.0.14-built
      0
    wait: 60
    timeout: 300
  - name: the machine runs your kernel
    run: |
      timeout 200 sh -c 'until vm log | grep -q "Linux version 7.0.14-built "; do pgrep -x make > /dev/null || pgrep -f "[v]m boot" > /dev/null || pgrep -f "[q]emu-system" > /dev/null || break; sleep 5; done'; vm run 'uname -r'
    expect: 7.0.14-built
    timeout: 300
  - name: it was given what you said
    run: |
      vm run 'cat /proc/cmdline'
    expect: root=/dev/vda1 ro console=ttyS0
solution: |
  vm stop
  cd /home/learner/lab/kernel-boot/linux-7.0.14
  make -s ARCH=x86_64 CROSS_COMPILE=x86_64-linux-gnu- x86_64_defconfig kvm_guest.config
  scripts/config --set-str LOCALVERSION -built --disable DRM --disable SOUND --disable USB_SUPPORT --disable WIRELESS --disable WLAN --disable NETFILTER --disable NFS_FS
  make -s ARCH=x86_64 CROSS_COMPILE=x86_64-linux-gnu- olddefconfig
  setsid -f sh -c 'make ARCH=x86_64 CROSS_COMPILE=x86_64-linux-gnu- -j4 bzImage > build.log 2>&1 && vm stop && vm boot --kernel arch/x86/boot/bzImage --append "root=/dev/vda1 ro console=ttyS0"; echo "finished: $?" >> build.log'
  timeout 280 sh -c 'until grep -q "^finished:" build.log; do sleep 10; done'
  cd
```
