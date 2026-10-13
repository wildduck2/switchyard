---
id: resource-limits
title: Resource limits
summary: "Cap a container's memory, swap, CPU and process count with `docker run` flags, and watch each limit work: the OOM killer and its events, every `--memory-swap` case in the kernel's files, a throttled busy loop, shares under contention, a full PID table with zombies, the flags cgroup v2 discards, and `docker update` changing limits live."
minutes: 35
objectives:
  - Cap memory with `-m`, choose the swap behaviour with `--memory-swap` from its five cases, and add a soft limit with `--memory-reservation`
  - Recognize an OOM kill from the exit code, `OOMKilled`, `docker events` and `memory.events`, including when PID 1 survives
  - Limit CPU time with `--cpus` or period and quota, pin CPUs with `--cpuset-cpus`, and weight containers with `--cpu-shares`
  - Cap processes with `--pids-limit`, and explain why zombies fill it without an init
  - Read the warnings and errors for flags this kernel or cgroup v2 does not support
  - Watch usage with `docker stats` and change limits on a running container with `docker update`
sources:
  - title: Resource constraints
    url: https://docs.docker.com/engine/containers/resource_constraints/
  - title: "Running containers: runtime constraints on resources"
    url: https://docs.docker.com/engine/containers/run/#runtime-constraints-on-resources
  - title: docker container stats
    url: https://docs.docker.com/reference/cli/docker/container/stats/
  - title: docker container update
    url: https://docs.docker.com/reference/cli/docker/container/update/
resources:
  - title: "Control Group v2 (kernel docs)"
    url: https://docs.kernel.org/admin-guide/cgroup-v2.html
    kind: reference
    note: "memory.max, memory.low, memory.swap.max, cpu.max, cpu.weight and pids.max, the files every flag here becomes."
  - title: "cgroups(7)"
    url: https://man7.org/linux/man-pages/man7/cgroups.7.html
    kind: reference
    note: "The Linux feature behind every limit in this lesson."
  - title: "Runtime metrics"
    url: https://docs.docker.com/engine/containers/runmetrics/
    kind: docs
    note: "Where docker stats gets its numbers, and how to read the cgroup files yourself."
  - title: "Deprecated Engine features: OOM-score adjust for the daemon"
    url: https://docs.docker.com/engine/deprecated/#oom-score-adjust-for-the-daemon
    kind: docs
    note: "Why the daemon no longer adjusts its own OOM score, and who does instead."
  - title: "Taming the OOM killer (LWN)"
    url: https://lwn.net/Articles/317814/
    kind: article
    note: "How the kernel picks a process to kill when memory runs out."
  - title: "Resource management for pods and containers (Kubernetes)"
    url: https://kubernetes.io/docs/concepts/configuration/manage-resources-containers/
    kind: docs
    note: "The same cgroup limits as requests and limits in Kubernetes. [[docker-to-kubernetes]] makes the move."
---

## Why limit anything

"By default, a container has no resource constraints and can use as much of a given resource as the host's kernel scheduler allows" (from the docs, *Resource constraints*). One container with a memory leak or a busy loop can starve every other process on the host. And when the host runs out of memory, "Any process is subject to killing, including Docker and other important applications" (from the docs).

Every flag in this lesson becomes a value in the container's cgroup ([[under-the-hood]] reads those files in *Cgroups by hand*). Here the view is from `docker run`: what each flag does, what it refuses, and how the container behaves at the limit.

```diagram resource-limits
```

### What this kernel supports

```console runnable
$ docker info --format 'NCPU={{.NCPU}} MemTotal={{.MemTotal}} Cgroup v{{.CgroupVersion}}'; docker info --format '{{json .}}' | jq -c '{MemoryLimit, SwapLimit, OomKillDisable, CpuCfsPeriod, CpuCfsQuota, CPUShares, CPUSet, PidsLimit}'
NCPU=4 MemTotal=2068389888 Cgroup v2
{"MemoryLimit":true,"SwapLimit":true,"OomKillDisable":false,"CpuCfsPeriod":true,"CpuCfsQuota":true,"CPUShares":true,"CPUSet":true,"PidsLimit":true}
```

- **`Cgroup v2`**: the unified hierarchy every recent distribution uses.
- **`true`** for memory, swap, CFS period and quota, shares, cpusets and PIDs.
- **`"OomKillDisable":false`**: one feature cgroup v2 does not have, as you will see below.

