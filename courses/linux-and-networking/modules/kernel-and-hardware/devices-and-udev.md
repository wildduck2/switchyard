---
id: devices-and-udev
title: "Devices and udev"
summary: "Device nodes in /dev, block and character devices, major and minor numbers and mknod; how a device being plugged in becomes a node, a module and a stable name through udev; watching events with udevadm monitor, querying a device with udevadm info, and writing a rule that names one."
minutes: 40
objectives:
  - Read a device node, and tell a block device from a character device
  - Say what major and minor numbers are, and make a node with `mknod`
  - Say what the kernel does at a hot-plug and what udev does, and in which order
  - Watch events with `udevadm monitor`
  - Query a device with `udevadm info`, and find the attributes to match
  - Write a rule in `/etc/udev/rules.d/` that names a disk, test it, and load it
  - Use the stable names in `/dev/disk/`
sources:
  - title: "udev(7)"
    url: https://man7.org/linux/man-pages/man7/udev.7.html
  - title: "udevadm(8)"
    url: https://man7.org/linux/man-pages/man8/udevadm.8.html
  - title: "mknod(1)"
    url: https://man7.org/linux/man-pages/man1/mknod.1.html
  - title: "The kernel's list of device numbers"
    url: https://docs.kernel.org/admin-guide/devices.html
resources:
  - title: "systemd-udevd.service(8)"
    url: https://man7.org/linux/man-pages/man8/systemd-udevd.service.8.html
    kind: reference
    note: "The daemon itself, with its settings in /etc/udev/udev.conf."
  - title: "Predictable network interface names"
    url: https://systemd.io/PREDICTABLE_INTERFACE_NAMES/
    kind: article
    note: "Why the interface here is enp0s7, and what its name is built from. udev does this too."
---

## Files that are not files

Programs get to most hardware through **`/dev/`**. A device file holds no data. It is a name, with two numbers that say which driver answers when the file is opened:

```console runnable
$ vm

$ ls -l /dev/vda /dev/vda1 /dev/null /dev/tty1 /dev/urandom | awk '{print $1, $5, $6, $NF}'
crw-rw-rw- 1, 3 /dev/null
crw------- 4, 1 /dev/tty1
crw-rw-rw- 1, 9 /dev/urandom
brw-rw---- 253, 0 /dev/vda
brw-rw---- 253, 1 /dev/vda1

$ stat -c '%n %F major=%Hr minor=%Lr' /dev/vda /dev/null
/dev/vda block special file major=253 minor=0
/dev/null character special file major=1 minor=3
```

The first character of `ls -l` is the type, and in the spot where a size would be, there are two numbers:

- **`b`**, a block device, has data in fixed-size blocks that can be read in any order, such as a disk.
- **`c`**, a character device, is a stream of bytes, such as a terminal or `/dev/null`.
- The **major** number says which driver. The **minor** says which device of that driver. So `253,0` is the first disk of the virtio driver, and `253,1` its first partition.

The list of drivers and their numbers is in `/proc/devices`, and the same numbers appear in `/sys`. Old drivers such as `mem`, at 1, and the terminals, at 4, have the same number on every Linux machine. Newer ones, such as virtio's disks, take a free number as they start, counting down from 254, so theirs can differ from one machine or kernel to the next. The file has two lists, character devices first and then block devices, and each has numbers of its own, so `252` is `tpm` in one and `device-mapper` in the other:

```console runnable
$ grep -E '^ *(1|4|252|253) ' /proc/devices
  1 mem
  4 /dev/vc/0
  4 tty
  4 ttyS
252 tpm
253 pwm
252 device-mapper
253 virtblk

$ ls -l /sys/dev/block/253:0 | cut -d" " -f9-
/sys/dev/block/253:0 -> ../../devices/pci0000:00/0000:00:01.0/virtio0/block/vda
```

The name means nothing to the kernel, and the numbers everything. **`mknod`** makes a node by hand, and a name you pick works as well as the proper one:

```console runnable
$ sudo mknod mynull c 1 3; sudo chmod 666 mynull

$ ls -l mynull | cut -d" " -f1,5-6
crw-rw-rw- 1, 3

$ echo gone > mynull; wc -c < mynull
0

$ sudo mknod mydisk b 253 0; sudo head -c 512 mydisk | tail -c 2 | od -A n -t x1
 55 aa
```

`mydisk` is the whole of the first disk, and that `55 aa` is the signature that ends a boot sector. So making a device node gives access to whatever it points to, and that is why only root can do it. It is also why `nodev` is a mount option, and `/tmp` here has it. The same node, moved there, opens nothing:

```console runnable
$ sudo mv mynull /tmp/; cat /tmp/mynull
cat: /tmp/mynull: Permission denied

$ findmnt -n -o FSTYPE,OPTIONS /tmp | cut -d, -f1-3
tmpfs rw,nosuid,nodev

$ sudo rm /tmp/mynull mydisk
```

Nobody uses `mknod` for daily work now, but containers and rescue shells do, and it is what was once used to fill `/dev` with thousands of nodes, in case the devices existed.

## Who makes them?

`/dev` is not on a disk, and it would be useless if it were. It is a filesystem of its own, and the kernel fills it:

```console runnable
$ findmnt -n -o FSTYPE,SOURCE /dev
devtmpfs udev

$ ls /dev | wc -l
202

$ ls -l /dev/disk/by-uuid | wc -l
4
```

So there are two actors, and they do different things when a device shows up:

```figure udev-path
A disk is plugged in and the kernel's driver finds it. An arrow goes right to devtmpfs, where the kernel makes /dev/vdb itself. A second arrow goes from the kernel down through a uevent on a netlink socket to systemd-udevd. udevd reads rules from /usr/lib/udev/rules.d and /etc/udev/rules.d, and from there four arrows lead to what the rules do: load a module with modprobe, set the owner and mode of the node, make links like /dev/disk/by-uuid, and rename a network interface. Finally, udev sends its own event on, for programs waiting for the device, such as systemd, which starts any unit that wants it.
```

1. The **kernel** finds the device, and makes the node in `/dev` itself, through `devtmpfs`, with a default name such as `vdb`. It then sends a **uevent**, a small message with what it knows, on a netlink socket.
2. **`systemd-udevd`** receives that, and works through its **rules**. They load a driver, fix the ownership, and add the useful links.
3. udevd sends a second event of its own, to tell other programs that the device is now ready. That is what they should wait for.

Those events can be watched. Do this from the node, as you plug in a disk. Leave the shell in the machine and use `vm run`, which runs one command as root, and put the watcher in the background, with its output in a file. The old command for this was `udevmonitor`, and today it is **`udevadm monitor`**:

```console runnable
$ exit
logout

$ vm run 'setsid -f timeout 40 udevadm monitor --kernel --udev --subsystem-match=block > /tmp/mon.txt 2>&1 < /dev/null'

$ vm disk extra 1G

$ vm run 'for i in 1 2 3 4 5 6 7 8 9 10; do [ -e /dev/disk/by-id/virtio-extra ] && break; sleep 1; done; udevadm settle; cut -c 1-100 /tmp/mon.txt'
monitor will print the received events for:
UDEV - the event which udev sends out after rule processing
KERNEL - the kernel uevent

KERNEL[129.786623] add      /devices/pci0000:00/0000:00:03.0/0000:01:00.0/virtio3/block/vdb (block)
UDEV  [130.513236] add      /devices/pci0000:00/0000:00:03.0/0000:01:00.0/virtio3/block/vdb (block)
```

Each change arrives twice. `KERNEL` is the raw event, and `UDEV` is the same thing with the rules done, most of a second later here, on a machine that is emulated and slow. `--property` prints each event's full contents, and the unfiltered form shows that one disk produces events from PCI and virtio too.

Now take it out, and watch again:

```console runnable
$ vm run 'lsblk -d -n -o NAME,SIZE,SERIAL /dev/vdb; ls -l /dev/disk/by-id | grep -c extra'
vdb    1G extra
1

$ vm unplug extra

$ vm run 'for i in 1 2 3 4 5 6 7 8 9 10; do [ -e /dev/vdb ] || break; sleep 1; done; grep -c "^.*remove.*block/vdb" /tmp/mon.txt; ls /dev/vdb 2>&1 | cut -d" " -f4-'
2
'/dev/vdb': No such file or directory
```

## Querying a device

**`udevadm info`** prints everything udev knows about a device: its properties, the links it gave it, and the attributes in `/sys`:

```console runnable
$ vm disk extra 1G

$ vm run 'for i in 1 2 3 4 5 6 7 8 9 10; do [ -e /dev/vdb ] && break; sleep 1; done; udevadm settle; udevadm info /dev/vdb | cut -c1-70'
P: /devices/pci0000:00/0000:00:03.0/0000:01:00.0/virtio3/block/vdb
M: vdb
J: b253:16
U: block
T: disk
D: b 253:16
N: vdb
L: 0
S: disk/by-path/virtio-pci-0000:01:00.0
S: disk/by-path/pci-0000:01:00.0
S: disk/by-id/virtio-extra
S: disk/by-diskseq/13
Q: 13
E: DEVPATH=/devices/pci0000:00/0000:00:03.0/0000:01:00.0/virtio3/block
E: DEVNAME=/dev/vdb
E: DEVTYPE=disk
E: DISKSEQ=13
E: MAJOR=253
E: MINOR=16
E: SUBSYSTEM=block
E: USEC_INITIALIZED=144108335
E: ID_SERIAL=extra
E: ID_PATH=pci-0000:01:00.0
E: ID_PATH_TAG=pci-0000_01_00_0
E: DEVLINKS=/dev/disk/by-path/virtio-pci-0000:01:00.0 /dev/disk/by-pat
E: TAGS=:systemd:
E: CURRENT_TAGS=:systemd:

$ vm run 'udevadm info -q property --property=ID_SERIAL --value /dev/vdb'
extra
```

The letter says what each line is: `P` the path in `/sys`, `N` the name, `S` a link, and `E` a property. The rest: `M` is the last part of the path, `J` and `D` the device numbers, `U` and `T` the subsystem and the kind of device, and `L` the priority of the links, for when two devices want the same one. `Q` is the disk's sequence number. The kernel gives each disk it sets up the next one, so a name that comes back, such as `vdb`, never has an old disk's number. Two more forms give what you need to write a rule. `-a`, for attributes, climbs from the device through each of its parents:

```console runnable
$ vm run 'udevadm info -a /dev/vdb | sed -n 8,18p | cut -c1-90'
  looking at device '/devices/pci0000:00/0000:00:03.0/0000:01:00.0/virtio3/block/vdb':
    KERNEL=="vdb"
    SUBSYSTEM=="block"
    DRIVER==""
    ATTR{alignment_offset}=="0"
    ATTR{cache_type}=="write back"
    ATTR{capability}=="0"
    ATTR{discard_alignment}=="0"
    ATTR{diskseq}=="13"
    ATTR{events}==""
    ATTR{events_async}==""
```

## Stable names

Those links in `/dev/disk/` are the point of it all. Kernel names depend on the order things were found in, and `vdb` can be another disk next boot. A link built from what the device **is** does not change:

```console runnable
$ vm run 'ls /dev/disk; ls -l /dev/disk/by-label /dev/disk/by-id | cut -d" " -f9-'
by-designator
by-diskseq
by-id
by-label
by-partlabel
by-partuuid
by-path
by-uuid
/dev/disk/by-id:

ata-QEMU_DVD-ROM_QM00005 -> ../../sr0
virtio-extra -> ../../vdb

/dev/disk/by-label:

BOOT -> ../../vda13
UEFI -> ../../vda15
cloudimg-rootfs -> ../../vda1
```

| Link | Built from | It changes when |
| --- | --- | --- |
| `by-uuid` | The filesystem's id | You make a new filesystem |
| `by-label` | The filesystem's label | You relabel, and is not guaranteed unique |
| `by-id` | Model and serial number | The disk is replaced |
| `by-path` | Which slot it is in | You move it |
| `by-partuuid` | The partition table's id | You re-partition |
| `by-partlabel` | The partition's name in a GPT table, such as `cloudimg-rootfs` | You rename the partition |
| `by-designator` | What the partition is for, from its GPT type: `root`, `esp`, `xbootldr` | You change its type |
| `by-diskseq` | The disk's sequence number, `Q` above | The disk is set up again, even the same one |

An `fstab` line should use the UUID, as the disks module shows. Where these links come from is ordinary text:

```console runnable
$ vm run 'ls /usr/lib/udev/rules.d | wc -l; ls /usr/lib/udev/rules.d | grep -E "60-persistent-storage|80-net-setup|99-systemd"; grep -m 1 -n "by-uuid/\$env" /usr/lib/udev/rules.d/60-persistent-storage.rules'
124
60-persistent-storage-dm.rules
60-persistent-storage-mtd.rules
60-persistent-storage-tape.rules
60-persistent-storage.rules
80-net-setup-link.rules
99-systemd.rules
138:ENV{ID_FS_USAGE}=="filesystem|other|crypto", ENV{ID_FS_UUID_ENC}=="?*", SYMLINK+="disk/by-uuid/$env{ID_FS_UUID_ENC}"
```

## A rule of your own

