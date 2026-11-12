---
id: mounting
title: "Mounting"
summary: "Attaching a filesystem to the tree: `mount` and `umount` by hand, the options that matter, reading what is mounted from `findmnt`, `/proc/mounts` and `/etc/mtab`, flushing with `sync`, mounting at boot from `/etc/fstab` and from systemd mount and automount units, and letting users mount removable media."
minutes: 45
objectives:
  - Mount and unmount a filesystem by hand, and find what keeps one busy
  - Choose mount options such as `ro`, `noexec`, `nosuid`, `nodev` and `noatime`, and change them with `remount`
  - Read what is mounted from `findmnt`, `/proc/mounts` and `/etc/mtab`
  - Say what `sync` flushes, and when it matters
  - Mount filesystems at boot from `/etc/fstab`, and check the file before rebooting
  - Write systemd mount and automount units, and use `systemd-mount`
  - Let ordinary users mount removable media with the `user` option
sources:
  - title: "mount(8)"
    url: https://man7.org/linux/man-pages/man8/mount.8.html
  - title: "umount(8)"
    url: https://man7.org/linux/man-pages/man8/umount.8.html
  - title: "fstab(5)"
    url: https://man7.org/linux/man-pages/man5/fstab.5.html
  - title: "findmnt(8)"
    url: https://man7.org/linux/man-pages/man8/findmnt.8.html
  - title: "systemd.mount(5)"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd.mount.html
  - title: "systemd.automount(5)"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd.automount.html
  - title: "systemd-mount(1)"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd-mount.html
  - title: "losetup(8)"
    url: https://man7.org/linux/man-pages/man8/losetup.8.html
  - title: "sync(1)"
    url: https://man7.org/linux/man-pages/man1/sync.1.html
resources:
  - title: "Arch Wiki: fstab"
    url: https://wiki.archlinux.org/title/Fstab
    kind: guide
    note: "Practical examples of every field, including automounting with systemd."
  - title: "udisks"
    url: https://storaged.org/doc/udisks2-api/latest/
    kind: docs
    note: "The service desktops use to mount removable media under /media for the logged-in user."
---

## The setup

This lesson needs filesystems to mount. Boot the virtual machine with a blank disk and make three:

```console runnable
$ vm stop

$ vm boot --disk data:4G

$ printf '%s\n' 'label: gpt' 'size=1GiB' 'size=1GiB' 'size=1GiB' | vm run 'sfdisk -q /dev/vdb'

$ vm run 'mkfs.ext4 -q -L data /dev/vdb1; mkfs.xfs -q -L logs /dev/vdb2; mkfs.vfat -n USBKEY /dev/vdb3 > /dev/null'

$ vm run 'lsblk -no NAME,FSTYPE,LABEL,MOUNTPOINTS /dev/vdb'
vdb
├─vdb1 ext4 data
├─vdb2 xfs  logs
└─vdb3 vfat USBKEY
```

None is mounted, so none of their files can be reached yet.

## mount and umount

`mount DEVICE FOLDER` attaches a filesystem at a folder, and the folder is called the mount point. It must exist, and whatever was in it is hidden until the filesystem is unmounted:

```console runnable
$ vm run 'mkdir -p /srv/data; touch /srv/data/hidden; mount /dev/vdb1 /srv/data; ls /srv/data'
lost+found

$ vm run 'findmnt /srv/data'
TARGET    SOURCE    FSTYPE OPTIONS
/srv/data /dev/vdb1 ext4   rw,relatime

$ vm run 'umount /srv/data; ls /srv/data'
hidden
```

`hidden` disappeared and came back. It was never touched: the mount only covered it. That's worth knowing, because a filesystem that fails to mount at boot leaves programs writing into the folder underneath, onto `/`, and the files appear lost when the mount comes back.

**`mount`** guessed the type by reading the start of the partition, the way `blkid` does. `-t ext4` says it outright. `lost+found` is a folder every ext filesystem has, where repairs put files whose names were lost.

You can name the filesystem rather than the device, and that's the habit to form:

```console runnable
$ vm run 'mount LABEL=data /srv/data; mount UUID=$(blkid -o value -s UUID /dev/vdb2) /mnt; findmnt -o TARGET,SOURCE,FSTYPE /srv/data; findmnt -o TARGET,SOURCE,FSTYPE /mnt'
TARGET    SOURCE    FSTYPE
/srv/data /dev/vdb1 ext4
TARGET SOURCE    FSTYPE
/mnt   /dev/vdb2 xfs
```

**`umount`** takes either the folder or the device. Note its spelling, with no `n`.

### "target is busy"

A filesystem can't be unmounted while anything uses it: an open file, a process whose current folder is in it, or another mount inside it.

