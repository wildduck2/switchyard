---
id: hardware-discovery
title: "Finding the hardware"
summary: "What is in this machine: CPUs with lscpu, memory with lsmem and /proc/meminfo, buses and devices with lspci, lsusb and lsblk, interrupts with /proc/interrupts and lsdev, the tree in /sys, unbinding a driver and de-authorising a USB device through sysfs, and D-Bus, the bus that programs use to reach system services, with busctl."
minutes: 45
objectives:
  - Read CPUs and caches with `lscpu` and `/proc/cpuinfo`
  - Read memory with `lsmem`, `/proc/meminfo` and `dmidecode`
  - List and read buses with `lspci` and `lsusb`, and see which driver each device uses
  - Read interrupts, ports and DMA with `lsdev`, `/proc/interrupts` and `/proc/ioports`
  - Walk `/sys/`, and say how it differs from `/proc/`
  - Unbind a device from its driver and de-authorise a USB device through sysfs
  - Say what D-Bus connects, and query it with `busctl` and `dbus-send`
sources:
  - title: "lspci(8)"
    url: https://man7.org/linux/man-pages/man8/lspci.8.html
  - title: "lsusb(8)"
    url: https://man7.org/linux/man-pages/man8/lsusb.8.html
  - title: "sysfs, the filesystem for exporting kernel objects"
    url: https://docs.kernel.org/filesystems/sysfs.html
  - title: "Authorizing (or not) your USB devices"
    url: https://docs.kernel.org/usb/authorization.html
  - title: "busctl(1)"
    url: https://man7.org/linux/man-pages/man1/busctl.1.html
  - title: "D-Bus specification"
    url: https://dbus.freedesktop.org/doc/dbus-specification.html
resources:
  - title: "lscpu(1)"
    url: https://man7.org/linux/man-pages/man1/lscpu.1.html
    kind: reference
    note: "All of its columns, for the table it prints with `-e`."
  - title: "dbus-send(1)"
    url: https://dbus.freedesktop.org/doc/dbus-send.1.html
    kind: reference
    note: "The older tool for calling a method from a script."
---

## What is in this box?

The kernel found every device at boot and made a record of it. These tools read that record, and need no special access to the hardware. A machine you just inherited gets the same questions, in about this order: how many CPUs, how much memory, which disks, and which cards. This runs in the virtual machine, so the "hardware" is what QEMU pretends to have, and that is a good place to try unbinding a device.

```console runnable
$ vm
```

## CPUs

```console runnable
$ lscpu | head -n 22
Architecture:                            x86_64
CPU op-mode(s):                          32-bit, 64-bit
Address sizes:                           40 bits physical, 57 bits virtual
Byte Order:                              Little Endian
CPU(s):                                  2
On-line CPU(s) list:                     0,1
Vendor ID:                               AuthenticAMD
Model name:                              QEMU TCG CPU version 2.5+
CPU family:                              6
Model:                                   6
Thread(s) per core:                      1
Core(s) per socket:                      2
Socket(s):                               1
Stepping:                                3
BogoMIPS:                                2000.01
Flags:                                   fpu de pse tsc msr pae mce cx8 apic sep mtrr pge mca cmov pat pse36 clflush acpi mmx fxsr sse sse2 ss ht syscall nx mmxext pdpe1gb rdtscp lm 3dnowext 3dnow nopl xtopology cpuid pni pclmulqdq monitor ssse3 fma cx16 sse4_1 sse4_2 x2apic movbe popcnt aes xsave avx f16c rdrand hypervisor lahf_lm cmp_legacy svm cr8_legacy abm sse4a 3dnowprefetch vmmcall fsgsbase bmi1 avx2 smep bmi2 erms mpx rdseed adx smap clflushopt clwb sha_ni xsaveopt xgetbv1 xsaveerptr wbnoinvd arat npt vgif umip pku ospke vaes la57 rdpid fsrm
Virtualization:                          AMD-V
L1d cache:                               128 KiB (2 instances)
L1i cache:                               128 KiB (2 instances)
L2 cache:                                1 MiB (2 instances)
L3 cache:                                32 MiB (2 instances)
NUMA node(s):                            1

$ lscpu -e
CPU NODE SOCKET CORE L1d:L1i:L2:L3 ONLINE
  0    0      0    0 0:0:0:0          yes
  1    0      0    1 1:1:1:0          yes

$ nproc
2

$ grep -c ^processor /proc/cpuinfo
2

$ sed -n 1,5p /proc/cpuinfo
processor	: 0
vendor_id	: AuthenticAMD
cpu family	: 6
model		: 6
model name	: QEMU TCG CPU version 2.5+
```