"If a capability is disabled in your kernel, you may see a warning at the end of the output like the following: WARNING: No swap limit support" (from the docs). `docker info` here printed none.

## Memory

### -m sets a hard limit

```console runnable
$ docker run -d --name limited -m 64m nginx:alpine > /dev/null; sleep 1; docker stats --no-stream --format 'table {{.Name}}\t{{.MemUsage}}\t{{.MemPerc}}\t{{.PIDs}}' limited
NAME      MEM USAGE / LIMIT   MEM %     PIDS
limited   4.723MiB / 64MiB    7.38%     5
```

- **`4.723MiB / 64MiB`**: usage against the limit. **`7.38%`** of the limit, not of the host.
- **`5`** processes: nginx's master and its workers.

```console runnable
$ docker run --rm -m 64m alpine:3.22 sh -c 'free -m | head -3; cat /sys/fs/cgroup/memory.max'
              total        used        free      shared  buff/cache   available
Mem:           1973         660         181          32        1132        1193
Swap:          1024         209         815
67108864
```

- **`free`** shows the **host's** memory and swap, not 64 MiB: "Inside the container, tools like free report the host's available swap, not what's available inside the container" (from the docs). The same holds for memory.
- **`67108864`**: the container's own `memory.max`, 64 × 1024 × 1024, is the real limit. Programs that size themselves from `/proc/meminfo` instead of the cgroup guess wrong.

```console runnable
$ docker run --rm -m 4m alpine:3.22 true; docker run --rm -m 64 alpine:3.22 true; docker run --rm -m 64x alpine:3.22 true
docker: Error response from daemon: Minimum memory limit allowed is 6MB

Run 'docker run --help' for more information
docker: Error response from daemon: Minimum memory limit allowed is 6MB

Run 'docker run --help' for more information
invalid argument "64x" for "-m, --memory" flag: invalid suffix: 'x'

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
```

- **`Minimum memory limit allowed is 6MB`** for `4m`.
- The same for **`64`**: without a suffix the value is bytes. "Most of these options take a positive integer, followed by a suffix of b, k, m, g, to indicate bytes, kilobytes, megabytes, or gigabytes" (from the docs).
- **`invalid suffix: 'x'`**: refused by the CLI.

### The OOM killer

```console runnable
$ docker run --name oom -m 32m --memory-swap 32m alpine:3.22 tail /dev/zero; echo "exit $?"; docker inspect -f '{{.State.Status}} {{.State.OOMKilled}} {{.State.ExitCode}}' oom
exit 137
exited true 137
```

- **`exit 137`**: 128 + 9, SIGKILL.
- **`exited true 137`**: `.State.OOMKilled` says why.

```console runnable
$ sleep 1; since=$(date +%s); docker run --name oom2 -m 32m --memory-swap 32m alpine:3.22 tail /dev/zero; id=$(docker inspect -f '{{.Id}}' oom2); sleep 1; docker events --since $since --until $(date +%s) --filter container=$id --format '{{.Action}} {{index .Actor.Attributes "exitCode"}}'
create
attach
start
oom
die 137
```

The events: **`create`**, **`attach`**, **`start`**, then **`oom`**, then **`die 137`**.

```console runnable
$ docker run --rm -m 32m --memory-swap 32m alpine:3.22 sh -c 'tail /dev/zero; echo "tail ended with $?"; cat /sys/fs/cgroup/memory.events'
Killed
tail ended with 137
low 0
high 0
max 37
oom 1
oom_kill 1
oom_group_kill 0
```

The kernel kills one process in the cgroup, not necessarily the container:

- **`Killed`**: the shell saw its child `tail` die.
- **`tail ended with 137`**: the shell, PID 1, survived and went on.
- **`max 37`**: the number of times usage hit `memory.max`. **`oom 1`**, **`oom_kill 1`**: one OOM, one process killed.

```console runnable
$ docker run --name surv -m 32m --memory-swap 32m alpine:3.22 sh -c 'tail /dev/zero; echo "tail ended with $?"'; echo "exit $?"; docker inspect -f '{{.State.Status}} {{.State.OOMKilled}} {{.State.ExitCode}}' surv
Killed
tail ended with 137
exit 0
exited true 0
```

