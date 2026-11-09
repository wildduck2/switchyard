---
id: encrypted-disks
title: "Encrypted disks"
summary: "Whole-disk encryption with LUKS and `cryptsetup`: what the header and its key slots hold, opening a volume as a device-mapper device and putting a filesystem on it, adding, changing and removing passphrases and key files, backing up the header, opening at boot from `/etc/crypttab`, how a boot asks for the passphrase, and where per-directory encryption fits."
minutes: 40
objectives:
  - Say what LUKS protects against, and what it doesn't
  - Format a volume with `cryptsetup luksFormat`, open it, and put a filesystem on it
  - Read a LUKS header and its key slots with `luksDump`
  - Add, change and remove passphrases and key files, and back up the header
  - Open a volume at boot from `/etc/crypttab`, and say how the passphrase is asked for
  - Say how per-directory encryption with `e4crypt` and `fscrypt` differs
sources:
  - title: "cryptsetup(8)"
    url: https://man7.org/linux/man-pages/man8/cryptsetup.8.html
  - title: "crypttab(5)"
    url: https://man7.org/linux/man-pages/man5/crypttab.5.html
  - title: "systemd-ask-password(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-ask-password.1.html
  - title: "LUKS2 on-disk format specification"
    url: https://gitlab.com/cryptsetup/LUKS2-docs
resources:
  - title: "cryptsetup FAQ"
    url: https://gitlab.com/cryptsetup/cryptsetup/-/wikis/FrequentlyAskedQuestions
    kind: reference
    note: "Long, and the place to look before doing anything you can't undo."
  - title: "ArchWiki: dm-crypt"
    url: https://wiki.archlinux.org/title/Dm-crypt
    kind: guide
    note: "Every arrangement of encryption with LVM, RAID and the boot process."
  - title: "Linux kernel: filesystem-level encryption (fscrypt)"
    url: https://docs.kernel.org/filesystems/fscrypt.html
    kind: reference
    note: "Per-directory encryption, which `e4crypt` and `fscrypt` drive."
---

## The setup

This lesson uses the virtual machine with two blank 1 GiB disks, `/dev/vdb` and `/dev/vdc`:

```console runnable
$ vm stop

$ vm boot --disk a:1G --disk b:1G
```

## What it protects against

A disk taken out of a machine, a laptop left on a train, a server's disks returned under warranty: whoever has the disk can read every file on it, whatever the permissions said, by putting it in another machine. Encrypting the whole disk makes it unreadable without a key. That's the whole of what it does. While the disk is open on a running machine, files are read in the clear by anything allowed to read them, so it's no defence against someone who can log in, or against malware.

**LUKS**, Linux Unified Key Setup, is the standard format on Linux. The kernel's **dm-crypt** does the encryption, as a device-mapper target like LVM's, and **`cryptsetup`** manages it.

```figure luks-layers
Four layers stacked, bottom to top. Bottom: the disk, /dev/vdb. On it, the LUKS2 header, 16 MiB at the start, holding key slots 0 to 31, each the volume key encrypted by one passphrase or key file, and then the encrypted data. Above the disk: the dm-crypt mapping, /dev/mapper/secret, made by cryptsetup open, which decrypts on read and encrypts on write using the volume key held in the kernel. Above that: a filesystem, ext4, made by mkfs on /dev/mapper/secret. Top: the mount point, /srv/secret. Side note: a passphrase unlocks a key slot, the key slot gives the volume key, and the volume key decrypts the data.
```

## Formatting

**`cryptsetup luksFormat`** writes a LUKS header and makes a random **volume key**, the key the data is encrypted with. It asks to type `YES` and for a passphrase twice; `-q` skips the question, and a passphrase piped in is read up to the first newline:

```console runnable
$ vm run 'echo "correct horse battery" | cryptsetup -q luksFormat /dev/vdb'

$ vm run 'cryptsetup isLuks /dev/vdb && echo yes; blkid -o value -s TYPE /dev/vdb'
yes
crypto_LUKS
```

