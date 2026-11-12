---
id: load-and-pressure
title: "Load and pressure"
summary: "The first two readings when a machine feels slow: what the three load average numbers count and how to read them against the number of CPUs, why Linux counts more than CPU in them, and how the pressure files say how much time work actually lost."
minutes: 30
objectives:
  - Say which four resources to check, and what utilisation, saturation and errors mean for each
  - Read the load average with `uptime`, `w` and `/proc/loadavg`, and judge it against `nproc`
  - Say why a Linux load average can be high with idle CPUs
  - Read CPU, memory and I/O pressure from `/proc/pressure`, and say what `some` and `full` mean
sources:
  - title: "uptime(1)"
    url: https://man7.org/linux/man-pages/man1/uptime.1.html
  - title: "w(1)"
    url: https://man7.org/linux/man-pages/man1/w.1.html
  - title: "proc_loadavg(5)"
    url: https://man7.org/linux/man-pages/man5/proc_loadavg.5.html
  - title: "PSI: Pressure Stall Information"
    url: https://docs.kernel.org/accounting/psi.html
resources:
  - title: "The USE Method"
    url: https://www.brendangregg.com/usemethod.html
    kind: article
    note: "The checklist this module is built on, by the person who named it."
  - title: "Linux Load Averages: Solving the Mystery"
    url: https://www.brendangregg.com/blog/2017-08-08/linux-load-averages.html
    kind: article
    note: "Why Linux counts tasks waiting on disks, traced back to a patch from 1993."
---

## Where to look first

"The machine is slow" is not something you can fix. It becomes something you can fix once you know which resource ran out, and a machine has only a few: CPU, memory, disk and network. For each one, ask three questions. This checklist is called the **USE method**, and this module follows it:

```figure use-method
A table of four rows and three columns. The rows are CPU, memory, disk and network. The columns are utilisation, how busy the resource is; saturation, how much work is queued for it; and errors. For CPU, utilisation comes from mpstat and top, saturation from the load average, the r column of vmstat and CPU pressure, and errors are rare. For memory, utilisation comes from free, saturation from the si and so columns of vmstat and memory pressure, and errors from the OOM killer in the kernel log. For disk, utilisation comes from the percent util column of iostat, saturation from aqu-sz and I/O pressure, and errors from the kernel log and smartctl. For network, utilisation comes from sar -n DEV, saturation from retransmits and drops in ss and nstat, and errors from ip -s link.
```

| Word | Means | Example |
| --- | --- | --- |
| **Utilisation** | How much of the time the resource was busy | A disk busy for 90% of the last second |
| **Saturation** | How much work is waiting because it is busy | 12 requests queued behind that disk |
| **Errors** | How many things failed | 3 read errors in the kernel's log |

Saturation is what people feel. A disk at 90% with nothing queued is doing its job; the same disk with a queue makes everything wait. This lesson is the quick reading across the whole machine, and the next three go through CPU, memory and disk in turn. Network has its own modules, and `sar` in the fifth lesson reads all four over time.

## The load average

The first command to type on a slow machine is one word:

```console runnable
$ uptime
 06:07:43 up 2 days,  3:59,  0 users,  load average: 0.34, 0.29, 0.26
```

It gives the time, how long the machine has been up, how many users are logged in, and three numbers. Those are the **load average**: roughly how many tasks wanted to run, averaged over the last **1, 5 and 15 minutes**.

Read them left to right and they tell you which way things are going:

| Reading | Means |
| --- | --- |
| `8.00, 2.00, 0.50` | Just got busy: the last minute is far above the last 15 |
| `0.50, 2.00, 8.00` | Was busy, and is calming down |
| `4.00, 4.00, 4.00` | Steady for at least 15 minutes |

They are not plain averages. Each one decays exponentially, so an idle machine's 1-minute number falls away over a few minutes rather than dropping to nothing after 60 seconds.

A number on its own says nothing, as a load of 4 means something different on different machines. Compare it with how many CPUs there are:

```console runnable
$ nproc
4

$ nproc --all
4

$ taskset -c 0 nproc
1
```

`nproc` says how many CPUs this process may use, so pinning it to one with `taskset` makes it say 1. `--all` says how many the machine has, whatever the process is allowed. On this machine, a load of 4 means every CPU had about one task, with none left over. Above it, tasks are queueing:

| Load, on 4 CPUs | Means |
| --- | --- |
| 1 | About a quarter of the machine in use |
| 4 | Fully used, with nothing waiting |
| 12 | Each CPU has one task running and two waiting |

`w` prints the same top line, then who is logged in and what they are running:

```console runnable
$ w
 06:07:43 up 2 days,  3:59,  0 users,  load average: 0.34, 0.29, 0.26
USER     TTY      FROM             LOGIN@   IDLE   JCPU   PCPU  WHAT
```

Nobody logged in through `login` or `sshd` here, so its list is empty. On a shared server, it looks like this:

```console
$ w
 10:15:02 up 21 days,  3:12,  2 users,  load average: 0.41, 0.33, 0.30
USER     TTY      FROM             LOGIN@   IDLE   JCPU   PCPU  WHAT
ada      pts/0    203.0.113.7      09:58    3.00s  0.05s  0.01s w
lin      pts/1    198.51.100.20    08:44    1:02m  1:14m  1:13m python3 train.py
```

| Column | Means |
| --- | --- |
| `IDLE` | How long since that terminal saw any typing |
| `JCPU` | CPU time used by every process on that terminal, finished ones included |
| `PCPU` | CPU time used by the program named under `WHAT` |

The second person above has a program that has been running for over an hour with nobody typing. That is often the first clue: `w` answers "who is doing this" before you have looked at a single process.

Both commands read the same file:

```console runnable
$ cat /proc/loadavg
0.34 0.29 0.26 1/458 43914
```

The first three are the load averages. The fourth, `running/total`, is how many tasks can run at this moment against how many exist on the whole machine, and the last is the most recent PID handed out.

## Making some load

Eight busy programs on this four-CPU machine should push the load towards 8. Each one is a loop that never waits, and each stops itself after 25 seconds:

```console runnable
$ (for i in 1 2 3 4 5 6 7 8; do timeout 25 sh -c 'while :; do :; done' & done)

$ sleep 20

$ cat /proc/loadavg
2.52 0.79 0.43 9/474 44000
```

The 1-minute number has climbed fast, and the 15-minute number has barely moved. It will not reach 8 in only 20 seconds, as the average needs about a minute to catch up with what is happening, which is why it is a poor measure of "right now".

Other things run on this machine too, so your numbers will differ from these. The direction will not.

## Load is not only CPU

On most Unix systems, the load average counts tasks that are running or waiting for a CPU. Linux counts one more kind: tasks in **uninterruptible sleep**, the `D` state, which is what a process is in while it waits for a disk. So a Linux machine can show a load of 30 with its CPUs nearly idle, because 30 programs are stuck behind a dying disk or a dead NFS server.

This reading finds them:

```console runnable
$ ps -eo stat,comm | awk '$1 ~ /^D/' | wc -l
0
```

Usually that is 0, or a few for a moment. When the load is high and this number is too, the problem is not CPU, so stop looking at CPU. The disk lesson comes back to this.

It also means two machines with the same load can be in quite different trouble, and the load cannot tell you which. That is what pressure files are for.

## Pressure

Since kernel 4.20, Linux measures directly how much time work lost by waiting for each resource. It's called **pressure stall information** (PSI), and it is three files:

```console runnable
$ cat /proc/pressure/cpu
some avg10=73.23 avg60=27.89 avg300=14.79 total=16247986483
full avg10=0.00 avg60=0.00 avg300=0.00 total=0

$ cat /proc/pressure/memory
some avg10=0.00 avg60=0.03 avg300=0.08 total=167921053
full avg10=0.00 avg60=0.02 avg300=0.06 total=126747683

$ cat /proc/pressure/io
some avg10=0.09 avg60=0.03 avg300=0.02 total=1842991611
full avg10=0.00 avg60=0.00 avg300=0.00 total=1678036105
```

Each line says how much of the time tasks were stalled:

| Field | Means |
| --- | --- |
| `some` | At least one task was stalled while others ran. Something got slower |
| `full` | **Every** task that had work to do was stalled at once. The machine got nothing done |
| `avg10`, `avg60`, `avg300` | The share of time, as a percentage, over the last 10, 60 and 300 seconds |
| `total` | All the time ever lost, in microseconds |

So `some avg60=25.00` means that for a quarter of the last minute at least one task could have been running and had to wait. `full avg10=40.00` on memory means that for 40% of the last ten seconds, nothing on the machine could run because everything was waiting for memory to be freed. That machine is thrashing.

`full` on the CPU file means little for a whole machine, since a CPU that is running something is getting something done, and it reads zero here. Look at `some` there.

Watch CPU pressure rise with the same eight loops, using `total` as well, since it never decays:

```console runnable
$ awk '/some/ { print $5 }' /proc/pressure/cpu
total=16248426715

$ (for i in 1 2 3 4 5 6 7 8; do timeout 12 sh -c 'while :; do :; done' & done)

$ sleep 10

$ cat /proc/pressure/cpu
some avg10=77.05 avg60=35.98 avg300=17.02 total=16256786483
full avg10=0.00 avg60=0.00 avg300=0.00 total=0

$ awk '/some/ { print $5 }' /proc/pressure/cpu
total=16256863811
```

