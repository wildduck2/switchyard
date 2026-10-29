---
id: priorities
title: Priorities
summary: "Decide who waits. See what the nice value buys when processes share a processor, start commands nicer with nice and change running ones with renice and top, run idle, batch and real-time work with chrt, read NI, PR, PRI and CLS, give a command a disk class with ionice, and keep one on chosen processors with taskset."
minutes: 50
objectives:
  - Say what the nice value is, from -20 to 19, what one step of it buys when processes wait for the same processor, and why it does nothing when there is a processor free
  - Start a command at a nice value with `nice`, change a running process's with `renice` and `top`, and say why a user may raise a nice value but not lower it
  - Run a command under another scheduling policy with `chrt`, idle and batch as a user, real-time as root, and say what keeps a real-time loop from taking a processor for good
  - Read a process's policy and priority in the `CLS`, `RTPRIO`, `NI`, `PR` and `PRI` columns of `ps` and `top`
  - Give a command an I/O class with `ionice`, say when the disk's scheduler uses it, and keep a command on chosen processors with `taskset`
sources:
  - title: "nice(1)"
    url: https://man7.org/linux/man-pages/man1/nice.1.html
  - title: "renice(1)"
    url: https://man7.org/linux/man-pages/man1/renice.1.html
  - title: "sched(7)"
    url: https://man7.org/linux/man-pages/man7/sched.7.html
  - title: "getrlimit(2): RLIMIT_NICE and RLIMIT_RTPRIO"
    url: https://man7.org/linux/man-pages/man2/getrlimit.2.html
  - title: "chrt(1)"
    url: https://man7.org/linux/man-pages/man1/chrt.1.html
  - title: "proc_pid_stat(5): the priority and nice fields"
    url: https://man7.org/linux/man-pages/man5/proc_pid_stat.5.html
  - title: "ionice(1)"
    url: https://man7.org/linux/man-pages/man1/ionice.1.html
  - title: "Linux kernel: Block io priorities"
    url: https://docs.kernel.org/block/ioprio.html
  - title: "Linux kernel source: block/mq-deadline.c"
    url: https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/block/mq-deadline.c
  - title: "taskset(1)"
    url: https://man7.org/linux/man-pages/man1/taskset.1.html
  - title: "skill(1) and snice"
    url: https://man7.org/linux/man-pages/man1/skill.1.html
resources:
  - title: "Linux kernel: EEVDF Scheduler"
    url: https://docs.kernel.org/scheduler/sched-eevdf.html
    kind: docs
    note: "The scheduler that shares processors between normal processes since Linux 6.6, how it weighs them, and the time slices `chrt -T` asks for."
  - title: "Linux kernel: Real-Time group scheduling"
    url: https://docs.kernel.org/scheduler/sched-rt-group.html
    kind: docs
    note: "Why real-time processes get 950 ms of each second and no more, and what `sched_rt_period_us` and `sched_rt_runtime_us` change."
---

## Something to run

This lesson makes processes compete, in the node, from a folder of its own:

```console runnable
$ mkdir -p ~/lab/processes/priorities; cd ~/lab/processes/priorities
$ nproc
4
```

**`nproc`** counts the processors this shell may use. The node has 4. What follows needs something that wants a processor all the time, a **CPU-bound** process. `spin.sh` is one: `while :; do :; done` runs `:`, the command that does nothing, forever, and never sleeps or waits.

```console runnable
$ printf '%s\n' '#!/bin/sh' 'while :; do :; done' > spin.sh; chmod +x spin.sh
```

Every `spin.sh` this lesson starts, it ends in the same block.

## Sharing a processor

A processor runs one thread at a time. When more threads are ready to run than there are processors, the kernel's **scheduler** chooses which runs, and the rest wait their turn. A normal process runs under the policy **`SCHED_OTHER`**, and the scheduler shares the processors between those by weight: the fair scheduler, EEVDF since Linux 6.6, and CFS before it. The weight comes from the process's **nice value**, from **-20**, the most favoured, to **19**, the least. A new process takes its parent's, and yours is 0.

Start two spinners, one at nice 19, and look at them four seconds later:

```console runnable
$ ./spin.sh & nice -n 19 ./spin.sh &
[1] 5696
[2] 5697
$ sleep 4; ps -o pid,ni,psr,pcpu,comm -p $(jobs -p | paste -sd,)
    PID  NI PSR %CPU COMMAND
   5696   0   1 99.2 spin.sh
   5697  19   2 97.1 spin.sh
$ kill %1 %2
[1]-  Terminated                 ./spin.sh
[2]+  Terminated                 nice -n 19 ./spin.sh
```

`jobs -p | paste -sd,` joins the jobs' PIDs with commas, which is what `ps -p` takes.

- **`NI`** is the nice value.
- **`PSR`** is the processor it last ran on.
- **`%CPU`** is its processor time divided by the time since it started.

Both got a whole processor, nice 19 or not. Each ran on a processor of its own, 0 and 1, and the other two had nothing to do. The nice value only decides who waits, and when a processor is free, nobody waits. Now keep both on processor 1. **`taskset -c 1`** does that, and *Processors of its own* below shows it:

