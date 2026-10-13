---
id: healthchecks
title: Healthchecks
summary: "A running process is not necessarily a working service. A healthcheck is a command Docker runs inside the container on a timer, and its exit code becomes the container's health: starting, healthy or unhealthy. This lesson builds one, breaks it and watches each check, then goes through every option with measured timings: the first check after one interval, the start period whose failures do not count, the start interval, timeouts that kill the check, and the 4096-byte output limit. It covers the Dockerfile's shell and exec forms, `HEALTHCHECK NONE`, child images, the parse errors, the `docker run --health-*` flags and how they merge with the image's check, and what health changes: nothing inside Docker itself, which only reports it."
minutes: 35
objectives:
  - Write a `HEALTHCHECK` that tests what users depend on, in shell or exec form, and read the image's `Config.Healthcheck`
  - Predict when checks run and when the status changes from `--interval`, `--timeout`, `--start-period`, `--start-interval` and `--retries`
  - Read `State.Health`, its log of five checks, the `health_status` and `exec_*` events, and `docker ps` health filters
  - Override, merge or disable checks with the `docker run` flags, and know which errors the CLI, the daemon and the Dockerfile parser raise
  - Know what health does not do (restart anything) and what pause, stop and restart do to it
sources:
  - title: "Dockerfile reference: HEALTHCHECK"
    url: https://docs.docker.com/reference/dockerfile/#healthcheck
  - title: "Running containers: healthchecks"
    url: https://docs.docker.com/engine/containers/run/#healthchecks
  - title: "docker container run"
    url: https://docs.docker.com/reference/cli/docker/container/run/
  - title: "Build checks: MultipleInstructionsDisallowed"
    url: https://docs.docker.com/reference/build-checks/multiple-instructions-disallowed/
resources:
  - title: "moby/moby: daemon/health.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/health.go
    kind: reference
    note: "The health monitor in Engine 29.8.1: the defaults, the timer, how a result changes the status, the timeout message and the output limit. This lesson quotes it as \"the source\"."
  - title: "Compose: healthcheck and depends_on"
    url: https://docs.docker.com/compose/how-tos/startup-order/
    kind: docs
    note: "[[compose]]'s healthchecks and startup order lesson covers the Compose side: `healthcheck:` fields, `depends_on` conditions and `up --wait`."
  - title: "Kubernetes: liveness, readiness and startup probes"
    url: https://kubernetes.io/docs/concepts/configuration/liveness-readiness-startup-probes/
    kind: docs
    note: "How orchestrators take the same idea further, with separate checks for alive and ready."
---

## Running is not working

A web server stuck in a deadlock, a worker that lost its database connection, an API returning errors: the process runs, `docker ps` says `Up`, and nothing works. The `HEALTHCHECK` instruction "tells Docker how to test a container to check that it's still working. This can detect cases such as a web server stuck in an infinite loop and unable to handle new connections, even though the server process is still running" (from the reference).

It has two forms (from the reference):

- `HEALTHCHECK [OPTIONS] CMD command`: "check container health by running a command inside the container"
- `HEALTHCHECK NONE`: "disable any healthcheck inherited from the base image"

"When a container has a healthcheck specified, it has a health status in addition to its normal status. This status is initially `starting`. Whenever a health check passes, it becomes `healthy` (whatever state it was previously in). After a certain number of consecutive failures, it becomes `unhealthy`" (from the reference).

```diagram health-states
A container with a healthcheck starts as starting. The first passing check makes it healthy; retries consecutive failures make it unhealthy, and one pass makes it healthy again. Failures inside the start period do not count.
```

## A first healthcheck

An nginx image that checks its own front page:

```console runnable
$ cat Dockerfile
FROM nginx:alpine
HEALTHCHECK --interval=5s --timeout=3s --retries=3 \
  CMD wget -qO- http://127.0.0.1/ >/dev/null || exit 1
$ docker build -q -t healthy-web:1.0 . > /dev/null && docker image inspect -f '{{json .Config.Healthcheck}}' healthy-web:1.0
{"Test":["CMD-SHELL","wget -qO- http://127.0.0.1/ >/dev/null || exit 1"],"Interval":5000000000,"Timeout":3000000000,"Retries":3}
$ docker history --no-trunc --format '{{.CreatedBy}}' healthy-web:1.0 | head -1
HEALTHCHECK {Test:[CMD-SHELL wget -qO- http://127.0.0.1/ >/dev/null || exit 1] Interval:5s Timeout:3s StartPeriod:0s StartInterval:0s Retries:3}
```

- **`wget -qO- http://127.0.0.1/`** fetches the page the users get; `-q` is quiet and `-O-` writes the body to standard output, which `>/dev/null` throws away. `wget` is part of BusyBox, which the Alpine image has; `curl` is not.
- **`|| exit 1`** turns any failure of `wget` into exit status 1. The reference defines three values: "0: success - the container is healthy and ready for use", "1: unhealthy - the container isn't working correctly" and "2: reserved - don't use this exit code".
- **`Config.Healthcheck`** is where the image keeps the check. `Test` starts with its type: `CMD-SHELL` for the shell form, which runs the string with a shell. Durations are stored in nanoseconds: `5000000000` is 5 s. `StartPeriod` and `StartInterval` are missing because they are 0, which means "use the default".
- **`docker history`** shows the instruction as BuildKit recorded it, with every field and the zero values spelled out.

Run it and watch `docker ps`:

```console runnable
$ docker run -d --name hc-web -p 8131:80 healthy-web:1.0 > /dev/null && docker ps --filter name=hc-web --format '{{.Names}}  {{.Status}}'
hc-web  Up Less than a second (health: starting)
$ docker inspect -f '{{json .State.Health}}' hc-web
{"Status":"starting","FailingStreak":0,"Log":[]}
$ for i in 1 2 3 4 5 6 7; do echo "$(date +%T)  $(docker ps --filter name=hc-web --format '{{.Status}}')"; sleep 1; done
08:41:49  Up Less than a second (health: starting)
08:41:50  Up 1 second (health: starting)
08:41:51  Up 2 seconds (health: starting)
08:41:52  Up 3 seconds (health: starting)
08:41:53  Up 4 seconds (health: starting)
08:41:54  Up 5 seconds (healthy)
08:41:56  Up 6 seconds (healthy)
$ docker inspect -f '{{json .State.Health}}' hc-web | jq .
{
  "Status": "healthy",
  "FailingStreak": 0,
  "Log": [
    {
      "Start": "2026-09-30T08:41:54.778512252Z",
      "End": "2026-09-30T08:41:54.819490294Z",
      "ExitCode": 0,
      "Output": ""
    }
  ]
}
$ docker inspect -f '{{.State.StartedAt}}' hc-web
2026-09-30T08:41:49.58736925Z
```

