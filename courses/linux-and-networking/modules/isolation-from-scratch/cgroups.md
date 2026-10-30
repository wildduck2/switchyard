---
id: cgroups
title: "cgroups"
summary: "Namespaces decide what a process sees; cgroups decide how much it may use. Read the cgroup v2 tree under /sys/fs/cgroup, make a cgroup with mkdir, put a process in it, cap its memory, processes and CPU, watch the counters and the OOM killer, and empty and remove it, with no systemd in the way."
minutes: 40
objectives:
  - Read which cgroup a process is in, and the controllers the tree offers, from `/proc/PID/cgroup` and `/sys/fs/cgroup`
  - Make a cgroup, move a process into it, and start a command in it
  - Limit a cgroup's memory, swap, processes and CPU, and read what the limits did from its counters
  - Empty a cgroup with `cgroup.kill`, remove it, and say why cgroup v2 keeps processes out of cgroups that hand out controllers
sources:
  - title: "cgroups(7)"
    url: https://man7.org/linux/man-pages/man7/cgroups.7.html
  - title: "Control Group v2, the kernel's documentation"
    url: https://docs.kernel.org/admin-guide/cgroup-v2.html
  - title: "cgroup_namespaces(7)"
    url: https://man7.org/linux/man-pages/man7/cgroup_namespaces.7.html
  - title: "systemd.resource-control(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.resource-control.5.html
resources:
  - title: "Control Group v2: Memory"
    url: https://docs.kernel.org/admin-guide/cgroup-v2.html#memory
    kind: reference
    note: "Every memory file, `memory.high` and `memory.max` among them, and what the kernel does at each limit."
  - title: "cgroup2 documentation, by Meta"
    url: https://facebookmicrosites.github.io/cgroup2/docs/overview
    kind: guide
    note: "Written by the people who run cgroup v2 on their fleet: what each controller is for and how pressure information is used."
---

## A cgroup is a folder

A namespace changes what a process can see. A **control group**, a **cgroup**, changes how much it may use. cgroups(7):

```text
A cgroup is a collection of processes that are bound to a set of limits
or parameters defined via the cgroup filesystem.
```

The *Transient units and resource control* lesson of [[systemd]] set `MemoryMax=` and `CPUQuota=` on units and read the tree with `systemd-cgls`. Every one of those properties is a number in a file, and this lesson writes the files itself. Since cgroup v2 there is one tree, mounted on **`/sys/fs/cgroup`**, and **`/proc/PID/cgroup`** says where in it a process is:

```console runnable
$ findmnt /sys/fs/cgroup
TARGET         SOURCE FSTYPE  OPTIONS
/sys/fs/cgroup cgroup cgroup2 rw,nosuid,nodev,noexec,relatime

$ cat /proc/self/cgroup
0::/init

$ ls -d /sys/fs/cgroup/*/
/sys/fs/cgroup/init/
```

The line is `hierarchy:controllers:path`. In cgroup v2 the first two are always `0` and empty; they had meanings in cgroup v1, which mounted a tree for each controller. The path is a folder under `/sys/fs/cgroup`, and as *Namespaces* showed, the node's cgroup namespace makes its own cgroup look like `/`: the node is a container, and the whole of its tree is one branch of Docker Desktop's VM. `init` is the only cgroup in it so far, and every one of the node's processes is in there.

A **controller** is the part of the kernel that limits one resource. The root folder says which this kernel has, and which the root hands down to the cgroups below it:

```console runnable
$ cd /sys/fs/cgroup; cat cgroup.controllers cgroup.subtree_control
cpuset cpu io memory hugetlb pids rdma
cpuset cpu io memory hugetlb pids rdma

$ head -n 3 init/cgroup.procs
1
7
6544
```

**`cgroup.controllers`** lists what a cgroup may use, and **`cgroup.subtree_control`** what it passes on to its children. **`cgroup.procs`** lists the PIDs in a cgroup; PID 1, `docker-init`, is in `init` with the rest.

