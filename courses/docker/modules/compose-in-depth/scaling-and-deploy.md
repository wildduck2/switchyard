---
id: scaling-and-deploy
title: Replicas and resources
summary: "`deploy` started as Swarm's section of a Compose file, and plain Compose now honours most of it: replicas, CPU, memory and process limits, memory reservations, restart policies and GPU reservations. Learn which keys apply on a single Engine and which are silently ignored, how replicas share a name and a range of ports, and how to give a service a GPU."
minutes: 27
objectives:
  - Run several replicas of a service and reach them through one name
  - Publish a scaled service on a range of host ports
  - Limit CPU, memory and processes with `deploy.resources`, and know which keys plain Compose ignores
  - Reserve GPUs for a service with `deploy.resources.reservations.devices` or `gpus`
sources:
  - title: "Compose file reference: deploy"
    url: https://docs.docker.com/reference/compose-file/deploy/
  - title: Enable GPU access with Docker Compose
    url: https://docs.docker.com/compose/how-tos/gpu-support/
  - title: "Services: scale"
    url: https://docs.docker.com/reference/compose-file/services/#scale
resources:
  - title: "Resource constraints (docker run)"
    url: https://docs.docker.com/engine/containers/resource_constraints/
    kind: docs
    note: "What the limits mean to the kernel; the Compose keys map to these."
  - title: "NVIDIA Container Toolkit"
    url: https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/index.html
    kind: docs
    note: "What the host needs before any container can use an NVIDIA GPU."
---

## Replicas

`deploy.replicas` sets how many containers a service runs, and unlike `--scale` from the [[compose]] module it is part of the file, so every `up` keeps it:

```yaml
services:
  api:
    image: nginx:alpine
    ports: ["8100-8102:80"]
    deploy:
      replicas: 3
  client:
    image: alpine
    command: sleep 1d
```

```console runnable
$ docker compose ps --format '{{.Name}} {{.Ports}}'
t5-api-1 0.0.0.0:8100->80/tcp, [::]:8100->80/tcp
t5-api-2 0.0.0.0:8102->80/tcp, [::]:8102->80/tcp
t5-api-3 0.0.0.0:8101->80/tcp, [::]:8101->80/tcp
$ docker compose exec client getent ahostsv4 api | awk '{print $1}' | sort -u
172.20.0.2
172.20.0.3
172.20.0.4
```

```diagram compose-replicas
Each replica takes a free port from the published range, and the service name resolves to all of them.
```

Three things follow from it:

- **Ports come from the range in no set order.** Each replica takes a free port from `8100-8102` - above, `api-2` got 8102 and `api-3` got 8101.
- **The service name resolves to every replica.** Clients inside the project connect to `api` and DNS spreads them, as round-robin aliases did in the [[advanced-networking]] module.
- **`container_name` and replicas exclude each other.** Container names must be unique, so Compose refuses the combination.

A fourth replica has no port left, and the whole message is worth seeing, because the part that
names the cause is at the end of a long one:

```console runnable
$ docker compose up -d --scale api=4
 Container myproj-api-4 Creating
 Container myproj-api-4 Created
 Container myproj-api-4 Starting
Error response from daemon: failed to set up container networking: driver failed programming
external connectivity on endpoint myproj-api-4 (dc1365a57f2b…): all ports are allocated
$ docker compose ps -q api | wc -l
3
```

Two details in that: the container is **created and started** before the failure - publishing a
port is the last step of starting, not a check Compose makes first - and the three that were
already running are untouched. So a failed scale-up leaves the service working at its old size,
with a stopped fourth container to clean up. Make the range as large as the most replicas you
will run, or publish only on a proxy in front.

A **fixed** port on a replicated service fails differently, and the difference tells you which
mistake you made:

```console runnable
$ docker compose up -d        # ports: ["8465:80"], replicas: 2
 Container two-api-1 Started
 Container two-api-2 Starting
Error response from daemon: failed to set up container networking: driver failed programming
external connectivity on endpoint two-api-2 (c24b6168a6a7…): Bind for 0.0.0.0:8465 failed:
port is already allocated
```

`all ports are allocated` means the range ran out; `Bind for 0.0.0.0:8465 failed: port is already
allocated` means two replicas were sent at the same single port. The first replica gets it and
the second cannot.

`container_name` with replicas is refused before anything runs, and the message reads oddly - it
is reported against `deploy.replicas` and quotes the service name where you might expect the
container name:

```console runnable
$ docker compose config
services.deploy.replicas: can't set container_name and api as container name must be unique: invalid compose project
```

Scaling down removes the highest-numbered replicas first, and `replicas` in the file wins again
on the next plain `up`:

```console runnable
$ docker compose up -d --scale api=2
$ docker compose ps --format '{{.Name}}' api
myproj-api-1
myproj-api-2
$ docker compose up -d          # the file still says replicas: 3
$ docker compose ps -q api | wc -l
3
```

`docker compose up -d --scale api=5` overrides `replicas` for that run only.

```quiz
id: scale-two-port-errors
question: "Two replicated services fail to start. One says `all ports are allocated`; the other says `Bind for 0.0.0.0:8465 failed: port is already allocated`. What is wrong with each?"
options:
  - text: "The first published a range that ran out of free ports; the second published a single fixed port, so the second replica was sent at a port the first already holds"
    correct: true
  - text: "Both ran out of ports; the second message is just the older wording"
    why: "They are different conditions: a range with nothing left, against two replicas aimed at one port."
  - text: "The first has a port used by another container on the host; the second has a range that ran out"
    why: "Reversed. `all ports are allocated` is the exhausted-range message."
  - text: "The first is a Compose validation error and the second comes from the daemon"
    why: "Both are `Error response from daemon: failed to set up container networking`."
explain: "A fixed port can never work for more than one replica. A range has to be at least as large as the most replicas you will run - or publish nothing per replica and put a proxy in front. Within a range, ports are handed out in no set order: `api-2` took 8102 and `api-3` took 8101."
```

```quiz
id: scale-failed-leaves-stopped
question: "`docker compose up -d --scale api=4` fails on ports with three replicas already running. What is the state of the project?"
options:
  - text: "The three keep running untouched, and a created-and-started fourth container is left stopped for you to clean up"
    correct: true
  - text: "All four are stopped, because Compose rolls the scale-up back"
    why: "`docker compose ps -q api | wc -l` still reports 3 running. Nothing is rolled back."
  - text: "The fourth was never created, since Compose checks ports before creating anything"
    why: "The output shows `Creating`, `Created` and `Starting` before the error: publishing a port is the last step of starting, not a pre-flight check."
  - text: "The three are restarted to make room, and the fourth takes one of their ports"
    why: "Running replicas are not disturbed by a failed scale-up."
explain: "So the failure mode is mild but untidy: the service still works at its old size, and something has to remove the leftover container. It is also why the useful part of that long error is at the very end of it."
```

```quiz
id: scale-file-wins
question: "The file says `replicas: 3`. You run `up -d --scale api=2`, then later a plain `up -d`. How many replicas run, and which ones went away in between?"
options:
  - text: "Three again - `replicas` in the file wins on the next plain `up` - and the scale-down had removed the highest-numbered replicas, leaving `api-1` and `api-2`"
    correct: true
  - text: "Two, because --scale is remembered as the service's new size"
    why: "`--scale` overrides `replicas` for that run only."
  - text: "Three, and the scale-down had removed the lowest-numbered replicas"
    why: "Scaling down removes from the top: `api-3` went first."
  - text: "Compose refuses the plain up, since it conflicts with the earlier --scale"
    why: "There is no stored conflict to detect; the file is simply authoritative again."
explain: "That is the difference from `--scale` as the [[compose]] module used it: `deploy.replicas` is part of the file, so every `up` restores it. One thing `replicas` cannot be combined with is `container_name` - names have to be unique - and that is refused before anything runs, by a message reported against `services.deploy.replicas`."
```

