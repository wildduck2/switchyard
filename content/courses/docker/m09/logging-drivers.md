---
id: logging-drivers
title: Logging drivers and rotation
summary: By default Docker writes every log line to a JSON file that is never rotated, and a chatty container can fill a disk. Learn what logging drivers are, how to switch to the rotating `local` driver per container, per Compose service and for the whole daemon, what `none` does, and how dual logging keeps `docker logs` working with remote drivers.
minutes: 13
objectives:
  - Name the default logging driver and explain its lack of rotation
  - Set a driver and its options with `--log-driver` and `--log-opt`, and in Compose
  - Configure a daemon-wide default in `daemon.json`, and know when it applies
  - Explain `none`, remote drivers and dual logging
sources:
  - title: Configure logging drivers
    url: https://docs.docker.com/engine/logging/configure/
  - title: Local file logging driver
    url: https://docs.docker.com/engine/logging/drivers/local/
  - title: JSON File logging driver
    url: https://docs.docker.com/engine/logging/drivers/json-file/
resources:
  - title: "Dual logging"
    url: https://docs.docker.com/engine/logging/dual-logging/
    kind: docs
    note: "Why docker logs still works with syslog, journald or fluentd, and how to turn the cache off."
  - title: "Syslog logging driver"
    url: https://docs.docker.com/engine/logging/drivers/syslog/
    kind: reference
    note: "Shipping container logs to a syslog server, with addresses, formats and tags."
  - title: "Journald logging driver"
    url: https://docs.docker.com/engine/logging/drivers/journald/
    kind: reference
    note: "On systemd hosts, send container logs to the journal and read them with journalctl."
  - title: "Compose file reference: logging"
    url: https://docs.docker.com/reference/compose-file/services/#logging
    kind: reference
    note: "Driver and options per service, as in this lesson's exercise."
---

## Where logs go

A **logging driver** receives everything a container writes to stdout and stderr and decides where it goes. Each container has one, chosen when it is created:

```console
$ docker info --format '{{.LoggingDriver}}'
json-file
$ docker inspect -f '{{json .HostConfig.LogConfig}}' chatty
{"Type":"json-file","Config":{}}
```

| Driver | Stores | `docker logs` | Rotation by default |
| --- | --- | --- | --- |
| `json-file` (default) | JSON lines in `/var/lib/docker/containers/<id>/` | yes | **no** |
| `local` | compressed files, optimized format | yes | yes, 5 files of 20 MB |
| `none` | nothing | no | not applicable |
| `syslog`, `journald`, `fluentd`, `awslogs`, `gelf`, ... | a remote or system log service | yes, through dual logging | the remote system's job |

The default `json-file` keeps **everything forever**. A container that logs a few hundred lines per second fills a disk in days. Docker keeps it as the default for compatibility, and its documentation recommends `local` instead.

```diagram log-flow
```

## Per container

```sh
docker run -d --name rotated \
  --log-driver local --log-opt max-size=1m --log-opt max-file=3 \
  busybox sh -c 'while true; do date; sleep 1; done'
```

```console
$ docker inspect -f '{{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "max-size"}} {{index .HostConfig.LogConfig.Config "max-file"}}' rotated
local 1m 3
```

`json-file` accepts the same `max-size` and `max-file` options, so rotation is also possible without changing drivers. The log configuration is fixed at creation: to change it, recreate the container.

In Compose:

```yaml
services:
  api:
    image: httpd:alpine
    logging:
      driver: local
      options:
        max-size: "5m"
        max-file: "2"
```

## For the whole daemon

Set a default in `/etc/docker/daemon.json` and restart Docker:

```json
{
  "log-driver": "local",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  }
}
```

Two details catch people: values in `log-opts` must be **strings** (`"3"`, not `3`), and the new default applies only to containers **created afterwards**. Existing containers keep the configuration they were created with.

```quiz
id: daemon-default
question: 'You set `"log-driver": "local"` in daemon.json and restart Docker. Which containers now use `local`?'
options:
  - Every container
  - text: Only containers created after the restart
    correct: true
  - Only running containers
  - Only containers started with --log-driver
explain: The driver is part of a container's configuration from its creation. Recreate old ones.
```

## none, and remote drivers

`--log-driver none` discards all output. It suits containers whose output is noise, or that must never have their output stored:

```console
$ docker logs silent
Error response from daemon: configured logging driver does not support reading
```

Remote drivers send logs to a central system. Because of **dual logging**, Docker also keeps a small local cache, so `docker logs` keeps working for them.

```quiz
id: json-rotation
question: What happens to the log of a container using the default `json-file` driver with no options?
options:
  - It is rotated at 100 MB
  - text: It grows without limit until the container is removed
    correct: true
  - It is deleted daily
  - It is sent to syslog
explain: Use `local`, or `max-size` and `max-file`.
```

```command
id: log-opt-cmd
question: Run `nginx:alpine` in the background as `web`, with the `json-file` driver rotating at 10 MB and keeping 3 files.
accept:
  - docker run -d --name web --log-driver json-file --log-opt max-size=10m --log-opt max-file=3 nginx:alpine
  - docker run -d --name web --log-opt max-size=10m --log-opt max-file=3 nginx:alpine
  - docker run -d --name web --log-driver json-file --log-opt max-file=3 --log-opt max-size=10m nginx:alpine
  - docker run -d --name web --log-opt max-file=3 --log-opt max-size=10m nginx:alpine
pattern: '^docker (container )?run -d --name web (--log-driver[ =]json-file )?(--log-opt[ =]max-size=10m --log-opt[ =]max-file=3|--log-opt[ =]max-file=3 --log-opt[ =]max-size=10m) nginx:alpine$'
```

```mistakes
- **Leaving `json-file` without rotation** on servers.
- **Numbers instead of strings** in daemon.json `log-opts`.
- **Expecting a daemon.json change to affect existing containers.**
- **`--log-driver none`** and then needing the logs to debug.
```

## Practice

```task
id: rotated
title: A container with rotating logs
goal: |
  Run `busybox` in the background as `rotated`, printing the date every second, with the `local` logging driver, a maximum file size of **1m** and **3** files.
checks:
  - name: rotated uses local with 1m and 3 files
    run: docker inspect -f '{{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "max-size"}} {{index .HostConfig.LogConfig.Config "max-file"}}' rotated
    expect: local 1m 3
  - name: docker logs still works
    run: sleep 1; docker logs -n 1 rotated | grep -c UTC
    expect: "1"
solution: |
  docker run -d --name rotated --log-driver local --log-opt max-size=1m --log-opt max-file=3 busybox sh -c 'while true; do date; sleep 1; done'
```

```task
id: silent
title: No logs at all
goal: |
  Run `busybox` in the background as `silent` with the `none` logging driver, running `sh -c 'echo hi; sleep 1d'`, and try `docker logs silent`.
checks:
  - name: docker logs cannot read it
    run: docker logs silent 2>&1 | grep -o 'does not support reading'
    expect: does not support reading
  - name: silent is running
    run: docker inspect -f '{{.State.Running}}' silent
    expect: "true"
solution: |
  docker run -d --name silent --log-driver none busybox sh -c 'echo hi; sleep 1d'
  docker logs silent
```

```exercise
id: compose-logging
title: Log rotation in Compose
prompt: |
  Write a Compose file for the project `logcfg` with two services:

  - `api`: `httpd:alpine` using the `local` driver with `max-size` 5m and `max-file` 2
  - `worker`: `busybox` running `sleep 1d`, with logging turned off entirely

  The checker starts the project and inspects the containers.
file: /root/lab/m09/logcfg/compose.yaml
lang: yaml
starter: |
  name: logcfg
  services:
before: cd /root/lab/m09/logcfg 2>/dev/null && docker compose down >/dev/null 2>&1; true
checks:
  - name: The project starts
    run: cd /root/lab/m09/logcfg && docker compose up -d >/dev/null 2>&1 && echo started
    expect: started
  - name: api rotates with local, 5m, 2 files
    run: docker inspect -f '{{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "max-size"}} {{index .HostConfig.LogConfig.Config "max-file"}}' logcfg-api-1
    expect: local 5m 2
  - name: worker logs nothing
    run: docker inspect -f '{{.HostConfig.LogConfig.Type}}' logcfg-worker-1
    expect: none
solution: |
  name: logcfg
  services:
    api:
      image: httpd:alpine
      logging:
        driver: local
        options:
          max-size: "5m"
          max-file: "2"
    worker:
      image: busybox
      command: ["sleep", "1d"]
      logging:
        driver: none
```
