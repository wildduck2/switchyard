---
id: grub
title: "GRUB"
summary: "The bootloader almost every Linux uses: where its pieces live on the disk, the master boot record, /etc/default/grub and grub-mkconfig, installing it with grub-install, changing a kernel's command line at the menu, booting by hand from the GRUB shell, a password on the menu, and reading GRUB Legacy's menu.lst."
minutes: 45
objectives:
  - Say what is in the master boot record, `/boot`, `/boot/grub` and `/boot/efi`
  - Change GRUB's settings in `/etc/default/grub` and regenerate `grub.cfg` with `grub-mkconfig`
  - Install GRUB on a disk with `grub-install`, for BIOS and UEFI
  - Edit the kernel command line at the menu, for one boot
  - Boot by hand from the GRUB shell with `set root`, `linux`, `initrd` and `boot`
  - Put a password on the menu with `superusers` and `password_pbkdf2`
  - Read GRUB Legacy's `menu.lst` and `grub.conf`
sources:
  - title: "GNU GRUB Manual"
    url: https://www.gnu.org/software/grub/manual/grub/grub.html
  - title: "GRUB Manual: Simple configuration handling"
    url: https://www.gnu.org/software/grub/manual/grub/html_node/Simple-configuration.html
  - title: "grub-install(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/grub-install.8.html
  - title: "grub-mkconfig(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/grub-mkconfig.8.html
  - title: "The kernel's command-line parameters"
    url: https://docs.kernel.org/admin-guide/kernel-parameters.html
resources:
  - title: "GRUB Manual: the command-line and menu entry commands"
    url: https://www.gnu.org/software/grub/manual/grub/html_node/Commands.html
    kind: reference
    note: "Every command the GRUB shell has, when you are at its prompt with nothing else working."
---

## Where GRUB lives

GRUB is a program in pieces, because a BIOS only ever gives it 512 bytes to start with. On this machine's disk, in the order they run under a BIOS:

| Piece | Where | What it does |
| --- | --- | --- |
| `boot.img`, 446 bytes | The disk's first sector, the **master boot record** | Loads the next piece from a fixed sector |
| `core.img`, about 200 kB | The *BIOS boot* partition | Holds the filesystem drivers it needs to read `/boot` |
| Modules, `grub.cfg` | `/boot/grub`, an ordinary folder | The rest of GRUB, the menu, and its settings |

The **MBR** is the disk's sector 0: 446 bytes of code, then a 64-byte partition table, then the two bytes `55 aa`, which tell a BIOS that this sector is bootable. Look at it:

```console runnable
$ vm boot --bios

$ vm run 'dd if=/dev/vda bs=512 count=1 status=none | tail -c 2 | od -An -tx1'
 55 aa

$ vm run 'dd if=/dev/vda bs=512 count=1 status=none | strings | head -n 4'
ZRr=
`|f
\|f1
GRUB
```

So the word `GRUB` is in the first sector of the disk, in the error message it prints if it cannot load the next piece. It does not know anything about files yet. `core.img` is what knows.

Under UEFI, none of this is needed, as the last lesson showed: the firmware reads `grubx64.efi` from the ESP, one complete file, and that is `core.img`'s job. The first sector stays unused. What is in those three locations, then, is the whole of what a machine's boot leaves on a disk:

```console runnable
$ vm run 'ls /boot /boot/grub /boot/efi'
/boot:
System.map-7.0.0-38-generic
System.map-7.0.0-43-generic
config-7.0.0-38-generic
config-7.0.0-43-generic
efi
grub
initrd.img
initrd.img-7.0.0-38-generic
initrd.img-7.0.0-43-generic
initrd.img.old
lost+found
vmlinuz
vmlinuz-7.0.0-38-generic
vmlinuz-7.0.0-43-generic
vmlinuz.old

/boot/efi:
EFI

