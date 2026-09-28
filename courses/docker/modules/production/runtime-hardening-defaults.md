---
id: runtime-hardening-defaults
title: Production runtime defaults
summary: Every module so far added one setting that belongs on a production container. This lesson puts them together into one checklist and one command, restart policy, resource limits, log rotation, read-only filesystem, health, init and shutdown timing, then moves it into Compose and into daemon-wide defaults so nobody has to remember it.
minutes: 14
objectives:
  - Assemble a production `docker run` with restart, limits, logging, filesystem and health settings
  - Express the same settings in a Compose file
  - Know which defaults belong in `daemon.json` instead
  - Review a running container against the checklist with `docker inspect`
sources:
  - title: Use Compose in production
    url: https://docs.docker.com/compose/how-tos/production/
  - title: Resource constraints
    url: https://docs.docker.com/engine/containers/resource_constraints/
  - title: Configure logging drivers
    url: https://docs.docker.com/engine/logging/configure/
resources:
  - title: "Start containers automatically"
    url: https://docs.docker.com/engine/containers/start-containers-automatically/
    kind: docs
    note: "Restart policies in detail, and why unless-stopped is the usual choice."
  - title: "Docker daemon configuration"
    url: https://docs.docker.com/engine/daemon/
    kind: docs
    note: "daemon.json: default log driver, address pools, live restore and more."
  - title: "dockerd reference: live-restore"
    url: https://docs.docker.com/engine/daemon/live-restore/
    kind: docs
    note: "Keep containers running while the Docker daemon restarts or upgrades."
  - title: "CIS Docker Benchmark"
    url: https://www.cisecurity.org/benchmark/docker
    kind: guide
    note: "The full production checklist, of which this lesson is the everyday core."
---

## The checklist

| Concern | Setting | From |
| --- | --- | --- |
| comes back after crashes and reboots | `--restart unless-stopped` | [[configuring-containers]] |
| cannot starve the host | `-m 128m`, `--cpus 0.5`, `--pids-limit 100` | [[configuring-containers]] |
| logs cannot fill the disk | `--log-driver local --log-opt max-size=5m` | [[debugging]] |
| image cannot be modified | `--read-only`, plus volumes and tmpfs for writable paths | [[storage]] and [[security]] |
| minimal privileges | non-root user, `--cap-drop ALL`, `no-new-privileges` | [[security]] |
| health is visible | a healthcheck | this module |
| stops cleanly | `--init` or signal handling, a fitting stop timeout | this module |
| data survives | a named volume | [[storage]] |
| only needed ports, on the right address | `-p 127.0.0.1:...` or nothing | [[networking]] |

## One command

```sh
docker run -d --name prod-redis \
  --restart unless-stopped \
  -m 128m --cpus 0.5 --pids-limit 100 \
  --log-driver local --log-opt max-size=5m \
  --read-only -v prod-redis-data:/data \
  --health-cmd 'redis-cli ping | grep -q PONG' --health-interval 5s \
  redis:alpine
```

```console
$ docker inspect -f '{{.HostConfig.RestartPolicy.Name}} {{.HostConfig.Memory}} {{.HostConfig.LogConfig.Type}} {{.HostConfig.ReadonlyRootfs}} {{.State.Health.Status}}' prod-redis
unless-stopped 134217728 local true healthy
```

A line like that is too long to type reliably, which is the best argument for Compose.

## The same in Compose

```yaml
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

Many teams keep these in a `compose.prod.yaml` layered over the development file ([[compose]]), so development stays convenient and production stays strict.

## Daemon-wide defaults

Some settings are better set once for the whole host in `/etc/docker/daemon.json`, so they apply even to containers people start by hand:

```json
{
  "log-driver": "local",
  "log-opts": { "max-size": "10m", "max-file": "3" },
  "live-restore": true
}
```

`live-restore` keeps containers running while the daemon itself restarts, for example during a Docker upgrade. Changes apply after restarting Docker, and log settings only to new containers.

```quiz
id: unless-stopped
question: What is the difference between `--restart always` and `--restart unless-stopped`?
options:
  - None
  - text: After a daemon restart or reboot, unless-stopped leaves containers you stopped by hand stopped
    correct: true
  - unless-stopped does not restart after crashes
  - always ignores exit codes, unless-stopped does not
explain: Both restart after crashes. They differ only for containers you stopped deliberately.
```

```quiz
id: readonly-redis
question: The production redis runs with `--read-only`. Why does it still work?
options:
  - Redis never writes anything
  - text: It writes only to /data, which is a named volume and stays writable
    correct: true
  - read-only is ignored for redis
  - The healthcheck makes it writable
explain: Give every path an app writes its own mount.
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

```mistakes
- **Production containers started by hand with half the flags.** Put them in a Compose file.
- **No log rotation**, discovered when the disk is full.
- **No memory limit**, so one leak takes down every service on the host.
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
file: /root/lab/m11/prodstack/compose.yaml
lang: yaml
starter: |
  name: prodstack
  services:
    cache:
      image: redis:alpine
before: cd /root/lab/m11/prodstack 2>/dev/null && docker compose down -v >/dev/null 2>&1; true
checks:
  - name: It starts and becomes healthy
    run: cd /root/lab/m11/prodstack && timeout 60 docker compose up -d --wait >/dev/null 2>&1 && docker inspect -f '{{.State.Health.Status}}' prodstack-cache-1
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
