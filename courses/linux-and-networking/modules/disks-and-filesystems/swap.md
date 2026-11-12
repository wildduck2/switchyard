---
id: swap
title: "Swap"
summary: "Disk the kernel can move memory to: what swap is for, making swap partitions and swap files with `mkswap`, turning them on and off with `swapon` and `swapoff`, keeping them in `/etc/fstab`, and giving them priorities."
minutes: 30
objectives:
  - Say what swap is for, and see whether a machine has any and uses it
  - Make a swap partition and a swap file with `mkswap`
  - Turn swap on and off with `swapon` and `swapoff`
  - Turn swap on at boot from `/etc/fstab`
  - Set priorities, and say what equal priorities do
sources:
  - title: "mkswap(8)"
    url: https://man7.org/linux/man-pages/man8/mkswap.8.html
  - title: "swapon(8)"
    url: https://man7.org/linux/man-pages/man8/swapon.8.html
  - title: "swaplabel(8)"
    url: https://man7.org/linux/man-pages/man8/swaplabel.8.html
  - title: "systemd.swap(5)"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd.swap.html
  - title: "Linux kernel: vm sysctls, swappiness"
    url: https://docs.kernel.org/admin-guide/sysctl/vm.html
resources:
  - title: "In defence of swap: common misconceptions, Chris Down"
    url: https://chrisdown.name/2018/01/02/in-defence-of-swap.html
    kind: article
    note: "Why a little swap helps even a machine with plenty of memory, by a kernel memory developer."
  - title: "Ubuntu: Swap FAQ"
    url: https://help.ubuntu.com/community/SwapFaq
    kind: guide
    note: "Sizes and settings, with the reasons."
---

## What swap is for

**Swap** is disk the kernel can move pages of memory to, when memory is wanted for something else. It's slow, a thousand times slower than RAM on an SSD, so it's never a substitute for memory. What it gives is a place for pages that some program allocated and hasn't touched for hours, which frees real memory for the page cache and for programs that are busy. With no swap at all, the only pages the kernel can drop under pressure are files it can read back, so it throws out cache that's in use, and then the out-of-memory killer picks a process to end.

This machine has none, as a cloud image usually doesn't:

```console runnable
$ vm stop

$ vm boot --disk data:4G

$ vm run 'swapon --show; free -h'
               total        used        free      shared  buff/cache   available
Mem:           954Mi       212Mi       478Mi       1.0Mi       285Mi       742Mi
Swap:             0B          0B          0B
```

`swapon --show` printed nothing, and `free` shows `Swap: 0B`. The kernel's own list is `/proc/swaps`, which here is just its header.

## A swap partition

Swap on a partition is the classic way. Give the partition the swap type in the table, then write a swap signature on it with **`mkswap`**:

```console runnable
$ printf '%s\n' 'label: gpt' 'size=512MiB, type=swap' 'size=512MiB, type=swap' | vm run 'sfdisk -q /dev/vdb'

$ vm run 'mkswap -L swap1 /dev/vdb1'
Setting up swapspace version 1, size = 512 MiB (536866816 bytes)
LABEL=swap1, UUID=ac9f2349-dc4e-4b84-afb9-d9789d800086
```

`mkswap` writes one page: a header at the start with the size, a label, a UUID and the signature `SWAPSPACE2`, which `blkid` looks for. The size is 4 KiB short of 512 MiB because that first page is the header. Nothing else is written, so it's instant on any size.

Then **`swapon`** hands it to the kernel:

```console runnable
$ vm run 'swapon /dev/vdb1; swapon --show'
NAME      TYPE      SIZE USED PRIO
/dev/vdb1 partition 512M   0B   -1

$ vm run 'cat /proc/swaps'
Filename				Type		Size		Used		Priority
/dev/vdb1                               partition	524284		0		-1
```

| Column | Meaning |
| --- | --- |
| `NAME` | The device or file |
| `TYPE` | `partition` or `file` |
| `SIZE`, `USED` | Its size, and how much holds memory pages now. `/proc/swaps` counts in KiB |
| `PRIO` | Its priority. Negative numbers are ones the kernel picked itself |

## A swap file

A file on an existing filesystem works just as well, and it's much easier to add or resize, because no partition has to change. That's why it's what installers now make. Two things matter: the file must have no holes, since the kernel writes to its blocks directly and a hole has none, and it must be readable only by root, since it'll hold other programs' memory:

