---
id: listing-processes
title: Listing processes
summary: "Find out what is running. List processes with ps in its UNIX and BSD styles and read every column, choose the columns and the order with -o and --sort, pick processes by name, user, parent and PID, find them with pgrep, pidof and pidwait, read a process's folder with pwdx, and watch the whole machine with top, htop and watch."
minutes: 50
objectives:
  - List every process with `ps -ef` and `ps aux`, and read each column they print
  - Choose the columns with `-o` and the order with `--sort`, and pick processes with `-p`, `-C`, `-u` and `--ppid`
  - Find processes by name or command line with `pgrep`, and with `pidof`, and wait for them to end with `pidwait`
  - Read the load, the memory and the busiest processes with `top`, in batch mode and on screen, and with `htop`
  - Repeat a command every few seconds with `watch`
sources:
  - title: "ps(1)"
    url: https://man7.org/linux/man-pages/man1/ps.1.html
  - title: "pgrep(1), pkill and pidwait"
    url: https://man7.org/linux/man-pages/man1/pgrep.1.html
  - title: "pidof(1)"
    url: https://man7.org/linux/man-pages/man1/pidof.1.html
  - title: "pwdx(1)"
    url: https://man7.org/linux/man-pages/man1/pwdx.1.html
  - title: "top(1)"
    url: https://man7.org/linux/man-pages/man1/top.1.html
  - title: "htop(1)"
    url: https://manpages.debian.org/unstable/htop/htop.1.en.html
  - title: "watch(1)"
    url: https://man7.org/linux/man-pages/man1/watch.1.html
  - title: "procps issue 386: pidwait waits for only half of the given processes"
    url: https://gitlab.com/procps-ng/procps/-/issues/386
resources:
  - title: "htop's home page"
    url: https://htop.dev/
    kind: tool
    note: "Screenshots of htop's screens and its setup menu, and the list of what each version changed."
---

## Something to look at

A machine runs many processes, and most of them are not on your terminal. This lesson lists them, picks out the ones you want, and watches them change. It works in the node. Make a folder, and a script that works forever, a second at a time, so that there is something to find:

```console runnable
$ mkdir -p ~/lab/processes/listing-processes; cd ~/lab/processes/listing-processes
```

```sh runnable
cat > worker.sh <<'EOF'
#!/bin/bash
# worker.sh NAME: works forever, a second at a time
while :; do
  sleep 1
done
EOF
chmod +x worker.sh
```

Start two of them in the background, and one busy process. **`yes`** prints `y` as fast as it can, and here into `/dev/null`, so that it does nothing but use a processor:

```console runnable
$ ./worker.sh alpha &
[1] 23196
$ ./worker.sh beta &
[2] 23207
$ yes > /dev/null &
[3] 23219
```

Give them a few seconds, so that their times have something to show:

```console runnable
$ sleep 5
```

## `ps`, three ways

`ps` takes options in three styles, because it unites two older programs: **UNIX** options start with a dash, `-e`; **BSD** options have none, `aux`; and **GNU** long options start with two, `--sort`. The styles mix, but one letter can mean two things: `-a` and `a` are not the same option.

With no options, `ps` lists the processes on your terminal:

```console runnable
$ ps
    PID TTY          TIME CMD
  23121 pts/0    00:00:00 bash
  23196 pts/0    00:00:00 worker.sh
  23207 pts/0    00:00:00 worker.sh
  23219 pts/0    00:00:05 yes
  23247 pts/0    00:00:00 sleep
  23248 pts/0    00:00:00 sleep
  23259 pts/0    00:00:00 ps
```

**`TIME`** is the processor time a process has used, not how long it has been running: `yes` has used five seconds of the five it has run, and the workers none, because they sleep. The two `sleep`s are the workers' current ones. A script's name is its process's name: **`worker.sh`**, not `bash`, because the kernel names a process after the file it execs.

### `-ef`, the UNIX style

**`-e`** lists every process, and **`-f`** gives the full format:

```console runnable
$ ps -ef
UID          PID    PPID  C STIME TTY          TIME CMD
root           1       0  0 00:36 ?        00:00:00 /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
root           7       1  0 00:36 ?        00:00:01 /bin/sh /usr/local/bin/sandbox-dockerd supervise
learner    23121       0  0 01:15 pts/0    00:00:00 /usr/bin/bash -l
learner    23196   23121  0 01:15 pts/0    00:00:00 /bin/bash ./worker.sh alpha
learner    23207   23121  0 01:15 pts/0    00:00:00 /bin/bash ./worker.sh beta
learner    23219   23121 99 01:15 pts/0    00:00:05 yes
learner    23247   23196  0 01:15 pts/0    00:00:00 sleep 1
learner    23248   23207  0 01:15 pts/0    00:00:00 sleep 1
root       23264       7  0 01:15 ?        00:00:00 sleep 0.5
learner    23270   23121  0 01:15 pts/0    00:00:00 ps -ef
```

- **`UID`** is the user it runs as, by name.
- **`PID`** and **`PPID`** are its number and its parent's, as in the last lesson.
- **`C`** is the share of a processor it has used over its life, in percent. `yes` is near 100: it uses a whole processor.
- **`STIME`** is when it started: a time today, or a date for an older one.
- **`TTY`** is its terminal. **`?`** is none: `docker-init`, `sandbox-dockerd` and its `sleep` belong to no terminal.
- **`TIME`** is the processor time it has used.
- **`CMD`** is the whole command line, with its arguments. Here the workers show as **`/bin/bash ./worker.sh alpha`**: the kernel read the `#!/bin/bash` line and ran `bash` with the script's name as an argument.

