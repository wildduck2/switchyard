---
id: tuning-storage-devices
title: "Tuning storage devices"
summary: "Disks seen from their own side: what `/dev/sd*`, `/dev/nvme*` and the old `/dev/hd*` names say about the controller, AHCI and DMA, reading and setting a SATA disk with `hdparm`, a SCSI disk with `sdparm` and an NVMe drive with `nvme`, the queue settings in `/sys/block` and `blockdev`, and telling SSDs and thin storage what's free with `fstrim` and `blkdiscard`."
minutes: 40
objectives:
  - Say what `/dev/hd*`, `/dev/sd*`, `/dev/nvme*` and `/dev/vd*` names mean, and find a disk's controller in `/sys`
  - Say what AHCI and DMA do, and see them from the device's side
  - Read and set a SATA disk with `hdparm`, a SCSI disk with `sdparm`, and an NVMe drive with `nvme`
  - Read and change the queue settings in `/sys/block`, and keep a change with a udev rule
  - Read and set read-ahead and other settings with `blockdev`
  - Discard unused blocks with `fstrim` and whole devices with `blkdiscard`
sources:
  - title: "hdparm(8)"
    url: https://man7.org/linux/man-pages/man8/hdparm.8.html
  - title: "sdparm(8)"
    url: https://man7.org/linux/man-pages/man8/sdparm.8.html
  - title: "nvme(1), nvme-cli"
    url: https://github.com/linux-nvme/nvme-cli
  - title: "Linux kernel: block queue sysfs files"
    url: https://docs.kernel.org/block/queue-sysfs.html
  - title: "fstrim(8)"
    url: https://man7.org/linux/man-pages/man8/fstrim.8.html
resources:
  - title: "Linux kernel: switching I/O schedulers"
    url: https://docs.kernel.org/block/switching-sched.html
    kind: reference
    note: "The schedulers, and how to choose one per device."
  - title: "AHCI 1.3.1 specification"
    url: https://www.intel.com/content/www/us/en/io/serial-ata/serial-ata-ahci-spec-rev1-3-1.html
    kind: reference
    note: "How a SATA controller takes commands from memory."
---

## The setup

This lesson uses the virtual machine with three disks, each on a different kind of controller: a 2 GiB NVMe drive named `fast`, a 1 GiB SATA disk named `old`, and a 1 GiB SCSI disk named `sas`:

```console runnable
$ vm stop

$ vm boot --disk fast:2G:nvme --disk old:1G:sata --disk sas:1G:scsi
```

## What the names say

A disk's name says which kernel driver stack it's on, not what it's made of:

| Name | Driver stack | Disks |
| --- | --- | --- |
| `/dev/sda`, `/dev/sdb`, … | The SCSI layer | SATA disks through libata, SAS, USB sticks, iSCSI, Fibre Channel |
| `/dev/nvme0n1` | NVMe | NVMe SSDs: controller 0, namespace 1; partitions are `nvme0n1p1` |
| `/dev/vda` | virtio | Virtual machines' disks |
| `/dev/mmcblk0` | MMC | SD cards and eMMC; partitions are `mmcblk0p1` |
| `/dev/hda`, `/dev/hdb` | The old IDE driver | Gone: parallel ATA disks have been `sd*` through libata for years |

`hd*` names still turn up in old documentation and in GRUB's own names, `(hd0,gpt2)`, which are BIOS disk numbers and unrelated. `lsblk` with the transport and rotational columns shows what's here:

```console runnable
$ vm run 'lsblk -d -o NAME,TRAN,ROTA,SIZE,MODEL,SERIAL'
NAME    TRAN   ROTA SIZE MODEL          SERIAL
sda               1   1G QEMU HARDDISK  sas
sdb     sata      1   1G QEMU HARDDISK  old
vda     virtio    1  16G
nvme0n1 nvme      0   2G QEMU NVMe Ctrl fast
```

`ROTA` 1 means the disk says it spins; QEMU says that for everything but NVMe, which is why a virtual machine's disks look like hard disks. Which of the SATA and SCSI disks is `sda` depends on which controller's driver finished first, and can differ from one boot to the next: the stable names are in `/dev/disk/by-id/`, made from the serial number each disk reports:

```console runnable
$ vm run 'ls /dev/disk/by-id/ | grep -E "_(fast|old|sas)$"'
ata-QEMU_HARDDISK_old
nvme-QEMU_NVMe_Ctrl_fast
scsi-0QEMU_QEMU_HARDDISK_sas
```

The tasks use these names, so they're right whichever disk is `sda`. In the run shown here the SCSI disk came up as `sda` and the SATA disk as `sdb`, and the examples below that compare the disks label each one by its serial.

## From the device's side

Every disk hangs off a controller, and the controller off a bus. `/sys/block/NAME` is a link to the disk's place in that tree:

```console runnable
$ vm run 'for d in old sas fast; do readlink -f /sys/class/block/$(basename $(readlink -f /dev/disk/by-id/*_$d)); done'
/sys/devices/pci0000:00/0000:00:1f.2/ata1/host1/target1:0:0/1:0:0:0/block/sdb
/sys/devices/pci0000:00/0000:00:02.0/virtio1/host0/target0:0:0/0:0:0:0/block/sda
/sys/devices/pci0000:00/0000:00:07.0/nvme/nvme0/nvme0n1
```

Read from the left: the PCI bus, the controller's PCI address, then the controller's own children: an ATA port and a SCSI host for the SATA disk, a virtio device and a SCSI host for the SCSI disk, and an NVMe controller for the NVMe drive. **`lspci -k`** names each controller and the driver running it:

```console runnable
$ vm run 'lspci -k | grep -A2 -E "SATA|SCSI storage|Non-Volatile"'
00:01.0 SCSI storage controller: Red Hat, Inc. Virtio block device
	Subsystem: Red Hat, Inc. Device 0002
	Kernel driver in use: virtio-pci
--
00:02.0 SCSI storage controller: Red Hat, Inc. Virtio SCSI
	Subsystem: Red Hat, Inc. Device 0008
	Kernel driver in use: virtio-pci
--
00:07.0 Non-Volatile memory controller: Red Hat, Inc. QEMU NVM Express Controller (rev 02)
	Subsystem: Red Hat, Inc. Device 1100
	Kernel driver in use: nvme
--
00:1f.2 SATA controller: Intel Corporation 82801IR/IO/IH (ICH9R/DO/DH) 6 port SATA Controller [AHCI mode] (rev 02)
	Subsystem: Red Hat, Inc. QEMU Virtual Machine
	Kernel driver in use: ahci
```

`00:01.0` is the controller of `vda`, the system disk: `lspci` files the virtio block device under SCSI storage too.

**AHCI**, the Advanced Host Controller Interface, is the standard way SATA controllers present themselves to software, so one driver, `ahci`, runs them all. The driver doesn't move data itself. It writes a list of commands into memory, each pointing to the memory the data comes from or goes to, and tells the controller to start; the controller then reads the commands and moves the data between the disk and memory itself, by **DMA**, direct memory access, while the CPU does other work. It interrupts when it's done. AHCI allows 32 commands outstanding at once, which lets the disk reorder them, called **NCQ**, native command queuing. The old way, **PIO**, had the CPU copy every word through I/O ports, which was slow and kept the CPU busy.

NVMe takes the same idea further: up to 65,535 queues of up to 65,535 commands, usually one queue per CPU, so CPUs don't contend for one queue:

```console runnable
$ vm run 'for s in old sas; do d=$(basename $(readlink -f /dev/disk/by-id/*_$s)); echo "$s: $(cat /sys/block/$d/device/queue_depth)"; done; ls /sys/block/nvme0n1/mq/'
old: 32
sas: 128
0
1
```

32 commands for the SATA disk, as AHCI allows; 128 for the SCSI disk, which virtio-scsi allows; two hardware queues for the NVMe drive, one per CPU of this machine.

## SATA disks: hdparm

**`hdparm`** sends ATA commands, so it works on SATA disks. `-I` asks the disk to identify itself:

```console runnable
$ vm run 'hdparm -I /dev/disk/by-id/ata-QEMU_HARDDISK_old 2> /dev/null | grep -E "Model|Serial|Firmware|Queue depth|DMA:|Write cache|NCQ"'
	Model Number:       QEMU HARDDISK
	Serial Number:      old
	Firmware Revision:  2.5+
	Queue depth: 32
	DMA: sdma0 sdma1 sdma2 mdma0 mdma1 mdma2 udma0 udma1 udma2 udma3 udma4 *udma5
	   *	Write cache
	   *	Native Command Queueing (NCQ)
```

`2> /dev/null` drops an `SG_IO` error about one of the commands `-I` sends, which QEMU's disk aborts; the rest of the answer is complete. `*` marks what's in use: the disk is on `udma5`, an Ultra DMA mode, its write cache is on, and it queues commands with NCQ, 32 deep. A real disk's list is longer: its rotation rate or that it's solid state, its sector sizes, its security and power features. The settings worth knowing:

| Command | What it does |
| --- | --- |
| `hdparm -W DEV`, `-W0`, `-W1` | Reads, turns off, or turns on the disk's write cache |
| `hdparm -C DEV` | The power state: active, idle or standby |
| `hdparm -S 120 DEV` | Spins down after 120 × 5 seconds idle |
| `hdparm -B 127 DEV` | Advanced power management, 1 to 254; above 127 never spins down |
| `hdparm -t DEV`, `-T` | Times reads from the disk, or from the cache |

```console runnable
$ vm run 'hdparm -W -C /dev/disk/by-id/ata-QEMU_HARDDISK_old'

/dev/disk/by-id/ata-QEMU_HARDDISK_old:
 drive state is:  active/idle
 write-caching =  1 (on)
```

A disk's write cache makes writes fast and loses them on a power cut if the disk has nothing to keep them. Filesystems send flush commands at the moments that matter, so it's safe on Linux with a disk that honours them. Settings made with `hdparm` mostly last until the disk loses power; `/etc/hdparm.conf` on Debian and Ubuntu reapplies them at boot. `hdparm -t` gives a rough read speed, and a meaningless one in a virtual machine.

`hdparm` on a disk that doesn't speak ATA gets nothing sensible back:

```console runnable
$ vm run 'hdparm -I /dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_sas 2>&1 | grep -E "MBytes|DMA:|PIO:"'
	device size with M = 1024*1024:           0 MBytes
	device size with M = 1000*1000:           0 MBytes
	DMA: not supported
	PIO: pio0
```

QEMU's SCSI disk answers the ATA identify command with a page of zeros, which `hdparm` dutifully reads as a disk of 0 MBytes with no DMA. A real SAS disk refuses the command instead, and `hdparm` prints an `SG_IO` error with the disk's sense data. Either way, the tool for a SCSI disk is `sdparm`.

## SCSI disks: sdparm

SCSI disks keep their settings in **mode pages**, and **`sdparm`** reads and writes them by name:

```console runnable
$ vm run 'sdparm --get=WCE,RCD /dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_sas'
    /dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_sas: QEMU      QEMU HARDDISK     2.5+
WCE           1  [cha: y, def:  1]
RCD           0  [cha: n, def:  0]
```

`WCE` is write cache enable and `RCD` read cache disable, in the caching mode page. `cha: y` says it can be changed, and `def` is the disk's default. `sdparm` with only a device lists the common pages; `--all` lists every field. Others:

| Command | What it does |
| --- | --- |
| `sdparm --set=WCE=0 DEV`, `--save` | Changes a field; `--save` makes it the disk's saved default |
| `sdparm --inquiry --page=sn DEV` | The unit serial number page |
| `sdparm --inquiry --page=di DEV` | The device identification page, with the WWN |
| `sdparm --command=stop DEV`, `start` | Spins the disk down or up |

`sdparm` also works on SATA disks, through the translation libata does from SCSI to ATA, which is how SATA disks are `sd*` at all. SAS disks in servers are where it's needed.

## NVMe: nvme

**`nvme`**, from nvme-cli, speaks NVMe's own admin commands. `nvme list` shows every namespace:

```console runnable
$ vm run 'nvme list'
Node                  Generic               SN                   Model                                    Namespace  Usage                      Format           FW Rev
--------------------- --------------------- -------------------- ---------------------------------------- ---------- -------------------------- ---------------- --------
/dev/nvme0n1          /dev/ng0n1            fast                 QEMU NVMe Ctrl                           0x1          2.15  GB /   2.15  GB    512   B +  0 B   10.2.1
```

`/dev/nvme0` is the controller and `/dev/nvme0n1` the namespace, a block device; one controller can have several namespaces, like LUNs. `ng0n1` is a character device for passing NVMe commands straight through. `Format` is the sector size, 512 bytes here, and `+ 0 B` the metadata per sector. **`nvme smart-log`** reads the drive's health:

```console runnable
$ vm run 'nvme smart-log /dev/nvme0 | grep -E "^(critical_warning|temperature|available_spare[[:space:]]|percentage_used|Data Units Written|power_on_hours|unsafe_shutdowns|media_errors)"'
critical_warning			: 0
temperature				: 50 °C (323 K, 122 °F)
available_spare				: 0%
percentage_used				: 0%
Data Units Written			: 0 (0.00 B)
power_on_hours				: 0
unsafe_shutdowns			: 0
media_errors				: 0
```

On a real drive these matter. `percentage_used` is how much of its rated write endurance is spent, and can pass 100. `available_spare` is the reserve of flash for worn-out blocks; when it falls below its threshold, `critical_warning` says so. `Data Units Written` is in thousands of 512-byte units, with the total in brackets, and `unsafe_shutdowns` counts power cuts. `smartctl -a`, from smartmontools, reads the same log, and the SMART data of SATA disks too.

| Command | What it does |
| --- | --- |
| `nvme id-ctrl /dev/nvme0` | The controller's identity and limits |
| `nvme id-ns -H /dev/nvme0n1` | The namespace, with the LBA formats it supports |
| `nvme error-log /dev/nvme0` | Recent errors |
| `nvme format /dev/nvme0n1 --lbaf=N` | Reformats to another sector size; erases everything |
| `nvme sanitize`, `nvme format --ses=1` | Securely erases |

## The queue settings

Every block device has a request queue, and its settings are files in **`/sys/block/NAME/queue/`**:

```console runnable
$ vm run 'for s in old sas fast; do d=/sys/class/block/$(basename $(readlink -f /dev/disk/by-id/*_$s)); q=$d/queue; echo "$s: $(cat $q/scheduler) queues=$(ls $d/mq | wc -l) ra=$(cat $q/read_ahead_kb) rot=$(cat $q/rotational) lbs=$(cat $q/logical_block_size) maxkb=$(cat $q/max_sectors_kb)"; done'
old: none [mq-deadline]  queues=1 ra=8192 rot=1 lbs=512 maxkb=4096
sas: [none] mq-deadline  queues=2 ra=8192 rot=1 lbs=512 maxkb=4096
fast: [none] mq-deadline  queues=2 ra=128 rot=0 lbs=512 maxkb=512
```

| File | Meaning |
| --- | --- |
| `scheduler` | The I/O scheduler, the one in brackets in use |
| `read_ahead_kb` | How much more to read after a sequential read, in KiB |
| `rotational` | 1 for a spinning disk, which the schedulers and filesystems use |
| `logical_block_size`, `physical_block_size` | The smallest unit addressed, and the one written internally |
| `max_sectors_kb` | The largest single request sent |
| `nr_requests` | How many requests the scheduler holds |
| `discard_max_bytes` | 0 if the device can't discard |

The **scheduler** decides the order requests go to the device. **`mq-deadline`** sorts them to reduce seeking and gives each a deadline so none waits forever: good for spinning disks. **`none`** passes them straight through, which is right for NVMe, where the drive does better with everything at once. **`bfq`** shares the disk fairly between processes, for desktops on slow disks, and **`kyber`** targets latency on fast devices; each appears in the list once its module is loaded. The kernel's default is `mq-deadline` for a device with one hardware queue and `none` for one with several, which is why the SATA disk, with one, got `mq-deadline`, and the SCSI disk, with a queue per CPU through virtio-scsi, got `none` like the NVMe drive. A file is changed by writing to it, and the change lasts until the next boot:

```console runnable
$ vm run 'echo mq-deadline > /sys/block/nvme0n1/queue/scheduler; cat /sys/block/nvme0n1/queue/scheduler; echo none > /sys/block/nvme0n1/queue/scheduler'
none [mq-deadline]
```

The last `echo` put the NVMe drive back on `none`. To keep a setting, a **udev rule** sets it each time the disk appears. Rules match on the device's properties, so this one gives every spinning `sd` disk `mq-deadline`, whatever its name:

```text
# /etc/udev/rules.d/70-iosched.rules
ACTION=="add|change", KERNEL=="sd[a-z]*", ATTR{queue/rotational}=="1", ATTR{queue/scheduler}="mq-deadline"
```

```console runnable
$ vm run 'echo "ACTION==\"add|change\", KERNEL==\"sd[a-z]*\", ATTR{queue/rotational}==\"1\", ATTR{queue/scheduler}=\"mq-deadline\"" > /etc/udev/rules.d/70-iosched.rules; udevadm control --reload; udevadm trigger --action=change --subsystem-match=block; udevadm settle; cat /sys/block/sda/queue/scheduler /sys/block/sdb/queue/scheduler'
none [mq-deadline]
none [mq-deadline]
```

`udevadm trigger --action=change` replays the event for every block device, which applies the rule now as well as at the next boot.

## blockdev

**`blockdev`** reads and sets a block device's settings through `ioctl` calls, by flag. `--report` shows the main ones for every device named:

```console runnable
$ vm run 'blockdev --report /dev/disk/by-id/*_old /dev/disk/by-id/*_sas /dev/disk/by-id/*_fast'
RO    RA   SSZ   BSZ        StartSec            Size   Device
rw 16384   512  4096               0      1073741824   /dev/disk/by-id/ata-QEMU_HARDDISK_old
rw 16384   512  4096               0      1073741824   /dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_sas
rw   256   512  4096               0      2147483648   /dev/disk/by-id/nvme-QEMU_NVMe_Ctrl_fast
```

`RA` is read-ahead in 512-byte sectors, so the NVMe drive's 256 is the 128 KiB `read_ahead_kb` showed, the kernel's usual default, and the `sd` disks' 16384 is their 8 MiB; `SSZ` the logical sector size; `Size` bytes. Raising read-ahead helps a disk read in long sequential runs, such as by a backup or a media server:

```console runnable
$ vm run 'blockdev --setra 4096 /dev/sda; blockdev --getra /dev/sda; cat /sys/block/sda/queue/read_ahead_kb'
4096
2048
```

| Command | What it does |
| --- | --- |
| `blockdev --getsize64 DEV` | Size in bytes |
| `blockdev --getss DEV`, `--getpbsz DEV` | Logical and physical sector size |
| `blockdev --getra DEV`, `--setra N DEV` | Read-ahead, in sectors |
| `blockdev --setro DEV`, `--setrw DEV`, `--getro DEV` | Makes the device read-only at the kernel, below any filesystem |
| `blockdev --flushbufs DEV` | Writes out and drops its cached buffers |
| `blockdev --rereadpt DEV` | Rereads the partition table |

`--setro` is useful before examining a disk that mustn't change, such as one taken from another machine.

## Discarding unused blocks

When a file is deleted, the filesystem marks its blocks free, but the device doesn't know: to it, they still hold data. That matters to two kinds of device. An **SSD** can't overwrite flash in place, and has to erase whole blocks of flash before reusing them; knowing which pages are free lets it erase ahead of time and wear evenly, so it stays fast. **Thin storage**, a thin pool or a virtual machine's disk image or a SAN LUN, can give the space back. Telling the device is a **discard**, which ATA calls TRIM, SCSI UNMAP and NVMe Deallocate. `lsblk -D` shows which devices take them:

```console runnable
$ vm run 'lsblk -d -o NAME,SERIAL,DISC-ALN,DISC-GRAN,DISC-MAX,DISC-ZERO /dev/sda /dev/sdb /dev/nvme0n1'
NAME    SERIAL DISC-ALN DISC-GRAN DISC-MAX DISC-ZERO
sda     sas           0        4K       1G         0
sdb     old           0      512B       2G         0
nvme0n1 fast          0      512B       2G         0
```

