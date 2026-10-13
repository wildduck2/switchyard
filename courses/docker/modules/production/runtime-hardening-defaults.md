---
id: runtime-hardening-defaults
title: Production runtime defaults
summary: "Every module so far added one setting that belongs on a production container. This lesson starts from what `docker run` gives you by default, inspected field by field, then builds one Redis container with a restart policy, memory, CPU and process limits, rotated logs, a read-only root filesystem, a non-root user without capabilities, an init process, a stop timeout, a local-only port and a fast healthcheck, and proves each one from inside. It changes limits live with `docker update`, moves everything into a production Compose file layered over the development one, and ends with the defaults that belong in `daemon.json`."
minutes: 25
objectives:
  - Know what a container gets by default and read each production setting back with `docker inspect` and from inside the container
  - Assemble a production `docker run` with restart, limits, logging, filesystem, privilege, init, port and health settings
  - Change limits on a running container with `docker update`, and know which settings need a new container
  - Express the same settings in a production Compose file layered over the development one, and know which defaults belong in `daemon.json`
sources:
  - title: Use Compose in production
    url: https://docs.docker.com/compose/how-tos/production/
  - title: Resource constraints
    url: https://docs.docker.com/engine/containers/resource_constraints/
  - title: Local file logging driver
    url: https://docs.docker.com/engine/logging/drivers/local/
  - title: "docker container update"
    url: https://docs.docker.com/reference/cli/docker/container/update/
resources:
  - title: "Start containers automatically"
    url: https://docs.docker.com/engine/containers/start-containers-automatically/
    kind: docs
    note: "Restart policies in detail, and why unless-stopped is the usual choice."
  - title: "Docker daemon configuration"
    url: https://docs.docker.com/engine/daemon/
    kind: docs
    note: "daemon.json: default log driver, address pools, live restore and more."
  - title: "Live restore"
    url: https://docs.docker.com/engine/daemon/live-restore/
    kind: docs
    note: "Keep containers running while the Docker daemon restarts or upgrades."
  - title: "Merge Compose files"
    url: https://docs.docker.com/compose/how-tos/multiple-compose-files/merge/
    kind: docs
    note: "How a second file changes the first, and the !reset and !override tags."
  - title: "CIS Docker Benchmark"
    url: https://www.cisecurity.org/benchmark/docker
    kind: guide
    note: "The full production checklist, of which this lesson is the everyday core."
---

## What you get by default

A container started with no options, and the fields this lesson will change:

```console runnable
$ docker run -d --name plain redis:alpine
233dc3a92335fb014d8cdbf7d49a4a39820e8b2c510ecae54bf09731a299016f
$ docker inspect plain | jq '.[0] | {Restart: .HostConfig.RestartPolicy.Name, Memory: .HostConfig.Memory, NanoCpus: .HostConfig.NanoCpus, PidsLimit: .HostConfig.PidsLimit, Log: .HostConfig.LogConfig, ReadonlyRootfs: .HostConfig.ReadonlyRootfs, User: .Config.User, CapDrop: .HostConfig.CapDrop, SecurityOpt: .HostConfig.SecurityOpt, Init: .HostConfig.Init, StopTimeout: .Config.StopTimeout, Ports: .HostConfig.PortBindings, Health: .State.Health}'
{
  "Restart": "no",
  "Memory": 0,
  "NanoCpus": 0,
  "PidsLimit": null,
  "Log": {
    "Type": "json-file",
    "Config": {}
  },
  "ReadonlyRootfs": false,
  "User": "",
  "CapDrop": null,
  "SecurityOpt": null,
  "Init": null,
  "StopTimeout": null,
  "Ports": {},
  "Health": null
}
```

- **`Restart: "no"`**: if it crashes, or the host reboots, it stays down.
- **`Memory: 0`, `NanoCpus: 0`, `PidsLimit: null`**: no limits. A leak or a fork bomb takes the whole host with it.
- **`json-file` with an empty `Config`**: logs grow without bound (the cleanup lesson in this module turned 2 MB of output into a 24.2 MiB file).
- **`ReadonlyRootfs: false`**: anything, including an attacker, can change the image's files.
- **`User: ""`**: the image's user, here root (the Redis entrypoint switches to `redis` itself for the server, but not for anything else).
- **`CapDrop`, `SecurityOpt`, `Init`, `StopTimeout`: null**: default capabilities, no extra protections, no init process, and the default 10 second stop timeout.
- **`Ports: {}`**: nothing published, which is fine; **`Health: null`**: the image has no healthcheck, so nobody can see whether Redis answers.