The node runs few processes. A machine you install runs hundreds, and among them the **kernel threads**, work the kernel does in processes of its own, which `ps` shows in square brackets, `[kworker/0:1]`, all children of PID 2, `kthreadd`. A container has none of its own to show.

### `aux`, the BSD style

**`a`** lists the processes on any terminal, **`x`** adds those with none, and **`u`** gives the user-oriented columns:

```console runnable
$ ps aux
USER         PID %CPU %MEM    VSZ   RSS TTY      STAT START   TIME COMMAND
root           1  0.0  0.0    864   316 ?        Ss   00:36   0:00 /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
root           7  0.0  0.0   3160  1644 ?        S    00:36   0:01 /bin/sh /usr/local/bin/sandbox-dockerd supervise
learner    23121  0.6  0.3   7352  6496 pts/0    Ss   01:15   0:00 /usr/bin/bash -l
learner    23196  0.0  0.1   5220  3372 pts/0    S    01:15   0:00 /bin/bash ./worker.sh alpha
learner    23207  0.0  0.1   5800  3372 pts/0    S    01:15   0:00 /bin/bash ./worker.sh beta
learner    23219 99.6  0.0   2860  1524 pts/0    R    01:15   0:05 yes
learner    23247  0.0  0.0   3700  1644 pts/0    S    01:15   0:00 sleep 1
learner    23248  0.0  0.0   4744  1644 pts/0    S    01:15   0:00 sleep 1
root       23264  0.0  0.0   3056  1364 ?        S    01:15   0:00 sleep 0.5
learner    23280  0.0  0.2   7504  4716 pts/0    R+   01:15   0:00 ps aux
```

The new columns:

- **`%CPU`** is the processor time used divided by the time it has been running, in percent: `yes` again.
- **`%MEM`** is its share of the machine's memory, `RSS` against the total.
- **`VSZ`** is its **virtual size**, in kibibytes: all the memory it has mapped, including the parts it has never touched and the libraries it shares with others.
- **`RSS`** is its **resident set size**, in kibibytes: the part of it that is in memory now. It is the number to read for "how much memory does this use", though shared libraries count in every process that uses them. [[inside-a-process]] reads memory in full.
- **`STAT`** is the state, with letters after it: **`s`** a session leader, **`+`** in the terminal's foreground group, and on a machine you will also see **`l`** for a process with several threads, **`<`** for a raised priority and **`N`** for a lowered one, which *Priorities* sets. `yes` is **`R`** with no `+`: running, in the background.
- **`START`** is when it started.

`ps -aux`, with a dash, means something else to `ps`: `-a` and `-u x`, the processes of a user called `x`. When there is no such user, `ps` guesses that you meant `aux`, and does that.

## Choosing the columns

**`-o`** names the columns, separated by commas. `ps -o` with `-e` or a choice of processes prints exactly what you ask for:

```console runnable
$ ps -e -o pid,ppid,user,stat,etime,time,rss,comm
    PID    PPID USER     STAT     ELAPSED     TIME   RSS COMMAND
      1       0 root     Ss         38:59 00:00:00   316 docker-init
      7       1 root     S          38:58 00:00:01  1644 sandbox-dockerd
  23121       0 learner  Ss         00:08 00:00:00  6496 bash
  23196   23121 learner  S          00:06 00:00:00  3372 worker.sh
  23207   23121 learner  S          00:05 00:00:00  3372 worker.sh
  23219   23121 learner  R          00:05 00:00:05  1524 yes
  23248   23207 learner  S          00:00 00:00:00  1644 sleep
  23264       7 root     S          00:00 00:00:00  1364 sleep
  23285   23196 learner  S          00:00 00:00:00  1644 sleep
  23291   23121 learner  R+         00:00 00:00:00  3448 ps
```

**`etime`** is the time since it started, `[[DD-]HH:]MM:SS`, and **`time`** the processor time. **`comm`** is the name only; **`args`** is the whole command line. `man ps` lists every column under "STANDARD FORMAT SPECIFIERS"; these are the ones you will use most:

| Column | What it is |
|---|---|
| `pid`, `ppid`, `pgid`, `sid` | the process, its parent, its group, its session |
| `user`, `uid`, `group` | whom it runs as |
| `stat` | its state, with the letters after it |
| `tty` | its terminal |
| `ni`, `pri` | its nice value and its priority, which *Priorities* sets |
| `%cpu`, `%mem`, `rss`, `vsz` | its processor and memory use |
| `lstart`, `etime`, `etimes` | when it started, how long ago, and how long ago in seconds |
| `time` | the processor time it has used |
| `comm`, `args` | its name, and its whole command line |

A column's name can be changed with `=`, and an empty name leaves the header out. **`etimes`** is the elapsed time in seconds, for a script to compare:

```console runnable
$ ps -o pid=,etimes=,args= -C worker.sh
  23196       6 /bin/bash ./worker.sh alpha
  23207       6 /bin/bash ./worker.sh beta
```

That is the form a script wants: no header, and numbers it can do arithmetic on.

