---
id: cpu
title: "CPU"
summary: "Where CPU time goes: top, vmstat, mpstat and pidstat, what user, system, nice, iowait, softirq and steal time each mean, how to find one busy core among many, and what nice, taskset and uclampset change."
minutes: 35
objectives:
  - Find where CPU time goes with `top`, `vmstat`, `mpstat` and `pidstat`
  - Tell user, system, iowait and steal time apart, and say what each one points at
  - Spot a single busy core that a whole-machine average hides
  - Change what a program may use with `nice`, `taskset` and `uclampset`
sources:
  - title: "top(1)"
    url: https://man7.org/linux/man-pages/man1/top.1.html
  - title: "vmstat(8)"
    url: https://man7.org/linux/man-pages/man8/vmstat.8.html
  - title: "mpstat(1)"
    url: https://man7.org/linux/man-pages/man1/mpstat.1.html
  - title: "pidstat(1)"
    url: https://man7.org/linux/man-pages/man1/pidstat.1.html
  - title: "uclampset(1)"
    url: https://man7.org/linux/man-pages/man1/uclampset.1.html
resources:
  - title: "Linux Performance Analysis in 60,000 Milliseconds"
    url: https://www.brendangregg.com/Articles/Netflix_Linux_Perf_Analysis_60s.pdf
    kind: article
    note: "The ten commands to run in your first minute on a slow machine."
---

## Five kinds of busy

The last lesson said how many tasks want to run. This one says what the CPUs are doing with their time. The kernel keeps a running count, for each CPU, of how much time went to each kind of work, and every tool here reads it from `/proc/stat`. `top` shows the whole list in its third line:

```console runnable
$ top -b -n 1 | sed -n 3p
%Cpu(s):  0.0 us,  0.0 sy,  0.0 ni,100.0 id,  0.0 wa,  0.0 hi,  0.0 si,  0.0 st
```

Those eight labels are the vocabulary of this lesson:

| Label | Time spent | A high number points at |
| --- | --- | --- |
| `us` | **User**: running programs' own code | The program itself: a loop, a heavy sum |
| `sy` | **System**: in the kernel, for a program | Too many system calls, or a lot of small I/O |
| `ni` | **Nice**: user code at a lowered priority | Background work that's been told to yield |
| `id` | **Idle**: nothing to do | Nothing. This is spare capacity |
| `wa` | **Iowait**: idle, with a disk request pending | A slow disk, though see below |
| `hi` | **Hardware interrupts**: answering devices | A very busy network card or disk |
| `si` | **Software interrupts**: the kernel's deferred work | Heavy network traffic |
| `st` | **Steal**: a virtual CPU waiting for the real one | A busy host: the hypervisor gave your time to another guest |

Three of those are often misread.

**`wa` is idle time.** It means "this CPU had nothing to run, and at least one disk request was outstanding". A program can be stuck on a disk while `wa` stays low, if other programs keep the CPU busy, and `wa` can be high while nothing is suffering, if that one program is all the machine does. So it's a hint to look at the disks, which the fourth lesson does, and not a measure of disks being slow.

**`st` only exists in a virtual machine.** You cannot fix it from inside; steady steal above a few percent means the host is oversold, so complain to the provider, or move.

**`sy` high with `us` low** usually means a program making huge numbers of small system calls. You will make one in a moment.

## vmstat

`vmstat` prints one line each interval, and it's the quickest overall view of a machine. Give it a delay and a count. The first line is an average since boot, so read the ones after it:

```console runnable
$ vmstat 1 3
procs -----------memory---------- ---swap-- -----io---- -system-- -------cpu-------
 r  b   swpd   free   buff  cache   si   so    bi    bo   in   cs us sy id wa st gu
 3  0 348596  54012  45656 1064664    5   14 15960  2043 4474   18 12  3 85  1  0  0
 0  0 348596  72608  45656 1064656    0    0     0     0 1062 1765  0  1 99  0  0  0
 1  0 348596  71516  45664 1064648    4    0     8    16 3326 6135  2  1 97  0  0  0
```

