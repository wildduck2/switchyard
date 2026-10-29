---
id: transient-units-and-resources
title: Transient units and resource control
summary: "Every process systemd runs is in a cgroup of its unit: the tree with systemd-cgls, the files behind it in /sys/fs/cgroup, use with systemd-cgtop, commands run as units on the spot with systemd-run, limits on memory, CPU and processes, and slices that put several units under one limit."
minutes: 50
objectives:
  - Read the cgroup tree with `systemd-cgls`, and say what slices, scopes and services are in it
  - Find a process's unit from `/proc/PID/cgroup` or `systemctl status PID`, and read a unit's use in `/sys/fs/cgroup` and with `systemd-cgtop`
  - Run a command as a transient service or scope with `systemd-run`, wait for it with `--wait`, and read its output with `--pipe`
  - Limit a unit with `MemoryMax=`, `CPUQuota=` and `TasksMax=`, and read what each limit does when it is reached
  - Change a limit on a running unit with `systemctl set-property`
  - Put several units under one limit with a slice
sources:
  - title: "systemd-run(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-run.1.html
  - title: "systemd.resource-control(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.resource-control.5.html
  - title: "systemd.slice(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.slice.5.html
  - title: "systemd.scope(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.scope.5.html
  - title: "systemd-cgls(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-cgls.1.html
  - title: "systemd-cgtop(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-cgtop.1.html
  - title: "Control Group v2"
    url: https://docs.kernel.org/admin-guide/cgroup-v2.html
  - title: "LPIC-1 objective 107.2: Automate system administration tasks by scheduling jobs"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "Control Group APIs and Delegation"
    url: https://systemd.io/CGROUP_DELEGATION/
    kind: docs
    note: "How systemd lays out the cgroup tree in slices, scopes and services, and which parts of it a program may change itself."
---

## Every process is in a cgroup

A **cgroup**, a control group, is a group of processes the kernel counts and limits together: their memory, their CPU time, how many there are. systemd makes one for each unit that runs processes, and puts the unit's processes in it, so a service and everything it starts stay together. A process's cgroup is in `/proc/PID/cgroup`, and `self` is the process that reads it:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/systemd/transient-units-and-resources; cd ~/lab/systemd/transient-units-and-resources

$ cat /proc/self/cgroup
0::/user.slice/user-1000.slice/session-c1.scope
```

`0::` is the one tree of cgroup version 2, and the rest is the path in it. **`systemd-cgls`** prints the whole tree:

```console runnable
$ systemd-cgls --no-pager
CGroup /:
-.slice
├─user.slice
│ └─user-1000.slice
│   ├─user@1000.service …
│   │ └─init.scope
│   │   ├─68 /usr/lib/systemd/systemd --user
│   │   └─70 (sd-pam)
│   └─session-c1.scope
│     ├─ 64 /usr/bin/bash -l
│     ├─ 86 (sd-pam)
│     └─139 systemd-cgls --no-pager
├─init.scope
│ └─1 /usr/lib/systemd/systemd
└─system.slice
  ├─systemd-networkd.service
  │ └─35 /usr/lib/systemd/systemd-networkd
  ├─systemd-journald.service
  │ └─22 /usr/lib/systemd/systemd-journald
  ├─console-getty.service
  │ └─61 /usr/sbin/agetty --noreset --noclear --issue-file=/etc/issue:/etc/issue.d:/run/issue.d:/usr/lib/issue.d --keep-baud 115200,57600,38400,9600 - xterm-25…
  ├─dbus.service
  │ └─51 @dbus-daemon --system --address=systemd: --nofork --nopidfile --systemd-activation --syslog-only
  └─systemd-logind.service
    └─52 /usr/lib/systemd/systemd-logind
