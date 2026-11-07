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
-rw-r--r-- 1 root root 71M Nov  7 09:12 /boot/initrd.img-7.0.0-38-generic

$ sudo lsinitramfs /boot/initrd.img-$(uname -r) | wc -l
1642

$ sudo lsinitramfs /boot/initrd.img-$(uname -r) | grep -E '^(init|bin|sbin|lib|etc|scripts|conf|run|usr/bin/kmod)$|/virtio_blk.ko|/ext4.ko|bin/busybox$|sbin/lvm$' | sort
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
usr/lib/modules/7.0.0-38-generic/kernel/drivers/block/virtio_blk.ko.zst
usr/lib/modules/7.0.0-38-generic/kernel/fs/ext4/ext4.ko.zst
usr/sbin/lvm
```

It holds a small Linux: `busybox` for a shell and the common tools, `kmod` to load modules, the `lvm` tools because this machine has them, and over a thousand modules. There is `init` at the top, which the kernel runs, and `scripts`, which that runs in turn.

To read the files themselves, unpack one. `unmkinitramfs` knows the format, which can be several archives one after another, since the CPU's early microcode goes first:

```console runnable
$ mkdir -p ~/boot/ramfs; cd ~/boot/ramfs; sudo unmkinitramfs /boot/initrd.img-$(uname -r) .

$ ls
early  early2  main

$ ls main main/scripts
main:
bin  conf  etc  init  lib  lib64  run  sbin  scripts  usr  var