Everything on the device is lost: that's the point of the `YES`. Formatting takes a few seconds on purpose. The passphrase is stretched by a deliberately slow function, **argon2id**, tuned to take about two seconds on this machine and to use a lot of memory, so that guessing passphrases one after another is slow even with special hardware.

**`luksDump`** reads the header:

```console runnable
$ vm run 'cryptsetup luksDump /dev/vdb | tr -d "\t" | grep -E "^Version|^UUID|^offset:|^cipher:|^sector:|^  [0-9]+: luks2|^PBKDF"'
Version:       2
UUID:          3d5b090d-ba92-4d83-9757-9302c7d532e0
offset: 16777216 [bytes]
cipher: aes-xts-plain64
sector: 512 [bytes]
  0: luks2
PBKDF:      argon2id
```

| Field | Meaning |
| --- | --- |
| `Version: 2` | LUKS2; LUKS1 is the older format, which `cryptsetup` still opens |
| `offset: 16777216` | The encrypted data starts 16 MiB in; the header is before it |
| `cipher: aes-xts-plain64` | AES in XTS mode, the standard choice for disks |
| `sector: 512` | The data is encrypted in 512-byte units, the disk's own sector size; on a disk with 4 KiB sectors `luksFormat` picks 4096 |
| `0: luks2` | Key slot 0 is in use |
| `PBKDF: argon2id` | How that slot's passphrase is stretched |

A **key slot** holds a copy of the volume key, encrypted with one passphrase. LUKS2 has 32 slots, so a volume can have several passphrases or key files, any of which opens it; each slot unlocks the same volume key. Changing a passphrase changes a slot, and the data, encrypted with the volume key, isn't touched.

## Opening and using it

**`cryptsetup open DEVICE NAME`** asks for a passphrase, tries it against each slot, and makes a device-mapper device, `/dev/mapper/NAME`, whose reads are decrypted and writes encrypted:

```console runnable
$ vm run 'echo "correct horse battery" | cryptsetup open /dev/vdb secret; lsblk -o NAME,TYPE,SIZE /dev/vdb'
NAME     TYPE   SIZE
vdb      disk     1G
└─secret crypt 1008M

$ vm run 'cryptsetup status secret'
/dev/mapper/secret is active.
  type:    LUKS2
  cipher:  aes-xts-plain64
  keysize: 512 [bits]
  key location: keyring
  device:  /dev/vdb
  sector size:  512 [bytes]
  offset:  32768 [512-byte units] (16777216 [bytes])
  size:    2064384 [512-byte units] (1056964608 [bytes])
  mode:    read/write
```

1008M: 1 GiB less the 16 MiB header. `keysize: 512 [bits]` is two 256-bit AES keys, which XTS uses together. `luksOpen` is the older name for `open`. `/dev/mapper/secret` is used like any block device:

```console runnable
$ vm run 'mkfs.ext4 -q /dev/mapper/secret; mkdir -p /srv/secret; mount /dev/mapper/secret /srv/secret; echo "TOP SECRET plans" > /srv/secret/plans.txt; sync'

$ vm run 'grep -a -c "TOP SECRET" /dev/mapper/secret; grep -a -c "TOP SECRET" /dev/vdb'
1
0
```

The words are on the decrypted device and nowhere on the disk. Closing it takes the volume key out of the kernel:

```console runnable
$ vm run 'umount /srv/secret; cryptsetup close secret; ls /dev/mapper'
control
```

Encryption goes under whatever else the disk holds. LVM on top of one LUKS volume, as most distributions' installers do with "encrypt the disk", means one passphrase for every volume. LUKS on top of an `mdadm` array encrypts once, not once per disk.

## Keys

**`luksAddKey`** puts a new passphrase or key file in a free slot. It needs one that already works, read first, then the new one:

```console runnable
$ vm run 'printf "%s\n" "correct horse battery" "second passphrase here" | cryptsetup luksAddKey /dev/vdb; cryptsetup luksDump /dev/vdb | grep -E "^  [0-9]+: luks2"'
  0: luks2
  1: luks2
```

A **key file** is any file whose bytes are the key: a machine can open a volume at boot from one without anyone typing. Make it random, readable by root alone, and kept somewhere the volume isn't:

```console runnable
$ vm run 'dd if=/dev/urandom of=/root/secret.key bs=512 count=1 status=none; chmod 600 /root/secret.key; echo "correct horse battery" | cryptsetup luksAddKey /dev/vdb /root/secret.key; cryptsetup open --test-passphrase --key-file /root/secret.key /dev/vdb && echo opens'
opens
```

`--test-passphrase` checks a key without opening anything. Removing one:

| Command | What it does |
| --- | --- |
| `cryptsetup luksChangeKey DEV` | Asks for a passphrase and a new one, and replaces it |
| `cryptsetup luksRemoveKey DEV` | Asks for a passphrase and removes the slot it opens |
| `cryptsetup luksKillSlot DEV N` | Empties slot N, asking for some other working passphrase |

```console runnable
$ vm run 'echo "second passphrase here" | cryptsetup luksRemoveKey /dev/vdb; cryptsetup luksDump /dev/vdb | grep -E "^  [0-9]+: luks2"'
  0: luks2
  2: luks2
```

Removing a passphrase doesn't change the volume key. Anyone who copied the header while the old passphrase was in it, or who saw the volume key, can still decrypt the data. **`cryptsetup reencrypt`** makes a new volume key and re-encrypts the whole device, which is what to do when that matters.

The header is the one place the volume key exists, encrypted. If its sectors are damaged, every passphrase stops working and the data is gone. **Back it up**, and keep the backup as carefully as a key, since with an old passphrase it opens the volume:

```console runnable
$ vm run 'cryptsetup luksHeaderBackup /dev/vdb --header-backup-file /root/vdb-luks-header.img; ls -l /root/vdb-luks-header.img'
-r-------- 1 root root 16777216 Nov  9 15:44 /root/vdb-luks-header.img
```

`luksHeaderRestore` writes it back. Erasing a LUKS disk quickly, on the other hand, is `cryptsetup erase`, which wipes every key slot: the data is still there, and can never be decrypted again.

## Opening at boot

**`/etc/crypttab`** is to encrypted volumes what `/etc/fstab` is to filesystems: one line per volume to open at boot, before the filesystems on them are mounted.

```text
# name   device                                     key               options
secret   UUID=8c2f4b7e-1d93-4a6c-b5e0-27f81c94d3a6  /root/secret.key  luks
```

| Field | Meaning |
| --- | --- |
| name | The `/dev/mapper/` name |
| device | The LUKS device; `UUID=` of the LUKS header, as `cryptsetup luksUUID` prints it |
| key | A key file, or `none` to ask for a passphrase |
| options | `luks`, and others such as `discard`, `nofail`, `noauto` |

systemd reads it at boot, and makes one unit per line, `systemd-cryptsetup@NAME.service`. Starting that unit by hand is the same as booting:

```console runnable
$ vm run 'echo "secret UUID=$(cryptsetup luksUUID /dev/vdb) /root/secret.key luks" >> /etc/crypttab; echo "/dev/mapper/secret /srv/secret ext4 defaults 0 2" >> /etc/fstab; systemctl daemon-reload; systemctl start systemd-cryptsetup@secret.service; mount /srv/secret; cat /srv/secret/plans.txt'
TOP SECRET plans

$ vm run 'systemctl is-active systemd-cryptsetup@secret.service; systemctl cat systemd-cryptsetup@secret.service | grep ExecStart='
active
ExecStart=/usr/bin/systemd-cryptsetup attach 'secret' '/dev/disk/by-uuid/3d5b090d-ba92-4d83-9757-9302c7d532e0' '/root/secret.key' 'luks'
```

