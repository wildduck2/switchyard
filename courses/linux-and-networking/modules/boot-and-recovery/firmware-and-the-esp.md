---
id: firmware-and-the-esp
title: "Firmware and the ESP"
summary: "The first program a machine runs: how a BIOS finds a bootloader in one disk sector, how UEFI finds a file on the EFI system partition, reading and changing boot entries with efibootmgr, what shim is for under Secure Boot, and what the UEFI shell lets you do."
minutes: 35
objectives:
  - Tell whether a running system booted with BIOS or UEFI
  - Say how BIOS and UEFI each find a bootloader
  - Find the EFI system partition, mount it and read what is on it
  - Read, add, reorder and delete boot entries with `efibootmgr`
  - Say what `shim.efi` does under Secure Boot, and what the UEFI shell is for
sources:
  - title: "efibootmgr(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/efibootmgr.8.html
  - title: "UEFI Specification"
    url: https://uefi.org/specifications
  - title: "Ubuntu wiki: UEFI Secure Boot"
    url: https://wiki.ubuntu.com/UEFI/SecureBoot
  - title: "SeaBIOS"
    url: https://www.seabios.org/SeaBIOS
  - title: "TianoCore: OVMF"
    url: https://github.com/tianocore/tianocore.github.io/wiki/OVMF
resources:
  - title: "Managing EFI Boot Loaders for Linux, Rod Smith"
    url: https://www.rodsbooks.com/efi-bootloaders/
    kind: guide
    note: "The clearest long account of how EFI booting works in practice, and of what shim does."
---

## Two ways to start

A PC's firmware comes in two kinds. The **BIOS** dates from the first IBM PC, and an open-source one, SeaBIOS, is what this virtual machine has used so far. **UEFI** is its replacement, on every PC made in about the last fifteen years. `vm boot` chooses, and a machine can be asked which it got:

```console runnable
$ vm stop

$ vm boot --bios

$ vm run 'test -d /sys/firmware/efi && echo UEFI || echo BIOS'
BIOS

$ vm stop

$ vm boot --uefi

$ vm run 'test -d /sys/firmware/efi && echo UEFI || echo BIOS'
UEFI
```

The kernel creates `/sys/firmware/efi` only if UEFI started it, so that folder is the standard test. The same disk booted both ways, because this cloud image has both kinds of bootloader installed on it. The second firmware here is OVMF, an open-source UEFI build for virtual machines.

## How each one finds a bootloader

They differ in what they read:

| | BIOS | UEFI |
| --- | --- | --- |
| Looks at | The first sector of a disk, 512 bytes, the *master boot record* | A file on the EFI system partition |
| Understands | Nothing about partitions or files | FAT filesystems and GPT partition tables |
| Knows which to run from | A device order set in its setup screen | Numbered boot entries kept in its own flash memory |
| Bootloader's form | A tiny program that loads more of itself from fixed sectors | An ordinary executable file, `.efi` |

A BIOS reads 512 bytes into memory and jumps to them, and that is all it knows. So the bootloader has to work in stages, and the next lesson shows how GRUB fits itself in. UEFI is a small operating system of its own: it reads a filesystem, and runs a named program from it. That makes much of the BIOS's trickery unnecessary, as you will see on the partition it reads.

## The EFI system partition

The partition UEFI reads is the **EFI system partition**, the **ESP**. It is a normal partition with a special type and a FAT filesystem, so that any firmware can read it. On this disk it is already mounted:

```console runnable
$ vm run 'lsblk -o NAME,SIZE,FSTYPE,PARTTYPENAME,MOUNTPOINT /dev/vda'
NAME     SIZE FSTYPE PARTTYPENAME        MOUNTPOINT
vda       16G
├─vda1  14.9G ext4   Linux root (x86-64) /
├─vda13 1023M ext4   Linux extended boot /boot
├─vda14    4M        BIOS boot
└─vda15  106M vfat   EFI System          /boot/efi

$ vm run 'findmnt -no SOURCE,FSTYPE,OPTIONS /boot/efi'
/dev/vda15 vfat rw,relatime,fmask=0077,dmask=0077,codepage=437,iocharset=iso8859-1,shortname=mixed,errors=remount-ro
```