```console runnable
$ vm run 'systemd-run -q --unit=holder -p WorkingDirectory=/srv/data sleep 300; sleep 1; umount /srv/data'
umount: /srv/data: target is busy.

$ vm run 'fuser -vm /srv/data 2>&1'
                     USER        PID ACCESS COMMAND
/srv/data:           root     kernel mount /srv/data
                     root       3168 ..c.. sleep

$ vm run 'systemctl stop holder; umount /srv/data && echo unmounted'
unmounted
```

`systemd-run` started `sleep` as a small service of its own, with its current folder in `/srv/data`, so it outlives the `vm run` that started it. `fuser -vm` lists every process using the filesystem. In `ACCESS`, `c` means it's the current directory, `f` an open file, `e` a running program, and `m` a mapped file such as a library. `fuser` prints the PIDs on standard output and everything else on standard error, which is why `2>&1` is there: through `vm run` the two arrive separately and would come out of order. `lsof /srv/data` gives the same answer with more detail. The fix is always to deal with those processes.

`umount -l`, a *lazy* unmount, detaches it from the tree now and finishes when the last user lets go. Use it to get past a hung network share, not as a habit, since the filesystem stays live and nobody can see it. `umount -f` forces, and on a local filesystem it does nothing useful.

## Mount options

`-o` takes a list of options, and these are the ones to know:

| Option | Effect |
| --- | --- |
| `ro`, `rw` | Read-only, or read and write |
| `noexec` | Programs on it can't be run directly |
| `nosuid` | Set-user-ID and set-group-ID bits are ignored |
| `nodev` | Device files on it don't work |
| `noatime` | Reading a file doesn't update its access time |
| `relatime` | Updates the access time only if it's older than the modification time, or a day old. The default |
| `defaults` | `rw,suid,dev,exec,auto,nouser,async` |
| `remount` | Changes the options of something already mounted |
| `bind` | Mounts a folder at a second place |

`noexec`, `nosuid` and `nodev` belong on anything users can write to that shouldn't hold programs: `/tmp`, a USB stick, an upload folder. A file system that someone else formatted can hold a set-user-ID root shell, or a device file pointing at your disk, and `nosuid` and `nodev` stop both.

```console runnable
$ vm run 'mount -o noexec,nosuid,nodev LABEL=data /srv/data; printf "#!/bin/sh\necho ran\n" > /srv/data/hi; chmod +x /srv/data/hi; /srv/data/hi'
sh: 1: /srv/data/hi: Permission denied

$ vm run 'sh /srv/data/hi'
ran
```

`noexec` stopped the kernel from running the file, but `sh` reading the file as input isn't running it, so it isn't a security boundary against someone who can already run a shell. It stops accidents, and programs that try to execute what they've downloaded.

`remount` changes options in place, with no unmount, and that's how you'd make a filesystem read-only while it's in use:

```console runnable
$ vm run 'mount -o remount,ro /srv/data; touch /srv/data/x'
touch: cannot touch '/srv/data/x': Read-only file system

$ vm run 'mount -o remount,rw /srv/data; findmnt -no OPTIONS /srv/data'
rw,nosuid,nodev,noexec,relatime
```

## What's mounted: findmnt, /proc/mounts and /etc/mtab

The kernel is the authority on what's mounted, and it publishes the list in **`/proc/mounts`**, one line per mount:

```console runnable
$ vm run 'grep -E "^/dev/(vda|vdb)" /proc/mounts'
/dev/vda1 / ext4 rw,relatime,discard,errors=remount-ro,commit=30 0 0
/dev/vda13 /boot ext4 rw,relatime 0 0
/dev/vda15 /boot/efi vfat rw,relatime,fmask=0077,dmask=0077,codepage=437,iocharset=iso8859-1,shortname=mixed,errors=remount-ro 0 0
/dev/vdb2 /mnt xfs rw,relatime,inode64,logbufs=8,logbsize=32k,noquota 0 0
/dev/vdb1 /srv/data ext4 rw,nosuid,nodev,noexec,relatime 0 0
```

The fields are the device, the mount point, the type, the options in force, and two zeros that only mean something in `fstab`. The options include the filesystem's own, such as XFS's `logbufs=8`, which `mount` filled in with defaults.

**`/etc/mtab`** was once a file that `mount` wrote, and it could disagree with the kernel. Now it's a link to the kernel's list, and these two are the same file:

```console runnable
$ vm run 'readlink /etc/mtab; stat -c "%A %N" /proc/mounts'
../proc/self/mounts
lrwxrwxrwx '/proc/mounts' -> 'self/mounts'
```