## Resources

```yaml
services:
  api:
    image: nginx:alpine
    deploy:
      resources:
        limits:
          cpus: "0.5"            # half a CPU
          memory: 128M
          pids: 100              # most processes and threads
        reservations:
          memory: 64M
      restart_policy:
        condition: on-failure
        max_attempts: 3
```

```console runnable
$ docker inspect t5-api-1 -f '{{.HostConfig.NanoCpus}} {{.HostConfig.Memory}} {{.HostConfig.MemoryReservation}} {{.HostConfig.PidsLimit}} {{.HostConfig.RestartPolicy.Name}}:{{.HostConfig.RestartPolicy.MaximumRetryCount}}'
500000000 134217728 67108864 100 on-failure:3
```

These are the same settings as `docker run --cpus 0.5 --memory 128m --memory-reservation 64m --pids-limit 100 --restart on-failure:3`, whose effect the [[configuring-containers]] module showed.

The older service-level keys `cpus`, `mem_limit`, `pids_limit` and `restart` set the same things. Use one style per service: once a service has `deploy.resources.limits`, a service-level limit beside it is an error unless `limits` sets the same value, even when `limits` does not mention that resource at all:

```console runnable
$ docker compose config
services.a: can't set distinct values on 'cpus' and 'deploy.resources.limits.cpus': invalid compose project
```

### The rest of the service-level keys, and which ones the Engine actually gets

`cpus`, `mem_limit`, `pids_limit` and `restart` are the four you meet most often, but the Compose
specification carries a dozen more of the same vintage, several with no `deploy` equivalent at all.
Their `docker run` flags are taught elsewhere in this course - `--cpu-shares`, `--sysctl`,
`--device-cgroup-rule`, `--storage-opt` - so what is missing is only how to spell them in a Compose
file, and which of them still work.

The honest test is not whether `up` succeeds. It is whether the Engine received the value, which
`docker inspect` answers:

```sh runnable
mkdir -p /home/learner/lab/cid/legacy && cd /home/learner/lab/cid/legacy
cat > compose.yaml <<'EOF'
name: legacy
services:
  app:
    image: busybox:1.37
    command: sleep 1d
    cpu_shares: 512
    cpu_period: 100000
    cpu_quota: 50000
    cpuset: "0"
    mem_limit: 256m
    mem_reservation: 128m
    mem_swappiness: 0
    memswap_limit: 256m
    oom_score_adj: 500
    pids_limit: 100
    shm_size: 64m
EOF
docker compose up -d
docker inspect legacy-app-1 --format '{{printf "CpuShares=%v\nCpuPeriod=%v\nCpuQuota=%v\nCpusetCpus=%q\nMemory=%v\nMemoryReservation=%v\nMemorySwappiness=%v\nMemorySwap=%v\nOomScoreAdj=%v\nPidsLimit=%v\nShmSize=%v" .HostConfig.CpuShares .HostConfig.CpuPeriod .HostConfig.CpuQuota .HostConfig.CpusetCpus .HostConfig.Memory .HostConfig.MemoryReservation .HostConfig.MemorySwappiness .HostConfig.MemorySwap .HostConfig.OomScoreAdj .HostConfig.PidsLimit .HostConfig.ShmSize}}'
docker compose exec app cat /sys/fs/cgroup/cpu.max
docker compose exec app cat /sys/fs/cgroup/memory.max
```

```console
CpuShares=512
CpuPeriod=100000
CpuQuota=50000
CpusetCpus="0"
Memory=268435456
MemoryReservation=134217728
MemorySwappiness=<nil>
MemorySwap=268435456
OomScoreAdj=500
PidsLimit=100
ShmSize=67108864
50000 100000
268435456
```

