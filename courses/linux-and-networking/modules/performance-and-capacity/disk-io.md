---
id: disk-io
title: "Disk I/O"
summary: "Measuring disks: throughput, latency and queue depth with iostat, finding the process with pidstat -d and iotop, spotting processes blocked on I/O in the D state, reading blocks in and blocks out in vmstat, and generating a controlled load with fio."
minutes: 40
objectives:
  - Measure throughput, latency and queue depth with `iostat`
  - Find the process doing the I/O with `pidstat -d` and `iotop`
  - Spot processes blocked on I/O, and say what the D state means
  - Read blocks in and blocks out in `vmstat`
  - Generate a repeatable load with `fio`, and read its results
sources:
  - title: "iostat(1)"
    url: https://man7.org/linux/man-pages/man1/iostat.1.html
  - title: "pidstat(1)"
    url: https://man7.org/linux/man-pages/man1/pidstat.1.html
  - title: "iotop(8)"
    url: https://man7.org/linux/man-pages/man8/iotop.8.html
  - title: "fio documentation"
    url: https://fio.readthedocs.io/en/latest/fio_doc.html
resources:
  - title: "Block layer statistics"
    url: https://docs.kernel.org/block/stat.html
    kind: docs
    note: "The counters behind iostat, as the kernel exports them in /sys/block/DEV/stat."
---

## This lesson's machine

A load generator aimed at a disk would slow everything sharing that disk, so this lesson runs in the virtual machine, on an extra disk of its own. From the node, make the disk, then go inside and put a filesystem on it:

```console runnable
$ vm boot --disk data:4G

$ vm

$ lsblk -o NAME,SIZE,TYPE /dev/vdb
NAME SIZE TYPE
vdb    4G disk

$ sudo mkfs.ext4 -q /dev/vdb

$ sudo mkdir -p /mnt/data

$ sudo mount /dev/vdb /mnt/data

$ sudo chown learner /mnt/data
```

Partitions, filesystems and mounting have their own module next, and for now you only need somewhere to write.

This VM's disks are plain files on the node with no real hardware behind them, so the numbers here are nothing like a real SSD's or spinning disk's. Read the shape of them, not their size.

## The first look: vmstat

`vmstat`, from the CPU lesson, has two columns for this. **Blocks in** (`bi`) is KiB read per second from disks, and **blocks out** (`bo`) is KiB written. `b` counts tasks blocked on I/O. Write 500 MiB and flush it while watching:

```console runnable
$ (dd if=/dev/zero of=/mnt/data/f bs=1M count=500 conv=fsync status=none &)

$ vmstat 1 4
procs -----------memory---------- ---swap-- -----io---- -system-- -------cpu-------
 r  b   swpd   free   buff  cache   si   so    bi    bo   in   cs us sy id wa st gu
 1  1      0 1402108   8344 301220    0    0    41   110  130  210  2  3 94  1  0  0
 1  1      0 1148220   8344 548120    0    0     0 102400  820  640  1 38 41 20  0  0
 1  1      0  998104   8348 696200    0    0     0 148224 1040  710  1 40 30 29  0  0
 0  0      0  880140   8348 812030    0    0     4 104012  902  602  0 12 76 12  0  0
```

`bo` shows the writing, and `b` and `wa` show waiting. But `vmstat` can't say which disk, or how well it's coping. For that there's `iostat`.

## iostat

`iostat -x` is extended statistics, and `iostat -xz` skips disks that did nothing. Give it an interval, and as with `vmstat`, the first report covers the time since boot. `-y` skips it. It starts with a line naming the kernel, which these commands drop:

```console runnable
$ (dd if=/dev/zero of=/mnt/data/f bs=1M count=800 oflag=direct status=none &)

$ iostat -xyz vdb 2 1 | sed 1d
avg-cpu:  %user   %nice %system %iowait  %steal   %idle
           0.75    0.00   31.62   22.11    0.00   45.52

Device            r/s     rkB/s   rrqm/s  %rrqm r_await rareq-sz     w/s     wkB/s   wrqm/s  %wrqm w_await wareq-sz     d/s     dkB/s   drqm/s  %drqm d_await dareq-sz     f/s f_await  aqu-sz  %util
vdb              0.00      0.00     0.00   0.00    0.00     0.00  202.50  207360.00     0.00   0.00    4.61  1024.00    0.00      0.00     0.00   0.00    0.00     0.00    0.00    0.00    0.93  88.40
```

