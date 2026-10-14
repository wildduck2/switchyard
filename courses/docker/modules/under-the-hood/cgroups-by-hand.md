---
id: cgroups-by-hand
title: Cgroups by hand
summary: "Every resource limit in Docker ends up as a number in a file under /sys/fs/cgroup. Map each docker run flag to its file and value (including the swap subtraction and the curve from shares to weights), change limits live, see docker pause freeze a cgroup, read the counters behind docker stats, OOM kills, PID and I/O limits, and build, populate, limit and remove a cgroup of your own."
minutes: 43
objectives:
  - "Read a process's cgroup, the cgroup driver and the node's cgroup tree, and explain the no-internal-process rule"
  - "Map docker run's memory, CPU, cpuset, PID and I/O flags to cgroup v2 files and values, including memory.swap.max and cpu.weight"
  - "Change limits with docker update and predict the memoryswap error and the swap a raise leaves"
  - "Explain docker pause as cgroup.freeze, and how docker stats computes memory usage"
  - "Read OOM, PID and throttling counters in memory.events, pids.events and cpu.stat"
  - "Explain why the cgroup filesystem is read-only in a container, and what writable-cgroups and --privileged change"
  - "Create a cgroup, set limits, move a process in, enable controllers for children, and remove it with cgroup.kill"
sources:
  - title: Control Group v2 (kernel documentation)
    url: https://docs.kernel.org/admin-guide/cgroup-v2.html
  - title: cgroups(7)
    url: https://man7.org/linux/man-pages/man7/cgroups.7.html
  - title: Resource constraints
    url: https://docs.docker.com/engine/containers/resource_constraints/
  - title: Runtime metrics
    url: https://docs.docker.com/engine/containers/runmetrics/
  - title: docker container update
    url: https://docs.docker.com/reference/cli/docker/container/update/
  - title: docker container pause
    url: https://docs.docker.com/reference/cli/docker/container/pause/
resources:
  - title: "opencontainers/cgroups: utils.go"
    url: https://github.com/opencontainers/cgroups/blob/v0.0.6/utils.go
    kind: reference
    note: "The conversions runc applies: CPU shares to weights, memory-swap to swap, blkio weight to io weight."
  - title: "docker/cli: stats_helpers.go"
    url: https://github.com/docker/cli/blob/v29.8.1/cli/command/container/stats_helpers.go
    kind: reference
    note: "How docker stats turns cgroup counters into its MEM USAGE and CPU % columns."
  - title: "Moby: daemon/oci_linux.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/oci_linux.go
    kind: reference
    note: "Where dockerd decides whether the cgroup filesystem is read-only."
  - title: "What even is a container: namespaces and cgroups"
    url: https://jvns.ca/blog/2016/10/10/what-even-is-a-container/
    kind: article
    note: "Julia Evans on the two kernel features side by side, short and friendly."
---
## A tree of directories

A **control group** (cgroup) is a set of processes whose use of memory, CPU, I/O and process slots the kernel counts and limits together. Docker turns every resource flag of `docker run` into numbers in a cgroup's files. In cgroup v2, which Docker uses on current Linux, all cgroups form one tree, a filesystem mounted at `/sys/fs/cgroup`:

- Each **directory** is a cgroup. `mkdir` creates one, `rmdir` removes it.
- Its **files** are the controls and the counters: `memory.max`, `cpu.max`, `pids.current`…
- **`cgroup.procs`** lists the processes in it. "A process can be migrated into a cgroup by writing its PID to the target cgroup's "cgroup.procs" file" (from the docs, the kernel's `cgroup-v2.rst`), and its children are born there.

```diagram cgroup-tree
The cgroup tree in a sandbox node: your shell and dockerd in init, each container in docker, and one of your own.
```

Which cgroup is your shell in, and how does Docker manage them?

```console runnable
$ cat /proc/self/cgroup; docker info -f '{{.CgroupDriver}} {{.CgroupVersion}}'; grep cgroup2 /proc/self/mountinfo | cut -d' ' -f4,5,9,10,11
0::/init
cgroupfs 2
/ /sys/fs/cgroup cgroup2 cgroup rw
```

- **`0::/init`**: cgroup v2 has a single hierarchy, number **0**, with no controller list in the middle field; the path is **`/init`**.
- **`cgroupfs 2`**: the **cgroup driver** and the version. With `cgroupfs`, dockerd (through runc) creates the directories itself, under `/sys/fs/cgroup/docker/`. On a host that boots with systemd, Docker's default driver is `systemd`, and a container's cgroup is `/sys/fs/cgroup/system.slice/docker-<id>.scope`, created through systemd. The files inside are the same.
- **`/ /sys/fs/cgroup cgroup2 cgroup rw`**: from `mountinfo`, the root of the mount (**`/`**), where it is mounted, the filesystem type **`cgroup2`**, and **`rw`**. The node runs in a cgroup namespace (*Namespaces by hand*), so its own part of the machine's tree appears here as the whole tree.

```console runnable
$ cd /sys/fs/cgroup; ls -F | grep /; cat cgroup.controllers; cat cgroup.subtree_control; wc -l < init/cgroup.procs; wc -l < cgroup.procs
docker/
init/
cpuset cpu io memory hugetlb pids rdma
cpuset cpu io memory hugetlb pids rdma
11
0
```

- **`docker/`** and **`init/`**: the two children of the node's root. Containers live under `docker`; the node's own processes, the shell and dockerd among them, in `init`.
- **`cgroup.controllers`**: **`cpuset cpu io memory hugetlb pids rdma`**, the controllers available here.
- **`cgroup.subtree_control`**: the same list: every controller is turned on for the children, so `docker/` and `init/` get files for each.
- **`11`** processes in `init`, **`0`** in the root itself. That is not a choice:

```console runnable
$ sudo bash -c 'echo $$ > /sys/fs/cgroup/cgroup.procs'; echo "exit $?"; cat /sys/fs/cgroup/docker/cgroup.subtree_control
bash: line 1: echo: write error: Device or resource busy
exit 1
cpuset cpu io memory hugetlb pids rdma
```

**`write error: Device or resource busy`** (`EBUSY`; `bash -c` rather than `sh -c`, because the node's `sh`, dash, reports any failed `echo` as `I/O error`): the root here refuses processes, because it hands controllers down. "Non-root cgroups can distribute domain resources to their children only when they don't have any processes of their own" (from the docs, `cgroup-v2.rst`, *No Internal Process Constraint*). The machine's real root is exempt, but this is only the node's view of a cgroup deeper in the tree, so the rule applies, and the node's processes sit in `init`. `docker/` hands down all seven controllers too, so it holds no processes either; each container is a leaf below it.

```console runnable
$ ls /sys/fs/cgroup/init | wc -l; ls /sys/fs/cgroup/init | sed 's/\..*//' | sort | uniq -c | sort -rn
85
     28 hugetlb
     20 memory
     12 cgroup
      8 cpu
      7 cpuset
      5 pids
      3 io
      2 rdma
```

**`85`** files in one cgroup, by prefix: **`hugetlb`** (28, several per huge page size), **`memory`** (20), **`cgroup`** (12, the core files every cgroup has), **`cpu`** (8), **`cpuset`** (7), **`pids`** (5), **`io`** (3) and **`rdma`** (2).

## A container's files

Start a container with one flag per controller:

```sh runnable
docker run -d --name limited --memory 64m --memory-reservation 32m --cpus 0.5 --cpu-shares 512 --cpuset-cpus 0 --pids-limit 100 alpine:3.22 sleep 3000
```

Its cgroup is `/sys/fs/cgroup/docker/<full container ID>`:

```console runnable
$ cd /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' limited); grep -H . memory.max memory.swap.max memory.low memory.high cpu.max cpu.weight cpuset.cpus pids.max cgroup.procs
memory.max:67108864
memory.swap.max:67108864
memory.low:33554432
memory.high:max
cpu.max:50000 100000
cpu.weight:59
cpuset.cpus:0
pids.max:100
cgroup.procs:20682
```

And what Docker stored for the same flags:

```console runnable
$ docker inspect -f '{{json .HostConfig}}' limited | jq -c '{Memory, MemorySwap, MemoryReservation, NanoCpus, CpuShares, CpusetCpus, PidsLimit}'
{"Memory":67108864,"MemorySwap":134217728,"MemoryReservation":33554432,"NanoCpus":500000000,"CpuShares":512,"CpusetCpus":"0","PidsLimit":100}
```

Flag by flag:

| docker run | `HostConfig` | File | Value | Means (from `cgroup-v2.rst`) |
| --- | --- | --- | --- | --- |
| `--memory 64m` | `Memory` 67108864 | `memory.max` | 67108864 | The hard limit; past it the kernel reclaims, then OOM-kills |
| (default) | `MemorySwap` 134217728 | `memory.swap.max` | 67108864 | "Swap usage hard limit" |
| `--memory-reservation 32m` | `MemoryReservation` | `memory.low` | 33554432 | "Best-effort memory protection" from reclaim |
| (none) | | `memory.high` | `max` | No `docker run` flag sets it |
| `--cpus 0.5` | `NanoCpus` 500000000 | `cpu.max` | `50000 100000` | "up to $MAX in each $PERIOD" |
| `--cpu-shares 512` | `CpuShares` | `cpu.weight` | 59 | Relative weight, 1 to 10000 |
| `--cpuset-cpus 0` | `CpusetCpus` | `cpuset.cpus` | 0 | The CPUs it may run on |
| `--pids-limit 100` | `PidsLimit` | `pids.max` | 100 | "Hard limit of number of processes" |

- **`cgroup.procs: 20682`**: one process, `sleep 3000`, by its node PID.
- **`MemorySwap 134217728`** but **`memory.swap.max 67108864`**: Docker's flag counts memory **plus** swap. With `--memory` alone, "the container can use as much swap as the --memory setting, if the host has swap memory configured" (from the docs, *Resource constraints*), so Docker stores twice 64 MiB. The cgroup file is swap **alone**, and runc subtracts:

```go
func ConvertMemorySwapToCgroupV2Value(memorySwap, memory int64) (int64, error) {
	switch {
	case memory == -1 && memorySwap == 0:
		// For compatibility with cgroup1 controller, set swap to unlimited in
		// case the memory is set to unlimited and the swap is not explicitly set,
		// treating the request as "set both memory and swap to unlimited".
		return -1, nil
	case memorySwap == -1, memorySwap == 0:
		// Treat -1 ("max") and 0 ("unset") swap as is.
		return memorySwap, nil
	case memory == -1:
		// Unlimited memory, so treat swap as is.
		return memorySwap, nil
	case memory == 0:
		// Unset or unknown memory, can't calculate swap.
		return 0, errors.New("unable to set swap limit without memory limit")
	case memory < 0:
		// Does not make sense to subtract a negative value.
		return 0, fmt.Errorf("invalid memory value: %d", memory)
	case memorySwap < memory:
		// Sanity check.
		return 0, errors.New("memory+swap limit should be >= memory limit")
	}

	return memorySwap - memory, nil
}
```

  134217728 − 67108864 = **67108864** (from the source, `opencontainers/cgroups` v0.0.6 `utils.go`, the library runc 1.5.1 uses).
- **`cpu.max 50000 100000`**: `NanoCpus` is CPUs in billionths; runc writes it as a quota per 100 ms period: 0.5 × 100000 = **50000** µs. *Resource constraints* says the same of `--cpus="1.5"`: "the equivalent of setting --cpu-period="100000" and --cpu-quota="150000"".
- **`cpu.weight 59`**: `--cpu-shares` is a cgroup v1 number, default 1024. cgroup v2 has `cpu.weight`, default 100, range 1 to 10000. runc converts:

```go
func ConvertCPUSharesToCgroupV2Value(cpuShares uint64) uint64 {
	// The value of 0 means "unset".
	if cpuShares == 0 {
		return 0
	}
	if cpuShares <= 2 {
		return 1
	}
	if cpuShares >= 262144 {
		return 10000
	}
	l := math.Log2(float64(cpuShares))
	// Quadratic function which fits min, max, and default.
	exponent := (l*l+125*l)/612.0 - 7.0/34.0

	return uint64(math.Ceil(math.Pow(10, exponent)))
}
```

A container without flags, for comparison:

```console runnable
$ docker run -d --name plain alpine:3.22 sleep 3000 >/dev/null; cd /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' plain); grep -H . memory.max memory.swap.max memory.low cpu.max cpu.weight cpuset.cpus pids.max
memory.max:max
memory.swap.max:max
memory.low:0
cpu.max:max 100000
cpu.weight:100
pids.max:max
```

- **`max`** for memory, swap, and pids; **`max 100000`** for CPU: no limit. **`memory.low 0`**: no protection. **`cpu.weight 100`**: the default.
- **`cpuset.cpus`** is missing from the output: the file is empty and `grep .` prints only non-empty lines. "An empty value indicates that the cgroup is using the same setting as the nearest cgroup ancestor with a non-empty "cpuset.cpus" or all the available CPUs if none is found" (from the docs, `cgroup-v2.rst`).

The conversion, on five values:

```console runnable
$ for s in 2 512 1024 2048 262144; do docker run -d --name s$s --cpu-shares $s alpine:3.22 sleep 3000 >/dev/null; printf '%-7s %s\n' $s $(cat /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' s$s)/cpu.weight); docker rm -f -v s$s >/dev/null; done
2       1
512     59
1024    100
2048    174
262144  10000
```

**2 → 1**, **1024 → 100** and **262144 → 10000**: the formula's three fixed points ("Quadratic function which fits min, max, and default"), so the default share is the default weight. Between them it is a curve, not a straight line: **512 → 59** and **2048 → 174**, not 50 and 200.

From inside the container, its own cgroup is the root of the tree:

```console runnable
$ docker exec limited cat /proc/self/cgroup /sys/fs/cgroup/memory.max /sys/fs/cgroup/cpu.max; docker exec limited ls /sys/fs/cgroup | wc -l; docker exec limited sh -c 'echo 1G > /sys/fs/cgroup/memory.max'; echo "exit $?"; docker exec limited grep -E ' /sys/fs/cgroup ' /proc/self/mountinfo | cut -d' ' -f4,5,6,9
0::/
67108864
50000 100000
85
sh: can't create /sys/fs/cgroup/memory.max: Read-only file system
exit 1
/ /sys/fs/cgroup ro,nosuid,nodev,noexec,relatime cgroup
```

- **`0::/`**: the container's cgroup namespace shows its cgroup as `/`.
- **`67108864`** and **`50000 100000`**: its own limits, readable at `/sys/fs/cgroup/memory.max` and `cpu.max`. This is how a program inside learns its limits: the JVM reads its memory limit here, for example.
- **`85`**: the same files as on the node.
- **`Read-only file system`**: a container cannot raise its own limits. **`/ /sys/fs/cgroup ro,...`**: Docker mounts the cgroup filesystem read-only (`ro`).

The read-only mount is the only thing in the way. dockerd makes it writable for a privileged container, or when asked with a security option that the `docker run` reference does not list:

```go
		// if the user didn't specify otherwise, default to the value of privileged
		writableCgroups := c.HostConfig.Privileged
		if c.WritableCgroups != nil {
			if daemonCfg.Rootless || daemon.idMapping.UIDMaps != nil {
				// error if the user requested a configuration we can't explicitly support
				return errors.New("option WritableCgroups conflicts with user namespaces and rootless mode")
			}
			writableCgroups = *c.WritableCgroups
		}
		// TODO: until a kernel/mount solution exists for handling remount in a user namespace,
		// we must clear the readonly flag for the cgroups mount (@mrunalp concurs)
		if daemon.idMapping.UIDMaps != nil {
			writableCgroups = true
		}
		if writableCgroups {
			for i, m := range s.Mounts {
				if m.Type == "cgroup" {
					clearReadOnly(&s.Mounts[i])
				}
			}
		}
```

```go
		if opt == "writable-cgroups" {
			trueVal := true
			securityOptions.WritableCgroups = &trueVal
			continue
		}
```

(from the source, `daemon/oci_linux.go` and `daemon/daemon_unix.go`). Under `userns-remap` the mount is always writable, and the option itself is refused there and in rootless mode. Try it:

```console runnable
$ docker run --rm --memory 64m --security-opt writable-cgroups=true alpine:3.22 sh -c 'grep " /sys/fs/cgroup " /proc/self/mountinfo | cut -d" " -f6; cat /sys/fs/cgroup/memory.max; echo 1G > /sys/fs/cgroup/memory.max; cat /sys/fs/cgroup/memory.max'
rw,nosuid,nodev,noexec,relatime
67108864
1073741824
```

- **`rw,...`**: the cgroup filesystem is writable.
- **`67108864`**, then **`1073741824`**: the container raised its own `--memory 64m` to 1 GiB, as root inside it. Never use `writable-cgroups` on a container you would limit.

```console runnable
$ docker run --rm --privileged alpine:3.22 sh -c 'grep " /sys/fs/cgroup " /proc/self/mountinfo | cut -d" " -f6'; docker run --rm --privileged --security-opt writable-cgroups=false alpine:3.22 sh -c 'grep " /sys/fs/cgroup " /proc/self/mountinfo | cut -d" " -f6'
rw,nosuid,nodev,noexec,relatime
ro,nosuid,nodev,noexec,relatime
```

- **`rw`** for `--privileged`: `writableCgroups := c.HostConfig.Privileged`.
- **`ro`** for `--privileged --security-opt writable-cgroups=false`: the option overrides the default either way.

```console runnable
$ docker run --rm --security-opt writable-cgroups=maybe alpine:3.22 true; echo "exit $?"
docker: Error response from daemon: invalid --security-opt 2: "writable-cgroups=maybe"

Run 'docker run --help' for more information
exit 125
```

**`invalid --security-opt 2: "writable-cgroups=maybe"`**, exit **125**: the value goes through `strconv.ParseBool`, so `true`, `false`, `1`, `0`, `t` and `f` are accepted.

```quiz
id: cpu-max
question: "A container's `cpu.max` reads `25000 100000`. Which flag produced it?"
options:
  - text: "`--cpus 0.25`"
    correct: true
  - text: "`--cpu-shares 256`"
    why: "Shares become `cpu.weight`, a relative weight with no hard cap."
  - text: "`--cpus 25`"
    why: "That would be `2500000 100000`, 25 CPUs' worth per period."
  - text: "`--cpuset-cpus 0`"
    why: "That pins it to CPU 0 through `cpuset.cpus`."
explain: "25 ms of CPU time per 100 ms period is a quarter of one CPU."
```

```quiz
id: swap-file
question: "A container runs with `--memory 100m --memory-swap 300m`. What does its `memory.swap.max` hold?"
options:
  - text: "209715200, 200 MiB: the file is swap alone, so runc writes memory-swap minus memory"
    correct: true
  - text: "314572800, 300 MiB"
    why: "That is Docker's `MemorySwap`, memory and swap together. The cgroup v2 file counts only swap."
  - text: "104857600, 100 MiB"
    why: "That is what you get with `--memory 100m` alone, where Docker stores memory plus swap as twice the memory."
explain: "`ConvertMemorySwapToCgroupV2Value` returns `memorySwap - memory`."
```

```task
id: read-limits
title: Read the limits from the files
goal: "Container **mystery** was started with some limits. Without `docker inspect`, read them from its cgroup directory and write `~/lab/cg/mystery.txt` with three lines: the contents of its `memory.max`, `cpu.max` and `pids.max`, in that order."
hints:
  - "The directory is `/sys/fs/cgroup/docker/<full container id>`."
  - "`cat` with three files prints them in order, one per line."
setup: |
  mkdir -p /home/learner/lab/cg
  docker rm -f -v mystery >/dev/null 2>&1
  docker run -d --name mystery --memory 96m --cpus 0.25 --pids-limit 42 alpine:3.22 sleep 3000 >/dev/null
checks:
  - name: The file holds memory.max, cpu.max and pids.max
    run: cat /home/learner/lab/cg/mystery.txt
    expect: |-
      100663296
      25000 100000
      42
solution: |
  cd /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' mystery) && cat memory.max cpu.max pids.max > /home/learner/lab/cg/mystery.txt; cd /home/learner/lab
```

## Changing limits on a running container

`docker update` rewrites the same files, with no restart. A container `limited` started with `--memory 64m --cpus 0.5`:

```console runnable
$ D=/sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' limited); docker update --cpus 1.5 limited; cat $D/cpu.max
limited
150000 100000
```

**`limited`** is `docker update` naming what it changed; **`150000 100000`**: 1.5 CPUs.

```console runnable
$ docker update --memory 512m limited; echo "exit $?"
Error response from daemon: Cannot update container 9711021cf137843981595561385d835c2cb0eb3d20842ae4a03b0ebb468a964d: Memory limit should be smaller than already set memoryswap limit, update the memoryswap at the same time
exit 1
```

**`Memory limit should be smaller than already set memoryswap limit, update the memoryswap at the same time`**, exit **1**: `--memory 64m` stored memory plus swap as 128 MiB, and 512 MiB of memory would not fit under it.

A raise that fits is accepted, with a side effect:

```console runnable
$ cd /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' limited); docker update --memory 128m limited >/dev/null; grep -H . memory.max memory.swap.max; docker inspect -f '{{.HostConfig.Memory}} {{.HostConfig.MemorySwap}}' limited
memory.max:134217728
memory.swap.max:0
134217728 134217728
```

- **`memory.max: 134217728`**: 128 MiB.
- **`memory.swap.max: 0`**: memory plus swap stayed at 128 MiB (**`134217728 134217728`** in `HostConfig`), so 128 − 128 leaves **no swap** at all. "If --memory-swap is set to the same value as --memory, and --memory is set to a positive integer, the container doesn't have access to swap" (from the docs, *Resource constraints*).

Raise both together:

```console runnable
$ cd /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' limited); docker update --memory 512m --memory-swap 1g --pids-limit 50 limited >/dev/null; grep -H . memory.max memory.swap.max pids.max
memory.max:536870912
memory.swap.max:536870912
pids.max:50
```

**`536870912`**, **`536870912`** (1 GiB − 512 MiB of swap) and **`pids.max: 50`**: three controllers changed in one call.

```task
id: raise-limits
title: More room, no restart
goal: "Container **limited** runs with `--memory 64m`. Without restarting it, give it **256 MiB** of memory and **half a CPU**."
hints:
  - "`docker update --memory … --cpus …`"
  - "Read the error: memory plus swap has to grow too, with `--memory-swap`."
setup: |
  mkdir -p /home/learner/lab/cg
  docker rm -f -v limited >/dev/null 2>&1
  docker run -d --name limited --memory 64m alpine:3.22 sleep 3000 >/dev/null
  docker inspect -f '{{.State.StartedAt}}' limited > /home/learner/lab/cg/limited-started
checks:
  - name: memory.max is 256 MiB
    run: cat /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' limited)/memory.max
    expect: "268435456"
  - name: cpu.max is half a CPU
    run: cat /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' limited)/cpu.max
    expect: 50000 100000
  - name: limited was not restarted
    run: '[ "$(docker inspect -f "{{.State.StartedAt}}" limited)" = "$(cat /home/learner/lab/cg/limited-started)" ] && echo same'
    expect: same
solution: docker update --memory 256m --memory-swap 512m --cpus 0.5 limited
```

```quiz
id: update-memory-alone
question: "A container started with `--memory 64m` is raised with `docker update --memory 128m`. It succeeds, and `memory.swap.max` then reads `0`. What happened to its swap?"
options:
  - text: "It is gone: memory plus swap stayed at 128 MiB, and 128 − 128 leaves nothing, so raising memory alone spent the swap allowance on memory"
    correct: true
  - text: "Swap was already 0, since --memory 64m sets no swap"
    why: "`--memory 64m` alone gives memory plus swap of 128 MiB, which is 64 MiB of swap."
  - text: "`memory.swap.max: 0` means unlimited swap, as it does for memory.max"
    why: "Unlimited is the string `max` in these files. `0` is zero."
  - text: "Swap is unaffected; the two limits are independent in cgroup v2"
    why: "Docker derives `memory.swap.max` from memory and memory-swap together, which is why the two move as a pair."
explain: "The same arithmetic explains the refusal just before it: `docker update --memory 512m` was rejected with `Memory limit should be smaller than already set memoryswap limit, update the memoryswap at the same time`, because 512 MiB does not fit under a 128 MiB total. Raising both in one call - `--memory 512m --memory-swap 1g` - works, and `docker update` can change several controllers at once."
```

## docker pause is cgroup.freeze

```console runnable
$ cd /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' limited); docker pause limited >/dev/null; grep -H . cgroup.freeze cgroup.events; docker inspect -f '{{.State.Status}}' limited; grep State /proc/$(docker inspect -f '{{.State.Pid}}' limited)/status; docker unpause limited >/dev/null; grep -H . cgroup.freeze; grep frozen cgroup.events
cgroup.freeze:1
cgroup.events:populated 1
cgroup.events:frozen 1
paused
State:	S (sleeping)
cgroup.freeze:0
frozen 0
```

- **`cgroup.freeze: 1`**: `docker pause` wrote 1. "Writing "1" to the file causes freezing of the cgroup and all descendant cgroups. This means that all belonging processes will be stopped and will not run until the cgroup will be explicitly unfrozen" (from the docs, `cgroup-v2.rst`).
- **`cgroup.events: populated 1`**, **`frozen 1`**: the cgroup has processes, and the freeze is complete.
- **`paused`**: Docker's state for it.
- **`State: S (sleeping)`**: `/proc` shows the same state as for a `sleep` that is not frozen. The freeze shows in `cgroup.events`, not in the process's state.
- After `docker unpause`: **`cgroup.freeze: 0`** and **`frozen 0`**.

```quiz
id: freeze-not-in-proc
question: "A container is paused. `/proc/<pid>/status` reports `State: S (sleeping)`, the same as an ordinary sleeping process. How do you tell a frozen cgroup from a sleeping one?"
options:
  - text: "Read the cgroup: `cgroup.freeze` is 1 and `cgroup.events` says `frozen 1`. The freeze is a cgroup property, not a process state"
    correct: true
  - text: "There is no difference; `docker pause` only sends SIGSTOP, which is what S means"
    why: "SIGSTOP would show `T (stopped)`. `docker pause` writes 1 to `cgroup.freeze`, and the state stays S."
  - text: "Check for `State: D (disk sleep)`, which freezing produces"
    why: "The lesson's measurement shows S, not D."
  - text: "Compare the process's CPU time over a few seconds, the only available signal"
    why: "That would work as an inference, but the direct answer is written in two files in the cgroup."
explain: "\"Writing \\\"1\\\" to the file causes freezing of the cgroup and all descendant cgroups. This means that all belonging processes will be stopped and will not run until the cgroup will be explicitly unfrozen\" (from `cgroup-v2.rst`). `cgroup.events` also reports `populated 1`, meaning the cgroup has processes at all - and `docker unpause` puts both back to 0."
```

## The counters

Next to every limit is a counter. `docker stats` reads them. Make the container read a 20 MB file:

```console runnable
$ D=/sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' limited); docker exec limited sh -c 'head -c 20000000 /dev/urandom > /tmp/blob; cat /tmp/blob > /dev/null'; cat $D/memory.current; grep -E '^(anon|file|active_file|inactive_file|shmem) ' $D/memory.stat; docker stats --no-stream --format '{{.MemUsage}}' limited
21340160
anon 49152
file 20000768
shmem 0
inactive_file 20000768
active_file 0
1.09MiB / 512MiB
```

- **`21340160`**: `memory.current`, everything charged to the cgroup, about 20.4 MiB.
- **`anon 49152`**: the processes' own memory, 48 KiB.
- **`file 20000768`**: the **page cache** of `/tmp/blob`, which the kernel keeps after the read. **`inactive_file 20000768`**: all of it is on the inactive list, the first to be dropped when memory is short.
- **`1.09MiB / 512MiB`**: yet `docker stats` reports about 1 MiB. The CLI subtracts the inactive file cache:

```go
func calculateMemUsageUnixNoCache(mem container.MemoryStats) float64 {
	// cgroup v1
	if v, isCgroup1 := mem.Stats["total_inactive_file"]; isCgroup1 && v < mem.Usage {
		return float64(mem.Usage - v)
	}
	// cgroup v2
	if v := mem.Stats["inactive_file"]; v < mem.Usage {
		return float64(mem.Usage - v)
	}
	return float64(mem.Usage)
}
```

(from the source, docker/cli `cli/command/container/stats_helpers.go`). Done by hand:

```console runnable
$ D=/sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' limited); cur=$(cat $D/memory.current); ina=$(awk '/^inactive_file /{print $2}' $D/memory.stat); echo "$cur - $ina = $((cur - ina)) bytes = $(( (cur - ina) * 100 / 1048576 )) hundredths of a MiB"
21143552 - 20000768 = 1142784 bytes = 108 hundredths of a MiB
```

21143552 − 20000768 = **1142784** bytes, about **1.09 MiB**: the same arithmetic, on a reading a moment later. `memory.current` alone would have made a container that reads a lot of files look close to its limit.

When the memory limit is hit and nothing can be reclaimed, the OOM killer acts:

```console runnable
$ docker run --name oom --memory 20m alpine:3.22 sh -c 'tail /dev/zero'; echo "exit $?"; docker inspect -f '{{.State.OOMKilled}} {{.State.ExitCode}} {{.State.Status}}' oom; sleep 1; docker events --since 1m --until $(date +%s) --filter container=$(docker inspect -f '{{.Id}}' oom) --format '{{.Action}}' | tr '\n' ' '; echo
exit 137
true 137 exited
create attach start oom die
```

- **`exit 137`**: 128 + 9, SIGKILL.
- **`true 137 exited`**: `State.OOMKilled` is `true`.
- **`create attach start oom die`**: the events, with **`oom`** before **`die`**.

The PID limit refuses new processes instead of killing:

```console runnable
$ docker run --rm --pids-limit 5 alpine:3.22 sh -c 'for i in 1 2 3 4 5 6; do sleep 100 & done; echo started'; echo "exit $?"
sh: can't fork: Resource temporarily unavailable
exit 2
```

**`can't fork: Resource temporarily unavailable`** (`EAGAIN`), and `sh` stopped with exit **2**. "The process number controller is used to allow a cgroup to stop any new tasks from being fork()'d or clone()'d after a specified limit is reached" (from the docs, `cgroup-v2.rst`).

A limit that small also blocks `docker exec`:

```console runnable
$ docker run -d --name forky --pids-limit 5 alpine:3.22 sleep 3000 >/dev/null; docker exec forky true; echo "exit $?"; cd /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' forky); grep -H . pids.current pids.max pids.events
OCI runtime exec failed: exec failed: unable to start container process: procReady not received
exit 128
pids.current:1
pids.max:5
pids.events:max 40
```

- **`procReady not received`**, exit **128**: runc could not start the exec's process.
- **`pids.current: 1`**: only `sleep` is in the cgroup.
- **`pids.events: max 40`**: 40 forks or clones were refused. The controller counts threads, not only processes: "PIDs used in this controller refer to TIDs, process IDs as used by the kernel" (from the docs).

How many an exec needs, in a container with no limit:

```console runnable
$ docker run -d --name roomy alpine:3.22 sleep 3000 >/dev/null; cd /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' roomy); grep -H . pids.current pids.peak; docker exec roomy true; grep -H . pids.current pids.peak
pids.current:1
pids.peak:6
pids.current:1
pids.peak:7
```

- **`pids.current: 1`** and **`pids.peak: 6`**: one `sleep` now, but six tasks at once while the container started.
- After **`docker exec roomy true`**: **`pids.peak: 7`**. The exec briefly ran six tasks next to `sleep`: runc's setup process (`runc init`) is a Go program, and its threads count. `--pids-limit 5` left it four.

I/O limits name a device by its numbers:

```console runnable
$ docker run --rm --device-write-bps /dev/vda:1mb alpine:3.22 sh -c 'cat /sys/fs/cgroup/io.max; dd if=/dev/zero of=/tmp/f bs=1M count=3 oflag=direct 2>&1 | tail -1'
254:0 rbps=max wbps=1048576 riops=max wiops=max
3145728 bytes (3.0MB) copied, 2.997405 seconds, 1.0MB/s
```

- **`254:0 rbps=max wbps=1048576 riops=max wiops=max`**: `--device-write-bps /dev/vda:1mb` became a line in `io.max`, "keyed by $MAJ:$MIN device numbers" (from the docs, `cgroup-v2.rst`): **254:0** is `/dev/vda`, the node's disk, and **wbps** is the maximum write bytes per second.
- **`3145728 bytes (3.0MB) copied, 2.997405 seconds, 1.0MB/s`**: 3 MiB in 3 seconds. `oflag=direct` bypasses the page cache, so every write reaches the disk under the limit.

```console runnable
$ docker run --rm alpine:3.22 sh -c 'dd if=/dev/zero of=/tmp/f bs=1M count=3 oflag=direct 2>&1 | tail -1'
3145728 bytes (3.0MB) copied, 0.003520 seconds, 852.3MB/s
```

**`0.003520 seconds`**: the same write without the flag.

```quiz
id: stats-subtracts-cache
question: "After a container reads a 20 MB file, `memory.current` is about 20.4 MiB against a 512 MiB limit, while `docker stats` reports 1.09MiB. Which number is wrong?"
options:
  - text: "Neither. `memory.current` charges the page cache too; the CLI subtracts `inactive_file` to report what the processes are actually using"
    correct: true
  - text: "`docker stats`, which samples and missed the read"
    why: "The lesson reproduces 1.09MiB by hand from the same files: current minus inactive_file."
  - text: "`memory.current`, which double-counts a file read through both anon and file"
    why: "`anon` is 48 KiB and `file` is 20000768. They are different pages, counted once each."
  - text: "`memory.current`, because the cache belongs to the host and not the cgroup"
    why: "The cache really is charged to the cgroup - that is why it can be reclaimed under its limit."
explain: "The CLI's helper does exactly that subtraction, with a cgroup v1 branch on `total_inactive_file` and a v2 branch on `inactive_file`. The practical point: `memory.current` alone makes a container that reads a lot of files look close to its limit, when all of that memory is cache the kernel will drop first."
```

```quiz
id: oom-vs-pids
question: "One container hits its memory limit with nothing left to reclaim; another hits `--pids-limit 5`. How do the two failures differ?"
options:
  - text: "Memory kills: exit 137, `State.OOMKilled` true, and an `oom` event before `die`. The PID limit refuses instead: `fork` returns EAGAIN and the process handles it"
    correct: true
  - text: "Both end as exit 137, since both are enforced by the kernel killing the offender"
    why: "The pids controller stops new tasks being created; it kills nothing. `sh` reported `can't fork` and exited 2."
  - text: "Both are refusals; the memory limit makes allocation fail and the program sees ENOMEM"
    why: "A cgroup that cannot reclaim gets the OOM killer, and the container's exit code is 137 with OOMKilled true."
  - text: "The PID limit kills the newest process, which is why the shell survives"
    why: "Nothing is killed - the `clone()` simply does not succeed."
explain: "137 is 128 + 9, SIGKILL. \"The process number controller is used to allow a cgroup to stop any new tasks from being fork()'d or clone()'d after a specified limit is reached\" (from `cgroup-v2.rst`), which is a refusal a well-written program can report, as `sh: can't fork: Resource temporarily unavailable` did."
```

## A cgroup of your own

Nothing about these files is Docker's. Make a directory and the kernel fills it. The tree is root's, so `mkdir` and every write in it take `sudo`:

```console runnable
$ sudo mkdir /sys/fs/cgroup/demo; cd /sys/fs/cgroup/demo; ls | wc -l; ls | grep -E '^(memory|cpu|pids)\.(max|current|events|stat|peak|weight)$' | tr '\n' ' '; echo; grep -H . memory.max cpu.max cpu.weight pids.max cgroup.controllers cgroup.subtree_control cgroup.type
85
cpu.max cpu.stat cpu.weight memory.current memory.events memory.max memory.peak memory.stat pids.current pids.events pids.max pids.peak
memory.max:max
cpu.max:max 100000
cpu.weight:100
pids.max:max
cgroup.controllers:cpuset cpu io memory hugetlb pids rdma
cgroup.type:domain
```

- **`85`**: the same files as a container's cgroup.
- **`memory.max: max`**, **`cpu.max: max 100000`**, **`cpu.weight: 100`**, **`pids.max: max`**: the kernel's defaults, no limits.
- **`cgroup.controllers`**: all seven, offered by the parent. **`cgroup.subtree_control`** is empty (not printed): nothing is handed down to children of `demo`.
- **`cgroup.type: domain`**: an ordinary cgroup (the other types are for threaded subtrees).

Set limits by writing to the files. `sudo tee` writes as root what a plain `>` would write as you:

```console runnable
$ cd /sys/fs/cgroup/demo; echo 50M | sudo tee memory.max >/dev/null; echo '20000 100000' | sudo tee cpu.max >/dev/null; echo 20 | sudo tee pids.max >/dev/null; grep -H . memory.max cpu.max pids.max; echo 50Q | sudo tee memory.max >/dev/null; echo 50000 | sudo tee cpu.max >/dev/null; grep -H . cpu.max; echo '20000 100000' | sudo tee cpu.max >/dev/null
memory.max:52428800
cpu.max:20000 100000
pids.max:20
tee: memory.max: Invalid argument
cpu.max:50000 100000
```

- **`memory.max: 52428800`**: `50M` was accepted and stored in bytes.
- **`cpu.max: 20000 100000`**: 20% of one CPU.
- **`tee: memory.max: Invalid argument`**: `50Q` is not a size.
- **`cpu.max: 50000 100000`**: writing one number changed only the quota: "If only one number is written, $MAX is updated" (from the docs). The script then set it back to `20000 100000`.

A process joins by writing its PID to `cgroup.procs`. A shell that moves itself in and then `exec`s the real command keeps the same PID, so the command runs inside. `sudo sh -c` makes that shell root's, so it may write the file:

```console runnable
$ sudo sh -c 'echo $$ > /sys/fs/cgroup/demo/cgroup.procs; exec tail /dev/zero'; echo "exit $?"; cd /sys/fs/cgroup/demo; grep -H . memory.events memory.peak cgroup.procs
bash: line 1: 25540 Killed                     sudo sh -c 'echo $$ > /sys/fs/cgroup/demo/cgroup.procs; exec tail /dev/zero'
exit 137
memory.events:low 0
memory.events:high 0
memory.events:max 3249
memory.events:oom 1
memory.events:oom_kill 1
memory.events:oom_group_kill 0
memory.peak:52428800
```

- **`Killed`**, exit **137**: `tail /dev/zero` waits for a newline that never comes and keeps everything it reads. At 50 MiB the kernel killed it, as it kills a container over its `--memory`.
- **`max 3249`**: "The number of times the cgroup's memory usage was about to go over the max boundary. If direct reclaim fails to bring it down, the cgroup goes to OOM state" (from the docs).
- **`oom 1`** and **`oom_kill 1`**: one OOM, one process killed.
- **`memory.peak: 52428800`**: the highest usage, exactly the limit. `cgroup.procs` is empty now (not printed).

CPU is throttled, not killed:

```console runnable
$ grep -E '^(usage_usec|nr_periods|nr_throttled|throttled_usec) ' /sys/fs/cgroup/demo/cpu.stat | tr '\n' ' '; echo; sudo sh -c 'echo $$ > /sys/fs/cgroup/demo/cgroup.procs; exec timeout 3 sh -c "while :; do :; done"'; echo "exit $?"; grep -E '^(usage_usec|nr_periods|nr_throttled|throttled_usec) ' /sys/fs/cgroup/demo/cpu.stat
usage_usec 1868295 nr_periods 93 nr_throttled 93 throttled_usec 7366447
exit 124
usage_usec 2480249
nr_periods 124
nr_throttled 124
throttled_usec 9814959
```

- The first line is the counter **before**: the cgroup had already used 1.87 s of CPU and been throttled in 93 periods, while `tail` ran.
- Exit **124**: `timeout` ended the loop after 3 seconds, and 124 is the code it gives when the time runs out.
- After: `usage_usec` grew by 611954, **0.61 s of CPU in 3 s**, 20%. `nr_periods` and `nr_throttled` both grew by **31**: in every 100 ms period the loop ran out of its 20 ms and was paused. `throttled_usec` grew by 2.45 s, the time spent paused.

```console runnable
$ echo 3 | sudo tee /sys/fs/cgroup/demo/pids.max >/dev/null; sudo sh -c 'echo $$ > /sys/fs/cgroup/demo/cgroup.procs; sleep 1 & sleep 1 & sleep 1 & wait'; echo "exit $?"; grep -H . /sys/fs/cgroup/demo/pids.events
sh: 0: Cannot fork
exit 2
/sys/fs/cgroup/demo/pids.events:max 1
```

With `pids.max` 3, the shell and two `sleep`s fill the cgroup, and the third fork fails: **`Cannot fork`**, and **`pids.events: max 1`**.

### The no-internal-process rule, by hand

```console runnable
$ cd /sys/fs/cgroup/demo; sudo sh -c 'echo $$ > cgroup.procs; exec sleep 3000' & sleep 1; sudo mkdir child; cat child/cgroup.controllers; echo; echo +memory | sudo tee cgroup.subtree_control >/dev/null; echo "exit $?"; cat cgroup.subtree_control; echo

tee: cgroup.subtree_control: Device or resource busy
exit 1
```

- An empty line: `child/cgroup.controllers` is empty, because `demo` hands nothing down.
- **`Device or resource busy`**: `demo` holds a `sleep`, so it may not hand the memory controller to children.

```console runnable
$ cd /sys/fs/cgroup/demo; for p in $(cat cgroup.procs); do echo $p | sudo tee child/cgroup.procs >/dev/null; done; echo +memory +pids | sudo tee cgroup.subtree_control >/dev/null; echo "exit $?"; cat cgroup.subtree_control; cat child/cgroup.controllers; ls child | grep -c '^memory\.'
exit 0
memory pids
memory pids
20
```

Move the processes into `child` first, and it works: **`exit 0`**, `demo` hands down **`memory pids`**, `child` offers them, and `child` now has **20** `memory.*` files. This is the layout Docker uses: processes only in the leaves.

### Removing a cgroup

```console runnable
$ cd /sys/fs/cgroup; sudo rmdir demo/child; echo "exit $?"; cat demo/child/cgroup.events; echo 1 | sudo tee demo/child/cgroup.kill >/dev/null; sleep 0.5; cat demo/child/cgroup.events; sudo rmdir demo/child demo; echo "exit $?"; ls -d demo; echo
rmdir: failed to remove 'demo/child': Device or resource busy
exit 1
populated 1
frozen 0
populated 0
frozen 0
exit 0
ls: cannot access 'demo': No such file or directory
```

- **`rmdir: failed to remove 'demo/child': Device or resource busy`**: "A cgroup which doesn't have any children or live processes can be destroyed by removing the directory" (from the docs), and `child` still has the `sleep`.
- **`populated 1`**, then after `cgroup.kill` **`populated 0`**: "Writing "1" to the file causes the cgroup and all descendant cgroups to be killed. This means that all processes located in the affected cgroup tree will be killed via SIGKILL" (from the docs).
- **`exit 0`**, **`No such file or directory`**: both directories are gone.

```task
id: capped
title: Build a cgroup
goal: "Create the cgroup `/sys/fs/cgroup/capped` with a memory limit of **50M** and **20%** of one CPU, and leave `sleep 3000` running in it in the background."
hints:
  - "The tree is root's: `sudo mkdir`, and `echo … | sudo tee <file>` to write."
  - "`echo \"20000 100000\"` is 20 ms per 100 ms."
  - "`sudo sh -c 'echo $$ > …/cgroup.procs; exec sleep 3000' &`"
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
  sudo mkdir /sys/fs/cgroup/capped
  echo 50M | sudo tee /sys/fs/cgroup/capped/memory.max >/dev/null
  echo "20000 100000" | sudo tee /sys/fs/cgroup/capped/cpu.max >/dev/null
  sudo sh -c 'echo $$ > /sys/fs/cgroup/capped/cgroup.procs; exec sleep 3000' &
```

```mistakes Common mistakes
- **Writing a PID into a cgroup that hands controllers down.** "Device or resource busy": processes may live only in leaves. Make a child cgroup and use that.
- **Reading `memory.swap.max` as Docker's `--memory-swap`.** The file is swap alone; Docker's flag is memory and swap together, and a memory raise with no `--memory-swap` can leave the file at 0.
- **Expecting `--cpu-shares 512` to be weight 50.** runc maps shares onto weights with a curve that keeps 1024 → 100; 512 is 59.
- **Trusting `memory.current` as the container's usage.** It includes page cache; `docker stats` subtracts `inactive_file`.
- **A tiny `--pids-limit`.** The controller counts threads, and `docker exec` needs several for runc's own setup; with `--pids-limit 5`, exec fails with "procReady not received".
- **`--security-opt writable-cgroups=true` (or `--privileged`) on a limited container.** The cgroup filesystem becomes writable, and root inside can raise its own limits.
- **`rmdir` on a busy cgroup.** "Device or resource busy" means processes or child cgroups are still in it. Write 1 to `cgroup.kill`, then remove children before parents.
```
