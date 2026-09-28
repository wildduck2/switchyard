---
id: cgroups-by-hand
title: Cgroups by hand
summary: "Every resource limit in Docker ends up as a number in a file under /sys/fs/cgroup. Find a container's files, read and change its limits there, and build a cgroup of your own with mkdir and echo."
minutes: 16
objectives:
  - Find a container's cgroup v2 directory and map docker run flags to its files
  - Change limits on a running container and see the files change
  - Create a cgroup by hand, set memory and CPU limits, and put a process in it
  - Read the counters behind an OOM kill and CPU throttling
sources:
  - title: Control Group v2 (kernel documentation)
    url: https://docs.kernel.org/admin-guide/cgroup-v2.html
  - title: cgroups(7)
    url: https://man7.org/linux/man-pages/man7/cgroups.7.html
  - title: Runtime metrics
    url: https://docs.docker.com/engine/containers/runmetrics/
  - title: docker container update
    url: https://docs.docker.com/reference/cli/docker/container/update/
resources:
  - title: "Resource constraints"
    url: https://docs.docker.com/engine/containers/resource_constraints/
    kind: docs
    note: "Every memory, CPU and GPU flag docker run has, with what each one limits."
  - title: "What even is a container: namespaces and cgroups"
    url: https://jvns.ca/blog/2016/10/10/what-even-is-a-container/
    kind: article
    note: "Julia Evans on the two kernel features side by side, short and friendly."
---

## A tree of directories

A **control group** (cgroup) is a set of processes whose resource use the kernel counts and limits together. In cgroup v2, which Docker uses on current Linux, cgroups form one tree, mounted at `/sys/fs/cgroup`:

- Each **directory** is a cgroup. `mkdir` creates one and `rmdir` removes it.
- Its **files** are the controls and counters: `memory.max`, `cpu.max`, `pids.current`…
- `cgroup.procs` lists the processes in it. Writing a PID there moves that process in.

```diagram cgroup-tree
The cgroup tree in a sandbox node: your shell and dockerd in init, each container in docker, and one of your own.
```

Which cgroup is your shell in?

```sh
cat /proc/self/cgroup
docker info -f '{{.CgroupDriver}} {{.CgroupVersion}}'
```

```console
0::/init
cgroupfs 2
```

The path is relative to the node's own view of the tree: the node runs in a cgroup namespace, so its part of the host's tree appears as the root. Its processes sit in `/init` because of a v2 rule: a cgroup that hands controllers down to children cannot hold processes itself, so the root's processes had to move into a leaf.

`cgroupfs` is the cgroup driver: Docker writes the directories itself, under `/sys/fs/cgroup/docker/`. On a host with systemd, Docker's default driver is `systemd` instead, and a container's cgroup is `/sys/fs/cgroup/system.slice/docker-<id>.scope`. The files inside are the same.

## A container's files

```sh
docker run -d --name limited --memory 64m --cpus 0.5 --pids-limit 100 alpine sleep 3000
cd /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' limited)
cat memory.max memory.swap.max cpu.max pids.max cgroup.procs
cd /root/lab
```

```console
67108864
67108864
50000 100000
100
1893
```

Each flag is a number in a file:

| docker run | File | Means |
| --- | --- | --- |
| `--memory 64m` | `memory.max` | Hard limit in bytes; past it the kernel reclaims, then OOM-kills |
| `--memory-swap` | `memory.swap.max` | Swap allowed on top. Docker's flag is memory plus swap, the file is swap alone |
| `--memory-reservation` | `memory.low` | Memory protected from reclaim under pressure |
| `--cpus 0.5` | `cpu.max` | `50000 100000`: 50 ms of CPU time in every 100 ms period |
| `--cpu-shares` | `cpu.weight` | Relative share when CPUs are busy, converted to the 1 to 10000 scale; default 100 |
| `--pids-limit 100` | `pids.max` | Most processes and threads at once |
| `--cpuset-cpus 0,1` | `cpuset.cpus` | Which CPUs it may run on |