- **`exit 0`**: the shell survived the kill of its child and exited normally.
- **`exited true 0`**: yet `OOMKilled` is **true**. Docker sets it when the container's cgroup reports an OOM kill, whichever process died. A container whose main process survives keeps running with one less child, which is easy to miss; `OOMKilled` and `docker events` are the places it shows.

```quiz
id: oom-137
question: "A container exits with code 137 and `docker inspect` shows `\"OOMKilled\": true`. What happened?"
options:
  - text: The application called `exit(137)`
    why: "Possible in theory, but `OOMKilled` is set from the kernel's OOM event, not from the code."
  - text: The kernel killed a process for exceeding the container's memory limit
    correct: true
  - text: "Someone ran `docker stop` and it timed out"
    why: "That is also 137, but `OOMKilled` would be `false`."
  - text: The container ran out of disk space
    why: "Disk exhaustion shows up as write errors, not as a kill."
explain: "137 is 128 + 9, a SIGKILL. With `OOMKilled` true, the kernel's OOM killer acted in the container, and `docker events` showed an `oom` event before `die`. (`OOMKilled` can also be true with exit code 0, when PID 1 survived.)"
```

### Swap

`--memory-swap` is "the total amount of memory and swap that can be used, and --memory controls the amount used by non-swap memory" (from the docs). The docs list the cases:

- "If --memory-swap is set to a positive integer, then both --memory and --memory-swap must be set."
- "If --memory-swap is set to 0, the setting is ignored, and the value is treated as unset."
- "If --memory-swap is set to the same value as --memory, and --memory is set to a positive integer, the container doesn't have access to swap."
- "If --memory-swap is unset, and --memory is set, the container can use as much swap as the --memory setting, if the host has swap memory configured."
- "If --memory-swap is explicitly set to -1, the container is allowed to use unlimited swap, up to the amount available on the host system."

Each case, in the files the kernel uses:

```console runnable
$ for sw in 64m 128m -1 0 none; do if [ $sw = none ]; then o=''; else o="--memory-swap $sw"; fi; docker run --rm -m 64m $o alpine:3.22 sh -c "printf '%-22s max=%-9s swap.max=%s\n' '-m 64m $o' \$(cat /sys/fs/cgroup/memory.max) \$(cat /sys/fs/cgroup/memory.swap.max)"; done
-m 64m --memory-swap 64m max=67108864  swap.max=0
-m 64m --memory-swap 128m max=67108864  swap.max=67108864
-m 64m --memory-swap -1 max=67108864  swap.max=max
-m 64m --memory-swap 0 max=67108864  swap.max=67108864
-m 64m                 max=67108864  swap.max=67108864
```

- **`swap.max=0`**: the same value as `-m`, no swap.
- **`swap.max=67108864`** for `128m`: 128 − 64, swap only.
- **`swap.max=max`** for `-1`.
- **`swap.max=67108864`** for `0` and for no flag at all: as much swap as memory, **the default**.

```console runnable
$ docker run --rm --memory-swap 128m alpine:3.22 true; docker run --rm -m 64m --memory-swap 32m alpine:3.22 true
docker: Error response from daemon: You should always set the Memory limit when using Memoryswap limit, see usage

Run 'docker run --help' for more information
docker: Error response from daemon: Minimum memoryswap limit should be larger than memory limit, see usage

Run 'docker run --help' for more information
```

The two refusals: `--memory-swap` without `-m`, and a total smaller than the memory limit.

What the default means for an application:

```console runnable
$ docker run --rm -m 32m alpine:3.22 sh -c 'x=$(yes | head -c 20000000); echo survived ${#x}; grep -H . /sys/fs/cgroup/memory.peak /sys/fs/cgroup/memory.swap.peak'; docker run --rm -m 32m --memory-swap 32m alpine:3.22 sh -c 'x=$(yes | head -c 20000000); echo survived ${#x}'; echo "exit $?"
survived 19999999
/sys/fs/cgroup/memory.peak:33554432
/sys/fs/cgroup/memory.swap.peak:26476544
exit 137
```

- **`survived 19999999`** with `-m 32m` alone: **`memory.peak`** reached exactly the 32 MiB limit (33554432), and **`memory.swap.peak`** shows 26476544 bytes went to swap instead of an OOM kill.
- **`exit 137`** with `--memory-swap 32m`: no swap, killed.

A container that swaps is slow but alive. Set `--memory-swap` equal to `-m` when you prefer a clean kill to a slow container.

```quiz
id: swap-default
question: "You run `docker run -m 300m myapp` on a host with swap enabled. How much memory plus swap can the container use in total?"
options:
  - text: 300 MB, no swap
    why: "That needs `--memory-swap 300m` too."
  - text: 600 MB
    correct: true
  - text: Unlimited swap
    why: "That needs `--memory-swap -1`."
  - text: Only what `free` shows inside the container
    why: "`free` shows the host's numbers."