Rules live in two places, sorted together by name, with a file in `/etc` replacing one of the same name in `/usr/lib`:

| Folder | Who writes it |
| --- | --- |
| `/usr/lib/udev/rules.d/` | Packages |
| **`/etc/udev/rules.d/`** | You |
| `/run/udev/rules.d/` | Generated for this boot |

**`/etc/udev/`** also holds `udev.conf`, for the daemon's settings. A rule is one line of comma-separated parts. `==` and `!=` are tests, which all have to match, and `=` and `+=` are actions:

```text
SUBSYSTEM=="block", ENV{ID_SERIAL}=="extra", SYMLINK+="coursedisk", GROUP="learner", MODE="0660"
```

| Key | Meaning |
| --- | --- |
| `KERNEL`, `SUBSYSTEM`, `ACTION`, `DRIVER` | The event and the device |
| `ATTR{x}` | A value in the device's `/sys` folder |
| `ATTRS{x}`, `SUBSYSTEMS`, `DRIVERS` | The same, on this device or **any parent** |
| `ENV{x}` | A property, or as an action, sets one |
| `SYMLINK+=` | Adds a link in `/dev` |
| `OWNER=`, `GROUP=`, `MODE=` | The node's permissions |
| `RUN+=` | Runs a short program afterwards |
| `TAG+="systemd"` | Makes systemd treat it as a unit |

Write it, then test it. **`udevadm test`** runs the rules for one device, and changes nothing:

```console runnable
$ vm run 'printf "%s\n" "SUBSYSTEM==\"block\", ENV{ID_SERIAL}==\"extra\", SYMLINK+=\"coursedisk\", GROUP=\"learner\", MODE=\"0660\"" > /etc/udev/rules.d/70-course.rules; cat /etc/udev/rules.d/70-course.rules'
SUBSYSTEM=="block", ENV{ID_SERIAL}=="extra", SYMLINK+="coursedisk", GROUP="learner", MODE="0660"

$ vm run 'udevadm test /sys/block/vdb 2>&1 | grep 70-course'
Reading rules file: /etc/udev/rules.d/70-course.rules
/etc/udev/rules.d/70-course.rules:1 Group learner configured to own a device node is not a system group. Support for device node ownership by non-system accounts is deprecated and will be removed in the future.
vdb: /etc/udev/rules.d/70-course.rules:1 GROUP="learner": Set group ID: 1000
vdb: /etc/udev/rules.d/70-course.rules:1 MODE="0660": Set mode: 0660
vdb: /etc/udev/rules.d/70-course.rules:1 SYMLINK+="coursedisk": Added device node symlink "coursedisk".

$ vm run 'ls /dev/coursedisk 2>&1 | cut -d" " -f4-'
'/dev/coursedisk': No such file or directory
```

A test shows it would work, but no link exists. It also warns that `learner` is not a system group. A device owned through an ordinary user's group still works, but that is on its way out, and a later systemd will refuse it. A group made for devices, such as `disk`, or a system group of your own from `groupadd -r`, is the lasting choice. Two more steps are needed for a device that is already here: `udevadm control --reload` makes the daemon read its rules, and **`udevadm trigger`** replays the event as if the device had just appeared. A device plugged in later needs only the first:

```console runnable
$ vm run 'udevadm control --reload; udevadm trigger --action=add /sys/block/vdb; udevadm settle; ls -l /dev/coursedisk | cut -d" " -f9-; ls -l /dev/vdb | cut -d" " -f1,3-4'
/dev/coursedisk -> vdb
brw-rw---- root learner

$ vm unplug extra; vm disk other 1G; vm run 'for i in 1 2 3 4 5 6 7 8 9 10; do [ -e /dev/disk/by-id/virtio-other ] && break; sleep 1; done; udevadm settle; ls /dev/coursedisk 2>&1 | cut -d" " -f4-'
'/dev/coursedisk': No such file or directory

$ vm unplug other; vm disk extra 1G; vm run 'for i in 1 2 3 4 5 6 7 8 9 10; do [ -e /dev/coursedisk ] && break; sleep 1; done; readlink /dev/coursedisk'
vdb
```

The rule follows the serial number: a different disk does not get the name, and the right one gets it back. Clean up:

```console runnable
$ vm unplug extra; vm run 'rm /etc/udev/rules.d/70-course.rules; udevadm control --reload'
```

Network interfaces are renamed the same way. `80-net-setup-link.rules` gives the predictable name `enp0s7`, from the slot, and a `.link` file in `/etc/systemd/network/` can give it another, as the networking modules showed.