## Making one

**`mkdir`** makes a cgroup, and the kernel fills the folder with its files:

```console runnable
$ sudo mkdir box; ls box | wc -l; cat box/cgroup.controllers
85
cpuset cpu io memory hugetlb pids rdma

$ cd box; grep . memory.max memory.swap.max pids.max cpu.max
memory.max:max
memory.swap.max:max
pids.max:max
cpu.max:max 100000
```

Every limit starts at `max`, none. A process is in exactly one cgroup, and its children are born in its cgroup. Writing a PID to `cgroup.procs` moves that process, so a shell that writes its own, `$$`, moves itself, and what it starts after is in the new cgroup too:

```console runnable
$ sudo sh -c 'echo $$ > /sys/fs/cgroup/box/cgroup.procs; cat /proc/self/cgroup'
0::/box
```

`cat` was born in `box`. This is how to start any command in a cgroup: `sudo sh -c 'echo $$ > DIR/cgroup.procs && exec COMMAND'`, where **`exec`** replaces the shell with the command, in the same process and so the same cgroup. Moving your interactive shell with `echo $$` instead would put everything you type after under the limits, terminal and all.

## Memory

**`memory.max`** is a hard limit on the memory of every process in the cgroup together. It takes a number of bytes, or a suffix, `K`, `M` or `G`. Put a 20 MiB limit on `box`, and run a Python program there that asks for 100 MiB:

```console runnable
$ echo 20M | sudo tee memory.max; cat memory.max
20M
20971520

$ sudo sh -c 'echo $$ > /sys/fs/cgroup/box/cgroup.procs && exec python3 -c "b = bytearray(100 * 1024 * 1024); print(len(b))"'; echo "status $?"
104857600
status 0

$ grep -E '^(max|oom|oom_kill) ' memory.events; cat memory.swap.peak
max 340
oom 0
oom_kill 0
93728768
```

It worked. **`memory.events`** counts what happened at the limit: `max` is how many times the cgroup reached it, and `oom` and `oom_kill` are 0. The node has swap, and at its limit the cgroup's memory went there: **`memory.swap.peak`** says how much at the most: nearly all of what went past the 20 MiB. A limit on memory alone is a limit on the memory in RAM. **`memory.swap.max`** limits the swap:

```console runnable
$ echo 0 | sudo tee memory.swap.max
0

$ sudo sh -c 'echo $$ > /sys/fs/cgroup/box/cgroup.procs && exec python3 -c "b = bytearray(100 * 1024 * 1024); print(len(b))"'; echo "status $?"
Killed                     sudo sh -c 'echo $$ > /sys/fs/cgroup/box/cgroup.procs && exec python3 -c "b = bytearray(100 * 1024 * 1024); print(len(b))"'
status 137

$ grep -E '^(oom|oom_kill) ' memory.events; cat memory.peak
oom 1
oom_kill 1
20971520
```

With nowhere to put the rest, the kernel's **OOM killer**, for out of memory, ran for this cgroup alone and sent `SIGKILL` to the biggest process in it. Status 137 is 128 + 9, killed by signal 9. **`memory.peak`** is the most the cgroup ever used: exactly the limit. **`memory.high`** is the gentler limit: past it the kernel slows the cgroup down and reclaims its memory hard, and kills nothing. Docker's `--memory` and `--memory-swap` are these files; the Docker course's *Cgroups by hand* lesson maps each flag to its file.

## Processes

**`pids.max`** limits how many processes and threads the cgroup may hold at once, so that a program that forks without end, a fork bomb, stops at the limit and not at the machine's:

```console runnable
$ echo 5 | sudo tee pids.max
5

$ sudo sh -c 'echo $$ > /sys/fs/cgroup/box/cgroup.procs; for i in 1 2 3 4 5 6; do sleep 1 & done; wait'; echo "status $?"
sh: 0: Cannot fork
status 2

$ cat pids.events
max 1

$ echo max | sudo tee pids.max
max
```