```

Three kinds of unit make the tree:

- **A slice**, `.slice`, is a group of units, and holds no process itself. `-.slice` is the root, **`system.slice`** holds the system's services, and **`user.slice`** the users, a slice each, `user-1000.slice` for UID 1000. A dash in a slice's name is a level: `user-1000.slice` is in `user.slice`.
- **A service** is a process systemd started itself, and what it starts in turn.
- **A scope**, `.scope`, is processes someone else started, which systemd was asked to group. logind made **`session-c1.scope`** for this login, with the shell and what it runs; **`init.scope`** is PID 1.

`user@1000.service` is the user's own service manager, `systemd --user`, which runs the user's services as PID 1 runs the system's. **`(sd-pam)`**, in the session and beside `systemd --user`, is the process that closes the login with PAM when the shell ends. The `…` after `user@1000.service` marks a cgroup systemd has **delegated**, `Delegate=yes`: handed to the user's manager to arrange below as it likes. At the end of the `agetty` line, `…` cuts the line at the terminal's width.

```figure cgroup-tree
The cgroup tree as systemd lays it out. The root slice holds init.scope, PID 1; system.slice, with a cgroup for each service; and user.slice, with a slice for each user, in which the login session is a scope and the user's service manager a service. A slice holds units, and only scopes and services hold processes.
```

## The files behind the tree

The tree is a filesystem, in **`/sys/fs/cgroup`**: a folder for each cgroup, with files that read its use and set its limits.

```console runnable
$ cat /sys/fs/cgroup/cgroup.controllers
cpuset cpu io memory pids

$ cd /sys/fs/cgroup/system.slice/systemd-journald.service; grep -H . cgroup.procs memory.current memory.max pids.current; cd - > /dev/null
cgroup.procs:22
memory.current:6590464
memory.max:max
pids.current:1
```

- **`cgroup.controllers`**: the kinds of resource the kernel controls here, CPU, memory, I/O, the number of processes (`pids`), and which CPUs and memory nodes (`cpuset`).
- **`cgroup.procs`**: the PIDs in the cgroup.
- **`memory.current`**: the memory its processes use now, in bytes, and **`memory.max`** the most they may, `max` for no limit.
- **`pids.current`**: how many processes and threads there are.

systemd writes these files, and they are its business: a limit goes in a unit, below, and systemd writes it here. **`systemctl status PID`** goes the other way, from a process to its unit:

```console runnable
$ systemctl status 22 | head -n 3
● systemd-journald.service - Journal Service
     Loaded: loaded (/usr/lib/systemd/system/systemd-journald.service; static)
    Drop-In: /usr/lib/systemd/system/systemd-journald.service.d
```

## Use, live: systemd-cgtop

**`systemd-cgtop`** is `top` for cgroups: the processes, CPU, memory and I/O of each, the busiest first. **`-b`** prints it as text and **`-n 1`** once, where it would otherwise fill the screen and update. It pads each line to the terminal's width, and **`COLUMNS=100`** in front sets a narrower one, as it does for most programs that fill the width:

```console runnable
$ COLUMNS=100 systemd-cgtop -b -n 1
CGroup                                                       Tasks   %CPU   Memory  Input/s Output/s
/                                                               11      -    26.1M        -        -
dev-hugepages.mount                                              -      -      16K        -        -
init.scope                                                       1      -     1.2M        -        -
system.slice                                                     5      -    13.4M        -        -
system.slice/console-getty.service                               1      -     272K        -        -
system.slice/dbus.service                                        1      -     768K        -        -
system.slice/run-p62-i1411481.service                            -      -     1.6M        -        -
system.slice/systemd-journald.service                            1      -     6.2M        -        -
system.slice/systemd-logind.service                              1      -     1.4M        -        -
system.slice/systemd-networkd.service                            1      -     1.7M        -        -
user.slice                                                       5      -     8.3M        -        -
user.slice/user-1000.slice                                       5      -     8.3M        -        -
user.slice/user-1000.slice/session-c1.scope                      3      -       4M        -        -
user.slice/user-1000.slice/user@1000.service                     2      -     4.3M        -        -
```

- A slice counts everything in it: `/` is the whole machine.
- `%CPU` needs two readings to compare, so the first print has none, and the lines are in the order of their paths. **`-d 1 -n 2`** prints twice, a second apart, and the second has it, as below.
- `systemd-cgls` leaves out an empty cgroup, and `systemd-cgtop` does not. `dev-hugepages.mount` is where the mount of `/dev/hugepages` ran, and the `run-p…-i….service` is where `lab` started your shell: logging in moved the shell to `session-c1.scope`. The memory they still count is files they read, which the kernel keeps in memory.

## A command as a unit: systemd-run

**`systemd-run`** runs a command as a unit made on the spot, a **transient** unit: no file to write, and it is gone when it stops. **`--unit=`** names it:

```console runnable
$ sudo systemd-run --unit=nap sleep 300
Running as unit: nap.service; invocation ID: 292a4b35d45c4576b55ad412a3724a9d

