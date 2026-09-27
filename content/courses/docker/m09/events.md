---
id: events
title: The events stream
summary: The Docker daemon announces everything it does, container created, started, died, image pulled, network connected, healthcheck failed, as a stream of events. Learn to watch it live, replay a time window, filter it down to one container or one kind of event, and format it for scripts. It is the fastest way to answer "what happened here, and when?".
minutes: 13
objectives:
  - Watch events live, and replay a time window with `--since` and `--until`
  - Filter events by type, action, container, image and label
  - Read the lifecycle of a container from its events, including `die` with its exit code
  - Spot healthcheck failures and OOM kills in the stream
sources:
  - title: docker system events
    url: https://docs.docker.com/reference/cli/docker/system/events/
resources:
  - title: "docker system events: filtering"
    url: https://docs.docker.com/reference/cli/docker/system/events/#filter
    kind: reference
    note: "Every filter key, and how filters with the same or different keys combine."
  - title: "docker system events: format"
    url: https://docs.docker.com/reference/cli/docker/system/events/#format
    kind: reference
    note: "Templates and JSON output for events."
  - title: "Docker Engine API"
    url: https://docs.docker.com/reference/api/engine/
    kind: reference
    note: "The events stream is also an API endpoint, which monitoring tools subscribe to."
---

## What the daemon announces

```console
$ docker events
2026-09-27T13:45:02.117365846Z container create 4f1b... (image=alpine:3.22, name=evt)
2026-09-27T13:45:02.121204948Z container attach 4f1b... (image=alpine:3.22, name=evt)
2026-09-27T13:45:02.180698622Z container start 4f1b... (image=alpine:3.22, name=evt)
2026-09-27T13:45:02.251012055Z container die 4f1b... (exitCode=0, image=alpine:3.22, name=evt)
```

Left alone, `docker events` streams forever. Every event has a **type** (`container`, `image`, `network`, `volume`, `daemon`, ...), an **action** and an **actor**, the object it concerns, with attributes such as its name and image.

Common container actions, in lifecycle order:

| Action | When |
| --- | --- |
| `create`, `start` | `docker run` does both; a foreground run also shows `attach` |
| `health_status: healthy` / `unhealthy` | a healthcheck changed state; each check run also shows as `exec_start` and `exec_die` |
| `oom` | the kernel killed a process for running out of memory |
| `kill` | a signal was sent, by `docker stop`, `docker kill` or a restart |
| `die` | the main process exited; `exitCode` says how |
| `stop` | `docker stop` finished |
| `destroy` | the container was removed |

## Replaying the past

`--since` and `--until` turn the stream into a report: Docker replays events from its recent history and exits.

```sh
docker events --since 30m --until "$(( $(date +%s) + 1 ))" --filter container=evt
```

`--until` with a time in the future-by-a-second makes sure the current second is included. Relative times such as `--since 10m` and absolute ones such as `--since 2026-09-27T13:00:00` both work.

```diagram container-lifecycle
```

## Filters and formats

```sh
docker events --filter type=container --filter event=die
docker events --filter container=web --filter event=health_status
docker events --filter image=nginx:alpine
docker events --filter label=com.docker.compose.project=shop
```

As with `docker ps`, the same key twice means OR, different keys AND.

`--format` takes a template over each event, and `--format json` prints JSON lines:

```sh
docker events --filter event=die --format '{{.Actor.Attributes.name}} exited with {{.Actor.Attributes.exitCode}}'
```

```quiz
id: die-code
question: Which event tells you the exit code of a container's main process?
options:
  - "`stop`"
  - "`kill`"
  - text: "`die`, in its `exitCode` attribute"
    correct: true
  - "`destroy`"
explain: stop and kill describe what was done to it. die describes how it ended.
```

```quiz
id: events-replay
question: What does `docker events --since 1h --until "$(( $(date +%s) + 1 ))"` do?
options:
  - Waits an hour for events
  - text: Prints the events of the last hour, then exits
    correct: true
  - Deletes old events
  - Streams events for one more hour
explain: With --until, events stops instead of streaming.
```