`sh` is one, its first four `sleep`s make five, and the fifth `sleep` could not be started. **`pids.events`** counts the times the limit said no.

## CPU

**`cpu.max`** holds two numbers, in microseconds: how much CPU time the cgroup may use in each period, and the period. `50000 100000` is 50 ms in every 100 ms: half of one CPU. Make a cgroup `half` for it, and run a loop that only burns CPU, for two seconds, with **`timeout`**:

```console runnable
$ cd ..; sudo mkdir half; echo "50000 100000" | sudo tee half/cpu.max
50000 100000

$ sudo sh -c 'echo $$ > /sys/fs/cgroup/half/cgroup.procs && exec timeout 2 sh -c "while :; do :; done"'; echo "status $?"
status 124

$ grep -E '^(usage_usec|nr_periods|nr_throttled|throttled_usec)' half/cpu.stat
usage_usec 1018616
nr_periods 24
nr_throttled 20
throttled_usec 999576
```

`timeout` ends its command with status 124. In two seconds of wall clock, the loop used about one second of CPU, `usage_usec`: in almost every period it ran out of time and was **throttled**, `nr_throttled`, stopped until the next period began, for about a second in all. **`cpu.weight`**, from 1 to 10000 and 100 by default, shares the CPU between cgroups only when they compete for it, where `cpu.max` caps a cgroup even on an idle machine.

## Emptying and removing a cgroup

**`cgroup.events`** says whether any process is in a cgroup, or in one below it: `populated 1` or `populated 0`. A cgroup with processes in it cannot be removed. Start a long `sleep` in `box`, in the background:

```console runnable
$ sudo sh -c 'echo $$ > /sys/fs/cgroup/box/cgroup.procs && exec sleep 300' & sleep 0.5
[1] 436641

$ cat box/cgroup.procs box/cgroup.events
436645
populated 1
frozen 0

$ sudo rmdir box
rmdir: failed to remove 'box': Device or resource busy

$ echo 1 | sudo tee box/cgroup.kill; sleep 0.5; cat box/cgroup.events
1
[1]+  Killed                     sudo sh -c 'echo $$ > /sys/fs/cgroup/box/cgroup.procs && exec sleep 300'
populated 0
frozen 0

$ sudo rmdir box half; ls -d /sys/fs/cgroup/*/
/sys/fs/cgroup/init/
```

The PID in `cgroup.procs` is not the job's: `[1]` is `sudo`, which stays in your cgroup and waits, and its child is the shell that moved itself and became `sleep`. Writing `1` to **`cgroup.kill`** sends `SIGKILL` to every process in the cgroup and below, at once, even to one that is forking as it is killed. **`rmdir`** removes an empty cgroup, files and all; `rm -r` does not, because the files are not files and cannot be deleted one by one:

```console runnable
$ sudo mkdir gone; sudo rm -rf gone 2>&1 | head -n 2; sudo rmdir gone; echo "rmdir status $?"
rm: cannot remove 'gone/hugetlb.32MB.rsvd.current': Operation not permitted
rm: cannot remove 'gone/cgroup.events': Operation not permitted
rmdir status 0
```

## Processes only in the leaves

Why is every process of the node in `init`, and none in the root? cgroup v2 has a rule, cgroups(7):

```text
Cgroups v2 enforces a so-called "no internal processes" rule.  Roughly
speaking, this rule means that, with the exception of the root cgroup,
processes may reside only in leaf nodes (cgroups that do not themselves
contain child cgroups).
```

The root of the node's tree is not the real root, Docker Desktop's VM has that, so the rule holds for it too: Docker's init moved the node's processes into `init` so that the root could hand controllers to the cgroups made below it, `box` and `half`. Make a cgroup `a` with a child `b`, give `a`'s children the memory controller, and try to put a process in `a`:

```console runnable
$ sudo mkdir -p a/b; cat a/b/cgroup.controllers; echo "[end]"
[end]

$ echo "+memory +pids" | sudo tee a/cgroup.subtree_control; cat a/b/cgroup.controllers
+memory +pids
memory pids

$ sudo bash -c 'echo $$ > /sys/fs/cgroup/a/cgroup.procs'
bash: line 1: echo: write error: Device or resource busy

$ sudo bash -c 'echo $$ > /sys/fs/cgroup/a/b/cgroup.procs && cat /proc/self/cgroup'
0::/a/b

$ sudo rmdir a/b a
```

`b` had no controllers until `a` gave it some with `+memory +pids`; `-memory` takes one back. A process may live in `b`, the leaf, and not in `a`, which hands memory out. That is why systemd keeps its services in `system.slice` and its own PID 1 in `init.scope`, and never in `-.slice`, the root.

## systemd writes the same files

In the lab machine, systemd's properties land in the same files, in the cgroup of the unit:

```console runnable
$ lab run 'systemd-run -q --unit box -p MemoryMax=20M -p TasksMax=5 sleep 300; systemctl show -p ControlGroup box; cat /sys/fs/cgroup/system.slice/box.service/memory.max /sys/fs/cgroup/system.slice/box.service/pids.max; systemctl stop box'
ControlGroup=/system.slice/box.service
20971520
5
```

`MemoryMax=` is `memory.max`, `TasksMax=` is `pids.max`, `CPUQuota=50%` is `cpu.max` as `50000 100000`, and `systemctl kill` and stopping a unit end the processes of its cgroup. systemd.resource-control(5) lists them all.

## Mistakes

- **`echo $$ > cgroup.procs` in your own shell.** Your terminal moves in with its limits; with a low `pids.max`, it cannot start the next command. Start the command in the cgroup with `sh -c '... && exec CMD'`.
- **`memory.max` alone, on a machine with swap.** The cgroup swaps instead of being killed, and slows. Set `memory.swap.max` too.
- **`rm -r` on a cgroup.** `Operation not permitted` for every file; `rmdir` removes it, once it is empty.
- **`rmdir` while processes are in it.** `Device or resource busy`. Empty it first: `cgroup.kill`, then wait for `populated 0`.
- **A process in a cgroup that hands out controllers.** `Device or resource busy`: in cgroup v2 processes live in the leaves.

## Check yourself

```quiz
id: cg-path
question: "`cat /proc/1234/cgroup` prints `0::/batch/jobs`. What does that say?"
options:
  - text: "Process 1234 is in the cgroup `/sys/fs/cgroup/batch/jobs`, as its reader's cgroup namespace numbers the path"
    correct: true
  - "Process 1234 is in cgroup v1 hierarchy 0, with no limits"
  - "Process 1234 may use the controllers `batch` and `jobs`"
  - "Process 1234 has no cgroup, and `0` is the default"
explain: "In cgroup v2 the line is always `0::` and a path; the path is relative to the root of the reader's cgroup namespace."
```

```quiz
id: cg-swap
question: "A cgroup has `memory.max` at 50M, and a program in it uses 200 MB and is not killed. The machine has swap. What is the most likely reason?"
options:
  - text: "`memory.swap.max` is still `max`, so what does not fit under the limit goes to swap"
    correct: true
  - "`memory.max` counts only the first process in the cgroup"
  - "The OOM killer runs only when the whole machine is out of memory"
  - "`memory.max` needs `memory.high` set before it takes effect"
explain: "`memory.max` limits memory in RAM; with `memory.swap.max` at 0, the kernel's OOM killer would have killed it."
```

```quiz
id: cg-cpu
question: "A cgroup's `cpu.max` reads `25000 100000`. How much CPU may it use?"
options:
  - text: "A quarter of one CPU: 25 ms in every 100 ms"
    correct: true
  - "25% of every CPU on the machine together"
  - "25000 processes for 100000 microseconds"
  - "A quarter of the CPU only when another cgroup wants it too"
explain: "Quota, then period, both in microseconds. `cpu.weight` is the one that only matters when cgroups compete."
```

