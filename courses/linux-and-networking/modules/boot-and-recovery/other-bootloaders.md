---
id: other-bootloaders
title: "Other bootloaders"
summary: "When GRUB is the wrong tool: building a bootable ISO with ISOLINUX and booting it, the hybrid and UEFI parts of a disc, EXTLINUX on a disk, booting over the network with PXELINUX and how it picks a configuration file, shim and GRUB for UEFI network clients, and where systemd-boot and U-Boot fit."
minutes: 45
objectives:
  - Say what the SYSLINUX family is, and which of its programs boots what
  - Build a bootable ISO with `isolinux.bin`, `isolinux.cfg` and `xorriso`, and boot it
  - Say what `isohdpfx.bin` and `efiboot.img` add to a disc
  - Install EXTLINUX on a disk
  - Boot over the network with `pxelinux.0`, and predict which file in `pxelinux.cfg/` a client reads
  - Say how `uefi/shim.efi` and `uefi/grubx64.efi` serve UEFI clients, and where `systemd-boot` and U-Boot fit
sources:
  - title: "The Syslinux Project wiki"
    url: https://wiki.syslinux.org/wiki/index.php?title=The_Syslinux_Project
  - title: "Syslinux wiki: PXELINUX"
    url: https://wiki.syslinux.org/wiki/index.php?title=PXELINUX
  - title: "Syslinux wiki: ISOLINUX"
    url: https://wiki.syslinux.org/wiki/index.php?title=ISOLINUX
  - title: "xorriso(1)"
    url: https://www.gnu.org/software/xorriso/man_1_xorriso.html
  - title: "systemd-boot(7)"
    url: https://man7.org/linux/man-pages/man7/systemd-boot.7.html
  - title: "The U-Boot documentation"
    url: https://docs.u-boot.org/en/latest/
resources:
  - title: "Ubuntu Server: netboot install"
    url: https://ubuntu.com/server/docs/how-to-netboot-the-server-installer-on-amd64
    kind: guide
    note: "A complete real example of the UEFI network path, with shim and GRUB over TFTP."
---

## A family of small bootloaders

GRUB is large, because it can read almost any filesystem and script almost anything. Installation media and network boots need less: boot this kernel from this disc. **SYSLINUX** is a family of small bootloaders for that, with one program per kind of medium, all reading the same simple configuration:

| Program | Boots from | Configuration file |
| --- | --- | --- |
| `syslinux` | FAT, a USB stick or a floppy | `syslinux.cfg` |
| `isolinux` | An ISO 9660 CD or disc image | `isolinux.cfg` |
| `extlinux` | ext2, ext3, ext4, Btrfs, XFS | `extlinux.conf` |
| `pxelinux` | The network | A file in `pxelinux.cfg/` |

This lesson runs in the virtual machine, which has them installed. Go in:

```console runnable
$ vm

$ ls /usr/lib/ISOLINUX /usr/lib/PXELINUX /usr/lib/SYSLINUX /usr/lib/syslinux/mbr
/usr/lib/ISOLINUX:
isohdpfx.bin  isohdpfx_c.bin  isohdpfx_f.bin  isohdppx.bin  isohdppx_c.bin  isohdppx_f.bin  isolinux.bin  isolinux-debug.bin

/usr/lib/PXELINUX:
gpxelinux.0  lpxelinux.0  pxelinux.0

/usr/lib/SYSLINUX:
mbr.bin

/usr/lib/syslinux/mbr:
altmbr.bin  altmbr_c.bin  altmbr_f.bin  gptmbr.bin  gptmbr_c.bin  gptmbr_f.bin  isohdpfx.bin  isohdppx.bin  mbr.bin  mbr_c.bin  mbr_f.bin
```

Every command below runs in the machine, until the next `exit`.

## Something small to boot

A boot needs a kernel and something for it to run. The running kernel will do, and the something can be one small initramfs that prints a line and waits. It is built from BusyBox, a single program that is a whole small system:

```sh runnable
mkdir -p ~/boot/payload/bin ~/boot/iso/isolinux; cd ~/boot
cp /bin/busybox payload/bin/busybox
ln -sf busybox payload/bin/sh
cat > payload/init <<'S'
#!/bin/sh
/bin/busybox mount -t proc proc /proc 2>/dev/null
echo "the ISO's small system is running"
echo "kernel command line: $(/bin/busybox cat /proc/cmdline)"
exec /bin/sh
S
chmod 755 payload/init
mkdir -p payload/proc
( cd payload && find . | cpio -o -H newc --quiet | gzip -1 ) > iso/isolinux/small.img
sudo cp /boot/vmlinuz-$(uname -r) iso/isolinux/vmlinuz
sudo chmod 644 iso/isolinux/vmlinuz
```

That `cpio` line is the entire format of an initramfs, and the lesson after this one opens up a real one.

## ISOLINUX

A disc needs two files of ISOLINUX's beside the kernel, and a configuration:

```sh runnable
cd ~/boot
cp /usr/lib/ISOLINUX/isolinux.bin iso/isolinux/
cp /usr/lib/syslinux/modules/bios/ldlinux.c32 iso/isolinux/
cat > iso/isolinux/isolinux.cfg <<'C'
SERIAL 0 115200
PROMPT 0
TIMEOUT 10
DEFAULT small
LABEL small
  KERNEL vmlinuz
  INITRD small.img
  APPEND console=ttyS0 from=isolinux
C
```

- **`isolinux.bin`** is the bootloader. The firmware's *El Torito* support, the CD boot standard, loads it from the disc.
- `ldlinux.c32` is the rest of it, a module any SYSLINUX program needs since version 5.
- **`isolinux.cfg`** is the menu. `SERIAL` sends its output to the first serial port, `DEFAULT` is what to boot, `PROMPT 0` means do not wait for a choice, and each `LABEL` has a `KERNEL`, an `INITRD` and an `APPEND` of words for the command line. It looks in `/boot/isolinux/`, `/isolinux/` and `/` for this file.

Then make the disc. `xorriso -as mkisofs` is the modern tool, and takes the options of the old `mkisofs`:

```console runnable
$ cd ~/boot; xorriso -as mkisofs -quiet -o small.iso -b isolinux/isolinux.bin -c isolinux/boot.cat -no-emul-boot -boot-load-size 4 -boot-info-table iso 2>&1 | tail -n 1

$ ls -l small.iso | cut -d" " -f5-
33783808 Nov  7 10:12 small.iso

$ xorriso -indev small.iso -report_el_torito plain 2>/dev/null | grep -E "^El Torito (boot img|img path|cat path)"
El Torito cat path : /isolinux/boot.cat
El Torito boot img :   1  BIOS  y   none  0x0000  0x00      4         51
El Torito img path :   1  /isolinux/isolinux.bin
```

The options are the El Torito boot record:

| Option | What it does |
| --- | --- |
| `-b isolinux/isolinux.bin` | The file the firmware loads, relative to the tree |
| `-c isolinux/boot.cat` | Where to put the boot catalog, which `xorriso` makes |
| `-no-emul-boot` | Load it as it is, and do not pretend to be a floppy |
| `-boot-load-size 4` | Load 4 sectors of 512 bytes to begin with, which is what ISOLINUX expects |
| `-boot-info-table` | Write the disc's layout into the file, as ISOLINUX needs to find itself |

Now boot it. The disc is inside the machine, and the machine has to reboot from it, so copy it out, then power on from it:

```console runnable
$ exit

$ mkdir -p ~/lab/boot; vm run 'cat /home/learner/boot/small.iso' > ~/lab/boot/small.iso

$ vm shutdown

$ vm boot --no-wait --cdrom ~/lab/boot/small.iso

$ until vm log | grep -q "small system"; do sleep 2; done; vm log | grep -E "^ISOLINUX|Booting from|small system|^kernel command"
Booting from DVD/CD...
ISOLINUX 6.04 EDD 6.04-pre1  Copyright (C) 1994-2015 H. Peter Anvin et al
the ISO's small system is running
kernel command line: console=ttyS0 from=isolinux
```

Every part of that went as you configured it. The firmware loaded `isolinux.bin`, that read `isolinux.cfg`, and the kernel got the `APPEND` words. The machine's own disk was never touched.

```console runnable
$ vm shutdown; vm boot
```

## A disc that is also a disk, and also UEFI

That ISO boots from a CD under a BIOS. Real distribution images do more, with two more files:

- **`isohdpfx.bin`** is a master boot record to put at the start of the image, so that the same file also boots when written to a USB stick. A firmware sees a disk with a first sector, instead of a disc. That is called a *hybrid* ISO.
- **`efiboot.img`** is a small FAT filesystem image, stored as a file on the disc, and holds `EFI/BOOT/BOOTX64.EFI`. El Torito can list a second boot image, and a UEFI firmware picks the EFI one and reads the FAT inside it, since UEFI's firmware reads FAT, not ISO 9660.

A complete hybrid, BIOS and UEFI image is made with this command, and every distribution's build has a form of it:

```console
$ xorriso -as mkisofs -o full.iso \
    -isohybrid-mbr /usr/lib/ISOLINUX/isohdpfx.bin \
    -b isolinux/isolinux.bin -c isolinux/boot.cat \
    -no-emul-boot -boot-load-size 4 -boot-info-table \
    -eltorito-alt-boot -e boot/efiboot.img -no-emul-boot -isohybrid-gpt-basdat \
    iso
```

The new options: `-isohybrid-mbr` writes that first sector, `-eltorito-alt-boot` begins the second boot image, `-e` names `efiboot.img` as an EFI one, and `-isohybrid-gpt-basdat` makes the FAT image findable as a partition when the file is written to a disk.

## EXTLINUX

**EXTLINUX** is the same thing for a disk with a Linux filesystem, a simple choice for a small machine where GRUB's scripting is not needed. Give the machine a blank second disk:

```console runnable
$ vm shutdown; vm boot --disk ext:64M

$ vm run 'parted -s /dev/vdb mklabel msdos mkpart primary ext4 1MiB 100% set 1 boot on; mkfs.ext4 -q /dev/vdb1; mkdir -p /mnt/e; mount /dev/vdb1 /mnt/e; mkdir /mnt/e/extlinux; extlinux --install /mnt/e/extlinux'
/mnt/e/extlinux is device /dev/vdb1

$ vm run 'printf "%s\n" "DEFAULT linux" "LABEL linux" "  KERNEL /vmlinuz" "  INITRD /initrd.img" "  APPEND root=/dev/vda1 ro" > /mnt/e/extlinux/extlinux.conf; ls -A /mnt/e/extlinux'
extlinux.conf  ldlinux.c32  ldlinux.sys

$ vm run 'dd if=/usr/lib/syslinux/mbr/mbr.bin of=/dev/vdb bs=440 count=1 conv=notrunc status=none; dd if=/dev/vdb bs=512 count=1 status=none | strings | head -n 3; umount /mnt/e'
Missing operating system.
Operating system load error.
Multiple active partitions.
```

Two parts make that bootable, and they are the two stages from the GRUB lesson:

1. `extlinux --install DIR` writes `ldlinux.sys` into the folder, and its boot code into the partition's first sector. It takes the folder, on a mounted filesystem, not a device.
2. `mbr.bin` is a plain MBR of 440 bytes, leaving the partition table alone. All it does is find the partition with the *boot* flag, which `parted` set, and run that partition's first sector. Those error strings are its entire vocabulary.

## PXELINUX: booting over the network

A machine with no disk at all can still boot, if its network card has a **PXE** ROM, as the iPXE line in the first lesson's log showed. The sequence is:

1. The firmware asks for an address by DHCP. The answer also carries a server and a file name.
2. It fetches that file by **TFTP**, a very simple file transfer, and runs it.
3. If the file is **`pxelinux.0`**, it then fetches its own configuration, a kernel and an initramfs, by TFTP too.

So PXE needs a DHCP server and a TFTP server. QEMU's own user network has both built in, and `vm boot --pxe FOLDER` serves that folder. Fill one on the node, from files in the machine:

```sh runnable
mkdir -p ~/lab/boot/tftp/pxelinux.cfg; cd ~/lab/boot/tftp
vm run 'cat /usr/lib/PXELINUX/pxelinux.0' > pxelinux.0
vm run 'cat /usr/lib/syslinux/modules/bios/ldlinux.c32' > ldlinux.c32
vm run 'cat /home/learner/boot/iso/isolinux/vmlinuz' > vmlinuz
vm run 'cat /home/learner/boot/iso/isolinux/small.img' > small.img
printf '%s\n' 'SERIAL 0 115200' 'PROMPT 0' 'DEFAULT small' 'LABEL small' '  KERNEL vmlinuz' '  INITRD small.img' '  APPEND console=ttyS0 from=network' > pxelinux.cfg/default
```