A volume holding the root filesystem has to be opened from the initramfs, before `/` is mounted, so its key file, or the prompt, has to be there. On Debian and Ubuntu the cryptsetup-initramfs package copies `crypttab`'s entries in when the initramfs is built, which is one more reason to run `update-initramfs -u` after changing it. A key file for a data volume stored on the encrypted root is a common, reasonable arrangement: one passphrase at boot opens the root, and the root's key file opens the rest.

## How a boot asks

With `none` as the key, the unit has to ask someone, and a booting machine may have a text console, a graphical splash, a serial line, or nothing. systemd separates asking from answering. A program that needs a password runs **`systemd-ask-password`**, which posts the question as a file in `/run/systemd/ask-password/`. **Agents** answer: **`systemd-tty-ask-password-agent`** on the console, Plymouth on the boot splash, and others over a network for remote unlocking. Whichever answers first wins.

```console runnable
$ vm run 'umount /srv/secret; systemctl stop systemd-cryptsetup@secret.service; sed -i "s|/root/secret.key|none|" /etc/crypttab; systemctl daemon-reload; systemctl start --no-block systemd-cryptsetup@secret.service; sleep 1; systemd-tty-ask-password-agent --list'
'Please enter passphrase for disk secret on /srv/secret:' (PID 4064)
```

The question is waiting, and names the mount point in `fstab` that needs the disk. On a console, `sudo systemd-tty-ask-password-agent --query` shows it and reads the answer; that's also how to answer one over SSH when a boot is stuck waiting for a passphrase:

```console
$ sudo systemd-tty-ask-password-agent --query
🔐 Please enter passphrase for disk secret on /srv/secret: ********************
```

In scripts, `systemd-ask-password "Prompt:"` asks through the same agents and prints the answer to standard output, which is better than `read -s` because it works whether or not there's a terminal.

## Per-directory encryption

LUKS encrypts a whole device with one key, so everything on it is readable by everyone allowed to read it once it's open. ext4, F2FS and UBIFS can instead encrypt individual directories, each with its own key, with the kernel's **fscrypt**: a directory whose key isn't loaded shows scrambled names and unreadable files, even to root on a running system. That's what Android uses for each user's data. **`e4crypt`**, from e2fsprogs, sets it up on ext4 after `tune2fs -O encrypt`; the newer **`fscrypt`** tool does the same with login integration, and `e4crypt`'s man page now points to it. The two are complementary: LUKS for the disk at rest, fscrypt for keeping users' data apart on a running machine.

```quiz
id: ec-protects
question: "What does LUKS protect against?"
options:
  - text: "Someone reading the disk who has it but not a key, such as after theft or disposal"
    correct: true
  - text: "A user on the running system reading another user's files"
  - text: "Malware on the running system"
  - text: "A disk failing"
explain: "While it's open, files are read in the clear by anything allowed to read them."
```

```quiz
id: ec-slots
question: "A LUKS volume has three passphrases in slots 0, 1 and 2. What does each slot hold?"
options:
  - text: "The same volume key, encrypted with that slot's passphrase"
    correct: true
  - text: "A different third of the data's key"
  - text: "A hash of the passphrase, checked before decrypting"
  - text: "A separate volume key; the data is encrypted three times"
explain: "That's why adding or removing a passphrase doesn't touch the data."
```

```quiz
id: ec-header
question: "Why back up a LUKS header?"
options:
  - text: "If its sectors are damaged, no passphrase works and the data is lost"
    correct: true
  - text: "It's needed to boot"
  - text: "Removing a passphrase needs the backup"
  - text: "`luksFormat` asks for it"
explain: "The header is the only place the volume key exists. Keep the backup as safe as a key."
```