```console runnable
$ taskset -c 1 ./spin.sh & taskset -c 1 nice -n 5 ./spin.sh &
[1] 5739
[2] 5740
$ sleep 6; ps -o pid,ni,psr,pcpu,time,comm -p $(jobs -p | paste -sd,)
    PID  NI PSR %CPU     TIME COMMAND
   5739   0   1 75.2 00:00:04 spin.sh
   5740   5   1 24.6 00:00:01 spin.sh
$ kill %1 %2
[1]-  Terminated                 taskset -c 1 ./spin.sh
[2]+  Terminated                 taskset -c 1 nice -n 5 ./spin.sh
$ taskset -c 1 ./spin.sh & taskset -c 1 nice -n 19 ./spin.sh &
[1] 5785
[2] 5786
$ sleep 6; ps -o pid,ni,psr,pcpu,time,comm -p $(jobs -p | paste -sd,)
    PID  NI PSR %CPU     TIME COMMAND
   5785   0   1 98.3 00:00:06 spin.sh
   5786  19   1  1.2 00:00:00 spin.sh
$ kill %1 %2
[1]-  Terminated                 taskset -c 1 ./spin.sh
[2]+  Terminated                 taskset -c 1 nice -n 19 ./spin.sh
```

**`TIME`** is the processor time each has used. Sharing one processor, nice 5 got a quarter of it, and nice 19 a seventieth. sched(7) puts it this way: each step of nice value between two processes is a factor of **1.25** in how much the scheduler favours one over the other. Five steps are 1.25⁵, about 3, so 75 to 25. In the kernel's table, nice 0 weighs 1024, nice 5 weighs 335 and nice 19 weighs 15.

## Nice is weighed within a group

The scheduler weighs a process against the others in its **task group**, not against every process on the machine. sched(7) names two kinds:

- **A CPU cgroup.** Every process in one cgroup with the CPU controller is one group. [[systemd]] puts each service in a cgroup of its own.
- **An autogroup.** With `/proc/sys/kernel/sched_autogroup_enabled` at 1, each session started with `setsid`, a terminal window or an ssh login, is one group, for the processes in the root cgroup. The groups get equal shares first, and the nice value divides a group's share between its own processes.

So on a desktop with autogrouping, a nice 19 job in one terminal and a nice 0 job in another get half a processor each. In the node, the second spinner runs in a session of its own, `setsid -f`:

```console runnable
$ cat /proc/sys/kernel/sched_autogroup_enabled /proc/self/autogroup /proc/self/cgroup
1
/autogroup-779 nice 0
0::/init
$ taskset -c 1 ./spin.sh & setsid -f taskset -c 1 nice -n 19 ./spin.sh
[1] 5842
$ sleep 6; ps -o pid,sid,ni,psr,pcpu,comm -p $(pgrep -d, -u learner -x spin.sh)
    PID     SID  NI PSR %CPU COMMAND
   5842    5624   0   1 98.3 spin.sh
   5844    5844  19   1  1.3 spin.sh
$ pkill -u learner -x spin.sh
[1]+  Terminated                 taskset -c 1 ./spin.sh
```

Two sessions and two autogroups, and still 98 to 1. `/proc/self/cgroup` says why: the node's processes are in the cgroup `/init`, not the root, and sched(7) says that a CPU cgroup other than the root overrides autogrouping. Where autogroups do count, `echo 10 > /proc/self/autogroup` makes the whole session nicer to the others.

## Starting a command nicer: `nice`

**`nice`** with no command prints the nice value it was started with, here the shell's. **`-n N`** adds `N` to it for the command it runs, and with no `-n` it adds 10:

```console runnable
$ nice
0
$ nice -n 5 nice
5
$ nice nice
10
$ nice -n 5 nice -n 3 nice
8
$ nice -n 30 nice
19
```

The second `nice` in `nice -n 5 nice -n 3 nice` started at 5 and added 3. Past 19, it stops at 19. Now go the other way:

```console runnable
$ nice -n -5 nice; echo "status $?"
nice: cannot set niceness: Permission denied
0
status 0
$ sudo nice -n -5 nice
-5
$ ulimit -e
0
```

As learner, `nice` could not lower the value. It said so, ran the command anyway at the value it had, 0, and returned the command's status, 0. A script that checks the status never knows. `sudo` could, because lowering a nice value takes the capability **`CAP_SYS_NICE`**, which root has.

There is one other way. **`ulimit -e`** shows the nice limit, `RLIMIT_NICE`. getrlimit(2) says the lowest nice value it allows is 20 minus the limit, so a limit of 30 allows -10, and 0, the default, allows no lowering at all. *Resource limits* sets limits like this one.

## Changing a running process: `renice`

**`renice`** changes the nice value of processes that are already running. It calls the nice value a priority:

```console runnable
$ sleep 300 &
[1] 5972
$ renice -n 10 -p $!
5972 (process ID) old priority 0, new priority 10
$ renice -n 5 -p $!; echo "status $?"
renice: failed to set priority for 5972 (process ID): Permission denied
status 1
$ renice --relative 2 -p $!
5972 (process ID) old priority 10, new priority 12
$ sudo renice -n -3 -p $!
5972 (process ID) old priority 12, new priority -3
$ kill %1
[1]+  Terminated                 sleep 300
```

- **`-n 10`** sets the value to 10. In util-linux's `renice`, `-n` sets the value outright. POSIX says `-n` adds, and `renice` does that only with `POSIXLY_CORRECT` in the environment. **`--relative N`** always adds, and **`--priority N`** always sets.
- **`-n 5`** after 10 is a lowering, and a user may not lower a value, even one they raised themselves. The renice man page calls such changes irreversible, unless the nice limit allows it. `renice`, unlike `nice`, fails with status 1.
- **`-p`** takes PIDs, the default. **`-g`** takes process group IDs and changes every process in each group, and **`-u`** takes users and changes every process they own.

A process takes its nice value from its parent when it is forked, and only then. Renicing a parent later leaves its children as they were:

```console runnable
$ nice -n 10 bash -c 'sleep 30 & ps -o pid,ppid,ni,comm --ppid $$'
    PID    PPID  NI COMMAND
   6037    6035  10 sleep
   6038    6035  10 ps
$ bash -c 'sleep 30 & renice -n 4 -p $$ > /dev/null; sleep 31 & ps -o pid,ppid,ni,comm --ppid $$ -p $$'
    PID    PPID  NI COMMAND
   6048    5624   4 bash
   6049    6048   0 sleep
   6051    6048   4 sleep
   6052    6048   4 ps
$ pkill -u learner -x sleep
```

The first bash ran at nice 10, and its children got 10. The second was reniced to 4 after it started `sleep 30`: `sleep 30` stayed at 0, and `sleep 31`, started after, got 4. To renice a job and everything it has started, renice its process group with `-g`, which *Jobs and sessions* showed how to find.

### In `top`

`top`'s **`r`** key renices too. Start a sleep, watch it in `top`, press `r`, Enter for the process on the first line, and type 6:

```console runnable
$ sleep 501 & sleep 0.2
[1] 6072
$ top -p $!
top - 09:48:21 up 7 min,  0 users,  load average: 1.65, 1.02, 0.45
Tasks:   1 total,   0 running,   1 sleeping,   0 stopped,   0 zombie
%Cpu(s):  1.3 us,  0.8 sy,  0.0 ni, 97.8 id,  0.0 wa,  0.0 hi,  0.1 si,  0.0 st
MiB Mem :   1972.6 total,    126.4 free,    657.1 used,   1315.5 buff/cache
MiB Swap:   1024.0 total,    897.0 free,    127.0 used.   1315.5 avail Mem

    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
   6072 learner   26   6    2876   1612   1520 S   0.0   0.1   0:00.00 sleep
```

`top` asks on the line above the column headers. After `r`:

```text
PID to renice [default pid = 6072]
```

and after Enter:

```text
Renice PID 6072 to value
```

`NI` is 6 on the screen that is left when `top` quits. Asked for a lower value, `top` says ` Failed renice of PID 6072 to 2: Permission denied` on the same line, for the same reason `renice` did. The `ni` in the `%Cpu(s)` line is the share of time the processors spent running processes with a nice value above 0.

### `snice`

*Signals* met `skill`. Its twin **`snice`** sets nice values, and picks processes by name, user, terminal or PID:

```console runnable
$ snice -v +10 -p $!; ps -o pid,ni,comm -p $!
pts/0    learner   6072 sleep              Success
    PID  NI COMMAND
   6072  10 sleep
$ snice -v +5 -p $!; echo "status $?"
pts/0    learner   6072 sleep              Permission denied
status 0
$ kill %1
[1]+  Terminated                 sleep 501
```

`+10` is a value, not a step: it set 10. With no `-v`, it would have said nothing either time, and its status is 0 even when it failed. Its own man page calls it obsolete. Use `renice`, with `pgrep` to find the processes: `renice -n 10 -p $(pgrep -u learner -x sleep)`.

## Scheduling policies: `chrt`

The nice value weighs processes under one policy. **`chrt`** shows and sets the policy itself:

```console runnable
$ chrt -p $$
pid 5624's current scheduling policy: SCHED_OTHER
pid 5624's current scheduling priority: 0
pid 5624's current runtime parameter: 2100000
$ chrt -m
SCHED_OTHER min/max priority	: 0/0
SCHED_FIFO min/max priority	: 1/99
SCHED_RR min/max priority	: 1/99
SCHED_BATCH min/max priority	: 0/0
SCHED_IDLE min/max priority	: 0/0
SCHED_DEADLINE min/max priority	: 0/0
```

Your shell runs under `SCHED_OTHER` at **static priority** 0. The runtime parameter is the time slice the scheduler gives it, in nanoseconds: 2.1 milliseconds. **`chrt -m`** lists the static priorities each policy takes. Only the two real-time policies take any but 0, from 1 to 99:

| Policy | `chrt` | Who may set it | What it does |
|---|---|---|---|
| `SCHED_OTHER` | `-o` | anyone | the default: processors shared by weight, from the nice value |
| `SCHED_BATCH` | `-b` | anyone | the same, but taken to be CPU-bound, so it is mildly disfavoured when it wakes, and preempts others less |
| `SCHED_IDLE` | `-i` | anyone | runs only when nothing else wants the processor, below even nice 19; the nice value is ignored |
| `SCHED_FIFO` | `-f` | root, with `CAP_SYS_NICE` | real-time: runs before every normal process, until it blocks, yields, or a higher priority wants the processor |
| `SCHED_RR` | `-r` | root, with `CAP_SYS_NICE` | real-time, like FIFO, but takes turns, a slice each, with others at the same priority |
| `SCHED_DEADLINE` | `-d` | root, with `CAP_SYS_NICE` | a runtime in every period, by a deadline; set with `-T`, `-D` and `-P` |

**`chrt POLICY PRIORITY COMMAND`** runs a command under a policy, and **`chrt -p 0`** asks about the process itself, PID 0:

```console runnable
$ chrt -b 0 chrt -p 0
pid 6162's current scheduling policy: SCHED_BATCH
pid 6162's current scheduling priority: 0
pid 6162's current runtime parameter: 2100000
$ chrt -i 0 chrt -p 0
pid 6172's current scheduling policy: SCHED_IDLE
pid 6172's current scheduling priority: 0
$ chrt -f 10 true; echo "status $?"
chrt: failed to set pid 0's policy: Operation not permitted
status 1
$ sudo chrt -f 10 chrt -p 0
pid 6196's current scheduling policy: SCHED_FIFO
pid 6196's current scheduling priority: 10
```