The same from inside, for a process started in the container:

```console runnable
$ docker exec plain sh -c 'id; grep -E "^(CapEff|NoNewPrivs)" /proc/self/status; cat /sys/fs/cgroup/memory.max /sys/fs/cgroup/pids.max /sys/fs/cgroup/cpu.max; touch /x && echo root filesystem writable'
uid=0(root) gid=0(root) groups=0(root),0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video)
CapEff:	00000000a80425fb
NoNewPrivs:	0
max
max
max 100000
root filesystem writable
$ docker rm -f plain
plain
```

- Root, with `CapEff` `00000000a80425fb`: the 14 capabilities Docker grants by default ([[security]] decodes them), and `NoNewPrivs 0`, so a setuid program could gain more.
- The cgroup files say `max`: no memory or process limit, and `max 100000`, no CPU quota in each 100 ms period.
- The root filesystem is writable.

## The checklist

| Concern | Setting | From |
| --- | --- | --- |
| comes back after crashes and reboots | `--restart unless-stopped` | [[configuring-containers]] |
| cannot starve the host | `-m 128m --memory-swap 128m`, `--cpus 0.5`, `--pids-limit 100` | [[configuring-containers]] |
| logs cannot fill the disk | `--log-driver local`, `max-size`, `max-file` | [[debugging]] |
| image cannot be modified | `--read-only`, with a volume and `--tmpfs` for what must be written | [[storage]] and [[security]] |
| minimal privileges | `--user`, `--cap-drop ALL`, `--security-opt no-new-privileges` | [[security]] |
| stops cleanly | `--init` or signal handling, a fitting `--stop-timeout` | this module |
| health is visible | a healthcheck with a start interval | this module |
| data survives | a named volume | [[storage]] |
| only needed ports, on the right address | `-p 127.0.0.1:…` or nothing | [[networking]] |

## One command

```console runnable
$ docker run -d --name prod-redis \
  --restart unless-stopped \
  -m 128m --memory-swap 128m --cpus 0.5 --pids-limit 100 \
  --log-driver local --log-opt max-size=5m --log-opt max-file=3 \
  --read-only --tmpfs /tmp \
  -v prod-redis-data:/data \
  --user redis --cap-drop ALL --security-opt no-new-privileges \
  --init --stop-timeout 20 \
  -p 127.0.0.1:6379:6379 \
  --health-cmd 'redis-cli ping | grep -q PONG' \
  --health-interval 10s --health-start-period 10s --health-start-interval 1s \
  redis:alpine
6d981b5a2aa68a54aae0e460ca79feb063c79804d66b2289312f0c12af1e7909
```

Line by line:

- **`--restart unless-stopped`**: restarted after any exit and after a daemon restart, except when you stopped it yourself.
- **`-m 128m --memory-swap 128m`**: 128 MiB of memory, and memory plus swap also 128 MiB, so no swap at all. Without `--memory-swap`, the container could use as much swap again. **`--cpus 0.5`**: half a CPU. **`--pids-limit 100`**: at most 100 processes and threads.
- **`--log-driver local`**: "writes them to an internal storage that's optimized for performance and disk use", and by default "preserves 100MB of log messages per container and uses automatic compression" (from the docs): 5 files of 20m. Here 3 files of 5m.
- **`--read-only --tmpfs /tmp`**: the root filesystem cannot be written; `/tmp` is a tmpfs in memory for scratch files.
- **`-v prod-redis-data:/data`**: Redis's data, the one place it must write, on a named volume.
- **`--user redis --cap-drop ALL --security-opt no-new-privileges`**: the whole container, entrypoint included, runs as `redis`, with no capabilities, and nothing can gain privileges through setuid binaries. The Redis entrypoint supports this: it drops privileges only if "our uid is 0 (container started without explicit --user) and we have capabilities required to drop privs" (from its script, `/usr/local/bin/docker-entrypoint.sh`).
- **`--init --stop-timeout 20`**: `docker-init` as PID 1 forwards signals and reaps zombies; `docker stop` waits 20 seconds before killing. The signals lesson in this module explains both.
- **`-p 127.0.0.1:6379:6379`**: reachable from the host only, not from the network.
- **`--health-cmd`**, with **`--health-start-interval 1s`**: during the 10 second start period Docker checks every second, so the container is healthy within seconds; after that every 10 seconds. The healthchecks lesson in this module covers the timing.