Ten of the eleven arrived. `256m` became `268435456` bytes, `64m` became `67108864`, and the
container's own `cpu.max` reads `50000 100000` - the quota and period, exactly as asked, which is
the cgroup file the Engine wrote. Those are real.

`MemorySwappiness=<nil>` is the exception, and `0` is not the reason: setting `mem_swappiness: 60`
also produces `<nil>`. Compose accepts the key, says nothing, and the Engine never sees it.

That makes three distinct outcomes worth separating, because a Compose file gives you no hint
which one you are getting.

**Accepted and delivered.** Besides the ten above:

```sh runnable
cat > compose.yaml <<'EOF'
name: legacy
services:
  app:
    image: busybox:1.37
    command: sleep 1d
    sysctls:
      net.ipv4.ip_unprivileged_port_start: "0"
      net.ipv4.tcp_syncookies: "1"
    cgroup_parent: /docker
    device_cgroup_rules:
      - "c 1:3 rw"
    oom_kill_disable: true
    mem_limit: 128m
EOF
docker compose up -d
docker inspect legacy-app-1 --format '{{printf "Sysctls=%v\nCgroupParent=%q\nDeviceCgroupRules=%v\nOomKillDisable=%v" .HostConfig.Sysctls .HostConfig.CgroupParent .HostConfig.DeviceCgroupRules .HostConfig.OomKillDisable}}'
```

```console
Sysctls=map[net.ipv4.ip_unprivileged_port_start:0 net.ipv4.tcp_syncookies:1]
CgroupParent="/docker"
DeviceCgroupRules=[c 1:3 rw]
OomKillDisable=<nil>
```

`sysctls`, `cgroup_parent` and `device_cgroup_rules` all land. `oom_kill_disable: true` does not -
another silently dropped key, like `mem_swappiness`. `storage_opt` lands too, and on this node's
containerd image store it is accepted rather than refused:

```sh runnable
# storage_opt: {size: "2G"}
docker inspect legacy-app-1 --format '{{.HostConfig.StorageOpt}}'    # -> map[size:2G]
```

**Accepted, then fatal.** `blkio_config` is the trap in this group. Compose validates it, the
Engine stores it, and the container cannot start:

```console
 Container legacy-app-1 Starting
Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: error setting cgroup config for procHooks process: openat2 /sys/fs/cgroup/docker/5d7443cf1e8e8b3dd8f4d65b1b6c5a559876a3cae72d8e63be67037f9ab8d583/io.weight: no such file or directory
up exit: 1
BlkioWeight=300
```

`BlkioWeight=300` is in the container's HostConfig of a container that will never run: runc went to
write `io.weight` in the cgroup and the file does not exist, because this kernel's cgroup v2 has no
I/O weight controller mounted. A `weight:` that works on one host is a hard failure on the next,
and the error names a cgroup path rather than the key you wrote.

`cpu_rt_runtime` and `cpu_rt_period` fail earlier and much more clearly:

```console
 service:app:1 Error response from daemon: kernel does not support CPU real-time scheduler
up exit: 1
```

**Accepted and meaningless.** `cpu_count` and `cpu_percent` are Windows keys. On Linux they are
taken without complaint:

```console
CpuCount=2 CpuPercent=0
```

`cpu_count` was even stored; `cpu_percent` was not. Neither does anything here. Read this group as
a warning about the whole set: Compose's job is to validate the *file*, and a key that is
syntactically valid, platform-specific or quietly unsupported looks exactly like one that works.
`docker inspect` on the running container is the only way to tell, and it is cheap.

That message names `deploy.resources.limits.cpus` even when `limits` sets only `memory` and never
mentions `cpus` at all - the service above has `cpus: 0.25` beside a `limits` block with nothing
but `memory: 128M`, and it is still refused. Compose compares the service-level key against what
`limits` would hold, not against what it happens to set.

