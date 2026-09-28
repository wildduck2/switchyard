---
id: healthchecks
title: Healthchecks
summary: A running process is not necessarily a working service. Healthchecks let the image itself say how to test that the application really answers, so Docker, Compose and orchestrators can tell. Learn the `HEALTHCHECK` instruction and its timing options, the health states, how to override checks at run time, and what health does and does not trigger.
minutes: 14
objectives:
  - Write a `HEALTHCHECK` that tests what users depend on
  - Tune `--interval`, `--timeout`, `--start-period`, `--start-interval` and `--retries`
  - Read health state and the log of recent checks
  - Override or disable checks at run time, and know that health alone restarts nothing
sources:
  - title: "Dockerfile reference: HEALTHCHECK"
    url: https://docs.docker.com/reference/dockerfile/#healthcheck
  - title: "Running containers: healthchecks"
    url: https://docs.docker.com/engine/containers/run/#healthchecks
resources:
  - title: "docker container run: --health-cmd"
    url: https://docs.docker.com/reference/cli/docker/container/run/#health-cmd
    kind: reference
    note: "Every --health-* flag, and --no-healthcheck."
  - title: "Compose: healthcheck and depends_on"
    url: https://docs.docker.com/compose/how-tos/startup-order/
    kind: docs
    note: "[[compose]]'s startup ordering, which is where health status pays off in Compose."
  - title: "Kubernetes: liveness, readiness and startup probes"
    url: https://kubernetes.io/docs/concepts/configuration/liveness-readiness-startup-probes/
    kind: docs
    note: "How orchestrators take the same idea further, with separate checks for alive and ready."
---

## Running is not working

A web server stuck in a deadlock, a worker that lost its database connection, an API returning errors: the process runs, `docker ps` says `Up`, and nothing works. A **healthcheck** is a command Docker runs inside the container at intervals; its exit code decides the health status.

```dockerfile
FROM nginx:alpine
HEALTHCHECK --interval=5s --timeout=3s --retries=3 \
  CMD wget -qO- http://127.0.0.1/ >/dev/null || exit 1
```

```console
$ docker run -d --name hc-web -p 8131:80 healthy-web:1.0
$ docker ps --format '{{.Names}} {{.Status}}'
hc-web Up 7 seconds (healthy)
```

- Exit code **0** means healthy, **1** unhealthy. Other codes are reserved, hence `|| exit 1`.
- Test what users need: the page answers, the API returns 200, the database accepts a query. "The process exists" tells you nothing new.
- Use tools the image has. `wget` is in BusyBox-based images; `curl` often is not.

## Timing

| Option | Default | Meaning |
| --- | --- | --- |
| `--interval` | 30s | time between checks |
| `--timeout` | 30s | a check taking longer fails, and is killed |
| `--start-period` | 0s | grace time: failures do not count yet |
| `--start-interval` | 5s | how often to check during the start period |
| `--retries` | 3 | consecutive failures before `unhealthy` |

```diagram health-states
```

A slow-starting database wants a long `--start-period` with a short `--start-interval`: it gets time to boot and is reported healthy as soon as it is ready. Only the **last** `HEALTHCHECK` in a Dockerfile counts, and `HEALTHCHECK NONE` removes one inherited from the base image.

```quiz
id: hc-exit
question: A healthcheck command fails with exit code 7. How does Docker count it?
options:
  - As healthy
  - text: As a failure, though only 0 and 1 are meant to be used; end checks with `|| exit 1`
    correct: true
  - As a restart request
  - It stops the container
explain: Exit code 2 is reserved and other codes are not defined, so normalize to 1.
```

## Reading and overriding health

```console
$ docker inspect -f '{{.State.Health.Status}} {{.State.Health.FailingStreak}}' hc-web
unhealthy 3
$ docker inspect -f '{{json (index .State.Health.Log 0)}}' hc-web
{"Start":"...","End":"...","ExitCode":1,"Output":"wget: server returned error: HTTP/1.1 403 Forbidden\n"}
```

`.State.Health.Log` keeps the last results with their output, the first place to look when a check fails. At run time:

- `--health-cmd`, `--health-interval` and the other `--health-*` flags replace the image's settings.
- `--no-healthcheck` disables the image's check.

## What health triggers

On its own, **nothing**: an unhealthy container keeps running, and restart policies only react to the process exiting. Health status is information for others:

- `docker ps`, `docker inspect` and the `health_status` events ([[debugging]])
- Compose `depends_on: condition: service_healthy` and `docker compose up --wait` ([[compose]])
- orchestrators and load balancers, which stop sending traffic to or replace unhealthy containers

```quiz
id: hc-restart
question: A container with `--restart always` becomes unhealthy. What does Docker do?
options:
  - Restarts it
  - text: Nothing; it reports the status, and restart policies only react to exits
    correct: true
  - Stops it
  - Removes it
explain: Something else, an orchestrator or your own automation, must act on health.
```