Batch and idle need no privilege. Real-time does, and `chrt`, unlike `nice`, refuses to run the command without it. With no policy option, `chrt` takes `SCHED_RR`. Children inherit the policy and the priority when they are forked, and keep them through `exec`, unless **`-R`**, reset-on-fork, puts a real-time policy back to `SCHED_OTHER` and a negative nice value back to 0 in each child.

### Idle

An idle spinner against a normal one, on one processor:

```console runnable
$ taskset -c 1 ./spin.sh & taskset -c 1 chrt -i 0 ./spin.sh &
[1] 6206
[2] 6207
$ sleep 6; ps -o pid,cls,ni,pcpu,comm -p $(jobs -p | paste -sd,)
    PID CLS  NI %CPU COMMAND
   6206  TS   0 99.6 spin.sh
   6207 IDL   -  0.3 spin.sh
$ kill %1 %2
[1]-  Terminated                 taskset -c 1 ./spin.sh
[2]+  Terminated                 taskset -c 1 chrt -i 0 ./spin.sh
```

**`CLS`** is the policy: `TS` for `SCHED_OTHER`, `IDL` for `SCHED_IDLE`. The idle one got 0.3 percent, less than nice 19's 1.2, and its nice value is `-`, since idle ignores it.

### Real-time

A real-time process runs before every normal one on its processor. A real-time loop that never blocks would keep its processor for good. Try one, as root, against a normal spinner on processor 1:

```console runnable
$ sudo chrt -f 10 taskset -c 1 ./spin.sh & taskset -c 1 ./spin.sh &
[1] 6253
[2] 6254
$ sleep 4; ps -o pid,user,cls,rtprio,ni,pcpu,comm -p $(pgrep -d, -x spin.sh)
    PID USER     CLS RTPRIO  NI %CPU COMMAND
   6254 learner   TS      -   0  4.7 spin.sh
   6261 root      FF     10   - 94.9 spin.sh
$ cat /proc/sys/kernel/sched_rt_period_us /proc/sys/kernel/sched_rt_runtime_us
1000000
950000
$ sudo pkill -x spin.sh
[1]-  Terminated                 sudo chrt -f 10 taskset -c 1 ./spin.sh
[2]+  Terminated                 taskset -c 1 ./spin.sh
```

`FF` is `SCHED_FIFO`, and **`RTPRIO`** its real-time priority. It took 95 percent and left the normal one 5. The two files say why: in every period of 1,000,000 microseconds, real-time processes may run for 950,000, and the last 5 percent is kept for the rest, so that a runaway real-time loop leaves room for a root shell to kill it. Real-time is for short work that must not wait, audio or a control loop, that blocks soon after it wakes.

A user may not raise a real-time priority, but sched(7) lets one lower it, or leave real time, for their own process. The nice limit's twin, **`ulimit -r`**, `RLIMIT_RTPRIO`, is 0 here, which allows nothing more. Root makes a sleep real-time, and nice -10:

```console runnable
$ sleep 600 & sleep 0.2; sudo chrt -r -p 10 $!; sudo renice -n -10 -p $! > /dev/null
[1] 6310
$ chrt -r -p 20 $!; echo "status $?"
chrt: failed to set pid 6310's policy: Operation not permitted
status 1
$ chrt -r -p 5 $!; chrt -p $!
pid 6310's current scheduling policy: SCHED_RR
pid 6310's current scheduling priority: 5
$ chrt -o -p 0 $!; ps -o pid,cls,rtprio,ni,comm -p $!
    PID CLS RTPRIO  NI COMMAND
   6310  TS      - -10 sleep
$ renice -n 0 -p $!
6310 (process ID) old priority -10, new priority 0
$ kill %1
[1]+  Terminated                 sleep 600
```

**`chrt -p PRIORITY PID`** changes a running process, and **`chrt -o -p 0 PID`** puts it back under `SCHED_OTHER`. Back under `SCHED_OTHER`, it still had nice -10. The nice value was there all along, shown as `-` while the process was real-time, and leaving real time does not reset it. Raising it to 0 is allowed.

## Reading priorities: `NI`, `PR`, `PRI` and `CLS`

Four sleeps, one under each of four settings:

```console runnable
$ sleep 400 & nice -n 7 sleep 401 & chrt -b 0 sleep 402 & sleep 403 &
[1] 6382
[2] 6383
[3] 6384
[4] 6385
$ sudo chrt -f -p 30 $!
$ ps -o pid,cls,rtprio,ni,pri,priority,comm -p $(jobs -p | paste -sd,)
    PID CLS RTPRIO  NI PRI PRI COMMAND
   6382  TS      -   0  19  20 sleep
   6383  TS      -   7  12  27 sleep
   6384   B      0   0  19  20 sleep
   6385  FF     30   -  70 -31 sleep
$ top -b -n 1 -p $(jobs -p | paste -sd,) | tail -n 5
    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
   6382 learner   20   0    4032   1600   1504 S   0.0   0.1   0:00.00 sleep
   6383 learner   27   7    3236   1636   1540 S   0.0   0.1   0:00.00 sleep
   6384 learner   20   0    3376   1620   1524 S   0.0   0.1   0:00.00 sleep
   6385 learner  -31   0    2852   1636   1540 S   0.0   0.1   0:00.00 sleep
$ cut -d' ' -f18,19 /proc/$!/stat
-31 0
$ ps -l -p $(jobs -p | paste -sd,)
F S   UID     PID    PPID  C PRI  NI ADDR SZ WCHAN  TTY          TIME CMD
0 S  1000    6382    5624  0  80   0 -  1008 hrtime pts/0    00:00:00 sleep
0 S  1000    6383    5624  0  87   7 -   809 hrtime pts/0    00:00:00 sleep
0 S  1000    6384    5624  0  80   0 -   844 hrtime pts/0    00:00:00 sleep
0 S  1000    6385    5624  0  29   - -   713 hrtime pts/0    00:00:00 sleep
$ kill %1 %2 %3 %4
[1]   Terminated                 sleep 400
[2]   Terminated                 nice -n 7 sleep 401
[3]-  Terminated                 chrt -b 0 sleep 402
[4]+  Terminated                 sleep 403
```