Four partitions, and each has a purpose:

- `vda1` is the root filesystem. Its type, *Linux root (x86-64)*, says what it is for, so that a tool such as systemd's can find the root partition of a disk with nothing telling it where.
- `vda13` is a separate `/boot`, on which the kernels live. *Linux extended boot* is the type for that.
- `vda14`, the *BIOS boot* partition, has no filesystem. It holds the part of GRUB that does not fit in the first sector, for BIOS booting on a GPT disk.
- `vda15` is the ESP, FAT, mounted at `/boot/efi`.

It is only that this image wants to boot both ways that it has both `vda14` and `vda15`. A disk for one kind needs only one of them.

The files are organised by vendor, and this is the whole of what UEFI needs:

```console runnable
$ vm run 'cd /boot/efi && find . -type f | sort'
./EFI/BOOT/BOOTX64.EFI
./EFI/BOOT/fbx64.efi
./EFI/BOOT/mmx64.efi
./EFI/ubuntu/BOOTX64.CSV
./EFI/ubuntu/grub.cfg
./EFI/ubuntu/grubx64.efi
./EFI/ubuntu/mmx64.efi
./EFI/ubuntu/shimx64.efi

$ vm run 'cat /boot/efi/EFI/ubuntu/grub.cfg'
search.fs_uuid a09eb40e-ee73-47d1-816b-80e2c7f3791e root
set prefix=($root)'/grub'
configfile $prefix/grub.cfg
```

- `EFI/ubuntu/` is this distribution's own folder. Every operating system on the machine has its own, so they do not overwrite each other.
- `shimx64.efi` and `grubx64.efi` are executables, one starting the other. The section after next explains why there are two.
- `grub.cfg` here is only three lines that find `/boot` by its UUID and read the real configuration from there.
- `EFI/BOOT/BOOTX64.EFI` is the **fallback path**. A firmware with no boot entry that works runs this file by that exact name, on the architecture it is built for. It is what lets a USB stick boot on a machine that has never seen it, and it is why you can often recover a machine whose boot entries were lost.

## Boot entries

UEFI keeps its list of what to boot in *variables* in flash memory on the motherboard, not on any disk. `efibootmgr` reads and writes them through the kernel:

```console runnable
$ vm run 'efibootmgr'
BootCurrent: 0002
Timeout: 0 seconds
BootOrder: 0004,0002,0000,0001,0003
Boot0000* BootManagerMenuApp	FvVol(7cb8bdc9-f8eb-4f34-aaea-3ee4af6516a1)/FvFile(eec25bdc-67f2-4d95-b1d5-f81b2039d11d)
Boot0001* EFI Firmware Setup	FvVol(7cb8bdc9-f8eb-4f34-aaea-3ee4af6516a1)/FvFile(462caa21-7614-4503-836e-8ab6f4662331)
Boot0002* UEFI Misc Device	PciRoot(0x0)/Pci(0x1,0x0){auto_created_boot_option}
Boot0003* EFI Internal Shell	FvVol(7cb8bdc9-f8eb-4f34-aaea-3ee4af6516a1)/FvFile(7c04a583-9e3e-4f1c-ad65-e05268d0b4d1)
Boot0004* Ubuntu	HD(15,GPT,cf77c2f0-fae4-4654-b834-b6388d9692fe,0x202800,0x35000)/\EFI\ubuntu\shimx64.efi
```

- `BootCurrent` is the entry this boot came from.
- `BootOrder` is the order to try them in.
- Each `Boot00NN*` is an entry. The `*` means active. The label is for humans, and after it comes where the file is: a partition by number, GPT partition UUID, start and size, then a file path with backslashes, since this is FAT and firmware.
- `BootManagerMenuApp`, `EFI Firmware Setup` and `EFI Internal Shell` are programs inside the firmware itself, `FvVol` being its own flash.
- `UEFI Misc Device` is an entry the firmware made by itself, `{auto_created_boot_option}`, for the disk at PCI slot `0x1`, which is `vda`. It names no file, so it runs the fallback path, `\EFI\BOOT\BOOTX64.EFI`.
- `Ubuntu` points at `shimx64.efi` on partition 15, which is exactly how a firmware finds this disk's bootloader, with no first sector involved.

