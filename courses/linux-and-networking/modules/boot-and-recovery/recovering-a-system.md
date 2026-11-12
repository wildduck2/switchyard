---
id: recovering-a-system
title: "Recovering a system"
summary: "Bringing back a machine that will not boot: choosing how far a boot goes, rescue and emergency mode and how sulogin guards them, the login chain of getty and agetty, repairing a broken fstab, resetting a lost root password through init=/bin/bash, reinstalling GRUB from a chroot, and how to find the filesystem to fsck."
minutes: 50
objectives:
  - Choose between `rescue.target`, `emergency.target` and `init=/bin/bash` for a broken machine
  - Say what `sulogin` guards, and how `getty` and `agetty` lead to a login
  - Repair a bad `/etc/fstab` from emergency mode, check it with `findmnt --verify`, and go on with `exit`
  - Reset a lost root password from a boot with `init=/bin/bash`
  - Check a filesystem with `fsck`, and say why it must not be mounted
  - Reinstall GRUB from a chroot, and say how a rescue USB starts the same repair
sources:
  - title: "bootup(7)"
    url: https://man7.org/linux/man-pages/man7/bootup.7.html
  - title: "systemd-sulogin-shell, and the rescue and emergency services"
    url: https://man7.org/linux/man-pages/man7/systemd.special.7.html
  - title: "sulogin(8)"
    url: https://man7.org/linux/man-pages/man8/sulogin.8.html
  - title: "agetty(8)"
    url: https://man7.org/linux/man-pages/man8/agetty.8.html
  - title: "fsck(8)"
    url: https://man7.org/linux/man-pages/man8/fsck.8.html
  - title: "kernel-command-line(7)"
    url: https://man7.org/linux/man-pages/man7/kernel-command-line.7.html
resources:
  - title: "GRUB2 on Ubuntu: boot-repair and reinstalling GRUB"
    url: https://help.ubuntu.com/community/Grub2/Installing
    kind: guide
    note: "The same chroot repair from an install USB, with the variants for BIOS and EFI."
---

## How far should the boot go?

When a machine stops booting, the question is how much of the normal boot you can still use. The boot has stages, as this module's first lesson showed, and you can tell the kernel where to stop:

| Word on the kernel's command line | What you get | Use it when |
| --- | --- | --- |
| `systemd.unit=rescue.target` | Local filesystems mounted, a root shell, no network | A service or config breaks the boot |
| `systemd.unit=emergency.target` | Root read-only, nothing else, a root shell | `/etc/fstab` or a filesystem breaks the boot |
| `init=/bin/bash` | No init at all: the kernel runs a shell as PID 1 | The root password is lost, or systemd itself is broken |
| `break=mount` | A shell in the initramfs | The root will not mount at all |
| Live or install USB | A separate system, with your disk as data | The bootloader is broken, or nothing else works |

Start at the top, and go down the list only if you have to.

These words go on the kernel's command line. On a real machine, you press `e` at GRUB's menu as the GRUB lesson explained, find the line beginning `linux`, add your word to the end of it, and press Ctrl-X:

```console
linux /vmlinuz-7.0.0-38-generic root=LABEL=cloudimg-rootfs ro console=ttyS0 systemd.unit=rescue.target
```

A word typed there lasts for that one boot. The virtual machine does the same without the menu, with `vm boot --append`, which boots its kernel with these words. Everything in this lesson runs from the node. You need `vm log` to read its console and `vm type` to type at it, since during a rescue there may be no SSH at all.

## Rescue mode

Boot to the rescue target:

```console runnable
$ vm shutdown

$ vm boot --no-wait --append 'root=LABEL=cloudimg-rootfs ro console=ttyS0 systemd.unit=rescue.target'

$ until vm log | tail -n 3 | grep -q 'root password for system maintenance'; do sleep 2; done; vm log | tail -n 4 | cut -c1-70
system logs, "systemctl reboot" to reboot, or "exit"
to continue bootup.
Enter root password for system maintenance
(or press Control-D to continue):
```