### Reading it back

```console runnable
$ docker ps --filter name=prod-redis --format '{{.Names}} | {{.Status}} | {{.Ports}}'
prod-redis | Up 4 seconds (healthy) | 127.0.0.1:6379->6379/tcp
$ docker inspect prod-redis | jq '.[0] | {Restart: .HostConfig.RestartPolicy.Name, Memory: .HostConfig.Memory, MemorySwap: .HostConfig.MemorySwap, NanoCpus: .HostConfig.NanoCpus, PidsLimit: .HostConfig.PidsLimit, Log: .HostConfig.LogConfig, ReadonlyRootfs: .HostConfig.ReadonlyRootfs, Tmpfs: .HostConfig.Tmpfs, User: .Config.User, CapDrop: .HostConfig.CapDrop, SecurityOpt: .HostConfig.SecurityOpt, Init: .HostConfig.Init, StopTimeout: .Config.StopTimeout, Ports: .HostConfig.PortBindings, Health: .State.Health.Status}'
{
  "Restart": "unless-stopped",
  "Memory": 134217728,
  "MemorySwap": 134217728,
  "NanoCpus": 500000000,
  "PidsLimit": 100,
  "Log": {
    "Type": "local",
    "Config": {
      "max-file": "3",
      "max-size": "5m"
    }
  },
  "ReadonlyRootfs": true,
  "Tmpfs": {
    "/tmp": ""
  },
  "User": "redis",
  "CapDrop": [
    "ALL"
  ],
  "SecurityOpt": [
    "no-new-privileges"
  ],
  "Init": true,
  "StopTimeout": 20,
  "Ports": {
    "6379/tcp": [
      {
        "HostIp": "127.0.0.1",
        "HostPort": "6379"
      }
    ]
  },
  "Health": "healthy"
}
```

`Memory` and `MemorySwap` are bytes (128 × 1024 × 1024), `NanoCpus` is billionths of a CPU, and the `Tmpfs` value `""` means default mount options.

And from inside:

```console runnable
$ docker exec prod-redis sh -c 'id; grep -E "^(CapEff|NoNewPrivs)" /proc/self/status; cat /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory.swap.max /sys/fs/cgroup/pids.max /sys/fs/cgroup/cpu.max; touch /x; touch /tmp/x && echo /tmp writable; ps -o pid,user,args'
touch: /x: Read-only file system
uid=999(redis) gid=1000(redis) groups=1000(redis)
CapEff:	0000000000000000
NoNewPrivs:	1
134217728
0
100
50000 100000
/tmp writable
PID   USER     COMMAND
    1 redis    /sbin/docker-init -- docker-entrypoint.sh redis-server
    6 redis    redis-server *:6379
   26 redis    ps -o pid,user,args
```

- `touch: /x: Read-only file system` is printed first: stdout and stderr travel as separate streams, and their order in the combined output is not guaranteed.
- `uid=999(redis)`, `CapEff` all zeros, `NoNewPrivs 1`.
- `memory.max` 134217728, `memory.swap.max` 0, `pids.max` 100, and `cpu.max` `50000 100000`: 50 ms of CPU time in every 100 ms period, half a CPU.
- PID 1 is `/sbin/docker-init`, with the entrypoint and `redis-server` below it, all as `redis`.

### It survives, and it stops cleanly

Data in the volume, a crash-like exit, and a stop:

```console runnable
$ docker exec prod-redis sh -c 'redis-cli set visits 41 && redis-cli incr visits && redis-cli save && ls -l /data'
OK
42
OK
total 4
-rw-------    1 redis    redis          104 Sep 30 09:27 dump.rdb
$ docker exec prod-redis redis-cli shutdown; sleep 3; docker inspect -f '{{.RestartCount}} {{.State.Status}} {{.State.Health.Status}}' prod-redis
1 running healthy
$ sleep 3; docker exec prod-redis redis-cli get visits
42
$ time docker stop prod-redis
prod-redis

real	0m0.207s
user	0m0.010s
sys	0m0.004s
$ docker inspect -f '{{.State.ExitCode}} {{.HostConfig.RestartPolicy.Name}}' prod-redis && docker start prod-redis
0 unless-stopped
prod-redis
```