```console runnable
$ vm run 'fallocate -l 256M /swapfile; mkswap /swapfile'
mkswap: /swapfile: insecure permissions 0644, fix with: chmod 0600 /swapfile
Setting up swapspace version 1, size = 256 MiB (268431360 bytes)
no label, UUID=d7a8b87c-3f7b-4496-a663-83fd36f4d206

$ vm run 'chmod 600 /swapfile; swapon /swapfile; swapon --show'
NAME      TYPE      SIZE USED PRIO
/dev/vdb1 partition 512M   0B   -1
/swapfile file      256M   0B   -1
```

`mkswap` warned and went ahead, and you fixed the mode before turning it on. **`fallocate`** reserved real blocks for the whole file at once without writing them, which is the fast way on ext4 and XFS. `truncate` would make a file of the right size with no blocks at all, and `mkswap` complains about that too:

```console runnable
$ vm run 'truncate -s 64M /holey; chmod 600 /holey; mkswap /holey; swapon /holey; echo status $?'

mkswap: /holey contains holes or other unsupported extents.
        This swap file can be rejected by kernel on swap activation!
        Use --verbose for more details.

Setting up swapspace version 1, size = 64 MiB (67104768 bytes)
no label, UUID=adf04435-8be1-44a0-8b16-b28068200f0d
swapon: /holey: skipping - it appears to have holes.
status 255

$ vm run 'rm /holey'
```

`swapon` refused it before the kernel was asked, which would have refused it too. `dd if=/dev/zero of=FILE bs=1M count=64` is the other way to make a file with no holes, slower because it writes every byte, and it's what works on filesystems where `fallocate` doesn't. On Btrfs, use `btrfs filesystem mkswapfile`, since copy-on-write and swap need special care.

**`swaplabel`** reads or changes the label and UUID of an existing swap area without remaking it:

```console runnable
$ vm run 'swaplabel /dev/vdb2; mkswap -q /dev/vdb2; swaplabel -L swap2 /dev/vdb2; swaplabel /dev/vdb2'
swaplabel: /dev/vdb2: not a valid swap partition
LABEL: swap2
UUID:  cb94e78f-f75d-45d3-87b7-62d27d883758
```

## Priorities

With several swap areas, the kernel fills the one with the highest priority first. Areas of **equal** priority are used in turn, a page to each, like striping in RAID 0, so two disks of the same speed at the same priority give twice the throughput. Without `-p`, every area gets -1, the same for all, so those are used in turn as well. Older kernels gave each a lower number than the last, -2, then -3, so they filled one after another in the order they were turned on.

Turn everything off with **`swapoff`**, and on again with priorities:

```console runnable
$ vm run 'swapoff -a; swapon -p 10 /dev/vdb1; swapon -p 10 /dev/vdb2; swapon -p 1 /swapfile; swapon --show'
NAME      TYPE      SIZE USED PRIO
/dev/vdb1 partition 512M   0B   10
/dev/vdb2 partition 512M   0B   10
/swapfile file      256M   0B    1
```

`swapoff -a` turned off every swap area. Now the two partitions share the load, and the file is used only when both are full. That's the usual arrangement: fast disks high and equal, slow ones low.

## Watching it work

Fill memory past what's free, and watch pages go out. `python3` is here to fill 900 MiB with bytes, on a machine with 954 MiB, and to run `swapon --show` while it still holds them:

```console runnable
$ vm run 'python3 -c "import subprocess; b = b\"x\" * (900 * 1024 * 1024); subprocess.run([\"swapon\", \"--show\"])"'
NAME      TYPE      SIZE   USED PRIO
/dev/vdb1 partition 512M 137.2M   10
/dev/vdb2 partition 512M 137.2M   10
/swapfile file      256M     0B    1

$ vm run 'grep -E "^(SwapTotal|SwapFree|SwapCached):" /proc/meminfo; vmstat -s | grep -i "swap"'
SwapCached:          152 kB
SwapTotal:       1310708 kB
SwapFree:        1310352 kB
       149168 K swap cache
      1310708 K total swap
          356 K used swap
      1310352 K free swap
         1381 pages swapped in
        70034 pages swapped out
```