A shell needs a password even here. That is **`sulogin`**, the "single-user login", which rescue and emergency mode run in front of the shell. Anyone at the keyboard could otherwise reach a root shell by typing one word at GRUB. The password here is `root`, this guest's own, given for this course:

```console runnable
$ vm type root

$ until vm log | tail -n 1 | grep -q '# $'; do sleep 1; done; vm type 'echo =a=; systemctl is-system-running; mount | grep -c " / .*rw"; systemctl list-units --type=service --state=running --no-legend --plain | wc -l; ip -br link | wc -l'

$ sleep 2; until vm log | tail -n 1 | grep -q '# $'; do sleep 1; done; vm log | sed -n '/^=a=$/,$p' | sed 1d | grep -v '^root@'
maintenance
1
5
2
```

The state is `maintenance`, the root is read-write, and only five services run. Now you can read the journal, and edit what is wrong. When you have finished, `exit` goes on to the normal target, as the console said, and `systemctl reboot` starts again.

If the root account has no password, or its password is locked, as on many cloud images, then `sulogin` refuses to give a shell at all: `Cannot open access to console, the root account is locked.` Ubuntu's installer leaves the root account locked. On those machines the next part of this lesson is how you get in, and `SYSTEMD_SULOGIN_FORCE=1` on the kernel's command line opens rescue mode without a password.

## From a terminal to a login

`sulogin` is a special case of something always going on. What puts a login prompt on a terminal in normal use is a chain of programs, and it is worth seeing where one could break:

1. `systemd` starts a **`getty`** per terminal, from `getty@tty1.service` and `serial-getty@ttyS0.service`.
2. `getty` opens the terminal and prints `login:`. On Linux the program is nearly always **`agetty`**, the "alternative getty", which also handles serial lines' speeds.
3. It `exec`s `login`, which asks for the password, and checks it through PAM.
4. `login` starts your shell, and when that exits, `systemd` starts a new `getty`.

```console runnable
$ vm type exit

$ vm boot; vm run 'systemctl list-units --no-legend --plain "*getty*" | cut -d" " -f1; ps -C agetty -o args=; readlink /usr/sbin/getty'
getty@tty1.service
serial-getty@ttyS0.service
system-getty.slice
system-serial\x2dgetty.slice
getty.target
/usr/sbin/agetty --noreset --noclear --issue-file=/etc/issue:/etc/issue.d:/run/issue.d:/usr/lib/issue.d - linux
/usr/sbin/agetty --noreset --noclear --issue-file=/etc/issue:/etc/issue.d:/run/issue.d:/usr/lib/issue.d --keep-baud 115200,57600,38400,9600 - vt220
agetty
```

Here `getty` is a link to `agetty`. `--issue-file` lists where the text above the prompt comes from, `/etc/issue` and three folders. The `-` means the terminal systemd opened for it, on its standard input, the last word is the type of terminal to expect, and the serial line's `--keep-baud` lists the speeds to try. The two slices are where systemd keeps the gettys of each template. When a machine has no login prompt but is otherwise up, this is where you look, and a serial console with no `console=ttyS0` is the common case.

## Emergency mode and a broken fstab

The most common way to break a Linux machine's boot is to add a bad line to `/etc/fstab`. A disk is replaced, or removed, and the line stays. Do it now, to a machine you can throw away:

```console runnable
$ vm run 'echo "/dev/vdz1 /data ext4 defaults 0 2" >> /etc/fstab; mkdir -p /data; tail -n 1 /etc/fstab'
/dev/vdz1 /data ext4 defaults 0 2

$ vm shutdown

$ vm boot --no-wait

$ until vm log | grep -q 'root password for system maintenance'; do sleep 5; done; vm log | grep -E 'TIME|DEPEND|emergency mode|root password' | tail -n 6 | cut -c1-74
[ TIME ] Timed out waiting for device dev-vdz1.device - /dev/vdz1.
[DEPEND] Dependency failed for systemd-fsck…e - File System Check on /de
[DEPEND] Dependency failed for data.mount - /data.
[DEPEND] Dependency failed for local-fs.target - Local File Systems.
You are in emergency mode. After logging in, type "journalctl -xb" to view
Enter root password for system maintenance
```