$ systemctl status nap | head -n 11
● nap.service - [systemd-run] /usr/bin/sleep 300
     Loaded: loaded (/run/systemd/transient/nap.service; transient)
  Transient: yes
     Active: active (running) since Thu 2026-10-29 15:43:43 UTC; 144ms ago
 Invocation: 292a4b35d45c4576b55ad412a3724a9d
   Main PID: 195 (sleep)
      Tasks: 1 (limit: 2364)
     Memory: 168K (peak: 1.7M)
        CPU: 2ms
     CGroup: /system.slice/nap.service
             └─195 /usr/bin/sleep 300

$ systemctl cat nap
# /run/systemd/transient/nap.service
# This is a transient unit file, created programmatically via the systemd API. Do not edit.
[Unit]
Description=[systemd-run] /usr/bin/sleep 300

[Service]
ExecStart=
ExecStart="/usr/bin/sleep" "300"
```

- **`Transient: yes`**, and the file is in `/run/systemd/transient`, which systemd wrote from what `systemd-run` asked for. `/run` is gone at the next boot, and so is the unit.
- The service runs with nothing of the shell that started it: PID 1's environment, `/` as its folder, root, and a cgroup of its own. A logout does not stop it.
- `sleep` became `/usr/bin/sleep`: `systemd-run` looks the command up in `PATH`, since `ExecStart=` needs a full path.

```console runnable
$ sudo systemctl stop nap

$ systemctl status nap
Unit nap.service could not be found.

$ ls /run/systemd/transient/
run-p62-i1411481.service  session-c1.scope
```

Stopped, the unit is gone. The two files left are your login: `lab` started your shell with `systemd-run` as well, as the `run-p…-i….service`, and logind made `session-c1.scope` when it logged in. A scope is always transient: systemd makes one when a program asks, and there is no unit file to start one from.

**`--wait`** waits for the command to end, and **`--pipe`** connects its input and output to the terminal, so a command runs as a unit and answers here. **`--quiet`** leaves out the `Running as unit` line:

```console runnable
$ sudo systemd-run --wait --pipe --quiet sh -c 'echo "I am $(id -un) in $(cut -d: -f3 /proc/self/cgroup)"'
I am root in /system.slice/run-p266-i1411732.service

$ sudo systemd-run --uid=learner --wait --pipe --quiet id -un
learner

$ sudo systemd-run --wait false; echo "exit status $?"
Running as unit: run-p304-i1411770.service; invocation ID: 8ae85588b7df4aba9b807df7f545af32
          Finished with result: exit-code
Main processes terminated with: code=exited, status=1/FAILURE
               Service runtime: 18ms
             CPU time consumed: 2ms
                   Memory peak: 1.9M (swap: 0B)
exit status 1
```

- With no `--unit=`, systemd names it `run-p…-i….service`.
- **`--uid=`** runs it as that user, as `User=` in a unit.
- **`--wait`** alone prints how it ended, and exits with the command's status.

**`--scope`** makes a scope in place of a service: the command runs here, as a child of `systemd-run` in this terminal, and systemd puts it in a cgroup of its own:

```console runnable
$ sudo systemd-run --scope --quiet cat /proc/self/cgroup
0::/system.slice/run-p320-i1411787.scope
```

A scope is for a command that must stay in the terminal, an editor or a build, and still get its own cgroup and limits. It ends with the terminal; a service runs on.

## Limits

A limit is a property of the unit: a line in its file or a drop-in, **`-p`** on `systemd-run`, or `systemctl set-property` on a running unit, as *Overrides and drop-ins* did. systemd writes it to the cgroup's files, and the kernel holds the processes to it.

### Memory

**`MemoryMax=`** is the most memory the unit's processes may use together. A Python program that takes 10 MB more every 0.2 seconds, held to 50 MB:

```console runnable
$ sudo systemd-run --unit=hog -p MemoryMax=50M -p MemorySwapMax=0 python3 -c 'import time; b = bytearray(); [b.extend(bytes(10 * 2**20)) or time.sleep(0.2) for _ in range(30)]'
Running as unit: hog.service; invocation ID: 1b4fb3eb7579478c8959a8b0efcb8c37