- **`CLS`** is the policy: `TS` `SCHED_OTHER`, `B` batch, `IDL` idle, `FF` FIFO, `RR` round-robin, `DLN` deadline.
- **`RTPRIO`** is the static priority, 1 to 99 for real-time, `-` for `SCHED_OTHER`, which has none.
- **`NI`** is the nice value, `-` in `ps` for a real-time process. `top` shows a real-time process's `NI` as 0.
- **`PR`** in `top`, and `priority` in `ps`, is field 18 of `/proc/PID/stat`, the kernel's own number. proc_pid_stat(5) gives it: 20 plus the nice value for a normal process, 0 to 39, and minus one minus the real-time priority for a real-time one, -2 to -100. `top` shows -100, FIFO 99, as `rt`. Lower is more favoured.
- **`pri`** in `ps` runs the other way, higher more favoured, as ps(1) says: 19 minus the nice value, and 40 plus the real-time priority.
- **`PRI`** in `ps -l` is a third scale: 80 plus the nice value for a normal process, lower more favoured.

Three scales for one number. Read `NI` and `CLS` with `RTPRIO`, and `PR` when you are in `top`.

## I/O priority: `ionice`

The processor is one thing a process waits for. The disk is another, and it has its own classes. **`ionice`** shows and sets a process's **I/O class**:

```console runnable
$ ionice
none: prio 0
$ nice -n 19 ionice
none: prio 0
$ ionice -c 3 ionice
idle
$ ionice -c 2 -n 7 ionice
best-effort: prio 7
$ ionice -c 1 true; echo "status $?"
ionice: ioprio_set failed: Operation not permitted
status 1
$ sudo ionice -c 1 -n 4 ionice
realtime: prio 4
```

| Class | `-c` | Who may set it | What it gets |
|---|---|---|---|
| none | 0 | anyone | nothing set: the disk's scheduler treats it as best-effort, at a level from the nice value |
| realtime | 1 | root | the disk first, every time, at a level from 0, the highest, to 7 |
| best-effort | 2 | anyone | the default, at a level from 0 to 7, 4 if you give none |
| idle | 3 | anyone | the disk only when no one else wants it; it takes no level, and `ionice` says `ignoring given class data for idle class` if you give one |

`none: prio 0` is what a process has until someone sets a class, under nice 19 too. The kernel's docs give the level the scheduler uses then as (nice + 20) / 5: 4 at nice 0, 7 at nice 19. **`-p PID`**, **`-P PGID`** and **`-u UID`** change running processes, and **`-t`** runs the command even if the class could not be set.

Whether any of this does something is up to the disk's **I/O scheduler**. The kernel's docs say only two use I/O priorities, **`bfq`** and **`mq-deadline`**:

```console runnable
$ cat /sys/block/vda/queue/scheduler /sys/block/loop0/queue/scheduler
none [mq-deadline] kyber
[none] mq-deadline kyber
$ cat /sys/block/vda/queue/iosched/prio_aging_expire
10000
```

The scheduler in brackets is the one in use. The node's disk, `vda`, uses `mq-deadline`. Its source, `block/mq-deadline.c`, reads only the class, real-time first, best-effort next, idle last, and never the level: here `-n 7` and `-n 0` are the same. **`prio_aging_expire`**, 10,000 milliseconds, is how long a request in a lower class waits behind the higher ones before it is served anyway. A loop device uses `none`, and ignores classes altogether. `bfq` would use the levels as well, and this kernel does not offer it.

## Processors of its own: `taskset`

A process may run on any processor in its **CPU affinity**, and the scheduler moves it between them as it likes. **`taskset`** shows and sets it:

```console runnable
$ taskset -p $$
pid 5624's current affinity mask: f
$ taskset -cp $$
pid 5624's current affinity list: 0-3
$ taskset -c 0 grep Cpus_allowed_list /proc/self/status
Cpus_allowed_list:	0
$ sleep 502 & sleep 0.2; taskset -cp 2 $!; sleep 0.2; ps -o pid,psr,comm -p $!
[1] 6586
pid 6586's current affinity list: 0-3
pid 6586's new affinity list: 2
    PID PSR COMMAND
   6586   3 sleep
$ taskset -cp 0 1; echo "status $?"
pid 1's current affinity list: 0-3
taskset: failed to set pid 1's affinity: Operation not permitted
status 1
$ taskset -c 7 true; echo "status $?"
taskset: failed to set pid 6611's affinity: Invalid argument
status 1
$ kill %1
[1]+  Terminated                 sleep 502
```

- **The mask** `f` is binary 1111: one bit per processor, the lowest bit processor 0, so 0 to 3. `taskset 3 CMD` is the mask 3, binary 11, processors 0 and 1. **`-c`** takes a list instead, `0-3`, `1,3` or `0-10:2`, so `taskset -c 3 CMD` is processor 3.
- **`-p`** works on a running process, and `-cp` takes a list for one.
- **`/proc/PID/status`** has the same in `Cpus_allowed` and `Cpus_allowed_list`.
- **`PSR` still said 3, not 2.** The sleep was asleep, and moves to processor 2 when it next wakes. taskset(1) says the same: success means the process will not run outside the new set, not that it has moved yet.
- **PID 1 is root's.** A user may change the affinity of their own processes only, and root may change anyone's.
- **Processor 7** does not exist here, and the kernel refuses a set with no processor in it.