```quiz
id: ec-remove
question: "An employee who knew a volume's passphrase leaves. You remove their passphrase. What still lets them read the volume?"
options:
  - text: "A copy of the header made while their passphrase was in it, or the volume key itself; `cryptsetup reencrypt` makes a new one"
    correct: true
  - text: "Nothing: removing the slot changes the encryption"
  - text: "Their passphrase works until the next reboot"
  - text: "Key slots can't be removed"
explain: "The volume key doesn't change when a slot does."
```

```quiz
id: ec-crypttab
question: "A `/etc/crypttab` line has `none` as its key. What happens at boot?"
options:
  - text: "`systemd-cryptsetup` asks for the passphrase through `systemd-ask-password`, and an agent such as the console's or Plymouth's answers"
    correct: true
  - text: "The volume is opened with no passphrase"
  - text: "The volume is skipped"
  - text: "It reads the key from `/etc/fstab`"
explain: "`systemd-tty-ask-password-agent --query` answers a waiting question from a shell."
```

```quiz
id: ec-fscrypt
question: "How does fscrypt, which `e4crypt` sets up, differ from LUKS?"
options:
  - text: "It encrypts individual directories with their own keys, so on a running system a directory stays unreadable until its key is loaded"
    correct: true
  - text: "It's faster LUKS"
  - text: "It encrypts swap"
  - text: "It works only on XFS"
explain: "LUKS is one key for a whole device, open or closed."
```

## The commands

| Command | What it does |
| --- | --- |
| `cryptsetup luksFormat DEV` | Writes a LUKS header; everything on DEV is lost |
| `cryptsetup open DEV NAME`, `--key-file FILE` | Makes `/dev/mapper/NAME` |
| `cryptsetup close NAME` | Removes it |
| `cryptsetup status NAME` | An open volume's details |
| `cryptsetup luksDump DEV` | The header and key slots |
| `cryptsetup isLuks DEV`, `luksUUID DEV` | Is it LUKS; its UUID |
| `cryptsetup luksAddKey DEV [FILE]`, `luksChangeKey`, `luksRemoveKey`, `luksKillSlot DEV N` | Manages key slots |
| `cryptsetup open --test-passphrase DEV` | Checks a key without opening |
| `cryptsetup luksHeaderBackup DEV --header-backup-file F`, `luksHeaderRestore` | Saves or restores the header |
| `cryptsetup reencrypt DEV` | Re-encrypts with a new volume key |
| `systemd-ask-password`, `systemd-tty-ask-password-agent --list`, `--query` | Asks for, lists and answers passwords at boot |
| `e4crypt`, `fscrypt` | Per-directory encryption on ext4 |

```mistakes
- **Thinking an open volume is protected.** It's protected only while closed.
- **No header backup.** One bad sector in the header loses everything.
- **A key file on the volume it opens.** It can't be read until the volume is open.
- **A key file anyone can read.** It's a passphrase; mode 600, owned by root.
- **Changing `crypttab` and not the initramfs.** The root volume is opened from the initramfs's copy.
- **Forgetting the passphrase.** There's no recovery. Keep two slots, one of them a long recovery passphrase stored safely.
```

## Practice

These tasks use the virtual machine with two blank 1 GiB disks, `/dev/vdb` and `/dev/vdc`.

```task
id: ec-format
title: Encrypt a disk
goal: |
  In the virtual machine:

  - Format `/dev/vdb` with LUKS, with the passphrase `correct horse battery`.
  - Open it as `secret`, put ext4 on it, and mount it at `/srv/secret`.
setup: |
  vm stop
  vm boot --disk a:1G --disk b:1G
hints:
  - '`echo "correct horse battery" | cryptsetup -q luksFormat /dev/vdb`.'
  - 'Open it the same way, with `cryptsetup open /dev/vdb secret`; then `/dev/mapper/secret` is the device.'
checks:
  - name: /dev/vdb is LUKS
    run: |
      vm run 'cryptsetup isLuks /dev/vdb && echo luks'
    expect: luks
    timeout: 300
  - name: the passphrase opens it
    run: |
      vm run 'echo "correct horse battery" | cryptsetup open --test-passphrase /dev/vdb && echo opens'
    expect: opens
  - name: it's open and mounted at /srv/secret
    run: |
      vm run 'findmnt -n -o SOURCE,FSTYPE /srv/secret'
    expect: /dev/mapper/secret ext4
solution: |
  vm run 'echo "correct horse battery" | cryptsetup -q luksFormat /dev/vdb; echo "correct horse battery" | cryptsetup open /dev/vdb secret; mkfs.ext4 -q /dev/mapper/secret; mkdir -p /srv/secret; mount /dev/mapper/secret /srv/secret'
```