```command
id: nohc-cmd
question: Run `healthy-web:1.0` in the background as `web` with its healthcheck disabled.
accept:
  - docker run -d --name web --no-healthcheck healthy-web:1.0
  - docker run -d --no-healthcheck --name web healthy-web:1.0
pattern: '^docker (container )?run -d (--name[ =]web --no-healthcheck|--no-healthcheck --name[ =]web) healthy-web:1\.0$'
```

```mistakes
- **Checking that the process exists.** Check that it does its job.
- **Checks that need tools the image lacks**, such as curl in Alpine images.
- **No start period** for slow starters, so they are marked unhealthy during boot.
- **Expecting Docker to restart unhealthy containers.**
```

## Practice

```task
id: hc-web
title: A web server that reports its health
goal: |
  In `/root/lab/m11/hc`, write a Dockerfile `FROM nginx:alpine` with the healthcheck from this lesson (every 5 seconds, 3 second timeout, 3 retries, fetching `http://127.0.0.1/` with `wget`). Build it as `healthy-web:1.0` and run it in the background as `hc-web` on port **8131**. Wait until it is healthy.
checks:
  - name: The image has a shell-form healthcheck every 5 seconds
    run: docker image inspect -f '{{index .Config.Healthcheck.Test 0}} {{.Config.Healthcheck.Interval}}' healthy-web:1.0
    expect: CMD-SHELL 5s
  - name: hc-web is healthy
    run: docker inspect -f '{{.State.Health.Status}}' hc-web
    expect: healthy
    within: 30
solution: |
  mkdir -p /root/lab/m11/hc && cd /root/lab/m11/hc
  printf 'FROM nginx:alpine\nHEALTHCHECK --interval=5s --timeout=3s --retries=3 CMD wget -qO- http://127.0.0.1/ >/dev/null || exit 1\n' > Dockerfile
  docker build -t healthy-web:1.0 .
  docker run -d --name hc-web -p 8131:80 healthy-web:1.0
  sleep 7
  cd /root
```

```task
id: hc-break
title: Make it unhealthy
goal: |
  Delete `/usr/share/nginx/html/index.html` inside `hc-web`, and wait about 20 seconds until the healthcheck reports it. The button below recreates `hc-web` if needed.
setup: |
  mkdir -p /root/lab/m11/hc && cd /root/lab/m11/hc
  [ -f Dockerfile ] || printf 'FROM nginx:alpine\nHEALTHCHECK --interval=5s --timeout=3s --retries=3 CMD wget -qO- http://127.0.0.1/ >/dev/null || exit 1\n' > Dockerfile
  docker image inspect healthy-web:1.0 >/dev/null 2>&1 || docker build -q -t healthy-web:1.0 . >/dev/null
  docker inspect hc-web >/dev/null 2>&1 || docker run -d --name hc-web -p 8131:80 healthy-web:1.0 >/dev/null
  docker start hc-web >/dev/null; sleep 6
checks:
  - name: hc-web is unhealthy but still running
    run: docker inspect -f '{{.State.Health.Status}} {{.State.Status}}' hc-web
    expect: unhealthy running
solution: |
  docker exec hc-web rm /usr/share/nginx/html/index.html
  sleep 20
  docker inspect -f '{{.State.Health.Status}}' hc-web
```

```exercise
id: api-health
title: A healthcheck with a start period
prompt: |
  This image serves files from `/srv` with Python. Add a healthcheck that fetches `http://127.0.0.1:8000/health` (a file the app serves), checking every **3 seconds**, with a **timeout of 2 seconds**, **2 retries**, and a **start period of 10 seconds** during which it checks every **1 second**.

  The checker builds it, waits for healthy, then deletes `/srv/health` and waits for unhealthy.
file: /root/lab/m11/api/Dockerfile
lang: dockerfile
starter: |
  FROM python:3.12-alpine
  WORKDIR /srv
  RUN echo ok > health
  CMD ["python", "-m", "http.server", "8000"]
lint:
  - name: Has a HEALTHCHECK
    match: '^HEALTHCHECK '
before: docker rm -f api-check >/dev/null 2>&1; true
checks:
  - name: The healthcheck timing is right
    run: cd /root/lab/m11/api && docker build -q -t api-health:check . >/dev/null && docker image inspect -f '{{.Config.Healthcheck.Interval}} {{.Config.Healthcheck.Timeout}} {{.Config.Healthcheck.Retries}} {{.Config.Healthcheck.StartPeriod}} {{.Config.Healthcheck.StartInterval}}' api-health:check
    expect: 3s 2s 2 10s 1s
  - name: It becomes healthy
    run: docker run -d --name api-check api-health:check >/dev/null; sleep 4; docker inspect -f '{{.State.Health.Status}}' api-check
    expect: healthy
  - name: Without /srv/health it becomes unhealthy
    run: docker exec api-check rm /srv/health; sleep 9; docker inspect -f '{{.State.Health.Status}}' api-check
    expect: unhealthy
solution: |
  FROM python:3.12-alpine
  WORKDIR /srv
  RUN echo ok > health
  HEALTHCHECK --interval=3s --timeout=2s --retries=2 --start-period=10s --start-interval=1s \
    CMD wget -qO- http://127.0.0.1:8000/health >/dev/null || exit 1
  CMD ["python", "-m", "http.server", "8000"]
```