That's wide, and only a few columns matter:

| Column | Means | Read it as |
| --- | --- | --- |
| `r/s`, `w/s` | Reads and writes finished per second | **IOPS** |
| `rkB/s`, `wkB/s` | KiB moved per second | **Throughput** |
| `rareq-sz`, `wareq-sz` | Average size of a request, in KiB | Small means random small I/O |
| `r_await`, `w_await` | Average time a request took, in ms, **queueing included** | **Latency** |
| `aqu-sz` | Average number of requests in flight | **Queue depth** |
| `%util` | Share of time the device had at least one request | Busy, on simple disks |
| `rrqm/s`, `wrqm/s` | Requests merged with neighbours | Sequential work merges well |

Throughput equals IOPS times request size, which is why a disk can be overloaded at a very low kB/s: 200 small random reads per second is all a spinning disk has.

How to read the result:

| You see | It means |
| --- | --- |
| `await` low, `aqu-sz` small | Fine, whatever the `%util` |
| `await` high, `aqu-sz` high | Saturated: requests are queueing |
| `await` high, `aqu-sz` small | Each request is slow. The device may be failing, or the network to it may be slow |
| `%util` near 100, `await` low | Probably fine: this is a device that can do many things at once |

`%util` is the most misread number here. It means "was at least one request outstanding", which on a single spinning disk does mean full. On an SSD or a RAID array that handle dozens at once, 100% may be nowhere near the limit. Trust `await` and `aqu-sz` over `%util`.

What counts as slow depends on the device. As a rough guide:

| Device | Normal `await` |
| --- | --- |
| NVMe SSD | Well under 1 ms |
| SATA SSD | About 1 ms |
| Spinning disk | 5–15 ms |
| Network volume | Several ms, and variable |

## Which process

`iostat` says which disk. To find which program, use `pidstat -d`. It needs root to see other users' programs, and it reads per-process counters:

```console runnable
$ (dd if=/dev/zero of=/mnt/data/f bs=4k count=200000 oflag=direct status=none &)

$ sudo pidstat -d 2 1 | sed 1d | grep -v Average
10:42:18      UID       PID   kB_rd/s   kB_wr/s kB_ccwr/s iodelay  Command
10:42:20     1000      1644      0.00  12288.00      0.00     181  dd
```

| Column | Means |
| --- | --- |
| `kB_rd/s` | Read from disk per second |
| `kB_wr/s` | Written per second |
| `kB_ccwr/s` | Writes it cancelled, usually by deleting a file before it got flushed |
| `iodelay` | How long it was blocked, in clock ticks. **High here means it's suffering** |

A program can write a lot and not appear to here, since writes usually land in the page cache and reach the disk later, from the kernel's own flusher threads. So `kworker` or `jbd2` may be what you see doing the writing, on the program's behalf. Direct I/O, as above, or a program that keeps calling `fsync`, shows up under its own name.

`iotop` gives the same as a live list. On Ubuntu, there are two: `iotop` is the older Python program, and `iotop-c` is a rewrite in C, faster and kept up to date. Both need root. `-o` shows only programs doing I/O now, `-b` makes it batch mode for pipes, `-n` is how many times, and `-P` groups threads into processes:

```console runnable
$ (dd if=/dev/zero of=/mnt/data/f bs=4k count=200000 oflag=direct status=none &)

$ sudo iotop-c -b -o -P -n 2 -d 2 | tail -n 3 | cut -c 1-90
Total DISK READ:         0.00 B/s | Total DISK WRITE:        12.04 M/s
Current DISK READ:       0.00 B/s | Current DISK WRITE:      12.20 M/s
   1702 be/4 learner     0.00 B/s   12.04 M/s  0.00 %  84.11 % dd if=/dev/zero of=/mnt/data/f bs=4k count=200000 oflag=direct
```

`IO>`, the second percentage, is how much of its time it spent waiting for I/O. Run plainly, it's full-screen and refreshes; `q` leaves, `o` shows only the active, and arrow keys change the sort.

Kernel 5.14 and later hide the counters that `iotop` needs unless `kernel.task_delayacct` is on. It warns about this and shows `unavailable` in that column, and `sudo sysctl kernel.task_delayacct=1` turns them on.