The cgroup can narrow the set first: `/sys/fs/cgroup/cpuset.cpus.effective` lists the processors the node's cgroup allows, and `docker run --cpuset-cpus` sets it. Pin a process to keep a benchmark from moving, to keep a noisy job away from the others, or, as here, to make processes share one processor on purpose.

## All of it at once

`nice`, `ionice`, `taskset` and `chrt` each set their part and then `exec` the command they were given, so they chain. The command ends up in the same process, with every setting:

```console runnable
$ nice -n 19 ionice -c 3 taskset -c 3 sh -c 'ps -o pid,ni,psr,comm -p $$; ionice; taskset -cp $$'
    PID  NI PSR COMMAND
   6631  19   3 sh
idle
pid 6631's current affinity list: 3
```

A backup that should never slow anything down is run that way. A service gets the same from its unit file: `Nice=`, `IOSchedulingClass=`, `CPUSchedulingPolicy=` and `CPUAffinity=`, which [[systemd]] meets.

## The commands in this lesson

| Command | What it does |
|---|---|
| `nproc` | the number of processors this process may use |
| `nice`, `nice -n N CMD` | print the nice value; run `CMD` with `N` added to it, 10 with no `-n` |
| `renice -n N -p PID`, `-g PGID`, `-u USER` | set the nice value of processes, of process groups, of a user's processes |
| `renice --relative N`, `--priority N` | add `N` to the nice value; set it |
| `top`, then `r` | renice a process from `top` |
| `snice +N -p PID` | set the nice value, the obsolete way |
| `ulimit -e`, `ulimit -r` | the nice limit, `RLIMIT_NICE`, and the real-time limit, `RLIMIT_RTPRIO` |
| `chrt -p PID`, `chrt -m` | show a process's policy and priority; list each policy's priorities |
| `chrt -o`, `-b`, `-i`, `-f`, `-r PRIORITY CMD` | run `CMD` under `SCHED_OTHER`, batch, idle, FIFO or round-robin |
| `chrt -f -p PRIORITY PID`, `chrt -o -p 0 PID` | change a running process's policy; put it back to `SCHED_OTHER` |
| `ps -o pid,cls,rtprio,ni,pri,priority,psr,comm` | policy, real-time priority, nice value, two priorities and the last processor |
| `ionice`, `ionice -p PID` | show the I/O class |
| `ionice -c 1`, `-c 2 -n N`, `-c 3 CMD` | run `CMD` in the realtime, best-effort or idle I/O class |
| `cat /sys/block/DEV/queue/scheduler` | the disk's I/O scheduler, in brackets |
| `taskset -cp PID`, `taskset -cp LIST PID` | show a process's processors; set them |
| `taskset -c LIST CMD`, `taskset MASK CMD` | run `CMD` on a list of processors; on a mask |

```quiz
id: pr-free
question: "Two CPU-bound processes run on a machine with four processors and nothing else to do, one at nice 0 and one at nice 19. How much processor does each get?"
options:
  - text: "A whole processor each: nice only decides who waits, and with processors free, neither waits"
    correct: true
  - "About 98 percent and 1 percent"
  - "Half each"
  - "The nice 19 one runs only when the nice 0 one sleeps"
explanation: "The weights divide a processor between processes that want the same one. On four processors, each spinner had its own. Kept on one processor with `taskset -c 1`, they got 98 and 1."
```

```quiz
id: pr-lower
question: "As learner you ran `renice -n 10 -p 4120`. Now `renice -n 0 -p 4120` says `Permission denied`. Why?"
options:
  - text: "A user may raise a nice value but not lower it, even one they raised, unless the nice limit, `ulimit -e`, allows it"
    correct: true
  - "Process 4120 is not yours any more"
  - "`renice -n` adds, so it tried to go to 10 plus 0"
  - "A nice value can only be changed once"
explanation: "Lowering a nice value takes `CAP_SYS_NICE`, or an `RLIMIT_NICE` above 20 minus the value you want. The default limit is 0, which allows no lowering. `sudo renice -n 0 -p 4120` works."
```

```quiz
id: pr-inherit
question: "`build.sh` started three workers at nice 0. You run `renice -n 15 -p $(pgrep -x build.sh)`. Where are the workers now?"
options:
  - text: "Still at 0: a child takes its nice value when it is forked, and renicing the parent later does not reach it"
    correct: true
  - "At 15, like their parent"
  - "At 15, once they next fork"
  - "At 7, half way"
explanation: "Only children `build.sh` starts from now on get 15. To change every process of the job, renice its process group: `renice -n 15 -g PGID`."
```

```quiz
id: pr-columns
question: "`top` shows a process with `PR -31` and `NI 0`. What is it?"
options:
  - text: "A real-time process at static priority 30: for one, `PR` is minus one minus the real-time priority"
    correct: true
  - "A normal process at nice -31"
  - "A normal process at nice 0 that is waiting"
  - "An idle process"
explanation: "For a normal process, `PR` is 20 plus the nice value, 0 to 39. Below 0 is real-time: -2 for priority 1 to -100 for 99, which `top` shows as `rt`. `ps -o cls,rtprio` says `FF 30` or `RR 30`."
```