| Column | Means |
| --- | --- |
| `r` | Tasks running, or waiting for a CPU. Above the CPU count means queueing |
| `b` | Tasks blocked, in uninterruptible sleep |
| `swpd`, `free`, `buff`, `cache` | Memory, in KiB; the next lesson explains these |
| `si`, `so` | Swapped in and out per second. Nonzero and steady means you're short of memory |
| `bi`, `bo` | **Blocks in** and **blocks out** of disks per second, in KiB |
| `in`, `cs` | Interrupts, and context switches, per second |
| `us`, `sy`, `id`, `wa`, `st`, `gu` | Shares of CPU time. `gu` is time spent running guests |

`r` compared with the CPU count is a better reading of CPU saturation than the load average: it's right now, and it counts only tasks that want a CPU. Add load and watch it:

```console runnable
$ (for i in 1 2 3 4 5 6; do timeout 30 sh -c 'while :; do :; done' & done)

$ vmstat 1 3
procs -----------memory---------- ---swap-- -----io---- -system-- -------cpu-------
 r  b   swpd   free   buff  cache   si   so    bi    bo   in   cs us sy id wa st gu
11  0 348596  72132  45664 1064648    5   14 15960  2043 4474   18 12  3 85  1  0  0
 6  0 348596  64648  45664 1064648    0    0     0     0 3485 3440 51  0 49  0  0  0
 6  0 348596  64648  45664 1064648    0    0     0     0 2926 2344 51  0 49  0  0  0
```

Six loops: `r` sits around 6, which is more than the CPUs, so tasks are waiting. Then look at the last columns. `us` is about 50 and `id` about 50: half the machine is idle, with six programs wanting to run. That looks impossible, and the next section explains it.

## A limit that isn't in the CPU list

`nproc` said 4, and that's how many CPUs this machine shows. But a cgroup can hold a limit on CPU *time*, which no CPU list knows about. Containers use this, and this sandbox is one:

```console runnable
$ cat /sys/fs/cgroup/cpu.max
200000 100000

$ grep -E 'nr_periods|nr_throttled|throttled_usec' /sys/fs/cgroup/cpu.stat
nr_periods 23554
nr_throttled 505
throttled_usec 93940771

$ pkill -u learner -x sh
```

`200000 100000` means that in every period of 100000 microseconds, a tenth of a second, this group may use 200000 microseconds of CPU: two CPUs' worth, spread across as many as it likes. Six busy loops use that up in a fraction of each period. Then every task in the group waits for the next period, on CPUs that are sitting idle. That's **throttling**, and `nr_throttled` counts how many periods it happened in.

So on a container, reading only `top` can mislead you badly: `id` is high, and the program is starved. The signs are `%wait` high for the program, and `nr_throttled` going up. It's what `docker run --cpus=2` and a Kubernetes CPU limit set, and it's why a program that sizes its thread pool from the number of CPUs can do worse in a container. `pkill` stopped the loops, as they'd spoil the next readings.

## Which program

`top` sorts programs by what they use. `-b` is batch mode, for reading it in a script or a pipe, and `-n 1` is one screen. `-u` shows only one user's programs:

```console runnable
$ (timeout 30 sh -c 'while :; do :; done' &)

$ sleep 1

$ top -b -n 1 -u learner | sed -n 7,9p
    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
  45032 learner   20   0    3900   1524   1436 R 100.0   0.1   0:01.40 sh
  12611 learner   20   0    5980   3648   3392 S   0.0   0.2   0:00.03 bash
```

Run plainly, `top` takes over the terminal and refreshes. These keys are worth knowing:

| Key | Does |
| --- | --- |
| `P` | Sort by CPU |
| `M` | Sort by memory |
| `1` | Show every CPU, not one summary line |
| `c` | Show whole command lines |
| `k` | Send a signal to a process |
| `q` | Leave |

