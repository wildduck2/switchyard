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

A load generator aimed at a disk would slow everything sharing that disk, so this lesson runs in the virtual machine, on an extra disk of its own. A disk is given at boot, so from the node, stop the machine in case an earlier lesson left it running, boot it with the disk, then go inside and put a filesystem on it:

```console runnable
$ vm stop; vm boot --disk data:4G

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

`vmstat`, from the CPU lesson, has two columns for this. **Blocks in** (`bi`) is KiB read per second from disks, and **blocks out** (`bo`) is KiB written. `b` counts tasks blocked on I/O.

The load here is `dd` writing zeros, with `oflag=direct`: **direct I/O**, which skips the page cache, so each write goes to the disk while `dd` waits, rather than into memory to be written out later. On this Ubuntu, `dd` is the rewrite in Rust from uutils, and its `oflag=direct` doesn't work yet. Direct I/O needs the program's memory buffer to start at a multiple of the disk's sector size, and `dd`'s doesn't, so every direct write fails, and it quietly writes that block through the page cache instead. `strace` shows it: a `write` that returns `EINVAL`, then `fcntl` turning `O_DIRECT` off, and the same `write` again. `gnudd` is GNU's `dd`, which Ubuntu keeps installed under that name, and it does direct I/O properly, so this lesson uses it.

Write to the disk for six seconds while watching. `timeout 6` stops `gnudd` when the time is up, and `wait` holds the prompt until it has stopped, so the next test starts on a quiet disk. `Exit 124` is bash passing on `timeout`'s way of saying it stopped the command:

```console runnable
$ timeout 6 gnudd if=/dev/zero of=/mnt/data/f bs=1M oflag=direct status=none &
[1] 1155

$ vmstat 1 4
procs -----------memory---------- ---swap-- -----io---- -system-- -------cpu-------
 r  b   swpd   free   buff  cache   si   so    bi    bo   in   cs us sy id wa st gu
 2  0      0 578712  16376 207164    0    0  2072   593 1709    6 36 52 13  0  0  0
 1  0      0 578712  16376 207200    0    0     0 228352 1683  685  1 40 49 10  0  0
 1  1      0 578712  16376 207200    0    0     0 128000 1299  468  3 41 46 10  0  0
 1  0      0 578712  16376 207200    0    0     0 75776  996  240  1 36 50 13  0  0

$ wait
[1]+  Exit 124                   timeout 6 gnudd if=/dev/zero of=/mnt/data/f bs=1M oflag=direct status=none
```

`bo` shows the writing, between 75 and 230 MB a second; the first line, as always, covers the time since boot. Two more columns show work waiting on a disk: `b`, the tasks blocked on it, and `wa`, time a CPU sat idle while something waited for a disk. `gnudd` waits for every write to finish before it starts the next, so `wa` is about a tenth here, and `b` caught it waiting once. On a real server, the two climbing together is a disk that can't keep up. `sy` is high as well, as reading `/dev/zero` is the kernel filling `gnudd`'s buffer with zeros, slow work for an emulated CPU. `vmstat` also can't say which disk, or how well it's coping. For that there's `iostat`.

## iostat

`iostat -x` is extended statistics, and `iostat -xz` skips disks that did nothing. Give it an interval, and as with `vmstat`, the first report covers the time since boot. `-y` skips it. It starts with a line naming the kernel, which these commands drop:

```console runnable
$ timeout 4 gnudd if=/dev/zero of=/mnt/data/f bs=1M oflag=direct status=none &
[1] 1185

$ iostat -xyz vdb 2 1 | sed 1d

avg-cpu:  %user   %nice %system %iowait  %steal   %idle
           2.10    0.00   38.74   13.21    0.00   45.95

Device            r/s     rkB/s   rrqm/s  %rrqm r_await rareq-sz     w/s     wkB/s   wrqm/s  %wrqm w_await wareq-sz     d/s     dkB/s   drqm/s  %drqm d_await dareq-sz     f/s f_await  aqu-sz  %util
vdb              0.00      0.00     0.00   0.00    0.00     0.00  161.19  82531.34     0.00   0.00    4.44   512.00    0.00      0.00     0.00   0.00    0.00     0.00    0.00    0.00    0.71  36.12

$ wait
[1]+  Exit 124                   timeout 4 gnudd if=/dev/zero of=/mnt/data/f bs=1M oflag=direct status=none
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