**`findmnt`** reads the same thing and lays it out. It's the tool to use in practice, since you can pick columns and ask about one mount point, and it takes `-n` for no header and `-o` for columns:

```console runnable
$ vm run 'findmnt -t ext4,xfs,vfat -o TARGET,SOURCE,FSTYPE,SIZE,USE%'
TARGET        SOURCE     FSTYPE   SIZE USE%
/             /dev/vda1  ext4    14.4G  18%
├─/boot       /dev/vda13 ext4   988.4M  19%
│ └─/boot/efi /dev/vda15 vfat   104.3M   6%
├─/mnt        /dev/vdb2  xfs      960M   5%
└─/srv/data   /dev/vdb1  ext4   973.4M   0%

$ vm run 'findmnt -no SOURCE /srv/data; mountpoint /srv/data; mountpoint /srv'
/dev/vdb1
/srv/data is a mountpoint
/srv is not a mountpoint
```

**`mountpoint`** answers one question with its status too, which is what a script wants: `mountpoint -q /srv/data || exit 1`. Plain `mount` with no arguments prints the whole list as well, but it's long, and `findmnt` is better.

## sync

Writes don't go to disk when a program makes them. They go into the **page cache** in memory, and the kernel writes them out a few seconds later, in larger and better-ordered batches. Data waiting to be written is called *dirty*:

```console runnable
$ vm run 'head -c 200M /dev/zero > /srv/data/big; grep -E "^(Dirty|Writeback):" /proc/meminfo'
Dirty:             70956 kB
Writeback:            68 kB

$ vm run 'sync; grep -E "^(Dirty|Writeback):" /proc/meminfo'
Dirty:                 0 kB
Writeback:             0 kB
```

`head` returned with some 70 MiB still dirty, and the rest already written. Once dirty data passes `vm.dirty_background_ratio`, 10% of the memory that could hold it, the kernel starts writing it out in the background while the program carries on; at `vm.dirty_ratio`, 20%, it makes the writer wait. On a machine with more memory, all 200 MiB would have been waiting. **`sync`** waits until every dirty page on every filesystem is on the disk. `sync FILE` waits for one file, and `sync -f FILE` for its whole filesystem.

You need it before pulling out a removable disk, and before cutting the power to a machine in a hurry. `umount` flushes its own filesystem, so the safe way to remove a USB stick is to unmount it, not to sync it.

## Mounting at boot: /etc/fstab

**`/etc/fstab`** lists the filesystems to mount at boot. One line per filesystem, six fields:

```console runnable
$ vm run 'cat /etc/fstab'
LABEL=cloudimg-rootfs	/	 ext4	discard,commit=30,errors=remount-ro	0 1
LABEL=BOOT	/boot	ext4	defaults	0 2
LABEL=UEFI	/boot/efi	vfat	umask=0077	0 1
```

| Field | Example | Meaning |
| --- | --- | --- |
| 1. What | `LABEL=BOOT`, `UUID=…`, `/dev/vdb1` | The filesystem. A label or UUID survives disks being renamed |
| 2. Where | `/boot` | The mount point. `none` for swap |
| 3. Type | `ext4` | The type, or `auto` to detect it |
| 4. Options | `defaults` | What `-o` would take, with some more for boot |
| 5. Dump | `0` | Whether the old `dump` backup program includes it. Always 0 now |
| 6. Pass | `1`, `2`, `0` | The `fsck` order at boot. 1 for `/`, 2 for the others, 0 for never |

Some options make sense only here:

| Option | Effect |
| --- | --- |
| `noauto` | Don't mount at boot, only when asked |
| `nofail` | If it's missing, carry on booting without it |
| `user` | Let any user mount it, and only that user unmount it |
| `users` | Let any user mount it, and any user unmount it |
| `x-systemd.automount` | Mount on first access, not at boot |
| `x-systemd.device-timeout=10s` | Wait this long for the device, not 90 seconds |
| `_netdev` | It needs the network. Wait for it |

`nofail` deserves a sentence of its own. Without it, a missing data disk stops the boot and drops the machine to an emergency shell, which on a server you can't see is a long outage. Put it on everything that isn't needed to boot.

Add a line for `/srv/data`, check the file, and then mount everything it lists:

```console runnable
$ vm run 'umount /srv/data /mnt; echo "UUID=$(blkid -o value -s UUID /dev/vdb1) /srv/data ext4 defaults,noatime,nofail 0 2" >> /etc/fstab; tail -1 /etc/fstab'
UUID=66232132-a55d-42e0-a031-ad131e02ec46 /srv/data ext4 defaults,noatime,nofail 0 2

$ vm run 'findmnt --verify 2>&1; echo status $?'

0 parse errors, 0 errors, 1 warning
   [W] your fstab has been modified, but systemd still uses the old version;
       use 'systemctl daemon-reload' to reload
status 0

$ vm run 'systemctl daemon-reload; mount -a; findmnt -no SOURCE,OPTIONS /srv/data'
/dev/vdb1 rw,noatime
```

