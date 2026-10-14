---
id: healthchecks-and-startup-order
title: Healthchecks and startup order
summary: "A container that has started is not a service that is ready. This lesson runs Compose's `healthcheck` and `depends_on` with real output. Healthchecks: the states and the health log in `docker inspect`, every check as an exec, the five timing fields and their defaults, `CMD`, `CMD-SHELL`, the string form, `NONE` and `disable`, what Compose keeps from the image's `HEALTHCHECK`, exit codes, timeouts, the 4096-byte output limit, the `$` that makes a check always pass, and `start_period` with `start_interval`. Startup order: the short and long syntax, the real order of `up` (every container is created before any dependency is healthy, although the docs say otherwise), stop and `down` order, `up web`, `--no-deps` and `run`, the dependencies that `links`, `volumes_from` and `network_mode` add, each failure message, cycles, `required: false`, and `restart: true`, which follows `docker compose restart` but not a crash."
minutes: 40
objectives:
  - Write healthchecks with `test`, `interval`, `timeout`, `retries`, `start_period` and `start_interval`, and read their state and log from `docker compose ps` and `docker inspect`
  - "Choose between `CMD`, `CMD-SHELL`, a string, `NONE` and `disable: true`, and predict what Compose keeps from an image's `HEALTHCHECK`"
  - Order startup with `service_started`, `service_healthy` and `service_completed_successfully`, and read each failure message
  - "Use `required: false` and `restart: true`, and know which commands and events each one reacts to"
  - Predict the create, start, stop and remove order of a project, including the implicit dependencies of `links`, `volumes_from` and `network_mode`
sources:
  - title: Control startup and shutdown order in Compose
    url: https://docs.docker.com/compose/how-tos/startup-order/
  - title: "Compose file reference: healthcheck"
    url: https://docs.docker.com/reference/compose-file/services/#healthcheck
  - title: "Compose file reference: depends_on"
    url: https://docs.docker.com/reference/compose-file/services/#depends_on
  - title: "Dockerfile reference: HEALTHCHECK"
    url: https://docs.docker.com/reference/dockerfile/#healthcheck
resources:
  - title: "docker compose up: --wait"
    url: https://docs.docker.com/reference/cli/docker/compose/up/
    kind: reference
    note: "--wait and --wait-timeout for scripts that must not continue before the stack is ready."
  - title: "pg_isready"
    url: https://www.postgresql.org/docs/current/app-pg-isready.html
    kind: reference
    note: "The PostgreSQL tool this lesson's healthcheck uses, with its exit codes."
  - title: "Awesome Compose samples with healthchecks"
    url: https://github.com/docker/awesome-compose/tree/master/nginx-flask-mysql
    kind: guide
    note: "A backend that waits for a healthy MySQL, in a real sample."
---

## Started is not ready

(from the docs) "On startup, Compose does not wait until a container is "ready", only until it's running." A database spends seconds initializing after its process starts, and an app that connects right away fails with "connection refused". Compose needs two things to do better:

- a **healthcheck**, a command Docker runs inside the container to decide whether it is ready;
- a **`depends_on` condition**, which tells Compose to wait for that answer before starting the next service.

## Healthchecks

### A first healthcheck

`~/lab/m08/hc` has one service that becomes ready after five seconds, when it creates `/tmp/ready`:

```console runnable
$ cat compose.yaml
name: hc
services:
  web:
    image: busybox:1.37
    command: ["sh", "-c", "sleep 5; touch /tmp/ready; exec sleep 1d"]
    stop_grace_period: 1s
    healthcheck:
      test: ["CMD", "test", "-f", "/tmp/ready"]
      interval: 2s
      timeout: 1s
      retries: 3
```

- `test` is the command. `test -f /tmp/ready` exits 0 when the file exists and 1 when it does not.
- `interval: 2s` runs it every two seconds. `timeout: 1s` fails a check that takes longer. `retries: 3` needs three failures in a row to call the container unhealthy.
- `stop_grace_period: 1s` only makes `down` fast: `sleep` as PID 1 ignores `SIGTERM`.

```console runnable
$ docker compose up -d 2>&1 | grep -v "^ *$"
 Network hc_default Creating 
 Network hc_default Creating 
 Network hc_default Created 
 Network hc_default Created 
 Container hc-web-1 Creating 
 Container hc-web-1 Created 
 Container hc-web-1 Starting 
 Container hc-web-1 Started 
$ docker compose ps --format "{{.Name}} {{.Status}}"
hc-web-1 Up 1 second (health: starting)
```

`(health: starting)` is the first state: no check has passed yet.

Three seconds later, the health record in `docker inspect`:

```console runnable
$ docker inspect --format "{{json .State.Health}}" hc-web-1 | jq .
{
  "Status": "starting",
  "FailingStreak": 2,
  "Log": [
    {
      "Start": "2026-09-30T06:19:40.123914052Z",
      "End": "2026-09-30T06:19:40.143696802Z",
      "ExitCode": 1,
      "Output": ""
    },
    {
      "Start": "2026-09-30T06:19:42.14618147Z",
      "End": "2026-09-30T06:19:42.180475553Z",
      "ExitCode": 1,
      "Output": ""
    }
  ]
}
```

- `Status` is `starting`, `healthy` or `unhealthy`.
- `FailingStreak` counts failures in a row: two, which is fewer than `retries: 3`, so the state is still `starting`.
- `Log` holds one entry per check: when it started and ended, its exit code, and what it printed. The two checks ran two seconds apart and took about 20 and 34 ms.

Four seconds later the file exists:

```console runnable
$ docker compose ps --format "{{.Name}} {{.Status}}"
hc-web-1 Up 8 seconds (healthy)
$ docker inspect --format "{{json .State.Health}}" hc-web-1 | jq -c "{Status, FailingStreak, Log: [.Log[] | [.ExitCode, .Output]]}"
{"Status":"healthy","FailingStreak":0,"Log":[[1,""],[1,""],[0,""],[0,""]]}
```

One passing check made it `healthy` and reset `FailingStreak` to 0.

What Compose sent to the Engine, and how `config` prints it:

```console runnable
$ docker inspect --format "{{json .Config.Healthcheck}}" hc-web-1
{"Test":["CMD","test","-f","/tmp/ready"],"Interval":2000000000,"Timeout":1000000000,"Retries":3}
$ docker compose config | grep -A8 healthcheck
    healthcheck:
      test:
        - CMD
        - test
        - -f
        - /tmp/ready
      timeout: 1s
      interval: 2s
      retries: 3
```

The Engine stores durations in nanoseconds: `2000000000` is 2 s. Fields that were not set (`StartPeriod`, `StartInterval`) are left out, and the Engine uses its defaults for them.

### Unhealthy, and back

```console runnable
$ docker compose exec web rm /tmp/ready
$ docker compose ps --format "{{.Name}} {{.Status}}"
hc-web-1 Up 15 seconds (unhealthy)
$ docker inspect --format "{{.State.Status}} {{.State.Health.Status}} {{.State.Health.FailingStreak}}" hc-web-1
running unhealthy 3
$ docker inspect --format "{{json .State.Health}}" hc-web-1 | jq -c ".Log | length"
5
$ docker compose exec web touch /tmp/ready
$ docker inspect --format "{{.State.Status}} {{.State.Health.Status}} {{.State.Health.FailingStreak}}" hc-web-1
running healthy 0
```

- Seven seconds after the file was removed, three checks had failed: `unhealthy`, streak 3.
- The container is still `running`. Docker only reports health. Nothing restarts or stops an unhealthy container; a restart policy reacts to the process exiting, not to health.
- `Log` keeps the last five checks only.
- After the file came back, a single passing check made it `healthy` again.

```diagram health-states
caption: "starting until a check passes (healthy) or `retries` checks fail in a row (unhealthy); one pass always returns to healthy."
```

### Every check is an exec

Each check is an `exec` into the container, and each one is an event:

```console runnable
$ docker events --since 1790749177 --until 1790749196 --filter container=hc-web-1 --filter event=health_status --format '{{.Action}}'
health_status: healthy
health_status: unhealthy
health_status: healthy
$ docker events --since 1790749177 --until 1790749196 --filter container=hc-web-1 --format '{{.Action}}' | cut -d: -f1 | sort | uniq -c
      1 create
     10 exec_create
     10 exec_die
     10 exec_start
      3 health_status
      1 start
$ docker events --since 1790749177 --until 1790749196 --filter container=hc-web-1 --format '{{.Action}} {{json .Actor.Attributes}}' | grep -m1 exec_start
exec_start: test -f /tmp/ready {"com.docker.compose.config-hash":"804d36550c52e33eb80920140591941b6550f6a0bae9705177b94f8bf7219511","com.docker.compose.container-number":"1","com.docker.compose.depends_on":"","com.docker.compose.image":"sha256:d82c2ab94640ded77cf76514ce6a84870761105058a4a9e51b05a8a79be97a6c","com.docker.compose.oneoff":"False","com.docker.compose.project":"hc","com.docker.compose.project.config_files":"/home/learner/lab/m08/hc/compose.yaml","com.docker.compose.project.working_dir":"/home/learner/lab/m08/hc","com.docker.compose.service":"web","com.docker.compose.version":"5.5.1","execID":"a3f9d6781c626c4b74462b853680295cf93833d0987de82b126b9a3abfc5a2eb","image":"busybox:1.37","name":"hc-web-1"}
```