Read `CPU(s)` as sockets × cores × threads. Here it is 1 × 2 × 1: one socket, with two cores. `lscpu -e` gives each CPU a line: both are on socket 0, each with its own L1 and L2, and they share L3 number 0. On a real server you might see `Socket(s): 2`, `Core(s) per socket: 16`, `Thread(s) per core: 2`, and so 64 "CPUs". `/proc/cpuinfo` has a stanza for each, and is what scripts grep. The `Flags` line says what the CPU can do: `vmx` or `svm` means it can run virtual machines at speed, and `aes` that it has AES instructions. QEMU's software CPU claims `svm`, and that is where `Virtualization: AMD-V` comes from.

## Memory

```console runnable
$ free -h
               total        used        free      shared  buff/cache   available
Mem:           954Mi       224Mi       451Mi       1.0Mi       300Mi       730Mi
Swap:             0B          0B          0B

$ lsmem
RANGE                                 SIZE  STATE REMOVABLE BLOCK
0x0000000000000000-0x000000003fffffff   1G online       yes   0-7

Memory block size:                128M
Total online memory:                1G
Total offline memory:               0B

$ sed -n 1,5p /proc/meminfo
MemTotal:         977868 kB
MemFree:          456736 kB
MemAvailable:     742852 kB
Buffers:           15728 kB
Cached:           275452 kB
```

`lsmem` shows the ranges the kernel can use, `/proc/meminfo` how they are being used, and the module on performance reads the rest of that file. The physical parts, from the firmware's own tables, come from `dmidecode`:

```console runnable
$ sudo dmidecode -t memory | grep -E '^\s+(Size|Type|Speed):' | head -n 3
	Size: 1 GB
	Type: RAM
	Speed: Unknown

$ sudo dmidecode -s system-product-name
Standard PC (Q35 + ICH9, 2009)
```

On real hardware that lists each slot, and is how to find out what is free before buying more, without opening the case.

## PCI

Almost every card in a machine hangs off PCI or PCI Express. **`lspci`** (`/sbin/lspci`, or `/usr/bin/lspci` on newer systems) lists them:

```console runnable
$ lspci
00:00.0 Host bridge: Intel Corporation 82G33/G31/P35/P31 Express DRAM Controller
00:01.0 SCSI storage controller: Red Hat, Inc. Virtio block device
00:02.0 SCSI storage controller: Red Hat, Inc. Virtio SCSI
00:03.0 PCI bridge: Red Hat, Inc. QEMU PCIe Root port
00:04.0 PCI bridge: Red Hat, Inc. QEMU PCIe Root port
00:05.0 PCI bridge: Red Hat, Inc. QEMU PCIe Root port
00:06.0 PCI bridge: Red Hat, Inc. QEMU PCIe Root port
00:07.0 Ethernet controller: Red Hat, Inc. Virtio network device
00:08.0 USB controller: Red Hat, Inc. QEMU XHCI Host Controller (rev 01)
00:1f.0 ISA bridge: Intel Corporation 82801IB (ICH9) LPC Interface Controller (rev 02)
00:1f.2 SATA controller: Intel Corporation 82801IR/IO/IH (ICH9R/DO/DH) 6 port SATA Controller [AHCI mode] (rev 02)
00:1f.3 SMBus: Intel Corporation 82801I (ICH9 Family) SMBus Controller (rev 02)

$ lspci -nn | grep -i ethernet
00:07.0 Ethernet controller [0200]: Red Hat, Inc. Virtio network device [1af4:1000]

$ lspci -k -s 00:07.0
00:07.0 Ethernet controller: Red Hat, Inc. Virtio network device
	Subsystem: Red Hat, Inc. Device 0001
	Kernel driver in use: virtio-pci
	Kernel modules: virtio_pci

$ lspci -t | head -n 5
-[0000:00]-+-00.0
           +-01.0
           +-02.0
           +-03.0-[01]--
           +-04.0-[02]--
```