Not everything under `deploy` applies to one Engine. Compose ignores, without a warning:

- `reservations.cpus`, since the Engine has no CPU reservation for a single container;
- `placement`, `update_config`, `rollback_config`, `endpoint_mode` and `mode: global`, which describe Swarm scheduling.

"Without a warning" is literal. A service with a CPU reservation, a placement constraint, an
`update_config` and `endpoint_mode: dnsrr` all at once comes up with nothing said about any of
them, and `docker inspect` shows only the memory limit landed:

```console runnable
$ docker compose up -d
 Network demo_default Created
 Container demo-a-1 Creating
 Container demo-a-1 Created
 Container demo-a-1 Starting
 Container demo-a-1 Started
$ docker inspect demo-a-1 -f 'Memory={{.HostConfig.Memory}} NanoCpus={{.HostConfig.NanoCpus}} CpuShares={{.HostConfig.CpuShares}} CpusetCpus="{{.HostConfig.CpusetCpus}}"'
Memory=268435456 NanoCpus=0 CpuShares=0 CpusetCpus=""
```

`Memory=268435456` is the 256 MB limit, applied. Every CPU field is zero or empty: the
`reservations.cpus: "1"` set nothing at all - not `NanoCpus`, not `CpuShares`, not a cpuset. The
swarm modules use those keys. On one machine, a file that sets them runs as if they were not
there, which is why the quiz below says to check with `docker inspect` rather than by reading the
file.