- `docker ps` adds the health to the status: `(health: starting)`, then `(healthy)`.
- **`State.Health`** has three fields. `Status` is `starting`, `healthy` or `unhealthy`. `FailingStreak` counts consecutive failures. `Log` holds the latest results.
- Each **`Log`** entry is one check: when it started and ended, its exit code, and what it printed. `Output` is empty because `wget`'s output went to `/dev/null`.
- The container started at `08:41:49.587` and the first check started at `08:41:54.778`, 5.2 s later. "The health check will first run **interval** seconds after the container is started, and then again **interval** seconds after each previous check completes" (from the reference). Until that first check, the container is `starting`, however well it works.

## When it turns unhealthy

Delete the page. nginx answers `403 Forbidden` for a folder without an index, so `wget` fails. Poll the status every second:

```console runnable
$ docker exec hc-web rm /usr/share/nginx/html/index.html
$ for i in $(seq 1 16); do echo "$(date +%T)  $(docker inspect -f '{{.State.Health.Status}} {{.State.Health.FailingStreak}}' hc-web)"; sleep 1; done
08:41:57  healthy 0
08:41:58  healthy 0
08:41:59  healthy 0
08:42:00  healthy 1
08:42:01  healthy 1
08:42:02  healthy 1
08:42:03  healthy 1
08:42:04  healthy 1
08:42:05  healthy 2
08:42:06  healthy 2
08:42:07  healthy 2
08:42:08  healthy 2
08:42:09  healthy 2
08:42:10  unhealthy 3
08:42:11  unhealthy 3
08:42:12  unhealthy 3
$ docker inspect -f '{{json .State.Health}}' hc-web | jq -c '.Log[] | {Start, ExitCode, Output}'
{"Start":"2026-09-30T08:41:54.778512252Z","ExitCode":0,"Output":""}
{"Start":"2026-09-30T08:41:59.821041588Z","ExitCode":1,"Output":"wget: server returned error: HTTP/1.1 403 Forbidden\n"}
{"Start":"2026-09-30T08:42:04.854631757Z","ExitCode":1,"Output":"wget: server returned error: HTTP/1.1 403 Forbidden\n"}
{"Start":"2026-09-30T08:42:09.887968384Z","ExitCode":1,"Output":"wget: server returned error: HTTP/1.1 403 Forbidden\n"}
$ docker ps --filter name=hc-web --format '{{.Names}}  {{.Status}}'
hc-web  Up 24 seconds (unhealthy)
$ docker ps --filter health=unhealthy --format '{{.Names}}'
hc-web
```

- Nothing changes until the next check: the page was gone at `08:41:57`, and the check at `08:41:59` was the first to notice.
- Each failure adds one to `FailingStreak`, and the status stays `healthy` meanwhile. "It takes **retries** consecutive failures of the health check for the container to be considered `unhealthy`" (from the reference): with `--retries=3`, the third failure, at `08:42:09`, switches it. That is up to `retries × interval` (15 s here) after the service broke, plus the wait for the next check.
- `Output` is where the reason is: `wget` wrote its error to standard error, and the check keeps both streams. "To help debug failing probes, any output text (UTF-8 encoded) that the command writes on stdout or stderr will be stored in the health status and can be queried with `docker inspect`" (from the reference).
- `docker ps --filter health=` takes `starting`, `healthy`, `unhealthy` or `none` (containers without a check).

Put the page back:

```console runnable
$ docker exec hc-web sh -c 'echo back > /usr/share/nginx/html/index.html'
$ sleep 6; docker inspect -f '{{.State.Health.Status}} {{.State.Health.FailingStreak}}' hc-web
healthy 0
```

One passing check is enough: the status becomes `healthy` and the streak goes back to 0, whatever it was.

## Every check is an exec

The daemon runs each check like a `docker exec`, and the events show it:

```console runnable
$ docker events --since 1790757709 --until $(date +%s) --filter container=hc-web --format '{{.Action}}' | sort | uniq -c | sort -rn
      7 exec_die
      5 exec_start: /bin/sh -c wget -qO- http://127.0.0.1/ >/dev/null || exit 1
      5 exec_create: /bin/sh -c wget -qO- http://127.0.0.1/ >/dev/null || exit 1
      2 health_status: healthy
      1 start
      1 health_status: unhealthy
      1 exec_start: sh -c echo back > /usr/share/nginx/html/index.html
      1 exec_start: rm /usr/share/nginx/html/index.html
      1 exec_create: sh -c echo back > /usr/share/nginx/html/index.html
      1 exec_create: rm /usr/share/nginx/html/index.html
      1 create
$ docker events --since 1790757709 --until $(date +%s) --filter container=hc-web --filter event=health_status --format '{{.Time}} {{.Action}}'
1790757714 health_status: healthy
1790757729 health_status: unhealthy
1790757734 health_status: healthy
$ docker events --since 1790757709 --until $(date +%s) --filter container=hc-web --format '{{.Action}} {{.Actor.Attributes.execID}} {{.Actor.Attributes.exitCode}}' | grep exec_ | head -3
exec_create: /bin/sh -c wget -qO- http://127.0.0.1/ >/dev/null || exit 1 5ff12ed2b93c66552fb1d656005458092078c45da82d414b03bcad7e2c8118f0 <no value>
exec_start: /bin/sh -c wget -qO- http://127.0.0.1/ >/dev/null || exit 1 5ff12ed2b93c66552fb1d656005458092078c45da82d414b03bcad7e2c8118f0 <no value>
exec_die 5ff12ed2b93c66552fb1d656005458092078c45da82d414b03bcad7e2c8118f0 0
```

- `1790757709` is the Unix time the capture started, taken before `docker run`.
- Five checks ran, each as `exec_create`, `exec_start` and `exec_die`; the other two execs are the `rm` and the `echo`. The shell form became `/bin/sh -c <your string>`.
- `exec_die` carries the `exitCode`; the `execID` ties the three events of one check together.
- **`health_status`** events come only when the status changes, not for each check: `healthy` at the first pass, `unhealthy` at the third failure, `healthy` again at the recovery. "When the health status of a container changes, a `health_status` event is generated with the new status" (from the reference). [[debugging]] covers `docker events`.