explain: "With `--memory-swap` unset, the container may swap as much as its memory limit, `swap.max=67108864` for `-m 64m` above, so 300 MB of memory and 300 MB of swap."
```

### A soft limit: --memory-reservation

The reservation "Allows you to specify a soft limit smaller than --memory which is activated when Docker detects contention or low memory on the host machine" (from the docs).

```console runnable
$ docker run --rm -m 64m --memory-reservation 32m alpine:3.22 cat /sys/fs/cgroup/memory.low; docker run --rm -m 64m --memory-reservation 128m alpine:3.22 true
33554432
docker: Error response from daemon: Minimum memory limit can not be less than memory reservation limit, see usage

Run 'docker run --help' for more information
```

- **`33554432`**: on cgroup v2 it becomes `memory.low`: "Best-effort memory protection. If the memory usage of a cgroup is within its effective low boundary, the cgroup's memory won't be reclaimed unless there is no reclaimable memory available in unprotected cgroups" (from the kernel docs, `cgroup-v2.rst`).
- **`Minimum memory limit can not be less than memory reservation limit`**: the reservation must be below `-m`.

### Flags cgroup v2 drops

```console runnable
$ docker run --rm --memory-swappiness 0 alpine:3.22 true; docker run --rm -m 64m --oom-kill-disable alpine:3.22 true; docker run --rm --kernel-memory 64m alpine:3.22 true
WARNING: Your kernel does not support memory swappiness capabilities or the cgroup is not mounted. Memory swappiness discarded.
WARNING: Your kernel does not support OomKillDisable. OomKillDisable discarded.
Flag --kernel-memory has been deprecated, and no longer supported by the kernel
```

- **`Memory swappiness discarded`**: cgroup v2 has no per-cgroup swappiness. The flag is accepted with a warning and has no effect.
- **`OomKillDisable discarded`**: the same for `--oom-kill-disable`.
- **`--kernel-memory`**: "deprecated, and no longer supported by the kernel".

All three still start the container. Read the warnings.

### Who the kernel kills first

When the **host** runs out of memory, the kernel picks a victim by score; `oom_score_adj`, from −1000 to 1000, moves a process up or down that list.

```console runnable
$ docker run --rm alpine:3.22 cat /proc/1/oom_score_adj; docker run --rm --oom-score-adj 500 alpine:3.22 cat /proc/1/oom_score_adj; docker run --rm --oom-score-adj 1001 alpine:3.22 true
0
500
docker: Error response from daemon: Invalid value 1001, range for oom score adj is [-1000, 1000]