Eight loops are more than this machine can run at once, so some of them are always waiting. So `avg10` jumps, and `total` grows by close to a million for every second somebody was waiting. The load average would have told you "load is rising", and this tells you "work lost this much time".

`avg10` reacts in seconds. That makes it what you want for a question like "is this machine struggling right now?", and for a program that sheds work when it is. A web service can stop accepting requests when `some avg10` is high, long before anything times out.

## Pressure for one group

Each cgroup has the same files, covering only the processes inside it:

```console runnable
$ cat /sys/fs/cgroup/cpu.pressure
some avg10=76.25 avg60=33.30 avg300=8.39 total=27693759
full avg10=47.29 avg60=20.06 avg300=5.03 total=16768810

$ cat /sys/fs/cgroup/memory.pressure
some avg10=0.00 avg60=0.00 avg300=0.00 total=498158
full avg10=0.00 avg60=0.00 avg300=0.00 total=497681

$ cat /sys/fs/cgroup/io.pressure
some avg10=0.00 avg60=0.00 avg300=0.00 total=871549
full avg10=0.00 avg60=0.00 avg300=0.00 total=854056
```

This is how you tell "the machine is short of memory" from "this one service is at its memory limit". Everything in this lesson's terminal lives in a cgroup, so its `total` is far smaller than the whole machine's. `full` means something on the CPU file here, as it didn't for the whole machine: every task in this group was waiting, while the CPUs were busy elsewhere or the group had used its allowance. Under systemd, each service has its own folder, so `/sys/fs/cgroup/system.slice/nginx.service/memory.pressure` is that one service. The services module goes through the folders.

## A picture of the load

`tload` draws the load average as a graph across the terminal, and redraws as it changes. Leave it with Ctrl-C. It takes the seconds between readings:

```console
$ tload -d 5
```

It's rarely used now, as most people want numbers, but it's there on nearly any machine, as it comes with the same package as `uptime`.

## The commands

| Command | What it does |
| --- | --- |
| `uptime` | The time, how long it has been up, users, and the load average |
| `w` | That line, then who is logged in and what they are running |
| `cat /proc/loadavg` | The load average, running tasks, and the last PID |
| `nproc` | How many CPUs this process may use |
| `nproc --all` | How many the machine has |
| `taskset -c 0 CMD` | Run a program on CPU 0 only |
| `ps -eo stat,comm` | Every process's state, to count the `D`s |
| `cat /proc/pressure/cpu` | How much time work lost waiting for CPU; also `memory` and `io` |
| `cat /sys/fs/cgroup/GROUP/cpu.pressure` | The same for one cgroup |
| `tload -d 5` | A graph of the load |

```quiz
id: lp-numbers
question: "`uptime` ends `load average: 0.40, 3.10, 7.90`. What happened?"
options:
  - "The machine is getting busier"
  - text: "It was very busy, and has been calming down: the last minute is well below the last 15"
    correct: true
  - "It's steady"
  - "One of the CPUs failed"
explain: "The numbers go 1, 5, 15 minutes. A low left and a high right means the work has stopped or is stopping."
```

```quiz
id: lp-cpus
question: "A machine has a load of 8. Is that a problem?"
options:
  - "Yes, anything above 1 is a problem"
  - "No, a load is never a problem"
  - text: "It depends on the number of CPUs: on 64 CPUs it's light, and on 2 CPUs it means a long queue"
    correct: true
  - "Yes, unless it has swap"
explain: "Load counts tasks, and each CPU runs one at a time. Divide by `nproc --all` to get a number you can judge."
```

```quiz
id: lp-idle
question: "A Linux machine shows a load of 30, and `top` says the CPUs are 95% idle. What's the likely cause?"
options:
  - "`top` is broken"
  - text: "Tasks are stuck in uninterruptible sleep, usually waiting for a disk or NFS, and Linux counts them in the load"
    correct: true
  - "The load average is out of date"
  - "The machine has too much memory"
explain: "Linux counts `D` state tasks as well. Count them with `ps -eo stat,comm`, then look at the disks."
```

```quiz
id: lp-full
question: "What's the difference between `some` and `full` in `/proc/pressure/memory`?"
options:
  - "`some` covers one process, and `full` covers all of them"
  - text: "`some` means at least one task was stalled while others ran; `full` means every task with work to do was stalled at once"
    correct: true
  - "`full` means memory is completely used"
  - "`some` is the last 10 seconds, and `full` is the last 300"
explain: "`some` means slower, and `full` means no work at all was done for that share of the time."
```