- `redis-cli shutdown` made Redis exit on its own: `unless-stopped` restarted it (`RestartCount` 1), and `visits` is still 42 because `dump.rdb` is on the volume.
- `docker stop` took 0.2 seconds: the SIGTERM reached Redis through `docker-init`, Redis saved and exited 0. A `docker stop` counts as stopped by you, so the policy did not restart it; `docker start` did.

The log shows both endings, `User requested shutdown` for the first and `Received SIGTERM` for the second:

```console runnable
$ docker logs prod-redis 2>&1 | grep -E 'Received SIGTERM|User requested shutdown|DB saved on disk|Ready to accept|exiting now'
6:M 30 Sep 2026 09:27:34.751 * Ready to accept connections tcp
6:M 30 Sep 2026 09:27:39.010 * DB saved on disk
6:M 30 Sep 2026 09:27:39.089 * User requested shutdown...
6:M 30 Sep 2026 09:27:39.092 * DB saved on disk
7:M 30 Sep 2026 09:27:39.384 * Ready to accept connections tcp
7:signal-handler (1790760465) Received SIGTERM scheduling shutdown...
7:M 30 Sep 2026 09:27:45.208 * User requested shutdown...
7:M 30 Sep 2026 09:27:45.209 * DB saved on disk
7:M 30 Sep 2026 09:27:45.524 * Ready to accept connections tcp
```

With the `local` driver, `LogPath` is empty and the files are Docker's own format, which "are designed to be exclusively accessed by the Docker daemon" (from the docs). Read them with `docker logs`:

```console runnable
$ docker inspect -f '{{printf "%q" .LogPath}}' prod-redis
""
$ sudo ls -l /var/lib/docker/containers/$(docker inspect -f '{{.Id}}' prod-redis)/local-logs
total 24
-rw-r----- 1 root root 24481 Sep 30 09:27 container.log
```

## Changing a running container

`docker update` "dynamically updates container configuration" (from the reference), without a restart:

```console runnable
$ docker update --memory 256m --memory-swap 256m --pids-limit 200 prod-redis && docker exec prod-redis cat /sys/fs/cgroup/memory.max /sys/fs/cgroup/pids.max
prod-redis
268435456
200
$ docker update --read-only=false prod-redis
unknown flag: --read-only

Usage:  docker update [OPTIONS] CONTAINER [CONTAINER...]

Run 'docker update --help' for more information
```

The cgroup files changed at once. But `docker update` only has the resource flags (CPU, memory, block I/O weight, PIDs) and `--restart`; the read-only filesystem, the user, capabilities, logging, ports and mounts are fixed when the container is created. Changing them means a new container, which is the strongest argument for keeping all of it in a file.

## The same in Compose

The docs suggest "defining an additional Compose file, for example `compose.production.yaml`, with production-specific configuration details. This configuration file only needs to include the changes you want to make from the original Compose file". The development file and the production additions:

```console runnable
$ cat compose.yaml compose.production.yaml
name: prodstack
services:
  cache:
    image: redis:alpine
    ports:
      - "6379:6379"
    volumes:
      - cache-data:/data
volumes:
  cache-data:
services:
  cache:
    restart: unless-stopped
    mem_limit: 128m
    memswap_limit: 128m
    cpus: 0.5
    pids_limit: 100
    read_only: true
    tmpfs:
      - /tmp
    user: redis
    cap_drop:
      - ALL
    security_opt:
      - no-new-privileges:true
    init: true
    stop_grace_period: 20s
    ports: !override
      - "127.0.0.1:6379:6379"
    logging:
      driver: local
      options:
        max-size: "5m"
        max-file: "3"
    healthcheck:
      test: ["CMD", "redis-cli", "ping"]
      interval: 10s
      start_period: 10s
      start_interval: 1s
```

Most keys are the `docker run` flags with underscores: `mem_limit`, `memswap_limit`, `cpus`, `pids_limit`, `read_only`, `cap_drop`, `security_opt`, `init`, `stop_grace_period` (`--stop-timeout`), `logging` and `healthcheck`. The merged result:

```console runnable
$ docker compose -f compose.yaml -f compose.production.yaml config
name: prodstack
services:
  cache:
    cap_drop:
      - ALL
    cpus: 0.5
    healthcheck:
      test:
        - CMD
        - redis-cli
        - ping
      interval: 10s
      start_period: 10s
      start_interval: 1s
    image: redis:alpine
    init: true
    logging:
      driver: local
      options:
        max-file: "3"
        max-size: 5m
    mem_limit: "134217728"
    memswap_limit: "134217728"
    networks:
      default: null
    pids_limit: 100
    ports:
      - mode: ingress
        host_ip: 127.0.0.1
        target: 6379
        published: "6379"
        protocol: tcp
    read_only: true
    restart: unless-stopped
    security_opt:
      - no-new-privileges:true
    stop_grace_period: 20s
    tmpfs:
      - /tmp
    user: redis
    volumes:
      - type: volume
        source: cache-data
        target: /data
        volume: {}
networks:
  default:
    name: prodstack_default
volumes:
  cache-data:
    name: prodstack_cache-data
```

- Sizes became bytes (`mem_limit: "134217728"`), the healthcheck test a list, and the port the long syntax.
- **`ports: !override`** replaced the development port list. Without it, Compose merges `ports` lists and keeps both bindings, the one on every address included:

```console runnable
$ cat ports-only.yaml && docker compose -f compose.yaml -f ports-only.yaml config --format json | jq -c '.services.cache.ports[] | {host_ip, published, target}'
services:
  cache:
    ports:
      - "127.0.0.1:6379:6379"
{"host_ip":null,"published":"6379","target":6379}
{"host_ip":"127.0.0.1","published":"6379","target":6379}
```

Starting it, with `COMPOSE_FILE` so the files do not have to be repeated:

```console runnable
$ docker compose -f compose.yaml -f compose.production.yaml up -d --wait
 Network prodstack_default Creating
 Volume prodstack_cache-data Creating
 Volume prodstack_cache-data Creating
 Network prodstack_default Creating
 Volume prodstack_cache-data Created
 Volume prodstack_cache-data Created
 Network prodstack_default Created
 Network prodstack_default Created
 Container prodstack-cache-1 Creating
 Container prodstack-cache-1 Created
 Container prodstack-cache-1 Starting
 Container prodstack-cache-1 Started
 Container prodstack-cache-1 Waiting
 Container prodstack-cache-1 Healthy
$ export COMPOSE_FILE=compose.yaml:compose.production.yaml; docker compose ps --format '{{.Name}} | {{.Status}} | {{.Ports}}'
prodstack-cache-1 | Up 1 second (healthy) | 127.0.0.1:6379->6379/tcp
$ docker inspect prodstack-cache-1 | jq -c '.[0] | {Restart: .HostConfig.RestartPolicy.Name, Memory: .HostConfig.Memory, MemorySwap: .HostConfig.MemorySwap, NanoCpus: .HostConfig.NanoCpus, PidsLimit: .HostConfig.PidsLimit, ReadonlyRootfs: .HostConfig.ReadonlyRootfs, User: .Config.User, CapDrop: .HostConfig.CapDrop, SecurityOpt: .HostConfig.SecurityOpt, Init: .HostConfig.Init, StopTimeout: .Config.StopTimeout, Log: .HostConfig.LogConfig.Type}'
{"Restart":"unless-stopped","Memory":134217728,"MemorySwap":134217728,"NanoCpus":500000000,"PidsLimit":100,"ReadonlyRootfs":true,"User":"redis","CapDrop":["ALL"],"SecurityOpt":["no-new-privileges:true"],"Init":true,"StopTimeout":20,"Log":"local"}
```

`--wait` returned only when the healthcheck passed.

### Deploying changes

The docs' recipe for a new version of a service `web`:

```bash
docker compose build web
docker compose up --no-deps -d web
```

"The `--no-deps` flag prevents Compose from also recreating any services that `web` depends on" (from the docs). Compose recreates a container only when its configuration or image changed. Unchanged, then with the memory raised to 192m in `compose.production.yaml`:

```console runnable
$ export COMPOSE_FILE=compose.yaml:compose.production.yaml; docker compose up -d --no-deps cache
 Container prodstack-cache-1 Running
$ export COMPOSE_FILE=compose.yaml:compose.production.yaml; docker compose up -d --no-deps --wait cache && docker inspect -f '{{.HostConfig.Memory}}' prodstack-cache-1
 Container prodstack-cache-1 Recreate
 Container prodstack-cache-1 Recreated
 Container prodstack-cache-1 Starting
 Container prodstack-cache-1 Started
 Container prodstack-cache-1 Waiting
 Container prodstack-cache-1 Healthy
201326592
```