`-v` prints the same with any extra data. Look at `BootCurrent`, though: this boot came from `0002`, not from `Ubuntu`, which is first in the order. This machine's variables are new on every `vm boot`, as a new motherboard's would be, so at power-on there was no `Ubuntu` entry. The firmware ran the fallback path. That file is shim, and shim, started from there, runs `fbx64.efi` beside it, which reads `EFI/ubuntu/BOOTX64.CSV`, writes the `Ubuntu` entry from it, puts it first, and boots it. The next boot uses the entry.

An entry can be added, reordered and removed. Add one that points at the fallback path, under a name of your own:

```console runnable
$ vm run 'efibootmgr --create --disk /dev/vda --part 15 --label "Fallback" --loader "\EFI\BOOT\BOOTX64.EFI" | grep -E "BootOrder|Fallback"'
BootOrder: 0005,0004,0002,0000,0001,0003
Boot0005* Fallback	HD(15,GPT,cf77c2f0-fae4-4654-b834-b6388d9692fe,0x202800,0x35000)/\EFI\BOOT\BOOTX64.EFI

$ vm run 'efibootmgr --bootorder 0004,0005,0002,0000,0001,0003 | grep BootOrder'
BootOrder: 0004,0005,0002,0000,0001,0003

$ vm run 'efibootmgr --bootnext 0005 | grep BootNext'
BootNext: 0005

$ vm run 'efibootmgr --delete-bootnum --bootnum 0005 | grep -c Fallback'
0
```

The options:

| Option | What it does |
| --- | --- |
| `--create` (`-c`) | Adds an entry, first in the order |
| `--disk` (`-d`), `--part` (`-p`) | Which disk and partition number the ESP is |
| `--label` (`-L`) | The entry's name |
| `--loader` (`-l`) | The file, with backslashes, on the ESP |
| `--bootorder` (`-o`) | Sets the whole order |
| `--bootnext` (`-n`) | The entry for the next boot only, then back to the order |
| `--delete-bootnum` (`-B`) with `--bootnum` (`-b`) | Removes the entry with that number |

`--bootnext` is the safe way to try something: if the new entry fails, the next power cycle goes back to the normal order. `grub-install` writes an entry like `Ubuntu` for you, and shim's `fbx64.efi` writes it again when it is missing, which is why you rarely run `efibootmgr` by hand except to repair things.

Because these variables are in the firmware and not on the disk, moving a disk to another machine loses them. That new machine has no entry for it, and runs the fallback path, as this one did at power-on.

## Secure Boot and shim

With **Secure Boot** on, the firmware will only run an `.efi` file signed with a key in its own database. Most PCs ship with Microsoft's keys there, and no others. A Linux distribution cannot get every kernel and GRUB build signed by Microsoft, so it has one small program signed, and that program trusts the distribution's key:

1. The firmware runs **`shimx64.efi`**, or `shim.efi` on some distributions, which Microsoft signed. Inside it is the distribution's own public key.
2. Shim runs **`grubx64.efi`**, which is signed with the distribution's key.
3. GRUB, through shim, checks the kernel's signature with the same key.

The kernel then enforces the chain itself, refusing unsigned modules, and that is why a kernel you build yourself does not boot on a Secure Boot machine until you sign it and enrol your own key with `mmx64.efi`, the *MOK manager* beside shim on the partition above.

Read what this machine does:

```console runnable
$ vm run 'mokutil --sb-state'
This system doesn't support Secure Boot

$ vm run 'dmesg | grep -i "secureboot"'
[    0.000000] secureboot: Secure boot disabled
[    0.000000] secureboot: Secure boot disabled
```