### Picking processes

`-e` takes every process. These pick some:

- **`-p PID,PID`**, those PIDs;
- **`-C NAME`**, those running a program called `NAME`;
- **`-u USER`**, those running as `USER`;
- **`--ppid PID`**, the children of `PID`.

```console runnable
$ ps -o pid,ppid,args --ppid $$
    PID    PPID COMMAND
  23196   23121 /bin/bash ./worker.sh alpha
  23207   23121 /bin/bash ./worker.sh beta
  23219   23121 yes
  23313   23121 ps -o pid,ppid,args --ppid 23121
```

The shell expanded **`$$`** before `ps` ran, so `ps` saw your shell's PID in its own command line.

### Sorting

**`--sort`** orders the list by a column, and a **`-`** before the column sorts from the largest down. The two you reach for are the busiest and the biggest:

```console runnable
$ ps -e -o pid,%cpu,rss,comm --sort=-%cpu | head -n 4
    PID %CPU   RSS COMMAND
  23219 99.8  1524 yes
  23121  0.5  6496 bash
      7  0.0  1644 sandbox-dockerd
$ ps -e -o pid,%cpu,rss,comm --sort=-rss | head -n 4
    PID %CPU   RSS COMMAND
  23121  0.5  6496 bash
  23196  0.0  3372 worker.sh
  23207  0.0  3372 worker.sh
```

In your own sandbox the biggest of all is likely `node`: the server behind the editor in your browser is a program too, and it runs as you, in node 1.

**`ps -ef --forest`**, or **`ps axf`**, draws the tree in the `CMD` column, as `pstree` did:

```console runnable
$ ps -ef --forest
UID          PID    PPID  C STIME TTY          TIME CMD
learner    23121       0  0 01:15 pts/0    00:00:00 /usr/bin/bash -l
learner    23196   23121  0 01:15 pts/0    00:00:00  \_ /bin/bash ./worker.sh alpha
learner    23285   23196  0 01:15 pts/0    00:00:00  |   \_ sleep 1
learner    23207   23121  0 01:15 pts/0    00:00:00  \_ /bin/bash ./worker.sh beta
learner    23296   23207  0 01:15 pts/0    00:00:00  |   \_ sleep 1
learner    23219   23121 99 01:15 pts/0    00:00:06  \_ yes
learner    23346   23121  0 01:15 pts/0    00:00:00  \_ ps -ef --forest
root           1       0  0 00:36 ?        00:00:00 /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
root           7       1  0 00:36 ?        00:00:01 /bin/sh /usr/local/bin/sandbox-dockerd supervise
root       23340       7  0 01:15 ?        00:00:00  \_ sleep 0.5
```

## Finding a process

A script that wants a PID does not read `ps`'s table by eye. **`pgrep PATTERN`** prints the PIDs of the processes whose name matches `PATTERN`, an extended regular expression:

```console runnable
$ pgrep worker
23196
23207
```

**`-l`** adds the name, and **`-a`** the whole command line:

```console runnable
$ pgrep -a worker
23196 /bin/bash ./worker.sh alpha
23207 /bin/bash ./worker.sh beta
```

`pgrep` matches the **name**, which the kernel cuts to 15 characters, and the name holds no arguments. **`-f`** matches the whole command line instead, so it can tell the two workers apart:

```console runnable
$ pgrep worker.*beta; echo "status $?"
status 1
$ pgrep -f 'worker.sh beta'
23207
```

The first found nothing, because no name contains `beta`, and **`pgrep` exits with status 1** when nothing matches, 0 when something does. A script tests that status: `if pgrep -x yes > /dev/null; then …`.

More choices, which combine:

```console runnable
$ pgrep -x sleep; echo "--"; pgrep -u learner -x sleep; echo "--"; pgrep -c -u learner -x sleep
23371
23374
23383
--
23371
23374
--
2
```

- **`-x`** matches the whole name exactly: `sleep`, but not `sleepy`. Three `sleep`s run: `sandbox-dockerd`'s and the two workers'.
- **`-u learner`** keeps those of one user: the two workers' `sleep`s.
- **`-c`** prints how many match instead of their PIDs.

And **`-n`** picks the newest match and **`-o`** the oldest, **`-P PID`** only the children of `PID`, and **`-d,`** puts a comma between the PIDs instead of a new line, which is the list `ps -p` takes:

```console runnable
$ ps -o pid,etime,args -p "$(pgrep -d, worker)"
    PID     ELAPSED COMMAND
  23196       00:07 /bin/bash ./worker.sh alpha
  23207       00:07 /bin/bash ./worker.sh beta
$ pgrep -o worker
23196
```

`pgrep` never lists itself, though its own command line matches. A script that runs `pgrep -f backup.sh` is another matter: the script's own command line, `bash ./check-backup.sh`, contains `backup.sh` too, and `pgrep` finds the script. Match the name with `-x`, or make the pattern exact.

### `pidof`, `pwdx` and `pidwait`

**`pidof NAME`** prints the PIDs of the processes running the program `NAME`, on one line. It matches the name exactly, like `pgrep -x`, and **`-x`** adds scripts run by that name:

```console runnable
$ pidof yes
23219
$ pidof worker.sh; echo "status $?"
status 1
$ pidof -x worker.sh
23207 23196
```