Run 'docker run --help' for more information
```

- **`0`**: the default for a container.
- **`500`** with `--oom-score-adj 500`: a preferred victim.
- **`range for oom score adj is [-1000, 1000]`**.

```console runnable
$ docker run -d --name web --oom-score-adj 300 nginx:alpine > /dev/null; sleep 1; for p in $(pidof dockerd containerd containerd-shim-runc-v2) $(docker inspect -f '{{.State.Pid}}' web); do printf '%-24s %s\n' "$(cat /proc/$p/comm)" "$(cat /proc/$p/oom_score_adj)"; done
dockerd                  0
containerd               0
containerd-shim          1
nginx                    300
```

- **`dockerd 0`** and **`containerd 0`** on this node. The docs say "Docker attempts to mitigate these risks by adjusting the OOM priority on the Docker daemon"; the daemon option that did that, `oom-score-adjust`, was removed in v25.0, and "something better handled by the process-manager starting the daemon" (from the docs, *Deprecated features*). Docker's systemd unit sets `OOMScoreAdjust=-500`; this node starts dockerd without systemd.
- **`containerd-shim 1`**: one above containerd.
- **`nginx 300`**: the value from `--oom-score-adj`.

```console runnable
$ docker exec web sh -c 'cat /proc/1/oom_score_adj; echo -500 > /proc/1/oom_score_adj'; echo "exit $?"
sh: write error: Permission denied
300
exit 1
```

**`Permission denied`**: lowering a score needs `CAP_SYS_RESOURCE`, which containers do not have. Raising it is allowed.

The docs warn: "You shouldn't try to circumvent these safeguards by manually setting --oom-score-adj to an extreme negative number on the daemon or a container, or by setting --oom-kill-disable on a container."

## CPU

"By default, each container's access to the host machine's CPU cycles is unlimited" (from the docs).

### --cpus: a ceiling

`--cpus` "is the equivalent of setting --cpu-period="100000" and --cpu-quota="150000"" for 1.5 (from the docs): a quota of CPU time per 100 ms period.

```console runnable
$ docker run -d --name busy --cpus 0.5 alpine:3.22 sh -c 'while :; do :; done' > /dev/null; sleep 5; docker stats --no-stream --format 'table {{.Name}}\t{{.CPUPerc}}' busy; d=/sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' busy); cat $d/cpu.max; grep -E 'nr_periods|nr_throttled' $d/cpu.stat
NAME      CPU %
busy      49.88%
50000 100000
nr_periods 61
nr_throttled 60
```

- **`49.88%`**: a busy loop that would use a whole CPU, held at half.
- **`50000 100000`**: `cpu.max`, 50 ms of every 100 ms.
- **`nr_throttled 60`** of **`nr_periods 61`**: in almost every period the loop used its 50 ms and was stopped until the next.

```console runnable
$ docker run --rm --cpus 100 alpine:3.22 true; docker run --rm --cpus 0.5 --cpu-quota 50000 alpine:3.22 true; docker run --rm --cpu-period 50000 --cpu-quota 25000 alpine:3.22 cat /sys/fs/cgroup/cpu.max
docker: Error response from daemon: range of CPUs is from 0.01 to 4.00, as there are only 4 CPUs available

Run 'docker run --help' for more information
docker: Error response from daemon: Conflicting options: Nano CPUs and CPU Quota cannot both be set

Run 'docker run --help' for more information
25000 50000
```

- **`range of CPUs is from 0.01 to 4.00, as there are only 4 CPUs available`**.
- **`Conflicting options: Nano CPUs and CPU Quota cannot both be set`**: `--cpus` and `--cpu-quota` are two ways to say the same thing.
- **`25000 50000`**: `--cpu-period 50000 --cpu-quota 25000`, still half a CPU, in shorter slices.

### --cpuset-cpus: which CPUs

```console runnable
$ docker run --rm alpine:3.22 nproc; docker run --rm --cpuset-cpus 1,3 alpine:3.22 sh -c 'nproc; cat /sys/fs/cgroup/cpuset.cpus.effective'; docker run --rm --cpus 1 alpine:3.22 nproc; docker run --rm --cpuset-cpus 99 alpine:3.22 true
4
2
1,3
4
docker: Error response from daemon: Requested CPUs are not available - requested 99, available: 0-3

Run 'docker run --help' for more information
```

- **`4`**: without limits, all four CPUs.
- **`2`** and **`1,3`**: `--cpuset-cpus 1,3` restricts the container to CPUs 1 and 3 ("The first CPU is numbered 0", from the docs), and `nproc` sees it.
- **`4`** with `--cpus 1`: a quota limits time, not CPUs; `nproc` still sees four. A program that starts one thread per CPU starts four and shares one CPU's worth of time.
- **`Requested CPUs are not available - requested 99, available: 0-3`**.

### --cpu-shares: a weight, under contention

`--cpu-shares` sets a weight relative to the default 1024. "This is only enforced when CPU cycles are constrained. When plenty of CPU cycles are available, all containers use as much CPU as they need" (from the docs). Two busy loops pinned to the same CPU:

```console runnable
$ docker rm -f -v busy > /dev/null; docker run -d --name heavy --cpuset-cpus 3 --cpu-shares 2048 alpine:3.22 sh -c 'while :; do :; done' > /dev/null; docker run -d --name light --cpuset-cpus 3 --cpu-shares 1024 alpine:3.22 sh -c 'while :; do :; done' > /dev/null; sleep 6; docker stats --no-stream --format 'table {{.Name}}\t{{.CPUPerc}}' heavy light; docker rm -f -v heavy light > /dev/null
NAME      CPU %
heavy     63.67%
light     36.74%
```

**`63.67%`** against **`36.74%`**, close to 2048 : 1024, two to one. On separate idle CPUs, both would get 100%.

```quiz
id: cpu-shares
question: "Two containers run on an otherwise idle 4-CPU host. One has `--cpu-shares 512`, the other the default. Each runs one busy thread, without `--cpuset-cpus`. How much CPU does each get?"
options:
  - text: "About 33% and 67%"
    why: "Only when they compete for the same CPU, as `heavy` and `light` did on CPU 3."
  - text: "About 100% each"
    correct: true
  - text: "50% each"
    why: "Shares are not a quota."
  - text: "512 and 1024 MHz"
    why: "Shares are relative weights, not clock speeds."