`ionice` changes a program's place in the disk queue, in the same way as `nice` for CPU. `ionice -c 3 CMD` runs it only when nothing else wants the disk, and it's good for backups. It relies on a scheduler that honours it, such as BFQ; for a hard limit, use a cgroup's `IOWriteBandwidthMax=`.

## Blocked on I/O

**Processes blocked on I/O** sit in the `D` state, uninterruptible sleep. The kernel is doing something on their behalf that can't safely be stopped halfway. Those are what the first lesson said raise the load average with idle CPUs. Find them with a filter on the state, and `wchan` says what kernel function each is waiting in:

```console runnable
$ (dd if=/dev/zero of=/mnt/data/f bs=1M count=800 conv=fsync status=none &)

$ sleep 3

$ ps -eo state,pid,wchan:22,comm | awk '$1 == "D"'
D    1788 balance_dirty_pages    dd
D     204 rq_qos_wait            jbd2/vdb-8
```

A process being in `D` for an instant is routine: that's what doing a read looks like. It's a problem if the same PIDs stay there.

The awkward part is that `D` can't be killed. Not even `kill -9` works, as the signal waits until the kernel call returns. If the call is stuck on a dead NFS server or a failing disk, then the process is stuck too, until the device comes back or the machine restarts. The kernel notices this itself, and after 120 seconds it writes a warning:

```console
INFO: task dd:1788 blocked for more than 120 seconds.
      Not tainted 7.0.0-38-generic #38-Ubuntu
"echo 0 > /proc/sys/kernel/hung_task_timeout_secs" disables this message.
```

That's a sign to look at the storage underneath, not the program: check `journalctl -k` for `I/O error`, `smartctl -a /dev/sda` on real disks, and NFS servers.

## Generating a load with fio

To measure a disk, you need a load you can repeat. `dd` only does sequential work, which isn't what most programs do, so **`fio`** is the standard tool. You describe a job and it reports what happened:

```console runnable
$ fio --name=randread --filename=/mnt/data/fio --size=256M --rw=randread --bs=4k --direct=1 --ioengine=libaio --iodepth=16 --runtime=10 --time_based --output-format=normal | grep -E 'IOPS|clat \(|lat \(|99.00th|util=' | cut -c 1-88
  read: IOPS=3241, BW=12.7MiB/s (13.3MB/s)(127MiB/10002msec)
    slat (usec): min=4, max=1209, avg=31.20, stdev=21.04
    clat (usec): min=102, max=18120, avg=4890.11, stdev=2104.77
     lat (usec): min=112, max=18140, avg=4921.40, stdev=2105.30
     | 99.00th=[10814], 99.50th=[12125], 99.90th=[15008], 99.95th=[16188],
  vdb: ios=32290/4, merge=0/1, ticks=156120/20, in_queue=156140, util=98.91%
```

| Option | Means |
| --- | --- |
| `--rw=` | `read`, `write`, `randread`, `randwrite`, `randrw` |
| `--bs=` | Block size. 4k for a database, 1M for sequential streams |
| `--iodepth=` | How many requests in flight at once |
| `--direct=1` | Skip the page cache, so this tests the disk and not memory |
| `--ioengine=libaio` | Use asynchronous I/O, needed for `iodepth` above 1 |
| `--runtime=`, `--time_based` | Run for this long, however much gets done |
| `--numjobs=` | How many workers |

| Result | Means |
| --- | --- |
| `IOPS`, `BW` | The two things people quote |
| `clat` | Completion latency: from the device getting a request to it finishing |
| `lat` | Total latency, as a program sees it |
| The percentiles | How bad the worst requests were |

Read the 99th percentile as well as the average. A database doing a thousand reads per query cares about the worst ones.

Queue depth is the interesting thing to vary. Doubling it gets more IOPS until the device runs out of what it can do in parallel; after that, it only adds latency. That's saturation, seen directly:

```console runnable
$ for d in 1 4 16 64; do fio --name=t --filename=/mnt/data/fio --size=256M --rw=randread --bs=4k --direct=1 --ioengine=libaio --iodepth=$d --runtime=5 --time_based --output-format=json | jq -r --arg d "$d" '"depth=\($d) iops=\(.jobs[0].read.iops|floor) mean_ms=\(.jobs[0].read.lat_ns.mean/1000000*100|floor/100)"'; done
depth=1 iops=1180 mean_ms=0.84
depth=4 iops=2960 mean_ms=1.35
depth=16 iops=3310 mean_ms=4.83
depth=64 iops=3340 mean_ms=19.15
```

