---
id: resource-limits
title: Memory, CPU, and PID limits
summary: By default a container may use all the memory and CPU the host has. One runaway container can starve every other one. Learn to cap memory, CPU time and process count, to watch usage live, to change limits without a restart, and to recognize a container the kernel killed for using too much memory.
minutes: 16
objectives:
  - Set hard memory limits with `-m`, and explain `--memory-swap` and `--memory-reservation`
  - Limit CPU time with `--cpus`, and weight it with `--cpu-shares`
  - Cap the number of processes with `--pids-limit`
  - Watch usage with `docker stats`, raise limits with `docker update`, and spot an OOM kill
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
  - title: "Control Group v2 (Linux kernel docs)"
    url: https://docs.kernel.org/admin-guide/cgroup-v2.html
    kind: reference
    note: "The kernel interface behind every limit in this lesson: memory.max, cpu.max, pids.max and friends."
  - title: "cgroups(7)"
    url: https://man7.org/linux/man-pages/man7/cgroups.7.html
    kind: reference
    note: "A shorter tour of control groups, versions 1 and 2, from the Linux man pages."
  - title: "Runtime metrics"
    url: https://docs.docker.com/engine/containers/runmetrics/
    kind: docs
    note: "What docker stats reads, and where to find the raw cgroup numbers yourself."
  - title: "Taming the OOM killer (LWN)"
    url: https://lwn.net/Articles/317814/
    kind: article
    note: "How the kernel picks a process to kill when memory runs out, and why that matters for containers."
  - title: "Resource Management for Pods and Containers (Kubernetes)"
    url: https://kubernetes.io/docs/concepts/configuration/manage-resources-containers/
    kind: docs
    note: "Requests and limits in Kubernetes map onto exactly these cgroup settings."
---

## Why limit anything

Containers share one kernel and one pool of hardware. Without limits, a memory leak in one container can push the whole host out of memory, and the kernel then starts killing processes, possibly ones that have nothing to do with the leak. Limits turn "the host is in trouble" into "that one container is in trouble".

Docker enforces limits through **control groups** (cgroups), the kernel feature you met in [[containers-from-zero]]. Every container gets its own cgroup, and `docker run` flags set its values.

```diagram resource-limits
```

## Memory

`-m` (`--memory`) sets a **hard limit**. The container can never use more. The smallest value Docker accepts is 6 MB. Units are `b`, `k`, `m` and `g`.

```sh
docker run -d --name limited -m 128m nginx:alpine
docker stats --no-stream limited
```

```console
$ docker stats --no-stream limited
CONTAINER ID   NAME      CPU %     MEM USAGE / LIMIT   MEM %     NET I/O       BLOCK I/O   PIDS
b214a1611a28   limited   0.00%     11.6MiB / 128MiB    9.05%     1.1kB / 126B  0B / 0B     9
```

Two related flags:

- `--memory-swap` is the total of memory **plus** swap. If you set only `-m`, it defaults to twice the memory, so the container may also use as much swap as memory. Set it equal to `-m` to allow no swap at all, or to `-1` for unlimited swap.
- `--memory-reservation` is a **soft limit**, below the hard one. It only matters when the host runs short of memory: then Docker pushes the container back toward the reservation.

When a process tries to go past the hard limit, the kernel's **OOM killer** (out of memory) kills it. The container exits with code **137**, and Docker records why:

```console
$ docker run --name oom-demo -m 32m --memory-swap 32m alpine tail /dev/zero
$ echo $?
137
$ docker inspect -f '{{.State.OOMKilled}} {{.State.ExitCode}}' oom-demo
true 137
```

`tail /dev/zero` looks for the last line of an endless stream with no newlines, so it keeps everything in memory until it is killed. Exit code 137 alone only tells you SIGKILL; `OOMKilled: true` tells you memory was the reason.

```quiz
id: swap-default
question: You run a container with `-m 300m` and no other memory flags. How much memory plus swap can it use in total?
options:
  - 300 MB
  - text: 600 MB
    correct: true
  - Unlimited
  - It depends on the host's free memory only
explain: Without `--memory-swap`, Docker sets it to twice `-m`. Use `--memory-swap 300m` to forbid swap.
```

```quiz
id: oom-137
question: A container died with exit code 137. How do you find out whether it ran out of memory?
options:
  - Exit code 137 always means out of memory
  - text: "Check `docker inspect -f '{{.State.OOMKilled}}' NAME`"
    correct: true
  - Run `docker stats` on the stopped container
  - Look for 137 in `docker logs`
explain: 137 means the process received SIGKILL, which also happens after a `docker stop` timeout. `OOMKilled` says whether the kernel's OOM killer did it.
```

## CPU

CPU works differently from memory: running out of it makes things slow, not dead.

- `--cpus 0.5` caps the container at **half a CPU's worth** of time. The kernel measures in periods of 100 ms and throttles the container once it has used 50 ms in a period. On a 4-core host, `--cpus 2` means up to two cores' worth, spread over any cores.
- `--cpu-shares` is a **relative weight**, 1024 by default. It only matters when containers compete for CPU. A container with 2048 gets more time than one with 1024 under load, and all of it when the others are idle. On cgroup v2 the runtime maps shares to `cpu.weight` on a curve, 1024 to 100 and 2048 to 174, so "more" is about 1.7 times, not exactly double.
- `--cpuset-cpus 0,1` pins the container to specific cores.

```sh
docker run -d --name spin --cpus 0.25 busybox sh -c 'while :; do :; done'
docker stats --no-stream spin
docker rm -f spin
```

The busy loop wants 100% of a core. `docker stats` shows it held near 25%. Docker refuses a `--cpus` value larger than the number of CPUs it can see, with an error such as `range of CPUs is from 0.01 to 2.00, as there are only 2 CPUs available`.

