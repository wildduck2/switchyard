---
id: live-restore-and-restarts
title: Restarting the daemon safely
summary: "Upgrades and many settings need dockerd to restart, and by default every container stops with it. Learn exactly what happens to containers when the daemon stops and starts again, which restart policies bring them back, and when live restore lets them run through the restart instead."
minutes: 13
objectives:
  - Describe how dockerd stops containers when it stops, and what `shutdown-timeout` and a container's stop timeout control
  - Predict which containers a daemon restart brings back from their restart policies
  - Choose between live restore and restart policies, knowing live restore's limits
sources:
  - title: Live restore
    url: https://docs.docker.com/engine/daemon/live-restore/
  - title: Start containers automatically
    url: https://docs.docker.com/engine/containers/start-containers-automatically/
  - title: "dockerd: shutdown-timeout"
    url: https://docs.docker.com/reference/cli/dockerd/
resources:
  - title: docker update
    url: https://docs.docker.com/reference/cli/docker/container/update/
    kind: reference
    note: "Change a container's restart policy without recreating it."
---

## What a stopping daemon does to containers

Without live restore, dockerd stops every running container before it exits, the way `docker stop` does: each gets its stop signal, and is killed if it has not exited within its **stop timeout**, 10 seconds unless it was created with `--stop-timeout` or Compose's `stop_grace_period`.

```console
$ docker run -d --name sleeper alpine sleep 1d
$ time sandbox-dockerd restart
real    0m 13s
$ docker inspect sleeper -f '{{.State.Status}} {{.State.ExitCode}}'
exited 137
```

`sleep` ignores SIGTERM, so it ran out its 10 seconds and was killed: 137 is 128 plus SIGKILL's 9. An nginx container, which exits on its signal, lets the same restart finish in about three seconds.

The daemon's **`shutdown-timeout`**, 15 seconds by default, is how long it waits for all containers together before it exits anyway. When a container's own stop timeout plus 5 seconds is longer, that wins, so a database given `--stop-timeout 120` gets its two minutes. `shutdown-timeout` is on the reload list.

```diagram daemon-restart-containers
Without live restore, the stopping daemon stops the containers and the starting daemon's restart policies decide which come back; with it, they keep running throughout.
```

## Who comes back

When the daemon starts again, the containers' restart policies decide. Measured on your node:

| Policy | Running when the daemon stopped | Stopped by hand before |
| --- | --- | --- |
| `no` | stays exited | stays exited |
| `always` | started again | **started again** |
| `unless-stopped` | started again | stays exited |
| `on-failure` | started again only if its exit code was not 0 | the same |

Two rows surprise people:

- **`always` brings back a container you stopped on purpose**, at the next daemon restart or reboot. That is the one difference between it and `unless-stopped`.
- **`on-failure` looks only at the last exit code.** nginx exits 0 on its stop signal, so an `on-failure` nginx stays down after a daemon restart, while a process the daemon had to kill exits 137 and comes back, even one you stopped by hand.

```console
$ docker ps -a --format '{{.Names}} {{.Status}}'
of-nginx Exited (0) 15 seconds ago
of-sleep Up 3 seconds
```

Services that must survive restarts want `unless-stopped` or `always`, not `on-failure`.

`docker update` changes the policy of an existing container without recreating it:

```sh
docker update --restart unless-stopped api
```

```quiz
id: after-reboot
question: "Before a planned reboot you stopped container `migrator` with `docker stop` so it would not run again. It has `--restart always`. What happens after the reboot?"
options:
  - text: "It starts again, because always restarts even a container stopped by hand when the daemon starts"
    correct: true
  - text: "It stays stopped, because it was stopped by hand"
    why: "That is unless-stopped. always ignores how the container was stopped once the daemon starts."
  - text: "It stays stopped, because a reboot resets restart counts"
    why: "Restart counts have nothing to do with it; the policy is what the daemon reads at start."
explain: "Use unless-stopped for services an operator may stop on purpose, or remove the container."
```

## Live restore, and where it stops