All three take discards: this machine's disks are image files that shrink when told a block is free. `DISC-GRAN` is the smallest unit, and `DISC-MAX` the most per command. **`fstrim`** asks a mounted filesystem to discard every free block it has:

```console runnable
$ vm run 'mkfs.ext4 -q -E nodiscard /dev/nvme0n1; mkdir -p /srv/fast; mount /dev/nvme0n1 /srv/fast; fstrim -v /srv/fast'
/srv/fast: 1.9 GiB (2039824384 bytes) trimmed
```

`-E nodiscard` stopped `mkfs` from discarding the whole device first, which it does by default. `fstrim -av` trims every mounted filesystem that supports it. Most distributions run that weekly from **`fstrim.timer`**:

```console runnable
$ vm run 'systemctl is-enabled fstrim.timer; systemctl cat fstrim.service | grep ExecStart='
enabled
ExecStart=/sbin/fstrim --listed-in /etc/fstab:/proc/self/mountinfo --verbose --quiet-unsupported
```

The other way is the **`discard`** mount option, which discards blocks as files are deleted. That adds a little to every delete, and some older SSDs handled it badly, so a weekly `fstrim` is the usual choice; ext4, XFS and Btrfs all support both. A discard passes down through LVM, LUKS (with the `discard` option in `crypttab`, off by default since it reveals which blocks are free) and `mdadm`.

**`blkdiscard`** discards a whole device, or a range, below any filesystem. Everything on it is gone, so it's for a device being reused or handed back:

```console runnable
$ vm run 'umount /srv/fast; blkdiscard -v /dev/nvme0n1; blkid /dev/nvme0n1 || echo "no filesystem"'
blkdiscard: /dev/nvme0n1 contains existing file system (ext4).
/dev/nvme0n1: Discarded 2147483648 bytes from the offset 0
no filesystem
```

It warns that the device holds a filesystem, then discards it all the same. `blkdiscard -z` writes zeroes instead, for a device that doesn't discard, and `-s` asks for a secure discard where the device supports it.

```quiz
id: tn-hd
question: "Where did `/dev/hda` go?"
options:
  - text: "The old IDE driver was replaced by libata, which puts parallel and serial ATA disks on the SCSI layer as `/dev/sd*`"
    correct: true
  - text: "It was renamed `/dev/nvme0n1`"
  - text: "It's still used for the first disk"
  - text: "It's now `/dev/vda`"
explain: "A name says which driver stack a disk is on, not what kind of disk it is."
```

```quiz
id: tn-nvme-name
question: "What is `/dev/nvme1n2p3`?"
options:
  - text: "Partition 3 of namespace 2 on NVMe controller 1"
    correct: true
  - text: "The third NVMe drive"
  - text: "Controller 3, namespace 2, partition 1"
  - text: "NVMe drive 1, LUN 2, slot 3"
explain: "`/dev/nvme1` alone is the controller, which takes admin commands."
```

```quiz
id: tn-ahci
question: "What does an AHCI controller do with DMA?"
options:
  - text: "Reads the command list from memory and moves data between the disk and memory itself, while the CPU does other work"
    correct: true
  - text: "Encrypts data on the way to the disk"
  - text: "Has the CPU copy each word through I/O ports"
  - text: "Caches the disk in the controller's own memory"
explain: "Copying through I/O ports is PIO, which DMA replaced. NCQ lets AHCI keep 32 commands outstanding."
```

```quiz
id: tn-tools
question: "Which tool for which disk?"
options:
  - text: "`hdparm` for SATA, `sdparm` for SCSI and SAS, `nvme` for NVMe"
    correct: true
  - text: "`hdparm` for all of them"
  - text: "`sdparm` for NVMe, `nvme` for SATA"
  - text: "`hdparm` for IDE only"
explain: "Each speaks its device's own command set. `smartctl` reads health from all three."
```