**`findmnt --verify`** checks every line: that the device exists, the folder exists, the type matches what's on the disk, and the options are known. Run it every time you change `fstab`. A mistake in this file is found at the next boot otherwise, when the machine stops. Its one warning here is about systemd, and the next command answers it.

**`mount -a`** mounts everything listed that isn't mounted yet, and isn't `noauto`. `mount /srv/data` alone works too: given only a folder, `mount` looks the rest up in `fstab`.

`systemctl daemon-reload` is there because systemd, not `mount`, reads `fstab` at boot, and until it reloads it holds the file as it was. The next section shows how.

Here's what a mistake looks like:

```console runnable
$ vm run 'echo "LABEL=nosuch /srv/gone ext4 defaults 0 2" >> /etc/fstab; findmnt --verify 2>&1; echo status $?'

0 parse errors, 2 errors, 1 warning
/srv/gone
   [E] unreachable on boot required target: No such file or directory
   [E] unreachable on boot required source: LABEL=nosuch
   [W] your fstab has been modified, but systemd still uses the old version;
       use 'systemctl daemon-reload' to reload
status 1

$ vm run 'sed -i "/nosuch/d" /etc/fstab; systemctl daemon-reload'
```

Two errors: the folder `/srv/gone` doesn't exist, and nothing has the label `nosuch`. The count comes first because `findmnt` writes it on standard error, straight away, and the details on standard output, which waits in a buffer until it ends. Left in, that line would make the next boot wait for a disk labelled `nosuch` and then stop in emergency mode, since it has no `nofail`. The `sed` takes it out again.

### Spaces in fstab

Fields are separated by spaces, so a mount point with a space in it is written with `\040`, the octal code for a space. **`fstab-decode`** turns such fields back into ordinary arguments, for scripts that read `fstab` and pass its fields to commands:

```console runnable
$ vm run 'fstab-decode echo "/media/My\040Disk"'
/media/My Disk
```

## systemd mount units

At boot, `systemd-fstab-generator` reads `fstab` and writes a **mount unit** for each line, and systemd mounts the filesystems in the right order with them. That's why `daemon-reload` mattered. The unit is named after its mount point, with slashes made into dashes:

```console runnable
$ vm run 'systemctl cat srv-data.mount'
# /run/systemd/generator/srv-data.mount
# Automatically generated by systemd-fstab-generator

[Unit]
Documentation=man:fstab(5) man:systemd-fstab-generator(8)
SourcePath=/etc/fstab
Requires=systemd-fsck@dev-disk-by\x2duuid-66232132\x2da55d\x2d42e0\x2da031\x2dad131e02ec46.service
After=systemd-fsck@dev-disk-by\x2duuid-66232132\x2da55d\x2d42e0\x2da031\x2dad131e02ec46.service
After=blockdev@dev-disk-by\x2duuid-66232132\x2da55d\x2d42e0\x2da031\x2dad131e02ec46.target

[Mount]
What=/dev/disk/by-uuid/66232132-a55d-42e0-a031-ad131e02ec46
Where=/srv/data
Type=ext4
Options=defaults,noatime,nofail

$ vm run 'systemctl is-active srv-data.mount'
active
```

The `2` at the end of the `fstab` line, the order for `fsck`, became the `Requires=` and `After=` on `systemd-fsck@…`: the filesystem is checked before it is mounted, and `After=blockdev@…` waits for its device. You can write a unit like that yourself, under `/etc/systemd/system`, instead of an `fstab` line. Its name has to match its `Where=` exactly, and `systemd-escape` makes the name for you:

```console runnable
$ vm run 'systemd-escape -p --suffix=mount /srv/logs'
srv-logs.mount

$ vm run 'systemd-escape -p --suffix=mount "/srv/my data"'
srv-my\x20data.mount
```

```sh runnable
cat > /tmp/srv-logs.mount <<'EOF'
[Unit]
Description=Logs disk

[Mount]
What=/dev/disk/by-label/logs
Where=/srv/logs
Type=xfs
Options=noatime

[Install]
WantedBy=local-fs.target
EOF
```

```console runnable
$ vm run 'cat > /etc/systemd/system/srv-logs.mount; systemctl daemon-reload; systemctl enable --now srv-logs.mount' < /tmp/srv-logs.mount
Created symlink '/etc/systemd/system/local-fs.target.wants/srv-logs.mount' → '/etc/systemd/system/srv-logs.mount'.

$ vm run 'findmnt -no SOURCE,FSTYPE /srv/logs'
/dev/vdb2 xfs
```