- (from the Dockerfile reference) "When the health status of a container changes, a `health_status` event is generated with the new status." Three changes in the 19 seconds shown, not one per check.
- Ten checks ran, each as `exec_create`, `exec_start` and `exec_die`. A check every second on a busy host is real work; `interval` is a cost, not only a delay.
- The `exec_start` event names the command (`test -f /tmp/ready`) and carries the container's labels.

The state is also a column and a filter:

```console runnable
$ docker compose ps -a --format "{{.Name}} {{.Health}}"
hc-web-1 healthy
$ docker ps --filter health=healthy --format "{{.Names}}"
hc-web-1
```

### The fields and their defaults

(from the reference) "It works in the same way, and has the same default values, as the HEALTHCHECK Dockerfile instruction". The defaults come from the Dockerfile reference:

| Field | Default | Meaning |
| --- | --- | --- |
| `test` | none | the command; its exit code is the result |
| `interval` | `30s` | time between checks: the first runs one interval after the start, the next one interval after the previous check completes |
| `timeout` | `30s` | a check that runs longer is killed and counts as failed |
| `retries` | `3` | failures in a row that make the container `unhealthy` |
| `start_period` | `0s` | time after the start when failures do not count |
| `start_interval` | `5s` | time between checks during the start period |

Durations are strings with units, like everywhere in Compose:

```console runnable
$ docker compose config | grep -A6 healthcheck
    healthcheck:
      timeout: 1.5s
      interval: 1m30s
      start_period: 500ms
      start_interval: 2s
    image: lab/hcimg
    networks:
$ docker compose config; echo "exit $?"
validating /home/learner/lab/m08/forms/compose.yaml: services.a.healthcheck.interval must be a string
exit 1
```

The second file had `interval: 5`, a number. `5s` works; a bare number is refused by the schema.

The Engine has a lower limit that Compose does not check:

```console runnable
$ docker compose config | grep -A3 healthcheck
    healthcheck:
      interval: 500µs
    image: lab/hcimg
    networks:
$ docker compose up -d; echo "exit $?"
 Network forms_default Creating 
 Network forms_default Creating 
 Network forms_default Created 
 Network forms_default Created 
 Container forms-a-1 Creating 
 service:a:1 Error response from daemon: Interval in Healthcheck cannot be less than 1ms 
Error response from daemon: Interval in Healthcheck cannot be less than 1ms
exit 1
```

`500us` was accepted by `config` (and printed as `500µs`), then refused when the container was created.

`retries` must be a whole number, and `0` does not mean zero:

```console runnable
$ docker compose config; echo "exit $?"
decoding failed due to the following error(s):

'services[a].healthcheck.retries' cannot parse value as 'uint64': -1 overflows uint
exit 1
$ docker compose up -d 2>&1 | grep -c Started; sleep 3; docker inspect --format "{{json .Config.Healthcheck}}" forms-a-1
1
{"Test":["CMD-SHELL","true"],"Interval":1000000000,"Timeout":2000000000,"Retries":2}
```

- `retries: -1` fails to decode.
- The second service had `retries: 0` and `interval: 1s` on the image `lab/hcimg`, whose `HEALTHCHECK` has `--retries=2`. The container got `Retries: 2`: zero means "not set", so the image's value (or the default, 3) is used.

### `test`: four forms

(from the reference) "If it's a list, the first item must be either `NONE`, `CMD` or `CMD-SHELL`. If it's a string, it's equivalent to specifying `CMD-SHELL` followed by that string."

- `["CMD", "prog", "arg"]` runs `prog` directly, with no shell. `$VAR`, `|`, `&&` and `||` mean nothing here.
- `["CMD-SHELL", "command line"]` runs the line with the container's `/bin/sh -c`.
- `command line`, a plain string, is the same as `CMD-SHELL`.
- `["NONE"]` turns the check off.

Anything else is refused, by `config` and `up` alike:

```console runnable
$ docker compose config; echo "exit $?"
healthcheck.test must start either by "CMD", "CMD-SHELL" or "NONE"
exit 1
```

That file had `test: ["FOO", "true"]`.

### What Compose keeps from the image's `HEALTHCHECK`

(from the reference) "Your Compose file can override the values set in the Dockerfile." `lab/hcimg` has its own check:

```console runnable
$ cat Dockerfile compose.yaml
FROM busybox:1.37
HEALTHCHECK --interval=3s --timeout=2s --retries=2 CMD true
CMD ["sleep", "1d"]
name: forms
x-base: &base
  image: lab/hcimg
  stop_grace_period: 1s
services:
  inherit:
    <<: *base
  none_list:
    <<: *base
    healthcheck:
      test: ["NONE"]
  disable:
    <<: *base
    healthcheck:
      disable: true
  only_interval:
    <<: *base
    healthcheck:
      interval: 1s
  string:
    <<: *base
    healthcheck:
      test: exit 0
  cmd_shell:
    <<: *base
    healthcheck:
      test: ["CMD-SHELL", "exit 0"]
  cmd:
    <<: *base
    healthcheck:
      test: ["CMD", "true"]
$ docker image inspect --format "{{json .Config.Healthcheck}}" lab/hcimg
{"Test":["CMD-SHELL","true"],"Interval":3000000000,"Timeout":2000000000,"Retries":2}
$ docker compose config --format json | jq -c ".services | to_entries[] | [.key, .value.healthcheck]"
["cmd",{"test":["CMD","true"]}]
["cmd_shell",{"test":["CMD-SHELL","exit 0"]}]
["disable",{"disable":true}]
["inherit",null]
["none_list",{"test":["NONE"]}]
["only_interval",{"interval":"1s"}]
["string",{"test":["CMD-SHELL","exit 0"]}]
```

- The `Dockerfile`'s `CMD true` (shell form) is stored as `["CMD-SHELL","true"]`.
- `x-base` and `<<: *base` are a YAML anchor and merge key: every service gets the same image and grace period.
- `config` already turned the string `exit 0` into `["CMD-SHELL","exit 0"]`.

Five seconds after `up`, what each container got:

```console runnable
$ docker inspect --format '{{json .Config.Healthcheck}} {{if .State.Health}}{{.State.Health.Status}}{{else}}no health{{end}}' forms-inherit-1
{"Test":["CMD-SHELL","true"],"Interval":3000000000,"Timeout":2000000000,"Retries":2} healthy
$ docker inspect --format '{{json .Config.Healthcheck}} {{if .State.Health}}{{.State.Health.Status}}{{else}}no health{{end}}' forms-none_list-1
{"Test":["NONE"],"Interval":3000000000,"Timeout":2000000000,"Retries":2} no health
$ docker inspect --format '{{json .Config.Healthcheck}} {{if .State.Health}}{{.State.Health.Status}}{{else}}no health{{end}}' forms-disable-1
{"Test":["NONE"],"Interval":3000000000,"Timeout":2000000000,"Retries":2} no health
$ docker inspect --format '{{json .Config.Healthcheck}} {{if .State.Health}}{{.State.Health.Status}}{{else}}no health{{end}}' forms-only_interval-1
{"Test":["CMD-SHELL","true"],"Interval":1000000000,"Timeout":2000000000,"Retries":2} healthy
$ docker inspect --format '{{json .Config.Healthcheck}} {{if .State.Health}}{{.State.Health.Status}}{{else}}no health{{end}}' forms-string-1
{"Test":["CMD-SHELL","exit 0"],"Interval":3000000000,"Timeout":2000000000,"Retries":2} healthy
$ docker inspect --format '{{json .Config.Healthcheck}} {{if .State.Health}}{{.State.Health.Status}}{{else}}no health{{end}}' forms-cmd_shell-1
{"Test":["CMD-SHELL","exit 0"],"Interval":3000000000,"Timeout":2000000000,"Retries":2} healthy
$ docker inspect --format '{{json .Config.Healthcheck}} {{if .State.Health}}{{.State.Health.Status}}{{else}}no health{{end}}' forms-cmd-1
{"Test":["CMD","true"],"Interval":3000000000,"Timeout":2000000000,"Retries":2} healthy
$ docker compose ps --format "{{.Service}}: {{.Status}}"
cmd: Up 5 seconds (healthy)
cmd_shell: Up 5 seconds (healthy)
disable: Up 5 seconds
inherit: Up 5 seconds (healthy)
none_list: Up 5 seconds
only_interval: Up 5 seconds (healthy)
string: Up 5 seconds (healthy)
```