The two equal partitions took exactly the same share, and the file nothing. The program has ended, and its pages in swap went with it, so `SwapFree` is nearly back to `SwapTotal`. The 356 K still used belong to other programs: the kernel doesn't pull a page back until something uses it. `SwapCached` is the pages that are in both places at once, read back in but with their swap copy still valid, so they can be dropped again for free. `vmstat -s`'s `swap cache` line, despite its name, is the ordinary file cache: `Cached` plus `SReclaimable` from `/proc/meminfo`, which is `free`'s `buff/cache` without the buffers. It also counts pages swapped in and out since boot, and the ongoing rate is in the `si` and `so` columns of `vmstat 1`. A machine that's swapping out at a steady rate needs more memory, not more swap.

`swapoff` has to bring every page in an area back into memory before it can let go, so it can be slow, and it fails if memory can't hold them:

```console runnable
$ vm run 'swapoff /dev/vdb2; swapon --show'
NAME      TYPE      SIZE USED PRIO
/dev/vdb1 partition 512M 164K   10
/swapfile file      256M   0B    1
```

The pages from `vdb2` came back into RAM, which had room for them now the program had ended. `swapoff` doesn't move pages to another swap area; if memory is short, the kernel may swap some out again later, to whichever area is on.

### swappiness

How eager the kernel is to swap, compared with dropping file cache, is a setting, `vm.swappiness`, from 0 to 200, 60 by default:

```console runnable
$ vm run 'sysctl vm.swappiness'
vm.swappiness = 60
```

Lower means it prefers to drop cache and keep programs' memory in RAM. 10 is common advice for desktops and databases, but measure before you change it. It's a kernel-wide setting, which is why it's changed in this virtual machine and nowhere else in this course. `zram`, swap in a compressed area of RAM, is the other modern twist, and it's what Fedora does by default.

## At boot: fstab and swap units

In `/etc/fstab`, swap has `none` as its mount point and `swap` as its type:

```console runnable
$ vm run 'echo "UUID=$(blkid -o value -s UUID /dev/vdb1) none swap pri=10 0 0" >> /etc/fstab; echo "/swapfile none swap pri=1 0 0" >> /etc/fstab; tail -2 /etc/fstab'
UUID=ac9f2349-dc4e-4b84-afb9-d9789d800086 none swap pri=10 0 0
/swapfile none swap pri=1 0 0

$ vm run 'swapoff -a; systemctl daemon-reload; swapon -a; swapon --show'
NAME      TYPE      SIZE USED PRIO
/dev/vdb1 partition 512M   0B   10
/swapfile file      256M   0B    1
```

**`swapon -a`** turns on everything `fstab` lists as swap, skipping what's `noauto`, as `mount -a` does. `pri=` is the priority, and `discard` is the other option worth knowing, for SSDs. The file is named by its path, because a file has no UUID of its own outside its header.

At boot, systemd reads the same lines into **swap units**, named after the device with `-` for `/`, just as mount units are:

```console runnable
$ vm run 'systemctl list-units --type=swap --no-legend'
  dev-disk-by\x2duuid-ac9f2349\x2ddc4e\x2d4b84\x2dafb9\x2dd9789d800086.swap loaded active active /dev/disk/by-uuid/ac9f2349-dc4e-4b84-afb9-d9789d800086
  swapfile.swap                                                             loaded active active /swapfile
```

The `\x2d` is an escaped `-`, since `-` already means `/` in a unit's name. You can write a `.swap` unit by hand, with `[Swap]` and `What=`, as for mount units, but an `fstab` line is the usual way.

```quiz
id: sw-why
question: "A server has 64 GiB of RAM and never uses more than 40. What does a small swap area still do for it?"
options:
  - text: "Gives memory nobody's touched for hours somewhere to go, leaving more RAM for the page cache"
    correct: true
  - text: "Nothing: swap is used only when RAM is full"
  - text: "Makes its programs faster, since swap is read in parallel"
  - text: "Holds a copy of RAM for after a crash"
explain: "The kernel weighs idle anonymous memory against cache. Without swap, idle memory has to stay in RAM, however idle."
```