systemd made `/srv/logs` because it didn't exist. Why write a unit rather than a line? A unit can say what it depends on, with `Requires=` and `After=`, and it can be turned on and off with `systemctl` like a service. For a filesystem that only matters with one service, that's tidier. For an ordinary disk, the `fstab` line is simpler, and both end up as the same unit.

### Automount units

An **automount unit** watches a folder and mounts the matching mount unit the first time anything looks in it. It has the same name with `.automount`:

```console runnable
$ vm run 'systemctl disable --now srv-logs.mount 2> /dev/null; printf "[Automount]\nWhere=/srv/logs\nTimeoutIdleSec=60\n\n[Install]\nWantedBy=local-fs.target\n" > /etc/systemd/system/srv-logs.automount; systemctl daemon-reload; systemctl enable --now srv-logs.automount 2>&1'
Created symlink '/etc/systemd/system/local-fs.target.wants/srv-logs.automount' → '/etc/systemd/system/srv-logs.automount'.

$ vm run 'findmnt -no FSTYPE /srv/logs'
autofs

$ vm run 'ls /srv/logs; findmnt -no FSTYPE /srv/logs | tail -1'
xfs
```

Before anything looked, `/srv/logs` was an `autofs` trap set by the kernel. `ls` walked into it, systemd mounted the real filesystem on top, and `ls` carried on. `TimeoutIdleSec=60` unmounts it again after a minute with nothing using it. That's ideal for a network share or a disk you rarely use: the boot doesn't wait for it, and nothing stays mounted when nothing needs it. In `fstab` the same is `x-systemd.automount,x-systemd.idle-timeout=60`.

### systemd-mount

**`systemd-mount`** is `mount` that goes through systemd, making a transient unit. **`systemd-umount`** is its pair:

```console runnable
$ vm run 'mkdir -p /srv/usb; systemd-mount /dev/vdb3 /srv/usb'
Started unit srv-usb.mount for mount point: /srv/usb

$ vm run 'systemctl is-active srv-usb.mount; systemd-umount /srv/usb'
active
Stopped unit srv-usb.mount for mount point: /srv/usb
```

Its main use is `systemd-mount --automount=yes`, which sets up an automount for a device on the spot, with nothing to write.

## A filesystem in a file

A filesystem doesn't need a disk. A **loop device** makes an ordinary file look like a block device, which is how disk images, ISO files and container images are mounted:

```console runnable
$ vm run 'truncate -s 100M /root/disk.img; mkfs.ext4 -q /root/disk.img; losetup -f --show /root/disk.img'
/dev/loop0

$ vm run 'losetup -l -O NAME,BACK-FILE /dev/loop0'
NAME       BACK-FILE
/dev/loop0 /root/disk.img

$ vm run 'mount /dev/loop0 /mnt; findmnt -no SOURCE,FSTYPE /mnt; umount /mnt; losetup -d /dev/loop0'
/dev/loop0 ext4
```

`losetup -f --show` attaches the file to the first free loop device and prints its name. Nothing else here uses a loop device, so it's `loop0`. `losetup -d` detaches it. `mount -o loop /root/disk.img /mnt` does both steps at once and detaches the loop device again at `umount`, which is what you'd type day to day.

## Removable media and users

Mounting needs root. The `user` option in `fstab` is the old way of letting one particular filesystem be mounted by anyone:

```console runnable
$ vm run 'mkdir -p /media/usb; echo "LABEL=USBKEY /media/usb vfat user,noauto,uid=learner,gid=learner,umask=022 0 0" >> /etc/fstab; systemctl daemon-reload'

$ vm run 'runuser -u learner -- mount /media/usb; findmnt -no SOURCE,OPTIONS /media/usb'
/dev/vdb3 rw,nosuid,nodev,noexec,relatime,uid=1000,gid=1000,fmask=0022,dmask=0022,codepage=437,iocharset=iso8859-1,shortname=mixed,errors=remount-ro

$ vm run 'runuser -u learner -- touch /media/usb/mine; stat -c "%A %U %G %s" /media/usb/mine'
-rwxr-xr-x learner learner 0

$ vm run 'runuser -u learner -- umount /media/usb && echo unmounted'
unmounted
```

`runuser -u learner --` runs a command as `learner`, as `su` would without asking for a password, because `vm run` is root. Three things are worth reading:

- **The user only typed the folder.** Everything else came from `fstab`, so a user can mount exactly what root listed, where root said, and nothing else.
- **`user` implies `noexec,nosuid,nodev`**, which appeared without being asked for: a user's stick can't smuggle in a set-user-ID program.
- **`uid=` and `umask=` are VFAT options.** VFAT has no owners, so the mount decides one for every file. That's how `learner` owns `mine`, and why every file shows `x`.

### /media/ and udisks

On a desktop, nobody edits `fstab` for a USB stick. A service called **udisks** mounts removable media when the logged-in user asks, normally through the file manager, under **`/media/`**, in a folder named for the user and the filesystem's label, such as `/media/learner/USBKEY`. Its command-line tool is `udisksctl mount -b /dev/sdb1`, and polkit decides who may. The FHS sets aside `/media` for removable media and `/mnt` for temporary mounts by the administrator, which is why this lesson used `/mnt` for a quick test.

This virtual machine is a server image with no udisks, so `fstab`'s `user` option is the way to do it here.

```quiz
id: mn-hidden
question: "A data disk fails to mount at boot, and an application writes 50 GB to `/srv/data` anyway. Where did it go?"
options:
  - text: "Into the empty folder `/srv/data` on the root filesystem, where it'll be hidden when the disk is mounted"
    correct: true
  - text: "Nowhere: writes to an unmounted mount point fail"
  - text: "Into the page cache, to be written when the disk appears"
  - text: "Into `/proc/mounts`, which buffers writes for missing filesystems"
explain: "A mount point is an ordinary folder until something's mounted on it. That's a reason for `nofail` plus monitoring, or for a check in the service that it's really a mount point."
```

```quiz
id: mn-mtab
question: "What's `/etc/mtab` on this system?"
options:
  - text: "A link to the kernel's own list of mounts, so it can't disagree with `/proc/mounts`"
    correct: true
  - text: "A file `mount` updates, which can drift from the kernel"
  - text: "A copy of `/etc/fstab` made at boot"
  - text: "The list of filesystems systemd will mount next"
explain: "`readlink /etc/mtab` gives `../proc/self/mounts`. In the past it was written by `mount`, and it could be wrong."
```

```quiz
id: mn-verify
question: "You've added a line to `/etc/fstab` on a remote server. What should you run before rebooting?"
options:
  - text: "`findmnt --verify`, then `mount -a` to see it work"
    correct: true
  - text: "`sync`, so the change reaches the disk"
  - text: "`systemctl restart local-fs.target`"
  - text: "Nothing: errors in `fstab` are skipped at boot"
explain: "A bad line without `nofail` stops the boot. `--verify` finds most mistakes and `mount -a` finds the rest, while you can still fix them."
```

```quiz
id: mn-sync
question: "`dd` copies a 2 GB image to a USB stick and returns at once. What's true?"
options:
  - text: "Much of it may still be in memory; `sync`, or unmounting, waits until it's written"
    correct: true
  - text: "It's on the stick, since `dd` writes directly"
  - text: "It failed, as 2 GB can't be written instantly"
  - text: "It's in the journal and will reach the stick at the next mount"
explain: "Writes land in the page cache as dirty pages. `Dirty:` in `/proc/meminfo` shows how much is waiting."
```

```quiz
id: mn-automount
question: "What does `findmnt` show at an automount point that nothing has used yet?"
options:
  - text: "An `autofs` filesystem, the trap that triggers the real mount"
    correct: true
  - text: "Nothing: it's an ordinary empty folder until used"
  - text: "The real filesystem, mounted read-only"
  - text: "A `tmpfs` that holds writes until the mount"
explain: "The kernel's autofs catches the first access and asks systemd to mount the unit on top of it."
```

```quiz
id: mn-user-option
question: "With `user` in `fstab`, why is the stick mounted `noexec,nosuid,nodev` though those weren't asked for?"
options:
  - text: "`user` implies them, so a user can't bring in a set-user-ID program or a device file"
    correct: true
  - text: "VFAT can't store those bits, so the kernel adds them"
  - text: "The `noauto` option implies them"
  - text: "systemd adds them to everything outside `/srv`"
explain: "You can put `exec` after `user` to turn one back on, if you must."
```

## The commands