explain: "Shares only matter under contention. With four idle CPUs, each thread gets its own CPU."
```

### Real-time and block I/O weight

```console runnable
$ docker run --rm --cpu-rt-runtime 950000 alpine:3.22 true; docker run --rm --blkio-weight 300 alpine:3.22 true 2>&1 | sed 's/.*error setting cgroup config/error setting cgroup config/; s/docker\/[0-9a-f]\{64\}/docker\/<id>/'
docker: Error response from daemon: kernel does not support CPU real-time scheduler

Run 'docker run --help' for more information
error setting cgroup config for procHooks process: openat2 /sys/fs/cgroup/docker/<id>/io.weight: no such file or directory

Run 'docker run --help' for more information
```

- **`kernel does not support CPU real-time scheduler`**: `--cpu-rt-runtime` needs `CONFIG_RT_GROUP_SCHED`, which this kernel does not have.
- **`io.weight: no such file or directory`**: `--blkio-weight` is accepted by the daemon, but runc cannot find the cgroup file to write: this kernel provides no `io.weight` in the container's cgroup, so the container does not start. `--device-read-bps` and its siblings, which write `io.max`, do work ([[under-the-hood]]).

## Processes

`--pids-limit` caps the number of processes and threads, which stops a fork bomb from taking the host down with it.

```console runnable
$ docker run -d --name forky --pids-limit 10 alpine:3.22 sleep 1d > /dev/null; docker exec forky sh -c 'for i in $(seq 1 12); do sleep 300 & done; sleep 1; echo started'; d=/sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' forky); grep -H . $d/pids.max $d/pids.current $d/pids.events
sh: can't fork: Resource temporarily unavailable
/sys/fs/cgroup/docker/dd41c9080de42b95d06f0965d07550924b784234d1bfb29ca6f18a52f38f0566/pids.max:10
/sys/fs/cgroup/docker/dd41c9080de42b95d06f0965d07550924b784234d1bfb29ca6f18a52f38f0566/pids.current:9
/sys/fs/cgroup/docker/dd41c9080de42b95d06f0965d07550924b784234d1bfb29ca6f18a52f38f0566/pids.events:max 1
```

- **`can't fork: Resource temporarily unavailable`**: `fork` failed with `EAGAIN`, and BusyBox's shell gave up.
- **`pids.max:10`**, **`pids.current:9`**: the `sleep 1d` and the eight `sleep 300` that started before the limit.
- **`pids.events:max 1`**: the limit was hit once.

```console runnable
$ docker exec forky true; echo "exit $?"; docker update --pids-limit 20 forky > /dev/null; docker exec forky true; echo "exit $?"; docker exec forky pkill sleep; docker exec forky ps -o pid,stat,args; cat /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' forky)/pids.current
OCI runtime exec failed: exec failed: unable to start container process: error executing setns process: exit status 1; runc init error(s): nsexec-0[69127]: unable to spawn stage-1: Resource temporarily unavailable
exit 128
exit 0
PID   STAT COMMAND
    1 S    sleep 1d
   14 Z    [sleep]
   15 Z    [sleep]
   16 Z    [sleep]
   17 Z    [sleep]
   18 Z    [sleep]
   19 Z    [sleep]
   20 Z    [sleep]
   21 Z    [sleep]
   35 R    ps -o pid,stat,args
9
```

- **`unable to spawn stage-1: Resource temporarily unavailable`**, exit **128**: `docker exec` needs processes inside the container's cgroup too, for runc's setup. With the limit full, you cannot even get a shell.
- **`exit 0`** after `docker update --pids-limit 20`: the limit changes live.
- **`Z [sleep]`** after `pkill sleep`: the eight sleeps died, but their parent, PID 1 `sleep 1d`, never calls `wait()`. They stay zombies, and **`9`**: zombies still count against `pids.max`.