Throughput equals IOPS times request size, which is why a disk can be overloaded at a very low kB/s: 200 small random reads per second is all a spinning disk has. Above, it's 161 writes a second of 512 KiB each: `gnudd` writes 1 MiB at a time, and the kernel split each one in two, as requests have size limits that the device sets.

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

`iostat` says which disk. To find which program, use `pidstat -d`. It needs root to see other users' programs, and it reads per-process counters.

Its `iodelay` column, and the `IO` column of `iotop` below, need the kernel's per-task **delay accounting**, which kernels from 5.14 on keep off unless `kernel.task_delayacct` is on. Without it, both read zero, so turn it on first. It costs a little bookkeeping for every task and a clock reading each time one waits, which is why it's off by default, and it's nothing to worry about on a machine like this:

```console runnable
$ sudo sysctl -q kernel.task_delayacct=1

$ timeout 4 gnudd if=/dev/zero of=/mnt/data/f bs=4k oflag=direct status=none &
[1] 1234

$ sudo pidstat -d 2 1 | sed 1d | grep -v Average

22:27:44      UID       PID   kB_rd/s   kB_wr/s kB_ccwr/s iodelay  Command
22:27:46     1000      1239      0.00   5576.36      0.00      69  gnudd

$ wait
[1]+  Exit 124                   timeout 4 gnudd if=/dev/zero of=/mnt/data/f bs=4k oflag=direct status=none
```

| Column | Means |
| --- | --- |
| `kB_rd/s` | Read from disk per second |
| `kB_wr/s` | Written per second |
| `kB_ccwr/s` | Writes it cancelled, usually by deleting a file before it got flushed |
| `iodelay` | How long it was blocked, in clock ticks. **High here means it's suffering** |

A clock tick is a hundredth of a second, so `gnudd` spent 69 of the 200 in those two seconds, about a third of its time, waiting for its writes.

A program can write a lot and not appear to here, since writes usually land in the page cache and reach the disk later, from the kernel's own flusher threads. So `kworker` or `jbd2` may be what you see doing the writing, on the program's behalf. Direct I/O, as above, or a program that keeps calling `fsync`, shows up under its own name.

`iotop` gives the same as a live list. On Ubuntu, there are two: `iotop` is the older Python program, and `iotop-c` is a rewrite in C, faster and kept up to date. Both need root. `-o` shows only programs doing I/O now, `-b` makes it batch mode for pipes, `-n` is how many times, and `-P` groups threads into processes.

Without delay accounting, `iotop-c` warns and leaves its `IO` column at zero, and it's still on from above:

```console runnable
$ timeout 6 gnudd if=/dev/zero of=/mnt/data/f bs=4k oflag=direct status=none &
[1] 1269

$ sudo iotop-c -b -o -P -n 2 -d 2 | tail -n 3 | cut -c 1-90
  1274 be/4 learner       0.00 B/s    5.76 M/s 0.00 % 33.28 % gnudd
   240 be/3 root          0.00 B/s   10.89 K/s 0.00 % 0.00 % <unknown>
   487 be/3 root          0.00 B/s   61.73 K/s 0.00 % 0.00 % auditd

$ wait
[1]+  Exit 124                   timeout 6 gnudd if=/dev/zero of=/mnt/data/f bs=4k oflag=direct status=none
```

`IO`, the second percentage, is how much of its time it spent waiting for I/O: a third, for `gnudd`, as `pidstat` found. The other two lines are the system's own small writes, among them `auditd` writing its log. Run plainly, it's full-screen and refreshes; `q` leaves, `o` shows only the active, and arrow keys change the sort.

`ionice` changes a program's place in the disk queue, in the same way as `nice` for CPU. `ionice -c 3 CMD` runs it only when nothing else wants the disk, and it's good for backups. It relies on a scheduler that honours it, such as BFQ; for a hard limit, use a cgroup's `IOWriteBandwidthMax=`.

## Blocked on I/O

**Processes blocked on I/O** sit in the `D` state, uninterruptible sleep. The kernel is doing something on their behalf that can't safely be stopped halfway. Those are what the first lesson said raise the load average with idle CPUs. A busy disk puts a writer in `D` for an instant at a time, as `vmstat`'s `b` caught `gnudd` once, too short to look at, so make one that stays there. `fsfreeze -f` stops every write to a filesystem until it's thawed, as the backup module uses it for snapshots, and anything that writes to it meanwhile has to wait. First, the kernel's watch for tasks stuck like that waits 120 seconds before it says anything, so shorten it to 10 for this machine:

```console runnable
$ sudo sysctl -q kernel.hung_task_timeout_secs=10

$ sudo fsfreeze -f /mnt/data

$ dd if=/dev/zero of=/mnt/data/g bs=1M count=10 status=none &
[1] 1330

$ sleep 2

$ ps -o state,pid,wchan:22,comm -p $!
S     PID WCHAN                  COMMAND
D    1330 percpu_rwsem_wait      dd
```

`S` is the state, and `wchan` says what kernel function it's waiting in: `percpu_rwsem_wait` is waiting for a lock, the one a frozen filesystem holds against anything that writes. On a real machine, find every one with a filter on the state, `ps -eo state,pid,wchan:22,comm | awk '$1 == "D"'`. Here there's just the one, and `-p $!` picks the `dd` started last.

The awkward part is that `D` can't be killed. Not even `kill -9` works, as the signal waits until the kernel call returns:

```console runnable
$ kill -9 $!

$ ps -o state,pid,wchan:22,comm -p $!
S     PID WCHAN                  COMMAND
D    1330 percpu_rwsem_wait      dd
```

If the call is stuck on a dead NFS server or a failing disk, then the process is stuck too, until the device comes back or the machine restarts. The kernel notices this itself, and once a task has been in `D` for the timeout, it writes a warning to its log. Wait for it, then read it:

```console runnable
$ until sudo dmesg | grep -q 'blocked for more than'; do sleep 1; done

$ sudo dmesg | grep -A 2 'blocked for more than' | cut -c 16-
INFO: task dd:1330 blocked for more than 10 seconds.
      Not tainted 7.0.0-43-generic #43-Ubuntu
"echo 0 > /proc/sys/kernel/hung_task_timeout_secs" disables this message.
```

Thaw the filesystem, and the `dd` gets its signal at last:

```console runnable
$ sudo fsfreeze -u /mnt/data
[1]+  Killed                     dd if=/dev/zero of=/mnt/data/g bs=1M count=10 status=none

$ wait
```

A process being in `D` for an instant is routine: that's what doing a read looks like. It's a problem if the same PIDs stay there, and a sign to look at the storage underneath, not the program: check `journalctl -k` for `I/O error`, `smartctl -a /dev/sda` on real disks, and NFS servers.

## Generating a load with fio

To measure a disk, you need a load you can repeat. `dd` only does sequential work, which isn't what most programs do, so **`fio`** is the standard tool. You describe a job and it reports what happened:

```console runnable
$ fio --name=randread --filename=/mnt/data/fio --size=256M --rw=randread --bs=4k --direct=1 --ioengine=libaio --iodepth=16 --runtime=10 --time_based --output-format=normal | grep -E 'IOPS|lat \([nmu]sec\): min|99.00th' | cut -c 1-88
  read: IOPS=5891, BW=23.0MiB/s (24.1MB/s)(232MiB/10083msec)
    slat (usec): min=20, max=29437, avg=104.22, stdev=191.93
    clat (usec): min=54, max=128362, avg=2583.23, stdev=3451.92
     lat (usec): min=132, max=128560, avg=2687.45, stdev=3479.49
     | 99.00th=[ 13042], 99.50th=[ 19530], 99.90th=[ 35914], 99.95th=[ 79168],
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
depth=1 iops=2535 mean_ms=0.37
depth=4 iops=6013 mean_ms=0.64
depth=16 iops=7454 mean_ms=2.12
depth=64 iops=7986 mean_ms=7.98
```

Going from 1 to 4 more than doubles the IOPS, from 2535 to 6013. From 4 to 64, IOPS grows by only a third, to 7986, while the latency grows more than twelvefold, from 0.64 ms to 7.98 ms. This device is nearly saturated at a depth of about 4, and beyond 16 the extra depth is simply a queue. `--output-format=json` is what makes this easy to script.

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
$ rm -f /mnt/data/f /mnt/data/g /mnt/data/fio

$ sudo umount /mnt/data

$ exit
logout
```

## The commands

| Command | What it does |
| --- | --- |
| `vmstat 1` | `bi`, `bo`, `b` and `wa`, at a glance |
| `iostat -xyz 2` | Per-disk throughput, latency, queue depth |
| `sudo pidstat -d 2` | Each process's I/O |
| `sudo iotop-c -o` | A live list of who is doing I/O |
| `ps -eo state,pid,wchan:22,comm` | Find `D` state, and what each is waiting on |
| `fsfreeze -f DIR`, `fsfreeze -u DIR` | Hold every write to a filesystem, then let them go |
| `sysctl kernel.hung_task_timeout_secs` | How long a task can sit in `D` before the kernel warns |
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