The named volume is kept across the recreate, since only the container is replaced; `docker compose down -v` at the end removed it.

## Daemon-wide defaults

Some defaults are better set once for the host, so they apply even to containers people start by hand. This node's current ones:

```console runnable
$ docker info --format '{{.LoggingDriver}} {{.LiveRestoreEnabled}} {{.CgroupDriver}} {{.CgroupVersion}}'
json-file false cgroupfs 2
```

`/etc/docker/daemon.json` (on Docker Desktop, **Settings > Docker Engine**) could set:

```json
{
  "log-driver": "local",
  "log-opts": { "max-size": "10m", "max-file": "3" },
  "live-restore": true
}
```

- The logging keys apply after restarting Docker, and only to new containers: "Existing containers don't use the new logging configuration automatically" (from the docs).
- `live-restore` keeps containers running while the daemon itself restarts, for example during an upgrade.

[[engine-administration]] edits `daemon.json`, reloads it, and tests live restore.

```quiz
id: unless-stopped
question: What is the difference between `--restart always` and `--restart unless-stopped`?
options:
  - None
  - text: After a daemon restart or reboot, unless-stopped leaves containers you stopped by hand stopped
    correct: true
  - unless-stopped does not restart after crashes
  - always ignores exit codes, unless-stopped does not
explain: Both restart after any exit, even exit code 0 (the `redis-cli shutdown` above). They differ only for containers you stopped deliberately.
```

```quiz
id: readonly-redis
question: The production Redis runs with `--read-only`. Why does it still work?
options:
  - Redis never writes anything
  - text: It writes only to /data, a named volume, and scratch files go to the /tmp tmpfs
    correct: true
  - read-only is ignored for redis
  - The healthcheck makes it writable
explain: Give every path an application writes its own mount.
```

```quiz
id: update-limits
question: "Which change to a running container needs a new container rather than `docker update`?"
options:
  - text: "Making the root filesystem read-only"
    correct: true
  - "Raising the memory limit"
  - "Lowering the PIDs limit"
  - "Changing the restart policy"
explain: "`docker update --read-only` is an unknown flag. Update covers resources and the restart policy only."
```

```quiz
id: cpu-max
question: "A container's `/sys/fs/cgroup/cpu.max` reads `50000 100000`. What limit is that?"
options:
  - text: "Half a CPU: 50 ms of CPU time per 100 ms period (`--cpus 0.5`)"
    correct: true
  - "50,000 processes"
  - "50% of the memory"
  - "CPU 0 and 1 only"
explain: "Without a limit it reads `max 100000`."
```

```quiz
id: override-ports
question: "`compose.yaml` publishes `6379:6379`. `compose.production.yaml` lists `127.0.0.1:6379:6379` under `ports`, without any tag. What is published?"
options:
  - text: "Both bindings: Compose merges the two lists"
    correct: true
  - "Only the 127.0.0.1 one"
  - "Only the first file's"
  - "Nothing, the files conflict"
explain: "Use `ports: !override` (or `!reset`) in the production file to replace the list."
```

```command
id: prod-update-cmd
question: Without recreating it, change the running container `api` to restart unless stopped and to a memory limit of 256 MB (swap included).
accept:
  - docker update --restart unless-stopped -m 256m --memory-swap 256m api
  - docker update --restart unless-stopped --memory 256m --memory-swap 256m api
  - docker container update --restart unless-stopped -m 256m --memory-swap 256m api
  - docker update -m 256m --memory-swap 256m --restart unless-stopped api
pattern: '^docker (container )?update (?=.*--restart[ =]unless-stopped )(?=.*(-m|--memory)[ =]256m )(?=.*--memory-swap[ =]256m )(--restart[ =]unless-stopped |(-m|--memory)[ =]256m |--memory-swap[ =]256m ){3}api$'
```