```quiz
id: sw-holes
question: "Why does `swapon` refuse a swap file made with `truncate`?"
options:
  - text: "It has holes, and the kernel writes to a swap file's blocks directly, which a hole doesn't have"
    correct: true
  - text: "`truncate` makes files owned by the user, and swap must be owned by root"
  - text: "Swap files must be at least 128 MiB"
  - text: "`truncate` doesn't write a swap signature"
explain: "`mkswap` wrote the signature, and even warned about holes. `fallocate` or `dd` gives the file real blocks."
```

```quiz
id: sw-prio
question: "Two swap partitions on two equally fast disks are both at priority 5. How does the kernel use them?"
options:
  - text: "In turn, a page to each, so both fill together"
    correct: true
  - text: "The first one turned on, until it's full, then the second"
  - text: "The larger first"
  - text: "Only one: equal priorities mean the second is a standby"
explain: "Equal priority means round-robin, like striping. Different priorities mean the higher fills first."
```

```quiz
id: sw-perm
question: "`mkswap` warns `insecure permissions 0644`. What's the risk?"
options:
  - text: "Any user could read the file, which will hold other programs' memory, passwords included"
    correct: true
  - text: "Any user could turn it off with `swapoff`"
  - text: "The kernel won't use a file another user can write"
  - text: "None: the warning is about the folder, not the file"
explain: "Swap holds whatever memory was swapped out. Mode 600 keeps it root's."
```

```quiz
id: sw-off
question: "`swapoff` on a busy machine takes minutes, and then fails. Why?"
options:
  - text: "It must bring every page back into memory first, and memory couldn't hold them all"
    correct: true
  - text: "It erases the swap area as it goes, block by block"
  - text: "It waits for every process using swap to exit"
  - text: "The swap area was in `fstab`, which locks it"
explain: "Pages move back to RAM, or to other swap. If there's nowhere for them, it gives up."
```

## The commands

| Command | What it does |
| --- | --- |
| `swapon --show`, `cat /proc/swaps`, `free -h` | Shows swap areas and their use |
| `mkswap -L NAME DEVICE-OR-FILE` | Writes a swap header |
| `fallocate -l SIZE FILE` | Makes a file with real blocks and no holes |
| `swapon DEVICE`, `swapon -p N DEVICE` | Turns a swap area on, with a priority |
| `swapon -a` | Turns on everything `fstab` lists as swap |
| `swapoff DEVICE`, `swapoff -a` | Turns one or all off |
| `swaplabel DEVICE`, `swaplabel -L NAME DEVICE` | Reads or sets a swap label |
| `sysctl vm.swappiness` | How eagerly the kernel swaps |
| `vmstat -s`, `vmstat 1` | Counts of pages swapped, and the rate |
| `systemctl list-units --type=swap` | The swap units systemd made |
| `UUID=… none swap pri=N 0 0` | An `fstab` line for swap |

```mistakes
- **A swap file made with `truncate`.** It has holes, and the kernel refuses it. Use `fallocate` or `dd`.
- **A swap file readable by anyone.** It holds memory, secrets included. `chmod 600` before `swapon`.
- **Forgetting `mkswap` after `sfdisk` sets type swap.** The partition type is a label in the table. `swapon` needs the header.
- **Adding swap to fix a machine that swaps all the time.** Constant swapping means the work doesn't fit in memory. Swap makes it survive, not fast.
- **`swapoff` on a machine low on memory.** It must bring all those pages back first, and can trigger the out-of-memory killer.
- **Putting swap on a Btrfs file with `fallocate`.** Btrfs needs `btrfs filesystem mkswapfile`.
```

## Practice

These tasks use the virtual machine with a blank disk. Each setup boots it fresh and partitions the disk.