```quiz
id: tn-scheduler
question: "Which I/O scheduler suits an NVMe drive, and why?"
options:
  - text: "`none`: the drive has deep queues of its own and does best with requests passed straight through"
    correct: true
  - text: "`mq-deadline`, to reduce seeking"
  - text: "`bfq`, for fairness"
  - text: "It doesn't matter, NVMe ignores it"
explain: "Seek-reducing schedulers were made for spinning disks."
```

```quiz
id: tn-ra
question: "`blockdev --getra /dev/sda` says 4096. How much does the kernel read ahead?"
options:
  - text: "2 MiB: the unit is 512-byte sectors"
    correct: true
  - text: "4096 KiB"
  - text: "4096 bytes"
  - text: "4096 blocks of 4 KiB"
explain: "`/sys/block/sda/queue/read_ahead_kb` says 2048 for the same thing."
```

```quiz
id: tn-discard
question: "Why does an SSD or a thin pool want to be told which blocks are free?"
options:
  - text: "An SSD can erase and reuse them ahead of time, and thin storage can give the space back; neither knows otherwise"
    correct: true
  - text: "It makes the filesystem check faster"
  - text: "It's needed to delete files"
  - text: "It frees memory in the kernel"
explain: "`fstrim` sends discards for every free block; `fstrim.timer` runs it weekly."
```

## The commands

| Command | What it does |
| --- | --- |
| `lsblk -d -o NAME,TRAN,ROTA,MODEL,SERIAL` | Disks, their transport and type |
| `lspci -k` | Controllers and their drivers |
| `hdparm -I DEV`, `-W`, `-C`, `-S`, `-B`, `-t` | A SATA disk's identity and settings |
| `sdparm --get=F DEV`, `--set=F=V`, `--inquiry --page=P` | A SCSI disk's mode pages and identity |
| `nvme list`, `id-ctrl`, `id-ns`, `smart-log`, `error-log` | An NVMe drive's identity and health |
| `cat /sys/block/D/queue/F`, `echo V > …` | Reads and sets queue settings |
| `udevadm control --reload`, `udevadm trigger --action=change` | Applies new udev rules |
| `blockdev --report`, `--getra`, `--setra`, `--setro`, `--getsize64` | Reads and sets device settings |
| `lsblk -D` | What each device can discard |
| `fstrim -v MOUNTPOINT`, `fstrim -av` | Discards a filesystem's free blocks |
| `blkdiscard DEV`, `-z` | Discards, or zeroes, a whole device |

```mistakes
- **Using `/dev/sdX` names in scripts or configuration.** They follow probe order; use `/dev/disk/by-id/`.
- **Expecting `/sys/block` and `hdparm` changes to last.** They go at the next boot or power cycle; use udev rules and `/etc/hdparm.conf`.
- **`mq-deadline` on NVMe.** `none` is the right default.
- **Turning a disk's write cache off for safety.** Filesystems already flush when it matters; it only makes writes slow.
- **`blkdiscard` on the wrong device.** Everything on it is gone at once.
- **Never trimming thin storage.** Deleted files go on taking space in the pool.
```

## Practice

These tasks use the virtual machine with an NVMe drive `fast`, a SATA disk `old` and a SCSI disk `sas`. Use the names in `/dev/disk/by-id/`, since `sda` and `sdb` can swap.

```task
id: tn-readahead
title: Raise a disk's read-ahead
goal: |
  In the virtual machine, set the SATA disk `old` to read ahead 2 MiB.
setup: |
  vm stop
  vm boot --disk fast:2G:nvme --disk old:1G:sata --disk sas:1G:scsi
hints:
  - 'The disk is `/dev/disk/by-id/ata-QEMU_HARDDISK_old`.'
  - '`blockdev --setra` counts 512-byte sectors.'
checks:
  - name: old reads ahead 4096 sectors
    run: |
      vm run 'blockdev --getra /dev/disk/by-id/ata-QEMU_HARDDISK_old'
    expect: "4096"
    timeout: 300
  - name: the queue setting agrees
    run: |
      vm run 'cat /sys/class/block/$(basename $(readlink -f /dev/disk/by-id/ata-QEMU_HARDDISK_old))/queue/read_ahead_kb'
    expect: "2048"
solution: |
  vm run 'blockdev --setra 4096 /dev/disk/by-id/ata-QEMU_HARDDISK_old'
```