```quiz
id: cpu-shares
question: Two containers run CPU-heavy work on a busy host. A has `--cpu-shares 2048`, B has the default. What happens when B goes idle?
options:
  - A stays at two thirds of the CPU
  - text: A can use all the CPU time that is free
    correct: true
  - A is throttled to 2 CPUs
  - B keeps its third reserved
explain: Shares are weights that apply only under contention. They never reserve or cap anything. Use `--cpus` for a hard cap.
```

## Processes

A fork bomb, or just a buggy worker pool, can create processes until the host cannot start new ones. `--pids-limit` caps how many processes and threads the container may have:

```console
$ docker run -d --name forky --pids-limit 20 alpine sleep 1d
$ docker exec forky sh -c 'for i in $(seq 1 30); do sleep 100 & done'
sh: can't fork: Resource temporarily unavailable
```

The container keeps running. Only the attempts over the limit fail.

## Watching and changing limits

`docker stats` streams live usage for every running container. `--no-stream` prints one snapshot, and `--format` picks columns:

```sh
docker stats --no-stream --format 'table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.PIDs}}'
```

`docker update` changes the resource limits of a running container **without restarting it**. Memory has one catch: the new `-m` cannot be higher than the current `--memory-swap`, so raise both together:

```console
$ docker update -m 512m limited
Error response from daemon: Cannot update container ...: Memory limit should be smaller than already set memoryswap limit, update the memoryswap at the same time
$ docker update -m 512m --memory-swap 512m limited
limited
```

The limits are stored in `HostConfig`: `Memory` in bytes, `NanoCpus` in billionths of a CPU, and `PidsLimit`:

```console
$ docker inspect -f '{{.HostConfig.Memory}} {{.HostConfig.NanoCpus}} {{.HostConfig.PidsLimit}}' limited
536870912 0 <no value>
```

```tip Look from inside, too
On a host with cgroup v2, the container can read its own limits from `/sys/fs/cgroup`. `docker exec limited cat /sys/fs/cgroup/memory.max` prints the limit in bytes, and `cpu.max` prints the quota and period, such as `50000 100000` for `--cpus 0.5`.
```

```command
id: stats-once
question: Print one snapshot of resource usage for the container `limited`, without streaming.
accept:
  - docker stats --no-stream limited
  - docker container stats --no-stream limited
  - docker stats limited --no-stream
pattern: '^docker (container )?stats (--no-stream limited|limited --no-stream)$'
```

```mistakes
- **Running production containers with no memory limit.** One leak can take the host down with it.
- **Raising `-m` alone with `docker update`.** Raise `--memory-swap` in the same command.
- **Treating `--cpu-shares` as a cap.** It is a weight. Use `--cpus` to cap.
- **Reading exit code 137 as "out of memory".** Check `OOMKilled`.
- **Setting a limit below what the app needs to start.** It gets killed during startup and, with a restart policy, loops.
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
goal: Run `alpine` in the foreground as `oom`, with a **32 MB** memory limit and **no swap**, running `tail /dev/zero`. Keep the container when it dies, and confirm why it died.
hints:
  - "`--memory-swap` equal to `-m` means no swap."
  - It dies within a second or two.
checks:
  - name: The kernel killed oom for using too much memory
    run: docker inspect -f '{{.State.OOMKilled}} {{.State.ExitCode}}' oom
    expect: true 137
  - name: It had a 32 MB limit
    run: docker inspect -f '{{.HostConfig.Memory}} {{.HostConfig.MemorySwap}}' oom
    expect: 33554432 33554432
solution: docker run --name oom -m 32m --memory-swap 32m alpine tail /dev/zero
```

```task
id: forky
title: Cap the process count
goal: |
  Run `alpine` in the background as `forky`, running `sleep 1d`, allowed **20 processes** at most. Then try to start 30 background `sleep` processes inside it with `docker exec`, and watch the errors.
hints:
  - "`docker exec forky sh -c 'for i in $(seq 1 30); do sleep 100 & done'`"
checks:
  - name: forky is running with a limit of 20 processes
    run: docker inspect -f '{{.HostConfig.PidsLimit}} {{.State.Running}}' forky
    expect: 20 true
solution: |
  docker run -d --name forky --pids-limit 20 alpine sleep 1d
  docker exec forky sh -c 'for i in $(seq 1 30); do sleep 100 & done'
```

```exercise
id: limits-report
title: Report memory limits
prompt: |
  Write a script that prints one line per **running** container: its name and its memory limit in MiB, separated by a space. Print `unlimited` for containers without a memory limit. For example:

  ```
  lim-a 64
  lim-b unlimited
  ```

  The checker starts `lim-a` with `-m 64m` and `lim-b` without a limit, then runs your script.
file: /root/lab/m02/limits.sh
lang: shell
starter: |
  #!/bin/sh
  # one line per running container: NAME LIMIT_MIB (or unlimited)
lint:
  - name: Reads the memory limit from HostConfig
    match: 'HostConfig\.Memory'
before: |
  docker rm -f lim-a lim-b >/dev/null 2>&1
  docker run -d --name lim-a -m 64m alpine sleep 1d >/dev/null
  docker run -d --name lim-b alpine sleep 1d >/dev/null
checks:
  - name: lim-a shows 64
    run: sh /root/lab/m02/limits.sh | grep -x 'lim-a 64'
    expect: lim-a 64
  - name: lim-b shows unlimited
    run: sh /root/lab/m02/limits.sh | grep -x 'lim-b unlimited'
    expect: lim-b unlimited
  - name: One line per running container
    run: '[ "$(sh /root/lab/m02/limits.sh | wc -l)" -eq "$(docker ps -q | wc -l)" ] && echo match'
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
