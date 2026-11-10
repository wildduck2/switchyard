---
id: memory-and-swap
title: "Memory and swap"
summary: "Reading free and /proc/meminfo, why cache is not used memory, what available means, how a machine shows it is really short, watching the OOM killer choose a victim and steering it with choom, adding a swap file, swappiness, zram, and slabtop."
minutes: 40
objectives:
  - Read `free` and `/proc/meminfo`, and tell cache from used memory
  - Use `available`, not `free`, to judge whether a machine is short
  - Watch the OOM killer choose a victim, and read why, and steer it with `choom`
  - Add swap with `mkswap` and `swapon`, and tune `swappiness`
  - Say what `zramctl` and `slabtop` show
sources:
  - title: "free(1)"
    url: https://man7.org/linux/man-pages/man1/free.1.html
  - title: "proc_meminfo(5)"
    url: https://man7.org/linux/man-pages/man5/proc_meminfo.5.html
  - title: "choom(1)"
    url: https://man7.org/linux/man-pages/man1/choom.1.html
  - title: "swapon(8)"
    url: https://man7.org/linux/man-pages/man8/swapon.8.html
  - title: "zramctl(8)"
    url: https://man7.org/linux/man-pages/man8/zramctl.8.html
  - title: "slabtop(1)"
    url: https://man7.org/linux/man-pages/man1/slabtop.1.html
resources:
  - title: "Documentation for /proc/sys/vm/"
    url: https://docs.kernel.org/admin-guide/sysctl/vm.html
    kind: docs
    note: "swappiness, overcommit and the dirty ratios, from the kernel."
  - title: "Linux ate my RAM!"
    url: https://www.linuxatemyram.com/
    kind: article
    note: "A one-page site that exists because this question gets asked so often."
---

## This lesson's machine

Filling memory on purpose would affect every program on a shared kernel, so this lesson runs in the virtual machine, which has its own kernel and 1 GiB of RAM. Commands run inside it, after typing `vm`:

```console runnable
$ vm

$ uname -r
7.0.0-43-generic
```

## free

`free` is the first reading, and the most misread command on Linux:

```console runnable
$ free -h
               total        used        free      shared  buff/cache   available
Mem:           954Mi       322Mi       558Mi       1.0Mi       215Mi       632Mi
Swap:             0B          0B          0B
```

| Column | Means |
| --- | --- |
| `total` | All the memory the kernel can use |
| `used` | Total, minus free and minus cache and buffers |
| `free` | Memory holding nothing at all |
| `shared` | Mostly `tmpfs` |
| `buff/cache` | Memory holding copies of files. It can be given back |
| `available` | **How much a new program could have without swapping** |

Read `available`. A healthy machine that's been up for a month has very little `free`, as the kernel fills spare memory with files it has read, because memory doing nothing is memory wasted. When a program needs it, the kernel throws away a clean copy and hands it over.

So here's what makes people panic, and it's fine: read a large file, and watch `free` fall while `available` barely moves.

```console runnable
$ dd if=/dev/zero of=/home/learner/big bs=1M count=400 status=none

$ cat /home/learner/big > /dev/null

$ free -h | head -n 2
               total        used        free      shared  buff/cache   available
Mem:           954Mi       318Mi       157Mi       1.0Mi       625Mi       636Mi
```

Then ask the kernel to drop what it can, and see it come back. This is a test, not a fix; it just makes everything slower for a while as files get read again:

```console runnable
$ sync; echo 3 | sudo tee /proc/sys/vm/drop_caches > /dev/null

$ free -h | head -n 2
               total        used        free      shared  buff/cache   available
Mem:           954Mi       299Mi       685Mi       1.0Mi        87Mi       655Mi

$ rm /home/learner/big
```

## /proc/meminfo

`free` is a summary of this file:

```console runnable
$ sed -n 1,12p /proc/meminfo
MemTotal:         977868 kB
MemFree:          700980 kB
MemAvailable:     672696 kB
Buffers:            2968 kB
Cached:            79128 kB
SwapCached:            0 kB
Active:           124220 kB
Inactive:           6568 kB
Active(anon):      57184 kB
Inactive(anon):        0 kB
Active(file):      67036 kB
Inactive(file):     6568 kB
```

| Field | Means |
| --- | --- |
| `MemAvailable` | The kernel's own estimate, and what `free` prints as `available` |
| `Cached`, `Buffers` | File contents, and block device metadata, held in memory |
| `Active`, `Inactive` | Recently used, and less so. Inactive goes first |
| `(anon)` | Program memory with no file behind it: heaps and stacks. It can only go to swap |
| `(file)` | Memory holding a file's data, which can be dropped or written back |
| `Dirty`, `Writeback` | File data waiting to reach the disk, and on its way |
| `Slab` | The kernel's own objects; `SReclaimable` can be freed |
| `HugePages_Total` | Reserved large pages. They count as used, even if nothing uses them |
| `Committed_AS` | How much all programs have asked for, which can exceed total memory |

`anon` against `file` is the distinction behind everything else here. To free file memory, the kernel can just drop it, or write it back first. To free anonymous memory, it has nowhere to go except swap, and with no swap it can't be freed at all.

## How to tell a machine is really short

`free` being small isn't the signal. These are:

| Sign | Where |
| --- | --- |
| `available` is a small share of `total`, and falling | `free` |
| `si` and `so` both steadily nonzero | `vmstat 1` |
| `some` and especially `full` raised on memory | `/proc/pressure/memory` |
| Files keep being re-read, so `bi` is high with little obvious reason | `vmstat 1` |
| `Out of memory: Killed process` | `journalctl -k` |

A little data in swap isn't a problem at all: the kernel moved out pages nobody was using, and they aren't coming back. `si` and `so` both running together is the problem. That is **thrashing**, with programs and swap fighting over the same memory, and it can bring a large machine to a crawl while its CPUs sit idle.

To find who holds the memory, sort by resident size, in KiB:

```console runnable
$ ps -eo rss,comm --sort=-rss | head -n 5
  RSS COMMAND
30080 networkd-dispat
20220 NetworkManager
16408 systemd
15948 systemd-journal
```

`COMMAND` is the name the kernel keeps for a process, cut to 15 characters, so `networkd-dispat` is `networkd-dispatcher`, a Python program that runs scripts when a network link changes. `RSS` counts memory shared with other processes, so adding up a column overstates things. `pidstat -r 1` shows the same over time, with `majflt/s`, the page faults that had to go to the disk.

## The OOM killer

Linux lets programs ask for more than exists, because most never use all they asked for. That is **overcommit**, and it mostly works. When it doesn't, and memory and swap have run out with something still asking, the kernel has no way to refuse: the page is already promised. So it picks a process and kills it. That's the **out-of-memory killer**.

GNU's `tail` is the easy way to fill memory: it keeps what it reads while it looks for line ends, and `/dev/zero` has none. This Ubuntu's own `tail` is the Rust rewrite from uutils, which doesn't keep it, and prints the zeros instead, so use the GNU one, installed as `gnutail`. The VM has 1 GiB and no swap, so it doesn't take long:

```console runnable
$ gnutail /dev/zero
Killed                     gnutail /dev/zero

$ echo $?
137
```

`Killed`, and 137 is 128 plus 9, the number of `SIGKILL`. Nothing in the program could catch that. All the explaining goes to the kernel's log:

```console runnable
$ sudo dmesg | grep -E 'invoked oom-killer|oom-kill:|Out of memory'
[   98.103033] gnutail invoked oom-killer: gfp_mask=0x140cca(GFP_HIGHUSER_MOVABLE|__GFP_COMP), order=0, oom_score_adj=0
[   98.123937] oom-kill:constraint=CONSTRAINT_NONE,nodemask=(null),cpuset=/,mems_allowed=0,global_oom,task_memcg=/user.slice/user-1000.slice/session-3.scope,task=gnutail,pid=1175,uid=1000
[   98.125468] Out of memory: Killed process 1175 (gnutail) total-vm:773376kB, anon-rss:767316kB, file-rss:1708kB, shmem-rss:0kB, UID:1000 pgtables:1544kB oom_score_adj:0

$ sudo dmesg | grep -A 8 'Tasks state' | cut -c 16- | head -n 7
Tasks state (memory values in pages):
[  pid  ]   uid  tgid total_vm      rss rss_anon rss_file rss_shmem pgtables_bytes swapents oom_score_adj name
[    303]     0   303    10615     1038      344      692         2   102400        0          -250 systemd-journal
[    330]     0   330    69896     2435      550     1885         0    81920        0         -1000 multipathd
[    346]     0   346     9995     2028     1256      772         0   106496        0         -1000 systemd-udevd
[    347]   989   347     5640     1290      630      660         0    94208        0             0 systemd-resolve
[    483]     0   483     3175      489       64      425         0    57344        0         -1000 auditd
```