What the exec gets (from the source):

```go
execConfig.User = cntr.Config.User
execConfig.WorkingDir = cntr.Config.WorkingDir
```

and the container's environment. For `CMD-SHELL` the command is prefixed with `getShell(cntr)`: the container's `Config.Shell`, or `/bin/sh -c` (`cmd /S /C` for Windows images). Two images test that, one with `SHELL ["/bin/sh", "-xc"]` (which would print a `+ test -d /tmp` trace if it were used), one with a user, a folder and a variable:

```console runnable
$ cat shell.Dockerfile
FROM busybox
SHELL ["/bin/sh", "-xc"]
HEALTHCHECK --interval=2s CMD test -d /tmp
CMD ["sleep", "1d"]
$ docker build -q -f shell.Dockerfile -t hc-shell . > /dev/null && docker run -d --name hc-shell hc-shell > /dev/null && sleep 3 && docker inspect -f '{{json .Config.Healthcheck.Test}} {{json .State.Health.Log}}' hc-shell | cut -c1-400
["CMD-SHELL","test -d /tmp"] [{"Start":"2026-09-30T08:43:51.582292501Z","End":"2026-09-30T08:43:51.617477917Z","ExitCode":0,"Output":""}]
$ cat user.Dockerfile
FROM busybox
USER nobody
WORKDIR /tmp
ENV GREETING=hi
HEALTHCHECK --interval=2s CMD echo "$(id -un) in $PWD, GREETING=$GREETING"
CMD ["sleep", "1d"]
$ docker build -q -f user.Dockerfile -t hc-user . > /dev/null && docker run -d --name hc-user hc-user > /dev/null && sleep 3 && docker inspect -f '{{json .Config.Healthcheck.Test}} {{json .State.Health.Log}}' hc-user | cut -c1-400
["CMD-SHELL","echo \"$(id -un) in $PWD, GREETING=$GREETING\""] [{"Start":"2026-09-30T08:43:55.069657711Z","End":"2026-09-30T08:43:55.106400544Z","ExitCode":0,"Output":"nobody in /tmp, GREETING=hi\n"}]
$ docker image inspect -f '{{json .Config.Shell}}' hc-shell
["/bin/sh","-xc"]
$ docker inspect -f '{{json .Config.Shell}}' hc-shell
null
$ docker run -d --name hc-shell2 --user 1000 -e GREETING=bye -w / hc-user > /dev/null && sleep 3 && docker inspect -f '{{json (index .State.Health.Log 0).Output}}' hc-shell2
"id: unknown ID 1000\n1000 in /, GREETING=bye\n"
```

- **`SHELL` does not reach the check.** The image stores `["/bin/sh","-xc"]`, but the container's `Config.Shell` is `null`: the daemon copies the image's healthcheck, user, environment and working folder into a new container, and not its shell. So the check ran with `/bin/sh -c` and printed no trace. The reference lists what `SHELL` affects: "`RUN`, `CMD` and `ENTRYPOINT`". A check that needs bash says so: `CMD bash -c '…'`, or the exec form.
- **The check runs as the container runs.** `nobody`, in `/tmp`, with `GREETING=hi` from the image. With `--user 1000 -e GREETING=bye -w /` on `docker run`, the check changed too; `id -un` failed because user 1000 has no name in this image, and its error landed in `Output`. A check that needs root, or a file only root can read, fails in a container that runs as another user.

## The options

"The options that can appear before `CMD` are" (from the reference):

| Option | Default | Meaning |
| --- | --- | --- |
| `--interval=DURATION` | `30s` | time from the end of one check to the start of the next, and before the first |
| `--timeout=DURATION` | `30s` | a check running longer is killed and counts as a failure |
| `--start-period=DURATION` | `0s` | time after the start in which failures do not count |
| `--start-interval=DURATION` | `5s` | time between checks during the start period (Engine 25.0 and later) |
| `--retries=N` | `3` | consecutive failures that make the container `unhealthy` |

The same defaults are constants in the source (`defaultProbeInterval = 30 * time.Second`, `defaultProbeTimeout = 30 * time.Second`, `defaultStartPeriod = 0`, `defaultStartInterval = 5 * time.Second`, `defaultProbeRetries = 3`, `maxLogEntries = 5`). A value of 0 always means "the default": `timeoutWithDefault` replaces 0 with the constant, and `retries <= 0` becomes 3.

The start period, in the reference's words: "**start period** provides initialization time for containers that need time to bootstrap. Probe failure during that period will not be counted towards the maximum number of retries. However, if a health check succeeds during the start period, the container is considered started and all consecutive failures will be counted towards the maximum number of retries." And "During the **start period**, health checks run at **start interval** frequency instead."

Three containers show the timing. `tl.py` lists every check of a container from `docker events`, in seconds after `State.StartedAt`:

```console runnable
$ cat tl.py
# prints every health check of a container, in seconds after it started
import datetime, json, subprocess, sys, time

name = sys.argv[1]
started = subprocess.run(["docker", "inspect", "-f", "{{.State.StartedAt}}", name],
                         capture_output=True, text=True).stdout.strip()
base, frac = started.rstrip("Z").split(".")
t0 = datetime.datetime.strptime(base, "%Y-%m-%dT%H:%M:%S").replace(
    tzinfo=datetime.timezone.utc).timestamp() * 1e9 + int(frac.ljust(9, "0")[:9])
events = subprocess.run(["docker", "events", "--since", started, "--until", str(int(time.time())),
                         "--filter", "container=" + name, "--format", "{{json .}}"],
                        capture_output=True, text=True).stdout.splitlines()
for line in events:
    e = json.loads(line)
    at = (e["timeNano"] - t0) / 1e9
    if e["Action"] == "exec_die":
        print(f"{at:5.1f}s  check exited {e['Actor']['Attributes']['exitCode']}")
    elif e["Action"].startswith("health_status"):
        print(f"{at:5.1f}s  {e['Action']}")
$ docker run -d --name slow --health-cmd='test -f /tmp/ready' --health-interval=10s --health-start-period=20s --health-start-interval=1s busybox sh -c 'sleep 8; touch /tmp/ready; exec sleep 1d' > /dev/null
$ docker run -d --name never --health-cmd=false --health-interval=3s --health-retries=2 --health-start-period=5s --health-start-interval=1s busybox sleep 1d > /dev/null
$ docker run -d --name dflt --health-cmd=true busybox sleep 1d > /dev/null
```