```quiz
id: cg-busy
question: "`sudo rmdir /sys/fs/cgroup/web` says `Device or resource busy`. What next?"
options:
  - text: "Empty it: `echo 1 | sudo tee /sys/fs/cgroup/web/cgroup.kill`, wait for `populated 0` in `cgroup.events`, then `rmdir`"
    correct: true
  - "`sudo rm -rf /sys/fs/cgroup/web`"
  - "`echo 0 | sudo tee /sys/fs/cgroup/web/pids.max`"
  - "Unmount `/sys/fs/cgroup` first"
explain: "A cgroup with processes in it, or in a cgroup below it, cannot be removed; `rm -r` fails on every file."
```

```quiz
id: cg-leaf
question: "Why are all the node's processes in `/init`, and not in the root of its cgroup tree?"
options:
  - text: "In cgroup v2, a cgroup other than the real root may not hold processes and hand controllers to its children both, and the node's root is not the real root"
    correct: true
  - "Processes in the root of a tree have no limits, which Docker forbids"
  - "`init` is the only cgroup that has the memory controller"
  - "The root of a cgroup namespace is read-only"
explain: "The no internal processes rule: processes live in the leaves. systemd's `init.scope` is there for the same reason."
```

```command
id: cg-pids-cmd
question: "Allow cgroup `/sys/fs/cgroup/web` at most 10 processes."
accept:
  - "echo 10 | sudo tee /sys/fs/cgroup/web/pids.max"
  - "sudo sh -c 'echo 10 > /sys/fs/cgroup/web/pids.max'"
pattern: '^echo 10 \| sudo tee /sys/fs/cgroup/web/pids\.max$|^sudo (ba)?sh -c ["'']echo 10 > /sys/fs/cgroup/web/pids\.max["'']$'
explain: "`sudo echo 10 > FILE` would not work: the redirection is your shell's, not root's."
```

## Practice

```task
id: cg-batch
title: Limits for batch jobs
goal: |
  Make a cgroup `/sys/fs/cgroup/batch` for batch jobs. The processes in it together may use 64 MiB of memory and no swap, and at most 20 processes, and half of one CPU, in periods of 100 ms.
setup: |
  c=/sys/fs/cgroup/batch; if [ -d $c ]; then echo 1 | sudo tee $c/cgroup.kill > /dev/null; while grep -q 'populated 1' $c/cgroup.events; do sleep 0.1; done; sudo rmdir $c; fi; true
hints:
  - '`sudo mkdir /sys/fs/cgroup/batch` makes it; the limits are files in it.'
  - '`memory.max` and `memory.swap.max` take `64M` and `0`; `pids.max` takes `20`.'
  - '`cpu.max` takes the quota and the period, in microseconds, in one line.'
checks:
  - name: batch's memory is 64 MiB with no swap
    run: |
      c=/sys/fs/cgroup/batch; [ -d $c ] || { echo "no cgroup batch"; exit; }; echo "memory $(cat $c/memory.max), swap $(cat $c/memory.swap.max)"
    expect: memory 67108864, swap 0
  - name: batch allows 20 processes
    run: |
      cat /sys/fs/cgroup/batch/pids.max 2>/dev/null || echo "no cgroup batch"
    expect: "20"
  - name: batch has half a CPU in periods of 100 ms
    run: |
      cat /sys/fs/cgroup/batch/cpu.max 2>/dev/null || echo "no cgroup batch"
    expect: 50000 100000
solution: |
  cd /sys/fs/cgroup && sudo mkdir batch && echo 64M | sudo tee batch/memory.max && echo 0 | sudo tee batch/memory.swap.max && echo 20 | sudo tee batch/pids.max && echo "50000 100000" | sudo tee batch/cpu.max
```