`00:07.0` is bus, device and function. The four `PCI bridge` lines are empty slots, there so that a disk can be plugged in while the machine runs, as the next lesson does. The most useful options:

| Option | Adds |
| --- | --- |
| `-k` | Which driver is in use, and which could be |
| `-nn` | The numeric ids, `[1af4:1000]`, vendor and device. These are what you search for |
| `-v`, `-vv` | Details: memory ranges, interrupts, capabilities |
| `-s ADDRESS` | Only this device |
| `-t` | As a tree of bridges |

`-k` answers the most common hardware question there is: the card shows here, so the kernel can see it, but is a driver bound to it? No `Kernel driver in use` line means no driver, and the number from `-nn` is the thing to search for.

## USB

**`lsusb`** (`/usr/bin/lsusb`) is the same for USB. This virtual machine has one controller and one keyboard, though `lsusb` calls it something else:

```console runnable
$ lsusb
Bus 001 Device 001: ID 1d6b:0002 Linux Foundation 2.0 root hub
Bus 001 Device 002: ID 0627:0001 Adomax Technology Co., Ltd QEMU Tablet
Bus 002 Device 001: ID 1d6b:0003 Linux Foundation 3.0 root hub

$ lsusb -t
/:  Bus 001.Port 001: Dev 001, Class=root_hub, Driver=xhci_hcd/4p, 480M
    |__ Port 001: Dev 002, If 0, Class=Human Interface Device, Driver=usbhid, 480M
/:  Bus 002.Port 001: Dev 001, Class=root_hub, Driver=xhci_hcd/4p, 5000M

$ lsusb -d 0627:0001 -v 2>/dev/null | grep -E 'idVendor|idProduct|iProduct'
  idVendor           0x0627 Adomax Technology Co., Ltd
  idProduct          0x0001 QEMU Tablet
  iProduct                4 QEMU USB Keyboard
```

`ID 0627:0001` is the vendor and product, and works like the numbers from `lspci -nn`. The names beside it come from a list of known ids, not from the device. QEMU gives its keyboard, mouse and tablet the same id, and the list says `QEMU Tablet`. The device's own name is `iProduct`, in `-v`. `-t` shows the tree, with speed and driver, and that is where to look when a fast device is running at 480M, because a hub or a cable is holding it back. The keyboard here says 480M too, which only a virtual one would: a real keyboard runs at 1.5M or 12M.

## Disks

```console runnable
$ lsblk -o NAME,SIZE,TYPE,TRAN,MODEL,MOUNTPOINTS
NAME     SIZE TYPE TRAN   MODEL        MOUNTPOINTS
sr0     1024M rom  sata   QEMU DVD-ROM
vda       16G disk virtio
├─vda1  14.9G part virtio              /
├─vda13 1023M part virtio              /boot
├─vda14    4M part virtio
└─vda15  106M part virtio              /boot/efi
```

`sr0` is an empty DVD drive, which QEMU adds unless it is told not to. The module on disks has much more about this one. There is also a catch-all, `lshw`, which prints everything from the firmware's point of view:

```console runnable
$ sudo lshw -short 2>/dev/null | sed -n 1,10p
H/W path           Device      Class          Description
=========================================================
                               system         Standard PC (Q35 + ICH9, 2009)
/0                             bus            Motherboard
/0/0                           memory         96KiB BIOS
/0/400                         processor      QEMU TCG CPU version 2.5+
/0/1000                        memory         1GiB System Memory
/0/1000/0                      memory         1GiB DIMM RAM
/0/100                         bridge         82G33/G31/P35/P31 Express DRAM Controller
/0/100/1                       storage        Virtio block device
```

## Interrupts, ports and DMA