`%CPU` is a share of **one** CPU, so a program using three whole cores reads `300`. Pressing `I` switches to dividing by the number of CPUs instead.

`pidstat` does the same job one line at a time, which suits a log or a comparison. It also keeps measuring over the interval, where a single `top` screen often shows little for the first reading. The first line it prints names the kernel and machine, so these commands drop it with `sed 1d`:

```console runnable
$ pidstat -u -C '^sh$' 2 1 | sed 1d

06:09:53      UID       PID    %usr %system  %guest   %wait    %CPU   CPU  Command
06:09:55     1000     45032  100.00    0.00    0.00    0.00  100.00     1  sh

Average:      UID       PID    %usr %system  %guest   %wait    %CPU   CPU  Command
Average:     1000     45032  100.00    0.00    0.00    0.00  100.00     -  sh

$ pkill -u learner -x sh
```

`-C` takes a pattern for the command name, `-p` takes a PID, and with neither it shows everything active. Its `%wait` column is time the process was ready and waiting for a CPU, the per-program version of `r`. The last line stops the loop, since the next reading wants a quiet machine.

## User time and system time

Two programs can both use a whole CPU in quite different ways. The shell loop runs its own code and hardly ever asks the kernel for anything. `dd` with a block size of one byte makes two system calls for every byte:

```console runnable
$ (timeout 30 sh -c 'while :; do :; done' &)

$ (timeout 30 dd if=/dev/zero of=/dev/null bs=1 2>/dev/null &)

$ sleep 1

$ pidstat -u -C '^sh$|^dd$' 2 1 | sed 1d | grep -v Average

06:09:56      UID       PID    %usr %system  %guest   %wait    %CPU   CPU  Command
06:09:58     1000     45095  100.00    0.00    0.00    0.00  100.00     3  sh
06:09:58     1000     45107   35.50   63.50    0.00    0.50   99.00     1  dd

$ pkill -u learner -x sh; pkill -u learner -x dd
```

`%usr` dominates in the loop's row. `dd` shows much more `%system`, though it never touches a disk: `/dev/zero` and `/dev/null` are both inside the kernel. High system time doesn't mean disks. It means crossing into the kernel a lot, and `strace -c` from the earlier debugging lesson counts exactly how often.

## One busy core

Averages hide this one. On a machine with 32 CPUs, a program using one core flat out shows as about 3% in the summary, and everything looks fine. If that program is the bottleneck, it isn't fine. `mpstat -P ALL` shows each CPU separately:

```console runnable
$ (taskset -c 2 timeout 30 sh -c 'while :; do :; done' &)

$ mpstat -P ALL 2 1 | sed 1d | grep -v Average

06:09:59     CPU    %usr   %nice    %sys %iowait    %irq   %soft  %steal  %guest  %gnice   %idle
06:10:01     all   27.72    0.00    1.12    0.12    0.00    0.25    0.00    0.00    0.00   70.79
06:10:01       0    5.47    0.00    1.49    0.50    0.00    0.50    0.00    0.00    0.00   92.04
06:10:01       1    2.50    0.00    2.00    0.00    0.00    0.50    0.00    0.00    0.00   95.00
06:10:01       2  100.00    0.00    0.00    0.00    0.00    0.00    0.00    0.00    0.00    0.00
06:10:01       3    3.00    0.00    1.00    0.00    0.00    0.00    0.00    0.00    0.00   96.00

$ pkill -u learner -x sh
```

The `all` line says about a quarter. CPU 2 says all of it. When one CPU is pegged and the rest are idle, you have a program that can't use more than one, and more CPUs won't help it. Its columns are the same list as before, with `%iowait` as `wa`, and so on.

`mpstat` has one more use: `%irq` and `%soft` on one CPU alone means a network card sending all its interrupts to one core.

`uptime`, `vmstat`, `mpstat -P ALL 1`, `pidstat 1`: those four, in that order, are the first minute on a slow machine.

## Changing what a program gets