$ sleep 3; systemctl status hog | grep -e Active: -e 'Mem peak:'
     Active: failed (Result: oom-kill) since Thu 2026-10-29 15:43:45 UTC; 2s ago
   Mem peak: 50M

$ sudo journalctl -u hog -o cat | grep -v Started
hog.service: The kernel OOM killer killed some processes in this unit.
hog.service: Main process exited, code=killed, status=9/KILL
hog.service: Failed with result 'oom-kill'.
```

- At 50 MB the kernel's **OOM killer**, out of memory, killed the process with signal 9, `KILL`, and only it: the rest of the machine had memory to spare.
- **`Result: oom-kill`** says why the unit failed, and **`Mem peak`** how high it went.
- **`MemorySwapMax=0`** keeps it out of swap as well. With swap, a unit at its `MemoryMax=` is pushed into swap first, and slows down before it dies.
- **`MemoryHigh=`** is the soft limit: above it the kernel takes memory back from the unit hard, and slows it, and kills nothing.

A failed transient unit stays, to be read, until it is cleared:

```console runnable
$ sudo systemctl reset-failed hog

$ systemctl status hog
Unit hog.service could not be found.
```

### CPU

**`CPUQuota=`** is how much CPU time the unit gets: `20%` is a fifth of one CPU, and `200%` two whole CPUs. `sha1sum /dev/zero` would use a CPU to the full forever:

```console runnable
$ sudo systemd-run --unit=spin -p CPUQuota=20% sha1sum /dev/zero
Running as unit: spin.service; invocation ID: 309993ee1e844a81b8b9696488f1c9ec

$ sleep 2; systemd-cgtop -b -d 1 -n 2 | grep spin
system.slice/spin.service                          1      -     744K        -        -
system.slice/spin.service                          1   19.8     744K        -        -

$ cat /sys/fs/cgroup/system.slice/spin.service/cpu.max
20000 100000
```

- The second reading of `systemd-cgtop` has the `%CPU`: 20, held there.
- **`cpu.max`** is the kernel's form: 20,000 µs of CPU time in each 100,000 µs, 20 ms in each 100 ms. The process runs for 20 ms, and waits for the rest.

The limit changes on the running unit, and the same process goes on:

```console runnable
$ sudo systemctl set-property --runtime spin CPUQuota=50%

$ cat /sys/fs/cgroup/system.slice/spin.service/cpu.max
50000 100000

$ sudo systemctl stop spin
```

**`CPUWeight=`** is not a limit but a share. It is 100 when not set, and a unit with 200 gets twice the CPU of one with 100, but only while both want more than there is. On an idle machine a unit with any weight can use every CPU; a quota holds it however idle the machine is.

### Processes

**`TasksMax=`** is how many processes and threads the unit may have. A shell that starts six `sleep`s, with room for five:

```console runnable
$ sudo systemd-run --unit=forky -p TasksMax=5 sh -c 'for i in 1 2 3 4 5 6; do sleep 60 & done; wait'
Running as unit: forky.service; invocation ID: fe33fdc354444c8db2839426644ca477

$ sleep 1; sudo journalctl -u forky -o cat
Started forky.service - [systemd-run] /usr/bin/sh -c "for i in 1 2 3 4 5 6; do sleep 60 & done; wait".
/usr/bin/sh: 0: Cannot fork
forky.service: Main process exited, code=exited, status=2/INVALIDARGUMENT
forky.service: Failed with result 'exit-code'.