```quiz
id: lp-avg
question: "`/proc/pressure/io` says `some avg10=35.00 avg60=4.00 avg300=1.00`. What does it mean?"
options:
  - text: "For about a third of the last ten seconds, some task was waiting on I/O. It's recent, as the longer averages are low"
    correct: true
  - "35 tasks are waiting on the disk"
  - "The disk is 35% full"
  - "Over the last 5 minutes I/O got worse"
explain: "These are shares of time, not counts, and the three windows work like the load's: short high with long low means it just started."
```

```mistakes
- **Reading a load with no CPU count.** A load of 8 is busy on 4 CPUs and quiet on 64. Divide by `nproc --all` first.
- **Assuming load means CPU.** On Linux it also counts tasks in `D` state, so a high load with idle CPUs points at disks.
- **Using the load average for "right now".** Even the 1-minute number lags by tens of seconds. `avg10` in `/proc/pressure/` is better.
- **Reading `some` as a count.** `avg10=35.00` is 35% of the time, not 35 tasks.
- **Fixing the machine before asking `w`.** Someone's job may be the cause, and asking them is quicker.
- **Checking only the whole machine.** A service at its own memory limit shows pressure in its cgroup while the machine looks fine.
```

## Practice

Two tasks. The first works out a load per CPU, and the second reads three files saved from a machine in trouble.

```task
id: lp-per-cpu
title: Load per CPU
goal: |
  Write a script, `/home/learner/perload.sh`, that prints the 1-minute load average divided by the number of CPUs this process may use, with two digits after the point.

  It takes one optional argument, a file in the same format as `/proc/loadavg`, and it reads `/proc/loadavg` when it's given none. So a file holding `2.50 1.00 0.50 1/100 200`, run on two CPUs, prints `1.25`.
setup: |
  rm -f /home/learner/perload.sh
hints:
  - '`nproc` gives the number of CPUs, and it respects `taskset`.'
  - '`awk` can do the sum, with `printf "%.2f\n", $1 / n`.'
  - '`${1:-/proc/loadavg}` picks the argument, or the file when there is none.'
checks:
  - name: the script exists
    run: |
      test -s /home/learner/perload.sh && echo yes
    expect: |
      yes
  - name: a file, on two CPUs
    run: |
      printf '2.50 1.00 0.50 1/100 200\n' > /home/learner/.la1
      taskset -c 0,1 sh /home/learner/perload.sh /home/learner/.la1
    expect: |
      1.25
  - name: a file, on one CPU
    run: |
      printf '0.75 1.00 0.50 1/100 200\n' > /home/learner/.la2
      taskset -c 0 sh /home/learner/perload.sh /home/learner/.la2
    expect: |
      0.75
  - name: no argument reads the real load
    run: |
      sh /home/learner/perload.sh | grep -Ec '^[0-9]+\.[0-9][0-9]$'
    expect: |
      1
solution: |
  printf '%s\n' 'n=$(nproc)' "awk -v n=\"\$n\" '{ printf \"%.2f\\n\", \$1 / n }' \"\${1:-/proc/loadavg}\"" > /home/learner/perload.sh
```

```task
id: lp-psi
title: Which resource is short?
goal: |
  `/home/learner/psi/` holds three files saved from a slow machine: `cpu`, `memory` and `io`. Read them, and write `/home/learner/psi/verdict.txt`, with three lines:

  1. The name of the file with the highest `some avg60`.
  2. That value, as the file writes it.
  3. The name of the file with the highest `full avg60`.
setup: |
  mkdir -p /home/learner/psi
  printf '%s\n' 'some avg10=11.20 avg60=9.05 avg300=8.40 total=91824711' 'full avg10=0.00 avg60=0.00 avg300=0.00 total=0' > /home/learner/psi/cpu
  printf '%s\n' 'some avg10=58.31 avg60=47.62 avg300=31.09 total=481192883' 'full avg10=41.77 avg60=33.18 avg300=19.25 total=312004117' > /home/learner/psi/memory
  printf '%s\n' 'some avg10=62.08 avg60=51.44 avg300=30.70 total=520198124' 'full avg10=20.15 avg60=16.92 avg300=8.33 total=174003288' > /home/learner/psi/io
  rm -f /home/learner/psi/verdict.txt
hints:
  - '`grep some /home/learner/psi/*` shows the three lines to compare.'
  - 'The highest `some` and the highest `full` are not in the same file.'
checks:
  - name: the answers
    run: |
      cat /home/learner/psi/verdict.txt
    expect: |
      io
      51.44
      memory
solution: |
  printf '%s\n' io 51.44 memory > /home/learner/psi/verdict.txt
```