A process's **nice** value runs from -20 to 19. Higher means more willing to give way, and only root may lower it. It matters only when CPUs are short, so to see it, put two loops on the same CPU and make one of them nice:

```console runnable
$ (taskset -c 1 timeout 30 sh -c 'while :; do :; done' &)

$ (taskset -c 1 timeout 30 nice -n 10 sh -c 'while :; do :; done' &)

$ sleep 3

$ top -b -n 1 -u learner | sed -n 7,9p | cut -c 1-70
    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+
  45198 learner   20   0    4312   1528   1440 R 100.0   0.1   0:03.15
  45212 learner   30  10    4016   1520   1432 R  10.0   0.1   0:00.33

$ pkill -u learner -x sh
```

Same CPU, and far from the same share: the one with `NI` 10 gets about a tenth as much. Each step of nice is about 25% of a share. On an idle machine, it would use as much as it wanted, so nice doesn't throttle anything. It just goes last.

`taskset`, used above, pins a program to CPUs. Besides demonstrations, it's for keeping noisy work away from a latency-sensitive program. `chrt` gives it a real-time policy, which is from the processes module and is rarely what you want, as a real-time loop can freeze a CPU.

`uclampset` is newer. It says how much performance the scheduler should assume a task needs, as a number from 0 to 1024. On a machine whose CPUs change speed, or a phone's big and little cores, a low maximum tells the scheduler not to raise a background job's clock speed, and a high minimum tells it to keep a task fast:

```console runnable
$ uclampset -p $$
bash (44896) util_clamp: min: 0 max: 0
```

Setting a maximum looks like `uclampset -M 256 CMD`. Whether it does anything depends on the kernel and the hardware, and in this node and the VM, it won't change a CPU's speed. To limit a program's share of CPU time for real, use a cgroup: `systemd-run -p CPUQuota=50% CMD` or `CPUQuota=` in a unit, from the services module.

## The commands

| Command | What it does |
| --- | --- |
| `top` | A live list of programs, heaviest first |
| `top -b -n 1 -u USER` | One screen, in a form you can pipe |
| `vmstat 1 5` | One line a second, five times, across CPU, memory and disk |
| `mpstat -P ALL 1 1` | Each CPU's time, separately |
| `pidstat -u 1 1` | Each program's user and system time |
| `pidstat -u -C PATTERN 1 1` | The same, for matching command names |
| `cat /sys/fs/cgroup/cpu.max` | The group's limit on CPU time, as allowed and period |
| `grep throttled /sys/fs/cgroup/cpu.stat` | How often it hit that limit |
| `nice -n 10 CMD` | Run a program with a lower priority |
| `renice 10 -p PID` | Change a running one's |
| `taskset -c 0,1 CMD` | Keep a program on these CPUs |
| `uclampset -p PID` | Show a program's utilisation limits |
| `uclampset -M 256 CMD` | Run a program with a maximum of 256 of 1024 |

```quiz
id: cpu-steal
question: "A cloud server shows `st` at 30% in `top`. What does it mean?"
options:
  - text: "The hypervisor gave 30% of this virtual CPU's time to something else, so the host is short of CPU and nothing in this guest can fix it"
    correct: true
  - "A program stole memory"
  - "The kernel is using 30% of the CPU"
  - "30% of the time is waiting on a disk"
explain: "Steal only exists in a guest. It's time when this virtual CPU wanted to run and the real one was busy elsewhere."
```

```quiz
id: cpu-wa
question: "What does `wa` measure?"
options:
  - "How long programs wait for a CPU"
  - text: "Time a CPU was idle while at least one disk request was outstanding"
    correct: true
  - "The share of disk capacity in use"
  - "Time spent in the kernel's disk code"
explain: "It's a kind of idle time. A busy CPU hides it, and it doesn't measure how slow the disk is, so read it as a hint to look at `iostat`."
```

