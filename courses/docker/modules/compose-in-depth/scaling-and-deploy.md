---
id: scaling-and-deploy
title: Replicas and resources
summary: "`deploy` started as Swarm's section of a Compose file, and plain Compose now honours most of it: replicas, CPU, memory and process limits, memory reservations, restart policies and GPU reservations. Learn which keys apply on a single Engine and which are silently ignored, how replicas share a name and a range of ports, and how to give a service a GPU."
minutes: 14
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

```console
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

```console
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

```console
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

```console
$ docker compose config
services.deploy.replicas: can't set container_name and api as container name must be unique: invalid compose project
```

Scaling down removes the highest-numbered replicas first, and `replicas` in the file wins again
on the next plain `up`:

```console
$ docker compose up -d --scale api=2
$ docker compose ps --format '{{.Name}}' api
myproj-api-1
myproj-api-2
$ docker compose up -d          # the file still says replicas: 3
$ docker compose ps -q api | wc -l
3
```

`docker compose up -d --scale api=5` overrides `replicas` for that run only.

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

```console
$ docker inspect t5-api-1 -f '{{.HostConfig.NanoCpus}} {{.HostConfig.Memory}} {{.HostConfig.MemoryReservation}} {{.HostConfig.PidsLimit}} {{.HostConfig.RestartPolicy.Name}}:{{.HostConfig.RestartPolicy.MaximumRetryCount}}'
500000000 134217728 67108864 100 on-failure:3
```

These are the same settings as `docker run --cpus 0.5 --memory 128m --memory-reservation 64m --pids-limit 100 --restart on-failure:3`, whose effect the [[configuring-containers]] module showed.

The older service-level keys `cpus`, `mem_limit`, `pids_limit` and `restart` set the same things. Use one style per service: once a service has `deploy.resources.limits`, a service-level limit beside it is an error unless `limits` sets the same value, even when `limits` does not mention that resource at all:

```console
$ docker compose config
services.a: can't set distinct values on 'cpus' and 'deploy.resources.limits.cpus': invalid compose project
```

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

```console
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

```console
$ docker compose config
validating compose.yaml: services.train.deploy.resources.reservations.devices.0 missing property 'capabilities'
```

The sandbox has no GPU, and a container that asks for one there does not start. Which error you
get depends on **which syntax you used**, and the two are not interchangeable:

```console
$ docker compose up -d train            # deploy.resources.reservations.devices, driver: nvidia
 Container train-1 Starting
Error response from daemon: could not select device driver "nvidia" with capabilities:
```

The message ends with the capability list, printed the way Go prints a slice of slices - so the
single `gpu` you asked for comes back nested inside two sets of brackets. That is one list of
device requests, each with its own list of capabilities.

```console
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
  In `/root/lab/cid/fleet`, run project **fleet** with service **api** (`nginx:alpine`): **3** replicas, published on host ports **8150 to 8152**, each limited to half a CPU, 128 MB of memory and 200 processes, and restarted on failure at most 5 times. Keep the replica count in the file, so a plain `docker compose up -d` keeps three.
hints:
  - "`deploy.replicas`, `deploy.resources.limits` with `cpus`, `memory` and `pids`, and `deploy.restart_policy`."
  - "`ports: [\"8150-8152:80\"]`."
setup: |
  docker compose -p fleet down >/dev/null 2>&1
  rm -rf /root/lab/cid/fleet && mkdir -p /root/lab/cid/fleet
checks:
  - name: Three replicas, and a plain up keeps them
    run: cd /root/lab/cid/fleet && docker compose up -d >/dev/null 2>&1; docker ps -q --filter label=com.docker.compose.project=fleet --filter label=com.docker.compose.service=api | wc -l
    expect: "3"
  - name: Each has the limits and the restart policy
    run: docker inspect $(docker ps -q --filter label=com.docker.compose.project=fleet --filter label=com.docker.compose.service=api) -f '{{.HostConfig.NanoCpus}} {{.HostConfig.Memory}} {{.HostConfig.PidsLimit}} {{.HostConfig.RestartPolicy.Name}}:{{.HostConfig.RestartPolicy.MaximumRetryCount}}' | sort -u
    expect: 500000000 134217728 200 on-failure:5
  - name: Ports 8150, 8151 and 8152 each reach a replica
    run: for p in 8150 8151 8152; do curl -s -o /dev/null -w '%{http_code} ' --max-time 3 localhost:$p; done
    expect: "200 200 200"
    within: 15
solution: |
  mkdir -p /root/lab/cid/fleet && cd /root/lab/cid/fleet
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
  cd /root
```

```mistakes Common mistakes
- **A fixed host port on a replicated service.** Only one replica can have it; publish a range or put a proxy in front.
- **`container_name` on a service you scale.** Names must be unique; leave naming to Compose.
- **Trusting `placement` or `update_config` on one Engine.** Compose ignores them without a word.
- **Mixing the two styles.** A service-level `cpus`, `mem_limit` or `pids_limit` next to `deploy.resources.limits` is an error unless both say the same; keep all limits under `deploy`.
```