**`pwdx PID`** prints a process's current folder:

```console runnable
$ pwdx 1 $(pgrep -o worker)
1: Permission denied
23196: /home/learner/lab/processes/listing-processes
```

You may read your own processes' folders, and not root's: the last lesson's `/proc` holds the answer, and *The /proc filesystem* shows where.

**`pidwait PATTERN`** takes the same options as `pgrep`, and waits until every process that matches has ended. **`time`** shows how long it waited:

```console runnable
$ sleep 3 &
[4] 23477
$ time pidwait -P $$ -x sleep

real	0m2.963s
user	0m0.000s
sys	0m0.003s
[4]+  Done                       sleep 3
```

**`-P $$ -x sleep`** waits for your shell's own `sleep`s, here the one just started, and it waited the 2.96 seconds that `sleep` had left. Bash reports the job done at the next prompt.

**Careful with several.** The `pidwait` here, from procps-ng 4.0.4, counts the news the kernel sends it, one piece for each process it waits for. A process that ends and is then cleaned up by its parent, which *Zombies and orphans* explains, sends two, so `pidwait` can stop when only half have ended. Three `sleep`s, of one, two and three seconds, show it:

```console runnable
$ sleep 1 & sleep 2 & sleep 3 &
[4] 23509
[5] 23510
[6] 23511
$ time pidwait -P $$ -x sleep; pgrep -c -P $$ -x sleep

real	0m1.844s
user	0m0.001s
sys	0m0.003s
[4]   Done                       sleep 1
[5]-  Done                       sleep 2
1
```

It returned after 1.8 seconds, as the second `sleep` ended, and `pgrep` still counts one `sleep` running. The bug is reported to procps, and a fix is waiting there. Until your machine's `pidwait` has it, a script that must wait for every match asks `pgrep` again until it finds none:

```sh
while pgrep -x backup.sh > /dev/null; do
  sleep 1
done
```

## `top`

`ps` prints one moment. **`top`** shows the machine and its busiest processes, and redraws them every few seconds. On its own it takes the whole screen. **`-b`**, batch mode, prints to standard output instead, and **`-n 1`** stops after one screen:

```console runnable
$ top -b -n 1 | head -n 12
top - 01:15:32 up 1 day, 15:40,  0 users,  load average: 0.41, 0.50, 0.47
Tasks:  12 total,   2 running,  10 sleeping,   0 stopped,   0 zombie
%Cpu(s):  9.8 us, 17.1 sy,  0.0 ni, 73.2 id,  0.0 wa,  0.0 hi,  0.0 si,  0.0 st
MiB Mem :   1972.6 total,     57.5 free,   1155.9 used,   1033.1 buff/cache
MiB Swap:   1024.0 total,      0.2 free,   1023.8 used.    816.7 avail Mem

    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
  23219 learner   20   0    2860   1524   1420 R  90.9   0.1   0:13.65 yes
      1 root      20   0     864    316    268 S   0.0   0.0   0:00.09 docker-+
      7 root      20   0    3160   1644   1508 S   0.0   0.1   0:01.07 sandbox+
  23121 learner   20   0    7352   6512   3428 S   0.0   0.3   0:00.08 bash
  23196 learner   20   0    5220   3372   3108 S   0.0   0.2   0:00.00 worker.+
```

The five lines at the top are the machine's:

1. **The time**, how long the machine has been **up**, the number of **users** logged in, none here, because no login opened the node's terminal, and the **load average**: the average number of processes running or waiting to run, or waiting for a disk, over the last 1, 5 and 15 minutes. On a machine with 4 processors, a load of 4 keeps them all busy. [[performance-and-capacity]] reads load in depth.
2. **Tasks**: the processes, counted by state. `zombie` is the count to watch.
3. **%Cpu(s)**, where the processors' time went: **`us`** user programs, **`sy`** the kernel, **`ni`** programs with a lowered priority, **`id`** idle, **`wa`** waiting for a disk, **`hi`** and **`si`** hardware and software interrupts, **`st`** stolen by the hypervisor from a virtual machine. Here `yes` keeps one processor of four busy, so a quarter is not idle: 73.2 `id`. More of that quarter is `sy` than `us`, 17.1 against 9.8, because each `y` it writes to `/dev/null` is a system call, and the time the kernel spends taking it counts as the kernel's.
4. **MiB Mem**: memory in mebibytes, total, free, used, and **buff/cache**, the kernel's cache of files, which it gives back when programs need it.
5. **MiB Swap**: swap space, and **avail Mem**, the memory programs could have without swapping. 57.5 MiB is free and 816.7 available: the cache gives most of itself back, so `avail Mem` is the number to read, not `free`. Here the swap is nearly full, 1023.8 of 1024.0 used, by something else on Docker's machine; [[performance-and-capacity]] reads what swapping costs.

The node is a container, so these lines describe Docker's whole virtual machine, not the node: its uptime, its memory, its processors.

The columns below:

- **`PR`** and **`NI`**, the priority and the nice value, which *Priorities* sets.
- **`VIRT`**, **`RES`** and **`SHR`**, in kibibytes: the virtual size, the resident size, which `ps` calls `RSS`, and the part of it shared with other processes.
- **`S`** the state, **`%CPU`** its share of one processor since the last screen, so a process with four threads at work can show 400, **`%MEM`** its share of memory, and **`TIME+`** its processor time to the hundredth of a second.