The counters beside them are what `docker stats` reads: `memory.current`, `pids.current`, `cpu.stat`, and `memory.events`, which counts OOM kills.

From inside the container, its own cgroup is the root of the tree, thanks to its cgroup namespace:

```sh
docker exec limited cat /proc/self/cgroup /sys/fs/cgroup/memory.max
```

```console
0::/
67108864
```

## Changing limits on a running container

`docker update` rewrites the same files, with no restart:

```sh
docker update --cpus 1.5 limited
cat /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' limited)/cpu.max
```

```console
150000 100000
```

Memory has one trap. `--memory 64m` also set memory plus swap to twice that, 128 MiB, and an update cannot raise memory above the memory plus swap already set:

```console
$ docker update --memory 512m limited
Error response from daemon: Cannot update container 091fd617d5ef…: Memory limit should be smaller than already set memoryswap limit, update the memoryswap at the same time
```

Raising both at once works: `docker update --memory 512m --memory-swap 1g limited`. Even a raise that fits is worth checking: going from 64m to 128m leaves memory plus swap at 128m, so `memory.swap.max` drops to 0.

```quiz
id: cpu-max
question: "A container's `cpu.max` reads `25000 100000`. Which flag produced it?"
options:
  - text: "`--cpus 0.25`"
    correct: true
  - text: "`--cpu-shares 256`"
    why: Shares become cpu.weight, a relative weight with no hard cap.
  - text: "`--cpus 25`"
    why: That would be 2500000 in every 100000.
  - text: "`--cpuset-cpus 0`"
    why: That pins it to CPU 0 through cpuset.cpus.
explain: 25 ms of CPU time per 100 ms period is a quarter of one CPU.
```

```task
id: read-limits
title: Read the limits from the files
goal: "Container **mystery** was started with some limits. Without `docker inspect`, read them from its cgroup directory and write `/root/lab/cg/mystery.txt` with three lines: the contents of its `memory.max`, `cpu.max` and `pids.max`, in that order."
hints:
  - "The directory is `/sys/fs/cgroup/docker/<full container id>`."
  - "`cat` with three files prints them in order, one per line."
setup: |
  mkdir -p /root/lab/cg
  docker rm -f mystery >/dev/null 2>&1
  docker run -d --name mystery --memory 96m --cpus 0.25 --pids-limit 42 alpine sleep 3000 >/dev/null
checks:
  - name: The file holds memory.max, cpu.max and pids.max
    run: cat /root/lab/cg/mystery.txt
    expect: |-
      100663296
      25000 100000
      42
solution: |
  cd /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' mystery) && cat memory.max cpu.max pids.max > /root/lab/cg/mystery.txt; cd /root/lab
```

```task
id: raise-limits
title: More room, no restart
goal: "Container **limited** runs with `--memory 64m`. Without restarting it, give it **256 MiB** of memory and **half a CPU**."
hints:
  - "`docker update --memory … --cpus …`"
  - "Read the error: memory plus swap has to grow too, with `--memory-swap`."
setup: |
  mkdir -p /root/lab/cg
  docker rm -f limited >/dev/null 2>&1
  docker run -d --name limited --memory 64m alpine sleep 3000 >/dev/null
  docker inspect -f '{{.State.StartedAt}}' limited > /root/lab/cg/limited-started
checks:
  - name: memory.max is 256 MiB
    run: cat /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' limited)/memory.max
    expect: "268435456"
  - name: cpu.max is half a CPU
    run: cat /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' limited)/cpu.max
    expect: 50000 100000
  - name: limited was not restarted
    run: '[ "$(docker inspect -f "{{.State.StartedAt}}" limited)" = "$(cat /root/lab/cg/limited-started)" ] && echo same'
    expect: same
solution: docker update --memory 256m --memory-swap 512m --cpus 0.5 limited
```