/boot/grub:
fonts
gfxblacklist.txt
grub.cfg
grubenv
i386-pc
locale
unicode.pf2
x86_64-efi
```

- `/boot` holds, for each kernel the machine has, four files: the kernel itself (`vmlinuz-…`), its initramfs (`initrd.img-…`), its symbol table (`System.map-…`), and the options it was built with (`config-…`). This machine has two kernels, `7.0.0-38`, which the image came with, and `7.0.0-43`, which came in with the packages this course installed on the machine's first boot. The old one is kept, so that a bad update still leaves something that boots.
- `vmlinuz` and `initrd.img` are links to the newest kernel and its initramfs, and `vmlinuz.old` and `initrd.img.old` to the one before. A boot menu, or you at a prompt, can name the link and never need the version.
- `lost+found` is there because `/boot` is a filesystem of its own, on `vda13`, and every ext4 filesystem has one at its top.
- `/boot/grub` is GRUB's own folder: `grub.cfg` is its menu, `i386-pc` and `x86_64-efi` hold its modules for each kind of firmware, `fonts`, `locale` and `unicode.pf2` are for drawing its menu, and `grubenv` is a small file of saved settings.
- `/boot/efi` is the ESP, from the last lesson.

## grub.cfg is generated

GRUB's configuration is `/boot/grub/grub.cfg`, which is a program in GRUB's own scripting language, and on this machine hundreds of lines long:

```console runnable
$ vm run 'wc -l /boot/grub/grub.cfg; head -n 5 /boot/grub/grub.cfg'
261 /boot/grub/grub.cfg
#
# DO NOT EDIT THIS FILE
#
# It is automatically generated by grub-mkconfig using templates
# from /etc/grub.d and settings from /etc/default/grub

$ vm run 'grep -oP "^\s*(menuentry|submenu) \x27[^\x27]*\x27" /boot/grub/grub.cfg'
menuentry 'Ubuntu'
submenu 'Advanced options for Ubuntu'
	menuentry 'Ubuntu, with Linux 7.0.0-43-generic'
	menuentry 'Ubuntu, with Linux 7.0.0-43-generic (recovery mode)'
	menuentry 'Ubuntu, with Linux 7.0.0-38-generic'
	menuentry 'Ubuntu, with Linux 7.0.0-38-generic (recovery mode)'
		menuentry 'UEFI Firmware Settings'
```

That `grep` picks out each entry's title, the text between its first two single quotes, which `\x27` stands for, as the pattern itself is inside single quotes. The menu, then:

- `Ubuntu` boots the newest kernel, and is what a machine with no one at the keyboard boots.
- `Advanced options for Ubuntu` is a submenu, with each kernel twice: normally, and in **recovery mode**, for when the normal entry will not start. A recovery entry's command line has `recovery nomodeset dis_ucode_ldr` in place of the usual words: `nomodeset` keeps the graphics driver from taking over the screen, and `dis_ucode_ldr` skips loading the CPU's microcode, two things an update can break, and `recovery` is the word Ubuntu's own boot scripts look for.
- `UEFI Firmware Settings` is indented further, because it is inside an `if`: `grub.cfg` checks, as it runs, whether GRUB is running on UEFI firmware, and shows that entry only then. It reboots into the firmware's setup screen. Booted through the BIOS, as now, the menu leaves it out.

Do not edit that file: the next kernel update overwrites it. The settings go in `/etc/default/grub` and the scripts in `/etc/grub.d`, and **`grub-mkconfig`** builds `grub.cfg` from them:

```console runnable
$ vm run 'grep -v "^#" /etc/default/grub | grep -v "^$"'
GRUB_DEFAULT=0
GRUB_TIMEOUT_STYLE=hidden
GRUB_TIMEOUT=0
GRUB_DISTRIBUTOR=`( . /etc/os-release && echo ${NAME} )`
GRUB_CMDLINE_LINUX_DEFAULT="quiet splash"
GRUB_CMDLINE_LINUX=""

$ vm run 'ls /etc/grub.d /etc/default/grub.d'
/etc/default/grub.d:
50-cloudimg-settings.cfg
kdump-tools.cfg