$ sudo systemctl reset-failed forky
```

The shell and four `sleep`s made five, and the fifth `sleep` could not start: `fork()` failed, which stops a fork bomb from taking the machine. The four went with the unit when it failed, since systemd stops every process in a unit's cgroup. `Tasks: 1 (limit: 2364)` in `systemctl status nap` was the default, a share of what the kernel allows.

The settings for each resource:

| Setting | What it does |
|---|---|
| `MemoryMax=` | the most memory; the OOM killer acts at it |
| `MemoryHigh=` | the soft limit; the unit is slowed above it |
| `MemorySwapMax=` | the most swap |
| `CPUQuota=` | the most CPU time, in percent of one CPU |
| `CPUWeight=` | the share of CPU when CPUs are busy, 1 to 10000, 100 by default |
| `TasksMax=` | the most processes and threads |
| `IOWeight=` | the share of disk I/O, as `CPUWeight=` for CPU |
| `IOReadBandwidthMax=`, `IOWriteBandwidthMax=` | the most bytes a second from or to one disk |

## Slices: one limit for several units

A limit on a slice holds for everything in it together. A slice for batch jobs, with half a CPU and 200 MB between them:

```sh runnable
sudo tee /etc/systemd/system/jobs.slice > /dev/null <<'EOF'
[Unit]
Description=Batch jobs

[Slice]
CPUQuota=50%
MemoryMax=200M
EOF
sudo systemctl daemon-reload
```

**`--slice=`** puts a transient unit in a slice, and **`Slice=`** in `[Service]` puts a unit from a file there:

```console runnable
$ sudo systemd-run --quiet --unit=job1 --slice=jobs.slice sleep 300

$ sudo systemd-run --quiet --unit=job2 --slice=jobs.slice sleep 300

$ systemd-cgls --no-pager /jobs.slice
CGroup /jobs.slice:
├─job1.service
│ └─578 /usr/bin/sleep 300
└─job2.service
  └─593 /usr/bin/sleep 300

$ cat /sys/fs/cgroup/jobs.slice/cpu.max /sys/fs/cgroup/jobs.slice/memory.max
50000 100000
209715200

$ systemctl status jobs.slice | head -n 7
● jobs.slice - Batch jobs
     Loaded: loaded (/etc/systemd/system/jobs.slice; static)
     Active: active since Thu 2026-10-29 15:43:56 UTC; 597ms ago
 Invocation: 8f8d9f5b2aa0438dbd73b07ad3ae8760
 Act. Units: 2
      Tasks: 2
     Memory: 352K (max: 200M, available: 199.6M, peak: 1.8M)
```

- The slice's cgroup is `/jobs.slice`, beside `system.slice`, and each job's is in it. The kernel holds the two to the slice's half CPU together, and each to whatever its own unit sets as well.
- `systemctl status` on a slice counts its units, its tasks and its memory, with the limit and what is left of it.

Stopping a slice stops everything in it:

```console runnable
$ sudo systemctl stop jobs.slice

$ systemctl is-active job1 job2
inactive
inactive

$ exit
logout
```

```mistakes
- **`MemoryMax=` with swap and no `MemorySwapMax=`.** The unit goes into swap before the OOM killer acts, and the machine slows. Set both, or `MemoryHigh=` a little below.
- **`CPUWeight=` to cap a unit.** A weight shares busy CPUs, and an idle machine gives the unit everything. `CPUQuota=` caps it.
- **`systemd-run` for a service that must come back.** A transient unit is gone at the next boot. A unit file, enabled.
- **`--scope` for a job that must outlive the terminal.** A scope's command is the terminal's child, and ends with it. A service, with no `--scope`.
- **Killing a process of a unit with `Restart=`.** systemd starts it again. `systemctl stop` the unit, which `systemctl status PID` names.
- **Writing a limit into `/sys/fs/cgroup` by hand.** systemd writes its own values over it at the next change. The unit's property.
```

```quiz
id: ru-kinds
question: "In `systemd-cgls`, `session-c1.scope` holds the login shell and `systemd-logind.service` holds `systemd-logind`. What is the difference between the two?"
options:
  - text: "systemd started `systemd-logind` itself; the shell was started by someone else, and systemd was asked to group it"
    correct: true
  - "A scope's processes are limited, and a service's are not"
  - "A scope holds other units, and a service holds processes"
  - "The scope is a user's, and only root has services"
explanation: "A service's processes are systemd's children. A scope groups processes that already run, here the shell `lab` started, which logind registered as a session. Both get a cgroup and limits. What holds other units is a slice."
```

```quiz
id: ru-unit
question: "PID 4120 uses a whole CPU, and nobody knows what it is. Which command names the unit it belongs to?"
options:
  - text: "`systemctl status 4120`"
    correct: true
  - "`systemctl show 4120`"
  - "`systemd-cgtop 4120`"
  - "`ls /sys/fs/cgroup/4120`"