```quiz
id: du-who
question: "A USB stick is plugged in. Who makes `/dev/sdb`, and who makes `/dev/disk/by-uuid/…`?"
options:
  - "udev makes both"
  - text: "The kernel makes `/dev/sdb`, through devtmpfs, and udev adds the links, from its rules"
    correct: true
  - "The kernel makes both"
  - "systemd's mount unit makes both"
explain: "Modern kernels make nodes themselves, so /dev works before udev has started. Only udev knows about UUIDs and rules."
```

```quiz
id: du-major
question: "`ls -l /dev/vda1` shows `b` and `253, 1`. What does `253` say?"
options:
  - text: "Which driver answers when the file is opened"
    correct: true
  - "Which disk it is"
  - "The size, in GB"
  - "Its inode number"
explain: "The major number picks the driver, and the minor picks which device. /proc/devices lists them."
```

```quiz
id: du-trigger
question: "You added a rule, and the existing disk has not got its link. What is missing?"
options:
  - "`depmod`"
  - "A reboot, which is the only way"
  - text: "`udevadm control --reload`, then `udevadm trigger`"
    correct: true
  - "`udevadm monitor`"
explain: "Rules apply when an event arrives. Reload has the daemon read the new file, and trigger replays the event."
```

```quiz
id: du-events
question: "`udevadm monitor` shows `KERNEL … add` and then `UDEV … add`. Which should a program wait for before using the device?"
options:
  - "KERNEL, as it comes first"
  - text: "UDEV, as by then the rules have run, with permissions and links in place"
    correct: true
  - "Either, as they say the same"
  - "Neither, as programs poll /dev"
explain: "A program acting on the raw event can open a node before its permissions are set, which is the classic race."
```

```quiz
id: du-stable
question: "Why does an `fstab` line use `UUID=…` over `/dev/vdb1`?"
options:
  - "UUIDs mount faster"
  - text: "`vdb` depends on the order disks are found in, and the UUID belongs to the filesystem"
    correct: true
  - "`/dev/vdb1` is not allowed in fstab"
  - "UUIDs work without udev"
explain: "It is why /dev/disk/by-uuid exists. `by-path` and `by-id` are stable in other ways, and each has its own limit."
```

## The commands

| Command | What it does |
| --- | --- |
| `ls -l /dev/X`, `stat -c '%Hr %Lr' /dev/X` | Show a node's type and numbers |
| `cat /proc/devices` | Lists drivers and their major numbers |
| `sudo mknod NAME b\|c MAJOR MINOR` | Makes a node by hand |
| `udevadm monitor --kernel --udev --property` | Watches events |
| `udevadm info /dev/X` | Prints what udev knows |
| `udevadm info -a /dev/X` | Prints attributes up through parents |
| `udevadm test /sys/…` | Shows what rules would do, changing nothing |
| `udevadm control --reload` | Has the daemon read the rules again |
| `udevadm trigger` | Replays events for devices already here |
| `udevadm settle` | Waits for all events to finish |

```mistakes
- **`=` for `==`, and the reverse.** `KERNEL="vdb"` does not test, and `SYMLINK=="x"` does not set. The line matches nothing with no error, and `udevadm test` is how you catch this.
- **Mixing parents in one rule.** `ATTRS` matches on any one parent, and they must all be on the *same* parent.
- **`NAME=` for a disk.** A block device's kernel name cannot be changed. Use `SYMLINK+=`. Only network interfaces can be renamed.
- **Long jobs in `RUN+=`.** udev kills it after a short time, and it can stall the rest. A rule should start a unit with `ENV{SYSTEMD_WANTS}` instead.
- **Forgetting `settle`.** A script that uses a link straight after a plug or a `trigger` loses the race.
- **Changes in `/usr/lib/udev/rules.d/`.** A package update puts them back. Put your rule in `/etc/udev/rules.d/`.
```

## Practice

In these, run `vm` commands from the node, and each setup starts a fresh machine, with one extra disk.