- The merge is **field by field**. `only_interval` set just `interval`, and kept the image's test, timeout and retries.
- A new `test` also keeps the image's timings (`cmd`, `string`, `cmd_shell`).
- `disable: true` is sent as `["NONE"]`, exactly like `test: ["NONE"]`. With `NONE` there is no `.State.Health` at all, and `ps` shows no health.

Two edge cases. `test: []` is dropped (`config` prints `healthcheck: {}`), so the image's check stays. `test` together with `disable: true` is accepted, and `disable` wins:

```console runnable
$ docker inspect --format '{{json .Config.Healthcheck}}' fail-both-1 fail-cmd_only-1
{"Test":["NONE"],"Interval":3000000000,"Timeout":2000000000,"Retries":2}
{"Test":["CMD"],"Interval":1000000000,"Timeout":2000000000,"Retries":2}
$ docker inspect --format '{{if .State.Health}}{{json .State.Health}}{{else}}no health{{end}}' fail-both-1 fail-cmd_only-1 | cut -c1-300
no health
{"Status":"unhealthy","FailingStreak":8,"Log":[{"Start":"2026-09-30T06:21:12.070875636Z","End":"2026-09-30T06:21:12.070921803Z","ExitCode":-1,"Output":"healthcheck for container 5ec03fc3383dd96fc4d678f6824ac96348c4d17507d2c69a167f09a081b332ee has no command"},{"Start":"2026-09-30T06:21:13.072191303Z
```

`both` had `test: ["CMD", "true"]` and `disable: true`. `cmd_only` had `test: ["CMD"]` with no program: Compose and the Engine accept it, and every check fails with `has no command`.

### Exit codes, timeouts and output

(from the Dockerfile reference) "0: success … 1: unhealthy … 2: reserved - don't use this exit code". Every check below runs every second with `retries: 2`, eight seconds after `up`:

```console runnable
$ docker inspect --format '{{json .State.Health}}' fail-missing-1 | jq -c '{Status, FailingStreak, last: .Log[-1] | {ExitCode, Output}}'
{"Status":"unhealthy","FailingStreak":8,"last":{"ExitCode":-1,"Output":"OCI runtime exec failed: exec failed: unable to start container process: exec: \"curl\": executable file not found in $PATH"}}
$ docker inspect --format '{{json .State.Health}}' fail-exit2-1 | jq -c '{Status, FailingStreak, last: .Log[-1] | {ExitCode, Output}}'
{"Status":"unhealthy","FailingStreak":8,"last":{"ExitCode":2,"Output":"reserved\n"}}
$ docker inspect --format '{{json .State.Health}}' fail-exit7-1 | jq -c '{Status, FailingStreak, last: .Log[-1] | {ExitCode, Output}}'
{"Status":"unhealthy","FailingStreak":8,"last":{"ExitCode":7,"Output":"seven\n"}}
$ docker inspect --format '{{json .State.Health}}' fail-slow-1 | jq -c '{Status, FailingStreak, last: .Log[-1] | {ExitCode, Output}}'
{"Status":"unhealthy","FailingStreak":4,"last":{"ExitCode":-1,"Output":"Health check exceeded timeout (1s): started\n"}}
$ docker inspect --format '{{json .State.Health}}' fail-slow-1 | jq -c '.Log[-1] | [.Start, .End]'
["2026-09-30T06:21:14.945675679Z","2026-09-30T06:21:15.977470721Z"]
```

- `missing` ran `["CMD", "curl", "-f", "http://localhost"]` in BusyBox, which has no `curl`. The exec itself failed: exit code `-1` and the runtime's message. A healthcheck needs a tool that is in the image.
- `exit2` and `exit7` are plain failures. Any code other than 0 fails; end shell checks with `|| exit 1` to stay within the documented codes.
- `slow` ran `echo started; sleep 5` with `timeout: 1s`. (from the Dockerfile reference) "The process performing the check is abruptly stopped with a `SIGKILL`": here after one second (the `Start` and `End` above). It is recorded as `-1`, and its output so far is kept after the message.
- `FailingStreak` keeps counting past `retries`: 8. `slow` ran fewer checks, 4, because each one waited for its timeout.

(from the Dockerfile reference) "only the first 4096 bytes are stored currently". A check that prints 5000 `x`:

```console runnable
$ docker inspect --format '{{json .State.Health}}' start-chatty-1 | jq -c '.Log[-1].Output | [length, .[0:5], .[-8:]]'
[4099,"xxxxx","xxxxx..."]
```

4096 bytes of output, and then the Engine adds `...`: 4099 characters.

### A `$` in a check

The check is part of the Compose file, so Compose interpolates it first. The two services here set `READY_FILE: /nonexistent` in `environment`, and check for it:

```console runnable
$ cat compose.yaml
name: start
services:
  dollar_one:
    image: busybox:1.37
    command: ["sleep", "1d"]
    stop_grace_period: 1s
    environment:
      READY_FILE: /nonexistent
    healthcheck:
      test: ["CMD-SHELL", "test -f $READY_FILE"]
      interval: 1s
  dollar_two:
    image: busybox:1.37
    command: ["sleep", "1d"]
    stop_grace_period: 1s
    environment:
      READY_FILE: /nonexistent
    healthcheck:
      test: ["CMD-SHELL", "test -f $$READY_FILE"]
      interval: 1s
  chatty:
    image: busybox:1.37
    command: ["sleep", "1d"]
    stop_grace_period: 1s
    healthcheck:
      test: ["CMD-SHELL", "head -c 5000 /dev/zero | tr '\\0' x"]
      interval: 1s
$ docker compose up -d 2>&1 | grep -v "^ *$" | grep -E "level|Started"
time="2026-09-30T06:21:55Z" level=warning msg="The \"READY_FILE\" variable is not set. Defaulting to a blank string."
 Container start-dollar_two-1 Started 
 Container start-dollar_one-1 Started 
 Container start-chatty-1 Started 
$ docker inspect --format '{{json .Config.Healthcheck.Test}} {{.State.Health.Status}}' start-dollar_one-1 start-dollar_two-1
["CMD-SHELL","test -f "] healthy
["CMD-SHELL","test -f $READY_FILE"] unhealthy
```

- In `dollar_one`, Compose replaced `$READY_FILE` with the node's value, which is unset: the check became `test -f `. With one argument, `test` only asks whether `-f` is a non-empty string, which it is. **The check always passes**, although the file does not exist. The only sign is the warning at `up`.
- In `dollar_two`, `$$` left `$READY_FILE` for the container's shell, which read `/nonexistent`: `unhealthy`, correctly.

With `CMD` there is no shell to read the variable at all. `cmd_no_shell` had `test: ["CMD", "test", "-f", "$$READY_FILE"]` and `READY_FILE: /etc/hostname`, a file that exists:

```console runnable
$ docker inspect --format '{{json .State.Health}}' fail-cmd_no_shell-1 | jq -c '{Status, FailingStreak, last: .Log[-1] | {ExitCode, Output}}'
{"Status":"unhealthy","FailingStreak":8,"last":{"ExitCode":1,"Output":""}}
```

`test` looked for a file literally named `$READY_FILE`. Use `CMD-SHELL` when a check needs variables, and `$$` in front of them.