```mistakes Common mistakes
- **Production containers started by hand with half the flags.** Put them in a Compose file.
- **No log rotation**, discovered when the disk is full. Use `local`, or `json-file` with `max-size` and `max-file`.
- **No memory limit**, so one leak takes down every service on the host. And `-m` alone still allows as much swap again.
- **`--read-only` without a writable place** for the paths the application writes, so it crashes at startup. Find them, and give each a volume or tmpfs.
- **`--cap-drop ALL` with an entrypoint that must start as root** to change users or ownership. Run it with `--user` from the start, or add back only the capabilities it needs.
- **A production override that adds a port instead of replacing it**, leaving the development binding on every address. Use `!override`.
- **Expecting `docker update` to change anything but resources and the restart policy.**
- **`--restart always` on a container that fails at startup**, restarting forever without anyone noticing. Watch restart counts and health.
```

## Practice

```task
id: prod-redis
title: Redis, production style
goal: |
  Run `redis:alpine` in the background as `prod-redis` with the production settings from this lesson: restart unless stopped, 128 MB of memory, half a CPU, at most 100 processes, the `local` log driver rotating at 5m, a read-only root filesystem with the named volume `prod-redis-data` at `/data`, and a `redis-cli ping` healthcheck every 5 seconds.
checks:
  - name: The settings are all there, and it is healthy
    run: docker inspect -f '{{.HostConfig.RestartPolicy.Name}} {{.HostConfig.Memory}} {{.HostConfig.NanoCpus}} {{.HostConfig.PidsLimit}} {{.HostConfig.LogConfig.Type}} {{.HostConfig.ReadonlyRootfs}} {{.State.Health.Status}}' prod-redis
    expect: unless-stopped 134217728 500000000 100 local true healthy
    within: 30
  - name: Data goes to the volume
    run: docker exec prod-redis redis-cli set k v >/dev/null; docker exec prod-redis redis-cli save >/dev/null; docker run --rm -v prod-redis-data:/d alpine:3.22 ls /d | grep -c dump.rdb
    expect: "1"
solution: |
  docker run -d --name prod-redis --restart unless-stopped -m 128m --cpus 0.5 --pids-limit 100 --log-driver local --log-opt max-size=5m --read-only -v prod-redis-data:/data --health-cmd 'redis-cli ping | grep -q PONG' --health-interval 5s redis:alpine
  sleep 8
```

```exercise
id: prodstack
title: The production checklist in Compose
prompt: |
  Write a Compose file for the project `prodstack` with one service `cache` from `redis:alpine` that has: restart unless stopped, a 128m memory limit, 0.5 CPUs, at most 100 processes, a read-only root filesystem, Docker's init, a 20 second stop grace period, a named volume `cache-data` at `/data`, the `local` log driver with `max-size` 5m, and a `redis-cli ping` healthcheck every 5 seconds.

  The checker starts it with `docker compose up -d --wait` and inspects the container.
file: /home/learner/lab/m11/prodstack/compose.yaml
lang: yaml
starter: |
  name: prodstack
  services:
    cache:
      image: redis:alpine
before: cd /home/learner/lab/m11/prodstack 2>/dev/null && docker compose down -v >/dev/null 2>&1; true
checks:
  - name: It starts and becomes healthy
    run: cd /home/learner/lab/m11/prodstack && timeout 60 docker compose up -d --wait >/dev/null 2>&1 && docker inspect -f '{{.State.Health.Status}}' prodstack-cache-1
    expect: healthy
  - name: Restart, limits and filesystem
    run: docker inspect -f '{{.HostConfig.RestartPolicy.Name}} {{.HostConfig.Memory}} {{.HostConfig.NanoCpus}} {{.HostConfig.PidsLimit}} {{.HostConfig.ReadonlyRootfs}}' prodstack-cache-1
    expect: unless-stopped 134217728 500000000 100 true
  - name: Init, stop timeout, logging and volume
    run: docker inspect -f '{{.HostConfig.Init}} {{.Config.StopTimeout}} {{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "max-size"}} {{range .Mounts}}{{.Name}}{{end}}' prodstack-cache-1
    expect: true 20 local 5m prodstack_cache-data
solution: |
  name: prodstack
  services:
    cache:
      image: redis:alpine
      restart: unless-stopped
      mem_limit: 128m
      cpus: 0.5
      pids_limit: 100
      read_only: true
      init: true
      stop_grace_period: 20s
      volumes:
        - cache-data:/data
      logging:
        driver: local
        options:
          max-size: "5m"
      healthcheck:
        test: ["CMD", "redis-cli", "ping"]
        interval: 5s
  volumes:
    cache-data:
```