From 16 to 64, IOPS is nearly flat while latency almost quadruples. The device is saturated at a depth of about 16, and everything beyond that is simply a queue. `--output-format=json` is what makes this easy to script.

A job file does the same for something you'll want to run again, and you can run it with `fio FILE`:

```console
[global]
filename=/mnt/data/fio
size=256M
direct=1
ioengine=libaio
runtime=30
time_based

[oltp]
rw=randrw
rwmixread=70
bs=8k
iodepth=32
numjobs=2
group_reporting
```

Never aim `fio` with a write mode at a device or file you care about, as `--filename=/dev/sda` overwrites it.

When you've finished:

```console runnable
$ rm /mnt/data/f /mnt/data/fio

$ sudo umount /mnt/data

$ exit
```

## The commands

| Command | What it does |
| --- | --- |
| `vmstat 1` | `bi`, `bo`, `b` and `wa`, at a glance |
| `iostat -xyz 2` | Per-disk throughput, latency, queue depth |
| `sudo pidstat -d 2` | Each process's I/O |
| `sudo iotop-c -o` | A live list of who is doing I/O |
| `ps -eo state,pid,wchan:22,comm` | Find `D` state, and what each is waiting on |
| `ionice -c 3 CMD` | Run a program when nothing else wants the disk |
| `fio --name=... --rw=randread --bs=4k --iodepth=16 --direct=1 ...` | A repeatable load |

```quiz
id: io-util
question: "`iostat -x` on an NVMe SSD shows `%util` at 100, `r_await` at 0.2, and `aqu-sz` at 1.3. Is it saturated?"
options:
  - "Yes: 100% is the limit"
  - text: "Probably not: requests finish quickly and hardly queue. `%util` only says something was outstanding, and SSDs do many at once"
    correct: true
  - "Yes, since `aqu-sz` is above 1"
  - "It can't be told"
explain: "Trust `await` and `aqu-sz`. `%util` is useful on a single spinning disk, and little else."
```

```quiz
id: io-slow
question: "Which reading shows a device that is failing or very slow, rather than just overloaded?"
options:
  - "`await` low, `aqu-sz` low"
  - "`await` high, `aqu-sz` high"
  - text: "`await` high, `aqu-sz` near 1: every request is slow, with nothing queued"
    correct: true
  - "`wkB/s` high"
explain: "With no queue, the time is all in the device. Look for `I/O error` in the kernel's log."
```

```quiz
id: io-d
question: "A process is in `D` state, and `kill -9` does nothing. Why?"
options:
  - "It's running as root"
  - text: "It's in uninterruptible sleep, inside a kernel call that has to return first, so the signal waits"
    correct: true
  - "It has blocked `SIGKILL`"
  - "It's a zombie"
explain: "Nothing can catch `SIGKILL`, but it can't be delivered until the call ends. A dead NFS server or a failing disk can make that never."
```

```quiz
id: io-bo
question: "In `vmstat`, what do `bi` and `bo` count?"
options:
  - "Bytes in and out of the network"
  - text: "Blocks in from disk and blocks out to disk per second, in KiB"
    correct: true
  - "Blocked tasks"
  - "Swap activity"
explain: "`b` is blocked tasks, and `si` and `so` are swap."
```

```quiz
id: io-direct
question: "Why does `fio` take `--direct=1`?"
options:
  - "It writes straight to a raw device"
  - text: "It bypasses the page cache, so the result measures the disk and not memory"
    correct: true
  - "It removes the file system"
  - "It runs as root"
explain: "Without it, reads may come from memory and writes end up in memory, and you measure RAM."
```

```quiz
id: io-writer
question: "A program writes heavily, yet `iotop` shows `kworker` and `jbd2` as the ones writing. Why?"
options:
  - "`iotop` has mislabelled them"
  - text: "Its writes landed in the page cache, and the kernel's threads flush them later, on its behalf"
    correct: true
  - "The program is inside a VM"
  - "The disk is failing"
explain: "A write usually returns once it's in memory. Direct I/O or `fsync` makes the program itself wait, and show up."
```