```console runnable
$ vm shutdown; vm boot --no-wait --pxe ~/lab/boot/tftp

$ until vm log | grep -q "small system"; do sleep 2; done; vm log | grep -E "^PXELINUX|^PXE entry|^!PXE|^My IP|^Trying to load|small system|^kernel command" | cut -c1-70
PXELINUX 6.04 PXE 6.04-pre1  Copyright (C) 1994-2015 H. Peter Anvin et al
My IP address seems to be 0A00020F 10.0.2.15
ip=10.0.2.15:10.0.2.2:10.0.2.2:255.255.255.0
BOOTIF=01-52-54-00-12-34-56
SYSUUID=a0d7b4c0-1234-5678-9abc-def012345678
Trying to load: pxelinux.cfg/a0d7b4c0-1234-5678-9abc-def012345678
Trying to load: pxelinux.cfg/01-52-54-00-12-34-56
Trying to load: pxelinux.cfg/0A00020F
Trying to load: pxelinux.cfg/0A00020
Trying to load: pxelinux.cfg/0A0002
Trying to load: pxelinux.cfg/0A000
Trying to load: pxelinux.cfg/0A00
Trying to load: pxelinux.cfg/0A0
Trying to load: pxelinux.cfg/0A
Trying to load: pxelinux.cfg/0
Trying to load: pxelinux.cfg/default
the ISO's small system is running
kernel command line: console=ttyS0 from=network BOOTIF=01-52-54-00-12-34-56
```

That list is the most useful thing in this lesson. **`pxelinux.cfg/`** is a folder with one file per machine or group of machines, and PXELINUX asks for names in this order, using the first it can fetch:

1. Its UUID, from the firmware.
2. `01-` and its MAC address in lower case with dashes, the `01` being Ethernet's hardware type.
3. Its IP address in **upper-case hex**: 10.0.2.15 is `0A 00 02 0F`.
4. That hex with a digit removed from the end, again and again: `0A00020`, `0A0002` and so on. Every step is a wider network. `0A0002` is every machine in 10.0.2.0/24 at once.
5. `default`.

So one machine gets its own file by its MAC, a whole subnet by a shortened hex prefix, and everything else by `default`, and that is how a rack is set up to boot one image while its database server boots another.

## UEFI network clients

`pxelinux.0` is BIOS code, and a UEFI firmware cannot run it. A UEFI client gets a different file, and a DHCP server decides by the client's *architecture*, in DHCP option 93:

| Client | Option 93 | File the DHCP server names |
| --- | --- | --- |
| BIOS | 0 | `pxelinux.0` |
| UEFI x86_64 | 7 | `uefi/shim.efi` |

With Secure Boot in the way, that UEFI file is **`uefi/shim.efi`**, and it then fetches **`uefi/grubx64.efi`** from beside it, exactly the signed chain from the firmware lesson, only over TFTP. That GRUB reads a `grub.cfg` from the server too, and fetches a kernel with its `linux` command. The folder on a TFTP server that serves both looks like this:

```console
tftp/
├── pxelinux.0
├── ldlinux.c32
├── pxelinux.cfg/
│   └── default
├── uefi/
│   ├── shim.efi
│   ├── grubx64.efi
│   └── grub/grub.cfg
├── vmlinuz
└── initrd.img
```

A DHCP configuration for that split is a matter of a few lines, which the DHCP lesson writes, and dnsmasq, which does both DHCP and TFTP, is the shortest way to run it.

## systemd-boot and U-Boot

Two more bootloaders are worth recognising:

- **systemd-boot** is a small UEFI-only bootloader that ships with systemd. It has no scripting at all: it reads one small file per boot entry from `loader/entries/` on the ESP, as the *Boot Loader Specification* defines, and `bootctl` manages it. It has no BIOS version, and it never reads anything but the ESP, so the kernels have to be there too. Fedora and Arch offer it, and so does Ubuntu.

  ```console
  # /boot/efi/loader/entries/ubuntu.conf
  title   Ubuntu
  linux   /vmlinuz-7.0.0-38-generic
  initrd  /initrd.img-7.0.0-38-generic
  options root=LABEL=cloudimg-rootfs ro
  ```