```task
id: cg-inbox
title: Run a command in a cgroup
goal: |
  The cgroup `/sys/fs/cgroup/batch` exists. Write `~/lab/isolation-from-scratch/cgroups/inbatch.sh`, a script that runs the command it is given, with its arguments, in `batch`, as the user who ran the script: `sh inbatch.sh cat /proc/self/cgroup` prints `0::/batch` and nothing else, and `sh inbatch.sh id -un` prints `learner`.
setup: |
  mkdir -p /home/learner/lab/isolation-from-scratch/cgroups; rm -f /home/learner/lab/isolation-from-scratch/cgroups/inbatch.sh
  [ -d /sys/fs/cgroup/batch ] || sudo mkdir /sys/fs/cgroup/batch
hints:
  - 'The script''s own shell can move itself: its PID is `$$`, and `sudo tee` writes as root where `sudo echo $$ >` would not.'
  - 'What the shell runs after is born in the cgroup; `exec "$@"` replaces the shell with the command and its arguments, as you.'
  - '`tee` copies what it writes to its output too: send that to `/dev/null`.'
checks:
  - name: inbatch.sh runs its command in batch
    run: |
      f=/home/learner/lab/isolation-from-scratch/cgroups/inbatch.sh; [ -f $f ] && sh $f cat /proc/self/cgroup 2>&1 || echo "no inbatch.sh"
    expect: 0::/batch
  - name: inbatch.sh passes every argument on
    run: |
      f=/home/learner/lab/isolation-from-scratch/cgroups/inbatch.sh; [ -f $f ] && sh $f printf '%s,' one 'two words' 2>&1 || echo "no inbatch.sh"
    expect: one,two words,
  - name: inbatch.sh runs its command as the user who ran it
    run: |
      f=/home/learner/lab/isolation-from-scratch/cgroups/inbatch.sh; [ -f $f ] && sh $f id -un 2>&1 || echo "no inbatch.sh"
    expect: learner
solution: |
  printf '%s\n' 'echo $$ | sudo tee /sys/fs/cgroup/batch/cgroup.procs > /dev/null && exec "$@"' > ~/lab/isolation-from-scratch/cgroups/inbatch.sh
```

```task
id: cg-stray
title: Clear out a cgroup
goal: |
  Something has left processes running in the cgroup `/sys/fs/cgroup/stray`, and some of them start more. Stop every process in it and remove the cgroup.
setup: |
  c=/sys/fs/cgroup/stray; if [ -d $c ]; then echo 1 | sudo tee $c/cgroup.kill > /dev/null; while grep -q 'populated 1' $c/cgroup.events; do sleep 0.1; done; sudo rmdir $c; fi
  sudo mkdir $c; j='while :; do sleep 3141 & wait; done'
  for i in 1 2 3; do sudo setsid sh -c "echo \$\$ > $c/cgroup.procs && exec sh -c '$j'" < /dev/null > /dev/null 2>&1 & done
  while [ "$(pgrep -cx sleep -u root)" -lt 3 ]; do sleep 0.1; done
hints:
  - '`cat /sys/fs/cgroup/stray/cgroup.procs` lists them; killing them one at a time races the ones that start more.'
  - '`cgroup.kill` ends every process in the cgroup at once.'
  - '`rmdir` works once `cgroup.events` says `populated 0`.'
checks:
  - name: the stray processes are gone
    run: |
      n=0; for p in $(pgrep -x sleep); do [ "$(ps -o args= -p $p)" = "sleep 3141" ] && n=$((n + 1)); done; [ $n = 0 ] && echo "no sleep 3141 left" || echo "$n sleep 3141 still running"
    expect: no sleep 3141 left
  - name: stray is removed
    run: |
      [ -d /sys/fs/cgroup/stray ] && echo "stray is still there" || echo "stray is gone"
    expect: stray is gone
solution: |
  echo 1 | sudo tee /sys/fs/cgroup/stray/cgroup.kill; while grep -q 'populated 1' /sys/fs/cgroup/stray/cgroup.events; do sleep 0.1; done; sudo rmdir /sys/fs/cgroup/stray
```
