---
id: daemon-logs-and-debug
title: Daemon logs and debugging
summary: "When the daemon itself misbehaves, refusing to start, failing pulls or hanging, the answer is in its own log, not in any container's. Learn where that log is on each platform, how to read it, how to turn on debug logging without a restart, and how to take a stack dump of a daemon that hangs."
minutes: 12
objectives:
  - Find the daemon's log on a systemd host, on Docker Desktop and in the sandbox
  - Turn debug logging on and off with a reload, and read the API requests it shows
  - Take a goroutine stack dump of a running daemon with SIGUSR1
sources:
  - title: Read the daemon logs
    url: https://docs.docker.com/engine/daemon/logs/
  - title: "dockerd: log-level and log-format"
    url: https://docs.docker.com/reference/cli/dockerd/
resources:
  - title: "journalctl(1)"
    url: https://man7.org/linux/man-pages/man1/journalctl.1.html
    kind: reference
    note: "Filtering the journal by unit, time and boot."
---

## Where the log is

The daemon writes its log to standard error, and whatever started it decides where that goes:

| Where dockerd runs | Its log |
| --- | --- |
| A systemd host | the journal: `journalctl -u docker.service` |
| Linux without systemd | the init system's log, often `/var/log/messages` or `/var/log/daemon.log` |
| Docker Desktop on macOS | `~/Library/Containers/com.docker.docker/Data/log/vm/init.log` |
| Docker Desktop on Windows | `%LOCALAPPDATA%\Docker\log\vm\init.log` |
| Your sandbox node | `/var/log/dockerd.log`, or `sandbox-dockerd logs [n]` |

The journal commands you will use most:

```sh
journalctl -u docker.service -f                 # follow, like tail -f
journalctl -u docker.service --since "10 min ago"
journalctl -u docker.service -b                 # since this boot
journalctl -u containerd.service                # containerd has its own unit
```

Every line has a time, a level and a message, then fields that say what it is about:

```console
$ sandbox-dockerd logs 1
time="2026-09-28T04:29:03.026316753Z" level=info msg="Reloaded configuration" config="{…}"
```

The levels are `debug`, `info`, `warn`, `error` and `fatal`. When something went wrong, start with `grep -E 'level=(error|fatal)'`.

```command
id: journal-follow
question: "On an Ubuntu server, follow the Docker daemon's log as new lines arrive."
accept:
  - journalctl -u docker.service -f
  - journalctl -u docker -f
  - journalctl -fu docker
  - journalctl -fu docker.service
  - sudo journalctl -u docker.service -f
  - sudo journalctl -u docker -f
pattern: '^(sudo )?journalctl (-u docker(\.service)? -f|-f -u docker(\.service)?|-fu docker(\.service)?|--unit[ =]docker(\.service)? (-f|--follow))$'
placeholder: journalctl …
```

## Debug logging

`log-level` sets how much the daemon writes, `info` by default, and needs a restart. **`debug`** is the one to reach for: `"debug": true` adds the debug level and is on the reload list, so you can turn it on while a problem is happening and off again afterwards, without stopping a container.

```console
$ jq '. + {"debug": true}' /etc/docker/daemon.json > /tmp/d.json && mv /tmp/d.json /etc/docker/daemon.json
$ sandbox-dockerd reload
$ docker ps > /dev/null
$ sandbox-dockerd logs 2
time="…" level=debug msg="handling HEAD request" method=HEAD module=api request-url=/_ping vars="map[]"
time="…" level=debug msg="handling GET request" method=GET module=api request-url=/v1.56/containers/json vars="map[version:1.56]"
```

With debug on, every API request is logged with its method and path: `docker ps` is a ping and then `GET /containers/json`. That tells you what a client, a CI job or a tool with the socket mounted is actually asking the daemon to do. It also logs a great deal, so set `"debug": false` and reload when you are done.

For log collectors, `"log-format": "json"` writes each line as a JSON object instead. It needs a restart:

```console
{"level":"debug","method":"GET","module":"api","msg":"handling GET request","request-url":"/v1.56/containers/json","time":"2026-09-28T04:29:07.620875672Z","vars":{"version":"1.56"}}
```

```quiz
id: debug-live
question: "Pulls fail on a production host now and then, and you want the daemon's debug output while it happens, without stopping any container. What do you do?"
options:
  - text: "Set `\"debug\": true` in daemon.json and reload the daemon"
    correct: true
  - text: "Set `\"log-level\": \"debug\"` and reload the daemon"
    why: "log-level is not applied by a reload; it waits for a restart."
  - text: "Run `docker --debug pull`"
    why: "That makes the client verbose. The daemon's side of the pull is in the daemon's log."