That took a minute and a half, since systemd will wait 90 seconds for the device, as a disk might still be coming up. Then the `local-fs.target` dependency fails, and the boot lands in emergency mode. It says everything: `/dev/vdz1` was never found, and `/data` depends on it, and so does its check, a `systemd-fsck@` unit whose long name systemd cut short with `…` to fit the console. Go in, and look around:

```console runnable
$ vm type root

$ until vm log | tail -n 1 | grep -q '# $'; do sleep 1; done; vm type 'echo =b=; systemctl is-system-running --wait; findmnt -n -o OPTIONS / | cut -d, -f1; systemctl is-active systemd-remount-fs'

$ sleep 2; until vm log | tail -n 1 | grep -q '# $'; do sleep 1; done; vm log | sed -n '/^=b=$/,$p' | sed 1d | grep -v '^root@' | cut -c1-72
maintenance
rw
active
```

The state is `maintenance`, as in rescue mode. The root is read-write here, and the last line is why: `systemd-remount-fs.service`, which remounts the root with the options in `/etc/fstab`, ran before the `/data` mount failed. How far the boot got decides it. With `systemd.unit=emergency.target` on the command line, or when it is the root's own check that fails, nothing has remounted it, and the root is still read-only, as the kernel's `ro` word mounted it. Then `mount -o remount,rw /` makes it writable. The `-o remount` option changes a mounted filesystem's options, and on a root that is already writable it changes nothing, so it is a safe first step. Then fix the file:

```console runnable
$ vm type 'mount -o remount,rw /'

$ sleep 1; vm type 'echo =c=; sed -i "/^\/dev\/vdz1/d" /etc/fstab; grep -c vdz1 /etc/fstab; systemctl daemon-reload; findmnt --verify 2>&1 | tail -n 1'

$ sleep 2; until vm log | tail -n 1 | grep -q '# $'; do sleep 1; done; vm log | sed -n '/^=c=$/,$p' | sed 1d | grep -v '^root@' | cut -c1-60
0
Success, no errors or warnings detected

$ vm type exit

$ vm boot; vm log | grep -E '^(Reloading system manager|Starting default)' | tail -n 2; vm run 'systemctl is-active local-fs.target; systemctl get-default'
Reloading system manager configuration.
Starting default.target
active
graphical.target
```

Three things to notice:

- `findmnt --verify` reads `/etc/fstab`, and reports what is wrong with it. Run it after every edit of that file, before you reboot. It also notices when systemd is behind the file: run before the reload, its last line is `use 'systemctl daemon-reload' to reload`.
- `systemctl daemon-reload` is needed since systemd generated `data.mount` from the line, and still has it. The program that ran the shell, `systemd-sulogin-shell`, reloads on its way out as well, and that is the first line it printed.
- `exit` goes on with the boot, with no reboot. When the shell exits, `systemd-sulogin-shell` asks systemd for `default.target`, the second line.

Do not type `systemctl default` here, though it is the usual way to reach the normal target. In emergency mode, `systemctl` first talks to `systemd-logind`, which is not running yet, so systemd starts it. That pulls in `sysinit.target`, which conflicts with `emergency.service`, so systemd stops the emergency shell, and the `systemctl` that asked dies with it, before it has asked for the default target. The machine is left with no `getty` and no SSH, and only a power cut gets it back.

The mount options that would have prevented it are `nofail`, which means do not hold up the boot for this one, and `x-systemd.device-timeout=10s`, which shortens the wait. Any filesystem the machine can run without should have `nofail`.

## Checking a filesystem

When a machine stops at a filesystem error, not a missing device, the tool is **`fsck`**. It checks and repairs one filesystem:

```console runnable
$ vm run 'truncate -s 64M /tmp/disk.img; mkfs.ext4 -q /tmp/disk.img; fsck.ext4 -n /tmp/disk.img; echo "fsck says $?"'
e2fsck 1.47.2 (1-Jan-2025)
/tmp/disk.img: clean, 12/16384 files, 2097/16384 blocks
fsck says 0

$ vm run 'debugfs -w -R "clri /lost+found" /tmp/disk.img 2> /dev/null; e2fsck -fy /tmp/disk.img > /tmp/fsck.out 2>&1; echo "fsck says $?"; grep -E "^(Pass|Entry|/lost)" /tmp/fsck.out'
fsck says 1
Pass 1: Checking inodes, blocks, and sizes
Pass 2: Checking directory structure
Entry 'lost+found' in / (2) has deleted/unused inode 11.  Clear? yes
Pass 3: Checking directory connectivity
/lost+found not found.  Create? yes
Pass 4: Checking reference counts
Pass 5: Checking group summary information

$ vm run 'rm /tmp/disk.img'
```

`debugfs -w` edits a filesystem directly, and `clri` cleared the inode of `lost+found`, so the root directory now names an inode that is not in use. `-f` checks even a filesystem marked clean, and `-y` answers yes to every question: `e2fsck` removes the entry, and makes a new `lost+found`, as it needs one for any file it finds with no directory. Its status, 1, says that errors were found and fixed.

The rules for using it, on the root disk as much as any:

- **Never on a mounted filesystem.** A running kernel is changing what `fsck` is reading, and `fsck` changes what the kernel has cached. `-n` says "answer no to everything", which only reads, and even that gives wrong results while it is mounted.
- **The boot usually runs it.** The last field in `fstab` is the order: 1 for the root and 2 for others, and `systemd-fsck@` runs it. For the root, the initramfs does.
- **To check the root,** boot from something else, or add `fsck.mode=force` to the kernel's command line.
- **Exit status is a bitmask.** 0 is clean, 1 means errors were fixed, 2 means reboot, 4 means errors remain.

The next module covers filesystems in much more detail.

## A lost root password

This is the classic trick, and it shows what physical access means. Give the kernel `init=/bin/bash`, and the kernel runs a shell as PID 1, in place of systemd, with no login at all. Nothing is running: there is only the kernel, this shell, and a read-only root.

So lose the password:

```console runnable
$ vm run 'echo "root:$(head -c 32 /dev/urandom | base64)" | chpasswd'

$ vm shutdown

$ vm boot --no-wait --append 'root=LABEL=cloudimg-rootfs ro console=ttyS0 init=/bin/bash'

$ until vm log | tail -n 1 | grep -q 'root@(none)'; do sleep 2; done; vm log | tail -n 2 | cut -c1-70
bash: no job control in this shell
root@(none):/#
```

The `root@(none)` shows that it has no hostname, since nothing has set one yet. There is no job control either, as a process needs a real terminal for that. Now change the password. Here nothing has remounted the root, so it is read-only, as the kernel's `ro` word mounted it, and that has to change first:

```console runnable
$ vm type 'mount -o remount,rw /'

$ sleep 1; vm type 'echo root:rescued | chpasswd; echo "said $?"; sync'

$ sleep 3; vm log | tail -n 3 | grep -v '^root@'
said 0
```

There is one thing about this shell to respect: since it is PID 1, when it exits, the kernel panics. You cannot `systemctl reboot` either, as systemd is not running to be asked. The clean ways out are to run `exec /sbin/init` to continue the boot, or to `sync`, as you did, and cut the power. Do that. `vm shutdown` tries to shut the machine down over SSH, and when there is no SSH, it pulls the plug.

```console runnable
$ vm shutdown

$ vm boot; vm run 'perl -e "@p=getpwnam(q(root)); print crypt(q(rescued),\$p[1]) eq \$p[1] ? qq(matches\n) : qq(differs\n)"'
matches
```

The password was changed. That Perl line tries a password against the stored hash, the same way `login` does.

That is the whole risk with physical access: anyone with the keyboard during boot owns the machine, unless GRUB has a password, as its lesson explained, and even then they can boot a USB, unless the disk is encrypted, as the storage module explains. On Red Hat family systems, where SELinux labels matter, a changed `/etc/shadow` needs relabelling: `touch /.autorelabel` before you leave. The `rd.break` word stops earlier than `init=`, inside the initramfs, with the real root at `/sysroot`.