```task
id: tn-udev-sched
title: A scheduler rule that lasts
goal: |
  In the virtual machine, write a udev rule `/etc/udev/rules.d/70-iosched.rules` that gives every rotational `sd` disk the `none` scheduler when it appears, and apply it to the disks there now.
setup: |
  vm stop
  vm boot --disk fast:2G:nvme --disk old:1G:sata --disk sas:1G:scsi
hints:
  - 'Match `KERNEL=="sd[a-z]*"` and `ATTR{queue/rotational}=="1"`, and set `ATTR{queue/scheduler}="none"`.'
  - '`udevadm control --reload`, then `udevadm trigger --action=change --subsystem-match=block`.'
checks:
  - name: the SATA and SCSI disks use none
    run: |
      vm run 'for d in ata-QEMU_HARDDISK_old scsi-0QEMU_QEMU_HARDDISK_sas; do cat /sys/class/block/$(basename $(readlink -f /dev/disk/by-id/$d))/queue/scheduler; done'
    expect: |
      [none] mq-deadline
      [none] mq-deadline
    timeout: 300
  - name: the rule puts it back after a change
    run: |
      vm run 'd=$(basename $(readlink -f /dev/disk/by-id/ata-QEMU_HARDDISK_old)); echo mq-deadline > /sys/block/$d/queue/scheduler; udevadm trigger --action=change /sys/block/$d; udevadm settle; cat /sys/block/$d/queue/scheduler'
    expect: "[none] mq-deadline"
solution: |
  vm run 'echo "ACTION==\"add|change\", KERNEL==\"sd[a-z]*\", ATTR{queue/rotational}==\"1\", ATTR{queue/scheduler}=\"none\"" > /etc/udev/rules.d/70-iosched.rules'
  vm run 'udevadm control --reload; udevadm trigger --action=change --subsystem-match=block; udevadm settle'
```

```task
id: tn-trim
title: Trim a filesystem
goal: |
  `/srv/fast` is ext4 on the NVMe drive, and a large file on it was just deleted. In the virtual machine:

  - Discard its free blocks now.
  - Add `discard` to its options in `/etc/fstab`, so deletes are discarded from now on, and remount it.
setup: |
  vm stop
  vm boot --disk fast:2G:nvme --disk old:1G:sata --disk sas:1G:scsi
  # sync commits the delete: ext4 frees a file's blocks for fstrim only once the journal has, every
  # 5 s, and a trim before that skips them and leaves them for the check's trim to find
  vm run 'mkfs.ext4 -q -E nodiscard /dev/nvme0n1; mkdir -p /srv/fast; echo "/dev/nvme0n1 /srv/fast ext4 defaults 0 2" >> /etc/fstab; systemctl daemon-reload; mount /srv/fast; dd if=/dev/urandom of=/srv/fast/big bs=1M count=500 status=none; rm /srv/fast/big; sync'
hints:
  - '`fstrim -v /srv/fast`.'
  - 'Change `defaults` to `defaults,discard`, then `systemctl daemon-reload` and `mount -o remount /srv/fast`.'
checks:
  - name: /etc/fstab mounts it with discard
    run: |
      vm run 'findmnt --fstab -n -o OPTIONS /srv/fast | tr , "\n" | grep -x discard'
    expect: discard
    timeout: 300
  - name: it's mounted with discard
    run: |
      vm run 'findmnt -n -o OPTIONS /srv/fast | tr , "\n" | grep -x discard'
    expect: discard
  - name: nothing is left to trim
    run: |
      vm run 'fstrim -v /srv/fast'
    expect: "/srv/fast: 0 B (0 bytes) trimmed"
solution: |
  vm run 'fstrim -v /srv/fast; sed -i "s|^/dev/nvme0n1 /srv/fast ext4 defaults |/dev/nvme0n1 /srv/fast ext4 defaults,discard |" /etc/fstab; systemctl daemon-reload; mount -o remount /srv/fast'
```