The log has who asked (`gnutail`, this time; it's usually whichever program happens to need a page next, not necessarily the guilty one), a table of everything that was running, and the victim. `constraint=CONSTRAINT_NONE` means the whole machine was short. `CONSTRAINT_MEMCG` would mean one cgroup hit its own limit, while the machine had plenty.

To decide, the kernel gives each process a score: roughly the share of memory it uses, as a number out of 1000, plus an adjustment it can be given. The highest score dies. `choom` reads and changes both:

```console runnable
$ choom -p $$
pid 1033's current OOM score: 670
pid 1033's current OOM score adjust value: 0

$ cat /proc/$$/oom_score
670

$ cat /proc/$$/oom_score_adj
0
```

The adjustment runs from -1000 to 1000. -1000 means never choose this; 1000 means choose this first. A learner can raise their own and only root can lower it:

```console runnable
$ choom -n 500 -- sleep 100 &
[1] 1263

$ cat /proc/$!/oom_score_adj
500

$ kill %1
[1]+  Terminated                 choom -n 500 -- sleep 100
```

For a service, `OOMScoreAdjust=` in the unit does the same, and `systemd-udevd` above runs at -1000 for that reason. Protecting a database from being the victim is common and reasonable. Protecting everything just moves the kill somewhere else, and a machine where nothing can be chosen panics.

## Swap

Swap is disk space for anonymous memory. It's not more RAM, as a disk is thousands of times slower. What it buys you is somewhere for pages nobody's using to go, freeing real memory for something better, and a slow decline in place of a sudden kill.

There's none here yet. A swap file takes three commands, and permissions matter, since it holds what programs had in memory, so nobody else should read it:

```console runnable
$ sudo fallocate -l 1G /swapfile

$ sudo chmod 600 /swapfile

$ sudo mkswap /swapfile
Setting up swapspace version 1, size = 1024 MiB (1073737728 bytes)
no label, UUID=36d2dac2-fe06-4f9a-bf1e-4c6ef2492f76

$ sudo swapon /swapfile

$ swapon --show
NAME      TYPE  SIZE USED PRIO
/swapfile file 1024M   0B   -1

$ free -h | tail -n 1
Swap:          1.0Gi          0B       1.0Gi
```

To make it last, add a line to `/etc/fstab`, and to take it away again, `sudo swapoff /swapfile`, which reads everything in it back into memory first:

```console
/swapfile none swap sw 0 0
```

A swap file has to be contiguous on some filesystems, which is what `fallocate` gives on ext4. On Btrfs it needs `btrfs filesystem mkswapfile`. A whole partition works too: the next module uses `mkswap` on one. `PRIO` decides which swap gets used first, when you have several, and equal priorities are shared in turn.

Now give `gnutail` more than the machine has, but not more than memory and swap together. `head` stops the zeros at 1200 MiB, so this time `gnutail` reaches the end and exits by itself. `vmstat 5` runs in the background meanwhile, writing a line every five seconds to a file:

```console runnable
$ vmstat 5 > /home/learner/vmstat.txt &
[1] 1365

$ head -c 1200M /dev/zero | gnutail > /dev/null

$ kill %1
[1]+  Terminated                 vmstat 5 > /home/learner/vmstat.txt

$ awk 'NR <= 2 || $7 > 0 || $8 > 0' /home/learner/vmstat.txt | cut -c 1-60 | head -n 8
procs -----------memory---------- ---swap-- -----io---- -sys
 r  b   swpd   free   buff  cache   si   so    bi    bo   in
 2  0  25744  73304   1668  54332   30 2790    75  3083 4207
 1  0 115332  70980   1668  52036    7 8921    12  8921 6693
 1  0 188052  68196   1668  52400    0 7245    74  7244 5313
 1  0 274492  68492   1808  52464    0 8610    38  8628 6406
 2  0 364092  60364   1808  52464    0 8924     0  8924 6488
 2  0 438140  69556   1944  53344    0 7378   203  7378 5736

$ swapon --show
NAME      TYPE  SIZE USED PRIO
/swapfile file 1024M 1.9M   -1
```

The `awk` keeps the two header lines and every line where `si` or `so`, the seventh and eighth columns, is above 0. `so` is KiB a second written out to swap, around 8 MiB a second here, and `swpd`, the total in swap, climbs with it, to over 400 MiB by the sixth line. `free` stays near 70,000 KiB the whole time: the kernel keeps a little memory free and moves the rest of `gnutail`'s pages out. `bo` matches `so`, as the swap file is on the disk. `si` stays near 0, as nothing wanted those pages back, so this is swap doing its job, not thrashing. Once `gnutail` exits, its memory is freed, the part in swap with it, and `USED` is back to almost nothing.

## swappiness

`vm.swappiness` says how willing the kernel is to swap anonymous memory, as against dropping file cache. It runs from 0 to 200, with 60 by default, and 100 means it treats them equally:

```console runnable
$ sysctl vm.swappiness
vm.swappiness = 60

$ sudo sysctl vm.swappiness=10
vm.swappiness = 10
```

| Value | Suits |
| --- | --- |
| 0–10 | A machine with lots of RAM, and swap only as a safety net; databases often want this |
| 60 | The default, and fine for most things |
| 100+ | Swap faster than the disk holding files, such as zram |

A value of 0 still swaps when there's nothing else to do. It doesn't turn swap off. To make a change last, use a file in `/etc/sysctl.d/`, as in the kernel parameters lesson.

## zram

**zram** makes a compressed block device out of RAM. Used as swap, it trades CPU time for memory: pages go out compressed to a third or so of their size and stay in memory. Fedora and many phones use it by default. `zramctl` sets one up:

```console runnable
$ sudo modprobe zram

$ sudo zramctl --find --size 512M --algorithm zstd
/dev/zram0

$ sudo mkswap /dev/zram0 > /dev/null

$ sudo swapon --priority 100 /dev/zram0

$ zramctl
NAME       ALGORITHM DISKSIZE DATA COMPR TOTAL STREAMS MOUNTPOINT
/dev/zram0 zstd          512M   4K   64B   20K         [SWAP]
```

`DATA` is what's been stored, `COMPR` is its compressed size and `TOTAL` is what it's really using, the compressed data and zram's own bookkeeping. One page has gone to it already, which shows that bookkeeping: 20K of memory to hold 4K. With hundreds of megabytes in it, the bookkeeping is lost in the saving. `STREAMS` is blank: `zramctl` reads it from a file that this kernel no longer has, as zram now runs a compression stream for each CPU by itself. The priority of 100 makes it fill before the slower swap file. Clean up with:

```console runnable
$ sudo swapoff /dev/zram0

$ sudo zramctl --reset /dev/zram0

$ sudo swapoff /swapfile

$ sudo rm /swapfile
```

## slabtop

The kernel's own structures take memory too: an entry for each file it has looked up, each open socket, and so on. They're kept in **slab** caches. `slabtop` lists them; it's usually a curiosity, until `used` in `free` is large and no process owns it. `-o` prints once, and `-s c` sorts by size:

```console runnable
$ sudo slabtop -o -s c | head -n 12 | cut -c 1-78
 Active / Total Objects (% used)    : 160148 / 195873 (81.8%)
 Active / Total Slabs (% used)      : 6483 / 6483 (100.0%)
 Active / Total Caches (% used)     : 335 / 423 (79.2%)
 Active / Total Size (% used)       : 43133.13K / 50353.36K (85.7%)
 Minimum / Average / Maximum Object : 0.01K / 0.26K / 12.50K

  OBJS ACTIVE  USE OBJ SIZE  SLABS OBJ/SLAB CACHE SIZE NAME
 34200  34200 100%    0.13K   1140       30      4560K kernfs_node_cache
  5408   3976  73%    0.60K    416       13      3328K inode_cache
   204    204 100%   12.50K    102        2      3264K task_struct
 16044   7380  45%    0.19K    764       21      3056K dentry
  1610    672  41%    1.10K    115       14      1840K ext4_inode_cache
```

Here the top is `kernfs_node_cache`, the entries behind `/sys` and the cgroup files, which is normal for a small machine. A huge `dentry` line, of many gigabytes, usually means a program looking up huge numbers of files, often files that don't exist. Most of it can be reclaimed, and `SReclaimable` in `/proc/meminfo` says how much.

## The commands

| Command | What it does |
| --- | --- |
| `free -h` | Memory and swap, in readable units |
| `cat /proc/meminfo` | The full account |
| `ps -eo rss,comm --sort=-rss` | Processes by memory |
| `pidstat -r 1` | Memory use and page faults over time |
| `choom -p PID` | A process's OOM score and adjustment |
| `choom -n VALUE -- CMD` | Run a program with an adjustment |
| `fallocate -l 1G /swapfile` | Make a file to swap to |
| `mkswap FILE` | Write swap's header |
| `swapon FILE`, `swapoff FILE` | Start and stop using it |
| `swapon --show` | Swap areas |
| `sysctl vm.swappiness=10` | Prefer dropping cache over swapping |
| `zramctl` | Compressed RAM devices |
| `slabtop -o -s c` | The kernel's caches, largest first |
| `journalctl -k`, `dmesg` | The kernel's log, for OOM kills |

```quiz
id: mem-free
question: "`free -h` on a server shows `free` at 200Mi of 64Gi, and `available` at 51Gi. Is it short of memory?"
options:
  - text: "No: most of it is file cache that can be handed back at once, and `available` is the number to read"
    correct: true
  - "Yes: only 200Mi is free"
  - "Yes, unless swap is empty"
  - "It can't be told from this"
explain: "A busy, healthy machine keeps little free, since unused memory is wasted."
```

```quiz
id: mem-thrash
question: "Which reading shows a machine is short of memory right now?"
options:
  - "Some of swap is in use"
  - "`free` is small"
  - text: "`si` and `so` are both steadily nonzero in `vmstat 1`"
    correct: true
  - "`buff/cache` is large"
explain: "A little swap in use is often idle pages. Steady traffic in both directions means pages are being pushed out and needed back."
```

```quiz
id: mem-oom
question: "A program dies with `Killed` and status 137. Where do you find out why?"
options:
  - "Its own log, since it reported the error"
  - text: "The kernel's log: `journalctl -k` or `dmesg`, looking for `Out of memory: Killed process`"
    correct: true
  - "`/var/log/oom`"
  - "`free`"
explain: "`SIGKILL` can't be caught, so the program can't log anything. 137 is 128 plus 9."
```

```quiz
id: mem-score
question: "A database must not be the OOM killer's victim. What's the normal way?"
options:
  - "Give it a high nice value"
  - text: "Give its unit a low `OOMScoreAdjust=`, such as -900"
    correct: true
  - "Turn off overcommit, then reboot"
  - "Set swappiness to 0"
explain: "The adjustment moves its score. -1000 means never, and that only moves the kill to something else."
```

```quiz
id: mem-swappiness
question: "What does `vm.swappiness=0` do?"
options:
  - "Turns off swap"
  - "Removes all swap files"
  - text: "Makes the kernel avoid swapping anonymous memory until there's no other choice, though it still can"
    correct: true
  - "Uses swap before any cache is dropped"
explain: "It weights swap against dropping file cache. `swapoff -a` is what turns swap off."
```

```quiz
id: mem-anon
question: "Why is anonymous memory harder to free than file cache?"
options:
  - text: "A file's copy can be dropped or read again from disk, but anonymous memory has no file behind it, so it needs swap"
    correct: true
  - "It's stored in the kernel"
  - "It's always bigger"
  - "It's encrypted"
explain: "With no swap, anonymous memory can't be freed at all, short of the program ending."
```

```mistakes
- **Panicking at `free`'s second column.** Cache counts as neither free nor used. Read `available`.
- **Running `drop_caches` to "free memory".** It works once, and then everything's slower until the cache is back. It's for tests.
- **Thinking any swap use is bad.** Idle pages in swap are fine. It's `si` and `so` both running that hurts.
- **Blaming the process named in `invoked oom-killer`.** That's whoever asked next. Read the table and the victim's line.
- **Adding up `RSS`.** Shared pages get counted in each process that maps them.
- **Forgetting `chmod 600` on a swap file.** It holds what programs had in memory.
- **Setting `swappiness=0` to disable swap.** It doesn't. Use `swapoff`.
```

## Practice

Two tasks in the virtual machine, then one reading a saved log.

```task
id: mem-swapfile
title: Add a swap file that lasts
goal: |
  In the virtual machine, add a 512 MiB swap file at `/swapfile`, in use now and at every boot. Set `vm.swappiness` to 20, with a file in `/etc/sysctl.d/`, also now and at every boot.
setup: |
  vm stop
hints:
  - '`sudo fallocate -l 512M /swapfile`, then `chmod 600`, `mkswap`, `swapon`.'
  - 'The `/etc/fstab` line is `/swapfile none swap sw 0 0`.'
  - 'Put `vm.swappiness = 20` in a file named `/etc/sysctl.d/90-swap.conf`, and load it with `sudo sysctl --system`.'
checks:
  - name: in use now, at the right size
    run: |
      vm run 'swapon --show=NAME,SIZE --noheadings' | tr -s ' '
    expect: |
      /swapfile 512M
    timeout: 300
  - name: nobody else can read it
    run: |
      vm run 'stat -c "%a %U" /swapfile'
    expect: |
      600 root
  - name: in fstab
    run: |
      vm run 'awk "\$1 == \"/swapfile\" { print \$1, \$3 }" /etc/fstab'
    expect: |
      /swapfile swap
  - name: swappiness is set
    run: |
      vm run 'sysctl -n vm.swappiness'
    expect: |
      20
  - name: it comes back after a reboot
    run: |
      vm reboot > /dev/null 2>&1
      vm run 'swapon --show=NAME --noheadings; sysctl -n vm.swappiness'
    expect: |
      /swapfile
      20
    timeout: 300
solution: |
  vm run 'fallocate -l 512M /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile'
  vm run 'echo "/swapfile none swap sw 0 0" >> /etc/fstab'
  vm run 'echo "vm.swappiness = 20" > /etc/sysctl.d/90-swap.conf && sysctl --system'
```

```task
id: mem-victim
title: Choose the OOM killer's victim
goal: |
  In the virtual machine, `/usr/local/bin/keeper` is a program that must survive, and `/usr/local/bin/worker` is one that doesn't matter. Both are running as services: `keeper.service` and `worker.service`.

  Using `OOMScoreAdjust=` in a drop-in for each, make `keeper` never be chosen (-1000), and make `worker` the first choice (1000). Restart both, so that the running processes have those values.
setup: |
  vm stop
  vm run 'printf "%s\n" "#!/bin/sh" "exec sleep infinity" > /usr/local/bin/keeper; cp /usr/local/bin/keeper /usr/local/bin/worker; chmod +x /usr/local/bin/keeper /usr/local/bin/worker; for s in keeper worker; do printf "%s\n" "[Service]" "ExecStart=/usr/local/bin/$s" "[Install]" "WantedBy=multi-user.target" > /etc/systemd/system/$s.service; done; systemctl daemon-reload; systemctl enable --now keeper worker'
hints:
  - 'A drop-in is a file such as `/etc/systemd/system/keeper.service.d/oom.conf`.'
  - 'It needs a `[Service]` line, then `OOMScoreAdjust=-1000`.'
  - '`sudo systemctl daemon-reload`, then restart.'
checks:
  - name: keeper is protected
    run: |
      vm run 'cat /proc/$(systemctl show -p MainPID --value keeper)/oom_score_adj'
    expect: |
      -1000
    timeout: 300
  - name: worker is first in line
    run: |
      vm run 'cat /proc/$(systemctl show -p MainPID --value worker)/oom_score_adj'
    expect: |
      1000
  - name: it is set in the units
    run: |
      vm run 'systemctl show -p OOMScoreAdjust keeper worker | sort'
    expect: |
      OOMScoreAdjust=-1000
      OOMScoreAdjust=1000
solution: |
  vm run 'mkdir -p /etc/systemd/system/keeper.service.d /etc/systemd/system/worker.service.d'
  vm run 'printf "%s\n" "[Service]" "OOMScoreAdjust=-1000" > /etc/systemd/system/keeper.service.d/oom.conf'
  vm run 'printf "%s\n" "[Service]" "OOMScoreAdjust=1000" > /etc/systemd/system/worker.service.d/oom.conf'
  vm run 'systemctl daemon-reload && systemctl restart keeper worker'
```

```task
id: mem-who
title: Read an OOM kill
goal: |
  `/home/learner/oom.log` is the kernel's log from a machine that lost a program in the night. Write `/home/learner/oom-verdict.txt`, with three lines:

  1. The name of the program that was killed.
  2. The name of the program that asked for the page that set it off.
  3. The word `machine` if the whole machine was short, or `cgroup` if one cgroup hit its limit.
setup: |
  printf '%s\n' '[81204.118204] backupd invoked oom-killer: gfp_mask=0x140cca(GFP_HIGHUSER_MOVABLE|__GFP_COMP), order=0, oom_score_adj=0' '[81204.118401] Mem-Info:' '[81204.118420] active_anon:7812044 inactive_anon:120 isolated_anon:0' '[81204.118602] Tasks state (memory values in pages):' '[81204.118611] [  pid  ]   uid  tgid total_vm      rss name' '[81204.118619] [    812]   105   812  9120444  7741208 postgres' '[81204.118644] [   2204]     0  2204    81204    41208 backupd' '[81204.120955] oom-kill:constraint=CONSTRAINT_NONE,nodemask=(null),cpuset=/,mems_allowed=0,global_oom,task=postgres,pid=812,uid=105' '[81204.121340] Out of memory: Killed process 812 (postgres) total-vm:36481776kB, anon-rss:30964832kB, file-rss:1088kB' > /home/learner/oom.log
  rm -f /home/learner/oom-verdict.txt
hints:
  - 'The first line says who asked. The last says who died.'
  - '`constraint=CONSTRAINT_NONE`, with `global_oom`, is the whole machine.'
checks:
  - name: the answers
    run: |
      cat /home/learner/oom-verdict.txt
    expect: |
      postgres
      backupd
      machine
solution: |
  printf '%s\n' postgres backupd machine > /home/learner/oom-verdict.txt
```