## A cgroup of your own

Nothing about these files is Docker's. Make a directory and the kernel fills it:

```sh
mkdir /sys/fs/cgroup/demo
ls /sys/fs/cgroup/demo | grep -E '^(memory|cpu|pids)\.(max|current|events|stat)$'
cat /sys/fs/cgroup/demo/memory.max
```

```console
cpu.max
cpu.stat
memory.current
memory.events
memory.max
memory.stat
pids.current
pids.events
pids.max
max
```

Set limits by writing to the files. The kernel accepts suffixes like `M` and stores bytes:

```sh
echo 50M > /sys/fs/cgroup/demo/memory.max
echo "20000 100000" > /sys/fs/cgroup/demo/cpu.max
cat /sys/fs/cgroup/demo/memory.max
```

```console
52428800
```

A process joins by writing its PID to `cgroup.procs`, and its children are born inside. The usual trick is a shell that moves itself in and then `exec`s the real command, which keeps the same PID:

```sh
sh -c 'echo $$ > /sys/fs/cgroup/demo/cgroup.procs; exec tail /dev/zero'
grep oom /sys/fs/cgroup/demo/memory.events
```

```console
Killed
oom 1
oom_kill 1
```

`tail /dev/zero` waits for a newline that never comes, holding everything in memory. At 50 MiB the kernel killed it, exactly what happens to a container over its `--memory`, and what makes `docker inspect` report `OOMKilled`. CPU is limited, not killed:

```sh
sh -c 'echo $$ > /sys/fs/cgroup/demo/cgroup.procs; timeout 3 sh -c "while :; do :; done"'
grep throttled /sys/fs/cgroup/demo/cpu.stat
```

```console
nr_throttled 87
throttled_usec 6872503
```

The busy loop wanted a whole CPU and got 20% of one; the kernel paused it 87 times. A cgroup with processes in it cannot be removed. `cgroup.kill` kills everything in it, and then `rmdir` works:

```sh
echo 1 > /sys/fs/cgroup/demo/cgroup.kill
rmdir /sys/fs/cgroup/demo
```

```task
id: capped
title: Build a cgroup
goal: "Create the cgroup `/sys/fs/cgroup/capped` with a memory limit of **50M** and **20%** of one CPU, and leave `sleep 3000` running in it in the background."
hints:
  - "`echo \"20000 100000\"` is 20 ms per 100 ms."
  - "`sh -c 'echo $$ > …/cgroup.procs; exec sleep 3000' &`"
checks:
  - name: memory.max is 50M
    run: cat /sys/fs/cgroup/capped/memory.max
    expect: "52428800"
  - name: cpu.max is 20% of a CPU
    run: cat /sys/fs/cgroup/capped/cpu.max
    expect: 20000 100000
  - name: sleep 3000 runs in it
    run: for p in $(cat /sys/fs/cgroup/capped/cgroup.procs); do tr '\0' ' ' < /proc/$p/cmdline; echo; done | grep -c '^sleep 3000 $'
    match: '[1-9][0-9]*'
solution: |
  mkdir /sys/fs/cgroup/capped
  echo 50M > /sys/fs/cgroup/capped/memory.max
  echo "20000 100000" > /sys/fs/cgroup/capped/cpu.max
  sh -c 'echo $$ > /sys/fs/cgroup/capped/cgroup.procs; exec sleep 3000' &
```

```mistakes Common mistakes
- **Writing a PID into a cgroup that has children with controllers.** v2 allows processes only in leaves of the controller tree. Make a child cgroup and use that.
- **Reading `memory.swap.max` as Docker's `--memory-swap`.** The file is swap alone; Docker's flag counts memory and swap together.
- **`rmdir` on a busy cgroup.** "Resource busy" means processes are still in it. Move them out or write 1 to `cgroup.kill` first.
```