This firmware has no Secure Boot at all. OVMF is built both with it and without it, and this machine runs the build without, so it would run any `.efi` file. The kernel's own line agrees. The chain is the same, shim then GRUB then the kernel, but no signature is checked anywhere along it. On a real PC with Secure Boot on, `mokutil --sb-state` says `SecureBoot enabled`.

`uefi/shim.efi` and `uefi/grubx64.efi` as they appear on install media are these same two files, and a later lesson builds them into a bootable disc.

## The UEFI shell

Most firmware can run a *UEFI shell*: a small command line of its own, before any operating system, built in or run as `Shell.efi`. This one has it built in, as boot entry `0003`, `EFI Internal Shell`, so `efibootmgr --bootnext 0003` and a reboot land in it, on the serial console. This is that console, with `FS0:`, `ls EFI\ubuntu` and a `.efi` path typed at it:

```console
UEFI Interactive Shell v2.2
EDK II
UEFI v2.70 (Ubuntu distribution of EDK II, 0x00010000)
Mapping table
      FS0: Alias(s):HD0p:;BLK4:
          PciRoot(0x0)/Pci(0x1,0x0)/HD(15,GPT,CF77C2F0-FAE4-4654-B834-B6388D9692FE)
     BLK0: Alias(s):
          PciRoot(0x0)/Pci(0x1,0x0)
     BLK1: Alias(s):
          PciRoot(0x0)/Pci(0x1,0x0)/HD(1,GPT,2029472A-290F-42D4-B2FF-800373E9AA97)
     BLK2: Alias(s):
          PciRoot(0x0)/Pci(0x1,0x0)/HD(13,GPT,F2D73A37-EA09-48D5-83E6-4B49311979F7)
     BLK3: Alias(s):
          PciRoot(0x0)/Pci(0x1,0x0)/HD(14,GPT,B3FF8BAA-CD8E-4749-8499-180D46D61B4B)
Press ESC in 1 seconds to skip startup.nsh or any other key to continue.
Shell> FS0:
FS0:\> ls EFI\ubuntu
Directory of: FS0:\EFI\ubuntu\
10/16/2026  16:31 <DIR>           512  .
10/16/2026  16:31 <DIR>           512  ..
10/16/2026  16:31                 108  BOOTX64.CSV
10/16/2026  16:31                 112  grub.cfg
10/16/2026  16:31           2,828,168  grubx64.efi
10/16/2026  16:31             856,280  mmx64.efi
10/16/2026  16:31             966,768  shimx64.efi
          5 File(s)   4,651,436 bytes
          2 Dir(s)
FS0:\> EFI\ubuntu\shimx64.efi
```

It is plain and it is enough:

- The **mapping table** it prints at the start is every device it found. `BLK0` is the whole disk, `vda`, and `BLK1` to `BLK3` are partitions 1, 13 and 14. Partition 15 is listed first, as `FS0:`, with `BLK4` as its other name, because it is the only one with a filesystem the firmware can read, FAT. The ext4 partitions are blocks to it and nothing more. `map` prints the same table again.
- `FS0:` moves to that filesystem, and `ls` and `cd` move around in it, with backslashes. Those are the same five files as in `/boot/efi/EFI/ubuntu` above, from the other side.
- `startup.nsh` is a script it would run first, if a filesystem had one, and the one-second wait is the chance to skip it.
- Typing a `.efi` path runs that file. Here shim started, ran GRUB, and GRUB booted the kernel as on any other boot.

If every boot entry is broken, and the fallback path is missing, this is how you start the bootloader by hand and get back in to run `efibootmgr` properly. Afterwards `BootCurrent` says `0003`: as far as the firmware knows, this boot came from the shell. `bcfg boot add` adds an entry from within the shell, but `efibootmgr` from a running system is easier.

```quiz
id: fe-test
question: "How do you tell, from a running Linux, that it booted through UEFI?"
options:
  - "`efibootmgr` is installed"
  - "There is a partition mounted at /boot/efi"
  - text: "`/sys/firmware/efi` exists"
    correct: true
  - "`uname -a` says so"
explain: "The kernel creates that folder only if UEFI started it. A /boot/efi mount proves nothing: this image has one even when booted through its BIOS path."
```