With no terminal to measure, batch mode lays its lines out in 80 columns, and a name too long for what is left ends in **`+`**: `docker-+` is `docker-init`, and `sandbox+` is `sandbox-dockerd`. **`-w 200`** widens the lines to 200 columns, and **`-c`** shows each whole command line instead of the name, which needs the room: `top -b -n 1 -c -w 200`.

**`-o %MEM`** sorts by another column, **`-u learner`** shows one user's, and **`-p PID`** only that process. On screen, `top` takes keys as it runs:

| Key | What it does |
|---|---|
| `P` | sort by processor use, the default |
| `M` | sort by memory |
| `u` | ask for a user, and show only theirs |
| `k` | ask for a PID and a signal, and send it |
| `r` | ask for a PID and a nice value, and renice it |
| `1` | a line for each processor in the `%Cpu` area |
| `c` | show the whole command line |
| `h` | help |
| `q` | quit |

Run it, and quit with **`q`**:

```console runnable
$ top
top - 01:15:35 up 1 day, 15:40,  0 users,  load average: 0.46, 0.51, 0.47
Tasks:  10 total,   2 running,   8 sleeping,   0 stopped,   0 zombie
%Cpu(s): 11.0 us, 17.7 sy,  0.0 ni, 71.1 id,  0.0 wa,  0.0 hi,  0.2 si,  0.0 st
MiB Mem :   1972.6 total,     59.4 free,   1153.9 used,   1033.1 buff/cache
MiB Swap:   1024.0 total,      0.2 free,   1023.8 used.    818.6 avail Mem

    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
  23219 learner   20   0    2860   1524   1420 R  99.7   0.1   0:16.92 yes
      1 root      20   0     864    316    268 S   0.0   0.0   0:00.09 docker-init
      7 root      20   0    3160   1644   1508 S   0.0   0.1   0:01.07 sandbox-dockerd
  23121 learner   20   0    7352   6512   3428 S   0.0   0.3   0:00.08 bash
  23196 learner   20   0    5220   3372   3108 S   0.0   0.2   0:00.00 worker.sh
  23207 learner   20   0    5800   3372   3108 S   0.0   0.2   0:00.00 worker.sh
  23553 learner   20   0    8484   4804   2760 R   0.0   0.2   0:00.00 top
  23564 root      20   0    3972   1364   1284 S   0.0   0.1   0:00.00 sleep
  23565 learner   20   0    4296   1684   1588 S   0.0   0.1   0:00.00 sleep
  23566 learner   20   0    4112   1644   1548 S   0.0   0.1   0:00.00 sleep
…
[6]+  Done                       sleep 3
```

The screen stays in the terminal when `top` quits. The `[6]+ Done` line under it is the last `sleep` from the three before, which ended while `top` ran.

## `htop`

**`htop`** is `top` made friendlier: it draws a meter for each processor and for memory, scrolls up, down and sideways, and takes the arrow keys and the mouse. Run it:

```console runnable
$ htop
```

Its screen, in a terminal 40 lines tall:

```text
    0[|                                                                   0.7%] Tasks: 9, 0 thr, 0 kthr; 4 running
    1[                                                                    0.0%] Load average: 0.50 0.52 0.48
    2[||||||||||||||||||||||||||||||||||||||||||||||||||||||||||||||||||100.0%] Uptime: 1 day, 15:40:39
    3[||||||                                                              6.6%]
  Mem[|||||||||||||||||||||||||||||||||||||||||||||||||||||||||||||1.04G/1.93G]
  Swp[|||||||||||||||||||||||||||||||||||||||||||||||||||||||||||||1002M/1024M]

  [Main] [I/O]
    PID USER       PRI  NI  VIRT   RES   SHR S  CPU%▽MEM%   TIME+  Command
  23219 learner     20   0  2860  1524  1420 R 100.3  0.1  0:20.51 yes
      1 root        20   0   864   316   268 S   0.0  0.0  0:00.09 /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
      7 root        20   0  3160  1644  1508 R   0.0  0.1  0:01.07 /bin/sh /usr/local/bin/sandbox-dockerd supervise
  23121 learner     20   0  7352  6512  3428 S   0.0  0.3  0:00.09 /usr/bin/bash -l
  23196 learner     20   0  5220  3372  3108 S   0.0  0.2  0:00.00 /bin/bash ./worker.sh alpha
  23207 learner     20   0  5800  3372  3108 S   0.0  0.2  0:00.00 /bin/bash ./worker.sh beta
  23577 learner     20   0  6492  3992  3024 R   0.0  0.2  0:00.00 htop
  23587 learner     20   0  3952  1644  1548 S   0.0  0.1  0:00.00 sleep 1
  23588 learner     20   0  4344  1628  1532 S   0.0  0.1  0:00.00 sleep 1
…
F1Help  F2Setup F3SearchF4FilterF5Tree  F6SortByF7Nice -F8Nice +F9Kill  F10Quit
```