```command
id: events-cmd
question: Stream only the `die` events of containers, live.
accept:
  - docker events --filter type=container --filter event=die
  - docker events --filter event=die --filter type=container
  - docker events -f type=container -f event=die
  - docker system events --filter type=container --filter event=die
  - docker events --filter event=die
  - docker events -f event=die
pattern: '^docker (system )?events ((--filter|-f)[ =]type=container (--filter|-f)[ =]event=die|(--filter|-f)[ =]event=die( (--filter|-f)[ =]type=container)?)$'
```

```mistakes
- **Replaying without `--until`**, and waiting forever for the command to finish.
- **Reading `kill` as a crash.** docker stop sends signals too. Look at `die` and its exit code.
- **Polling `docker ps` in a loop** to notice changes. Subscribe to events.
- **Expecting events from long ago.** The daemon keeps a limited recent history.
```

## Practice

```task
id: evt
title: A container's short life
goal: |
  Run `alpine:3.22` in the foreground as `evt`, printing `bye`. Then look at its events.
checks:
  - name: The events show create, start and die for evt
    run: docker events --since 30m --until "$(( $(date +%s) + 1 ))" --filter container=evt --format '{{.Action}}' | sort -u | grep -E -x 'create|start|die' | paste -sd ' '
    expect: create die start
  - name: The die event carries exit code 0
    run: docker events --since 30m --until "$(( $(date +%s) + 1 ))" --filter container=evt --filter event=die --format '{{.Actor.Attributes.exitCode}}' | tail -1
    expect: "0"
solution: |
  docker run --name evt alpine:3.22 echo bye
  docker events --since 5m --until "$(( $(date +%s) + 1 ))" --filter container=evt
```

```task
id: sick
title: Catch a failing healthcheck
goal: |
  Run `alpine:3.22` in the background as `sick` (`sleep 1d`) with a healthcheck that always fails (`exit 1`), checking every **2 seconds** and turning unhealthy after **2** failures. Wait about 10 seconds, then find the event that reports it.
hints:
  - "`--health-cmd 'exit 1' --health-interval 2s --health-retries 2`"
checks:
  - name: A health_status unhealthy event exists for sick
    run: docker events --since 30m --until "$(( $(date +%s) + 1 ))" --filter container=sick --filter event=health_status --format '{{.Action}}' | sort -u
    expect: 'health_status: unhealthy'
  - name: sick is unhealthy now
    run: docker inspect -f '{{.State.Health.Status}}' sick
    expect: unhealthy
solution: |
  docker run -d --name sick --health-cmd 'exit 1' --health-interval 2s --health-retries 2 alpine:3.22 sleep 1d
  sleep 10
  docker events --since 5m --until "$(( $(date +%s) + 1 ))" --filter container=sick --filter event=health_status
```

```exercise
id: deaths
title: Who died recently, and how
prompt: |
  Write `deaths.sh MINUTES`, printing one line `NAME EXITCODE` for every container `die` event of the last `MINUTES` minutes, in the order they happened, and then exiting.

  The checker runs three short containers that exit with codes 0, 3 and 137.
file: /root/lab/m09/deaths.sh
lang: shell
starter: |
  #!/bin/sh
  # usage: deaths.sh MINUTES
lint:
  - name: Stops at the current time
    match: '--until'
before: |
  docker rm -f d-ok d-three d-killed >/dev/null 2>&1
  docker run --name d-ok alpine:3.22 true
  docker run --name d-three alpine:3.22 sh -c 'exit 3'
  docker run -d --name d-killed alpine:3.22 sleep 1d >/dev/null
  docker kill d-killed >/dev/null
  true
checks:
  - name: The three deaths, in order, with exit codes
    run: sh /root/lab/m09/deaths.sh 5 | grep -E '^d-(ok|three|killed) ' | tail -3
    expect: |-
      d-ok 0
      d-three 3
      d-killed 137
solution: |
  #!/bin/sh
  # usage: deaths.sh MINUTES
  docker events --since "${1}m" --until "$(( $(date +%s) + 1 ))" \
    --filter type=container --filter event=die \
    --format '{{.Actor.Attributes.name}} {{.Actor.Attributes.exitCode}}'
```