```mistakes
- **Reading `%util` as "how full the disk's capacity for work is".** It only means "something was outstanding". Trust `await` and `aqu-sz`.
- **Reading the first `iostat` report.** It covers the time since boot. Use `-y`, or ignore it.
- **Measuring without `--direct=1`.** You may be measuring memory.
- **Testing with `dd` and quoting it as the disk's speed.** Sequential large writes say little about small random reads.
- **Quoting averages only.** The 99th percentile is what a busy application feels.
- **Pointing `fio` writes at a device with data on it.** It overwrites it.
- **Trying to kill a `D` process.** Look for what it's waiting on instead: `wchan`, then the kernel's log.
```

## Practice

Measure a disk, then diagnose one from readings you've been given.

```task
id: io-fio
title: Measure a disk with a job file
goal: |
  In the virtual machine, the extra disk `/dev/vdb` is mounted at `/mnt/data` and belongs to `learner`.

  Write a `fio` job file, `/home/learner/oltp.fio`, in the virtual machine, with one job named `oltp`, that does random reads and writes, 70% reads, in 8 KiB blocks, at a queue depth of 8, with direct I/O, using `/mnt/data/fio` of 128M, for 5 seconds. Use `libaio`.

  Then run it, saving JSON results to `/home/learner/oltp.json`, in the virtual machine.
setup: |
  vm stop
  vm boot --disk data:1G
  vm run 'mkfs.ext4 -q /dev/vdb && mkdir -p /mnt/data && mount /dev/vdb /mnt/data && chown learner /mnt/data'
hints:
  - 'The options are the same as the command line ones, without `--`.'
  - '`rw=randrw`, `rwmixread=70`, `bs=8k`, `iodepth=8`, `direct=1`, `runtime=5`, `time_based`.'
  - '`fio --output-format=json --output=/home/learner/oltp.json /home/learner/oltp.fio`.'
checks:
  - name: the job file describes that job
    run: |
      vm run 'grep -cE "^(rw=randrw|rwmixread=70|bs=8k|iodepth=8|direct=1|ioengine=libaio)$" /home/learner/oltp.fio'
    expect: |
      6
    timeout: 300
  - name: it ran with those settings
    run: |
      vm run 'jq -r ".jobs[0].jobname, .jobs[0][\"job options\"].iodepth // .\"global options\".iodepth" /home/learner/oltp.json'
    expect: |
      oltp
      8
  - name: it read and wrote
    run: |
      vm run 'jq -r "(.jobs[0].read.total_ios > 0), (.jobs[0].write.total_ios > 0)" /home/learner/oltp.json'
    expect: |
      true
      true
solution: |
  vm run 'printf "%s\n" "[oltp]" "filename=/mnt/data/fio" "size=128M" "rw=randrw" "rwmixread=70" "bs=8k" "iodepth=8" "direct=1" "ioengine=libaio" "runtime=5" "time_based" > /home/learner/oltp.fio'
  vm run 'fio --output-format=json --output=/home/learner/oltp.json /home/learner/oltp.fio'
```

```task
id: io-read
title: Read a saved iostat
goal: |
  `/home/learner/iostat.txt` is a saved `iostat -x`, from a database server with four disks. For each one, say what's going on. Write `/home/learner/iostat-verdict.txt`, with four lines, one per disk in the order the file has them, using these words:

  - `idle`: hardly any work
  - `fine`: busy, and coping
  - `saturated`: requests are queueing
  - `failing`: requests are slow with nothing queued
setup: |
  printf '%s\n' 'Device     r/s     w/s   rkB/s    wkB/s  r_await  w_await  aqu-sz  %util' 'sda        1.2     2.1     9.2     30.4     0.84     0.91    0.00    0.20' 'sdb     8120.0  4110.0 64960.0  32880.0     0.21     0.18    1.90  100.00' 'sdc      310.0   190.0 24800.0  15200.0    91.40   140.20   55.10   99.90' 'sdd        6.0     1.0    48.0      8.0   610.00   820.00    1.10   64.00' > /home/learner/iostat.txt
  rm -f /home/learner/iostat-verdict.txt
hints:
  - 'Look at `await` and `aqu-sz` first.'
  - '`sdb` is at 100% `%util`, so look at how fast its requests finish.'
  - 'A queue of about 1 with a very long wait isn''t queueing.'
checks:
  - name: the answers
    run: |
      cat /home/learner/iostat-verdict.txt
    expect: |
      idle
      fine
      saturated
      failing
solution: |
  printf '%s\n' idle fine saturated failing > /home/learner/iostat-verdict.txt
```