```quiz
id: cpu-sys
question: "A program uses a whole CPU, with `%usr` at 10 and `%system` at 90. What should you try first?"
options:
  - "Add more CPUs"
  - text: "See which system calls it's making, with `strace -c -p PID`: it's probably making far too many"
    correct: true
  - "Raise its nice value"
  - "Replace the disk"
explain: "System time means it spends its life crossing into the kernel. `dd bs=1` does this with no disk involved."
```

```quiz
id: cpu-core
question: "`top` says the machine is 94% idle, yet one program is slow. It has 16 CPUs. What should you check?"
options:
  - text: "`mpstat -P ALL 1`: one CPU may be pegged by a program that can only use one, which is about 6% of the total"
    correct: true
  - "The load average, which will explain it"
  - "Nothing: 94% idle means the CPU isn't the problem"
  - "`free`"
explain: "One CPU of 16 is 6.25%, so a single thread at its limit is invisible in the summary."
```

```quiz
id: cpu-r
question: "`vmstat` on a 4-CPU machine shows `r` at 14 for a minute. What does it mean?"
options:
  - "14 tasks are blocked on disk"
  - text: "14 tasks want a CPU, so about 10 are waiting at any moment: the CPUs are saturated"
    correct: true
  - "14% of memory is in use"
  - "14 CPUs are running"
explain: "`r` is running plus runnable. Blocked tasks are in `b`, and `r` above the CPU count means a queue."
```

```quiz
id: cpu-throttle
question: "In a container, a program runs slowly with `%wait` high, while `top` shows the machine 50% idle. `/sys/fs/cgroup/cpu.max` says `100000 100000`. What's going on?"
options:
  - "The disks are slow"
  - text: "The group may use one CPU's worth of time per period, and when it uses that up, its tasks wait while other CPUs sit idle. `nr_throttled` in `cpu.stat` confirms it"
    correct: true
  - "`top` can't see the CPUs"
  - "The program has a nice value set"
explain: "A CPU quota limits time and isn't visible in a CPU list. That's throttling, and it's why `nproc` can mislead in a container."
```

```quiz
id: cpu-nice
question: "A program started with `nice -n 19` is the only thing running on an idle machine. How much CPU does it get?"
options:
  - "About 5%"
  - "Almost none"
  - text: "As much as it wants: nice only matters when something else also wants that CPU"
    correct: true
  - "It waits for the load to fall"
explain: "Nice sets the program's share against others. A cgroup quota is what limits it on an idle machine."
```

```mistakes
- **Trusting `nproc` in a container.** A CPU quota isn't in the list. Read `cpu.max`, and check `nr_throttled`.
- **Reading the first line of `vmstat`.** It's an average since boot. The lines after it are what is happening.
- **Taking `%CPU` over 100 as a bug.** It's a share of one CPU, so a program on three cores reads 300.
- **Reading high `wa` as "the disk is slow", or low `wa` as "the disk is fine".** Busy CPUs hide it. `iostat` is the reading.
- **Stopping at the summary line.** One pegged core is invisible on a large machine, so run `mpstat -P ALL`.
- **Expecting `nice` to limit a program.** On an idle machine it uses everything. A cgroup quota limits it.
- **Blaming the application for steal time.** Nothing in the guest causes it, and nothing in it fixes it.
- **Using `top` in a script without `-b`.** It wants a terminal, and it prints control characters.
```

## Practice

The first task finds a program eating CPU and stops it. The second reads a saved `vmstat` log and says what each stretch of time was short of.