```quiz
id: pr-ionice
question: "`/sys/block/vda/queue/scheduler` says `none [mq-deadline] kyber`. You run a backup with `ionice -c 2 -n 7`. What does the 7 do?"
options:
  - text: "Nothing: `mq-deadline` uses only the class, and the backup is best-effort like every process that set nothing"
    correct: true
  - "It makes the backup wait behind every other best-effort process"
  - "It gives the backup seven times less disk"
  - "It makes it idle"
explanation: "`mq-deadline` serves real-time first, best-effort next and idle last, and never reads the level. `ionice -c 3`, idle, would keep the backup out of the way. `bfq` would use the level too."
```

```mistakes
- **`nice -n -5 CMD` as a user.** It prints a warning, runs `CMD` at the old value, and returns `CMD`'s status. Check the nice value with `ps -o ni`.
- **`renice -n 5` to add 5.** util-linux's `renice -n` sets the value. Write `--relative 5` to add.
- **Renicing only the parent.** Its children keep the value they were forked with. Renice the process group: `renice -n 15 -g PGID`.
- **`renice -u $USER`.** It reaches every process you own, your shell too, and you cannot lower them back without `sudo`.
- **Nice on an idle machine, or between sessions.** It does nothing while a processor is free, and with autogrouping it only weighs processes against others in the same session or cgroup.
- **A real-time loop.** It takes 95 percent of a processor from everything else on it. Real-time is for work that runs briefly and blocks.
- **Leaving real time and forgetting the nice value.** `chrt -o -p 0 PID` keeps the nice value the process had, and `ps` showed it as `-` until then.
- **`ionice` levels on `mq-deadline`, and classes on `none`.** Look at `/sys/block/DEV/queue/scheduler` first.
- **`taskset 3 CMD` for processor 3.** That is the mask 3, processors 0 and 1. Write `taskset -c 3 CMD`.
- **Trusting `snice`'s status.** It is 0 when it failed. Use `renice`.
```

```task
id: pr-build
title: Slow the whole build down
goal: |
  A build is running in `~/lab/processes/priorities`: `build.sh` and the three `worker.sh` it started, each waiting on a `sleep` of its own. It was started at nice 0, in a session of its own, and it is taking time from everything else. Make every process of the build run at nice 15, without starting it again. `monitor.sh`, which runs there too, is not part of the build: it stays at nice 0.
setup: |
  mkdir -p /home/learner/lab/processes/priorities
  cd /home/learner/lab/processes/priorities
  for g in $(pgrep -u learner -x build.sh) $(pgrep -u learner -x monitor.sh); do pkill -KILL -g "$g"; done
  rm -f build.log
  printf '%s\n' '#!/bin/bash' '# build.sh: starts three workers, and waits for them' 'echo started >> build.log' 'for n in 1 2 3; do ./worker.sh & done' 'wait' > build.sh
  printf '%s\n' '#!/bin/bash' '# worker.sh: one part of the build' 'sleep 3600 &' 'wait' > worker.sh
  printf '%s\n' '#!/bin/bash' '# monitor.sh: watches the machine; not part of the build' 'sleep 3600 &' 'wait' > monitor.sh
  chmod 755 build.sh worker.sh monitor.sh
  setsid -f ./build.sh < /dev/null > /dev/null 2>&1
  setsid -f ./monitor.sh < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do b=$(pgrep -u learner -x build.sh); [ -n "$b" ] && [ "$(pgrep -g "$b" -x sleep | grep -c .)" = 3 ] && [ -n "$(pgrep -u learner -x monitor.sh)" ] && break; sleep 0.1; done
hints:
  - '`ps -o pid,pgid,sid,ni,comm -s "$(pgrep -x build.sh)"` lists the build: `build.sh`, the workers and their sleeps.'
  - 'A child keeps the nice value it was forked with, so renicing `build.sh` alone leaves the other six at 0.'
  - '`build.sh` was started with `setsid`, so it leads a process group of its own, and every process of the build is in it: `renice -n 15 -g PGID`.'
checks:
  - name: the build is still the one that started
    run: |
      cd /home/learner/lab/processes/priorities
      b=$(pgrep -u learner -x build.sh)
      [ "$(echo "$b" | grep -c .)" = 1 ] || { echo "build.sh running: $(echo $b)"; exit; }
      n=$(grep -c '^started' build.log); w=$(pgrep -g "$b" -x worker.sh | grep -c .)
      if [ "$n" != 1 ]; then echo "build.log shows $n starts: the build was started again"
      elif [ "$w" != 3 ]; then echo "$w workers in the build"
      else echo "the build is still the one that started"; fi
    expect: the build is still the one that started
  - name: every process of the build is at nice 15
    run: |
      b=$(pgrep -u learner -x build.sh)
      [ -n "$b" ] || { echo "build.sh is not running"; exit; }
      l=$(ps -o ni=,comm= -p "$(pgrep -d, -g "$b")" | awk '$1 != 15 { print $2 " at " $1 }' | sort | uniq -c | awk '{ $1 = $1; print }' | paste -sd, -)
      [ -z "$l" ] && echo "every process of the build is at nice 15" || echo "not at nice 15: $l"
    expect: every process of the build is at nice 15
  - name: monitor.sh is still at nice 0
    run: |
      m=$(pgrep -u learner -x monitor.sh)
      [ "$(echo "$m" | grep -c .)" = 1 ] || { echo "monitor.sh running: $(echo $m)"; exit; }
      echo "monitor.sh is at nice $(ps -o ni= -p "$m" | tr -d ' ')"
    expect: monitor.sh is at nice 0
solution: |
  cd ~/lab/processes/priorities
  ps -o pid,pgid,sid,ni,comm -s "$(pgrep -x build.sh)"
  renice -n 15 -g "$(pgrep -x build.sh)"
  ps -o pid,ni,comm -g "$(pgrep -x build.sh)"
```