Devices get attention by raising an **interrupt**, and older ones talk through **I/O ports** and **DMA** channels. Those are the resources **`lsdev`** (`/usr/bin/lsdev`, from the `procinfo` package) brings together:

```console runnable
$ lsdev | head -n 8
Device            DMA   IRQ  I/O Ports
------------------------------------------------
0000:00:01.0                   0000-0000
0000:00:02.0                   0000-0000
0000:00:07.0                   0000-0000
0000:00:1f.0                   0000-0000
0000:00:1f.2                   0000-0000
0000:00:1f.3                   0000-0000
```

Every range is `0000-0000`, because `lsdev` ran without `sudo`. The kernel shows the real addresses in `/proc/ioports` to root only, and `sudo lsdev` prints them. Look at the sources that it reads:

```console runnable
$ sed -n 1,6p /proc/interrupts | cut -c1-58
           CPU0       CPU1
  0:       1019          0  IO-APIC   2-edge      timer
  1:          0          9  IO-APIC   1-edge      i8042
  4:          0       1017  IO-APIC   4-edge      ttyS0
  7:          0          0  IO-APIC   7-edge      parport0
  8:          1          0  IO-APIC   8-edge      rtc0

$ grep -E 'virtio|ttyS' /proc/interrupts | wc -l
12

$ sudo sed -n 1,3p /proc/ioports
0000-0cf7 : PCI Bus 0000:00
  0000-001f : dma1
  0020-0021 : pic1

$ cat /proc/dma
 4: cascade
```

`/proc/interrupts` counts, for each line, how many times each CPU took it. It is the one worth watching: run `grep ttyS /proc/interrupts` twice and see it rise. A network card that sends all of its interrupts to CPU0 is a real cause of a slow server. Each interrupt line has an `smp_affinity` in `/proc/irq/N/`, to say which CPUs may take it.

Almost nothing today uses a jumper to set its interrupt or port. Conflicts were a real concern in the ISA days, and are the reason these files exist at all.

## /proc and /sys

Those last few were **`/proc/`**, the older of the two. It began as a view of processes, and collected everything else. **`/sys/`** came with kernel 2.6, to show the device model with a rule: one value per file, and a real tree:

```console runnable
$ ls /sys
block  bus  class  dev  devices  firmware  fs  hypervisor  kernel  module  power

$ ls /sys/class | head -n 6
accel
ata_device
ata_link
ata_port
backlight
bdi

$ ls -l /sys/class/net/ | tail -n 2 | cut -d" " -f9-
enp0s7 -> ../../devices/pci0000:00/0000:00:07.0/virtio2/net/enp0s7
lo -> ../../devices/virtual/net/lo

$ cat /sys/class/net/enp0s7/address /sys/class/net/enp0s7/mtu
52:54:00:12:34:56
1500

$ cat /sys/block/vda/size /sys/block/vda/queue/rotational
33554432
1

$ readlink /sys/class/net/enp0s7/device/driver
../../../../bus/virtio/drivers/virtio_net
```

`size` counts 512-byte sectors, whatever the disk's own sector size, so 33554432 is 16 GiB. `rotational` is 1 because virtio does not tell the kernel otherwise, and then it assumes a spinning disk.

| Folder | What it shows |
| --- | --- |
| `/sys/devices/` | The real tree: every device, under the bus it is on |
| `/sys/class/` | The same devices sorted by kind (`net`, `block`, `tty`), as links |
| `/sys/bus/` | Devices and **drivers** for each bus |
| `/sys/block/` | Block devices |
| `/sys/module/` | Loaded modules, with parameters |
| `/sys/firmware/` | The firmware's tables, including `efi` under UEFI |

Everything else in this lesson reads from these. `lspci -k` looks in `/sys/bus/pci/devices/…/driver`. And `/sys` can be written to, which is where the next part goes.

## Unbinding a driver

A driver and a device can be separated without unloading anything. Each driver has `bind` and `unbind` files, and writing a device's name tells it to let go or take hold. Do this on USB, as losing a virtual keyboard harms nothing here, where nobody types on it:

```console runnable
$ ls /sys/bus/usb/drivers/usbhid/
1-1:1.0  bind  module  new_id  remove_id  uevent  unbind

$ lsusb -t | grep -c Driver=usbhid
1

$ echo 1-1:1.0 | sudo tee /sys/bus/usb/drivers/usbhid/unbind
1-1:1.0

$ lsusb -t | grep -c Driver=usbhid
0

$ lsusb -t | sed -n 2p
    |__ Port 001: Dev 002, If 0, Class=Human Interface Device, Driver=[none], 480M

$ lsusb -d 0627:0001 | wc -l
1

$ echo 1-1:1.0 | sudo tee /sys/bus/usb/drivers/usbhid/bind
1-1:1.0

$ lsusb -t | grep -c Driver=usbhid
1
```

The device stayed on the bus, as `lsusb` shows, with `Driver=[none]`. That is exactly how a device gets passed through to a virtual machine: unbind it here, and give it to `vfio`.

USB has another gate, a level up. A device has an **`authorized`** file. When it reads 0, the kernel keeps the device on the bus but takes away its interfaces, here `1-1:1.0`, the part a driver talks to, so nothing can use it. That is the mechanism behind USB allow-listing tools such as `usbguard`:

```console runnable
$ cat /sys/bus/usb/devices/1-1/authorized
1

$ echo 0 | sudo tee /sys/bus/usb/devices/1-1/authorized
0

$ ls /sys/bus/usb/devices/ | grep -c 1-1:1.0
0

$ lsusb -d 0627:0001 | wc -l
1

$ echo 1 | sudo tee /sys/bus/usb/devices/1-1/authorized
1

$ for i in 1 2 3 4 5; do [ -e /sys/bus/usb/devices/1-1:1.0 ] && break; sleep 1; done; ls /sys/bus/usb/devices/ | grep -c 1-1:1.0
1

$ cat /sys/bus/usb/devices/usb1/authorized_default
1
```

`lsusb` still lists the device, as it reads only what the device says about itself, but with no interface there is nothing for `usbhid` to take. `authorized_default` is what a newly plugged device gets, on that controller. Set it to `0`, and nothing plugged in works until someone says yes.

## D-Bus

Everything so far was the kernel's view. Programs also need to find one another: the desktop has to ask if the machine may suspend, and `hostnamectl` has to tell a service to change the hostname, and neither wants to know the other's PID. **D-Bus** is the message bus they share. A daemon, `dbus-daemon` or the newer `dbus-broker`, carries messages between programs on a socket. There are two kinds of bus:

- **The system bus**, one per machine, for system services. It is `/run/dbus/system_bus_socket`.
- **A session bus**, one per login, for a desktop's programs. `dbus-run-session` starts a private one for a single command.

Programs on the bus own well-known names, such as `org.freedesktop.hostname1`, each of which exposes objects, which have methods and properties. **`busctl`** walks all that:

```console runnable
$ busctl list --no-pager | sed -n 1p | cut -c1-40
NAME                            PID PROC

$ busctl list --no-pager | awk '{print $1}' | grep -E '^org\.freedesktop\.' | head -n 5
org.freedesktop.DBus
org.freedesktop.ModemManager1
org.freedesktop.NetworkManager
org.freedesktop.PackageKit
org.freedesktop.PolicyKit1

$ busctl tree org.freedesktop.hostname1 --no-pager
└─ /org
  └─ /org/freedesktop
    ├─ /org/freedesktop/LogControl1
    └─ /org/freedesktop/hostname1

$ busctl introspect org.freedesktop.hostname1 /org/freedesktop/hostname1 --no-pager | grep -E 'Hostname|Kernel' | cut -c1-70
.SetHostname                        method    sb        -
.SetPrettyHostname                  method    sb        -
.SetStaticHostname                  method    sb        -
.DefaultHostname                    property  s         "localhost"
.Hostname                           property  s         "vm"
.HostnameSource                     property  s         "static"
.KernelName                         property  s         "Linux"
.KernelRelease                      property  s         "7.0.0-43-gene
.KernelVersion                      property  s         "#43-Ubuntu SM
.PrettyHostname                     property  s         ""
.StaticHostname                     property  s         "vm"

$ busctl get-property org.freedesktop.hostname1 /org/freedesktop/hostname1 org.freedesktop.hostname1 KernelRelease
s "7.0.0-43-generic"

$ busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager CanPowerOff
s "challenge"
```