explanation: "`systemctl status` takes a PID and shows the unit whose cgroup the process is in. `cat /proc/4120/cgroup` gives the path, which names it too."
```

```quiz
id: ru-oom
question: "`systemctl status report` says `Active: failed (Result: oom-kill)`, and the unit has `MemoryMax=100M`. What happened?"
options:
  - text: "The unit's processes reached 100 MB together, and the kernel killed one of them"
    correct: true
  - "The whole machine ran out of memory"
  - "systemd stopped the unit for asking for more than 100 MB"
  - "The unit used more than 100 MB of swap"
explanation: "`MemoryMax=` is a limit on the unit's cgroup, and the OOM killer acts inside it when it is reached, with memory to spare elsewhere. `Mem peak` in the status says how high it went."
```

```quiz
id: ru-quota
question: "`cat /sys/fs/cgroup/system.slice/spin.service/cpu.max` prints `20000 100000`. What does the service get?"
options:
  - text: "20 ms of CPU time in each 100 ms, a fifth of one CPU"
    correct: true
  - "20% of every CPU on the machine"
  - "A weight of 20000 against the default of 100000"
  - "20,000 tasks, out of 100,000"
explanation: "That is `CPUQuota=20%` in the kernel's form, in microseconds: the quota in each period. `40%` would be `40000 100000`, and `200%` two whole CPUs, `200000 100000`."
```

```quiz
id: ru-weight
question: "Two services use all the CPU they can get, one with `CPUWeight=200`, one with no weight. The machine's other CPUs are idle. What do they get?"
options:
  - text: "A CPU each, if there are two: a weight only shares CPUs that are busy"
    correct: true
  - "Two thirds and one third of one CPU"
  - "The first twice as many CPUs as the second"
  - "Nothing changes: the weight takes effect after a restart"
explanation: "A weight is a share when the CPUs are all busy. With idle CPUs, each service gets one to itself. A cap that holds always is `CPUQuota=`."
```

```quiz
id: ru-gone
question: "`sudo systemd-run --unit=sync rsync -a /srv/ /backup/` runs, and the machine reboots before it ends. What happens to `sync.service`?"
options:
  - text: "It is gone: its file was in `/run/systemd/transient`, and nothing runs it again"
    correct: true
  - "It starts again at boot, and the copy goes on"
  - "It starts again at boot, from the beginning"
  - "It is kept in `/etc/systemd/system`, stopped"
explanation: "A transient unit lives in `/run`, and the boot starts with an empty one. A job that must come back is a unit file, enabled, or a timer with `Persistent=`."
```

```task
id: ru-crunch
title: A limited job, no unit file
goal: |
  On the lab machine, run `/usr/local/bin/crunch` as a service named `crunch.service`, without writing a unit file, held to a fifth of one CPU and 200M of memory. It must go on running after the command that started it ends.
setup: |
  lab stop
  lab run "printf '%s\n' '#!/bin/sh' 'exec sleep infinity' > /usr/local/bin/crunch && chmod +x /usr/local/bin/crunch" > /dev/null 2>&1
hints:
  - '`systemd-run` makes a transient service, and `--unit=` names it.'
  - '`-p` sets a property: `CPUQuota=` takes a percentage of one CPU, and `MemoryMax=` a size.'
  - '`sudo systemd-run --unit=crunch -p CPUQuota=20% -p MemoryMax=200M /usr/local/bin/crunch`'
checks:
  - name: crunch.service runs, and no unit file made it
    run: |
      lab run 'systemctl show -p Transient --value crunch.service; systemctl is-active crunch.service'
    expect: |
      yes
      active
  - name: it runs /usr/local/bin/crunch
    run: |
      lab run 'systemctl show -p ExecStart --value crunch.service | grep -o "path=[^ ;]*"'
    expect: path=/usr/local/bin/crunch
  - name: a fifth of a CPU and 200M of memory
    run: |
      lab run 'cg=$(systemctl show -p ControlGroup --value crunch.service); cat /sys/fs/cgroup$cg/cpu.max /sys/fs/cgroup$cg/memory.max'
    expect: |
      20000 100000
      209715200