With `"live-restore": true`, the stopping daemon leaves containers alone and the starting one reconnects to them. [[under-the-hood]] showed why that works: each container's shim keeps it running while dockerd is away. It is the way to apply a restart-only setting or install a patch release without downtime. Its limits:

- **Patch releases only.** Live restore carries containers from 29.8.0 to 29.8.1, but not to 29.9.0 or 30.0.0; plan downtime for those upgrades.
- **The daemon has to come back soon.** It reads each container's output through a pipe with a 64 KiB buffer. If the daemon is down long enough for a chatty container to fill it, the container blocks on its next write.
- **Some settings must not change.** If the restart changes the default bridge's address or the storage driver, the daemon may fail to restore containers, and you must stop them by hand.
- **Standalone containers only.** Swarm services are managed by the swarm, not by live restore.
- **Published ports pause.** The processes that forward them belong to dockerd, so they answer again only when it is back.

Live restore must be on in the daemon that is **stopping**. Turn it on with a reload first, then restart; a restart right after editing the file uses the old daemon's setting and stops everything.

```quiz
id: live-restore-upgrade
question: "A host runs Docker Engine 29.8.0 with live restore on. Which of these can you do without stopping its containers?"
options:
  - text: "Upgrade to 29.8.2"
    correct: true
  - text: "Change the default `log-opts` and restart the daemon"
    correct: true
  - text: "Upgrade to 29.9.0"
    why: "Live restore is supported only across patch releases of the same YY.MM."
  - text: "Change the default bridge's `bip` and restart"
    why: "A changed bridge address can stop the daemon restoring containers."
explain: "Patch upgrades and most settings are fine; minor upgrades and network or storage changes are not."
```

## Practice

```task
id: survive-restarts
title: Who survives a daemon restart
goal: |
  Two containers run on the node. **api** must be running again by itself after the daemon restarts, and after it crashes. **report** was stopped on purpose and must stay stopped when the daemon restarts. Keep both containers; do not recreate them. Live restore stays off.
hints:
  - "`docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' api report` shows their policies."
  - "`docker update --restart …` changes a policy in place."
  - "always restarts even a container stopped by hand when the daemon starts; unless-stopped does not. on-failure skips an nginx that exited 0."
setup: |
  sandbox-dockerd config-reset >/dev/null 2>&1
  sandbox-dockerd start >/dev/null
  mkdir -p /root/lab/eng
  docker rm -f api report >/dev/null 2>&1
  docker run -d --name api nginx:alpine >/dev/null
  docker run -d --name report --restart always alpine sleep 1d >/dev/null
  docker stop -t 1 report >/dev/null
  docker inspect -f '{{.Id}}' api report > /root/lab/eng/.ids
checks:
  - name: api and report are the original containers
    run: docker inspect -f '{{.Id}}' api report | cmp -s - /root/lab/eng/.ids && echo same containers
    expect: same containers
  - name: api restarts after a crash
    run: docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' api
    match: 'always|unless-stopped'
  - name: After a daemon restart, api runs and report stays stopped
    run: |-
      sandbox-dockerd restart >/dev/null 2>&1
      for i in 1 2 3 4 5 6 7 8 9 10; do [ "$(docker inspect -f '{{.State.Running}}' api)" = true ] && break; sleep 1; done
      docker inspect -f '{{.Name}} {{.State.Running}}' api report
    expect: |-
      /api true
      /report false
solution: |
  docker update --restart unless-stopped api report
```

```mistakes Common mistakes
- **`always` for a service you sometimes stop by hand.** It comes back at the next daemon restart or reboot; use `unless-stopped`.
- **`on-failure` for a service.** A clean exit on the daemon's stop signal counts as success, so it stays down after a daemon restart.
- **Recreating a container to change its policy.** `docker update --restart` changes it in place.
- **A stop timeout longer than the daemon will wait.** Set `shutdown-timeout` and, on systemd, the unit's stop timeout high enough for your slowest container.
- **Live restore across a minor upgrade.** Only patch releases keep containers running.
- **Editing daemon.json and restarting straight away to turn live restore on.** The stopping daemon still has it off. Reload first.
```