`slow` is an application that takes 8 seconds to be ready, `never` one that never is, and `dflt` one with every default. (`--health-*` are the `docker run` names of the same options; they come later.)

```console runnable
$ python3 tl.py never
  1.2s  check exited 1
  2.2s  check exited 1
  3.3s  check exited 1
  4.5s  check exited 1
  5.0s  check exited 1
  8.1s  check exited 1
  8.1s  health_status: unhealthy
 11.1s  check exited 1
$ docker inspect -f '{{json .State.Health}}' never | jq -c '{Status, FailingStreak, ExitCodes: [.Log[].ExitCode]}'
{"Status":"unhealthy","FailingStreak":3,"ExitCodes":[1,1,1,1,1]}
```

- Inside the 5 s start period, checks run every second (`--health-start-interval=1s`), and their failures do not count.
- The check at 5.0 s came only half a second after the one at 4.5 s. The source caps the wait at the time left in the start period: "Cap the interval so we don't sleep past the end of the start period". The check started at 5.0 s, not before the end, so it counted: streak 1.
- From then on the interval is 3 s. The check at 8.1 s made the streak 2, which is `--health-retries=2`: `unhealthy`. The one at 11.1 s made it 3; checks go on while the container is unhealthy.
- `Log` holds five entries only (`maxLogEntries = 5`); older ones are dropped.

```console runnable
$ python3 tl.py slow
  1.3s  check exited 1
  2.3s  check exited 1
  3.7s  check exited 1
  4.8s  check exited 1
  5.9s  check exited 1
  6.9s  check exited 1
  7.9s  check exited 1
  9.0s  check exited 0
  9.0s  health_status: healthy
 19.0s  check exited 0
$ docker inspect -f '{{.State.Health.Status}} {{.State.Health.FailingStreak}}' slow
healthy 0
$ docker ps --filter health=starting --format '{{.Names}}  {{.Status}}'
dflt  Up 22 seconds (health: starting)
```

- Seven failures during the start period, none counted, status `starting` throughout.
- The first check after `/tmp/ready` appeared passed at 9.0 s, and the container became `healthy` at once: a long start period costs nothing when the check is frequent. With the default 5 s start interval, it would have waited until 10 s.
- After that pass the next check came at 19.0 s, 10 s later, although the start period runs until 20 s. The start interval applies only while the status is still `starting` (from the source, `if status == containertypes.Starting`).

```console runnable
$ python3 tl.py dflt
 30.1s  check exited 0
 30.1s  health_status: healthy
$ docker ps --filter name=dflt --format '{{.Names}}  {{.Status}}'
dflt  Up 31 seconds (healthy)
```