`hostnamectl` is mostly a front for that service. `s` is D-Bus for a string, `sb` a string and a boolean. `challenge` means yes, once the user proves who they are: `org.freedesktop.PolicyKit1`, polkit, decides that, and it asks for a password here because this user came in over SSH, not at the machine's own screen. The older tool, **`dbus-send`**, comes with D-Bus itself and is found in many scripts, and **`dbus-monitor`** shows traffic, like `tcpdump` for the bus:

```console runnable
$ dbus-send --system --print-reply --dest=org.freedesktop.hostname1 /org/freedesktop/hostname1 org.freedesktop.DBus.Properties.Get string:org.freedesktop.hostname1 string:Hostname | tail -n 1
   variant       string "vm"

$ dbus-run-session -- sh -c 'echo "$DBUS_SESSION_BUS_ADDRESS" | cut -d: -f1; busctl --user list --no-pager 2>&1 | cut -d" " -f1'
unix
NAME
:1.0
org.freedesktop.DBus
org.freedesktop.systemd1

$ dbus-uuidgen
f69ccd40f15d5d81b27be63a6af312b2
```

A new session bus has three names on it. `org.freedesktop.DBus` is the bus itself. `:1.0` is the program asking, `busctl`: a name that starts with `:` is a unique name, one for each connection, never used twice. `org.freedesktop.systemd1` is not running but **activatable**: a file in `/usr/share/dbus-1/services/` names it, so the bus could start it on the first call. `dbus-uuidgen` makes the kind of id a bus keeps at `/var/lib/dbus/machine-id`, which the last lesson of the module comes to.

To watch the bus, run `sudo dbus-monitor --system` and do something in another window. It runs until you stop it. `sudo busctl monitor` is the same, with better formatting.

```console runnable
$ exit
logout
```

```quiz
id: hd-driver
question: "A new network card shows in `lspci`, and no interface appears. What is the next command?"
options:
  - text: "`lspci -k -nn -s ADDRESS`, to see whether a driver is bound, and the id to search for"
    correct: true
  - "`lsusb -t`"
  - "`modprobe pci`"
  - "`depmod`"
explain: "If lspci lists it, the bus works. No 'Kernel driver in use' line means no driver has claimed it, and [vendor:device] is what identifies the one you need."
```

```quiz
id: hd-sys-proc
question: "How does `/sys` differ from `/proc`?"
options:
  - "/sys is stored on disk, and /proc in memory"
  - text: "/sys shows the device model as a tree, with one value per file. /proc began as a view of processes, and holds many other things in many formats"
    correct: true
  - "/sys is read-only"
  - "/proc only exists under a container"
explain: "Both are views of the kernel, neither is on disk, and both can be written to in places."
```

```quiz
id: hd-unbind
question: "After `echo 1-1:1.0 > /sys/bus/usb/drivers/usbhid/unbind`, what does `lsusb` show?"
options:
  - "Nothing for that device, as it has gone"
  - text: "The device is still there, as `unbind` only detaches the driver"
    correct: true
  - "An error for that device"
  - "The device with a new address"
explain: "`lsusb -t` shows Driver=[none]. Writing 0 to the device's authorized file is the step that really takes it away from the kernel."
```

```quiz
id: hd-sockets
question: "`lscpu` says 2 sockets, 8 cores per socket and 2 threads per core. How many does `nproc` print?"
options:
  - "2"
  - "8"
  - "16"
  - text: "32"
    correct: true
explain: "CPUs as the kernel counts them are sockets × cores × threads."
```