## A broken bootloader

If GRUB itself is damaged, the machine stops before any kernel can read any word on its command line. So you need another system, to reach your disk from outside. On a real machine that means a USB stick with an install image: pick "Try Ubuntu", or "Rescue a broken system", and you have a shell, with your disk as data.

From there, the repair is a **chroot**. You mount the broken system's root somewhere, and run its own `grub-install` inside it, so the versions match:

```console
# From a live USB: the disk is /dev/vda here, but check with lsblk
$ sudo mount /dev/vda1 /mnt
$ sudo mount /dev/vda13 /mnt/boot
$ sudo mount /dev/vda15 /mnt/boot/efi
$ for d in dev proc sys; do sudo mount --rbind /$d /mnt/$d; done
$ sudo chroot /mnt
# grub-install /dev/vda
# grub-install --target=x86_64-efi --efi-directory=/boot/efi
# grub-mkconfig -o /boot/grub/grub.cfg
# exit
$ sudo umount -R /mnt
```

Those are the same `grub-install` and `grub-mkconfig` as in the GRUB lesson, and the `grub-install` for BIOS writes to a disk, and the EFI one to the ESP. What makes a chroot work is the **bind mounts**: `grub-install` must see `/dev` to find the disk, `/proc` and `/sys` to probe it. Without them, the message is `cannot find a device for /boot/grub`.

You can practise the same chroot in the virtual machine, from inside itself, as the bind mounts and commands are the same. It is a stand-in, as it uses the running system and not a USB's, and the task below says so.

```console runnable
$ vm stop
```

```quiz
id: rs-which
question: "A machine stops with `Dependency failed for local-fs.target`, after a disk was removed. Which is the best place to start the repair?"
options:
  - "`init=/bin/bash`"
  - text: "The emergency mode it has already dropped into: fix /etc/fstab there, and exit to go on"
    correct: true
  - "A live USB"
  - "`break=mount`"
explain: "Start with the least drastic thing that works. The boot has already stopped at a shell with the root available. The others work too, but need more steps, and a reboot."
```

```quiz
id: rs-ro
question: "In emergency mode, your edit of `/etc/fstab` fails with `Read-only file system`. What is the fix?"
options:
  - "`fsck /` first"
  - text: "`mount -o remount,rw /`"
    correct: true
  - "`systemctl rescue`"
  - "Boot from a USB, as the disk has failed"
explain: "Whether the root is still read-only depends on how far the boot got. If `systemd-remount-fs` did not run, it is as the kernel mounted it, read-only, so that a damaged filesystem is not written to. Remounting changes the option on the mount you have."
```

```quiz
id: rs-pid1
question: "After `init=/bin/bash` you finish, and type `exit`. What happens?"
options:
  - "The boot continues"
  - "You get a login prompt"
  - text: "The kernel panics, since PID 1 exited"
    correct: true
  - "The machine reboots cleanly"
explain: "The shell is PID 1, and the kernel cannot run without one. `exec /sbin/init` hands over to systemd instead, and a sync and a power cut also work."
```

```quiz
id: rs-bind
question: "In a chroot from a live USB, `grub-install` says `cannot find a device for /boot/grub`. What was missed?"
options:
  - text: "Bind-mounting /dev, /proc and /sys into the chroot, so that it can see the disks"
    correct: true
  - "Running it with sudo"
  - "Formatting the partition"
  - "`grub-mkconfig` first"
explain: "A chroot changes only what / means. Without those mounts, the tools inside have no /dev to look at, and no /proc to read the mounts from."
```

## The commands