```quiz
id: hc-dollar
question: "A service has `environment: { PORT: \"8080\" }` and `healthcheck: { test: [\"CMD-SHELL\", \"nc -z localhost $PORT\"] }`. `PORT` is not set in the shell that runs Compose. What happens?"
options:
  - text: "Compose warns, and the check runs `nc -z localhost ` with no port"
    correct: true
  - "The check uses the container's `PORT`, 8080"
  - "Compose refuses to start the service"
  - "The check is skipped"
explain: "The healthcheck is interpolated from Compose's environment before the container exists. `$$PORT` would leave `$PORT` for the container's shell. A mangled check can fail, or, like `test -f $FILE`, pass every time."
```

### `start_period` and `start_interval`

(from the Dockerfile reference) "Probe failure during that period will not be counted towards the maximum number of retries. However, if a health check succeeds during the start period, the container is considered started and all consecutive failures will be counted towards the maximum number of retries." Three services become ready after six seconds, with `retries: 1`:

```console runnable
$ cat compose.yaml
name: start
x-base: &base
  image: busybox:1.37
  command: ["sh", "-c", "sleep 6; touch /tmp/ready; exec sleep 1d"]
  stop_grace_period: 1s
services:
  plain:
    <<: *base
    healthcheck:
      test: ["CMD", "test", "-f", "/tmp/ready"]
      interval: 4s
      retries: 1
  grace:
    <<: *base
    healthcheck:
      test: ["CMD", "test", "-f", "/tmp/ready"]
      interval: 4s
      retries: 1
      start_period: 20s
  fast_grace:
    <<: *base
    healthcheck:
      test: ["CMD", "test", "-f", "/tmp/ready"]
      interval: 30s
      retries: 1
      start_period: 20s
      start_interval: 1s
```

All three started at 06:21:37. Nine seconds later, each state with the time and exit code of every check:

```console runnable
$ docker compose ps --format "{{.Service}}: {{.Status}}"
fast_grace: Up 9 seconds (healthy)
grace: Up 9 seconds (health: starting)
plain: Up 9 seconds (healthy)
$ docker inspect --format '{{json .State.Health}}' start-plain-1 | jq -r '.Status + " streak " + (.FailingStreak|tostring) + ": " + ([.Log[] | .Start[11:19] + "=" + (.ExitCode|tostring)] | join(" "))'
healthy streak 0: 06:21:41=1 06:21:46=0
$ docker inspect --format '{{json .State.Health}}' start-grace-1 | jq -r '.Status + " streak " + (.FailingStreak|tostring) + ": " + ([.Log[] | .Start[11:19] + "=" + (.ExitCode|tostring)] | join(" "))'
starting streak 0: 06:21:42=1
$ docker inspect --format '{{json .State.Health}}' start-fast_grace-1 | jq -r '.Status + " streak " + (.FailingStreak|tostring) + ": " + ([.Log[] | .Start[11:19] + "=" + (.ExitCode|tostring)] | join(" "))'
healthy streak 0: 06:21:39=1 06:21:40=1 06:21:42=1 06:21:43=1 06:21:44=0
```

- `plain`: the first check at :41 failed, and with `retries: 1` one failure is enough for `unhealthy`. The next, at :46, passed. Without a start period, a slow starter is reported unhealthy while it boots.
- `grace`: the failure at :42 was inside the start period, so it did not count: `starting`, streak 0. The next check was not due yet.
- `fast_grace`: during the start period it checked every second (`start_interval: 1s`), and was healthy at :44, seven seconds after the start. Its `interval` is 30 s, so without `start_interval` the first check would have waited 30 s.

After the first success, the start period is over for that container:

```console runnable
$ docker compose exec fast_grace rm /tmp/ready
$ docker inspect --format '{{.State.Health.Status}} {{.State.Health.FailingStreak}}' start-fast_grace-1
healthy 0
$ docker compose exec grace rm /tmp/ready
$ docker inspect --format '{{.State.Health.Status}} {{.State.Health.FailingStreak}}' start-grace-1
unhealthy 1
```

- `fast_grace` is back on its 30 s `interval`: two seconds after the file went, no check had run yet.
- `grace` had passed a check in the meantime. Its next failure counted at once, although it was still within its 20 s start period: `unhealthy 1`.

The combination for a slow starter: a long `start_period` (how long it may take), a short `start_interval` (how soon you notice it is ready), and a normal `interval` for later.

```quiz
id: hc-start-interval
question: "A database takes 40 seconds to boot. Its healthcheck has `interval: 60s`, `start_period: 90s` and `start_interval: 2s`. When is it reported healthy?"
options:
  - text: "About 40 seconds after the start, at the first check after it is ready"
    correct: true
  - "After 90 seconds, when the start period ends"
  - "After 60 seconds, at the first regular check"
  - "Never, because the checks during the start period fail"
explain: "During the start period the check runs every `start_interval`, and failures do not count. The first pass ends the start period for the container and makes it healthy."
```

## depends_on

### Short and long syntax

The short syntax is a list of names. It means (from the reference) "Compose guarantees dependency services have been started before starting a dependent service." The long syntax adds three fields per dependency:

- `condition`: `service_started` (the short syntax's meaning), `service_healthy` or `service_completed_successfully`.
- `restart`: `true` restarts this service when Compose restarts or updates the dependency.
- `required`: `false` turns a missing or failed dependency into a warning.

`~/lab/m08/order` uses all three conditions:

```console runnable
$ cat compose.yaml
name: order
services:
  db:
    image: busybox:1.37
    command: ["sh", "-c", "sleep 3; touch /tmp/ready; exec sleep 1d"]
    stop_grace_period: 1s
    healthcheck:
      test: ["CMD", "test", "-f", "/tmp/ready"]
      interval: 1s
      retries: 30
  cache:
    image: busybox:1.37
    command: ["sleep", "1d"]
    stop_grace_period: 1s
  migrate:
    image: busybox:1.37
    command: ["sh", "-c", "sleep 1; echo migrated"]
    depends_on:
      db:
        condition: service_healthy
  web:
    image: busybox:1.37
    command: ["sleep", "1d"]
    stop_grace_period: 1s
    depends_on:
      db:
        condition: service_healthy
      cache:
        condition: service_started
      migrate:
        condition: service_completed_successfully
```

`db` is ready after three seconds, `migrate` is a job that runs for a second and exits 0, and `web` needs all three.

### The order of a real `up`

```console runnable
$ docker compose up -d
 Network order_default Creating 
 Network order_default Creating 
 Network order_default Created 
 Network order_default Created 
 Container order-cache-1 Creating 
 Container order-db-1 Creating 
 Container order-cache-1 Created 
 Container order-db-1 Created 
 Container order-migrate-1 Creating 
 Container order-migrate-1 Created 
 Container order-web-1 Creating 
 Container order-web-1 Created 
 Container order-cache-1 Starting 
 Container order-db-1 Starting 
 Container order-cache-1 Started 
 Container order-db-1 Started 
 Container order-db-1 Waiting 
 Container order-db-1 Healthy 
 Container order-migrate-1 Starting 
 Container order-migrate-1 Started 
 Container order-migrate-1 Waiting 
 Container order-db-1 Waiting 
 Container order-db-1 Healthy 
 Container order-migrate-1 Exited 
 Container order-web-1 Starting 
 Container order-web-1 Started 
```

- **Create, then start.** All four containers are created first, in dependency order: `cache` and `db` (no dependencies, in parallel), then `migrate`, then `web`. Only then does anything start.
- `Waiting` then `Healthy` for `db` is `migrate` waiting for its condition. `migrate` started only after that.
- For `web`, Compose waited on each dependency: `migrate` until `Exited` (with code 0), and `db` again until `Healthy`. `cache` needed no wait.

The Engine's events show the same:

```console runnable
$ docker events --since 1790749355 --until 1790749361 --filter type=container --format '{{.Actor.Attributes.name}} {{.Action}}' | grep -v exec_
order-cache-1 create
order-db-1 create
order-migrate-1 create
order-web-1 create
order-cache-1 start
order-db-1 start
order-db-1 health_status: healthy
order-migrate-1 start
order-migrate-1 die
```

(`web`'s `start` fell just after the `--until` second; the `up` output above shows it.)

The reference says (from the reference) "Compose waits for healthchecks to pass on dependencies marked with `service_healthy`. In the following example, `db` is expected to be "healthy" before `web` is created." The events show `order-web-1 create` before `order-db-1 health_status: healthy`. Compose waits before **starting** a dependent, not before creating it. The last lines of the same reference section say it correctly: "Compose guarantees dependency services marked with `service_healthy` are "healthy" before starting a dependent service."

```diagram startup-order
caption: "Every container is created first. Then db starts, migrate starts when db is healthy, and app starts when db is healthy and migrate has exited with 0."
```

```console runnable
$ docker compose ps -a --format "{{.Service}} {{.Status}}"
cache Up 5 seconds
db Up 5 seconds (healthy)
migrate Exited (0) Less than a second ago
web Up Less than a second
$ docker compose logs migrate
migrate-1  | migrated
```

Compose records the dependencies on each container, as `service:condition:restart`:

```console runnable
$ docker inspect --format '{{index .Config.Labels "com.docker.compose.depends_on"}}' order-web-1 order-migrate-1 order-db-1
migrate:service_completed_successfully:false,db:service_healthy:false,cache:service_started:false
db:service_healthy:false

$ docker compose config --format json | jq -c ".services.web.depends_on"
{"cache":{"condition":"service_started","required":true},"db":{"condition":"service_healthy","required":true},"migrate":{"condition":"service_completed_successfully","required":true}}
```

- `db` has no dependencies, so its label is empty (the blank line).
- The order of the entries in the label is not fixed; do not parse it by position.
- `config` fills in `required: true`, the default.

### Stop and `down` order

(from the docs) "Compose also removes services in dependency order. `web` is removed before `db` and `redis`." Stopping works the same way, dependents first:

```console runnable
$ docker compose stop
 Container order-web-1 Stopping 
 Container order-web-1 Stopped 
 Container order-cache-1 Stopping 
 Container order-migrate-1 Stopping 
 Container order-migrate-1 Stopped 
 Container order-db-1 Stopping 
 Container order-db-1 Stopped 
 Container order-cache-1 Stopped 
$ docker compose down
 Container order-web-1 Stopping 
 Container order-web-1 Stopped 
 Container order-web-1 Removing 
 Container order-web-1 Removed 
 Container order-cache-1 Stopping 
 Container order-migrate-1 Stopping 
 Container order-cache-1 Stopped 
 Container order-cache-1 Removing 
 Container order-migrate-1 Stopped 
 Container order-migrate-1 Removing 
 Container order-cache-1 Removed 
 Container order-migrate-1 Removed 
 Container order-db-1 Stopping 
 Container order-db-1 Stopped 
 Container order-db-1 Removing 
 Container order-db-1 Removed 
 Network order_default Removing 
 Network order_default Removed 
```

- `web` goes first: nothing depends on it.
- Then `cache` and `migrate` in parallel: only `web` depended on them.
- `db` waits for `migrate`, which depends on it. `cache` finished stopping after `db` started stopping, because the two are independent.

### `up web`, `--no-deps` and `run`

Naming a service starts its dependencies too, with their conditions:

```console runnable
$ docker compose up -d web 2>&1 | grep -E "Started|Healthy|Exited|Waiting" 
 Container order-cache-1 Started 
 Container order-db-1 Started 
 Container order-db-1 Waiting 
 Container order-db-1 Healthy 
 Container order-migrate-1 Started 
 Container order-migrate-1 Waiting 
 Container order-db-1 Waiting 
 Container order-db-1 Healthy 
 Container order-migrate-1 Exited 
 Container order-web-1 Started 
$ docker compose ps -a --format "{{.Service}} {{.State}}"
cache running
db running
migrate exited
web running
```

`--no-deps` starts only the named service, and checks no condition:

```console runnable
$ docker compose up -d --no-deps web 2>&1 | grep -E "Started|Healthy|Exited"
 Container order-web-1 Started 
$ docker compose ps -a --format "{{.Service}} {{.State}}"
web running
```

`run` starts the dependencies of a one-off container the same way, and leaves them running:

```console runnable
$ docker compose run --rm web echo one-off 2>&1 | grep -v "^ *$"
 Network order_default Creating 
 Network order_default Creating 
 Network order_default Created 
 Network order_default Created 
 Container order-db-1 Creating 
 Container order-cache-1 Creating 
 Container order-db-1 Created 
 Container order-migrate-1 Creating 
 Container order-cache-1 Created 
 Container order-migrate-1 Created 
 Container order-cache-1 Starting 
 Container order-db-1 Starting 
 Container order-cache-1 Started 
 Container order-db-1 Started 
 Container order-db-1 Waiting 
 Container order-db-1 Healthy 
 Container order-migrate-1 Starting 
 Container order-migrate-1 Started 
 Container order-migrate-1 Waiting 
 Container order-db-1 Waiting 
 Container order-db-1 Healthy 
 Container order-migrate-1 Exited 
 Container order-web-run-6b09739d7e6b Creating 
 Container order-web-run-6b09739d7e6b Created 
one-off
$ docker compose ps -a --format "{{.Service}} {{.State}}"
cache running
db running
migrate exited
```

`docker compose run --no-deps` skips them.

### Dependencies you did not write

(from the docs) "Compose always starts and stops containers in dependency order, where dependencies are determined by `depends_on`, `links`, `volumes_from`, and `network_mode: "service:..."`."

```console runnable
$ cat compose.yaml
name: implicit
services:
  base:
    image: busybox:1.37
    command: ["sleep", "1d"]
    stop_grace_period: 1s
    volumes:
      - /data
  netns:
    image: busybox:1.37
    command: ["sleep", "1d"]
    stop_grace_period: 1s
    network_mode: "service:base"
  vols:
    image: busybox:1.37
    command: ["sleep", "1d"]
    stop_grace_period: 1s
    volumes_from:
      - base
  linked:
    image: busybox:1.37
    command: ["sleep", "1d"]
    stop_grace_period: 1s
    links:
      - base
$ docker compose config --format json | jq -c ".services | to_entries[] | [.key, .value.depends_on]"
["base",null]
["linked",{"base":{"condition":"service_started","restart":true,"required":true}}]
["netns",{"base":{"condition":"service_started","restart":true,"required":true}}]
["vols",{"base":{"condition":"service_started","required":true}}]
```

- Compose writes a real `depends_on` entry for each of them, visible in `config`.
- `links` and `network_mode: service:` also get `restart: true`: when `base` is restarted, `netns` must follow, because it lives in `base`'s network namespace. `volumes_from` does not.

```console runnable
$ docker compose up -d linked 2>&1 | grep -E "Started"
 Container implicit-base-1 Started 
 Container implicit-linked-1 Started 
$ docker compose up -d 2>&1 | grep -E "Started"
 Container implicit-netns-1 Started 
 Container implicit-vols-1 Started 
$ docker inspect --format '{{.Name}} {{index .Config.Labels "com.docker.compose.depends_on"}}' implicit-netns-1 implicit-vols-1 implicit-linked-1
/implicit-netns-1 base:service_started:true
/implicit-vols-1 base:service_started:false
/implicit-linked-1 base:service_started:true
$ docker compose down -v 2>&1 | grep -E "Stopped|Removed"
 Container implicit-netns-1 Stopped 
 Container implicit-netns-1 Removed 
 Container implicit-vols-1 Stopped 
 Container implicit-vols-1 Removed 
 Container implicit-linked-1 Stopped 
 Container implicit-linked-1 Removed 
 Container implicit-base-1 Stopped 
 Container implicit-base-1 Removed 
 Network implicit_default Removed 
```

`up -d linked` started `base` first, and `down` removed `base` last.

```quiz
id: dep-created-first
question: "`web` depends on `db` with `condition: service_healthy`. `db` takes 20 seconds to become healthy. When is the `web` container created?"
options:
  - text: "At the start of `up`, with all the others; it is started after `db` is healthy"
    correct: true
  - "After `db` is healthy, as the reference says"
  - "Only when `db` is started"
  - "After `db` exits"
explain: "`up` creates every container first, in dependency order, and then starts them. The conditions are checked before each start. The events show `web`'s `create` before `db`'s `health_status: healthy`."
```

### When a condition fails

A `service_healthy` dependency without a healthcheck:

```console runnable
$ cat compose.yaml
name: deps
services:
  db:
    image: busybox:1.37
    command: ["sleep", "1d"]
    stop_grace_period: 1s
  web:
    image: busybox:1.37
    command: ["sleep", "1d"]
    stop_grace_period: 1s
    depends_on:
      db:
        condition: service_healthy
$ docker compose up -d; echo "exit $?"
 Network deps_default Creating 
 Network deps_default Creating 
 Network deps_default Created 
 Network deps_default Created 
 Container deps-db-1 Creating 
 Container deps-db-1 Created 
 Container deps-web-1 Creating 
 Container deps-web-1 Created 
 Container deps-db-1 Starting 
 Container deps-db-1 Started 
 Container deps-db-1 Waiting 
 Container deps-db-1 Error dependency db failed to start
dependency failed to start: container deps-db-1 has no healthcheck configured
exit 1
$ docker compose ps -a --format "{{.Service}} {{.State}}"
db running
web created
```

Compose finds out only at run time, after it has started `db`. `web` stays `created`, never started.

A dependency that becomes unhealthy (its check is `["CMD", "false"]`, every second, `retries: 2`) fails the same way, as soon as it is unhealthy:

```console runnable
$ docker compose up -d; echo "exit $?"
 Network deps_default Creating 
 Network deps_default Creating 
 Network deps_default Created 
 Network deps_default Created 
 Container deps-db-1 Creating 
 Container deps-db-1 Created 
 Container deps-web-1 Creating 
 Container deps-web-1 Created 
 Container deps-db-1 Starting 
 Container deps-db-1 Started 
 Container deps-db-1 Waiting 
 Container deps-db-1 Error dependency db failed to start
dependency failed to start: container deps-db-1 is unhealthy
exit 1
$ docker compose ps -a --format "{{.Service}} {{.State}} {{.Status}}"
db running Up 2 seconds (unhealthy)
web created Created
```

Compose does not wait for `retries` on its side: the Engine decides `unhealthy`, and Compose stops waiting when it sees it.

A job that exits with a code other than 0 (`migrate` runs `echo migration failed >&2; exit 3`):

```console runnable
$ docker compose up -d; echo "exit $?"
 Network deps_default Creating 
 Network deps_default Creating 
 Network deps_default Created 
 Network deps_default Created 
 Container deps-migrate-1 Creating 
 Container deps-migrate-1 Created 
 Container deps-web-1 Creating 
 Container deps-web-1 Created 
 Container deps-migrate-1 Starting 
 Container deps-migrate-1 Started 
 Container deps-migrate-1 Waiting 
 Container deps-migrate-1 Error service "migrate" didn't complete successfully: exit 3
service "migrate" didn't complete successfully: exit 3
exit 1
$ docker compose ps -a --format "{{.Service}} {{.State}} {{.Status}}"
migrate exited Exited (3) Less than a second ago
web created Created
$ docker compose up -d --wait; echo "exit $?"
 Container deps-migrate-1 Starting 
 Container deps-migrate-1 Started 
 Container deps-migrate-1 Waiting 
 Container deps-migrate-1 Error service "migrate" didn't complete successfully: exit 3
service "migrate" didn't complete successfully: exit 3
exit 1
```

- The message has the exit code, not the job's output: read it with `docker compose logs migrate`.
- A second `up` runs the job again (it reused the container, so no `Creating`).

`service_completed_successfully` on a service that never exits waits forever. Here `timeout 8` sent `SIGTERM` to Compose after eight seconds:

```console runnable
$ timeout 8 docker compose up -d; echo "exit $?"
 Network deps_default Creating 
 Network deps_default Creating 
 Network deps_default Created 
 Network deps_default Created 
 Container deps-migrate-1 Creating 
 Container deps-migrate-1 Created 
 Container deps-web-1 Creating 
 Container deps-web-1 Created 
 Container deps-migrate-1 Starting 
 Container deps-migrate-1 Started 
 Container deps-migrate-1 Waiting 
 Container deps-web-1 Starting 

exit 130
$ docker compose ps -a --format "{{.Service}} {{.State}}"
migrate running
web created
```

There is no timeout in `depends_on`. `web` printed `Starting` as Compose was interrupted, and stayed `created`.

### Mistakes in the graph

These are found when the file is loaded, before anything runs:

```console runnable
$ docker compose config; echo "exit $?"
service "web" depends on undefined service "dbb": invalid compose project
exit 1
$ docker compose config; echo "exit $?"
dependency cycle detected: a -> b -> c -> a
exit 1
$ docker compose up -d; echo "exit $?"
dependency cycle detected: a -> b -> c -> a
exit 1
$ docker compose config; echo "exit $?"
dependency cycle detected: a -> a
exit 1
```

The files had `depends_on: [dbb]` (a typo), a cycle `a` → `b` → `c` → `a`, and a service depending on itself.

### `required: false`

(from the reference) "`required`: When set to `false` Compose only warns you when the dependency service isn't started or available." The usual case is a dependency in a profile that is not active:

```console runnable
$ cat compose.yaml
name: deps
services:
  web:
    image: busybox:1.37
    command: ["sleep", "1d"]
    stop_grace_period: 1s
    depends_on:
      debug:
        condition: service_started
  debug:
    image: busybox:1.37
    command: ["sleep", "1d"]
    profiles: [debug]
$ docker compose up -d; echo "exit $?"
service "web" depends on undefined service "debug": invalid compose project
exit 1
$ docker compose config --services; echo "exit $?"
service "web" depends on undefined service "debug": invalid compose project
exit 1
```

Without the `debug` profile, the `debug` service is removed from the model, and `web`'s dependency points at nothing. With `required: false`:

```console runnable
$ cat compose.yaml
name: deps
services:
  web:
    image: busybox:1.37
    command: ["sleep", "1d"]
    stop_grace_period: 1s
    depends_on:
      debug:
        condition: service_started
        required: false
  debug:
    image: busybox:1.37
    command: ["sleep", "1d"]
    profiles: [debug]
$ docker compose up -d; echo "exit $?"
 Network deps_default Creating 
 Network deps_default Creating 
 Network deps_default Created 
 Network deps_default Created 
 Container deps-web-1 Creating 
 Container deps-web-1 Created 
 Container deps-web-1 Starting 
 Container deps-web-1 Started 
exit 0
$ docker compose ps -a --format "{{.Service}} {{.State}}"
web running
$ docker compose --profile debug up -d 2>&1 | grep -E "Started|Running"; echo "exit $?"
 Container deps-web-1 Running 
 Container deps-debug-1 Started 
exit 0
```

Without the profile the dependency is simply gone. The reference says Compose "only warns you", but nothing was printed. With the profile, `debug` is started too.

`required: false` also lets a dependent start when a condition fails:

```console runnable
$ cat compose.yaml
name: deps
services:
  migrate:
    image: busybox:1.37
    command: ["sh", "-c", "exit 3"]
  db:
    image: busybox:1.37
    command: ["sleep", "1d"]
    stop_grace_period: 1s
    healthcheck:
      test: ["CMD", "false"]
      interval: 1s
      retries: 2
  web:
    image: busybox:1.37
    command: ["sleep", "1d"]
    stop_grace_period: 1s
    depends_on:
      migrate:
        condition: service_completed_successfully
        required: false
      db:
        condition: service_healthy
        required: false
$ docker compose up -d; echo "exit $?"
 Network deps_default Creating 
 Network deps_default Creating 
 Network deps_default Created 
 Network deps_default Created 
 Container deps-migrate-1 Creating 
 Container deps-db-1 Creating 
 Container deps-migrate-1 Created 
 Container deps-db-1 Created 
 Container deps-web-1 Creating 
 Container deps-web-1 Created 
 Container deps-migrate-1 Starting 
 Container deps-db-1 Starting 
 Container deps-migrate-1 Started 
 Container deps-db-1 Started 
 Container deps-migrate-1 Waiting 
 Container deps-db-1 Waiting 
 Container deps-migrate-1 Skipped: optional dependency "migrate" didn't complete successfully: exit 3 
time="2026-09-30T06:23:59Z" level=warning msg="optional dependency \"migrate\" didn't complete successfully: exit 3"
 Container deps-db-1 Skipped: optional dependency "db" failed to start 
time="2026-09-30T06:24:01Z" level=warning msg="optional dependency \"db\" failed to start: container deps-db-1 is unhealthy"
 Container deps-web-1 Starting 
 Container deps-web-1 Started 
exit 0
$ docker compose ps -a --format "{{.Service}} {{.State}}"
db running
migrate exited
web running
```

- Compose still **waited** for both conditions. It only turned the failures into `Skipped:` lines and warnings, and started `web` anyway, with exit status 0.
- `web` started two seconds after `migrate` failed, when `db` turned unhealthy.

```quiz
id: required-false
question: "`web` depends on `metrics` with `required: false`. `metrics` has `profiles: [monitoring]`, and you run `docker compose up -d` without that profile. What happens?"
options:
  - text: "`web` starts; the dependency is ignored silently"
    correct: true
  - "Compose fails with `depends on undefined service \"metrics\"`"
  - "Compose starts `metrics` anyway, because `web` needs it"
  - "Compose warns that `metrics` is missing, then starts `web`"
explain: "Without `required: false` the same file fails to load. With it, a dependency outside the active profiles is dropped with no message; a dependency that fails its condition prints a warning."
```

### `restart: true`

(from the reference) "`restart`: When set to `true` Compose restarts this service after it updates the dependency service. This applies to an explicit restart controlled by a Compose operation, and excludes automated restart by the container runtime after the container dies." A project with a `db` that crashes when `/tmp/crash` appears, `web` with `restart: true`, and `side` with the short syntax:

```console runnable
$ cat compose.yaml
name: rst
services:
  db:
    image: busybox:1.37
    command: ["sh", "-c", "while [ ! -f /tmp/crash ]; do sleep 1; done; rm /tmp/crash; exit 1"]
    restart: always
    stop_grace_period: 1s
  web:
    image: busybox:1.37
    command: ["sleep", "1d"]
    stop_grace_period: 1s
    depends_on:
      db:
        condition: service_started
        restart: true
  side:
    image: busybox:1.37
    command: ["sleep", "1d"]
    stop_grace_period: 1s
    depends_on:
      - db
```

All three started at 06:24:27. The lines below print, for each container, the name, `.State.StartedAt` cut to the second, and `.RestartCount` (the restarts done by the Engine's restart policy), before and after each step. `docker compose restart db`:

```console runnable
$ docker compose restart db
 Container rst-db-1 Restarting 
 Container rst-db-1 Started 
 Container rst-web-1 Restarting 
 Container rst-web-1 Started 
$ docker events --since 1790749469 --until 1790749473 --filter type=container --format '{{.Actor.Attributes.name}} {{.Action}}'
rst-db-1 kill
rst-db-1 kill
rst-db-1 stop
rst-db-1 die
rst-db-1 start
rst-db-1 restart
rst-web-1 kill
rst-web-1 kill
rst-web-1 stop
rst-web-1 die
rst-web-1 start
rst-web-1 restart
```

```text
before:          /rst-db-1 started 06:24:27 restarts 0
                 /rst-web-1 started 06:24:27 restarts 0
                 /rst-side-1 started 06:24:27 restarts 0
after restart:   /rst-db-1 started 06:24:30 restarts 0
                 /rst-web-1 started 06:24:32 restarts 0
                 /rst-side-1 started 06:24:27 restarts 0
```

- `db` restarted first, then `web`. `side` was not touched.
- Each restart is two `kill`s: `SIGTERM`, then `SIGKILL` after the one-second grace period, because `sh` as PID 1 ignores `SIGTERM`.

A crash, restarted by the `restart: always` policy:

```console runnable
$ docker compose exec db touch /tmp/crash
$ docker events --since 1790749475 --until 1790749479 --filter type=container --format '{{.Actor.Attributes.name}} {{.Action}}' | grep -v exec_
rst-db-1 die
rst-db-1 start
```

```text
after crash:     /rst-db-1 started 06:24:36 restarts 1
                 /rst-web-1 started 06:24:32 restarts 0
                 /rst-side-1 started 06:24:27 restarts 0
```

`web` was not restarted: its start time stayed at 06:24:32, from the previous restart, while `db`'s `RestartCount` went to 1. The Engine restarted `db`, not Compose, and Compose was not even running.

`stop` and `start` do not count either, and `stop db` leaves its dependents running:

```console runnable
$ docker compose stop db
 Container rst-db-1 Stopping 
 Container rst-db-1 Stopped 
$ docker compose ps -a --format "{{.Service}} {{.State}}"
db exited
side running
web running
$ docker compose start db
 Container rst-db-1 Starting 
 Container rst-db-1 Started 
$ docker events --since 1790749480 --until 1790749482 --filter type=container --format '{{.Actor.Attributes.name}} {{.Action}}'
rst-db-1 kill
rst-db-1 kill
rst-db-1 stop
rst-db-1 die
rst-db-1 start
```

`restart --no-deps` restarts only the named service:

```console runnable
$ docker compose restart --no-deps db
 Container rst-db-1 Restarting 
 Container rst-db-1 Started 
$ docker events --since 1790749487 --until 1790749489 --filter type=container --format '{{.Actor.Attributes.name}} {{.Action}}'
rst-db-1 kill
rst-db-1 kill
rst-db-1 stop
rst-db-1 die
rst-db-1 start
rst-db-1 restart
```

An `up` that recreates `db` (here after `environment: VERSION: "2"` was added to it) stops `web` first and starts it again after `db`:

```console runnable
$ docker compose up -d
 Container rst-side-1 Running 
 Container rst-web-1 Stopping 
 Container rst-web-1 Stopped 
 Container rst-db-1 Recreate 
 Container rst-db-1 Recreated 
 Container rst-db-1 Starting 
 Container rst-db-1 Started 
 Container rst-web-1 Starting 
 Container rst-web-1 Started 
```

`web` is restarted, not recreated: its own configuration did not change. `side` kept running, connected to a `db` container that no longer exists. The up and down lesson, later in this module, follows this recreate step by step.

| What happens to `db` | `web` (`restart: true`) | `side` (short syntax) |
| --- | --- | --- |
| `docker compose restart db` | restarted | untouched |
| `docker compose restart --no-deps db` | untouched | untouched |
| `up` recreates `db` | stopped, then started | untouched |
| crash, restarted by the restart policy | untouched | untouched |
| `docker compose stop db`, then `start db` | untouched, keeps running | untouched |

```quiz
id: restart-true-crash
question: "`web` depends on `db` with `restart: true`. `db` has `restart: always`, crashes and is restarted by the Engine. What happens to `web`?"
options:
  - text: "Nothing; `restart: true` only follows restarts and updates done by Compose"
    correct: true
  - "Compose restarts `web` right after `db`"
  - "`web` is stopped until someone runs `up` again"
  - "`web` is recreated"
explain: "The reference excludes restarts by the container runtime. `docker compose restart db` and an `up` that recreates `db` do restart `web`."
```

## A real database

The same ideas with PostgreSQL. `pg_isready` is PostgreSQL's own readiness tool:

```console runnable
$ cat compose.yaml
name: ordered
services:
  db:
    image: postgres:16-alpine
    environment:
      POSTGRES_PASSWORD: example
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -h 127.0.0.1 -U postgres"]
      interval: 2s
      timeout: 3s
      retries: 15
      start_period: 5s
  migrate:
    image: alpine:3.22
    command: ["sh", "-c", "echo migrated"]
    depends_on:
      db:
        condition: service_healthy
  app:
    image: httpd:alpine
    depends_on:
      db:
        condition: service_healthy
        restart: true
      migrate:
        condition: service_completed_successfully
$ time docker compose up -d --wait; echo "exit $?"
 Network ordered_default Creating 
 Network ordered_default Creating 
 Network ordered_default Created 
 Network ordered_default Created 
 Container ordered-db-1 Creating 
 Container ordered-db-1 Created 
 Container ordered-migrate-1 Creating 
 Container ordered-migrate-1 Created 
 Container ordered-app-1 Creating 
 Container ordered-app-1 Created 
 Container ordered-db-1 Starting 
 Container ordered-db-1 Started 
 Container ordered-db-1 Waiting 
 Container ordered-db-1 Healthy 
 Container ordered-migrate-1 Starting 
 Container ordered-migrate-1 Started 
 Container ordered-migrate-1 Waiting 
 Container ordered-db-1 Waiting 
 Container ordered-db-1 Healthy 
 Container ordered-migrate-1 Exited 
 Container ordered-app-1 Starting 
 Container ordered-app-1 Started 
 Container ordered-db-1 Waiting 
 Container ordered-migrate-1 Waiting 
 Container ordered-app-1 Waiting 
 Container ordered-app-1 Healthy 
 Container ordered-migrate-1 Exited 
 Container ordered-db-1 Healthy 

real	0m6.493s
user	0m0.058s
sys	0m0.031s
exit 0
$ docker compose ps -a --format "{{.Service}} {{.Status}}"
app Up Less than a second
db Up 6 seconds (healthy)
migrate Exited (0) 1 second ago
app Up Less than a second
```

- Up to `ordered-app-1 Started`, it is the same order as before: `db` healthy, then `migrate` to exit 0, then `app`.
- `--wait` then waits once more for every service. `app` has no healthcheck, so for it `Healthy` means running. `--wait`'s rules are in the up and down lesson.
- The whole stack was ready in six and a half seconds, and `up` returned 0 only then.

### Why `-h 127.0.0.1`

The PostgreSQL image initializes a new database with a temporary server, then restarts it:

```console runnable
$ docker compose logs db | grep -E "listening on|ready to accept|shut down|PostgreSQL init process complete"
db-1  | 2026-09-30 06:25:34.854 UTC [41] LOG:  listening on Unix socket "/var/run/postgresql/.s.PGSQL.5432"
db-1  | 2026-09-30 06:25:34.856 UTC [44] LOG:  database system was shut down at 2026-09-30 06:25:34 UTC
db-1  | 2026-09-30 06:25:34.858 UTC [41] LOG:  database system is ready to accept connections
db-1  | waiting for server to shut down....2026-09-30 06:25:34.953 UTC [41] LOG:  received fast shutdown request
db-1  | 2026-09-30 06:25:34.963 UTC [41] LOG:  database system is shut down
db-1  | PostgreSQL init process complete; ready for start up.
db-1  | 2026-09-30 06:25:35.067 UTC [1] LOG:  listening on IPv4 address "0.0.0.0", port 5432
db-1  | 2026-09-30 06:25:35.067 UTC [1] LOG:  listening on IPv6 address "::", port 5432
db-1  | 2026-09-30 06:25:35.068 UTC [1] LOG:  listening on Unix socket "/var/run/postgresql/.s.PGSQL.5432"
db-1  | 2026-09-30 06:25:35.070 UTC [55] LOG:  database system was shut down at 2026-09-30 06:25:34 UTC
db-1  | 2026-09-30 06:25:35.072 UTC [1] LOG:  database system is ready to accept connections
```

- The temporary server (process 41) listened **only on the Unix socket**, and said "ready to accept connections" at 34.858.
- It was shut down, and the real server (process 1) started listening on TCP port 5432 at 35.067.

A plain `pg_isready -U postgres` uses the socket, so it can pass during that first window, when other containers still cannot connect over the network. `-h 127.0.0.1` tests TCP, the way `migrate` and `app` will connect. Its output lands in the health log:

```console runnable
$ docker inspect --format '{{json .State.Health}}' ordered-db-1 | jq -c '[.Log[] | [.ExitCode, .Output]]'
[[0,"127.0.0.1:5432 - accepting connections\n"]]
$ docker compose exec db pg_isready -h 127.0.0.1 -U postgres; echo "exit $?"
127.0.0.1:5432 - accepting connections
exit 0
$ docker compose exec db pg_isready -h 127.0.0.1 -p 5433 -U postgres; echo "exit $?"
127.0.0.1:5433 - no response
exit 2
```

`pg_isready` exits 0 when the server accepts connections and 2 when nothing answers. Both work as health results.

`restart: true` together with `service_healthy`: `docker compose restart db` waits for `db` to be healthy again before it restarts `app`:

```console runnable
$ docker compose restart db 2>&1 | grep -v "^ *$"
 Container ordered-db-1 Restarting 
 Container ordered-db-1 Started 
 Container ordered-db-1 Waiting 
 Container ordered-db-1 Healthy 
 Container ordered-app-1 Restarting 
 Container ordered-app-1 Started 
```

## up --wait

`docker compose up -d --wait` returns only when every service is running, and healthy if it has a healthcheck, or when a one-off job has exited 0. It exits non-zero when something fails, which is what a deploy script or a CI job needs before running tests. The up and down lesson, later in this module, runs `--wait`, `--wait-timeout` and every way they fail.

```quiz
id: depends-default
question: "`app` has `depends_on: [db]` in short form. When does Compose start `app`?"
options:
  - When db's healthcheck passes
  - text: Right after starting db, whether or not db is ready
    correct: true
  - After db exits
  - Only with `--wait`
explain: 'The short form means `service_started`. Use `condition: service_healthy` to wait for readiness.'
```

```quiz
id: migration-condition
question: A `migrate` service runs database migrations and exits. Which condition should `app` use for it?
options:
  - "`service_started`"
  - "`service_healthy`"
  - text: "`service_completed_successfully`"
    correct: true
  - "`restart: always`"
explain: It waits for exit code 0, and blocks app if the migration fails.
```

```quiz
id: hc-image-merge
question: "The image has `HEALTHCHECK --interval=30s --retries=5 CMD curl -f http://localhost/`. The service sets only `healthcheck: { interval: 5s }`. What does the container run?"
options:
  - text: "The image's `curl` check, every 5 seconds, with 5 retries"
    correct: true
  - "No healthcheck: a `healthcheck` without `test` disables it"
  - "The image's check, every 30 seconds"
  - "An error, because `test` is required"
explain: "Compose merges field by field with the image's `HEALTHCHECK`. To turn the image's check off, use `disable: true` or `test: [\"NONE\"]`."
```

```command
id: wait-cmd
question: Start the Compose project in the current folder in the background and return only when all services are running and healthy.
accept:
  - docker compose up -d --wait
  - docker compose up --wait -d
  - docker compose up --detach --wait
  - docker compose up --wait
pattern: '^docker compose up ((-d|--detach) --wait|--wait (-d|--detach)|--wait)$'
```

```command
id: health-log-cmd
question: Print the health record (status, failing streak and the last checks) of the container `shop-db-1` as JSON.
accept:
  - docker inspect --format '{{json .State.Health}}' shop-db-1
  - docker inspect -f '{{json .State.Health}}' shop-db-1
  - docker container inspect --format '{{json .State.Health}}' shop-db-1
  - docker container inspect -f '{{json .State.Health}}' shop-db-1
pattern: '^docker (container )?inspect (--format|-f) ''\{\{json \.State\.Health\}\}'' shop-db-1$'
```

```mistakes
- **`depends_on` without a condition**, expecting it to wait for readiness. The short form only waits for the start.
- **A healthcheck that tests the wrong thing**: a process existing, or a Unix socket when clients connect over TCP.
- **A tool the image does not have**, like `curl` in BusyBox or Alpine images. The check fails with exit code `-1`.
- **`$VAR` in a healthcheck.** Compose interpolates it from your shell; unset, it can make the check pass every time. Use `CMD-SHELL` and `$$VAR`.
- **No `start_period` for slow starters**, marking them unhealthy while they boot. Add a short `start_interval` so a ready container is noticed quickly.
- **`retries: 0` to fail on the first error.** Zero means "not set"; use `1`.
- **Expecting an unhealthy container to be restarted.** Nothing acts on health except `depends_on`, `--wait` and orchestrators.
- **Expecting `restart: true` to follow crashes.** It follows `docker compose restart` and recreation, not the Engine's restart policy.
- **A dependency in an inactive profile**, which fails the whole project unless the dependency has `required: false`.
- **A `service_completed_successfully` dependency that never exits.** Compose waits forever; there is no timeout.
```

## Practice

```task
id: ordered
title: Wait for the database, then migrate, then start
goal: |
  In `~/lab/m08/ordered`, write the project `ordered` from this lesson:

  - `db`: `postgres:16-alpine` with `POSTGRES_PASSWORD: example` and a `pg_isready` healthcheck over TCP
  - `migrate`: `alpine:3.22` running `echo migrated`, after `db` is healthy
  - `app`: `httpd:alpine`, after `db` is healthy **and restarted whenever Compose restarts `db`**, and after `migrate` completed successfully

  Start it with `docker compose up -d --wait`.
setup: |
  mkdir -p /home/learner/lab/m08/ordered
hints:
  - "`restart: true` goes next to `condition` in the long syntax."
  - "Compose writes the dependencies on the container as the label `com.docker.compose.depends_on`, one `service:condition:restart` per dependency."
checks:
  - name: db is healthy
    run: docker inspect -f '{{.State.Health.Status}}' ordered-db-1
    expect: healthy
  - name: migrate finished with exit code 0
    run: docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' ordered-migrate-1
    expect: exited 0
  - name: app is running, and started after migrate finished
    run: '[ "$(docker inspect -f "{{.State.StartedAt}}" ordered-app-1)" \> "$(docker inspect -f "{{.State.FinishedAt}}" ordered-migrate-1)" ] && docker inspect -f "{{.State.Running}}" ordered-app-1'
    expect: "true"
  - name: app follows restarts of db
    run: docker inspect -f '{{index .Config.Labels "com.docker.compose.depends_on"}}' ordered-app-1 | tr ',' '\n' | sort
    expect: |-
      db:service_healthy:true
      migrate:service_completed_successfully:false
solution: |
  mkdir -p /home/learner/lab/m08/ordered && cd /home/learner/lab/m08/ordered
  cat > compose.yaml <<'EOF'
  name: ordered
  services:
    db:
      image: postgres:16-alpine
      environment:
        POSTGRES_PASSWORD: example
      healthcheck:
        test: ["CMD-SHELL", "pg_isready -h 127.0.0.1 -U postgres"]
        interval: 2s
        timeout: 3s
        retries: 15
        start_period: 5s
    migrate:
      image: alpine:3.22
      command: ["sh", "-c", "echo migrated"]
      depends_on:
        db:
          condition: service_healthy
    app:
      image: httpd:alpine
      depends_on:
        db:
          condition: service_healthy
          restart: true
        migrate:
          condition: service_completed_successfully
  EOF
  docker compose up -d --wait
  cd ~
```

```exercise
id: waiter
title: Make the stack start reliably
prompt: |
  In this project, `init` creates a table in the database and `app` needs both. Today everything starts at once, so `init` fails because PostgreSQL is not ready yet:

  ```
  init-1  | psql: error: connection to server at "db" (172.18.0.2), port 5432 failed: Connection refused
  ```

  Fix the file so that:

  - `db` has a healthcheck using `pg_isready` over TCP, every 2 seconds, with enough retries
  - `init` starts only when `db` is healthy
  - `app` starts only when `db` is healthy and `init` **completed successfully**

  The checker runs `docker compose up -d --wait` and looks for the table.
file: /home/learner/lab/m08/waiter/compose.yaml
lang: yaml
starter: |
  name: waiter
  services:
    db:
      image: postgres:16-alpine
      environment:
        POSTGRES_USER: shop
        POSTGRES_PASSWORD: example
    init:
      image: postgres:16-alpine
      command: ["psql", "-h", "db", "-U", "shop", "-c", "CREATE TABLE IF NOT EXISTS items (id int)"]
      environment:
        PGPASSWORD: example
      depends_on: [db]
    app:
      image: httpd:alpine
      depends_on: [db, init]
lint:
  - name: Waits for a healthy database
    match: 'condition: service_healthy'
  - name: Waits for init to finish
    match: 'condition: service_completed_successfully'
before: cd /home/learner/lab/m08/waiter 2>/dev/null && docker compose down -v >/dev/null 2>&1; true
checks:
  - name: up --wait succeeds
    run: cd /home/learner/lab/m08/waiter && timeout 120 docker compose up -d --wait >/dev/null 2>&1 && echo up || echo failed
    expect: up
  - name: init completed and created the table
    run: docker inspect -f '{{.State.ExitCode}}' waiter-init-1; docker exec waiter-db-1 psql -U shop -tAc "select to_regclass('items')"
    expect: |-
      0
      items
  - name: db is healthy and app runs
    run: docker inspect -f '{{.State.Health.Status}}' waiter-db-1; docker inspect -f '{{.State.Running}}' waiter-app-1
    expect: |-
      healthy
      true
solution: |
  name: waiter
  services:
    db:
      image: postgres:16-alpine
      environment:
        POSTGRES_USER: shop
        POSTGRES_PASSWORD: example
      healthcheck:
        test: ["CMD-SHELL", "pg_isready -h 127.0.0.1 -U $${POSTGRES_USER}"]
        interval: 2s
        timeout: 3s
        retries: 15
        start_period: 5s
    init:
      image: postgres:16-alpine
      command: ["psql", "-h", "db", "-U", "shop", "-c", "CREATE TABLE IF NOT EXISTS items (id int)"]
      environment:
        PGPASSWORD: example
      depends_on:
        db:
          condition: service_healthy
    app:
      image: httpd:alpine
      depends_on:
        db:
          condition: service_healthy
        init:
          condition: service_completed_successfully
```

With the solution, `init` connects once, after `db` is healthy:

```console runnable
$ docker compose logs init
init-1  | CREATE TABLE
```