```quiz
id: hd-dbus
question: "`hostnamectl` needs to change the hostname. How does it reach the service that does this?"
options:
  - "Writes `/proc/sys/kernel/hostname` itself"
  - "Sends a signal to PID 1"
  - text: "Calls a method on `org.freedesktop.hostname1`, over the system D-Bus"
    correct: true
  - "Through a shell script"
explain: "Programs on the bus own well-known names, so a client needs neither a PID nor a path. `busctl` makes the same call by hand."
```

## The commands

| Command | What it does |
| --- | --- |
| `lscpu`, `lscpu -e`, `nproc` | CPUs and how they are arranged |
| `lsmem`, `free -h`, `cat /proc/meminfo` | Memory: ranges, and use |
| `sudo dmidecode -t memory` | What the firmware says about the machine |
| `lspci -k -nn`, `-t`, `-s` | PCI devices, with drivers and ids |
| `lsusb`, `lsusb -t` | USB devices, as a list and a tree |
| `lsblk` | Block devices |
| `sudo lshw -short` | The whole machine, in one list |
| `lsdev`, `cat /proc/interrupts`, `/proc/ioports`, `/proc/dma` | Interrupts, ports and DMA |
| `echo DEV > /sys/bus/BUS/drivers/DRV/unbind` | Detaches a driver from a device |
| `echo 0 > /sys/bus/usb/devices/DEV/authorized` | Blocks a USB device |
| `busctl list`, `tree`, `introspect`, `call`, `get-property` | Reads and calls D-Bus services |
| `dbus-send`, `dbus-monitor`, `dbus-run-session`, `dbus-uuidgen` | D-Bus's own tools |

```mistakes
- **Taking `CPU(s)` for physical chips.** It is threads. Read `Socket(s)` and `Core(s) per socket` too.
- **Stopping at "it shows in `lspci`".** That is only the bus. The `-k` line says whether it works.
- **Reading `free` and thinking the machine is out of memory.** `available` is the number that counts, as the performance module explains.
- **Expecting `dmidecode` to work in a container.** It reads firmware tables through the host's `/dev/mem` or `/sys/firmware`. Many virtual machines fill those in with fiction.
- **Using an old guide's `lsdev` with a modern card.** Most of what it prints is legacy. For a modern device, `lspci -v` has its ranges.
- **Writing to `authorized` on a machine with only a USB keyboard.** Writing `0` removes that keyboard, and there is nothing to type `1` with.
```

## Practice

```task
id: hd-inventory
title: An inventory in one file
goal: |
  In the virtual machine, write `/home/learner/inventory.txt`, with five lines, in this order:

  1. How many CPUs the kernel sees: a number.
  2. Total memory from `/proc/meminfo`, in kB: a number, with no units.
  3. The numeric id of the Ethernet controller, as `lspci -nn` writes it, such as `1af4:1001`.
  4. The name of the kernel driver in use for that device.
  5. The USB id of the one USB device that is not a hub, as `lsusb` writes it.
setup: |
  vm stop
hints:
  - '`nproc`. `awk "/MemTotal/ {print \$2}" /proc/meminfo`.'
  - '`lspci -nn | grep -i ethernet | grep -o "[0-9a-f]\{4\}:[0-9a-f]\{4\}"`. For the driver, `lspci -k -s 00:07.0`.'
  - '`lsusb | grep -v "root hub" | grep -o "ID [^ ]*" | cut -d" " -f2`.'
checks:
  - name: there are five lines
    run: |
      vm run 'wc -l < /home/learner/inventory.txt'
    expect: "5"
    timeout: 300
  - name: CPUs and memory
    run: |
      vm run 'cd /home/learner; [ "$(sed -n 1p inventory.txt)" = "$(nproc)" ] && echo cpus; [ "$(sed -n 2p inventory.txt)" = "$(awk "/MemTotal/ {print \$2}" /proc/meminfo)" ] && echo memory'
    expect: |
      cpus
      memory
  - name: the Ethernet device
    run: |
      vm run 'cd /home/learner; lspci -nn | grep -i ethernet | grep -c "$(sed -n 3p inventory.txt)"; lspci -k | grep -A 3 -i ethernet | grep -c "driver in use: $(sed -n 4p inventory.txt)$"'
    expect: |
      1
      1
  - name: the USB device
    run: |
      vm run 'sed -n 5p /home/learner/inventory.txt'
    expect: "0627:0001"
solution: |
  vm run 'cd /home/learner; nproc > inventory.txt'
  vm run 'cd /home/learner; awk "/MemTotal/ {print \$2}" /proc/meminfo >> inventory.txt'
  vm run 'cd /home/learner; lspci -nn | grep -i ethernet | grep -o "[0-9a-f]\{4\}:[0-9a-f]\{4\}" >> inventory.txt'
  vm run 'cd /home/learner; lspci -k | grep -A 3 -i ethernet | sed -n "s/.*driver in use: //p" >> inventory.txt'
  vm run 'cd /home/learner; lsusb | grep -v "root hub" | grep -o "ID [^ ]*" | cut -d" " -f2 >> inventory.txt'
```