- **The meters at the top**: one bar for each processor, numbered from 0, with its use in percent; processor 2 is full, because `yes` ran there at that moment. **`Mem`** and **`Swp`** are the memory and the swap in use against the total, 1.04G of 1.93G and 1002M of 1024M, Docker's machine again. **`Tasks: 9, 0 thr, 0 kthr; 4 running`** counts the processes, their extra threads, the kernel threads, none of which a container shows, and those running. Then the **`Load average`** and the **`Uptime`**.
- **`[Main]`** and **`[I/O]`** are two tabs: **Tab** moves between them, and `I/O` shows each process's disk reads and writes.
- **The columns** are `top`'s, with `PRI` for `PR`, and `Command` the whole command line. The **`▽`** after `CPU%` marks the column the list is sorted by, largest first; **F6** or a click on a header picks another.
- **The bar at the bottom** is the function keys: **F1** help, **F2** setup, to choose meters and columns, **F3** search, **F4** filter, **F5** the tree, **F6** sort by a column, **F7** and **F8** lower and raise the nice value, **F9** kill, which asks which signal, and **F10** quit. **`q`** quits too.

## `watch`

**`watch COMMAND`** runs a command every two seconds, and shows its output full screen, with the time at the top. **`-n 1`** runs it every second, and **`-d`** marks what changed since the last time:

```console runnable
$ watch -n 1 -d 'ps -o pid,stat,time,comm -C yes,worker.sh'
```

Its screen:

```text
Every 1.0s: ps -o pid,stat,time,comm -C yes,worker.sh                                                                            node1: Thu Oct 29 01:15:43 2026

    PID STAT     TIME COMMAND
  23196 S    00:00:00 worker.sh
  23207 S    00:00:00 worker.sh
  23219 R    00:00:24 yes
```

The top line is the interval, the command, the machine's name, `node1`, and the time. Each second `yes`'s `TIME` grows, and `-d` shows it in reverse video, which the text above cannot. Ctrl-C ends it. A quoted command runs through `sh -c`, so pipes and `;` work in it. **`-g`** makes `watch` end by itself the first time the output changes: `watch -g -n 5 'pgrep -c rsync'` returns when the count of `rsync`s does.

## Stop what you started

**`kill %1 %2 %3`** ends the three jobs, which *Jobs and sessions* shows in full:

```console runnable
$ kill %1 %2 %3
[1]   Terminated                 ./worker.sh alpha
[2]-  Terminated                 ./worker.sh beta
[3]+  Terminated                 yes > /dev/null
$ cd
```

## The commands in this lesson

| Command | What it does |
|---|---|
| `ps` | the processes on your terminal |
| `ps -ef` | every process, full format, UNIX style |
| `ps aux` | every process, user format, BSD style |
| `ps -e -o pid,stat,rss,comm` | every process, with those columns |
| `ps -o pid=,args= -C NAME` | the processes running `NAME`, with no header |
| `ps -p PID` / `-u USER` / `--ppid PID` | pick by PID, by user, by parent |
| `ps -e --sort=-rss` | sorted by memory, largest first |
| `ps -ef --forest` | with the tree drawn in |
| `pgrep PATTERN` | the PIDs whose name matches |
| `pgrep -a`, `-l`, `-c` | with the command line, with the name, or a count |
| `pgrep -f PATTERN` | match the whole command line |
| `pgrep -x`, `-u USER`, `-P PID`, `-n`, `-o` | exact name, user, parent, newest, oldest |
| `pidof NAME` | the PIDs running `NAME`; `-x` for scripts |
| `pwdx PID` | a process's current folder |
| `pidwait PATTERN` | wait until the matches have ended; for several, loop on `pgrep` |
| `top -b -n 1` | one screen of `top`, as text |
| `top` / `htop` | watch the machine; `q` quits |
| `watch -n 1 -d COMMAND` | run `COMMAND` every second, marking changes |

```quiz
id: lp-time
question: "In `ps`, a database server shows TIME 00:00:04, and it started three days ago. What does that say?"
options:
  - text: "It has used four seconds of processor time in three days: it is mostly asleep"
    correct: true
  - "It has been running for four seconds since it was last restarted"
  - "It answers each query in four seconds"
explain: "TIME is processor time, not time since it started. ELAPSED, or etime, is the time since it started."
```

```quiz
id: lp-rss
question: "Which column says how much memory a process is using now?"
options:
  - "VSZ"
  - text: "RSS"
    correct: true
  - "%CPU"
explain: "RSS, the resident set size, is the part of the process that is in memory. VSZ counts every mapping, used or not, and is often far larger."
```

```quiz
id: lp-pgrep-f
question: "`pgrep worker.sh` finds two scripts. How do you find only the one started as `./worker.sh beta`?"
options:
  - "`pgrep worker.sh beta`"
  - text: "`pgrep -f 'worker.sh beta'`"
    correct: true
  - "`pgrep -x beta`"
explain: "pgrep matches the process's name, which has no arguments. -f matches the whole command line, arguments and all."
```

```quiz
id: lp-pgrep-self
question: "A script, `watchdog.sh`, runs `pgrep -f dog` to see whether `dog` runs, and it always finds one. Why?"
options:
  - "pgrep always finds itself"
  - text: "The script's own command line, `bash ./watchdog.sh`, contains `dog`"
    correct: true
  - "-f matches the parent's name"
explain: "pgrep leaves itself out, not the script that runs it. Match the name exactly with pgrep -x dog, or anchor the pattern."
```