/etc/grub.d:
00_header
01_track_initrdless_boot_fallback
05_debian_theme
10_linux
10_linux_zfs
20_linux_xen
30_os-prober
30_uefi-firmware
35_fwupd
40_custom
41_custom
README
```

The settings that matter:

| Setting | What it does |
| --- | --- |
| `GRUB_DEFAULT` | Which entry boots: a number from 0, an entry's title, or `saved` |
| `GRUB_TIMEOUT` | Seconds to wait at the menu, with `0` meaning go at once, and `-1` wait forever |
| `GRUB_TIMEOUT_STYLE` | `menu` to show it, or `hidden` to wait with nothing on the screen until Esc is pressed |
| `GRUB_CMDLINE_LINUX` | Words on the kernel's command line for every entry |
| `GRUB_CMDLINE_LINUX_DEFAULT` | Words for normal entries, but not recovery ones |
| `GRUB_DISABLE_RECOVERY` | `true` leaves out the recovery entries |
| `GRUB_TERMINAL` | Where the menu is drawn: `console` is the screen, `serial` a serial port, and both may be named |
| `GRUB_RECORDFAIL_TIMEOUT` | Ubuntu's own: how long to wait at the menu after a boot that did not finish |

`/etc/default/grub` is a shell script, and so is every file in `/etc/default/grub.d/*.cfg`, which `grub-mkconfig` sources after it, in name order, so a later file's value wins. This cloud image keeps its own settings there:

```console runnable
$ vm run 'grep -v -e "^#" -e "^$" /etc/default/grub.d/*.cfg'
/etc/default/grub.d/50-cloudimg-settings.cfg:GRUB_RECORDFAIL_TIMEOUT=0
/etc/default/grub.d/50-cloudimg-settings.cfg:GRUB_TIMEOUT=0
/etc/default/grub.d/50-cloudimg-settings.cfg:GRUB_CMDLINE_LINUX_DEFAULT="console=tty1 console=ttyS0"
/etc/default/grub.d/50-cloudimg-settings.cfg:GRUB_TERMINAL=console
/etc/default/grub.d/kdump-tools.cfg:GRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT crashkernel=2G-4G:320M,4G-32G:512M,32G-64G:1024M,64G-128G:2048M,128G-:4096M"
```

- `50-cloudimg-settings.cfg` throws away `quiet splash` and puts the kernel's messages on the screen and the serial port, `ttyS0`, since a machine in a cloud has nobody looking at a screen and a log of its serial port is all you get. It also never waits at the menu, even after a failed boot.
- `kdump-tools.cfg` comes from the `kdump-tools` package, and reserves memory for a second kernel to run when the first crashes, a later module's subject. Its line shows the polite way to change a setting that another file made: it *adds* to `$GRUB_CMDLINE_LINUX_DEFAULT`, and keeps what was there.
- `GRUB_TERMINAL=console` draws the menu on the screen only. This machine has no screen, just its serial port, so as it stands the menu would be invisible even if it waited.

Files in `/etc/grub.d` run in order of their numbers, and each writes part of `grub.cfg`: `00_header` the settings and the terminal, `10_linux` an entry for each kernel it finds in `/boot`, `30_os-prober` one for each other operating system on other partitions, `30_uefi-firmware` the firmware entry, and `40_custom` is yours to add entries to.

Change something and rebuild. Make the menu appear for ten seconds on both the screen and the serial port, and add one word to the command line, the polite way:

```console runnable
$ vm run 'printf "%s\n" "GRUB_TIMEOUT=10" "GRUB_TIMEOUT_STYLE=menu" "GRUB_TERMINAL=\"console serial\"" "GRUB_SERIAL_COMMAND=\"serial --unit=0 --speed=115200\"" "GRUB_CMDLINE_LINUX_DEFAULT=\"\$GRUB_CMDLINE_LINUX_DEFAULT quiet\"" > /etc/default/grub.d/90-lesson.cfg; cat /etc/default/grub.d/90-lesson.cfg'
GRUB_TIMEOUT=10
GRUB_TIMEOUT_STYLE=menu
GRUB_TERMINAL="console serial"
GRUB_SERIAL_COMMAND="serial --unit=0 --speed=115200"
GRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT quiet"

$ vm run 'grub-mkconfig -o /boot/grub/grub.cfg 2>&1'
Sourcing file `/etc/default/grub'
Sourcing file `/etc/default/grub.d/50-cloudimg-settings.cfg'
Sourcing file `/etc/default/grub.d/90-lesson.cfg'
Sourcing file `/etc/default/grub.d/kdump-tools.cfg'
Generating grub configuration file ...
Found linux image: /boot/vmlinuz-7.0.0-43-generic
Found initrd image: /boot/initrd.img-7.0.0-43-generic
Found linux image: /boot/vmlinuz-7.0.0-38-generic
Found initrd image: /boot/initrd.img-7.0.0-38-generic
Warning: os-prober will not be executed to detect other bootable partitions.
Systems on them will not be added to the GRUB boot configuration.
Check GRUB_DISABLE_OS_PROBER documentation entry.
Adding boot menu entry for UEFI Firmware Settings ...
done
```

The `\$` keeps the machine's shell from expanding the name inside the double quotes, so that the file has `$GRUB_CMDLINE_LINUX_DEFAULT` in it, for `grub-mkconfig` to expand. Its output says what it read, in order, and what it found: two kernels, each with its initramfs. The warning is about `os-prober`, which looks for other operating systems on other partitions, and which GRUB has left off since version 2.06, as it mounts every partition it finds and puts what it finds there in your menu. `GRUB_DISABLE_OS_PROBER=false` turns it on, for a machine that also boots another system.

Look at the result, one word to a line:

```console runnable
$ vm run 'grep -m1 "^\s*linux\s" /boot/grub/grub.cfg | xargs -n1'
linux
/vmlinuz-7.0.0-43-generic
root=UUID=a9c87573-c170-44a0-8c14-09fcc03a56a9
ro
console=tty1
console=ttyS0
quiet
crashkernel=2G-4G:320M,4G-32G:512M,32G-64G:1024M,64G-128G:2048M,128G-:4096M

$ vm run 'grep -E "^(serial|terminal)" /boot/grub/grub.cfg'
serial --unit=0 --speed=115200
terminal_input console serial
terminal_output console serial
```

`quiet` is after the console words, which `50-` put there, and before `crashkernel=`, which `kdump-tools.cfg` added after `90-lesson.cfg` had run, as a digit sorts before a letter. Had the file said `GRUB_CMDLINE_LINUX_DEFAULT="quiet"`, the console words would be gone, and the next boot would print nothing on the serial port at all. The root is named by its filesystem's UUID, which `10_linux` looked up, so that the line still works if the disk's name changes.

`-o` writes to the real file, and with no `-o` the result is only printed, which is a good way to look before writing. On Debian and Ubuntu, **`update-grub`** is that same line as a one-word script, and kernel packages run it for you. On Red Hat family systems the same program is called `grub2-mkconfig` and its output goes to `/boot/grub2/grub.cfg`, which gives them the name **GRUB 2** for what here is just called GRUB.

## Installing it

`grub-mkconfig` only writes the menu. **`grub-install`** puts the boot code in place, and you run it when a disk is new, or when something has overwritten it:

```console runnable
$ vm run 'grub-install --target=i386-pc /dev/vda'
Installing for i386-pc platform.
Installation finished. No error reported.

$ vm run 'grub-install --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id=ubuntu --no-nvram'
Installing for x86_64-efi platform.
Installation finished. No error reported.
```

- `--target=i386-pc /dev/vda` is the BIOS form. It writes the first sector and the BIOS boot partition. The argument is a whole *disk*, not a partition such as `/dev/vda1`.
- `--target=x86_64-efi` is the UEFI form. It writes `grubx64.efi` to `EFI/ubuntu` on the ESP, and, without `--no-nvram`, adds a boot entry as `efibootmgr` would. Here `--no-nvram` is needed since this boot has no firmware variables.
- `--boot-directory` picks another `/boot`, for when you are installing to a disk other than the one you run from, such as a broken system's disk mounted at `/mnt` from a rescue system: `grub-install --boot-directory=/mnt/boot /dev/vdb`.

Neither writes `grub.cfg`, so a repair is usually the pair: `grub-install`, then `grub-mkconfig`.

## At the menu, for one boot

Reboot, and the ten seconds at the menu are yours. The menu is on the machine's serial port now, so watch it there: `vm console` attaches you to it, where you log in as `root`, whose password here is `root`, and type `reboot`. The menu comes up on that same console:

```console
                             GNU GRUB  version 2.14

 +----------------------------------------------------------------------------+
 |*Ubuntu                                                                     |
 | Advanced options for Ubuntu                                                |
 |                                                                            |
 |                                                                            |
 |                                                                            |
 |                                                                            |
 |                                                                            |
 |                                                                            |
 |                                                                            |
 |                                                                            |
 |                                                                            |
 |                                                                            |
 +----------------------------------------------------------------------------+

      Use the ^ and v keys to select which entry is highlighted.
      Press enter to boot the selected OS, `e' to edit the commands
      before booting or `c' for a command-line.
   The highlighted entry will be executed automatically in 10s.
```

On a serial port GRUB draws its box with `+`, `-` and `|`, since it cannot know which characters the far end can show, and on a screen the same menu has lines. Any key stops the countdown. Press `e` on the entry, and the entry's script appears as text you can edit:

```console
                             GNU GRUB  version 2.14

 +----------------------------------------------------------------------------+
 |setparams 'Ubuntu'                                                          |
 |                                                                            |
 |        recordfail                                                          |
 |        load_video                                                          |
 |        set gfxpayload=$linux_gfx_mode                                      |
 |        insmod gzio                                                         |
 |        if [ x$grub_platform = xxen ]; then insmod xzio; insmod lzopio; fi  |
 |        insmod part_gpt                                                     |
 |        insmod ext2                                                         |
 |        search --no-floppy --fs-uuid --set=root a09eb40e-ee73-47d1-816b-80e\|
 |2c7f3791e                                                                   |
 |        linux        /vmlinuz-7.0.0-43-generic root=UUID=a9c87573-c170-44a0\|v
 +----------------------------------------------------------------------------+

      Minimum Emacs-like screen editing is supported. TAB lists
      completions. Press Ctrl-x or F10 to boot, Ctrl-c or F2 for
      a command-line or ESC to discard edits and return to the GRUB menu.
```

That is the entry from `grub.cfg`, as `10_linux` wrote it. A `\` at the right edge means the line goes on, and the `v` that there is more below. `recordfail` notes in `grubenv` that a boot has begun, and a boot that finishes clears it again, which is how Ubuntu knows a boot failed. `insmod` loads GRUB's own modules, for GPT and ext4. `search --fs-uuid --set=root` finds the partition with that filesystem UUID, `/boot`'s, and makes it the one the paths are on. Then come the `linux` and `initrd` lines.

Move down to the `linux` line with the arrow keys, go to its end, and type a word, such as `systemd.unit=multi-user.target`, or take `quiet` off, and press **Ctrl-x** to boot. That change is for this one boot. Nothing was written to disk, and that is what makes this the safest way to try a kernel option. It is also how you get into a machine with a lost password, as the last lesson of this module shows. The kernel's `/proc/cmdline` afterwards shows what you typed. Ctrl-] leaves `vm console`, and the machine goes on running.

The words you will use most here are few:

| Word | What it does |
| --- | --- |
| `quiet` | Prints fewer kernel messages |
| `single`, or `systemd.unit=rescue.target` | Boots to the rescue target, a root shell |
| `systemd.unit=emergency.target` | Boots to the emergency target, even less started |
| `init=/bin/bash` | Runs a shell as PID 1, in place of systemd |
| `root=/dev/vda1` | Which filesystem is the root |
| `ro`, `rw` | Mount the root read-only or read-write at first |

To pick a kernel for one boot from the running system, instead of being at the menu, use `grub-reboot`, which writes to `grubenv`:

```console runnable
$ vm run 'grep -E "^GRUB_DEFAULT" /etc/default/grub; grub-editenv list'
GRUB_DEFAULT=0

$ vm run 'grub-reboot "Advanced options for Ubuntu>Ubuntu, with Linux 7.0.0-38-generic (recovery mode)"; grub-editenv list'
next_entry=Advanced options for Ubuntu>Ubuntu, with Linux 7.0.0-38-generic (recovery mode)
```

That is `--bootnext` from the last lesson, at GRUB's level: the entry is used once, and then `next_entry` is cleared.

## Booting by hand

Press `c` at the menu instead, and you get GRUB's command line. It has `ls`, `cat` and tab completion, and knows filesystems. It is also what you land on if GRUB cannot find its `grub.cfg`, at a bare `grub>` prompt. Three commands are enough to boot, if you know the files. This is this machine's console, with each of them typed:

```console
                             GNU GRUB  version 2.14

   Minimal BASH-like line editing is supported. For the first word, TAB
   lists possible command completions. Anywhere else TAB lists possible
   device or file completions. To enable less(1)-like paging, "set
   pager=1". ESC at any time exits.


grub> ls
(hd0) (hd0,gpt15) (hd0,gpt14) (hd0,gpt13) (hd0,gpt1)
grub> ls (hd0,gpt13)/
lost+found/ System.map-7.0.0-38-generic config-7.0.0-38-generic grub/ initrd.im
g initrd.img-7.0.0-38-generic initrd.img.old vmlinuz vmlinuz-7.0.0-38-generic v
mlinuz.old efi/ config-7.0.0-43-generic initrd.img-7.0.0-43-generic System.map-
7.0.0-43-generic vmlinuz-7.0.0-43-generic
grub> set root=(hd0,gpt13)
grub> linux /vmlinuz root=UUID=a9c87573-c170-44a0-8c14-09fcc03a56a9 ro console=t
tyS0
grub> initrd /initrd.img
grub> boot
```

- GRUB names disks from 0 and partitions from 1: `(hd0,gpt13)` is `/dev/vda13`. It does not use Linux's names, since no Linux has run yet. `ls` on a partition lists its files, and this one is `/boot`, with `grub/`, the kernels and the links to them.
- `set root=` says which partition the paths are on. That `root` is GRUB's own variable, and nothing to do with the `root=` word on the kernel's line: that word is for the kernel, and names the real root filesystem, here on `vda1`, not `vda13`.
- `linux` loads a kernel and gives it its command line, `initrd` loads the initramfs, and `boot` starts it. Here `linux` takes half a minute and `initrd` a minute, as GRUB reads the disk through the firmware, which is slow in an emulated machine, and seconds on a real one.

The machine that comes up has exactly the words typed, and one more:

```console
$ vm run 'cat /proc/cmdline'
BOOT_IMAGE=/vmlinuz root=UUID=a9c87573-c170-44a0-8c14-09fcc03a56a9 ro console=ttyS0
```

`BOOT_IMAGE=` is GRUB's, the file it loaded. There is no `quiet` and no `crashkernel=`, because nothing from `grub.cfg` ran.

If you see `grub rescue>` instead, GRUB could not even load its modules. That prompt knows only `ls`, `set`, `unset` and `insmod`: find `/boot/grub` with `ls`, then `set prefix=(hd0,gpt13)/grub`, `set root=(hd0,gpt13)`, `insmod normal` and `normal`, and you have the full GRUB back.

## A password on the menu

Anyone at the keyboard can do all of that, `init=/bin/bash` included. A GRUB password stops the editing and the command line. Make a hash of the password first:

```console runnable
$ vm run 'printf "%s\n" secret secret | grub-mkpasswd-pbkdf2 | tail -n 1 | cut -c1-90'
PBKDF2 hash of your password is grub.pbkdf2.sha512.10000.E92818F91DF660A9AFF31DE139B335C75
```

It asks for the password twice, and a pipe answers both. The hash is salted, so it is different every time, and the whole of it, much longer than shown here, goes in a script in `/etc/grub.d`, which `grub-mkconfig` then copies into `grub.cfg`:

```console
#!/bin/sh
# /etc/grub.d/01_password, executable
cat << 'EOF'
set superusers="admin"
password_pbkdf2 admin grub.pbkdf2.sha512.10000.558B8EE855A5...
EOF
```

Once `superusers` is set, `e` and `c` ask for that name and password. So does booting any entry that is not marked `--unrestricted`, and on Ubuntu `10_linux` marks none of them, so a machine with only this would wait at every boot for someone to type it. The usual answer is to add `--unrestricted` to the `CLASS=` line in `/etc/grub.d/10_linux`, so that the entries boot as they are and only changing them needs the password. A password at the menu does not stop someone with a USB stick, which boots another system and reads the disk. Only encrypting the disk does that.

## GRUB Legacy

Old systems run **GRUB Legacy**, version 0.97, with a very different configuration. Exams and old machines still have it, so read one:

```console
# /boot/grub/menu.lst
default=0
timeout=5
title CentOS 6 (2.6.32-754.el6.x86_64)
    root (hd0,0)
    kernel /vmlinuz-2.6.32-754.el6.x86_64 ro root=/dev/sda2 quiet
    initrd /initramfs-2.6.32-754.el6.x86_64.img
```

It differs in four ways:

| | GRUB Legacy | GRUB |
| --- | --- | --- |
| Configuration | `/boot/grub/menu.lst`, on Red Hat systems `/boot/grub/grub.conf` | `/boot/grub/grub.cfg` |
| Written by | You, by hand, directly | `grub-mkconfig` |
| Partitions numbered | From 0: `(hd0,0)` is the first | From 1: `(hd0,1)` is the first |
| Words | `title`, `root`, `kernel`, `initrd` | `menuentry`, `set root`, `linux`, `initrd` |

A kernel update adds a stanza to `menu.lst` directly, and a change you make there takes effect at the next boot, with nothing to regenerate. Its install command is `grub-install` too, or from its own shell `root (hd0,0)` and then `setup (hd0)`.

```quiz
id: gr-mkconfig
question: "You add `quiet` to `GRUB_CMDLINE_LINUX_DEFAULT`, and reboot. `/proc/cmdline` does not have it. What was missed?"
options:
  - text: "`grub-mkconfig -o /boot/grub/grub.cfg`, or `update-grub`: GRUB reads grub.cfg, which is generated from that file"
    correct: true
  - "`grub-install`: GRUB must be installed again after a settings change"
  - "`update-initramfs`: the command line is inside the initramfs"
  - "Nothing: it takes two boots to appear"
explain: "/etc/default/grub is read only by grub-mkconfig. GRUB itself reads only grub.cfg. grub-install puts the boot code in place and leaves the menu alone."
```

```quiz
id: gr-install
question: "`grub-install /dev/vda1` under a BIOS: what is wrong with it?"
options:
  - "It needs `--target=x86_64-efi`"
  - text: "It names a partition, but the BIOS reads the first sector of the disk, so the argument should be the whole disk, `/dev/vda`"
    correct: true
  - "Nothing: this is the normal form"
  - "It must be run before grub-mkconfig"
explain: "The MBR is in the disk's sector 0. A BIOS never looks at a partition's first sector unless something else chain-loads it."
```

```quiz
id: gr-root
question: "At the GRUB prompt, what is the difference between `set root=(hd0,gpt13)` and `root=UUID=a9c87573-…` on the `linux` line?"
options:
  - text: "The first says where GRUB finds its files, here /boot, and the second tells the kernel where the system's root filesystem is"
    correct: true
  - "They are two ways to write the same thing"
  - "The first is for BIOS and the second for UEFI"
  - "The second is ignored if the first is set"
explain: "GRUB's variable `root` is for GRUB. The word `root=` is on the kernel's command line and is read long after GRUB has gone. With a separate /boot they name different partitions."
```

```quiz
id: gr-legacy
question: "On an old system, `/boot/grub/menu.lst` has `root (hd0,0)`. Which partition is that?"
options:
  - text: "The first partition of the first disk: GRUB Legacy counts partitions from 0"
    correct: true
  - "The disk itself, without a partition"
  - "The second partition: it counts from 1"
  - "Whichever partition holds `/`"
explain: "GRUB Legacy numbers disks and partitions from 0. GRUB 2 keeps disks from 0 and counts partitions from 1, so the same partition is (hd0,1) there."
```

## The commands

| Command | What it does |
| --- | --- |
| `grub-mkconfig -o /boot/grub/grub.cfg` | Builds the menu from `/etc/default/grub` and `/etc/grub.d` |
| `update-grub` | The same, on Debian and Ubuntu |
| `grub-install --target=i386-pc DISK` | Installs the BIOS boot code on a disk |
| `grub-install --target=x86_64-efi --efi-directory=/boot/efi` | Installs the UEFI one on the ESP |
| `grub-reboot ENTRY` | Boots that entry next time only |
| `grub-editenv list` | Prints the saved settings in `grubenv` |
| `grub-mkpasswd-pbkdf2` | Makes the hash for a `password_pbkdf2` line |
| `linux`, `initrd`, `boot` | At the GRUB prompt, loads a kernel, an initramfs, and starts it |

```mistakes
- **Editing `grub.cfg` by hand.** It says not to on its first line. The next kernel update replaces it. Change `/etc/default/grub`, and run `grub-mkconfig`.
- **Changing `/etc/default/grub` and rebooting.** Nothing changes until `grub-mkconfig` has run.
- **`grub-install` on a partition.** Under a BIOS it must name the disk. Under UEFI it names `--efi-directory`, and no device.
- **Reading partition numbers across versions.** `(hd0,0)` in GRUB Legacy is `(hd0,1)` in GRUB.
- **Forgetting the keystroke at an edited entry.** Enter does not boot it. Ctrl-x does, and Esc throws the edit away.
- **Replacing a setting another file made.** `GRUB_CMDLINE_LINUX_DEFAULT="quiet"` in a late file throws away the console words an earlier one set. Add to it with `"$GRUB_CMDLINE_LINUX_DEFAULT quiet"`.
- **Removing the only kernel from `/boot` before rebuilding.** `grub.cfg` then names a file that is gone, and you land at a prompt. Keep the old one until the new one has booted.
```

## Practice

These tasks use the virtual machine, booted with its BIOS. Each one's setup stops it first, so the first check boots it again.

```task
id: gr-settings
title: A visible menu and one more word
goal: |
  In the virtual machine, change GRUB's settings so that:

  - The menu is shown (`GRUB_TIMEOUT_STYLE=menu`) for 7 seconds (`GRUB_TIMEOUT=7`).
  - Normal entries' command lines get one more word, `mitigations=auto`, added to the words the image's own settings put there, which stay.
  - `grub.cfg` has been rebuilt, so all of this is in it.

  Put the settings in a new file `/etc/default/grub.d/90-menu.cfg`.
setup: |
  vm stop
hints:
  - 'That folder''s files hold the same `NAME=value` lines as `/etc/default/grub`, and are read after it, in name order.'
  - 'To add to a setting, name it in its own value: `GRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT mitigations=auto"`.'
  - '`vm run ''grub-mkconfig -o /boot/grub/grub.cfg''` rebuilds the menu.'
checks:
  - name: grub.cfg waits 7 seconds at a shown menu
    run: |
      vm run 'grep -c "set timeout_style=menu" /boot/grub/grub.cfg; grep -q "set timeout=7" /boot/grub/grub.cfg && echo seven'
    expect: |
      1
      seven
    timeout: 300
  - name: the first linux line has the new word, and still has the console
    run: |
      vm run 'l=$(grep -m1 "^[[:space:]]*linux[[:space:]]" /boot/grub/grub.cfg); echo "$l" | grep -c " mitigations=auto"; echo "$l" | grep -c " console=ttyS0"'
    expect: |
      1
      1
  - name: the settings are in the file asked for
    run: |
      vm run 'grep -c "^GRUB_TIMEOUT=7" /etc/default/grub.d/90-menu.cfg'
    expect: "1"
solution: |
  vm run 'printf "%s\n" "GRUB_TIMEOUT=7" "GRUB_TIMEOUT_STYLE=menu" "GRUB_CMDLINE_LINUX_DEFAULT=\"\$GRUB_CMDLINE_LINUX_DEFAULT mitigations=auto\"" > /etc/default/grub.d/90-menu.cfg'
  vm run 'grub-mkconfig -o /boot/grub/grub.cfg 2> /dev/null'
```

```task
id: gr-mbr
title: Put the boot code back
goal: |
  Something has overwritten the boot code in this machine's master boot record, so it would not boot again under a BIOS. Put GRUB back before anyone reboots it.

  The running system is fine. The fix must leave the partition table alone, and a machine that would boot.
setup: |
  vm stop
  vm run 'dd if=/dev/zero of=/dev/vda bs=446 count=1 conv=notrunc status=none; sync'
hints:
  - 'The first 446 bytes of the disk are the code, and they are all zero now: `dd if=/dev/vda bs=446 count=1 status=none | od -An -tx1 | sort -u` shows it.'
  - '`grub-install --target=i386-pc` takes the disk, not a partition.'
checks:
  - name: GRUB's code is back in the first sector
    run: |
      vm run 'dd if=/dev/vda bs=446 count=1 status=none | strings | grep -c GRUB'
    expect: "1"
    timeout: 300
  - name: the partition table was not touched
    run: |
      vm run 'dd if=/dev/vda bs=512 count=1 status=none | tail -c 2 | od -An -tx1 | tr -d " "; sfdisk --dump /dev/vda | grep -c "^/dev/vda"'
    expect: |
      55aa
      4
  - name: it boots again from that code
    run: |
      vm run 'dd if=/dev/vda bs=446 count=1 status=none | strings | grep -q GRUB' && vm reboot && vm run 'test -d /boot/grub && echo up'
    expect: up
    timeout: 300
solution: |
  vm run 'grub-install --target=i386-pc /dev/vda'
```

```task
id: gr-next
title: One boot into another entry
goal: |
  Make the next boot, and only the next boot, use the entry called `Ubuntu, with Linux ... (recovery mode)` under `Advanced options for Ubuntu`, without changing `GRUB_DEFAULT` and without rebooting yet.

  Do not edit `grub.cfg`.
setup: |
  vm stop
hints:
  - 'First find the full title: `grep "recovery mode" /boot/grub/grub.cfg` shows it, with the running kernel''s version in it.'
  - 'A submenu and an entry are joined with `>`: `grub-reboot "Advanced options for Ubuntu>TITLE"`.'
checks:
  - name: next_entry names the recovery entry under its submenu
    run: |
      vm run 'grub-editenv list | grep -c "^next_entry=Advanced options for Ubuntu>.*(recovery mode)$"'
    expect: "1"
    timeout: 300
  - name: GRUB_DEFAULT did not change
    run: |
      vm run 'grep "^GRUB_DEFAULT" /etc/default/grub'
    expect: GRUB_DEFAULT=0
solution: |
  vm run 'grub-reboot "Advanced options for Ubuntu>Ubuntu, with Linux $(uname -r) (recovery mode)"'
```