main/scripts:
functions  init-bottom  init-premount  init-top  local  local-block  local-bottom  local-premount  nfs
```

- `early` and `early2` hold CPU microcode, which the kernel looks for before anything else.
- `main` is the filesystem proper.

An initramfs is a **cpio** archive, usually compressed. That is the format from the last lesson, where `find | cpio -o -H newc | gzip` built a small one by hand. That is all it is.

## What /init does

`main/init` is a shell script of about 300 lines. The main path through it is what any initramfs must do:

```console runnable
$ grep -nE '^(\. /scripts|maybe_break|run_scripts|load_modules|mountroot|exec run-init|mount -t|for x in|.*MODULES|export)|ROOT=|^\s*root=' main/init | cut -c1-74 | sed -n 1,28p
12:mount -t sysfs -o nodev,noexec,nosuid sysfs /sys
13:mount -t proc -o nodev,noexec,nosuid proc /proc
25:mount -t devtmpfs -o nosuid,mode=0755 udev /dev
37:mount -t tmpfs -o "nodev,noexec,nosuid,size=${RUNSIZE:-10%},mode=0755" tmpfs /run
48:export MODPROBE_OPTIONS="-qb"
51:export ROOT=
59:for x in $(cat /proc/cmdline); do
70:		ROOT=${x#root=}
198:maybe_break top
201:run_scripts /scripts/init-top
203:maybe_break modules
206:load_modules
208:maybe_break premount
211:run_scripts /scripts/init-premount
213:maybe_break mount
216:. /scripts/local
218:mountroot
219:log_end_msg
227:maybe_break bottom
230:run_scripts /scripts/init-bottom
258:maybe_break init
265:exec run-init ${drop_caps} "${rootmnt}" "${init}" "$@" <"${CONSOLE}" >"${CONSOLE}" 2>&1
```

Read those lines in order, and they are the entire stage:

1. **Mount `/sys`, `/proc`, `/dev` and `/run`.** Nothing has yet, and a program needs them.
2. **Read `/proc/cmdline`.** The `root=` word goes in `$ROOT`. Other words, such as `init=` or `break=`, are read in the same loop.
3. **`load_modules`** loads what `/conf/modules` lists, and udev, started from `init-top`, loads what the hardware asks for.
4. **`mountroot`** waits for the device in `$ROOT`, checks it with `fsck` if needed, and mounts it read-only on `/root`.
5. **`init-bottom`** scripts clean up. udev stops here.
6. **`run-init`** makes `/root` the new `/`, deletes everything in the old one to free the memory, and `exec`s the real init, keeping PID 1.

So the program the kernel started never exits. It turns into the next program, and systemd's PID is 1 for that reason. `maybe_break` between the steps is the next section's subject.

The folders under `scripts` are where packages hook in: `cryptroot` drops a script in `local-top` to ask for a passphrase, `lvm2` one in `local-block`, and the order those run in is set by their names and dependencies.

## Adding a module, rebuilding

The initramfs is generated. Its settings are in `/etc/initramfs-tools`:

```console runnable
$ ls /etc/initramfs-tools /etc/initramfs-tools/conf.d

/etc/initramfs-tools:
conf.d  hooks  initramfs.conf  modules  scripts  update-initramfs.conf

/etc/initramfs-tools/conf.d:
driver-policy

$ grep -vE '^#|^$' /etc/initramfs-tools/initramfs.conf
MODULES=most
BUSYBOX=auto
COMPRESS=zstd
DEVICE=
NFSROOT=auto
RUNSIZE=10%
FSTYPE=auto

$ cat /etc/initramfs-tools/conf.d/driver-policy
MODULES=dep
```

The setting that matters most is **`MODULES`**, which says which modules go in:

| Value | What goes in |
| --- | --- |
| `most` | Most disk, filesystem and network drivers, so it boots on other hardware too |
| `dep` | Only what this machine appears to need right now |
| `netboot` | What a network root needs |
| `list` | Only what `/etc/initramfs-tools/modules` names |

`/etc/initramfs-tools/modules` is one module name per line, added whichever value is set, and those are also loaded at this stage. Say this machine's root will move to a RAID array, and the RAID driver must be there. Is it now?

```console runnable
$ sudo lsinitramfs /boot/initrd.img-$(uname -r) | grep -c '/raid1.ko'
0

$ echo raid1 | sudo tee -a /etc/initramfs-tools/modules
raid1

$ sudo update-initramfs -u -k $(uname -r) 2>&1 | tail -n 1
update-initramfs: Generating /boot/initrd.img-7.0.0-38-generic

$ sudo lsinitramfs /boot/initrd.img-$(uname -r) | grep '/raid1.ko'
usr/lib/modules/7.0.0-38-generic/kernel/drivers/md/raid1.ko.zst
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
$ sudo mkinitramfs -o ~/boot/try.img -v $(uname -r) 2>&1 | grep -E '^(Adding module.*raid1|Building cpio)' | cut -c1-70
Adding module /lib/modules/7.0.0-38-generic/kernel/drivers/md/raid1.ko.zst
Building cpio /home/learner/boot/try.img.new initramfs

$ sudo chown learner ~/boot/try.img; ls -lh ~/boot/try.img | cut -d" " -f5-
71M Nov  7 10:32 /home/learner/boot/try.img
```

## Stopping inside it

A word on the kernel's command line stops the script at any of those `maybe_break` points, and gives a shell there: `break=top`, `modules`, `premount`, `mount`, `bottom` or `init`. `break` alone is `premount`. This is the first thing to try when a machine will not reach its root: you are in BusyBox, in memory, with the disk's state in front of you.

`vm boot --append` boots with the words you give it, as typing them at GRUB's menu would:

```console runnable
$ exit

$ vm shutdown

$ vm boot --no-wait --append 'root=LABEL=cloudimg-rootfs ro console=ttyS0 break=mount'

$ until vm log | grep -q '(initramfs)'; do sleep 2; done; vm log | tail -n 5
Spawning shell within the initramfs


BusyBox v1.37.0 (Ubuntu 1:1.37.0-6ubuntu4) built-in shell (ash)
Enter 'help' for a list of built-in commands.

(initramfs) 
```

`vm console` attaches you to that prompt to type by hand. `vm type` sends one line, for use in a script, and you read the answer in the log:

```console runnable
$ vm type 'ls /dev/vda*; lsmod | wc -l; echo "ROOT is $ROOT"; mount | grep -c " /root "; ls /root | wc -l'

$ sleep 2; vm log | tail -n 8 | tr -d '\r'
(initramfs) ls /dev/vda*; lsmod | wc -l; echo "ROOT is $ROOT"; mount | grep -c " /root "; ls /root | wc -l
/dev/vda       /dev/vda1      /dev/vda14     /dev/vda15     /dev/vda16
22
ROOT is /dev/disk/by-label/cloudimg-rootfs
0
0
(initramfs) 
```

The disk's device is there, the modules are loaded, and `ROOT` has been read from the command line. The root is not yet mounted on `/root`, because it stopped just before. Leaving the shell resumes the boot:

```console runnable
$ vm type exit

$ until vm log | tail -n 1 | grep -q 'login:'; do sleep 2; done; vm log | tail -n 1
vm login: 
```

## When it cannot find the root

Boot with a `root=` that is wrong, and the failure is the initramfs's, and it says so:

```console runnable
$ vm shutdown

$ vm boot --no-wait --append 'root=LABEL=no-such-disk ro console=ttyS0 rootdelay=3'

$ until vm log | grep -q '(initramfs)'; do sleep 2; done; vm log | tail -n 14 | grep -vE '^$' | cut -c1-72
Begin: Waiting for root file system ... Begin: Running /scripts/local-block ... done.
done.
Gave up waiting for root file system device.  Common problems:
 - Boot args (cat /proc/cmdline)
   - Check rootdelay= (did the system wait long enough?)
 - Missing modules (cat /proc/modules; ls /dev)
ALERT!  LABEL=no-such-disk does not exist.  Dropping to a shell!


BusyBox v1.37.0 (Ubuntu 1:1.37.0-6ubuntu4) built-in shell (ash)
Enter 'help' for a list of built-in commands.

(initramfs) 
```

That message is the whole diagnosis. Either the word on the command line is wrong, or the driver for the disk is not in the initramfs, in which case `ls /dev` shows no disk at all. The kernel itself has a different failure if there is no initramfs at all and it has no driver for the disk, and it cannot give you a shell:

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
question: "You add `raid1` to `/etc/initramfs-tools/modules`, and reboot. `lsinitramfs` still has no raid1. What is missing?"
options:
  - text: "`update-initramfs -u`: that file is read only when an initramfs is built"
    correct: true
  - "`grub-mkconfig`: the initramfs is listed in the menu"
  - "`depmod`: the module is unknown"
  - "`modprobe raid1`: it has to be loaded first"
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
  In the virtual machine, make the running kernel's initramfs in `/boot` contain the module `dm_crypt`, added the way that lasts through later rebuilds.
setup: |
  vm stop
hints:
  - 'One module name per line in `/etc/initramfs-tools/modules`.'
  - '`update-initramfs -u -k "$(uname -r)"`, and then `lsinitramfs` to see it.'
checks:
  - name: the settings name the module
    run: |
      vm run 'grep -cx dm_crypt /etc/initramfs-tools/modules'
    expect: "1"
    timeout: 300
  - name: the initramfs in /boot holds it
    run: |
      vm run 'lsinitramfs /boot/initrd.img-$(uname -r) | grep -c "/dm-crypt.ko"'
    expect: "1"
    timeout: 120
solution: |
  vm run 'echo dm_crypt >> /etc/initramfs-tools/modules'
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
  vm run 'apt-get --version > /dev/null; test -x /usr/bin/xxd || cp /usr/bin/od /usr/bin/xxd; sha256sum /boot/initrd.img-$(uname -r) > /root/before.sum'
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
  - 'The word is `break=mount`.'
  - 'Wait for the prompt with `until vm log | grep -q "(initramfs)"; do sleep 2; done`, before you type. Type `exit` to go on.'
checks:
  - name: the log shows the shell answering with the root's device
    run: |
      vm log | grep -c "^ROOT is /dev/disk/by-label/cloudimg-rootfs"
    expect: "1"
  - name: it stopped because of the break word
    run: |
      vm log | grep -c "Command line:.*break=mount"
    expect: "1"
  - name: and the boot went on to a system that answers
    run: |
      vm run 'systemctl is-system-running --wait > /dev/null; test -d /run/systemd/system && echo up'
    expect: up
    timeout: 300
solution: |
  vm boot --no-wait --append 'root=LABEL=cloudimg-rootfs ro console=ttyS0 break=mount'
  until vm log | grep -q "(initramfs)"; do sleep 2; done
  sleep 1
  vm type 'echo "ROOT is $ROOT"'
  sleep 1
  vm type exit
```