```quiz
id: lp-load
question: "top shows `load average: 6.10, 5.95, 6.02` on a machine with four processors. What does it say?"
options:
  - text: "For the last quarter of an hour, about six processes have been running or waiting, so two at a time wait"
    correct: true
  - "The processors are 6 % busy"
  - "Six users are logged in"
explain: "The load is the average count of processes running, ready to run or waiting for a disk, over 1, 5 and 15 minutes. Above the number of processors, some wait."
```

```mistakes
- **`TIME` read as how long a process has run.** It is processor time. The time since it started is `etime`.
- **`VSZ` read as memory used.** It counts every mapping. Read `RSS`, and remember shared libraries count in every process.
- **`pgrep NAME` with arguments in `NAME`.** The name has none. Use `-f` for the command line.
- **`pgrep -f` from a script whose own name matches.** It finds the script. Use `-x`, or a pattern the script's command line cannot match.
- **`ps aux | grep sshd`.** It finds the `grep` too, whose command line contains `sshd`. Use `pgrep -a sshd`.
- **Parsing `ps`'s headers and spacing.** Ask for the columns with `-o`, with `=` to drop the header.
- **`pidwait` trusted to wait for several processes.** Version 4.0.4 can return when half have ended. Loop until `pgrep` finds none.
- **`top` and `htop` in a script.** They take the screen and wait for keys. Use `top -b -n 1`, or `ps`.
```

## Practice

These tasks work in the node, in `~/lab/processes/listing-processes`. Each one's setup starts the processes it is about, in the background.

```task
id: lp-ports
title: Which server is on which port
goal: |
  Three `serve.sh` scripts are running, each started as `./serve.sh PORT`. Write `~/lab/processes/listing-processes/ports.sh`, a Bash script that prints a line for each `serve.sh` running when it runs: its PID and its port, with a space between, sorted by port. With servers on 8001, 8002 and 8003 it prints three lines like `5120 8001`.
setup: |
  mkdir -p /home/learner/lab/processes/listing-processes
  cd /home/learner/lab/processes/listing-processes
  pkill -u learner -x serve.sh; rm -f ports.sh
  printf '%s\n' '#!/bin/bash' '# serve.sh PORT: stands in for a server on PORT' 'while :; do sleep 1; done' > serve.sh
  chmod 755 serve.sh
  for p in 8002 8003 8001; do setsid -f ./serve.sh $p < /dev/null > /dev/null 2>&1; done
hints:
  - '`pgrep -a serve.sh` prints each one''s PID and command line, and the port is the command line''s last word.'
  - 'Or ask `ps` for exactly that: `ps -o pid=,args= -C serve.sh`. Then `awk ''{ print $1, $NF }''` and `sort -k2 -n`.'
checks:
  - name: it prints each server's PID and port, sorted by port
    run: |
      cd /home/learner/lab/processes/listing-processes
      want=$(for p in $(pgrep -u learner -x serve.sh); do echo "$p $(tr '\0' ' ' < /proc/$p/cmdline | awk '{ print $NF }')"; done | sort -k2 -n)
      got=$(bash ports.sh 2>&1)
      [ "$got" = "$want" ] && echo "matches the servers" || printf 'got:\n%s\nwant:\n%s\n' "$got" "$want"
    expect: matches the servers
  - name: with the 8002 server stopped, it prints the other two
    run: |
      cd /home/learner/lab/processes/listing-processes
      for p in $(pgrep -u learner -x serve.sh); do grep -q 8002 /proc/$p/cmdline && kill $p; done; sleep 0.5
      bash ports.sh 2>&1 | awk '{ print $2 }' | paste -sd' '
      setsid -f ./serve.sh 8002 < /dev/null > /dev/null 2>&1
    expect: 8001 8003
solution: |
  cd ~/lab/processes/listing-processes
  cat > ports.sh <<'EOF'
  #!/bin/bash
  # ports.sh: the PID and the port of each serve.sh running, by port
  ps -o pid=,args= -C serve.sh | awk '{ print $1, $NF }' | sort -k2 -n
  EOF
  chmod +x ports.sh
  ./ports.sh
```