```quiz
id: ignored-deploy
question: "A service has `deploy: {replicas: 2, resources: {limits: {memory: 256M}, reservations: {cpus: \"1\"}}, placement: {constraints: [node.role == manager]}}`. What does `docker compose up -d` on one Engine apply?"
options:
  - text: "Two replicas with a 256 MB memory limit; the CPU reservation and placement are ignored"
    correct: true
  - text: "Everything, including a reserved CPU per replica"
    why: A single Engine has no CPU reservation, and placement is a Swarm scheduling rule.
  - text: "Nothing: deploy only applies in Swarm"
    why: That was true of old Compose file versions. Plain Compose now applies replicas, limits, memory reservations and restart_policy.
  - text: "It refuses to start because of placement"
    why: Compose ignores Swarm-only keys without a warning.
explain: "Check what actually applied with docker inspect, not by reading the file."
```

## GPUs

A container reaches a GPU through the host's driver and a runtime hook, such as the NVIDIA Container Toolkit, which is what `docker run --gpus` asks for. Compose requests GPUs as device reservations:

```yaml
services:
  train:
    image: nvidia/cuda:12.9.1-base-ubuntu24.04
    command: nvidia-smi
    deploy:
      resources:
        reservations:
          devices:
            - driver: nvidia
              count: 1                 # or "all", or device_ids: ["0", "2"]
              capabilities: [gpu]
```

`capabilities` is required; without it the file does not validate, and the message names the
entry by index:

```console runnable
$ docker compose config
validating compose.yaml: services.train.deploy.resources.reservations.devices.0 missing property 'capabilities'
```

The sandbox has no GPU, and a container that asks for one there does not start. Which error you
get depends on **which syntax you used**, and the two are not interchangeable:

```console runnable
$ docker compose up -d train            # deploy.resources.reservations.devices, driver: nvidia
 Container train-1 Starting
Error response from daemon: could not select device driver "nvidia" with capabilities:
```

The message ends with the capability list, printed the way Go prints a slice of slices - so the
single `gpu` you asked for comes back nested inside two sets of brackets. That is one list of
device requests, each with its own list of capabilities.

```console runnable
$ docker compose up -d train            # the short form: gpus: all
 Container train-1 Starting
Error response from daemon: failed to discover GPU vendor from CDI: no known GPU vendor found
```

The long form asks for a **named driver**, and the daemon reports that it has no `nvidia` driver
to select. `gpus: all` names no driver, so the daemon goes looking for one through CDI and
reports that it found no GPU vendor. Both mean "no GPU here", but only the first is about the
driver you asked for by name - so on a machine where the toolkit is half-installed, the two forms
can fail for different reasons and send you to different places.

That is also why `gpus: all` is not simply shorthand for the `devices` block, however often it is
described that way. The reservation form and the `gpus` form take different paths, and the error
text is the first place that shows.

On a machine with an NVIDIA GPU and the toolkit installed, `docker compose run --rm train` prints the GPU `nvidia-smi` sees.

```command
id: scale-run
question: "Start the project in the background with five replicas of `worker` for this run, overriding the file."
accept:
  - docker compose up -d --scale worker=5
  - docker compose up --scale worker=5 -d
  - docker compose up --detach --scale worker=5
  - docker compose up --scale worker=5 --detach
pattern: '^docker compose up ((-d|--detach|--scale[ =]worker=5) ?){2}$'
placeholder: docker compose …
```

## Practice

```task
id: fleet
title: Three bounded replicas
goal: |
  In `~/lab/cid/fleet`, run project **fleet** with service **api** (`nginx:alpine`): **3** replicas, published on host ports **8150 to 8152**, each limited to half a CPU, 128 MB of memory and 200 processes, and restarted on failure at most 5 times. Keep the replica count in the file, so a plain `docker compose up -d` keeps three.
hints:
  - "`deploy.replicas`, `deploy.resources.limits` with `cpus`, `memory` and `pids`, and `deploy.restart_policy`."
  - "`ports: [\"8150-8152:80\"]`."
setup: |
  docker compose -p fleet down >/dev/null 2>&1
  rm -rf /home/learner/lab/cid/fleet && mkdir -p /home/learner/lab/cid/fleet
checks:
  - name: Three replicas, and a plain up keeps them
    run: cd /home/learner/lab/cid/fleet && docker compose up -d >/dev/null 2>&1; docker ps -q --filter label=com.docker.compose.project=fleet --filter label=com.docker.compose.service=api | wc -l
    expect: "3"
  - name: Each has the limits and the restart policy
    run: docker inspect $(docker ps -q --filter label=com.docker.compose.project=fleet --filter label=com.docker.compose.service=api) -f '{{.HostConfig.NanoCpus}} {{.HostConfig.Memory}} {{.HostConfig.PidsLimit}} {{.HostConfig.RestartPolicy.Name}}:{{.HostConfig.RestartPolicy.MaximumRetryCount}}' | sort -u
    expect: 500000000 134217728 200 on-failure:5
  - name: Ports 8150, 8151 and 8152 each reach a replica
    run: for p in 8150 8151 8152; do curl -s -o /dev/null -w '%{http_code} ' --max-time 3 localhost:$p; done
    expect: "200 200 200"
    within: 15
solution: |
  mkdir -p /home/learner/lab/cid/fleet && cd /home/learner/lab/cid/fleet
  cat > compose.yaml <<'EOF'
  name: fleet
  services:
    api:
      image: nginx:alpine
      ports: ["8150-8152:80"]
      deploy:
        replicas: 3
        resources:
          limits:
            cpus: "0.5"
            memory: 128M
            pids: 200
        restart_policy:
          condition: on-failure
          max_attempts: 5
  EOF
  docker compose up -d
  cd ~
```

```mistakes Common mistakes
- **A fixed host port on a replicated service.** Only one replica can have it; publish a range or put a proxy in front.
- **`container_name` on a service you scale.** Names must be unique; leave naming to Compose.
- **Trusting `placement` or `update_config` on one Engine.** Compose ignores them without a word.
- **Mixing the two styles.** A service-level `cpus`, `mem_limit` or `pids_limit` next to `deploy.resources.limits` is an error unless both say the same; keep all limits under `deploy`.
```
