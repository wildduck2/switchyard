---
id: devices-gpus-and-ulimits
title: Devices, GPUs, and ulimits
summary: "A FUSE filesystem needs /dev/fuse, a model needs a GPU, a database needs more open files than the default allows. Give a container exactly the device it needs instead of `--privileged`, request GPUs and any device a CDI spec describes, set per-process limits, and learn which settings `docker update` can change on a running container and which need a new one."
minutes: 18
objectives:
  - Give a container one host device with `--device`, with the permissions it needs, instead of `--privileged`
  - Request GPUs with `--gpus`, and any device a CDI spec describes with `--device vendor/class=name`
  - Set ulimits per container and as the daemon's default, and throttle a container's disk I/O
  - Know what `docker update` changes on a running container, and what needs a new one
sources:
  - title: "docker container run: --device"
    url: https://docs.docker.com/reference/cli/docker/container/run/#device
  - title: "Resource constraints: GPU"
    url: https://docs.docker.com/engine/containers/resource_constraints/#gpu
  - title: "dockerd: CDI devices"
    url: https://docs.docker.com/reference/cli/dockerd/#configure-cdi-devices
  - title: "docker container run: --ulimit"
    url: https://docs.docker.com/reference/cli/docker/container/run/#ulimit
  - title: docker container update
    url: https://docs.docker.com/reference/cli/docker/container/update/
resources:
  - title: Container Device Interface specification
    url: https://github.com/cncf-tags/container-device-interface/blob/main/SPEC.md
    kind: spec
    note: "Every field a CDI spec file may have: device nodes, mounts, environment, hooks."
  - title: NVIDIA Container Toolkit
    url: https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html
    kind: docs
    note: "What a host needs before --gpus works, and how nvidia-ctk writes a CDI spec for its GPUs."
  - title: "Control Group v2: device controller"
    url: https://docs.kernel.org/admin-guide/cgroup-v2.html#device-controller
    kind: reference
    note: "How the kernel decides which device nodes a cgroup may open."
  - title: "getrlimit(2)"
    url: https://man7.org/linux/man-pages/man2/getrlimit.2.html
    kind: reference
    note: "Every ulimit, and what RLIMIT_NPROC really counts."
---

## Devices are files, and a rule

A device is a special file in `/dev` with a type, `c` for character or `b` for block, and two numbers that name its driver and unit. A container's `/dev` has only a few, and not, for example, the host's `/dev/fuse`, which FUSE filesystems such as sshfs use:

```console
$ docker run --rm alpine sh -c 'echo $(ls /dev)'
core fd full mqueue null ptmx pts random shm stderr stdin stdout tty urandom zero
$ ls -l /dev/fuse
crw-rw-rw-    1 root     root       10, 229 Sep 28 06:10 /dev/fuse
```

Two things must be true for a process to open a device: its node exists in the container, and the container's **cgroup** allows that type and those numbers. A bind mount provides the node but not the rule; `--device` provides both:

```console
$ docker run --rm -v /dev/fuse:/dev/fuse alpine sh -c 'exec 3<>/dev/fuse && echo opened'
sh: can't create /dev/fuse: Operation not permitted
$ docker run --rm --device /dev/fuse alpine sh -c 'exec 3<>/dev/fuse && echo opened'
opened
```

```diagram device-access
The node alone is refused; --device adds the cgroup rule; a CDI name applies what its spec lists.
```

`exec 3<>` opens the file for reading and writing, which is the moment the kernel checks the rule. The rule also decides what the container may do with a node it creates itself: `mknod` succeeds for any device, and opening the result does not.

```console
$ docker run --rm alpine sh -c 'mknod /tmp/f c 10 229 && echo created; exec 3<>/tmp/f && echo opened'
created
sh: can't create /tmp/f: Operation not permitted
```

## Only what it needs

The full form is `--device HOST[:CONTAINER[:PERMISSIONS]]`, where the permissions are `r` to read, `w` to write and `m` to create nodes, all three by default:

```console
$ docker run --rm --device /dev/fuse:/dev/fuse:r alpine sh -c 'exec 3</dev/fuse && echo opened for reading; exec 4>/dev/fuse && echo opened for writing'
opened for reading
sh: can't create /dev/fuse: Operation not permitted
$ docker run -d --name devs --device /dev/fuse:/dev/fuse:rw alpine sleep 1d
$ docker inspect -f '{{json .HostConfig.Devices}}' devs
[{"PathOnHost":"/dev/fuse","PathInContainer":"/dev/fuse","CgroupPermissions":"rw"}]
```

A device that appears after the container starts, such as a USB adapter plugged in later, cannot be named at `docker run`. `--device-cgroup-rule` allows a type and numbers in advance, and a bind mount brings the nodes in, usually of a directory such as `/dev/bus/usb`:

```console
$ docker run --rm --device-cgroup-rule 'c 10:229 rw' -v /dev/fuse:/dev/fuse alpine sh -c 'exec 3<>/dev/fuse && echo opened'
opened
```

`--privileged` would also open `/dev/fuse`, along with every other device on the host, every capability and no seccomp filter; [[security]] shows why that is a last resort. Name the device, and add only what else the program needs. Mounting a FUSE filesystem such as sshfs, for example, also takes the capability to mount:

- with `--device /dev/fuse` alone, sshfs fails with `fusermount3: mount failed: Operation not permitted`;
- with `--cap-add SYS_ADMIN` alone, it fails with `fuse: device /dev/fuse not found`;
- with both, it mounts. On hosts with AppArmor, Docker's default profile denies mounts too, and the container also needs `--security-opt apparmor=unconfined`.

```quiz
id: bind-device
question: "`docker run -v /dev/ttyUSB0:/dev/ttyUSB0 app` starts, but the app fails with `Operation not permitted` on the serial port. Why?"
options:
  - text: "The bind mount brings the node, but the container's cgroup does not allow that device"
    correct: true
  - text: "The container runs as root, which may not use devices"
    why: "Root in a container can use every device its cgroup allows."
  - text: "Serial ports need a GPU runtime"
    why: "Any character device works with --device."
  - text: "The mount must be read-only"
    why: "The cgroup refuses the device whatever the mount's options."
explain: "Use --device /dev/ttyUSB0, or a --device-cgroup-rule for devices that come and go."
```

```command
id: device-read
question: "Run **reader** from `alpine`, detached, running `sleep 1d`, with the host's random number generator `/dev/hwrng` at `/dev/rng` in the container, for reading only."
accept:
  - docker run -d --name reader --device /dev/hwrng:/dev/rng:r alpine sleep 1d
  - docker run -d --device /dev/hwrng:/dev/rng:r --name reader alpine sleep 1d
pattern: '^(?=.*\s-d\b)(?=.*\s--name[ =]reader\b)(?=.*\s--device[ =]/dev/hwrng:/dev/rng:r\s)docker run .*\salpine(:\S+)? sleep 1d$'
placeholder: docker run …
```

## GPUs

`--gpus` asks for GPUs: `--gpus all`, a number such as `--gpus 2`, or particular ones with `--gpus '"device=0,2"'`. The host needs the vendor's driver and, for NVIDIA, the **NVIDIA Container Toolkit**. Docker Engine 29 finds GPUs through CDI, described below; on a host with none, such as this sandbox, it says so:

```console
$ docker run --rm --gpus all alpine true
docker: Error response from daemon: failed to discover GPU vendor from CDI: no known GPU vendor found
```

On a host with an NVIDIA GPU and the toolkit, `docker run --rm --gpus all ubuntu nvidia-smi` lists the GPUs the container sees. Compose asks for them under `deploy.resources.reservations.devices`, and Docker Desktop on Windows passes NVIDIA GPUs through WSL 2.

## CDI: devices described by a file

A GPU needs more than a device node: driver libraries mounted from the host, environment variables, sometimes a hook that runs before the container starts. The **Container Device Interface** puts that in a spec file, which the vendor's tools write to `/etc/cdi` or `/var/run/cdi`. NVIDIA's is made with `nvidia-ctk cdi generate`. Docker reads those directories:

```console
$ docker info | grep -A2 CDI
 CDI spec directories:
  /etc/cdi
  /var/run/cdi
```

A spec names a **kind**, `vendor/class`, and its devices; each device lists the edits the container gets. This one, written by hand, describes `/dev/fuse`:

```yaml
# /etc/cdi/lab.yaml
cdiVersion: "0.6.0"
kind: lab.example/fuse
devices:
  - name: fuse
    containerEdits:
      deviceNodes:
        - path: /dev/fuse
      env:
        - FUSE_DEVICE=/dev/fuse
```

`--device` takes the fully qualified name, `kind=name`:

```console
$ docker info -f '{{json .DiscoveredDevices}}'
[{"Source":"cdi","ID":"lab.example/fuse=fuse"}]
$ docker run --rm --device lab.example/fuse=fuse alpine sh -c 'echo $FUSE_DEVICE; exec 3<>/dev/fuse && echo opened'
/dev/fuse
opened
$ docker run --rm --device lab.example/fuse=nope alpine true
docker: Error response from daemon: CDI device injection failed: unresolvable CDI devices lab.example/fuse=nope
```

The daemon reads new and changed spec files as they appear, with no reload. A container records the request, not the edits:

```console
$ docker run -d --name cdi1 --device lab.example/fuse=fuse alpine sleep 1d
$ docker inspect -f '{{json .HostConfig.DeviceRequests}} {{json .HostConfig.Devices}}' cdi1
[{"Driver":"cdi","Count":0,"DeviceIDs":["lab.example/fuse=fuse"],"Capabilities":null,"Options":null}] []
```

So the spec is read again at each start: a changed spec applies after `docker restart`, and a container whose spec has gone does not start at all, with the same `unresolvable CDI devices` error. The environment goes to the container's main process only, not into `Config.Env`, so `docker exec cdi1 env` does not show `FUSE_DEVICE`; `/proc/1/environ` does. A spec file with an error is skipped, and `docker info` lists it under warnings. With NVIDIA's spec in place, `--device nvidia.com/gpu=all` is the CDI way of writing `--gpus all`.

```quiz
id: cdi-needs
question: "What must exist before `docker run --device acme.com/fpga=card0 …` works?"
options:
  - text: "A CDI spec in /etc/cdi or /var/run/cdi with the kind acme.com/fpga and a device named card0"
    correct: true
  - text: "A device node called /dev/acme.com/fpga=card0"
    why: "A CDI name is not a path; the spec says which nodes to create."
  - text: "An entry for acme.com in daemon.json, and a restart"
    why: "The daemon finds spec files in its CDI directories without a restart."
  - text: "The NVIDIA Container Toolkit"
    why: "CDI is vendor-neutral; the toolkit writes specs for NVIDIA devices only."
explain: "The name is kind=device, looked up in the spec files."
```

## Ulimits

Ulimits are the kernel's per-process limits, which `ulimit` shows in a shell: open files, processes, core dump size, locked memory. Each has a **soft** limit, which applies, and a **hard** limit, up to which a process may raise its soft one. A container gets the daemon's:

```console
$ docker run --rm alpine sh -c 'ulimit -n; ulimit -Hn; ulimit -c'
1048576
1048576
0
$ docker run --rm --ulimit nofile=1024:2048 alpine sh -c 'ulimit -n; ulimit -Hn; ulimit -n 2048 && echo raised to 2048; ulimit -n 4096'
1024
2048
raised to 2048
sh: error setting limit: Operation not permitted
```

`--ulimit name=soft:hard` sets one; a single number sets both. The names are those of `setrlimit`, without the `RLIMIT_` prefix, in lower case: `nofile`, `nproc`, `core`, `memlock`, `stack`. Even root in the container cannot go past the hard limit, since that takes a capability containers do not have. Mistakes are caught before the container is created:

```console
$ docker run --rm --ulimit nofile=4096:1024 alpine true
invalid argument "nofile=4096:1024" for "--ulimit" flag: ulimit soft limit must be less than or equal to hard limit: 4096 > 1024
```

**`nproc` is not a per-container limit.** It counts every process and thread of the user ID, in all containers and on the host, which is why containers with the same `--user` affect each other:

```console
$ docker run -d --name crowd --user 12345 alpine sh -c 'for i in 1 2 3 4 5 6 7 8 9 10; do sleep 1d & done; wait'
$ docker run --rm --user 12345 --ulimit nproc=8 alpine echo started
exec /bin/echo: resource temporarily unavailable
$ docker run --rm --user 12346 --ulimit nproc=8 alpine echo started
started
```

To cap a container's processes, use `--pids-limit` from the lesson on resource limits, which counts per container.

The daemon's defaults come from `default-ulimits` in `/etc/docker/daemon.json`, the daemon's configuration file that [[engine-administration]] covers. They take effect for new containers after a **restart** of the daemon; a reload does not apply them. `--ulimit` overrides them per container:

```json
{
  "default-ulimits": {
    "nofile": { "Name": "nofile", "Soft": 4096, "Hard": 65536 }
  }
}
```

```quiz
id: nproc-shared
question: "Three services run as user 1000 in separate containers, each with `--ulimit nproc=200`. One of them starts 250 threads. What happens?"
options:
  - text: "New processes and threads of user 1000 fail in all three containers until the count drops"
    correct: true
  - text: "Only the busy container is affected"
    why: "RLIMIT_NPROC counts the user ID's processes everywhere, not per container."
  - text: "Nothing: nproc counts processes, not threads"
    why: "Threads count too."
  - text: "The busy container is killed"
    why: "Only the fork or exec that goes over the limit fails."
explain: "--pids-limit counts per container, which is what you want."
```

## Disk I/O

The `--device-read-bps`, `--device-write-bps` and their `-iops` twins throttle a container's reads and writes on one block device, the disk that holds the data. In the sandbox it is `/dev/vda`; `df` shows yours.

```console
$ docker run --rm alpine dd if=/dev/zero of=/tmp/f bs=1M count=20 oflag=direct
20971520 bytes (20.0MB) copied, 0.004641 seconds, 4.2GB/s
$ docker run --rm --device-write-bps /dev/vda:2mb alpine dd if=/dev/zero of=/tmp/f bs=1M count=20 oflag=direct
20971520 bytes (20.0MB) copied, 9.993546 seconds, 2.0MB/s
```

`--blkio-weight` shares the disk by weight instead, but only with an I/O scheduler that supports it. The sandbox's kernel has none, and the container fails to start with `…/io.weight: no such file or directory`.

## What docker update changes

`docker update` changes a running container's CPU, memory and process limits, its block I/O weight, and its restart policy, with no restart:

```console
$ docker update --pids-limit 50 --cpus 0.5 app
app
$ docker update --ulimit nofile=10 app
unknown flag: --ulimit
```

Everything else in this lesson is fixed when the container is created: devices, device rules, GPUs, CDI devices, ulimits and I/O throttles. Changing them means removing the container and running a new one, which is why their values belong in a Compose file rather than in someone's shell history.

```quiz
id: update-scope
question: "A running database needs a higher `nofile` limit and a higher `--pids-limit`. What do you do?"
options:
  - text: "Recreate it with both: ulimits cannot be changed on a running container"
    correct: true
  - text: "`docker update --ulimit nofile=… --pids-limit …`"
    why: "docker update has no --ulimit flag."
  - text: "`docker update --pids-limit …`, then `ulimit -n` inside the container"
    why: "Inside the container, the soft limit can only rise to the hard one."
  - text: "Change default-ulimits and reload the daemon"
    why: "default-ulimits applies to new containers, after a restart."
explain: "The pids limit alone could be updated; once the container is recreated anyway, set both."
```

## Practice