```task
id: lp-biggest
title: The biggest process
goal: |
  Some processes use far more memory than others. The lab's batch jobs run as the account `analytics`, not as you. Write `~/lab/processes/listing-processes/biggest.sh`, a Bash script that prints the PID and the name of the process of user `analytics` that has the most memory resident, as `PID NAME` on one line.
setup: |
  mkdir -p /home/learner/lab/processes/listing-processes
  cd /home/learner/lab/processes/listing-processes
  rm -f biggest.sh
  id analytics > /dev/null 2>&1 || sudo useradd --system --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin analytics
  sudo pkill -u analytics -x indexer.sh; sudo pkill -u analytics -x cache-warm.sh
  sudo install -d -m 755 /opt/analytics
  printf '%s\n' '#!/bin/bash' '# indexer.sh: holds 60 MB' 'x=$(head -c 60000000 /dev/zero | tr "\0" a)' 'while :; do sleep 1; done' | sudo tee /opt/analytics/indexer.sh > /dev/null
  printf '%s\n' '#!/bin/bash' '# cache-warm.sh: holds 8 MB' 'x=$(head -c 8000000 /dev/zero | tr "\0" a)' 'while :; do sleep 1; done' | sudo tee /opt/analytics/cache-warm.sh > /dev/null
  sudo chmod 755 /opt/analytics/indexer.sh /opt/analytics/cache-warm.sh
  sudo -u analytics setsid -f /opt/analytics/indexer.sh < /dev/null > /dev/null 2>&1
  sudo -u analytics setsid -f /opt/analytics/cache-warm.sh < /dev/null > /dev/null 2>&1
  # wait until each is one process holding its memory
  for i in $(seq 100); do
    n=$(ps -u analytics -o rss=,comm= | awk '$2 == "indexer.sh" { a++; if ($1 > 55000) A++ } $2 == "cache-warm.sh" { b++; if ($1 > 7000) B++ } END { print a + 0, A + 0, b + 0, B + 0 }')
    [ "$n" = "1 1 1 1" ] && break; sleep 0.1
  done
hints:
  - '`-u` takes any user: `ps -u analytics -o pid=,comm= --sort=-rss` lists that account''s processes, the biggest first.'
  - '`head -n 1` keeps the first line.'
checks:
  - name: it names indexer.sh
    run: |
      cd /home/learner/lab/processes/listing-processes
      for i in $(seq 100); do
        n=$(ps -u analytics -o rss=,comm= | awk '$2 == "indexer.sh" { a++; if ($1 > 55000) A++ } $2 == "cache-warm.sh" { b++; if ($1 > 7000) B++ } END { print a + 0, A + 0, b + 0, B + 0 }')
        [ "$n" = "1 1 1 1" ] && break; sleep 0.1
      done
      set -- $(bash biggest.sh 2>&1)
      echo "$# words, $2, PID $([ "$1" = "$(pgrep -u analytics -x indexer.sh)" ] && echo right || echo "$1 wrong")"
      [ "$2" = indexer.sh ] || ps -u analytics -o rss=,comm= --sort=-rss | head -n 3
    expect: 2 words, indexer.sh, PID right
  - name: with indexer.sh stopped, it names cache-warm.sh
    run: |
      cd /home/learner/lab/processes/listing-processes
      sudo pkill -u analytics -x indexer.sh
      for i in $(seq 50); do pgrep -u analytics -x indexer.sh > /dev/null || break; sleep 0.1; done
      bash biggest.sh 2>&1 | awk '{ print $2 }'
      sudo -u analytics setsid -f /opt/analytics/indexer.sh < /dev/null > /dev/null 2>&1
    expect: cache-warm.sh
solution: |
  cd ~/lab/processes/listing-processes
  cat > biggest.sh <<'EOF'
  #!/bin/bash
  # biggest.sh: the PID and the name of the analytics account's process with the most memory resident
  ps -u analytics -o pid=,comm= --sort=-rss | head -n 1 | awk '{ print $1, $2 }'
  EOF
  chmod +x biggest.sh
  ./biggest.sh
```

```task
id: lp-after-backup
title: Wait for the backups
goal: |
  `./backup.sh SECONDS` runs a backup that takes SECONDS. Write `~/lab/processes/listing-processes/after-backup.sh`, a Bash script that waits until no `backup.sh` is running, then prints `backups done`. It returns at once when none runs. It must not find itself: its own command line contains `backup.sh` too. And it must wait for every one, however many run.
setup: |
  mkdir -p /home/learner/lab/processes/listing-processes
  cd /home/learner/lab/processes/listing-processes
  pkill -u learner -x backup.sh; rm -f after-backup.sh
  printf '%s\n' '#!/bin/bash' '# backup.sh SECONDS: a backup that takes SECONDS' 'sleep "$1"' > backup.sh
  chmod 755 backup.sh
hints:
  - '`pidwait` alone can return when half the backups have ended. Loop while `pgrep` still finds one.'
  - '`pgrep` exits with status 0 when something matches, so `while pgrep … > /dev/null; do sleep 1; done` waits until nothing does.'
  - 'Match the name exactly, with `-x backup.sh`: the name of `bash ./after-backup.sh` is `bash`, but its command line holds `backup.sh`.'
checks:
  - name: with backups of 2 and 4 seconds running, it waits for both
    run: |
      cd /home/learner/lab/processes/listing-processes
      setsid -f ./backup.sh 2 < /dev/null > /dev/null 2>&1
      setsid -f ./backup.sh 4 < /dev/null > /dev/null 2>&1
      sleep 0.3
      s=$(date +%s)
      out=$(timeout 15 bash after-backup.sh 2>&1)
      e=$(date +%s)
      echo "$out"
      echo "$(pgrep -c -u learner -x backup.sh) still running"
      [ $((e - s)) -le 6 ] && echo "returned in time" || echo "returned after $((e - s)) s"
    expect: |
      backups done
      0 still running
      returned in time
  - name: with none running, it returns at once
    run: |
      cd /home/learner/lab/processes/listing-processes
      pkill -u learner -x backup.sh; sleep 0.2
      s=$(date +%s)
      timeout 15 bash after-backup.sh 2>&1
      e=$(date +%s)
      [ $((e - s)) -le 1 ] && echo "at once" || echo "after $((e - s)) s"
    expect: |
      backups done
      at once
solution: |
  cd ~/lab/processes/listing-processes
  cat > after-backup.sh <<'EOF'
  #!/bin/bash
  # after-backup.sh: waits until no backup.sh runs
  while pgrep -x backup.sh > /dev/null; do
    sleep 1
  done
  echo "backups done"
  EOF
  chmod +x after-backup.sh
```