```console runnable
$ docker run -d --name reaped --init alpine:3.22 sleep 1d > /dev/null; docker exec reaped sh -c 'for i in 1 2 3; do sleep 300 & done'; docker exec reaped pkill -f 'sleep 300'; docker exec reaped ps -o pid,stat,args
PID   STAT COMMAND
    1 S    /sbin/docker-init -- sleep 1d
    7 S    sleep 1d
   23 R    ps -o pid,stat,args
```

With `--init`, PID 1 is **`/sbin/docker-init`**, which reaps orphans: after the same `pkill`, no zombies are left.

## Watching and changing limits

```console runnable
$ docker update --cpus 1 --pids-limit 100 -m 128m --memory-swap 128m limited; docker inspect -f '{{.HostConfig.Memory}} {{.HostConfig.MemorySwap}} {{.HostConfig.NanoCpus}} {{.HostConfig.PidsLimit}}' limited; docker stats --no-stream --format '{{.MemUsage}}' limited
limited
134217728 134217728 1000000000 100
4.723MiB / 128MiB
```

- **`limited`**: `docker update` prints each container it changed.
- **`134217728 134217728 1000000000 100`**: memory and swap 128 MiB, `NanoCpus` 1 CPU (10⁹ nano-CPUs), 100 PIDs.
- **`4.723MiB / 128MiB`**: `docker stats` sees the new limit at once.

```console runnable
$ docker update --help | grep -oE -- '--[a-z-]+' | sort -u | tr '\n' ' '; echo
--blkio-weight --cpu-period --cpu-quota --cpu-rt-period --cpu-rt-runtime --cpu-shares --cpus --cpuset-cpus --cpuset-mems --memory --memory-reservation --memory-swap --pids-limit --restart
```

Everything `docker update` can change: CPU, memory, PIDs, block I/O weight, and the restart policy (*Restart policies*). Not environment, ports, mounts or devices.

```console runnable
$ docker stats --no-stream --format 'table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.NetIO}}\t{{.BlockIO}}\t{{.PIDs}}' limited forky
NAME      CPU %     MEM USAGE / LIMIT   NET I/O         BLOCK I/O     PIDS
limited   0.00%     4.723MiB / 128MiB   2.46kB / 126B   0B / 12.3kB   5
forky     0.00%     616KiB / 1.926GiB   712B / 126B     0B / 0B       9
```

- **`MEM USAGE / LIMIT`**: for `forky`, without `-m`, the limit shown is the host's memory, **`1.926GiB`**.
- **`NET I/O`**: received / sent on the container's network interfaces. **`BLOCK I/O`**: read / written to block devices.
- **`PIDS`**: **`9`** for `forky`, the zombies included.

```command
id: stats-once
question: Print one snapshot of `docker stats` for the container `limited`, without the live updating display.
accept:
  - docker stats --no-stream limited
  - docker container stats --no-stream limited
  - docker stats limited --no-stream
pattern: '^docker (container )?stats( --no-stream)? limited( --no-stream)?$'
```

```mistakes Common mistakes
- **Setting `-m` and forgetting swap.** By default the container may use as much swap again; set `--memory-swap` equal to `-m` for none.
- **Trusting `free` or `nproc` inside a container.** They show the host's memory and CPUs; read `/sys/fs/cgroup/memory.max` and `cpu.max`.
- **Expecting `--cpu-shares` to cap anything.** It is a weight that matters only when CPUs are busy. Use `--cpus` for a ceiling.
- **Ignoring warnings.** `--oom-kill-disable` and `--memory-swappiness` are discarded on cgroup v2, and the container starts anyway.
- **Reading the exit code alone.** The kernel kills one process; if PID 1 survives, the container keeps running or exits 0, with `OOMKilled` true.
- **Low `--pids-limit` with a PID 1 that does not reap.** Zombies fill the limit; use `--init` or a real init.
```

## Practice