```task
id: pr-lowprio
title: A command that stays out of the way
goal: |
  Write `~/lab/processes/priorities/lowprio.sh`, a Bash script that runs the command it is given, with its arguments as they were given, at nice 19, in the idle I/O class, and on processor 0 only. The command takes the script's place, as `exec` does, so it keeps the script's PID, and its exit status is the script's.
setup: |
  mkdir -p /home/learner/lab/processes/priorities
  cd /home/learner/lab/processes/priorities
  rm -f lowprio.sh
hints:
  - '`nice`, `ionice` and `taskset` each set their part and `exec` the command they are given, so they chain: `nice -n 19 ionice -c 3 taskset -c 0 CMD`.'
  - '`exec` in front of the chain puts it in the script''s process, and `"$@"` passes every argument as it was.'
  - '`taskset 0` is a mask with no processor in it. `taskset -c 0` is processor 0.'
checks:
  - name: the command runs in the script's place, at nice 19, idle I/O, on processor 0
    run: |
      cd /tmp
      /home/learner/lab/processes/priorities/lowprio.sh sleep 42 > /dev/null 2>&1 &
      p=$!
      for i in $(seq 30); do [ "$(ps -o comm= -p "$p")" = sleep ] && break; sleep 0.1; done
      c=$(ps -o comm= -p "$p")
      if [ "$c" != sleep ]; then echo "PID $p is ${c:-gone}: the command did not take the script's place"
      else echo "nice $(ps -o ni= -p "$p" | tr -d ' '), I/O $(ionice -p "$p"), processors $(taskset -cp "$p" | sed 's/.*: //')"; fi
      kill "$p" 2> /dev/null; pkill -u learner -f '^sleep 42$'
    expect: nice 19, I/O idle, processors 0
  - name: it keeps the arguments and the exit status
    run: |
      cd /tmp
      timeout 5 /home/learner/lab/processes/priorities/lowprio.sh printf '[%s]\n' 'two words' '*' 2>&1
      timeout 5 /home/learner/lab/processes/priorities/lowprio.sh sh -c 'exit 7' > /dev/null 2>&1
      echo "status $?"
    expect: |
      [two words]
      [*]
      status 7
solution: |
  cat > ~/lab/processes/priorities/lowprio.sh <<'EOF'
  #!/bin/bash
  # lowprio.sh COMMAND [ARG]...: runs COMMAND at nice 19, in the idle I/O class, on processor 0
  exec nice -n 19 ionice -c 3 taskset -c 0 "$@"
  EOF
  chmod +x ~/lab/processes/priorities/lowprio.sh
  ~/lab/processes/priorities/lowprio.sh sh -c 'ps -o pid,ni,psr,comm -p $$; ionice; taskset -cp $$'
```

```task
id: pr-normal
title: Back to normal
goal: |
  `~/lab/processes/priorities/sampler.sh` was started by mistake as a real-time process, and it is taking time it does not need. Make it a normal process again, as if it had been started the usual way: the default policy, `SCHED_OTHER`, at nice 0. Do it without starting it again.
setup: |
  mkdir -p /home/learner/lab/processes/priorities
  cd /home/learner/lab/processes/priorities
  for g in $(pgrep -u learner -x sampler.sh); do pkill -KILL -g "$g"; done
  rm -f sampler.log
  printf '%s\n' '#!/bin/bash' '# sampler.sh: takes a sample every second' 'echo started >> sampler.log' 'while :; do sleep 1; done' > sampler.sh
  chmod 755 sampler.sh
  setsid -f ./sampler.sh < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do p=$(pgrep -u learner -x sampler.sh); [ -n "$p" ] && break; sleep 0.1; done
  sudo renice -n -10 -p "$p" > /dev/null
  sudo chrt -f -p 50 "$p"
hints:
  - '`chrt -p PID` and `ps -o pid,cls,rtprio,ni,comm -p PID` show its policy, its real-time priority and its nice value.'
  - '`chrt -o -p 0 PID` puts it back under `SCHED_OTHER`. A user may leave real time, and raise a nice value, without `sudo`.'
  - 'While a process is real-time, `ps` shows its nice value as `-`. It still has one, and keeps it when it leaves real time.'
checks:
  - name: sampler.sh is still the one that started
    run: |
      cd /home/learner/lab/processes/priorities
      p=$(pgrep -u learner -x sampler.sh)
      [ "$(echo "$p" | grep -c .)" = 1 ] || { echo "sampler.sh running: $(echo $p)"; exit; }
      n=$(grep -c '^started' sampler.log)
      [ "$n" = 1 ] && echo "sampler.sh is still the one that started" || echo "sampler.log shows $n starts: it was started again"
    expect: sampler.sh is still the one that started
  - name: it runs under SCHED_OTHER at nice 0
    run: |
      p=$(pgrep -u learner -x sampler.sh)
      [ -n "$p" ] || { echo "sampler.sh is not running"; exit; }
      echo "$(chrt -p "$p" | sed -n 's/.*policy: //p') at nice $(ps -o ni= -p "$p" | tr -d ' ')"
    expect: SCHED_OTHER at nice 0
solution: |
  cd ~/lab/processes/priorities
  ps -o pid,cls,rtprio,ni,comm -p "$(pgrep -x sampler.sh)"
  chrt -o -p 0 "$(pgrep -x sampler.sh)"
  renice -n 0 -p "$(pgrep -x sampler.sh)"
  ps -o pid,cls,rtprio,ni,comm -p "$(pgrep -x sampler.sh)"
```