```task
id: sw-part
title: Add a swap partition
goal: |
  `/dev/vdb1` is an empty 512 MiB partition. In the virtual machine:

  - Make it swap, labelled `fast`.
  - Turn it on now, at priority 20.
  - Make it come back at boot from `/etc/fstab`, by its **UUID**, at the same priority.
setup: |
  vm stop
  vm boot --disk data:4G
  printf '%s\n' 'label: gpt' 'size=512MiB, type=swap' 'size=512MiB, type=swap' | vm run 'sfdisk -q /dev/vdb'
hints:
  - '`mkswap -L fast /dev/vdb1`, then `swapon -p 20 /dev/vdb1`.'
  - 'The line is `UUID=… none swap pri=20 0 0`, with the UUID from `blkid -o value -s UUID /dev/vdb1`.'
checks:
  - name: vdb1 is swap labelled fast
    run: |
      vm run 'echo $(blkid -o value -s LABEL -s TYPE /dev/vdb1)'
    expect: fast swap
    timeout: 300
  - name: it is on at priority 20
    run: |
      vm run 'swapon --show=NAME,PRIO --noheadings | awk "\$1 == \"/dev/vdb1\" {print \$2}"'
    expect: "20"
  - name: fstab turns it on by UUID at priority 20
    run: |
      vm run 'u=$(blkid -o value -s UUID /dev/vdb1); awk -v u="UUID=$u" "\$1 == u && \$3 == \"swap\" {print \$4}" /etc/fstab'
    expect: pri=20
solution: |
  vm run 'mkswap -L fast /dev/vdb1; swapon -p 20 /dev/vdb1'
  vm run 'echo "UUID=$(blkid -o value -s UUID /dev/vdb1) none swap pri=20 0 0" >> /etc/fstab'
```

```task
id: sw-file
title: Add a swap file
goal: |
  In the virtual machine:

  - Make a 300 MiB swap file at `/swapfile`, readable only by root.
  - Turn it on now, at priority 5.
  - Make it come back at boot from `/etc/fstab`, at the same priority.
setup: |
  vm stop
  vm boot --disk data:4G
hints:
  - '`fallocate -l 300M /swapfile`, `chmod 600 /swapfile`, `mkswap /swapfile`, `swapon -p 5 /swapfile`.'
  - 'In `fstab` a file is named by its path: `/swapfile none swap pri=5 0 0`.'
checks:
  - name: /swapfile is 300 MiB, mode 600
    run: |
      vm run 'stat -c "%s %a" /swapfile'
    expect: 314572800 600
    timeout: 300
  - name: it is on, as a file, at priority 5
    run: |
      vm run 'swapon --show=NAME,TYPE,PRIO --noheadings | awk "\$1 == \"/swapfile\" {print \$2, \$3}"'
    expect: file 5
  - name: fstab turns it on at priority 5
    run: |
      vm run 'awk "\$1 == \"/swapfile\" && \$3 == \"swap\" {print \$4}" /etc/fstab'
    expect: pri=5
solution: |
  vm run 'fallocate -l 300M /swapfile; chmod 600 /swapfile; mkswap /swapfile; swapon -p 5 /swapfile'
  vm run 'echo "/swapfile none swap pri=5 0 0" >> /etc/fstab'
```

```task
id: sw-retire
title: Retire a swap area
goal: |
  This machine has two swap partitions on, both in `/etc/fstab`. `/dev/vdb2` is on a disk that is about to be removed.

  In the virtual machine, turn `/dev/vdb2` off, and remove its line from `/etc/fstab`, leaving `/dev/vdb1` on and in `fstab`.
setup: |
  vm stop
  vm boot --disk data:4G
  printf '%s\n' 'label: gpt' 'size=512MiB, type=swap' 'size=512MiB, type=swap' | vm run 'sfdisk -q /dev/vdb'
  vm run 'mkswap -q -L one /dev/vdb1; mkswap -q -L two /dev/vdb2; printf "LABEL=one none swap pri=10 0 0\nLABEL=two none swap pri=10 0 0\n" >> /etc/fstab; systemctl daemon-reload; swapon -a'
hints:
  - '`swapoff /dev/vdb2`, or `swapoff LABEL=two`.'
  - 'Delete the line with `sed -i ''/^LABEL=two /d'' /etc/fstab`, then `systemctl daemon-reload`.'
checks:
  - name: vdb2 is off
    run: |
      vm run 'swapon --show=NAME --noheadings | grep -c "^/dev/vdb2$"'
    expect: "0"
    timeout: 300
  - name: vdb1 is still on
    run: |
      vm run 'swapon --show=NAME --noheadings | grep -c "^/dev/vdb1$"'
    expect: "1"
  - name: fstab has one swap line, for the label one
    run: |
      vm run 'awk "\$3 == \"swap\" {print \$1}" /etc/fstab'
    expect: LABEL=one
solution: |
  vm run 'swapoff /dev/vdb2; sed -i "/^LABEL=two /d" /etc/fstab; systemctl daemon-reload'
```