| Command | What it does |
| --- | --- |
| `mount DEVICE FOLDER`, `mount LABEL=X FOLDER` | Mounts a filesystem |
| `mount -o OPTIONS …`, `mount -o remount,ro FOLDER` | Mounts with options, or changes them in place |
| `mount FOLDER` | Mounts what `fstab` says goes there |
| `mount -a` | Mounts everything in `fstab` that isn't mounted, or `noauto` |
| `umount FOLDER`, `umount -l FOLDER` | Unmounts, or detaches now and finishes later |
| `fuser -vm FOLDER` | Lists processes using a filesystem |
| `findmnt`, `findmnt -no SOURCE FOLDER` | Shows mounts, or one fact about one |
| `findmnt --verify` | Checks `/etc/fstab` |
| `mountpoint FOLDER` | Says whether a folder is a mount point |
| `cat /proc/mounts` | The kernel's list of mounts; `/etc/mtab` is a link to it |
| `sync`, `sync -f FILE` | Writes all dirty data, or one filesystem's |
| `systemd-escape -p --suffix=mount PATH` | Makes a mount unit's name |
| `systemctl enable --now NAME.mount` | Turns on a mount unit |
| `systemd-mount DEVICE FOLDER`, `systemd-umount FOLDER` | Mounts through a transient unit |
| `fstab-decode COMMAND ARGS` | Runs a command with `\040` and the like decoded |
| `runuser -u USER -- COMMAND` | Runs a command as a user, from root |
| `losetup -f --show FILE`, `losetup -d DEVICE` | Attaches a file to a loop device, or detaches it |
| `mount -o loop FILE FOLDER` | Mounts a filesystem held in a file |

```mistakes
- **Editing `/etc/fstab` without `findmnt --verify`.** A typo surfaces at the next boot, as an emergency shell.
- **Leaving out `nofail` on a data disk.** Its absence stops the whole boot. Only what's needed to boot should be able to stop it.
- **Using `/dev/sdb1` in `fstab`.** Device names follow discovery order. Use `UUID=` or `LABEL=`.
- **Unmounting with `umount -l` to get past "busy".** The filesystem stays in use, invisibly, and pulling the disk then loses data. Find the users with `fuser -vm`.
- **Pulling out a stick after copying.** The copy may still be in memory. Unmount first, and wait for it to return.
- **Naming a mount unit freehand.** `srv-logs.mount` must match `Where=/srv/logs` exactly, or systemd refuses it. Use `systemd-escape`.
- **Forgetting `systemctl daemon-reload` after editing `fstab`.** systemd keeps using the units it generated from the old file.
```

## Practice

These tasks use the virtual machine with a blank disk. Each setup boots it fresh and makes the filesystems: `/dev/vdb1` ext4 labelled `data`, `/dev/vdb2` XFS labelled `logs`, `/dev/vdb3` VFAT labelled `USBKEY`.

```task
id: mn-fstab
title: Mount a disk at boot
goal: |
  In the virtual machine:

  - Add a line to `/etc/fstab` that mounts the filesystem labelled `data` at `/srv/data`, by its **UUID**, with the options `noatime` and `nofail`, checked at boot after the root.
  - Make the file pass `findmnt --verify`.
  - Mount it now from the file, without typing the device.
setup: |
  vm stop
  vm boot --disk data:4G
  printf '%s\n' 'label: gpt' 'size=1GiB' 'size=1GiB' 'size=1GiB' | vm run 'sfdisk -q /dev/vdb'
  vm run 'mkfs.ext4 -q -L data /dev/vdb1; mkfs.xfs -q -L logs /dev/vdb2; mkfs.vfat -n USBKEY /dev/vdb3 > /dev/null'
hints:
  - '`blkid -o value -s UUID /dev/vdb1` gives the UUID. The line is `UUID=… /srv/data ext4 noatime,nofail 0 2`.'
  - 'Make the folder, then `systemctl daemon-reload` and `mount /srv/data`, or `mount -a`.'
checks:
  - name: fstab mounts /srv/data by UUID, checked after root
    run: |
      vm run 'u=$(blkid -o value -s UUID /dev/vdb1); awk -v u="UUID=$u" "\$1 == u && \$2 == \"/srv/data\" && \$6 == 2 {print \"ok\"}" /etc/fstab'
    expect: ok
    timeout: 300
  - name: its options include noatime and nofail
    run: |
      vm run 'awk "\$2 == \"/srv/data\" {print \$4}" /etc/fstab | tr , "\n" | grep -cxE "noatime|nofail"'
    expect: "2"
  - name: fstab passes findmnt --verify
    run: |
      vm run 'findmnt --verify > /dev/null 2>&1 && echo clean'
    expect: clean
  - name: it is mounted with noatime
    run: |
      vm run 'findmnt -no SOURCE,OPTIONS /srv/data | grep -c "^/dev/vdb1 .*noatime"'
    expect: "1"
solution: |
  vm run 'mkdir -p /srv/data; echo "UUID=$(blkid -o value -s UUID /dev/vdb1) /srv/data ext4 noatime,nofail 0 2" >> /etc/fstab'
  vm run 'systemctl daemon-reload; mount /srv/data'
```