```task
id: du-name
title: A name for a disk, by its serial
goal: |
  The virtual machine has a disk whose serial is `backup`. Add a rule in `/etc/udev/rules.d/`, in a file that ends `.rules`, so that a disk with that serial always gets the link `/dev/backupdisk`.

  Then make it take effect for that disk without a reboot.
setup: |
  vm stop
  vm disk backup 1G
hints:
  - '`udevadm info` on the disk shows `ID_SERIAL`. Find which disk it is with `lsblk -o NAME,SERIAL`.'
  - 'The rule is `SUBSYSTEM=="block", ENV{ID_SERIAL}=="backup", SYMLINK+="backupdisk"`.'
  - '`udevadm control --reload`, then `udevadm trigger --action=add /sys/block/vdb`.'
checks:
  - name: the link points to the disk
    run: |
      vm run 'udevadm settle; lsblk -dn -o SERIAL "$(readlink -f /dev/backupdisk)"'
    expect: backup
    timeout: 300
  - name: the rule is in the right place
    run: |
      vm run 'grep -l backupdisk /etc/udev/rules.d/*.rules | wc -l'
    expect: "1"
  - name: another plug still gets it
    run: |
      vm unplug backup; for i in 1 2 3 4 5 6 7 8 9 10; do vm run 'test ! -e /dev/backupdisk' && break; sleep 1; done; vm disk backup 1G; vm run 'for i in 1 2 3 4 5 6 7 8 9 10; do [ -e /dev/backupdisk ] && break; sleep 1; done; udevadm settle; lsblk -dn -o SERIAL "$(readlink -f /dev/backupdisk)"'
    expect: backup
    timeout: 60
solution: |
  vm run 'printf "%s\n" "SUBSYSTEM==\"block\", ENV{ID_SERIAL}==\"backup\", SYMLINK+=\"backupdisk\"" > /etc/udev/rules.d/70-backup.rules'
  vm run 'udevadm control --reload; udevadm trigger --action=add /sys/block/vdb; udevadm settle'
```

```task
id: du-perm
title: Let a user at one device
goal: |
  The virtual machine has a disk whose serial is `scratch`. Add a rule so that the node for that disk has the group `learner` and the mode `0660`, and leave every other disk as it is.

  Make it take effect now. The check then reads it with the `learner` user, with no sudo.
setup: |
  vm stop
  vm disk scratch 1G
hints:
  - 'The actions are `GROUP="learner"` and `MODE="0660"`.'
  - 'Test it first with `udevadm test /sys/block/vdb`.'
checks:
  - name: the node has that group and mode
    run: |
      vm run 'udevadm settle; stat -c "%G %a" /dev/vdb'
    expect: learner 660
    timeout: 300
  - name: other disks are unchanged
    run: |
      vm run 'stat -c "%G" /dev/vda'
    expect: disk
  - name: the learner can read it
    run: |
      vm run 'su learner -c "head -c 512 /dev/vdb | wc -c"'
    expect: "512"
solution: |
  vm run 'printf "%s\n" "SUBSYSTEM==\"block\", ENV{ID_SERIAL}==\"scratch\", GROUP=\"learner\", MODE=\"0660\"" > /etc/udev/rules.d/70-scratch.rules'
  vm run 'udevadm control --reload; udevadm trigger --action=add /sys/block/vdb; udevadm settle'
```

```task
id: du-node
title: The numbers, and a node of your own
goal: |
  In the virtual machine, do the following.

  1. Write `/home/learner/numbers.txt`, with the major and minor numbers of `/dev/vda1`, as one line with a colon between: `MAJOR:MINOR`.
  2. Make a node `/home/learner/console`, a character device with the same numbers as `/dev/null`, of mode `666`, owned by `learner`. Writing to it should discard what is written.
setup: |
  vm stop
hints:
  - '`stat -c "%Hr:%Lr" /dev/vda1`.'
  - '`stat` on `/dev/null` gives its numbers, and `sudo mknod FILE c MAJOR MINOR` makes the node.'
checks:
  - name: the numbers are right
    run: |
      vm run '[ "$(tr -d " " < /home/learner/numbers.txt)" = "$(stat -c "%Hr:%Lr" /dev/vda1)" ] && echo same'
    expect: same
    timeout: 300
  - name: the node is a character device with those numbers
    run: |
      vm run 'stat -c "%F %Hr:%Lr %a %U" /home/learner/console'
    expect: character special file 1:3 666 learner
  - name: it discards what it gets
    run: |
      vm run 'su learner -c "[ -c /home/learner/console ] && echo x > /home/learner/console && wc -c < /home/learner/console"'
    expect: "0"
solution: |
  vm run 'stat -c "%Hr:%Lr" /dev/vda1 > /home/learner/numbers.txt'
  vm run 'rm -f /home/learner/console; mknod /home/learner/console c 1 3; chmod 666 /home/learner/console; chown learner: /home/learner/console'
```