```task
id: ec-keyfile
title: Open a disk at boot with a key file
goal: |
  `/dev/vdc` is a LUKS volume with the passphrase `open sesame now`. In the virtual machine:

  - Make a key file `/root/vault.key` of 512 random bytes, readable by root alone, and add it to the volume.
  - Add a line to `/etc/crypttab` that opens it as `vault`, by its LUKS UUID, with that key file.
setup: |
  vm stop
  vm boot --disk a:1G --disk b:1G
  vm run 'echo "open sesame now" | cryptsetup -q luksFormat /dev/vdc'
hints:
  - '`dd if=/dev/urandom of=/root/vault.key bs=512 count=1`, then `chmod 600`.'
  - '`echo "open sesame now" | cryptsetup luksAddKey /dev/vdc /root/vault.key`.'
  - '`cryptsetup luksUUID /dev/vdc` prints the UUID for the `UUID=` field.'
checks:
  - name: the key file is 512 bytes, mode 600
    run: |
      vm run 'stat -c "%s %a" /root/vault.key'
    expect: 512 600
    timeout: 300
  - name: the key file opens the volume
    run: |
      vm run 'cryptsetup open --test-passphrase --key-file /root/vault.key /dev/vdc && echo opens'
    expect: opens
  - name: systemd opens it from /etc/crypttab
    run: |
      vm run 'systemctl daemon-reload; systemctl start systemd-cryptsetup@vault.service && cryptsetup status vault | head -1'
    expect: /dev/mapper/vault is active.
solution: |
  vm run 'dd if=/dev/urandom of=/root/vault.key bs=512 count=1; chmod 600 /root/vault.key; echo "open sesame now" | cryptsetup luksAddKey /dev/vdc /root/vault.key'
  vm run 'echo "vault UUID=$(cryptsetup luksUUID /dev/vdc) /root/vault.key luks" >> /etc/crypttab'
```

```task
id: ec-rekey
title: Replace a passphrase
goal: |
  `/dev/vdb` is a LUKS volume with the passphrase `old secret phrase`. In the virtual machine, give it the passphrase `new secret phrase` instead, so that only the new one works.
setup: |
  vm stop
  vm boot --disk a:1G --disk b:1G
  vm run 'echo "old secret phrase" | cryptsetup -q luksFormat /dev/vdb'
hints:
  - '`luksAddKey` reads the old passphrase, then the new one; `printf "%s\n"` sends both.'
  - 'Then `luksRemoveKey` with the old one. Or `luksChangeKey` does both.'
checks:
  - name: the new passphrase opens it
    run: |
      vm run 'echo "new secret phrase" | cryptsetup open --test-passphrase /dev/vdb && echo opens'
    expect: opens
    timeout: 300
  - name: the old one doesn't
    run: |
      vm run 'echo "old secret phrase" | cryptsetup open --test-passphrase /dev/vdb 2> /dev/null && echo opens || echo refused'
    expect: refused
  - name: one key slot is in use
    run: |
      vm run 'cryptsetup luksDump /dev/vdb | grep -c ": luks2"'
    expect: "1"
solution: |
  vm run 'printf "%s\n" "old secret phrase" "new secret phrase" | cryptsetup luksChangeKey /dev/vdb'
```