```task
id: limited
title: Set limits, then raise one live
goal: |
  Run `nginx:alpine` in the background as `limited`, with a memory limit of **128 MB**, **half a CPU**, and at most **64 processes**. Then, without recreating it, raise the memory limit to **256 MB**, allowing no swap.
hints:
  - "`-m`, `--cpus` and `--pids-limit` when you create it."
  - "`docker update -m 256m --memory-swap 256m limited`"
checks:
  - name: The limits are 256 MB, 0.5 CPU and 64 PIDs
    run: docker inspect -f '{{.HostConfig.Memory}} {{.HostConfig.NanoCpus}} {{.HostConfig.PidsLimit}}' limited
    expect: 268435456 500000000 64
  - name: Swap is not allowed
    run: docker inspect -f '{{.HostConfig.MemorySwap}}' limited
    expect: "268435456"
  - name: docker stats sees the new limit on the running container
    run: docker stats --no-stream --format '{{.MemUsage}}' limited
    match: '.+ / 256MiB'
solution: |
  docker run -d --name limited -m 128m --cpus 0.5 --pids-limit 64 nginx:alpine
  docker update -m 256m --memory-swap 256m limited
```

```task
id: oom
title: Watch the OOM killer work
goal: Run `alpine:3.22` in the foreground as `oom`, with a **32 MB** memory limit and **no swap**, running `tail /dev/zero`. Keep the container when it dies, and confirm why it died.
hints:
  - "`--memory-swap` equal to `-m` means no swap."
  - It dies within a second or two.
checks:
  - name: The kernel killed oom for using too much memory
    run: docker inspect -f '{{.State.OOMKilled}} {{.State.ExitCode}}' oom
    expect: true 137
  - name: It had a 32 MB limit and no swap
    run: docker inspect -f '{{.HostConfig.Memory}} {{.HostConfig.MemorySwap}}' oom
    expect: 33554432 33554432
solution: docker run --name oom -m 32m --memory-swap 32m alpine:3.22 tail /dev/zero
```

```task
id: forky
title: Cap the process count
goal: |
  Run `alpine:3.22` in the background as `forky`, running `sleep 1d`, allowed **20 processes** at most. Then try to start 30 background `sleep` processes inside it with `docker exec`, and watch the errors.
hints:
  - "`docker exec forky sh -c 'for i in $(seq 1 30); do sleep 100 & done'`"
checks:
  - name: forky is running with a limit of 20 processes
    run: docker inspect -f '{{.HostConfig.PidsLimit}} {{.State.Running}}' forky
    expect: 20 true
  - name: The limit was hit
    run: |
      awk '{print ($2 > 0) ? "hit" : "never"}' /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' forky)/pids.events
    expect: hit
solution: |
  docker run -d --name forky --pids-limit 20 alpine:3.22 sleep 1d
  docker exec forky sh -c 'for i in $(seq 1 30); do sleep 100 & done'
```

```exercise
id: limits-report
title: Report memory limits
prompt: |
  Write a script that prints one line per **running** container: its name and its memory limit in MiB, separated by a space. Print `unlimited` for containers without a memory limit. For example, `lim-a 64` and `lim-b unlimited`.

  The checker starts `lim-a` with `-m 64m` and `lim-b` without a limit, then runs your script.
file: /home/learner/lab/m02/limits.sh
lang: shell
starter: |
  #!/bin/sh
  # one line per running container: NAME LIMIT_MIB (or unlimited)
lint:
  - name: Reads the memory limit from HostConfig
    match: 'HostConfig\.Memory'
before: |
  docker rm -f -v lim-a lim-b >/dev/null 2>&1
  docker run -d --name lim-a -m 64m alpine:3.22 sleep 1d >/dev/null
  docker run -d --name lim-b alpine:3.22 sleep 1d >/dev/null
checks:
  - name: lim-a shows 64
    run: sh /home/learner/lab/m02/limits.sh | grep -x 'lim-a 64'
    expect: lim-a 64
  - name: lim-b shows unlimited
    run: sh /home/learner/lab/m02/limits.sh | grep -x 'lim-b unlimited'
    expect: lim-b unlimited
  - name: One line per running container
    run: '[ "$(sh /home/learner/lab/m02/limits.sh | wc -l)" -eq "$(docker ps -q | wc -l)" ] && echo match'
    expect: match
solution: |
  #!/bin/sh
  # one line per running container: NAME LIMIT_MIB (or unlimited)
  for id in $(docker ps -q); do
    docker inspect -f '{{.Name}} {{.HostConfig.Memory}}' "$id" | while read -r name mem; do
      name=${name#/}
      if [ "$mem" -eq 0 ]; then
        echo "$name unlimited"
      else
        echo "$name $((mem / 1024 / 1024))"
      fi
    done
  done
```