- **U-Boot** is the bootloader of embedded boards: most Arm and RISC-V single-board machines with no BIOS or UEFI. It lives in flash or on an SD card's first sectors, runs its own command line from a serial console, and loads a kernel with commands such as `fatload` and `booti`. On those boards, it also does the firmware's job of setting up memory.

```quiz
id: ob-order
question: "A PXE client has MAC 52:54:00:aa:bb:cc and IP 192.168.1.20. `pxelinux.cfg/` holds `default`, `C0A801` and `01-52-54-00-aa-bb-cc`. Which does it read?"
options:
  - text: "`01-52-54-00-aa-bb-cc`: the MAC comes before any IP form"
    correct: true
  - "`C0A801`: the most specific one that matches its network"
  - "`default`: it has no file by its IP"
  - "All three, in order, the later overriding the earlier"
explain: "The order is UUID, then 01-MAC, then the IP in hex and shortened forms, then default. It uses the first it can fetch, and none after it."
```

```quiz
id: ob-hex
question: "Which file makes every machine in 10.0.2.0/24 use one configuration?"
options:
  - "`10.0.2`"
  - text: "`0A0002`"
    correct: true
  - "`0a0002`"
  - "`0A00020F`"
explain: "The IP is in upper-case hex: 10 is 0A, 0 is 00, 2 is 02. Each of those shortened forms is tried, so the first six digits match the whole /24. Lower case would not be tried."
```

```quiz
id: ob-efiboot
question: "Why does a UEFI-bootable ISO hold `efiboot.img`, a FAT image, as a file?"
options:
  - "To save space on the disc"
  - text: "UEFI firmware reads FAT rather than ISO 9660, so the disc carries a small FAT filesystem that holds EFI/BOOT/BOOTX64.EFI"
    correct: true
  - "It is the kernel's image"
  - "It is the MBR for USB sticks"
explain: "El Torito points the firmware at that image, and it reads the EFI executable from the FAT inside. isohdpfx.bin is the other addition, the one for USB sticks under a BIOS."
```

```quiz
id: ob-efi-client
question: "A UEFI machine's network boot fails because DHCP gives it `pxelinux.0`. Why?"
options:
  - "TFTP cannot serve UEFI clients"
  - text: "pxelinux.0 is BIOS code; a UEFI client must be given an EFI file, such as uefi/shim.efi, chosen by DHCP from option 93"
    correct: true
  - "pxelinux.cfg/ has no file for its MAC"
  - "UEFI needs Secure Boot on for network booting"
explain: "A DHCP server looks at the client's architecture in option 93 and names a file that client can run."
```

## The commands

| Command | What it does |
| --- | --- |
| `vm boot --cdrom ISO` | Boots the machine from a disc image |
| `vm boot --pxe FOLDER` | Boots it from the network, serving that folder by TFTP |
| `xorriso -as mkisofs -b … -c … -no-emul-boot -boot-load-size 4 -boot-info-table DIR` | Makes a bootable ISO |
| `xorriso -indev ISO -report_el_torito plain` | Shows a disc's boot records |
| `extlinux --install DIR` | Installs EXTLINUX into a folder on a mounted filesystem |
| `dd if=mbr.bin of=DISK bs=440 count=1 conv=notrunc` | Writes a plain MBR, leaving the partition table |
| `bootctl status` | Shows systemd-boot's state and entries |

```mistakes
- **Leaving out `ldlinux.c32`.** Since version 5 no SYSLINUX program boots without it. The message is `Failed to load ldlinux.c32`.
- **`dd`-ing `mbr.bin` with a size of 512.** That overwrites the partition table. Use `bs=440 count=1`.
- **Forgetting the boot flag with `mbr.bin`.** The MBR looks for an active partition, and prints `Missing operating system` without one.
- **Lower-case hex in `pxelinux.cfg/`.** IP-named files are upper case, and TFTP servers are usually case-sensitive. The MAC form is lower case.
- **Serving `pxelinux.0` to UEFI clients.** They cannot run it. Have DHCP pick the file by option 93.
- **Thinking `systemd-boot` reads `/boot`.** It reads only the ESP. A kernel it boots has to be on that FAT partition.
```

## Practice

The first task needs only files on the node. The second builds a disc in the virtual machine, whose first check can take a couple of minutes.