| Command | What it does |
| --- | --- |
| `sulogin` | Asks for root's password in front of a maintenance shell |
| `getty`, `agetty` | Open a terminal and print the login prompt |
| `mount -o remount,rw /` | Makes a read-only root writable |
| `findmnt --verify` | Checks `/etc/fstab` |
| `exit`, in rescue or emergency mode | Leaves the shell, and `systemd-sulogin-shell` starts the normal target |
| `fsck DEVICE`, `fsck -n` | Checks an unmounted filesystem, and repairs it, or only reads |
| `chpasswd` | Sets passwords from `USER:PASSWORD` lines, with no prompts |
| `exec /sbin/init` | Starts the real init from an `init=/bin/bash` shell |
| `mount --rbind`, `chroot` | Prepare a system on disk for repairs from outside |
| `vm boot --append WORDS`, `vm type TEXT`, `vm log` | Boots with these words, types at the console, and reads it |

```mistakes
- **Rebooting before checking your fstab edit.** `findmnt --verify` takes a moment, and a bad line takes a console visit.
- **`fsck` on a mounted root.** It can corrupt what it was meant to repair. Boot from somewhere else, or use `fsck.mode=force`.
- **`exit` from an `init=/bin/bash` shell.** That is a kernel panic. `sync` first, and `exec /sbin/init` or cut the power.
- **Assuming the root is writable.** `init=/bin/bash` and `systemd.unit=emergency.target` leave it read-only. Check with `findmnt -n -o OPTIONS /`, and remount.
- **`systemctl default` in emergency mode.** It stops its own shell before it asks for anything, and leaves no login and no SSH. Type `exit`.
- **Forgetting `sync` in that same shell.** Nothing flushes it for you, and a power cut then loses the change you made.
- **`chroot` without `/dev`, `/proc` and `/sys`.** Many tools fail inside it, with messages that do not say why. Bind-mount them.
- **A forgotten `.autorelabel` under SELinux.** A changed `/etc/shadow` with the wrong label means nobody logs in. See the SELinux lesson.
```

## Practice

Each of these breaks the virtual machine and has you repair it from the outside. Since `vm stop` discards all changes, there is no way to do lasting harm. Watch the time on the first task: a device wait takes a minute and a half.

```task
id: rs-fstab
title: A disk that went away
goal: |
  The virtual machine's `/etc/fstab` has a line for a disk that no longer exists, and the machine will not finish booting.

  From the node, wait for it to reach emergency mode, repair the file by removing only the bad line, and go on with the boot, with no reboot.

  The console's root password is `root`. `vm log` shows the console, and `vm type TEXT` types a line.
setup: |
  vm stop
  vm run 'echo "/dev/vdz1 /data ext4 defaults 0 2" >> /etc/fstab; mkdir -p /data; grep -c vda /etc/fstab > /root/fstab-lines; wc -l < /etc/fstab > /root/fstab-total'
  vm shutdown
  vm boot --no-wait
hints:
  - 'Wait with `until vm log | grep -q "root password for system maintenance"; do sleep 5; done`, and it takes about 90 seconds.'
  - '`vm type root`, then `vm type "mount -o remount,rw /"` in case the root is read-only, and give each a second.'
  - 'Remove it with `sed -i "/vdz1/d" /etc/fstab`, then `systemctl daemon-reload`, and `exit` to go on. Not `systemctl default`, which here stops the shell and goes nowhere.'
checks:
  - name: the machine finished its boot, with no reboot since the bad line
    run: |
      vm run 'journalctl -b --no-pager -o cat _PID=1 | grep -c "Timed out waiting for device dev-vdz1"; systemctl is-active local-fs.target'
    expect: |
      1
      active
    timeout: 300
  - name: only the bad line went
    run: |
      vm run 'grep -c vdz1 /etc/fstab; echo $(( $(cat /root/fstab-total) - 1 - $(wc -l < /etc/fstab) ))'
    expect: |
      0
      0
  - name: the check of the file has nothing to say about that disk
    run: |
      vm run 'findmnt --verify 2>&1 | grep -c vdz1'
    expect: "0"
solution: |
  until vm log | grep -q "root password for system maintenance"; do sleep 5; done
  sleep 1
  vm type root
  until vm log | tail -n 1 | grep -q "# $"; do sleep 1; done
  vm type 'mount -o remount,rw /'
  sleep 2
  vm type 'sed -i "/vdz1/d" /etc/fstab'
  sleep 2
  vm type 'systemctl daemon-reload'
  sleep 2
  vm type exit
```