solution: |
  lab run 'systemd-run --unit=crunch -p CPUQuota=20% -p MemoryMax=200M /usr/local/bin/crunch'
```

```task
id: ru-stray
title: Whose is port 6060?
goal: |
  On the lab machine, something answers on port 6060, and it comes back when its process is killed. Find the unit it runs in and stop it. The web server on port 8080 must go on running.
setup: |
  lab stop
  lab run 'systemd-run --quiet --unit=metrics-agent-7f3 -p Restart=always -p RestartSec=1 python3 -m http.server --bind 127.0.0.1 6060 && systemd-run --quiet --unit=web python3 -m http.server --bind 127.0.0.1 8080 && for i in $(seq 1 50); do ss -Hltn "sport = :6060" | grep -q . && ss -Hltn "sport = :8080" | grep -q . && break; sleep 0.2; done' > /dev/null 2>&1
hints:
  - '`sudo ss -ltnp ''sport = :6060''` gives the PID that listens.'
  - '`systemctl status PID` names the unit the process is in, and `Restart=always` is why it comes back.'
  - '`sudo systemctl stop` the unit, not the process.'
checks:
  - name: nothing answers on port 6060, three seconds on
    run: |
      lab run 'sleep 3; ss -Hltn "sport = :6060" | wc -l'
    expect: "0"
  - name: the unit it ran in is stopped
    run: |
      lab run 'systemctl is-active metrics-agent-7f3.service'
    expect: inactive
  - name: port 8080 still answers
    run: |
      lab run 'curl -s -o /dev/null -w "%{http_code}\n" --max-time 5 http://127.0.0.1:8080/'
    expect: "200"
solution: |
  lab run 'systemctl stop metrics-agent-7f3.service'
```

```task
id: ru-slice
title: Two imports, one budget
goal: |
  On the lab machine, `import-a.service` and `import-b.service` run. Between them they must have no more than 300M of memory and half of one CPU, from every start on, after a reboot too: put both in a slice `batch.slice` that holds those limits.
setup: |
  lab stop
  lab run "for u in import-a import-b; do printf '%s\n' '[Unit]' \"Description=Import \$u\" '' '[Service]' 'ExecStart=/bin/sleep infinity' > /etc/systemd/system/\$u.service; done && systemctl daemon-reload && systemctl start import-a import-b" > /dev/null 2>&1
hints:
  - 'A slice is a unit file, `/etc/systemd/system/batch.slice`, with the limits in `[Slice]`.'
  - '`Slice=batch.slice` in each service''s `[Service]` puts it there, with `systemctl edit` for a drop-in.'
  - 'A service changes slice when it starts: `sudo systemctl daemon-reload`, then `sudo systemctl restart import-a import-b`.'
checks:
  - name: both services run in batch.slice
    run: |
      lab run 'systemctl daemon-reload; for u in import-a import-b; do cut -d: -f3 /proc/$(systemctl show -p MainPID --value $u)/cgroup; done'
    expect: |
      /batch.slice/import-a.service
      /batch.slice/import-b.service
  - name: batch.slice holds 300M and half a CPU
    run: |
      lab run 'cat /sys/fs/cgroup/batch.slice/memory.max /sys/fs/cgroup/batch.slice/cpu.max'
    expect: |
      314572800
      50000 100000
  - name: none of it is only in /run, which a reboot empties
    run: |
      lab run 'if systemctl show -p DropInPaths --value batch.slice import-a import-b | tr " " "\n" | grep -q "^/run/"; then echo "a setting is only in /run"; else echo "the settings are in /etc"; fi'
    expect: the settings are in /etc
solution: |
  lab run "printf '%s\n' '[Unit]' 'Description=Batch imports' '' '[Slice]' 'MemoryMax=300M' 'CPUQuota=50%' > /etc/systemd/system/batch.slice"
  lab run "for u in import-a import-b; do printf '%s\n' '[Service]' 'Slice=batch.slice' | systemctl edit --stdin \$u; done"
  lab run 'systemctl daemon-reload && systemctl restart import-a import-b'
```