```task
id: ob-pxe
title: A rack of three kinds of machine
goal: |
  In `~/lab/boot/rack/pxelinux.cfg/`, on the node, make three configuration files, so that:

  - The machine with MAC `52:54:00:de:ad:01` boots the label `db`.
  - Every other machine in `192.168.40.0/24` boots the label `web`.
  - Everything else boots the label `rescue`.

  Each file needs just one line, `DEFAULT` and the label, such as `DEFAULT web`. Name the files so that PXELINUX finds the right one for each machine.
setup: |
  rm -rf /home/learner/lab/boot/rack
  mkdir -p /home/learner/lab/boot/rack/pxelinux.cfg
hints:
  - 'A MAC file starts `01-`, with lower-case hex and dashes between the bytes.'
  - '192 is C0, 168 is A8, and 40 is 28. The /24 is the first six hex digits, in upper case.'
checks:
  - name: the machine's own file, by MAC, boots db
    run: cat /home/learner/lab/boot/rack/pxelinux.cfg/01-52-54-00-de-ad-01
    expect: DEFAULT db
  - name: the subnet's file boots web
    run: cat /home/learner/lab/boot/rack/pxelinux.cfg/C0A828
    expect: DEFAULT web
  - name: default boots rescue
    run: cat /home/learner/lab/boot/rack/pxelinux.cfg/default
    expect: DEFAULT rescue
solution: |
  cd ~/lab/boot/rack/pxelinux.cfg
  echo "DEFAULT db" > 01-52-54-00-de-ad-01
  echo "DEFAULT web" > C0A828
  echo "DEFAULT rescue" > default
```

```task
id: ob-iso
title: Your own bootable disc
goal: |
  In the virtual machine, build a bootable ISO at `/home/learner/mine.iso` from a tree in `/home/learner/disc`:

  - The tree's `isolinux/` holds `isolinux.bin`, `ldlinux.c32`, an `isolinux.cfg`, and the running kernel as `vmlinuz`.
  - `isolinux.cfg` has `DEFAULT rescue`, with a `LABEL rescue` whose `KERNEL` is `vmlinuz` and whose `APPEND` holds the word `from=mine`.
  - The ISO boots through `isolinux/isolinux.bin`, with no floppy emulation.

  You need not boot it.
setup: |
  vm stop
hints:
  - 'The two SYSLINUX files are in `/usr/lib/ISOLINUX/` and `/usr/lib/syslinux/modules/bios/`.'
  - '`xorriso -as mkisofs -o mine.iso -b isolinux/isolinux.bin -c isolinux/boot.cat -no-emul-boot -boot-load-size 4 -boot-info-table disc`'
checks:
  - name: the ISO has a boot image of isolinux/isolinux.bin
    run: |
      vm run 'xorriso -indev /home/learner/mine.iso -report_el_torito plain 2>/dev/null | grep -c "El Torito img path.*/isolinux/isolinux.bin"'
    expect: "1"
    timeout: 300
  - name: the disc holds the bootloader's module and the configuration
    run: |
      vm run 'xorriso -indev /home/learner/mine.iso -ls /isolinux 2>/dev/null | grep -cE "ldlinux.c32|isolinux.cfg|vmlinuz"'
    expect: "3"
  - name: the configuration boots the label rescue with the word
    run: |
      vm run 'cd /home/learner/disc/isolinux; grep -ci "^DEFAULT rescue" isolinux.cfg; grep -c "from=mine" isolinux.cfg'
    expect: |
      1
      1
solution: |
  vm run 'cd /home/learner; mkdir -p disc/isolinux; cp /usr/lib/ISOLINUX/isolinux.bin /usr/lib/syslinux/modules/bios/ldlinux.c32 disc/isolinux/; cp /boot/vmlinuz-$(uname -r) disc/isolinux/vmlinuz; chmod 644 disc/isolinux/vmlinuz'
  vm run 'printf "%s\n" "DEFAULT rescue" "LABEL rescue" "  KERNEL vmlinuz" "  APPEND console=ttyS0 from=mine" > /home/learner/disc/isolinux/isolinux.cfg'
  vm run 'cd /home/learner; xorriso -as mkisofs -quiet -o mine.iso -b isolinux/isolinux.bin -c isolinux/boot.cat -no-emul-boot -boot-load-size 4 -boot-info-table disc'
```