```task
id: mn-unit
title: Mount on first use with systemd
goal: |
  In the virtual machine, without touching `/etc/fstab`:

  - Write a mount unit that mounts the filesystem labelled `logs` at `/srv/logs`.
  - Write an automount unit for it, so it's mounted the first time something looks in `/srv/logs`, and enable it so it would come back at boot.
  - Leave the automount active and the filesystem not yet mounted.
setup: |
  vm stop
  vm boot --disk data:4G
  printf '%s\n' 'label: gpt' 'size=1GiB' 'size=1GiB' 'size=1GiB' | vm run 'sfdisk -q /dev/vdb'
  vm run 'mkfs.ext4 -q -L data /dev/vdb1; mkfs.xfs -q -L logs /dev/vdb2; mkfs.vfat -n USBKEY /dev/vdb3 > /dev/null'
hints:
  - 'The units are `/etc/systemd/system/srv-logs.mount` with `[Mount]` `What=/dev/disk/by-label/logs` and `Where=/srv/logs`, and `srv-logs.automount` with `[Automount]` `Where=/srv/logs` and an `[Install]` section.'
  - 'Write each with `printf ''…'' | vm run ''cat > /etc/systemd/system/…''`, then `systemctl daemon-reload` and `systemctl enable --now srv-logs.automount`. Enable the automount, not the mount.'
checks:
  - name: the automount is enabled and active
    run: |
      vm run 'echo $(systemctl is-enabled srv-logs.automount) $(systemctl is-active srv-logs.automount)'
    expect: enabled active
    timeout: 300
  - name: fstab has no line for /srv/logs
    run: |
      vm run 'awk "\$2 == \"/srv/logs\"" /etc/fstab | wc -l'
    expect: "0"
  - name: looking in /srv/logs mounts the XFS filesystem
    # the first look waits for the mount, which can take longer than the default 30 s in an emulated
    # VM under load; on give-up it prints the state of both units instead of timing out silently
    run: |
      vm run 'timeout 100 ls /srv/logs > /dev/null; t=$(findmnt -no FSTYPE /srv/logs | tail -1); [ "$t" = xfs ] && echo xfs || systemctl --no-pager status srv-logs.automount srv-logs.mount 2>&1 | head -20'
    expect: xfs
    timeout: 120
solution: |
  printf '%s\n' '[Mount]' 'What=/dev/disk/by-label/logs' 'Where=/srv/logs' 'Type=xfs' | vm run 'cat > /etc/systemd/system/srv-logs.mount'
  printf '%s\n' '[Automount]' 'Where=/srv/logs' '' '[Install]' 'WantedBy=local-fs.target' | vm run 'cat > /etc/systemd/system/srv-logs.automount'
  vm run 'systemctl daemon-reload; systemctl enable --now srv-logs.automount'
```

```task
id: mn-user
title: Let a user mount a stick
goal: |
  In the virtual machine, set things up so that `learner`, without `sudo`, can run `mount /media/usb` to mount the VFAT filesystem labelled `USBKEY` there, and `umount /media/usb` to unmount it. The files on it should belong to `learner`.

  Leave it unmounted, and don't mount it at boot.
setup: |
  vm stop
  vm boot --disk data:4G
  printf '%s\n' 'label: gpt' 'size=1GiB' 'size=1GiB' 'size=1GiB' | vm run 'sfdisk -q /dev/vdb'
  vm run 'mkfs.ext4 -q -L data /dev/vdb1; mkfs.xfs -q -L logs /dev/vdb2; mkfs.vfat -n USBKEY /dev/vdb3 > /dev/null'
hints:
  - 'The line is `LABEL=USBKEY /media/usb vfat user,noauto,uid=learner,gid=learner 0 0`, and the folder has to exist.'
  - 'Try it with `vm run ''runuser -u learner -- mount /media/usb''`, and unmount the same way.'
checks:
  - name: it is not mounted now
    run: |
      vm run 'mountpoint -q /media/usb && echo mounted || echo not'
    expect: not
    timeout: 300
  - name: learner can mount it, and owns its files
    run: |
      vm run 'runuser -u learner -- mount /media/usb && stat -c %U /media/usb'
    expect: learner
  - name: learner can unmount it
    run: |
      vm run 'runuser -u learner -- umount /media/usb && { mountpoint -q /media/usb || echo gone; }'
    expect: gone
  - name: it would not be mounted at boot
    run: |
      vm run 'awk "\$2 == \"/media/usb\" {print \$4}" /etc/fstab | tr , "\n" | grep -cx noauto'
    expect: "1"
solution: |
  vm run 'mkdir -p /media/usb; echo "LABEL=USBKEY /media/usb vfat user,noauto,uid=learner,gid=learner 0 0" >> /etc/fstab; systemctl daemon-reload'
```