With every default, the first check waits a whole interval: the container is `starting` for 30 seconds, whatever it does. Anything that waits for `healthy` (Compose's `service_healthy`, `up --wait`) waits that long too. A short `--start-interval` with a `--start-period` fixes that without checking every few seconds forever.

## Exit codes, timeouts and output

Three more containers: one whose check prints something and then hangs, one whose exit code is read from a file (2 while the file is missing), and one whose check prints 5000 bytes:

```console runnable
$ docker run -d --name slowcheck --health-cmd='echo partial; sleep 5' --health-timeout=1s --health-interval=2s busybox sleep 1d > /dev/null
$ docker run -d --name codes --health-cmd='exit $(cat /tmp/code 2>/dev/null || echo 2)' --health-interval=1s --health-retries=5 busybox sleep 1d > /dev/null
$ docker run -d --name big --health-cmd='head -c 5000 /dev/zero | tr "\\0" a' --health-interval=1s busybox sleep 1d > /dev/null
$ docker inspect -f '{{json (index .State.Health.Log 0)}}' slowcheck | jq .
{
  "Start": "2026-09-30T08:45:34.674290632Z",
  "End": "2026-09-30T08:45:35.713401049Z",
  "ExitCode": -1,
  "Output": "Health check exceeded timeout (1s): partial\n"
}
$ docker inspect -f '{{json .State.Health}}' big | jq '.Log[0].Output | length, .[-10:]'
4099
"aaaaaaa..."
$ docker exec codes sh -c 'echo 7 > /tmp/code'; sleep 2; docker exec codes sh -c 'echo 0 > /tmp/code'; sleep 2; docker inspect -f '{{json .State.Health}}' codes | jq -c '{Status, FailingStreak, ExitCodes: [.Log[].ExitCode]}'
{"Status":"healthy","FailingStreak":0,"ExitCodes":[2,2,7,7,0]}
```

- **Timeout.** "If a single run of the check takes longer than **timeout** seconds then the check is considered to have failed. The process performing the check is abruptly stopped with a `SIGKILL`" (from the reference). The entry ends about 1 s after it started, its `ExitCode` is `-1` (there is no real exit code), and `Output` is the source's message `Health check exceeded timeout (%v): %s` with what the check printed before it was killed.
- **Output limit.** "only the first 4096 bytes are stored currently" (from the reference): the source keeps 4096 bytes and appends `...`, so the stored string is 4099 characters long.
- **Exit codes.** 2 and 7 were recorded as they were, and counted as failures: the source has one success value, `exitStatusHealthy = 0`, and treats everything else as "Failure (including invalid exit code)". 2 is "reserved" only in the sense that you should not rely on it meaning something. Five retries meant four failures left it `starting`, and the 0 made it `healthy`.

## Writing HEALTHCHECK

"The command after the `CMD` keyword can be either a shell command (e.g. `HEALTHCHECK CMD /bin/check-running`) or an exec array (as with other Dockerfile commands; see e.g. `ENTRYPOINT` for details)" (from the reference). The reference's own example checks every five minutes that the site answers within three seconds:

```dockerfile
HEALTHCHECK --interval=5m --timeout=3s \
  CMD curl -f http://localhost/ || exit 1
```

`curl -f` exits with 22 on an HTTP error, which `|| exit 1` turns into 1; the image must have `curl`. The variants, built from files in one folder:

```console runnable
$ cat exec.Dockerfile
FROM nginx:alpine
HEALTHCHECK --interval=5s CMD ["wget", "-qO-", "http://127.0.0.1/"]
$ docker build -q -f exec.Dockerfile -t hc-exec . > /dev/null && docker image inspect -f '{{json .Config.Healthcheck}}' hc-exec
{"Test":["CMD","wget","-qO-","http://127.0.0.1/"],"Interval":5000000000}
$ cat none.Dockerfile
FROM healthy-web:1.0
HEALTHCHECK NONE
$ docker build -q -f none.Dockerfile -t hc-none . > /dev/null && docker image inspect -f '{{json .Config.Healthcheck}}' hc-none
{"Test":["NONE"]}
$ cat child.Dockerfile
FROM healthy-web:1.0
HEALTHCHECK CMD wget -qO- http://127.0.0.1/ready.txt
$ docker build -q -f child.Dockerfile -t hc-child . > /dev/null && docker image inspect -f '{{json .Config.Healthcheck}}' hc-child
{"Test":["CMD-SHELL","wget -qO- http://127.0.0.1/ready.txt"]}
$ cat two.Dockerfile
FROM nginx:alpine
HEALTHCHECK --interval=5s CMD wget -qO- http://127.0.0.1/
HEALTHCHECK --interval=10s CMD wget -qO- http://127.0.0.1/index.html
$ docker build -q -f two.Dockerfile -t hc-two . > /dev/null && docker image inspect -f '{{json .Config.Healthcheck}}' hc-two
{"Test":["CMD-SHELL","wget -qO- http://127.0.0.1/index.html"],"Interval":10000000000}
$ cat zero.Dockerfile
FROM nginx:alpine
HEALTHCHECK --interval=0s --retries=0 CMD true
$ docker build -q -f zero.Dockerfile -t hc-zero . > /dev/null && docker image inspect -f '{{json .Config.Healthcheck}}' hc-zero
{"Test":["CMD-SHELL","true"]}
```

- **Exec form** gives the type `CMD` and the arguments as they are, with no shell: no `||`, no variables, no pipes, but also no need for `/bin/sh` in the image. That matters for distroless and `scratch` images, where the check has to be a program in the image.
- **`NONE`** stores `{"Test":["NONE"]}`: the child of `healthy-web:1.0` has no check.
- **A child's `HEALTHCHECK` replaces the parent's whole.** `hc-child` wrote only a command, and its config has only a `Test`: no 5 s interval, no 3 s timeout, no 3 retries from `healthy-web:1.0`. It runs with 30 s, 30 s and 3. BuildKit sets the new config from the instruction alone (from the source, `dispatchHealthcheck`).
- **The last instruction wins.** "There can only be one `HEALTHCHECK` instruction in a Dockerfile. If you list more than one then only the last `HEALTHCHECK` will take effect" (from the reference). `hc-two` has the second check, and `--check` flags the first:

```console runnable
$ docker build --check -f two.Dockerfile . 2>&1 | grep -v '^#'



Check complete, 1 warning has been found!

WARNING: MultipleInstructionsDisallowed - https://docs.docker.com/go/dockerfile/rule/multiple-instructions-disallowed/
Multiple HEALTHCHECK instructions should not be used in the same stage because only the last one will be used
two.Dockerfile:2
--------------------
   1 |     FROM nginx:alpine
   2 | >>> HEALTHCHECK --interval=5s CMD wget -qO- http://127.0.0.1/
   3 |     HEALTHCHECK --interval=10s CMD wget -qO- http://127.0.0.1/index.html
   4 |     
--------------------
```

- **Zero means default**, in the Dockerfile too: `--interval=0s --retries=0` left nothing in the config.

A container of the `NONE` image has no health at all:

```console runnable
$ docker run -d --name hc-none hc-none > /dev/null && docker ps --filter name=hc-none --format '{{.Names}}  {{.Status}}' && docker inspect -f '{{json .State.Health}}' hc-none
hc-none  Up Less than a second
null
```

What the Dockerfile parser refuses (BuildKit v0.32.2, from `parseHealthcheck` in the source), each file built with `docker build -q -f <file> . 2>&1 | grep -E '^ERROR|error' | head -2`:

```console runnable
$ cat small.Dockerfile
FROM nginx:alpine
HEALTHCHECK --interval=500us CMD true
$ docker build -q -f small.Dockerfile . 2>&1 | grep -E '^ERROR|error' | head -2
ERROR: failed to build: failed to solve: dockerfile parse error on line 2: Interval "interval" cannot be less than 1ms
$ cat neg.Dockerfile
FROM nginx:alpine
HEALTHCHECK --retries=-1 CMD true
$ docker build -q -f neg.Dockerfile . 2>&1 | grep -E '^ERROR|error' | head -2
ERROR: failed to build: failed to solve: dockerfile parse error on line 2: --retries cannot be negative (-1)
$ cat foo.Dockerfile
FROM nginx:alpine
HEALTHCHECK FOO true
$ docker build -q -f foo.Dockerfile . 2>&1 | grep -E '^ERROR|error' | head -2
ERROR: failed to build: failed to solve: dockerfile parse error on line 2: Unknown type "FOO" in HEALTHCHECK (try CMD)
$ cat empty.Dockerfile
FROM nginx:alpine
HEALTHCHECK CMD
$ docker build -q -f empty.Dockerfile . 2>&1 | grep -E '^ERROR|error' | head -2
ERROR: failed to build: failed to solve: dockerfile parse error on line 2: Missing command after HEALTHCHECK CMD
$ cat noneargs.Dockerfile
FROM nginx:alpine
HEALTHCHECK NONE true
$ docker build -q -f noneargs.Dockerfile . 2>&1 | grep -E '^ERROR|error' | head -2
ERROR: failed to build: failed to solve: dockerfile parse error on line 2: HEALTHCHECK NONE takes no arguments
$ cat unit.Dockerfile
FROM nginx:alpine
HEALTHCHECK --interval=5 CMD true
$ docker build -q -f unit.Dockerfile . 2>&1 | grep -E '^ERROR|error' | head -2
ERROR: failed to build: failed to solve: dockerfile parse error on line 2: time: missing unit in duration "5"
$ cat flag.Dockerfile
FROM nginx:alpine
HEALTHCHECK --every=5s CMD true
$ docker build -q -f flag.Dockerfile . 2>&1 | grep -E '^ERROR|error' | head -2
ERROR: failed to build: failed to solve: dockerfile parse error on line 2: unknown flag: --every
```

Durations are Go durations: a number with a unit (`ns`, `us`, `ms`, `s`, `m`, `h`), anything from 1 ms up, or 0. The message for a too-short value names the flag without its dashes, `"interval"`.

## Overriding at run time

"The following flags for the `docker run` command let you control the parameters for container healthchecks" (from the docs):

| Option | Description |
| --- | --- |
| `--health-cmd` | Command to run to check health |
| `--health-interval` | Time between running the check |
| `--health-retries` | Consecutive failures needed to report unhealthy |
| `--health-timeout` | Maximum time to allow one check to run |
| `--health-start-period` | Start period for the container to initialize before starting health-retries countdown |
| `--health-start-interval` | Time between running the check during the start period |
| `--no-healthcheck` | Disable any container-specified `HEALTHCHECK` |

`--health-cmd` is always the shell form: the CLI builds `["CMD-SHELL", <your string>]` (from the source). Only the API can create an exec-form check for a container.

The docs' example, run as written:

```console runnable
$ docker run --name=test -d --health-cmd='stat /etc/passwd || exit 1' --health-interval=2s busybox sleep 1d > /dev/null
$ sleep 2; docker inspect --format='{{.State.Health.Status}}' test
starting
$ docker exec test rm /etc/passwd
$ sleep 2; docker inspect --format='{{json .State.Health}}' test | jq -c '{Status, FailingStreak, ExitCodes: [.Log[].ExitCode]}'
{"Status":"healthy","FailingStreak":1,"ExitCodes":[0,1]}
$ sleep 4; docker inspect --format='{{json .State.Health}}' test | jq -c '{Status, FailingStreak, ExitCodes: [.Log[].ExitCode]}'
{"Status":"healthy","FailingStreak":2,"ExitCodes":[0,1,1]}
$ docker inspect --format='{{json .State.Health}}' test | jq '.Log[-1]'
{
  "Start": "2026-09-30T08:42:38.390108009Z",
  "End": "2026-09-30T08:42:38.414088759Z",
  "ExitCode": 1,
  "Output": "stat: can't stat '/etc/passwd': No such file or directory\n"
}
$ docker inspect --format='{{json .State.Health}}' test | jq -r '.Log[0].Output'
  File: /etc/passwd
  Size: 340       	Blocks: 8          IO Block: 4096   regular file
Device: 6eh/110d	Inode: 13264       Links: 1
Access: (0644/-rw-r--r--)  Uid: (    0/    root)   Gid: (    0/    root)
Access: 2026-05-13 02:21:49.000000000 +0000
Modify: 2026-05-13 02:21:49.000000000 +0000
Change: 2026-09-30 08:39:12.932554011 +0000

$ docker inspect --format='{{json .Config.Healthcheck}}' test
{"Test":["CMD-SHELL","stat /etc/passwd || exit 1"],"Interval":2000000000}
$ docker image inspect --format='{{json .Config.Healthcheck}}' busybox
null
$ docker ps --filter name=test --format '{{.Names}}  {{.Status}}'
test  Up 8 seconds (unhealthy)
```

The docs show `healthy` after the first `sleep 2`, and `unhealthy` with `FailingStreak: 3` after the second. Neither can happen: the first check comes one interval (2 s) after the start, so at 2 s the container is usually still `starting`; and three failures take three checks, 2 s apart, so 2 s after the `rm` there has been one failure and the status is still `healthy`. The container turned `unhealthy` about 6 s after the file went. The page's log also shows every check's full `stat` output, which is why checks should print little.

`busybox` has no healthcheck of its own (`null`), so the flags made the whole config. For an image that has one, the daemon merges the two field by field (from the source, `merge` in `daemon/commit.go`): a field left at 0 or empty takes the image's value.

```console runnable
$ docker create --name o1 --health-interval=2s healthy-web:1.0 > /dev/null && docker inspect -f '{{json .Config.Healthcheck}}' o1
{"Test":["CMD-SHELL","wget -qO- http://127.0.0.1/ >/dev/null || exit 1"],"Interval":2000000000,"Timeout":3000000000,"Retries":3}
$ docker create --name o2 --health-cmd='wget -qO- http://127.0.0.1/health' healthy-web:1.0 > /dev/null && docker inspect -f '{{json .Config.Healthcheck}}' o2
{"Test":["CMD-SHELL","wget -qO- http://127.0.0.1/health"],"Interval":5000000000,"Timeout":3000000000,"Retries":3}
$ docker create --name o4 --health-retries=0 --health-timeout=0s healthy-web:1.0 > /dev/null && docker inspect -f '{{json .Config.Healthcheck}}' o4
{"Test":["CMD-SHELL","wget -qO- http://127.0.0.1/ >/dev/null || exit 1"],"Interval":5000000000,"Timeout":3000000000,"Retries":3}
$ docker create --name o3 --no-healthcheck healthy-web:1.0 > /dev/null && docker inspect -f '{{json .Config.Healthcheck}}' o3
{"Test":["NONE"],"Interval":5000000000,"Timeout":3000000000,"Retries":3}
$ docker start o3 > /dev/null && docker ps --filter name=o3 --format '{{.Names}}  {{.Status}}' && docker inspect -f '{{json .State.Health}}' o3
o3  Up Less than a second
null
```

- `--health-interval=2s` alone kept the image's command, timeout and retries.
- `--health-cmd` alone kept the image's timing.
- `0` cannot turn a setting back to the default: `--health-retries=0 --health-timeout=0s` means "not set", and the image's 3 and 3 s stay.
- `--no-healthcheck` sets `Test` to `["NONE"]`; the merge still copies the timing, which no longer matters. The container has no health: no `(health: …)` in `docker ps`, `State.Health` is `null`.

The errors, and who raises them:

```console runnable
$ docker run -d --no-healthcheck --health-interval=2s healthy-web:1.0; echo "exit $?"
docker: --no-healthcheck conflicts with --health-* options

Run 'docker run --help' for more information
exit 125
$ docker run -d --health-interval=-1s healthy-web:1.0; echo "exit $?"
docker: --health-interval cannot be negative

Run 'docker run --help' for more information
exit 125
$ docker run -d --health-retries=-1 healthy-web:1.0; echo "exit $?"
docker: --health-retries cannot be negative

Run 'docker run --help' for more information
exit 125
$ docker run -d --health-interval=500us healthy-web:1.0; echo "exit $?"
docker: Error response from daemon: Interval in Healthcheck cannot be less than 1ms

Run 'docker run --help' for more information
exit 125
$ docker run -d --health-timeout=1ms --health-start-period=999us healthy-web:1.0; echo "exit $?"
docker: Error response from daemon: StartPeriod in Healthcheck cannot be less than 1ms

Run 'docker run --help' for more information
exit 125
$ docker run -d --health-interval=5 healthy-web:1.0; echo "exit $?"
invalid argument "5" for "--health-interval" flag: time: missing unit in duration "5"

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
exit 125
$ DOCKER_API_VERSION=1.43 docker run -d --health-start-interval=1s healthy-web:1.0; echo "exit $?"
"--health-start-interval" requires API version 1.44, but the Docker daemon API version is 1.43
exit 1
```

- The CLI checks the conflict with `--no-healthcheck` and negative values before sending anything.
- The daemon checks the minimum: each duration, when not 0, must be at least 1 ms (`Interval`, `Timeout`, `StartPeriod`, `StartInterval in Healthcheck cannot be less than 1ms`), so `1ms` passed and `999us` did not.
- A number without a unit is a flag parsing error.
- `--health-start-interval` needs API 1.44 (Engine 25.0), and `--health-start-period` API 1.29. The CLI refuses a flag the negotiated API does not have, here forced to 1.43 with `DOCKER_API_VERSION`.

## What health changes

Nothing, inside Docker. A container with a restart policy, a check that always fails and one retry:

```console runnable
$ docker run -d --name sick --restart always --health-cmd=false --health-interval=1s --health-retries=1 busybox sleep 1d > /dev/null
$ docker inspect -f '{{.State.Status}} {{.State.Health.Status}} restarts={{.RestartCount}}' sick
running unhealthy restarts=0
```

`running unhealthy`, and never restarted: restart policies look at the process exiting, not at health. Health is information for others:

- `docker ps` (`(unhealthy)`, `--filter health=`), `docker inspect`, and the `health_status` events, which your own automation can watch.
- Compose: `depends_on` with `condition: service_healthy`, `docker compose up --wait`, and `restart: true` ([[compose]]).
- Swarm: a service task whose container turns unhealthy is replaced, and a rolling update waits for health ([[swarm-fundamentals]]).
- Load balancers and orchestrators that stop sending traffic to it.

What the container's own lifecycle does to health:

```console runnable
$ docker restart sick > /dev/null && docker inspect -f '{{json .State.Health}}' sick | jq -c '{Status, FailingStreak, Checks: (.Log | length)}'
{"Status":"starting","FailingStreak":0,"Checks":5}
$ docker stop sick > /dev/null && docker inspect -f '{{.State.Status}} {{json .State.Health}}' sick | jq -Rc 'split(" ") | {state: .[0], health: (.[1:] | join(" ") | fromjson | {Status, FailingStreak})}'
{"state":"exited","health":{"Status":"unhealthy","FailingStreak":11}}
$ docker ps -a --filter name=sick --format '{{.Names}}  {{.Status}}'
sick  Exited (137) Less than a second ago
$ docker start sick > /dev/null && docker inspect -f '{{.State.Health.Status}}' sick
starting
```

- **A start or restart** resets the status to `starting` and the streak to 0, and keeps the old log entries (from the source, `initHealthMonitor`).
- **A stopped container is `unhealthy`**, and keeps its streak (11: the checks went on during the 10 seconds `docker stop` waited for `sleep`, which ignores `SIGTERM`, before killing it with exit code 137).

Pause does the same:

```console runnable
$ docker run -d --name pausable --health-cmd=true --health-interval=3s busybox sleep 1d > /dev/null && sleep 4 && docker inspect -f '{{.State.Health.Status}}' pausable
healthy
$ docker pause pausable > /dev/null && docker inspect -f '{{.State.Status}} {{.State.Health.Status}}' pausable
paused unhealthy
$ docker unpause pausable > /dev/null && docker inspect -f '{{.State.Status}} {{.State.Health.Status}}' pausable
running unhealthy
$ sleep 4; docker inspect -f '{{.State.Status}} {{.State.Health.Status}}' pausable
running healthy
```

When the monitor stops, for a pause or a stop, the source sets the status directly, with the comment "unhealthy when the monitor has stopped for compatibility reasons". It is not a change a check made, so no `health_status: unhealthy` event is sent. After `unpause`, the container stays `unhealthy` until its next check passes, up to one interval later.

```quiz
id: hc-first-check
question: "A container runs with `--health-interval=2s` and the default retries. Its service breaks 10 seconds after the start. When can it be `unhealthy` at the earliest?"
options:
  - text: "After three failed checks, 2 s apart: about 4 to 6 seconds after it broke"
    correct: true
  - "At the next check, within 2 seconds"
  - "Immediately, because the process is watched"
  - "Never, because the start period has passed"
explain: "Each failure only adds one to `FailingStreak`; with `retries` 3, the third consecutive failure sets `unhealthy`. The docs' own example shows `unhealthy` 2 seconds after breaking; the real run was still `healthy` with a streak of 1."
```

```quiz
id: hc-start-period
question: "`--health-start-period=20s --health-start-interval=1s --health-interval=10s`. The application is ready 8 seconds after the start. When is the container `healthy`?"
options:
  - text: "At the first check after it is ready, about 9 seconds, and the next check comes 10 seconds after that"
    correct: true
  - "At 20 seconds, when the start period ends"
  - "At 10 seconds, the first interval"
  - "At 8 seconds exactly, because Docker sees the process become ready"
explain: "During the start period checks run every start interval and failures do not count. The first pass makes it `healthy`, and from then on the normal interval applies, even inside the start period."
```

```quiz
id: hc-child
question: "The base image has `HEALTHCHECK --interval=5s --timeout=3s CMD check-a`. A child image adds `HEALTHCHECK CMD check-b`. What does the child's container use?"
options:
  - text: "`check-b` with the defaults: a 30 s interval and a 30 s timeout"
    correct: true
  - "`check-b` with the base image's 5 s interval and 3 s timeout"
  - "Both checks, one after the other"
  - "`check-a`, because the base image's check cannot be replaced"
explain: "A Dockerfile `HEALTHCHECK` replaces the whole config. Only `docker run`'s `--health-*` flags merge field by field with the image's check."
```

```quiz
id: hc-exit
question: A healthcheck command fails with exit code 7. How does Docker count it?
options:
  - text: "As a failure: 0 is the only success, and every other code, 2 and 7 included, is recorded and counted"
    correct: true
  - As healthy, because only 1 means unhealthy
  - As a restart request
  - It is ignored, because only 0 and 1 are valid
explain: "The reference defines 0, 1 and a reserved 2; the daemon compares with 0 only. End shell checks with `|| exit 1` so the meaning is clear."
```

```quiz
id: hc-shell
question: "An image has `SHELL [\"/bin/bash\", \"-c\"]` and `HEALTHCHECK CMD [[ -f /tmp/ok ]]`. What runs the check?"
options:
  - text: "`/bin/sh -c`: the image's SHELL is not copied to the container, so `[[` may not be understood"
    correct: true
  - "`/bin/bash -c`, like RUN"
  - "No shell; `CMD` is always exec form"
  - "The build fails, because HEALTHCHECK cannot follow SHELL"
explain: "SHELL affects RUN, CMD and ENTRYPOINT. The check's shell comes from the container's `Config.Shell`, which the daemon does not fill from the image, so it is `/bin/sh -c`. Write `CMD bash -c '…'` or the exec form."
```

```quiz
id: hc-restart
question: A container with `--restart always` becomes unhealthy. What does Docker do?
options:
  - Restarts it
  - text: Nothing; it reports the status, and restart policies only react to exits
    correct: true
  - Stops it
  - Removes it
explain: "The run above stayed `running unhealthy` with `RestartCount` 0. Compose, Swarm, a load balancer or your own automation must act on health."
```

```command
id: nohc-cmd
question: Run `healthy-web:1.0` in the background as `web` with its healthcheck disabled.
accept:
  - docker run -d --name web --no-healthcheck healthy-web:1.0
  - docker run -d --no-healthcheck --name web healthy-web:1.0
pattern: '^docker (container )?run -d (--name[ =]web --no-healthcheck|--no-healthcheck --name[ =]web) healthy-web:1\.0$'
```

```mistakes Common mistakes
- **Checking that the process exists.** Check that it does its job: the page answers, the API returns 200, the database accepts a query.
- **Checks that need tools the image lacks,** such as `curl` in Alpine images or any shell in distroless ones. Use `wget`, a small program of your own, or the exec form.
- **Expecting `SHELL` to change the check's shell.** Shell-form checks run with `/bin/sh -c`.
- **Checks that print a lot.** Five entries of up to 4 KB are kept in the container's state; print the reason, not the page.
- **No start period for slow starters, or none with a short start interval.** Without it they turn unhealthy while booting; with the defaults the first check comes only after 30 seconds.
- **Expecting `unhealthy` after the first failure.** It takes `retries` consecutive failures, one interval apart.
- **A timeout longer than the interval, or checks that hang.** A timed-out check is killed and counts as a failure with exit code -1.
- **Re-declaring only the command in a child image** and expecting the parent's timing. A Dockerfile `HEALTHCHECK` replaces the whole config.
- **Passing `0` to reset a flag to the default.** At run time, 0 means "take the image's value".
- **Expecting Docker to restart unhealthy containers.** Something else has to act on health.
- **Treating `unhealthy` after `docker pause` or `docker stop` as a failed check.** The status is set when the monitor stops, without an event.
```

## Practice

```task
id: hc-web
title: A web server that reports its health
goal: |
  In `~/lab/m11/hc`, write a Dockerfile `FROM nginx:alpine` with the healthcheck from this lesson (every 5 seconds, 3 second timeout, 3 retries, fetching `http://127.0.0.1/` with `wget`). Build it as `healthy-web:1.0` and run it in the background as `hc-web` on port **8131**. Wait until it is healthy.
checks:
  - name: The image has a shell-form healthcheck every 5 seconds
    run: docker image inspect -f '{{index .Config.Healthcheck.Test 0}} {{.Config.Healthcheck.Interval}}' healthy-web:1.0
    expect: CMD-SHELL 5s
  - name: hc-web is healthy
    run: docker inspect -f '{{.State.Health.Status}}' hc-web
    expect: healthy
    within: 30
solution: |
  mkdir -p /home/learner/lab/m11/hc && cd /home/learner/lab/m11/hc
  printf 'FROM nginx:alpine\nHEALTHCHECK --interval=5s --timeout=3s --retries=3 CMD wget -qO- http://127.0.0.1/ >/dev/null || exit 1\n' > Dockerfile
  docker build -t healthy-web:1.0 .
  docker run -d --name hc-web -p 8131:80 healthy-web:1.0
  sleep 7
  cd /home/learner
```

```task
id: hc-break
title: Make it unhealthy
goal: |
  Delete `/usr/share/nginx/html/index.html` inside `hc-web`, and wait until the healthcheck reports it: three failed checks, 5 seconds apart. The button below recreates `hc-web` if needed.
setup: |
  mkdir -p /home/learner/lab/m11/hc && cd /home/learner/lab/m11/hc
  [ -f Dockerfile ] || printf 'FROM nginx:alpine\nHEALTHCHECK --interval=5s --timeout=3s --retries=3 CMD wget -qO- http://127.0.0.1/ >/dev/null || exit 1\n' > Dockerfile
  docker image inspect healthy-web:1.0 >/dev/null 2>&1 || docker build -q -t healthy-web:1.0 . >/dev/null
  docker inspect hc-web >/dev/null 2>&1 || docker run -d --name hc-web -p 8131:80 healthy-web:1.0 >/dev/null
  docker start hc-web >/dev/null; sleep 6
checks:
  - name: hc-web is unhealthy but still running
    run: docker inspect -f '{{.State.Health.Status}} {{.State.Status}}' hc-web
    expect: unhealthy running
  - name: The last check saw the 403
    run: docker inspect -f '{{json .State.Health}}' hc-web | jq -r '.Log[-1].Output'
    expect: "wget: server returned error: HTTP/1.1 403 Forbidden"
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
file: /home/learner/lab/m11/api/Dockerfile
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
    run: cd /home/learner/lab/m11/api && docker build -q -t api-health:check . >/dev/null && docker image inspect -f '{{.Config.Healthcheck.Interval}} {{.Config.Healthcheck.Timeout}} {{.Config.Healthcheck.Retries}} {{.Config.Healthcheck.StartPeriod}} {{.Config.Healthcheck.StartInterval}}' api-health:check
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