```task
id: cpu-hog
title: Find what is eating the CPU
goal: |
  Something started in your account is using a whole CPU. Find it. Write the name of the program to `/home/learner/hog.txt`, then stop it.
setup: |
  pkill -u learner -x report-gen
  mkdir -p /home/learner/bin
  printf '%s\n' '#!/bin/sh' 'i=0' 'while [ "$i" -lt 2000000000 ]; do i=$((i+1)); done' > /home/learner/bin/report-gen
  chmod +x /home/learner/bin/report-gen
  rm -f /home/learner/hog.txt
  setsid -f /home/learner/bin/report-gen < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do pgrep -u learner -x report-gen > /dev/null && break; sleep 0.1; done
hints:
  - '`top -b -n 1 -u learner | sed -n 7,10p` gives the heaviest of your programs.'
  - '`pidstat -u 1 1 | sed 1d` does too.'
  - '`pkill -x NAME` stops it by its exact name.'
checks:
  - name: you named it
    run: |
      cat /home/learner/hog.txt
    expect: |
      report-gen
  - name: it has stopped
    run: |
      pgrep -u learner -xc report-gen
    expect: |
      0
solution: |
  top -b -n 1 -u learner | sed -n 7,10p
  echo report-gen > /home/learner/hog.txt
  pkill -u learner -x report-gen
```

```task
id: cpu-log
title: Read a saved vmstat log
goal: |
  `/home/learner/vmstat.log` was saved with `vmstat 60` from an 8-CPU machine during a bad afternoon, and has five lines of readings under its headers, each from a different kind of trouble, or none. Write `/home/learner/vmstat-verdict.txt`, with five lines, one word for each reading, in order. Each word is one of:

  - `cpu`: tasks are queueing for CPUs running programs' own code
  - `syscalls`: the CPUs are mostly in the kernel, with no swap or disk wait
  - `swap`: the machine is short of memory and swapping
  - `disk`: tasks are blocked and CPUs are in iowait, with no swap
  - `steal`: CPU time is being taken by the host
  - `fine`: none of these
setup: |
  printf '%s\n' 'procs -----------memory---------- ---swap-- -----io---- -system-- -------cpu-------' ' r  b   swpd   free   buff  cache   si   so    bi    bo   in   cs us sy id wa st gu' ' 1  0      0 6120344 201840 9120412    0    0     8    44  820 1400  4  1 95  0  0  0' '19  0      0 5980120 201840 9120900    0    0    10    52 9120 8400 96  3  1  0  0  0' ' 2 14      0 5810440 201840 9344200    0    0 48120 90244 6120 7100  3  4 38 55  0  0' ' 3  6 912040  61204   1024 120440 8400 9100  8450  9120 4120 6100  8 12 40 40  0  0' ' 7  0      0 5620112 201840 9345108    0    0    12    60 7400 9200 21  6 28  0 45  0' > /home/learner/vmstat.log
  rm -f /home/learner/vmstat-verdict.txt
hints:
  - 'Compare `r` with 8, and look at `b`.'
  - '`si` and `so` being well above zero is what separates `swap` from `disk`.'
  - 'The last column but one is `st`.'
checks:
  - name: the answers
    run: |
      cat /home/learner/vmstat-verdict.txt
    expect: |
      fine
      cpu
      disk
      swap
      steal
solution: |
  printf '%s\n' fine cpu disk swap steal > /home/learner/vmstat-verdict.txt
```

```task
id: cpu-nice-it
title: Run a background job at a low priority
goal: |
  `/home/learner/bin/nightly` is a batch job that uses a lot of CPU. Start it in the background so that it runs with a nice value of 15, and leave it running.
setup: |
  pkill -u learner -x nightly
  mkdir -p /home/learner/bin
  printf '%s\n' '#!/bin/sh' 'i=0' 'while [ "$i" -lt 2000000000 ]; do i=$((i+1)); done' > /home/learner/bin/nightly
  chmod +x /home/learner/bin/nightly
hints:
  - '`nice -n 15 CMD` runs a program at nice 15.'
  - '`setsid -f` starts it detached from your terminal, and `&` works too.'
  - '`ps -o ni,comm -C nightly` shows what it got.'
checks:
  - name: it is running at nice 15
    run: |
      ps -u learner -o ni=,comm= | awk '$2 == "nightly" { print $1 }'
    expect: |
      15
solution: |
  nice -n 15 setsid -f /home/learner/bin/nightly < /dev/null > /dev/null 2>&1
```