explain: "debug is on the reload list; remember to turn it off the same way."
```

## A daemon that hangs

Sometimes `docker` commands neither fail nor finish. Before restarting, which destroys the evidence, ask the daemon where it is stuck: **SIGUSR1** makes dockerd write the stack of every goroutine to a file and carry on running.

```console
$ kill -USR1 $(pidof dockerd)
$ sandbox-dockerd logs 1
time="…" level=info msg="goroutine stacks written to /var/run/docker/goroutine-stacks-2026-09-28T042904Z.log"
$ grep -c '^goroutine ' /var/run/docker/goroutine-stacks-2026-09-28T042904Z.log
55
```

Each goroutine's header says what it waits for and, once it has waited a while, for how long: a line such as `goroutine 812 [sync.Mutex.Lock, 14 minutes]:` next to the operation that hangs is where to look. Attach the file to a bug report; it is what Docker's maintainers ask for first. On a systemd host the command is `sudo kill -USR1 $(pidof dockerd)`.

```diagram daemon-debug-tools
Three tools for three symptoms: the log for errors, debug mode for what clients ask, a stack dump for a daemon that hangs.
```

## Practice

```task
id: watch-the-api
title: What does the client ask for?
goal: |
  Find out which API path the daemon receives for `docker volume ls`. Turn on the daemon's debug logging without restarting it, run the command, and write the request's path, such as `/v1.56/containers/json`, to `/root/lab/eng/api.txt`. Leave debug on.
hints:
  - "`\"debug\": true` in daemon.json, then `sandbox-dockerd reload`."
  - "`sandbox-dockerd logs 5` after running `docker volume ls`: look for `request-url=`."
setup: |
  sandbox-dockerd config-reset >/dev/null 2>&1
  sandbox-dockerd start >/dev/null
  mkdir -p /root/lab/eng
  rm -f /root/lab/eng/api.txt
  cat /var/run/docker.pid > /root/lab/eng/.dockerd.pid
checks:
  - name: The daemon logs at debug level, without having restarted
    run: docker info -f '{{.Debug}}' && [ "$(cat /var/run/docker.pid)" = "$(cat /root/lab/eng/.dockerd.pid)" ] && echo same process
    expect: |-
      true
      same process
  - name: api.txt has the path docker volume ls requests
    run: tr -d ' \n' < /root/lab/eng/api.txt
    match: '(GET)?/v1\.[0-9]+/volumes'
solution: |
  jq '. + {"debug": true}' /etc/docker/daemon.json > /tmp/d.json && mv /tmp/d.json /etc/docker/daemon.json
  sandbox-dockerd reload
  sleep 1
  docker volume ls >/dev/null
  grep -o 'request-url=/v1\.[0-9]*/volumes' /var/log/dockerd.log | tail -1 | cut -d= -f2 > /root/lab/eng/api.txt
```

```task
id: stack-dump
title: Evidence from a stuck daemon
goal: |
  Users report that the daemon hangs. Before anyone restarts it, take a stack dump of the running dockerd and copy the file it writes to `/root/lab/eng/stacks.log`. dockerd must keep running as the same process.
hints:
  - "`kill -USR1` to dockerd's PID, which is in `/var/run/docker.pid`."
  - "The log's last lines name the file it wrote."
setup: |
  sandbox-dockerd config-reset >/dev/null 2>&1
  sandbox-dockerd start >/dev/null
  mkdir -p /root/lab/eng
  rm -f /root/lab/eng/stacks.log /var/run/docker/goroutine-stacks-*.log
  cat /var/run/docker.pid > /root/lab/eng/.dockerd.pid
checks:
  - name: stacks.log is a dump the daemon wrote for this task
    run: for f in /var/run/docker/goroutine-stacks-*.log; do cmp -s "$f" /root/lab/eng/stacks.log && echo copied && break; done
    expect: copied
  - name: It holds the daemon's goroutines
    run: '[ "$(grep -c "^goroutine " /root/lab/eng/stacks.log)" -gt 10 ] && echo goroutines'
    expect: goroutines
  - name: dockerd was not restarted
    run: '[ "$(cat /var/run/docker.pid)" = "$(cat /root/lab/eng/.dockerd.pid)" ] && echo same process'
    expect: same process
solution: |
  kill -USR1 $(cat /var/run/docker.pid)
  sleep 1
  cp $(ls -t /var/run/docker/goroutine-stacks-*.log | head -1) /root/lab/eng/stacks.log
```

```mistakes Common mistakes
- **Looking in `docker logs` for the daemon's problems.** That shows a container's output; the daemon's own log is in the journal or its file.
- **Restarting a hung daemon first.** The restart destroys the state you need; take a stack dump with SIGUSR1 before.
- **`log-level` to debug in a hurry.** It needs a restart; `"debug": true` and a reload do not.
- **Leaving debug on.** It logs every API request; turn it off when you are done.
```