```quiz
id: fe-move
question: "You move a working UEFI disk to a new machine, and it boots a file you did not expect. Why is the `ubuntu` boot entry gone?"
options:
  - "It was on the old disk's first sector"
  - text: "Boot entries are in the old motherboard's flash memory, so the new firmware has no entry and uses the fallback path"
    correct: true
  - "The ESP was reformatted"
  - "shim removes it when the hardware changes"
explain: "Entries are firmware variables, not disk contents. A firmware with no working entry runs EFI/BOOT/BOOTX64.EFI from the disk. That is why that file exists."
```

```quiz
id: fe-shim
question: "Why does the ESP hold both `shimx64.efi` and `grubx64.efi`?"
options:
  - "One is for BIOS and one for UEFI"
  - "One is a backup of the other"
  - text: "The firmware trusts only Microsoft's signature, so a small Microsoft-signed shim holds the distribution's key and starts a GRUB signed with that key"
    correct: true
  - "grubx64 is the 64-bit build and shim the 32-bit one"
explain: "Shim bridges the firmware's key database to the distribution's key, so each new GRUB and kernel can be signed by the distribution alone."
```

```quiz
id: fe-next
question: "You are trying a new boot entry that might not work on a remote machine. Which option is the careful one?"
options:
  - text: "`efibootmgr --bootnext N`: used for the next boot only, and if it fails, a power cycle returns to the normal order"
    correct: true
  - "`efibootmgr --bootorder N`: only that entry"
  - "`efibootmgr --create` and reboot"
  - "`efibootmgr -v`"
explain: "BootNext lasts one boot. Changing BootOrder is permanent, and leaves a machine that may not come back without someone at it."
```

## The commands

| Command | What it does |
| --- | --- |
| `vm boot --bios`, `vm boot --uefi` | Powers on with SeaBIOS or OVMF |
| `test -d /sys/firmware/efi` | True if this boot came through UEFI |
| `lsblk -o NAME,SIZE,FSTYPE,PARTTYPENAME,MOUNTPOINT` | Shows the partitions and their types |
| `efibootmgr` | Lists the firmware's boot entries |
| `efibootmgr -c -d DISK -p N -L NAME -l PATH` | Adds an entry |
| `efibootmgr -o A,B,C` | Sets the boot order |
| `efibootmgr -n N` | Picks an entry for the next boot only |
| `efibootmgr -B -b N` | Deletes an entry |
| `mokutil --sb-state` | Says if Secure Boot is on |

```mistakes
- **Using forward slashes in `--loader`.** This is firmware reading FAT, and the path needs backslashes, quoted so the shell leaves them alone.
- **Formatting the ESP when "cleaning up" a disk.** Every operating system on the machine keeps its bootloader there. Never run `mkfs` on it unless you mean to reinstall all of them.
- **Partition number confusion.** `--part` is the partition's number, not its order on the disk: `vda15` is `--part 15`.
- **Expecting a new kernel to boot under Secure Boot.** An unsigned kernel is refused. Sign it and enrol the key with the MOK manager, or turn Secure Boot off.
- **Changing `BootOrder` on a machine you cannot reach.** Use `--bootnext` first, and only change the order once the new entry has worked.
```

## Practice

These tasks use the virtual machine booted with UEFI. Each one's setup stops it and boots it that way, which takes a couple of minutes.