```task
id: rs-password
title: Nobody knows the root password
goal: |
  Nobody knows the password of the virtual machine's `root` account. Reset it to `rescued`, through a boot with `init=/bin/bash`, and then boot normally.

  From the node, `vm boot --no-wait --append 'WORDS'` boots with those words, which also need `root=LABEL=cloudimg-rootfs ro console=ttyS0`. `vm shutdown` cuts the power on a machine with no SSH.
setup: |
  vm stop
  vm run 'echo "root:$(head -c 32 /dev/urandom | base64)" | chpasswd'
  vm shutdown
hints:
  - '`vm boot` does nothing to a machine that is already running, so `vm shutdown` it first, which keeps its disk. Then wait for the prompt with `until vm log | tail -n 1 | grep -q "root@(none)"; do sleep 2; done`.'
  - 'The root is read-only first: `vm type "mount -o remount,rw /"`.'
  - '`vm type "echo root:rescued | chpasswd; sync"`, then `vm shutdown`, and `vm boot`.'
checks:
  - name: the root password is now rescued
    run: |
      vm run 'perl -e "@p=getpwnam(q(root)); print crypt(q(rescued),\$p[1]) eq \$p[1] ? qq(matches\n) : qq(differs\n)"'
    expect: matches
    timeout: 300
  - name: and it has since booted normally, with systemd
    run: |
      vm run 'ps -p 1 -o comm=; grep -c "init=/bin/bash" /proc/cmdline'
    expect: |
      systemd
      0
solution: |
  vm shutdown
  vm boot --no-wait --append 'root=LABEL=cloudimg-rootfs ro console=ttyS0 init=/bin/bash'
  until vm log | tail -n 1 | grep -q "root@(none)"; do sleep 2; done
  vm type 'mount -o remount,rw /'
  sleep 2
  vm type 'echo root:rescued | chpasswd; sync'
  sleep 3
  vm shutdown
  vm boot
```

```task
id: rs-chroot
title: GRUB, from a chroot
goal: |
  A real repair starts from a USB. This practises the same steps from inside the machine, as the chroot's bind mounts and commands are the same.

  In the virtual machine, as root: mount `/dev/vda1` at `/mnt`, with `/dev/vda13` at `/mnt/boot`, bind `/dev`, `/proc` and `/sys`, and in a chroot of `/mnt`, run `grub-install /dev/vda`, for the BIOS, and `grub-mkconfig`, to write `/boot/grub/grub.cfg`.

  Then unmount it all.
setup: |
  vm stop
  vm run 'cp -a /boot/grub/grub.cfg /root/grub.cfg.old; touch /root/mark; sleep 1; mkdir -p /mnt'
hints:
  - '`mount --bind /dev /mnt/dev`, and the same for `/proc` and `/sys`.'
  - '`chroot /mnt grub-install /dev/vda` runs the one command inside it, and there is no shell to leave.'
  - '`umount -R /mnt` takes it all down, and if it is mounted twice, it says so.'
checks:
  - name: grub.cfg was rebuilt since the setup
    run: |
      vm run 'test /boot/grub/grub.cfg -nt /root/mark && grep -c "^menuentry" /boot/grub/grub.cfg | grep -vx 0 > /dev/null && echo rebuilt'
    expect: rebuilt
    timeout: 300
  - name: GRUB's core is newer too, so grub-install ran
    run: |
      vm run 'test /boot/grub/i386-pc/core.img -nt /root/mark && echo installed'
    expect: installed
  - name: everything under /mnt is unmounted
    run: |
      vm run 'grep -c " /mnt" /proc/mounts'
    expect: "0"
solution: |
  vm run 'mount /dev/vda1 /mnt; mount /dev/vda13 /mnt/boot; for d in dev proc sys; do mount --bind /$d /mnt/$d; done'
  vm run 'chroot /mnt grub-install /dev/vda'
  vm run 'chroot /mnt grub-mkconfig -o /boot/grub/grub.cfg 2> /dev/null'
  vm run 'umount -R /mnt'
```