```task
id: hd-usb-block
title: Block new USB devices, and let one in
goal: |
  In the virtual machine, use only sysfs to do the following, in this order:

  1. On the USB bus `usb1`, make sure anything plugged in from now on is not authorised by default.
  2. De-authorise the keyboard, at device `1-1`, so that the kernel takes away its interface, `1-1:1.0`.
  3. Authorise the keyboard again, by writing to the same file. It stays allowed even though the default stays at no.
setup: |
  vm stop
hints:
  - 'The default is `/sys/bus/usb/devices/usb1/authorized_default`.'
  - 'The device has `/sys/bus/usb/devices/1-1/authorized`.'
  - 'Write with `echo 0 | sudo tee FILE`, or use `vm run` from outside.'
checks:
  - name: the default is off
    run: |
      vm run 'cat /sys/bus/usb/devices/usb1/authorized_default'
    expect: "0"
    timeout: 300
  - name: the keyboard is allowed, and working
    run: |
      vm run 'cat /sys/bus/usb/devices/1-1/authorized; for i in 1 2 3 4 5 6 7 8 9 10; do [ -e /sys/bus/usb/devices/1-1:1.0 ] && break; sleep 1; done; ls /sys/bus/usb/devices/ | grep -c "^1-1:1.0$"'
    expect: |
      1
      1
solution: |
  vm run 'echo 0 > /sys/bus/usb/devices/usb1/authorized_default'
  vm run 'echo 0 > /sys/bus/usb/devices/1-1/authorized'
  vm run 'echo 1 > /sys/bus/usb/devices/1-1/authorized'
```

```task
id: hd-dbus-read
title: Ask a service over the bus
goal: |
  In the virtual machine, use `busctl` to write `/home/learner/bus.txt`, with two lines. Each line is what `busctl get-property` prints, with nothing else:

  1. The property `Hostname` of `org.freedesktop.hostname1`, on the object `/org/freedesktop/hostname1` and the interface `org.freedesktop.hostname1`.
  2. The property `OperatingSystemPrettyName` of the same object and interface.
setup: |
  vm stop
hints:
  - '`busctl get-property SERVICE OBJECT INTERFACE PROPERTY`.'
  - 'Each answer starts with its type, `s`, and is a quoted string.'
checks:
  - name: the hostname
    run: |
      vm run 'sed -n 1p /home/learner/bus.txt'
    expect: 's "vm"'
    timeout: 300
  - name: the system's name
    run: |
      vm run '[ "$(sed -n 2p /home/learner/bus.txt)" = "$(busctl get-property org.freedesktop.hostname1 /org/freedesktop/hostname1 org.freedesktop.hostname1 OperatingSystemPrettyName)" ] && echo same; sed -n 2p /home/learner/bus.txt | cut -d" " -f1-2'
    expect: |
      same
      s "Ubuntu
solution: |
  vm run 'cd /home/learner; busctl get-property org.freedesktop.hostname1 /org/freedesktop/hostname1 org.freedesktop.hostname1 Hostname > bus.txt'
  vm run 'cd /home/learner; busctl get-property org.freedesktop.hostname1 /org/freedesktop/hostname1 org.freedesktop.hostname1 OperatingSystemPrettyName >> bus.txt'
```