```task
id: fe-entry
title: Add a boot entry, and make it next
goal: |
  In the virtual machine, booted with UEFI:

  - Add a boot entry labelled exactly `Recovery`, pointing at `\EFI\BOOT\BOOTX64.EFI` on the ESP.
  - Make it the entry for the next boot only.
  - Leave `Ubuntu` the first entry in `BootOrder`.

  Do not reboot.
setup: |
  vm stop
  vm boot --uefi
hints:
  - 'The ESP here is partition 15 of `/dev/vda`. Quote the backslashes: `vm run ''efibootmgr -c -d /dev/vda -p 15 -L Recovery -l "\EFI\BOOT\BOOTX64.EFI"''`.'
  - 'A new entry goes first in the order, so set the order again with `-o`, and use `-n` with the new entry''s number.'
checks:
  - name: an entry called Recovery points at the fallback file
    run: |
      vm run 'efibootmgr | grep -c "Recovery.*/.EFI.BOOT.BOOTX64.EFI$"'
    expect: "1"
    timeout: 300
  - name: BootNext is that entry
    run: |
      vm run 'n=$(efibootmgr | sed -n "s/^Boot\([0-9A-F]*\)\*\{0,1\} Recovery.*/\1/p"); [ -n "$n" ] && efibootmgr | grep -c "^BootNext: $n$"'
    expect: "1"
  - name: Ubuntu is still first in BootOrder
    run: |
      vm run 'first=$(efibootmgr | sed -n "s/^BootOrder: \([0-9A-F]*\).*/\1/p"); efibootmgr | grep "^Boot$first" | grep -c Ubuntu'
    expect: "1"
solution: |
  vm run 'efibootmgr -c -d /dev/vda -p 15 -L Recovery -l "\EFI\BOOT\BOOTX64.EFI" > /dev/null'
  vm run 'r=$(efibootmgr | sed -n "s/^Boot\([0-9A-F]*\)\*\{0,1\} Recovery.*/\1/p"); u=$(efibootmgr | sed -n "s/^Boot\([0-9A-F]*\)\*\{0,1\} Ubuntu.*/\1/p"); o=$(efibootmgr | sed -n "s/^BootOrder: //p" | tr "," "\n" | grep -v "^$r$" | grep -v "^$u$" | paste -sd,); efibootmgr -o "$u,$r,$o" > /dev/null; efibootmgr -n "$r" > /dev/null'
```

```task
id: fe-esp
title: Read what the firmware will run
goal: |
  In the virtual machine, booted with UEFI, write three files in `/home/learner`:

  - `current.txt`: the number of the entry this boot came from, such as `0007`.
  - `first-file.txt`: the file that the first entry in `BootOrder` starts, exactly as `efibootmgr` prints it after the partition, with backslashes, such as `\EFI\vendor\thing.efi`.
  - `esp-device.txt`: the device the ESP is mounted from, such as `/dev/vda9`.
setup: |
  vm stop
  vm boot --uefi
hints:
  - '`BootCurrent` is the first number. `BootOrder` lists numbers, and the first of them names a `Boot` line, whose file comes after the last `)/`.'
  - '`sed -n "s/^Boot0004.*)\/\(.*\)$/\1/p"` keeps what follows `)/` on entry 0004''s line.'
  - '`findmnt -no SOURCE /boot/efi` prints the device.'
checks:
  - name: current.txt holds the entry this boot came from
    run: |
      vm run 'efibootmgr | sed -n "s/^BootCurrent: //p" | cmp - /home/learner/current.txt && echo same'
    expect: same
    timeout: 300
  - name: first-file.txt holds the file of the first entry in the order
    run: |
      vm run 'f=$(efibootmgr | sed -n "s/^BootOrder: \([0-9A-F]*\).*/\1/p"); efibootmgr | sed -n "s/^Boot$f.*)\/\(.*\)$/\1/p" | cmp - /home/learner/first-file.txt && echo same'
    expect: same
  - name: esp-device.txt holds the ESP's device
    run: |
      vm run 'findmnt -no SOURCE /boot/efi | cmp - /home/learner/esp-device.txt && echo same'
    expect: same
solution: |
  vm run 'efibootmgr | sed -n "s/^BootCurrent: //p" > /home/learner/current.txt'
  vm run 'f=$(efibootmgr | sed -n "s/^BootOrder: \([0-9A-F]*\).*/\1/p"); efibootmgr | sed -n "s/^Boot$f.*)\/\(.*\)$/\1/p" > /home/learner/first-file.txt'
  vm run 'findmnt -no SOURCE /boot/efi > /home/learner/esp-device.txt'
```