```task
id: fuse-device
title: /dev/fuse and nothing else
goal: |
  Run **fuser** from `alpine:3.22`, detached, running `sleep 1d`, able to open the host's `/dev/fuse` at the same path for reading and writing. It must not be privileged, and must not be able to create device nodes of that device.
hints:
  - "`--device HOST:CONTAINER:PERMISSIONS`, with `rw`."
setup: docker rm -f fuser >/dev/null 2>&1; true
checks:
  - name: fuser has /dev/fuse, rw, and is not privileged
    run: docker inspect -f '{{json .HostConfig.Devices}} {{.HostConfig.Privileged}}' fuser
    expect: '[{"PathOnHost":"/dev/fuse","PathInContainer":"/dev/fuse","CgroupPermissions":"rw"}] false'
  - name: fuser opens /dev/fuse
    run: docker exec fuser sh -c 'exec 3<>/dev/fuse && echo opened'
    expect: opened
solution: docker run -d --name fuser --device /dev/fuse:/dev/fuse:rw alpine:3.22 sleep 1d
```

```exercise
id: cdi-spec
title: A CDI spec of your own
prompt: |
  Write `/etc/cdi/lab.yaml`, a CDI spec of the kind **lab.example/fuse** with one device, **fuse**, that gives a container `/dev/fuse` and the environment variable `FUSE_DEVICE=/dev/fuse`. The checks run a container with `--device lab.example/fuse=fuse`.
file: /etc/cdi/lab.yaml
lang: yaml
starter: |
  cdiVersion: "0.6.0"
  kind: lab.example/fuse
  devices: []
lint:
  - name: Names the device fuse
    match: 'name:\s*"?fuse"?'
  - name: Adds a device node
    match: deviceNodes
checks:
  - name: The daemon discovers lab.example/fuse=fuse
    run: docker info -f '{{range .DiscoveredDevices}}{{println .ID}}{{end}}' | grep -x lab.example/fuse=fuse
    expect: lab.example/fuse=fuse
    within: 5
  - name: A container gets the device and the variable
    run: docker run --rm --device lab.example/fuse=fuse alpine:3.22 sh -c 'echo $FUSE_DEVICE; exec 3<>/dev/fuse && echo opened'
    expect: |-
      /dev/fuse
      opened
setup: mkdir -p /etc/cdi && docker pull -q alpine:3.22 >/dev/null
solution: |
  cdiVersion: "0.6.0"
  kind: lab.example/fuse
  devices:
    - name: fuse
      containerEdits:
        deviceNodes:
          - path: /dev/fuse
        env:
          - FUSE_DEVICE=/dev/fuse
```

```task
id: db-limits
title: Limits for a database
goal: |
  **db** runs from `alpine:3.22` with `sleep 1d`, and its default limits. It needs **8192** open files, soft and hard, and at most **200** processes. Give it both; it must keep its name, image and command.
hints:
  - "Which of the two can `docker update` change? The other one means a new container."
setup: |
  docker rm -f db >/dev/null 2>&1
  docker run -d --name db alpine:3.22 sleep 1d >/dev/null
checks:
  - name: db allows 8192 open files, soft and hard
    run: docker exec db sh -c 'ulimit -n; ulimit -Hn'
    expect: |-
      8192
      8192
  - name: db allows 200 processes
    run: docker inspect -f '{{.HostConfig.PidsLimit}} {{.Config.Image}} {{join .Config.Cmd " "}}' db
    expect: 200 alpine:3.22 sleep 1d
solution: |
  docker rm -f db
  docker run -d --name db --ulimit nofile=8192 --pids-limit 200 alpine:3.22 sleep 1d
```

```mistakes Common mistakes
- **Bind-mounting a device.** The node appears and the cgroup refuses it; use `--device`.
- **`--privileged` for one device.** It hands over every device and capability; name the one device.
- **`--ulimit nproc` as a per-container limit.** It counts the user ID everywhere; use `--pids-limit`.
- **Reloading the daemon after changing default-ulimits.** They apply after a restart, to new containers.
- **Expecting `docker update` to change ulimits or devices.** Recreate the container.
```
