---
id: compose-up-down
title: "up, down, start, stop and restart, flag by flag"
summary: "`docker compose up` and `down` have more than thirty flags between them, and most lessons only use `-d`. This lesson runs every flag of `up`, `down`, `start`, `stop` and `restart` with real output: which services `up` attaches to and when it returns; `--abort-on-container-exit`, `--abort-on-container-failure` and `--exit-code-from`, and which containers they watch; what the first and the second Ctrl-C do, with and without the menu, and signals sent by a script; `--wait` and `--wait-timeout`; when a container is recreated, the config hash, and `--no-recreate`, `--force-recreate`, `--always-recreate-deps`, `-V`, `--no-deps`, `--no-start`, `-t` and `--scale`; `--pull`, `--quiet-pull`, `--build`, `--no-build` and `--quiet-build`; the volume prompt and `-y`; `down` with `-v`, `--rmi`, `-t`, services and one-off containers; and `start`, `stop` and `restart` on part of a project. It also shows four places where the reference is wrong."
minutes: 50
objectives:
  - Choose which services an attached `up` shows, and predict when it returns and with which exit code
  - Stop an attached `up` with Ctrl-C or a signal, and know what the first and the second interruption do and how long they take
  - Use `--wait` and `--wait-timeout`, and know what `--wait` waits for and what makes it fail
  - Predict when `up` recreates a container, and control it with `--no-recreate`, `--force-recreate`, `--always-recreate-deps`, `-V`, `--no-deps`, `-t` and `--scale`
  - Control the pulls, builds and prompts of `up` with `--pull`, `--quiet-pull`, `--build`, `--no-build`, `--quiet-build` and `-y`
  - Remove exactly what you mean with `down`, and use `start`, `stop` and `restart` on part of a project
sources:
  - title: docker compose up
    url: https://docs.docker.com/reference/cli/docker/compose/up/
  - title: docker compose down
    url: https://docs.docker.com/reference/cli/docker/compose/down/
  - title: docker compose start
    url: https://docs.docker.com/reference/cli/docker/compose/start/
  - title: docker compose stop
    url: https://docs.docker.com/reference/cli/docker/compose/stop/
  - title: docker compose restart
    url: https://docs.docker.com/reference/cli/docker/compose/restart/
  - title: Control startup and shutdown order in Compose
    url: https://docs.docker.com/compose/how-tos/startup-order/
resources:
  - title: Compose source
    url: https://github.com/docker/compose/tree/main/cmd/compose
    kind: tool
    note: "cmd/compose/up.go (validateFlags and the attach list), create.go (the recreate choices, `--pull` and `--scale`), down.go; pkg/compose/up.go (the Ctrl-C loop and the abort listeners), reconcile.go (when a container is recreated), hash.go (what the config hash leaves out), image_pruner.go (`--rmi`) and restart.go. Quoted here from v5.5.1."
  - title: Docker CLI plugin runner
    url: https://github.com/docker/cli/blob/master/cmd/docker/docker.go
    kind: tool
    note: "How the `docker` command passes Ctrl-C and signals on to a plugin such as Compose. Quoted here from v29.8.1."
---

Earlier lessons started projects with `docker compose up -d` and removed them with `docker compose down`. Both commands, and `start`, `stop` and `restart`, take many more flags, and several of them behave differently from what their help line or the reference says. This lesson runs each flag against small projects in `/root/lab/m08/ud`, all built on `busybox:1.37`, with Docker CLI 29.8.1 and Compose v5.5.1.

Two things apply to every capture below:

- Compose prints two kinds of lines. Lines that start with a space, such as ` Container att-db-1 Started `, are progress events and go to **stderr**. `Attaching to …`, the `web-1  | …` log lines and the `exited with code` lines are the containers' output and go to **stdout**. That is why `2>/dev/null` below hides the progress but keeps the logs.
- Without a terminal, the progress display is `plain`: one line per event, and each `Creating` and `Created` line of a network appears twice.

The help of `up`, which the sections below go through:

```console runnable
$ docker compose up --help
Usage:  docker compose up [OPTIONS] [SERVICE...]

Create and start containers

Options:
      --abort-on-container-exit      Stops all containers if any
                                     container was stopped. Incompatible
                                     with -d
      --abort-on-container-failure   Stops all containers if any
                                     container exited with failure.
                                     Incompatible with -d
      --always-recreate-deps         Recreate dependent containers.
                                     Incompatible with --no-recreate.
      --attach stringArray           Restrict attaching to the specified
                                     services. Incompatible with
                                     --attach-dependencies.
      --attach-dependencies          Automatically attach to log output
                                     of dependent services
      --build                        Build images before starting containers
  -d, --detach                       Detached mode: Run containers in the
                                     background
      --dry-run                      Execute command in dry run mode
      --exit-code-from string        Return the exit code of the selected
                                     service container. Implies
                                     --abort-on-container-exit
      --force-recreate               Recreate containers even if their
                                     configuration and image haven't changed
      --menu                         Enable interactive shortcuts when
                                     running attached. Incompatible with
                                     --detach. Can also be enable/disable
                                     by setting COMPOSE_MENU environment var.
      --no-attach stringArray        Do not attach (stream logs) to the
                                     specified services
      --no-build                     Don't build an image, even if it's policy
      --no-color                     Produce monochrome output
      --no-deps                      Don't start linked services
      --no-log-prefix                Don't print prefix in logs
      --no-recreate                  If containers already exist, don't
                                     recreate them. Incompatible with
                                     --force-recreate.
      --no-start                     Don't start the services after
                                     creating them
      --pull string                  Pull image before running
                                     ("always"|"missing"|"never")
                                     (default "policy")
      --quiet-build                  Suppress the build output
      --quiet-pull                   Pull without printing progress
                                     information
      --remove-orphans               Remove containers for services not
                                     defined in the Compose file
  -V, --renew-anon-volumes           Recreate anonymous volumes instead
                                     of retrieving data from the previous
                                     containers
      --scale scale                  Scale SERVICE to NUM instances.
                                     Overrides the scale setting in the
                                     Compose file if present.
  -t, --timeout int                  Use this timeout in seconds for
                                     container shutdown when attached or
                                     when containers are already running
      --timestamps                   Show timestamps
      --wait                         Wait for services to be
                                     running|healthy. Implies detached mode.
      --wait-timeout int             Maximum duration in seconds to wait
                                     for the project to be running|healthy
  -w, --watch                        Watch source code and
                                     rebuild/refresh containers when
                                     files are updated.
  -y, --yes                          Assume "yes" as answer to all
                                     prompts and run non-interactively
```

`--dry-run`, `--menu` and `--remove-orphans` were covered in the lesson on Compose's global options, and `--watch` has its own lesson. Everything else is below.

## Attaching: whose output `up` shows

Without `-d`, `up` creates and starts the containers, then **attaches**: it streams their output to your terminal, each line prefixed with the container's name, and returns when the containers it watches have exited.

The project `/root/lab/m08/ud/att`:

```yaml
services:
  db:
    image: busybox:1.37
    command: ["sh", "-c", "echo db ready; sleep 3; echo db exits"]
  web:
    image: busybox:1.37
    command: ["sh", "-c", "echo web started; sleep 1; echo web done"]
    depends_on: [db]
  quiet:
    image: busybox:1.37
    command: ["sh", "-c", "echo quiet says hi"]
    attach: false
```

- `db` prints a line, waits 3 seconds, prints another line and exits.
- `web` depends on `db`, so it starts after it. It prints, waits 1 second, prints and exits.
- `quiet` has `attach: false`, a service attribute that tells `up` not to stream its output by default.

A plain `up`:

```console runnable
$ docker compose up; echo "exit $?"
 Network att_default Creating 
 Network att_default Creating 
 Network att_default Created 
 Network att_default Created 
 Container att-quiet-1 Creating 
 Container att-db-1 Creating 
 Container att-db-1 Created 
 Container att-quiet-1 Created 
 Container att-web-1 Creating 
 Container att-web-1 Created 
Attaching to db-1, web-1
 Container att-quiet-1 Starting 
 Container att-db-1 Starting 
 Container att-quiet-1 Started 
db-1  | db ready
 Container att-db-1 Started 
 Container att-web-1 Starting 
web-1  | web started
 Container att-web-1 Started 
web-1  | web done
web-1 exited with code 0
db-1   | db exits
db-1 exited with code 0
exit 0
$ docker compose ps -a --format "{{.Service}} {{.State}} {{.Status}}"
db exited Exited (0) Less than a second ago
quiet exited Exited (0) 3 seconds ago
web exited Exited (0) 2 seconds ago
$ docker compose logs quiet
quiet-1  | quiet says hi
```

Line by line:

- **`Network att_default …`**: the project's default network, created first.
- **`Container att-quiet-1 Creating`** and **`att-db-1`** are created together; `att-web-1` waits for `db` because of `depends_on`.
- **`Attaching to db-1, web-1`**: the list of containers `up` streams. `quiet-1` is not in it. The names drop the project prefix (`att-`).
- **`db-1  | db ready`**: a log line, on stdout, prefixed with the container name and `|`. The prefixes are padded to the same width, so `db-1   |` gets an extra space once `web-1` has printed.
- **`web-1 exited with code 0`**: printed when an attached container exits. It starts with two invisible terminal codes, a carriage return and "erase to end of line" (`^M^[[K`), removed here.
- **`exit 0`**: `up` returned after the last attached container, `db`, had exited, with status 0.
- `quiet` ran anyway: `ps -a` shows it exited 3 seconds earlier, and `logs quiet` has its line. `attach: false` only hides the output from `up`.

### Naming services: `up web`

With services named on the command line, `up` still creates and starts their dependencies, but attaches only to the named ones:

```console runnable
$ docker compose down >/dev/null 2>&1; docker compose up web; echo "exit $?"; docker compose ps -a --format "{{.Service}} {{.State}}"
 Network att_default Creating 
 Network att_default Creating 
 Network att_default Created 
 Network att_default Created 
 Container att-db-1 Creating 
 Container att-db-1 Created 
 Container att-web-1 Creating 
 Container att-web-1 Created 
Attaching to web-1
 Container att-db-1 Starting 
 Container att-db-1 Started 
 Container att-web-1 Starting 
web-1  | web started
 Container att-web-1 Started 
web-1  | web done
web-1 exited with code 0
exit 0
db running
web exited
```

- `quiet` was not created: it is neither named nor a dependency of `web`.
- `db` was started because `web` depends on it (the reference: "Unless they are already running, this command also starts any linked services").
- `up` returned when `web` exited, and **`db` was still running**. The reference says "When the command exits, all containers are stopped". That is only true when you stop `up` with Ctrl-C (next sections). When the watched containers exit on their own, `up` returns and leaves the others running.

### `--attach-dependencies`, `--attach` and `--no-attach`

`--attach-dependencies` adds the dependencies of the named services to the list:

```console runnable
$ docker compose down >/dev/null 2>&1; docker compose up --attach-dependencies web; echo "exit $?"
 Network att_default Creating 
 Network att_default Creating 
 Network att_default Created 
 Network att_default Created 
 Container att-db-1 Creating 
 Container att-db-1 Created 
 Container att-web-1 Creating 
 Container att-web-1 Created 
Attaching to db-1, web-1
 Container att-db-1 Starting 
db-1  | db ready
 Container att-db-1 Started 
 Container att-web-1 Starting 
web-1  | web started
 Container att-web-1 Started 
web-1  | web done
web-1 exited with code 0
exit 0
```

`db-1  | db ready` is shown now. But `up` still returned as soon as `web` exited, so `db exits`, printed 2 seconds later, never appeared: `up` shows the dependencies' output but only **waits for** the services you named.

`--attach` replaces the list. It even attaches to a service with `attach: false`:

```console runnable
$ docker compose down >/dev/null 2>&1; docker compose up --attach quiet; echo "exit $?"; docker compose ps -a --format "{{.Service}} {{.State}}"
 Network att_default Creating 
 Network att_default Creating 
 Network att_default Created 
 Network att_default Created 
 Container att-quiet-1 Creating 
 Container att-db-1 Creating 
 Container att-quiet-1 Created 
 Container att-db-1 Created 
 Container att-web-1 Creating 
 Container att-web-1 Created 
Attaching to quiet-1
 Container att-quiet-1 Starting 
 Container att-db-1 Starting 
quiet-1  | quiet says hi
 Container att-quiet-1 Started 
quiet-1 exited with code 0
 Container att-db-1 Started 
 Container att-web-1 Starting 
 Container att-web-1 Started 
exit 0
db running
quiet exited
web running
```

All three services were created and started, but only `quiet` was watched. It exited at once, and `up` returned, leaving `db` and `web` running.

`--no-attach` removes services from the list:

```console runnable
$ docker compose down >/dev/null 2>&1; docker compose up --no-attach db; echo "exit $?"; docker compose ps -a --format "{{.Service}} {{.State}}"
 Network att_default Creating 
 Network att_default Creating 
 Network att_default Created 
 Network att_default Created 
 Container att-quiet-1 Creating 
 Container att-db-1 Creating 
 Container att-db-1 Created 
 Container att-web-1 Creating 
 Container att-quiet-1 Created 
 Container att-web-1 Created 
Attaching to web-1
 Container att-db-1 Starting 
 Container att-quiet-1 Starting 
 Container att-db-1 Started 
 Container att-web-1 Starting 
 Container att-quiet-1 Started 
web-1  | web started
 Container att-web-1 Started 
web-1  | web done
web-1 exited with code 0
exit 0
db running
quiet exited
web exited
```

Only `web-1` is attached, so `up` returned when it exited, and `db` kept running.

How the list is built, from the source (`cmd/compose/up.go`, `runUp`):

```go
if len(upOptions.attach) != 0 {
	// services are passed explicitly with --attach, verify they're valid and then use them as-is
	attachSet = utils.NewSet(upOptions.attach...)
	unexpectedSvcs := attachSet.Diff(utils.NewSet(project.ServiceNames()...))
	if len(unexpectedSvcs) != 0 {
		return fmt.Errorf("cannot attach to services not included in up: %s", strings.Join(unexpectedSvcs.Elements(), ", "))
	}
} else {
	// mark services being launched (and potentially their deps) for attach
	// if they didn't opt-out via Compose YAML
	attachSet = utils.NewSet[string]()
	var dependencyOpt types.DependencyOption = types.IgnoreDependencies
	if upOptions.attachDependencies {
		dependencyOpt = types.IncludeDependencies
	}
	if err := project.ForEachService(services, func(serviceName string, s *types.ServiceConfig) error {
		if s.Attach == nil || *s.Attach {
			attachSet.Add(serviceName)
		}
		return nil
	}, dependencyOpt); err != nil {
		return err
	}
}
// filter out any services that have been explicitly marked for ignore with `--no-attach`
attachSet.RemoveAll(upOptions.noAttach...)
```

- With `--attach`, the list is exactly what you gave, `attach: false` or not; a name that is not in the project fails with `cannot attach to services not included in up`.
- Otherwise, it is the named services (all services if none are named), plus their dependencies with `--attach-dependencies`, minus those with `attach: false`.
- `--no-attach` is removed last, from either list.
- In the source, `--attach` and `--attach-dependencies` together fail with `cannot combine --attach and --attach-dependencies`.

### Attaching to a container that is already running

```console runnable
$ docker compose down >/dev/null 2>&1; docker compose up -d db 2>/dev/null; sleep 1; docker compose up --attach db; echo "exit $?"
 Container att-db-1 Running 
 Container att-web-1 Creating 
 Container att-quiet-1 Creating 
 Container att-quiet-1 Created 
 Container att-web-1 Created 
Attaching to db-1
 Container att-web-1 Starting 
 Container att-quiet-1 Starting 
 Container att-web-1 Started 
 Container att-quiet-1 Started 
db-1  | db exits
db-1 exited with code 0
exit 0
```

`db` was started a second earlier with `-d`, so `up` found it `Running` and left it alone. The only `db` line shown is `db exits`: attaching streams what the container prints **from now on**. `db ready`, printed before, is in `docker compose logs db`, not here.

### `--no-log-prefix`, `--timestamps` and `--no-color`

```console runnable
$ docker compose down >/dev/null 2>&1; docker compose up --no-log-prefix web 2>/dev/null; echo "exit $?"
Attaching to web-1
web started
web done
web-1 exited with code 0
exit 0
$ docker compose down >/dev/null 2>&1; docker compose up --timestamps web 2>/dev/null; echo "exit $?"
Attaching to web-1
web-1  | 2026-09-30T03:50:07.136967758Z web started
web-1  | 2026-09-30T03:50:08.137839884Z web done
web-1 exited with code 0
exit 0
$ docker compose down >/dev/null 2>&1; docker compose up --timestamps --no-log-prefix web 2>/dev/null; echo "exit $?"
Attaching to web-1
2026-09-30T03:50:10.507826760Z web started
2026-09-30T03:50:11.510734844Z web done
web-1 exited with code 0
exit 0
$ docker compose logs --timestamps web
web-1  | 2026-09-30T03:50:10.507777760Z web started
web-1  | 2026-09-30T03:50:11.510480094Z web done
```

- **`--no-log-prefix`** drops `web-1  | `. The `Attaching to` and `exited with code` lines stay.
- **`--timestamps`** adds an RFC 3339 time with nanoseconds, in UTC (`Z`), after the prefix.
- The last two commands show the same two lines. `up --timestamps` printed `03:50:10.507826760`, `logs --timestamps` printed `03:50:10.507777760`: 49 microseconds earlier. `logs` shows the time the daemon recorded the line; `up` shows the time Compose received it (`time.Now()` in the source's log formatter, `cmd/formatter/logs.go`). They are close, not equal.

On a terminal, the prefix is coloured. `script -q -c '…' /dev/null` runs a command on a pseudo-terminal, and `cat -v` shows the codes:

```console runnable
$ docker compose down >/dev/null 2>&1; script -q -c 'docker compose up web 2>/dev/null' /dev/null | cat -v
Attaching to web-1^M
^[[36mweb-1  | ^[[0mweb started^M
^[[36mweb-1  | ^[[0mweb done^M
^[[36m^M^[[Kweb-1 exited with code 0^M
^[[0m$ docker compose down >/dev/null 2>&1; script -q -c 'docker compose up --no-color web 2>/dev/null' /dev/null | cat -v
Attaching to web-1^M
web-1  | web started^M
web-1  | web done^M
^M^[[Kweb-1 exited with code 0^M
```

- `^[[36m` is cyan, `^[[0m` resets. Each service gets its own colour.
- `^M` is the carriage return a terminal adds at the end of each line.
- The last line of the first run ends with `^[[0m`, and the next prompt (`$ docker compose …`) is printed right after it, on the same line.
- **`--no-color`** removes the colour codes but not the `^M^[[K` before `exited with code`.

```quiz
id: attach-return
question: "In a project where `web` depends on `db`, you run `docker compose up web` (no `-d`). `web` exits with code 0 after a minute. What happens?"
options:
  - text: "`up` returns with status 0, and `db` keeps running"
    correct: true
  - "`up` stops `db`, then returns with status 0"
  - "`up` keeps running until `db` exits too"
  - "`up` returns with status 0, and `db` was never started"
explain: "`up` starts the dependencies, attaches to the named services, and returns when they have exited. It only stops the other containers when you interrupt it."
```

```quiz
id: attach-false-flag
question: "A service has `attach: false`. Which command shows its output while `up` runs?"
options:
  - text: "`docker compose up --attach worker` (with the service named `worker`)"
    correct: true
  - "`docker compose up --attach-dependencies`"
  - "`docker compose up worker`"
  - "None: `attach: false` services are never shown by `up`"
explain: "`--attach` replaces the list and ignores `attach: false`. Naming the service, or `--attach-dependencies`, still filters out services with `attach: false`."
```

## When an attached `up` returns, and its exit status

The project `/root/lab/m08/ud/abort`:

```console runnable
$ cat compose.yaml
services:
  job:
    image: busybox:1.37
    command: ["sh", "-c", "echo job working; sleep 1; exit ${CODE:-3}"]
  web:
    image: busybox:1.37
    command: ["sh", "-c", "trap 'echo web got TERM; exit 0' TERM; echo web up; while true; do sleep 1; done"]
```

- `job` works for a second and exits with `$CODE`, 3 unless the shell running `docker compose` sets `CODE` (the `${CODE:-3}` is filled in by Compose from the shell's environment).
- `web` runs forever. `trap … TERM` makes it print `web got TERM` and exit 0 when it receives SIGTERM, the signal `docker stop` sends first.

### Without any flag

`up` waits for **all** attached containers. When `job` exits, `web` still runs, so `up` goes on. Here a script sends SIGINT (what Ctrl-C sends) after 4 seconds:

```console runnable
$ docker compose up 2>/dev/null & pid=$!; sleep 4; kill -INT $pid; wait $pid; echo "exit $?"; docker compose ps -a --format "{{.Service}} {{.State}} {{.Status}}"
Attaching to job-1, web-1
job-1  | job working
web-1  | web up
job-1 exited with code 3
exit 130
job exited Exited (3) 3 seconds ago
web exited Exited (0) Less than a second ago
```

- `job-1 exited with code 3` did not end `up`.
- The interrupt stopped `web` (exited 0), and `up` returned **130**. The reference says: "If the process is interrupted using `SIGINT` (ctrl + C) or `SIGTERM`, the containers are stopped, and the exit code is `0`." The containers are stopped, but the status is 130: 128 + 2, the number of SIGINT, the usual status of a program ended by Ctrl-C. A script that runs `docker compose up` and checks for 0 treats every Ctrl-C as a failure.
- `web got TERM` is not shown: the interrupt also ends the log stream, so what containers print while they stop is lost. `docker compose logs web` still has it.

### `--abort-on-container-exit`

```console runnable
$ docker compose down >/dev/null 2>&1; docker compose up --abort-on-container-exit; echo "exit $?"
 Network abort_default Creating 
 Network abort_default Creating 
 Network abort_default Created 
 Network abort_default Created 
 Container abort-web-1 Creating 
 Container abort-job-1 Creating 
 Container abort-web-1 Created 
 Container abort-job-1 Created 
Attaching to job-1, web-1
 Container abort-job-1 Starting 
 Container abort-web-1 Starting 
job-1  | job working
 Container abort-job-1 Started 
web-1  | web up
 Container abort-web-1 Started 
job-1 exited with code 3
 Compose Stopping Aborting on container exit...
 Container abort-web-1 Stopping 
 Container abort-job-1 Stopping 
 Container abort-job-1 Stopped 
web-1  | web got TERM
 Container abort-web-1 Stopped 
web-1 exited with code 0

exit 3
$ docker compose ps -a --format "{{.Service}} {{.State}} {{.Status}}"
job exited Exited (3) 1 second ago
web exited Exited (0) Less than a second ago
```

- **` Compose Stopping Aborting on container exit...`**: a progress event from Compose itself (the resource is `Compose`, the status `Stopping`), printed when the first container exits.
- Compose then stops every container. This time `web got TERM` is shown: the logs keep streaming while Compose stops the containers itself.
- The status is **3**, the exit code of the first container that exited, `job`.

`--abort-on-container-failure` does the same, but only for a container that exits with a code other than 0:

```console runnable
$ docker compose down >/dev/null 2>&1; CODE=0 docker compose up --abort-on-container-failure 2>/dev/null & pid=$!; sleep 4; kill -INT $pid; wait $pid; echo "exit $?"
Attaching to job-1, web-1
job-1  | job working
web-1  | web up
job-1 exited with code 0
exit 130
$ docker compose down >/dev/null 2>&1; docker compose up --abort-on-container-failure 2>/dev/null; echo "exit $?"
Attaching to job-1, web-1
web-1  | web up
job-1  | job working
job-1 exited with code 3
web-1  | web got TERM
web-1 exited with code 0
exit 3
```

With `CODE=0`, `job` exiting did nothing, and only the SIGINT after 4 seconds ended `up` (130). With the default `CODE` of 3, `up` stopped everything and returned 3.

### `--exit-code-from`

`--exit-code-from SERVICE` returns the exit code of that service's container, and turns on `--abort-on-container-exit`:

```console runnable
$ docker compose down >/dev/null 2>&1; docker compose up --exit-code-from job 2>/dev/null; echo "exit $?"
Attaching to job-1, web-1
web-1  | web up
job-1  | job working
job-1 exited with code 3
web-1  | web got TERM
web-1 exited with code 0
exit 3
$ docker compose down >/dev/null 2>&1; docker compose up --exit-code-from web 2>/dev/null; echo "exit $?"
Attaching to job-1, web-1
web-1  | web up
job-1  | job working
job-1 exited with code 3
web-1  | web got TERM
web-1 exited with code 0
exit 0
$ docker compose down >/dev/null 2>&1; CODE=0 docker compose up --exit-code-from job 2>/dev/null; echo "exit $?"
Attaching to job-1, web-1
job-1  | job working
web-1  | web up
job-1 exited with code 0
web-1  | web got TERM
web-1 exited with code 0
exit 0
$ docker compose up --exit-code-from nope; echo "exit $?"
no such service: nope: not found
exit 1
```

- `--exit-code-from web`: `job` failed and aborted the run, but the status is `web`'s, 0, because `web` exited cleanly when it was stopped. `--exit-code-from` names whose status you get, not which exit ends the run.
- This is the usual way to run tests in CI: `docker compose up --exit-code-from tests`. The run ends when any container exits, and the status is the tests'.

The flags that cannot be combined:

```console runnable
$ docker compose up --abort-on-container-exit --abort-on-container-failure; echo "exit $?"
--abort-on-container-failure cannot be combined with --abort-on-container-exit
exit 1
$ docker compose up -d --abort-on-container-exit; echo "exit $?"
--detach cannot be combined with --abort-on-container-exit, --abort-on-container-failure, --attach, --attach-dependencies or --watch
exit 1
$ docker compose up -d --exit-code-from job; echo "exit $?"
--detach cannot be combined with --abort-on-container-exit, --abort-on-container-failure, --attach, --attach-dependencies or --watch
exit 1
```

`-d --exit-code-from` fails with the `--abort-on-container-exit` message even though you did not type it: `--exit-code-from` turned it on first. From the source (`validateFlags`):

```go
if up.exitCodeFrom != "" && !up.cascadeFail {
	up.cascadeStop = true
}
if up.cascadeStop && up.cascadeFail {
	return fmt.Errorf("--abort-on-container-failure cannot be combined with --abort-on-container-exit")
}
```

(`cascadeStop` is `--abort-on-container-exit`, `cascadeFail` is `--abort-on-container-failure`. `--exit-code-from` with `--abort-on-container-failure` is allowed: the run then ends on the first failure only.)

### Which containers the abort flags watch

The abort flags do not watch every container, only the ones `up` watches:

```console runnable
$ docker compose down >/dev/null 2>&1; docker compose up --abort-on-container-exit --no-attach job 2>/dev/null & pid=$!; sleep 4; kill -INT $pid; wait $pid; echo "exit $?"
Attaching to web-1
web-1  | web up
exit 130
$ docker compose down >/dev/null 2>&1; docker compose up --abort-on-container-exit web 2>/dev/null & pid=$!; sleep 3; docker compose up -d job 2>/dev/null; sleep 3; kill -INT $pid; wait $pid; echo "exit $?"
Attaching to web-1
web-1  | web up
exit 130
```

- With `--no-attach job`, `job` still ran and exited 3 after a second, but `up` did not abort; only the SIGINT ended it.
- In the second command, `up … web` runs only `web`. A second command starts `job`, which exits 3; the first `up` ignores it.

From the source (`pkg/compose/up.go`):

```go
monitor := newMonitor(s.apiClient(), project.Name)
if len(options.Start.Services) > 0 {
	monitor.withServices(options.Start.Services)
} else {
	// Start.AttachTo have been already curated with only the services to monitor
	monitor.withServices(options.Start.AttachTo)
}
monitor.withListener(u.printer.HandleEvent)

if options.Start.OnExit != api.CascadeIgnore {
	monitor.withListener(u.stopOnFirstExit())
}
if options.Start.ExitCodeFrom != "" {
	monitor.withListener(u.captureExitCodeFrom())
}
```

The monitor watches the services named on the command line; with none named, it watches the attached ones. The two listeners:

```go
func (u *upSession) stopOnFirstExit() api.ContainerEventListener {
	once := true
	return func(event api.ContainerEvent) {
		if !once || event.Type != api.ContainerEventExited {
			return
		}
		if u.options.Start.OnExit == api.CascadeFail && event.ExitCode == 0 {
			return
		}
		once = false
		u.exitCode = event.ExitCode
		u.events.On(newEvent(api.ResourceCompose, api.Working, api.StatusStopping, "Aborting on container exit..."))
		u.stopApplication()
	}
}

func (u *upSession) captureExitCodeFrom() api.ContainerEventListener {
	once := true
	return func(event api.ContainerEvent) {
		if once && event.Type == api.ContainerEventExited && event.Service == u.options.Start.ExitCodeFrom {
			u.exitCode = event.ExitCode
			once = false
		}
	}
}
```

- `stopOnFirstExit` reacts once: it records the first exit code (skipping 0 for `--abort-on-container-failure`), prints `Aborting on container exit...` and stops the project.
- `captureExitCodeFrom` overwrites that code with the first exit code of the chosen service.

```quiz
id: exit-code-from
question: "`tests` exits with 1 and `api` exits with 0 when stopped. What does `docker compose up --exit-code-from api` return?"
options:
  - text: "0: the run ends when `tests` exits, and the status is `api`'s"
    correct: true
  - "1: the first container to exit decides the status"
  - "It keeps running: only `api` exiting ends the run"
  - "130: the containers were stopped"
explain: "`--exit-code-from` turns on `--abort-on-container-exit`, so the first exit ends the run, then returns the named service's own exit code."
```

```quiz
id: sigint-status
question: "A script runs `docker compose up` in the foreground, and the user presses Ctrl-C. What exit status does the script see?"
options:
  - text: "130"
    correct: true
  - "0, as the reference says"
  - "1"
  - "The exit code of the last container stopped"
explain: "Compose ends with status 130 (128 + SIGINT) after stopping the containers. The reference's claim of 0 is wrong in v5.5.1."
```

## Ctrl-C: the first press and the second

The project `/root/lab/m08/ud/slow` has two containers that are slow to stop:

```console runnable
$ cat compose.yaml
services:
  stubborn:
    image: busybox:1.37
    command: ["sleep", "infinity"]
  graceful:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    stop_grace_period: 2s
```

- `sleep` runs as PID 1 in the container. PID 1 gets no default signal handlers from the kernel, so SIGTERM does nothing to it. Stopping it means waiting for the stop timeout, then SIGKILL, and an exit code of 137 (128 + 9).
- `stubborn` has the default timeout, 10 seconds. `graceful` sets `stop_grace_period: 2s`.

A real Ctrl-C needs a terminal. `/root/ptykeys.py` is a small Python script used only to capture this lesson: it runs a command on a pseudo-terminal of 24 × 100, types keys at given times, prints everything the command wrote, and adds `[ptykeys: …]` lines saying what it typed and when the command ended (`python3 /root/ptykeys.py '<command>' <limit> <seconds>:<key> …`, where `^C` is Ctrl-C). On your own machine, run `docker compose up` in a terminal and press Ctrl-C.

### The menu off: the second Ctrl-C does nothing

With `COMPOSE_MENU=0` and `--progress plain`, one Ctrl-C after 4 seconds:

```console runnable
$ python3 /root/ptykeys.py 'COMPOSE_MENU=0 docker compose --progress plain up' 30 4:^C | tr -d '\r'
 Network slow_default Creating 
 Network slow_default Creating 
 Network slow_default Created 
 Network slow_default Created 
 Container slow-stubborn-1 Creating 
 Container slow-graceful-1 Creating 
 Container slow-graceful-1 Created 
 Container slow-stubborn-1 Created 
Attaching to graceful-1, stubborn-1
 Container slow-stubborn-1 Starting 
 Container slow-graceful-1 Starting 
 Container slow-stubborn-1 Started 
 Container slow-graceful-1 Started 

[ptykeys: typed ^C at 4.1 s]
^C Compose Stopping Gracefully Stopping... press Ctrl+C again to force
 Container slow-graceful-1 Stopping 
 Container slow-stubborn-1 Stopping 
 Container slow-graceful-1 Stopped 
 Container slow-stubborn-1 Stopped 


[ptykeys: exit status 130 at 14.2 s]
$ docker compose ps -a --format "{{.Service}} {{.Status}}"
graceful Exited (137) 8 seconds ago
stubborn Exited (137) Less than a second ago
```

- `^C` is the terminal echoing the key.
- **`Gracefully Stopping... press Ctrl+C again to force`**: Compose stops every container, as `docker compose stop` would: SIGTERM, then SIGKILL after the timeout.
- `graceful` was killed after 2 seconds and `stubborn` after 10; `up` returned at 14.2 s, 10.1 s after the Ctrl-C, with status 130.

The message says a second Ctrl-C forces the stop. With the menu off, it does not:

```console runnable
$ docker compose down -t 0 >/dev/null 2>&1; python3 /root/ptykeys.py 'COMPOSE_MENU=0 docker compose --progress plain up' 30 4:^C 5:^C | tr -d '\r'
 Network slow_default Creating 
 Network slow_default Creating 
 Network slow_default Created 
 Network slow_default Created 
 Container slow-stubborn-1 Creating 
 Container slow-graceful-1 Creating 
 Container slow-stubborn-1 Created 
 Container slow-graceful-1 Created 
Attaching to graceful-1, stubborn-1
 Container slow-graceful-1 Starting 
 Container slow-stubborn-1 Starting 
 Container slow-graceful-1 Started 
 Container slow-stubborn-1 Started 

[ptykeys: typed ^C at 4.1 s]
^C Compose Stopping Gracefully Stopping... press Ctrl+C again to force
 Container slow-stubborn-1 Stopping 
 Container slow-graceful-1 Stopping 

[ptykeys: typed ^C at 5.0 s]
^C Container slow-graceful-1 Stopped 
 Container slow-stubborn-1 Stopped 


[ptykeys: exit status 130 at 14.2 s]
$ docker compose ps -a --format "{{.Service}} {{.Status}}"
graceful Exited (137) 8 seconds ago
stubborn Exited (137) Less than a second ago
```

The second Ctrl-C at 5.0 s changed nothing: `up` still ended at 14.2 s. The same happens with the normal display and `--menu=false`:

```console runnable
$ docker compose down -t 0 >/dev/null 2>&1; python3 /root/ptykeys.py 'docker compose up --menu=false' 30 4:^C 5:^C | tr -d '\r' | sed 's/\x1b\[[0-9;?]*[A-Za-z]//g; s/\x1b[78]//g' | grep -v '^\s*$' | tail -9
Attaching to graceful-1, stubborn-1
[ptykeys: typed ^C at 4.0 s]
^CGracefully Stopping... press Ctrl+C again to force
Container slow-stubborn-1 Stopping 
Container slow-graceful-1 Stopping 
[ptykeys: typed ^C at 5.1 s]
^CContainer slow-graceful-1 Stopped 
Container slow-stubborn-1 Stopped 
[ptykeys: exit status 130 at 14.2 s]
```

(The `sed` removes the terminal display's cursor codes, and `grep -v` its empty lines.)

### The menu on: the second Ctrl-C kills

With the menu on, the default on a terminal:

```console runnable
$ docker compose down -t 0 >/dev/null 2>&1; python3 /root/ptykeys.py 'docker compose up' 30 4:^C 5:^C | tr -d '\r' | sed 's/\x1b\[[0-9;?]*[A-Za-z]//g; s/\x1b[78]//g' | grep -v '^\s*$' | tail -12
[ptykeys: typed ^C at 4.1 s]
Gracefully Stopping... press Ctrl+C again to force
Container slow-stubborn-1 Stopping 
Container slow-graceful-1 Stopping 
[ptykeys: typed ^C at 5.0 s]
^CContainer slow-graceful-1 Killing 
Container slow-stubborn-1 Killing 
Container slow-stubborn-1 Killed 
Container slow-stubborn-1 Stopped 
Container slow-graceful-1 Killed 
Container slow-graceful-1 Stopped 
[ptykeys: exit status 130 at 5.1 s]
```

The second Ctrl-C sent SIGKILL to both containers (`Killing`, `Killed`), and `up` returned at 5.1 s instead of 14.2.

Why the two differ, from the source (`pkg/compose/up.go`, `runEventLoop`):

```go
for {
	select {
	case <-u.globalCtx.Done():
		if u.watcher != nil {
			return u.watcher.Stop()
		}
		return nil
	case <-ctx.Done():
		if first {
			gracefulTeardown()
		}
	case <-u.signalChan:
		if first {
			_ = keyboard.Close()
			gracefulTeardown()
			break
		}
		u.killApplication()
		return nil
	case event := <-kEvents:
		u.menu.HandleKeyEvents(u.globalCtx, event, u.project, u.options)
	}
}
```

- `gracefulTeardown` prints `Gracefully Stopping...` and stops the project; `killApplication` kills it.
- With the menu off, Ctrl-C is a real SIGINT. Compose's command wrapper also catches it and cancels the command's context `ctx`. `globalCtx` is made from `ctx`, so it is cancelled too, and the loop returns through its first `case`. Nothing reads the second Ctrl-C any more; the stop that already started runs to the end.
- With the menu on, the terminal is in raw mode: Ctrl-C is not turned into SIGINT but read as a key. The menu passes it into `signalChan`, the loop keeps running, and the second one reaches `u.killApplication()`.

When the menu is on: stdout **and stdin** must be terminals, and the display must not be `plain`. Tested with the key `d` (Detach), which only the menu understands:

```console runnable
$ python3 /root/ptykeys.py 'docker compose up web' 8 4:d | tail -1
[ptykeys: exit status 0 at 4.0 s]
$ python3 /root/ptykeys.py 'docker compose --progress plain up web' 8 4:d | tail -1
[ptykeys: exit status -9 at 8.1 s]
$ python3 /root/ptykeys.py 'docker compose up web < /dev/null' 8 4:d | tail -1
[ptykeys: exit status -9 at 8.1 s]
```

(Run in `/root/lab/m08/ud/ssr`, a project whose `web` sleeps forever.) The first `d` detached at once, exit 0. With `--progress plain`, or with stdin from `/dev/null`, `d` was an ordinary key and `up` ran until ptykeys killed it at 8 seconds (`-9`).

### `-t` does not apply to Ctrl-C

The help says `-t` is the "timeout in seconds for container shutdown when attached". It is not used for Ctrl-C:

```console runnable
$ docker compose down -t 0 >/dev/null 2>&1; python3 /root/ptykeys.py 'COMPOSE_MENU=0 docker compose --progress plain up -t 1' 30 4:^C | tr -d '\r' | grep -v 'Creat\|Start\|Network'
Attaching to graceful-1, stubborn-1

[ptykeys: typed ^C at 4.0 s]
^C Compose Stopping Gracefully Stopping... press Ctrl+C again to force
 Container slow-graceful-1 Stopping 
 Container slow-stubborn-1 Stopping 
 Container slow-graceful-1 Stopped 
 Container slow-stubborn-1 Stopped 


[ptykeys: exit status 130 at 14.2 s]
```

Still 10 seconds, not 1. The stop that Ctrl-C starts passes no timeout (`pkg/compose/up.go`):

```go
func (u *upSession) stopApplication() {
	u.eg.Go(func() error {
		err := u.stop(context.WithoutCancel(u.globalCtx), u.project.Name, api.StopOptions{
			Services: u.options.Create.Services,
			Project:  u.project,
		}, u.printer.HandleEvent)
		u.appendErr(err)
		return nil
	})
}
```

With no timeout, the daemon uses each container's own, stored at creation:

```console runnable
$ docker inspect -f "{{.Name}} StopTimeout={{.Config.StopTimeout}} StopSignal={{.Config.StopSignal}}" slow-stubborn-1 slow-graceful-1
/slow-stubborn-1 StopTimeout=<nil> StopSignal=
/slow-graceful-1 StopTimeout=2 StopSignal=
```

- `StopTimeout=<nil>`: none set, so the daemon's default, 10 seconds.
- `StopTimeout=2`: from `stop_grace_period: 2s`.
- `StopSignal=` is empty: SIGTERM, the default. `stop_signal` in the Compose file sets it.

To make Ctrl-C faster, set `stop_grace_period` in the file. `-t` works for the other case in its help line, containers that are already running when `up` recreates them (the recreate section below).

### Signals from a script

Without a terminal, a signal sent to `docker compose` goes to the `docker` command, which runs Compose as a separate process, the **plugin**:

```console runnable
$ docker compose down -t 0 >/dev/null 2>&1; docker compose up >/dev/null 2>&1 & pid=$!; sleep 3; ps -o pid,ppid,args | grep "[c]ompose up"; kill -INT $pid; sleep 1; kill -INT $pid; sleep 1; kill -INT $pid; wait $pid; echo "exit $?"; sleep 1; ps -o pid,args | grep "[c]ompose up"; docker compose ps -a --format "{{.Service}} {{.Status}}"
…
11898 11859 docker compose up
11914 11898 /usr/local/libexec/docker/cli-plugins/docker-compose compose up
exit 1
…
graceful Exited (137) 1 second ago
stubborn Up 5 seconds
```

(The `…` lines are the shell running this command line, which `grep` also matched.)

- `docker compose up` (PID 11898) started `/usr/local/libexec/docker/cli-plugins/docker-compose compose up` (PID 11914). `$pid` is the first one.
- Three SIGINTs, one second apart, made `docker` exit with status 1, and **`stubborn` was left running**: `Up 5 seconds`.

With the output shown:

```console runnable
$ docker compose down -t 0 >/dev/null 2>&1; docker compose up 2>&1 & pid=$!; sleep 3; kill -INT $pid; sleep 1; kill -INT $pid; sleep 1; kill -INT $pid; wait $pid; echo "exit $?"
 Network slow_default Creating 
 Network slow_default Creating 
 Network slow_default Created 
 Network slow_default Created 
 Container slow-stubborn-1 Creating 
 Container slow-graceful-1 Creating 
 Container slow-graceful-1 Created 
 Container slow-stubborn-1 Created 
Attaching to graceful-1, stubborn-1
 Container slow-stubborn-1 Starting 
 Container slow-graceful-1 Starting 
 Container slow-stubborn-1 Started 
 Container slow-graceful-1 Started 
 Compose Stopping Gracefully Stopping... press Ctrl+C again to force
 Container slow-stubborn-1 Stopping 
 Container slow-graceful-1 Stopping 
got 3 SIGTERM/SIGINTs, forcefully exiting
exit 1
```

From the Docker CLI's source (`cmd/docker/docker.go`), which runs every plugin:

```go
const exitLimit = 2

tryTerminatePlugin := func(force bool) {
	// If stdin is a TTY, the kernel will forward
	// signals to the subprocess because the shared
	// pgid makes the TTY a controlling terminal.
	//
	// The plugin should have its own copy of this
	// termination logic, and exit after 3 retries
	// on its own.
	if dockerCli.Out().IsTerminal() {
		return
	}

	// Terminate the plugin server, which closes
	// all connections with plugin subprocesses,
	// and signal them to exit.
	//
	// Repeated invocations result in EINVAL or EBADF,
	// but that is fine for our purposes.
	if srv != nil {
		_ = srv.Close()
	}

	// force the process to terminate if it hasn't already
	if force {
		…
		close(forceExitCh)
		_ = plugincmd.Process.Kill()
	}
}

go func() {
	retries := 0
	// catch the first signal through context cancellation
	<-ctx.Done()
	tryTerminatePlugin(false)

	// register subsequent signals
	signals := make(chan os.Signal, exitLimit)
	signal.Notify(signals, platformsignals.TerminationSignals...)

	force := false
	for range signals {
		retries++
		// If we're still running after 3 interruptions
		// (SIGINT/SIGTERM), send a SIGKILL to the plugin as a
		// final attempt to terminate, and exit.
		if retries >= exitLimit {
			force = true
		}
		tryTerminatePlugin(force)
		…
	}
}()
```

- When stdout is a terminal (the code checks stdout, although the comment says stdin), `docker` does nothing: Ctrl-C reaches both processes directly, because they share the terminal's process group.
- Otherwise, the first signal closes the socket between `docker` and Compose, and Compose treats that as its own interruption: the graceful stop.
- The second signal does nothing more. The third SIGKILLs Compose, prints `got 3 SIGTERM/SIGINTs, forcefully exiting` and exits 1. Compose dies in the middle of its stop, so containers that were still stopping keep running.

Two signals, or SIGTERM instead of SIGINT:

```console runnable
$ docker compose down >/dev/null 2>&1; docker compose up 2>&1 & pid=$!; sleep 3; t0=$EPOCHREALTIME; kill -INT $pid; sleep 1; kill -INT $pid; wait $pid; echo "exit $? after $(echo "$EPOCHREALTIME - $t0" | bc) s"; docker compose ps -a --format "{{.Service}} {{.Status}}"
 Network slow_default Creating 
 Network slow_default Creating 
 Network slow_default Created 
 Network slow_default Created 
 Container slow-stubborn-1 Creating 
 Container slow-graceful-1 Creating 
 Container slow-graceful-1 Created 
 Container slow-stubborn-1 Created 
Attaching to graceful-1, stubborn-1
 Container slow-stubborn-1 Starting 
 Container slow-graceful-1 Starting 
 Container slow-stubborn-1 Started 
 Container slow-graceful-1 Started 
 Compose Stopping Gracefully Stopping... press Ctrl+C again to force
 Container slow-stubborn-1 Stopping 
 Container slow-graceful-1 Stopping 
 Container slow-graceful-1 Stopped 
 Container slow-stubborn-1 Stopped 

exit 130 after 10.143070 s
graceful Exited (137) 8 seconds ago
stubborn Exited (137) Less than a second ago
$ docker compose down >/dev/null 2>&1; docker compose up 2>/dev/null & pid=$!; sleep 3; kill -TERM $pid; wait $pid; echo "exit $?"
Attaching to graceful-1, stubborn-1
exit 130
```

- Two signals: the second did nothing, and the full graceful stop ran, 10.1 s, status 130.
- SIGTERM is treated like SIGINT, with the same status 130.
- `$EPOCHREALTIME` is bash's current time in seconds with microseconds; `bc` subtracts.

In a CI job that cancels a step by signalling it, give the containers a short `stop_grace_period`, or run `docker compose down -t 1` in the cleanup step, rather than relying on repeated signals.

```quiz
id: second-ctrlc
question: "`docker compose up --menu=false` runs in a terminal. You press Ctrl-C, then Ctrl-C again one second later. A container takes 10 seconds to stop. What happens?"
options:
  - text: "The second Ctrl-C is ignored; `up` returns about 10 seconds after the first, with status 130"
    correct: true
  - "The second Ctrl-C kills the containers and `up` returns at once"
  - "The second Ctrl-C makes `up` exit at once and leaves the container running"
  - "`up` returns 0 after 10 seconds"
explain: "With the menu off, the first Ctrl-C is a real SIGINT that cancels Compose's context, and the event loop that would handle a second one returns. With the menu on, Ctrl-C is read as a key and the second one kills."
```

```quiz
id: ctrlc-timeout
question: "How do you make Ctrl-C on an attached `up` stop a service in 2 seconds instead of 10?"
options:
  - text: "Set `stop_grace_period: 2s` on the service"
    correct: true
  - "Run `docker compose up -t 2`"
  - "Press Ctrl-C twice with `--menu=false`"
  - "Set `COMPOSE_TIMEOUT=2`"
explain: "The stop started by Ctrl-C passes no timeout, so the daemon uses the container's own stop timeout, which comes from `stop_grace_period`. `-t` is ignored there."
```

## `--wait`: detached, once everything is ready

`--wait` starts the project in the background, like `-d`, but returns only when every service is running, or healthy if it has a healthcheck. The project `/root/lab/m08/ud/wait`:

```console runnable
$ cat compose.yaml
services:
  api:
    image: busybox:1.37
    command: ["sh", "-c", "sleep ${READY_AFTER:-3}; touch /tmp/ready; sleep infinity"]
    init: true
    healthcheck:
      test: ["CMD", "test", "-f", "/tmp/ready"]
      interval: 1s
      retries: 30
  migrate:
    image: busybox:1.37
    command: ["sh", "-c", "sleep 1; echo migrated"]
  app:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    init: true
    depends_on:
      migrate:
        condition: service_completed_successfully
```

- `api` creates `/tmp/ready` after `READY_AFTER` seconds (3 by default); its healthcheck tests for that file every second.
- `migrate` is a one-shot job: it prints and exits 0.
- `app` starts only after `migrate` has completed successfully.

```console runnable
$ t0=$EPOCHREALTIME; docker compose up --wait; echo "exit $? after $(echo "$EPOCHREALTIME - $t0" | bc) s"
 Network wait_default Creating 
 Network wait_default Creating 
 Network wait_default Created 
 Network wait_default Created 
 Container wait-migrate-1 Creating 
 Container wait-api-1 Creating 
 Container wait-api-1 Created 
 Container wait-migrate-1 Created 
 Container wait-app-1 Creating 
 Container wait-app-1 Created 
 Container wait-api-1 Starting 
 Container wait-migrate-1 Starting 
 Container wait-api-1 Started 
 Container wait-migrate-1 Started 
 Container wait-migrate-1 Waiting 
 Container wait-migrate-1 Exited 
 Container wait-app-1 Starting 
 Container wait-app-1 Started 
 Container wait-api-1 Waiting 
 Container wait-migrate-1 Waiting 
 Container wait-app-1 Waiting 
 Container wait-app-1 Healthy 
 Container wait-migrate-1 Exited 
 Container wait-api-1 Healthy 
exit 0 after 3.283004 s
$ docker compose ps -a --format "{{.Service}} {{.Status}}"
api Up 3 seconds (healthy)
app Up 1 second
migrate Exited (0) 2 seconds ago
```

- The first **`wait-migrate-1 Waiting`** and **`Exited`** are the start phase: `app` waits for `migrate` to complete.
- The second group, from `wait-api-1 Waiting`, is `--wait` itself: one `Waiting` per service, then one result each.
- **`wait-app-1 Healthy`**: `app` has no healthcheck; for `--wait`, running counts as ready, and Compose prints `Healthy` anyway.
- **`wait-migrate-1 Exited`**: accepted, because another service depends on `migrate` with `service_completed_successfully`.
- `api` became healthy after about 3 seconds, and `up` returned 0 after 3.28 s. The containers keep running.

What each service must reach, from the source (`pkg/compose/start.go`):

```go
func getDependencyCondition(service types.ServiceConfig, project *types.Project) string {
	for _, services := range project.Services {
		for dependencyService, dependencyConfig := range services.DependsOn {
			if dependencyService == service.Name && dependencyConfig.Condition == types.ServiceConditionCompletedSuccessfully {
				return types.ServiceConditionCompletedSuccessfully
			}
		}
	}
	return ServiceConditionRunningOrHealthy
}
```

A service that some other service depends on with `service_completed_successfully` must exit 0; every other service must be running, or healthy if it has a healthcheck.

### `--wait-timeout`

```console runnable
$ docker compose down >/dev/null 2>&1; READY_AFTER=6 docker compose up --wait --wait-timeout 2; echo "exit $?"; docker compose ps -a --format "{{.Service}} {{.Status}}"
 Network wait_default Creating 
 Network wait_default Creating 
 Network wait_default Created 
 Network wait_default Created 
 Container wait-migrate-1 Creating 
 Container wait-api-1 Creating 
 Container wait-migrate-1 Created 
 Container wait-app-1 Creating 
 Container wait-api-1 Created 
 Container wait-app-1 Created 
 Container wait-api-1 Starting 
 Container wait-migrate-1 Starting 
 Container wait-api-1 Started 
 Container wait-migrate-1 Started 
 Container wait-migrate-1 Waiting 
 Container wait-migrate-1 Exited 
 Container wait-app-1 Starting 
 Container wait-app-1 Started 
 Container wait-app-1 Waiting 
 Container wait-api-1 Waiting 
 Container wait-migrate-1 Waiting 
 Container wait-migrate-1 Exited 
 Container wait-app-1 Healthy 
application not healthy after 2s
exit 1
api Up 3 seconds (health: starting)
app Up 2 seconds
migrate Exited (0) 2 seconds ago
$ docker compose up --wait --wait-timeout -1; echo "exit $?"
--wait-timeout must be a non-negative integer
exit 1
```

- `api` needs 6 seconds; after 2, `up` gave up with `application not healthy after 2s` and status 1.
- The containers were **not** stopped: `api` still runs, `(health: starting)`. A CI step that fails on the timeout must clean up with `down` itself.
- Without `--wait-timeout`, or with 0, `--wait` has no limit.

Run again with the default `READY_AFTER`:

```console runnable
$ t0=$EPOCHREALTIME; docker compose up --wait; echo "exit $? after $(echo "$EPOCHREALTIME - $t0" | bc) s"
 Container wait-app-1 Running 
 Container wait-api-1 Recreate 
 Container wait-api-1 Recreated 
 Container wait-api-1 Starting 
 Container wait-migrate-1 Starting 
 Container wait-api-1 Started 
 Container wait-migrate-1 Started 
 Container wait-migrate-1 Waiting 
 Container wait-migrate-1 Exited 
 Container wait-app-1 Waiting 
 Container wait-api-1 Waiting 
 Container wait-migrate-1 Waiting 
 Container wait-app-1 Healthy 
 Container wait-migrate-1 Exited 
 Container wait-api-1 Healthy 
exit 0 after 3.742308 s
```

- `api` was **recreated**: its command now says `sleep 3` instead of `sleep 6`, so its configuration changed (the recreate section explains how Compose sees that).
- `migrate`, which had exited, was **started again**: `up` starts every exited container of the project, so a one-shot job runs again on each `up`.

### What makes `--wait` fail

A one-shot service that nothing depends on:

```console runnable
$ cat oneshot.yaml
services:
  api:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    init: true
  seed:
    image: busybox:1.37
    command: ["sh", "-c", "echo seeded"]
$ docker compose -f oneshot.yaml up --wait; echo "exit $?"
 Network wait_default Creating 
 Network wait_default Creating 
 Network wait_default Created 
 Network wait_default Created 
 Container wait-seed-1 Creating 
 Container wait-api-1 Creating 
 Container wait-api-1 Created 
 Container wait-seed-1 Created 
 Container wait-seed-1 Starting 
 Container wait-api-1 Starting 
 Container wait-seed-1 Started 
 Container wait-api-1 Started 
 Container wait-seed-1 Waiting 
 Container wait-api-1 Waiting 
 Container wait-api-1 Healthy 
container wait-seed-1 exited (0)
exit 1
$ docker compose -f oneshot.yaml ps -a --format "{{.Service}} {{.Status}}"
api Up Less than a second
seed Exited (0) Less than a second ago
$ docker compose -f oneshot.yaml down >/dev/null 2>&1; docker compose -f oneshot.yaml up --wait api; echo "exit $?"
 Network wait_default Creating 
 Network wait_default Creating 
 Network wait_default Created 
 Network wait_default Created 
 Container wait-api-1 Creating 
 Container wait-api-1 Created 
 Container wait-api-1 Starting 
 Container wait-api-1 Started 
 Container wait-api-1 Waiting 
 Container wait-api-1 Healthy 
exit 0
```

- `seed` succeeded (exit 0), but nothing depends on it, so it had to be running, and `--wait` failed with `container wait-seed-1 exited (0)`.
- The fixes: name the services to wait for (`up --wait api`), or make a service depend on the job with `condition: service_completed_successfully`.

An unhealthy service fails as soon as its healthcheck says so, without waiting for the timeout:

```console runnable
$ cat sick.yaml
services:
  api:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    init: true
    healthcheck:
      test: ["CMD", "false"]
      interval: 1s
      retries: 2
$ t0=$EPOCHREALTIME; docker compose -f sick.yaml up --wait; echo "exit $? after $(echo "$EPOCHREALTIME - $t0" | bc) s"
 Network wait_default Creating 
 Network wait_default Creating 
 Network wait_default Created 
 Network wait_default Created 
 Container wait-api-1 Creating 
 Container wait-api-1 Created 
 Container wait-api-1 Starting 
 Container wait-api-1 Started 
 Container wait-api-1 Waiting 
container wait-api-1 is unhealthy
exit 1 after 2.723534 s
```

Two failed checks one second apart made it `unhealthy`, and `up` returned 1 after 2.7 seconds.

A service without a healthcheck that crashes and restarts passes:

```console runnable
$ cat crash.yaml
services:
  api:
    image: busybox:1.37
    command: ["sh", "-c", "sleep 1; exit 1"]
    restart: always
$ docker compose -f crash.yaml up --wait; echo "exit $?"
 Network wait_default Creating 
 Network wait_default Creating 
 Network wait_default Created 
 Network wait_default Created 
 Container wait-api-1 Creating 
 Container wait-api-1 Created 
 Container wait-api-1 Starting 
 Container wait-api-1 Started 
 Container wait-api-1 Waiting 
 Container wait-api-1 Healthy 
exit 0
$ sleep 3; docker compose -f crash.yaml ps -a --format "{{.Service}} {{.Status}}"
api Up 1 second
```

`api` exits 1 every second and `restart: always` starts it again. `--wait` saw it running and returned 0. Only a healthcheck makes `--wait` mean "working".

### Flags `--wait` refuses, and `start --wait`

```console runnable
$ docker compose up --wait --attach api; echo "exit $?"
--wait cannot be combined with --abort-on-container-exit, --attach or --attach-dependencies
exit 1
$ docker compose up --wait --abort-on-container-exit; echo "exit $?"
--wait cannot be combined with --abort-on-container-exit, --attach or --attach-dependencies
exit 1
$ docker compose up --wait --abort-on-container-failure; echo "exit $?"
--wait cannot be combined with --abort-on-container-exit, --abort-on-container-failure, --attach, --attach-dependencies or --watch
exit 1
$ docker compose up --wait --watch; echo "exit $?"
--wait cannot be combined with --abort-on-container-exit, --abort-on-container-failure, --attach, --attach-dependencies or --watch
exit 1
$ docker compose up --wait --no-attach app 2>&1 | tail -2; echo "exit $?"
 Container wait-migrate-1 Exited 
 Container wait-api-1 Healthy 
exit 0
```

Two messages for the same rule, because `validateFlags` checks twice: first the three flags in the short message, then, once `--wait` has turned on `-d`, the full list of flags `-d` refuses. `--no-attach` is accepted and does nothing.

`docker compose start` has `--wait` and `--wait-timeout` too:

```console runnable
$ docker compose stop 2>/dev/null; t0=$EPOCHREALTIME; docker compose start --wait; echo "exit $? after $(echo "$EPOCHREALTIME - $t0" | bc) s"
 Container wait-migrate-1 Starting 
 Container wait-api-1 Starting 
 Container wait-migrate-1 Started 
 Container wait-migrate-1 Waiting 
 Container wait-api-1 Started 
 Container wait-migrate-1 Exited 
 Container wait-app-1 Starting 
 Container wait-app-1 Started 
 Container wait-migrate-1 Waiting 
 Container wait-app-1 Waiting 
 Container wait-api-1 Waiting 
 Container wait-app-1 Healthy 
 Container wait-migrate-1 Exited 
 Container wait-api-1 Healthy 
exit 0 after 2.170557 s
```

`start` starts existing containers only, and here waited 2.2 seconds for `api`'s healthcheck.

```quiz
id: wait-oneshot
question: "A project has `api` and a one-shot `seed` service that exits 0. No service depends on `seed`. What does `docker compose up --wait` do?"
options:
  - text: "Fails with `container …-seed-1 exited (0)` and status 1"
    correct: true
  - "Returns 0 once `api` is running, since `seed` exited 0"
  - "Waits until the timeout, then fails"
  - "Restarts `seed` until it stays running"
explain: "A service must be running or healthy, unless another service depends on it with `service_completed_successfully`, in which case it must exit 0."
```

```quiz
id: wait-timeout-left
question: "`docker compose up --wait --wait-timeout 30` fails with `application not healthy after 30s`. What state is the project in?"
options:
  - text: "The containers are still running; `up` only stopped waiting"
    correct: true
  - "Compose stopped the containers"
  - "Compose removed the containers and networks"
  - "Compose killed the unhealthy containers and left the others running"
explain: "The timeout ends the wait with status 1 and leaves everything as it is. Clean up with `docker compose down` if you need to."
```

## When `up` recreates a container

Running `up` again on a running project does not restart everything. For each container, Compose decides: leave it, start it, or **recreate** it (create a new container from the current configuration and replace the old one). The project `/root/lab/m08/ud/rec`:

```console runnable
$ cat compose.yaml
services:
  db:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    init: true
    environment:
      LEVEL: ${LEVEL:-1}
    volumes:
      - /data
  web:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    init: true
    depends_on:
      db:
        condition: service_started
        restart: true
  side:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    init: true
    depends_on: [db]
$ docker compose up -d 2>&1 | grep -v Network
 Container rec-db-1 Creating 
 Container rec-db-1 Created 
 Container rec-web-1 Creating 
 Container rec-side-1 Creating 
 Container rec-web-1 Created 
 Container rec-side-1 Created 
 Container rec-db-1 Starting 
 Container rec-db-1 Started 
 Container rec-web-1 Starting 
 Container rec-side-1 Starting 
 Container rec-web-1 Started 
 Container rec-side-1 Started 
$ docker compose up -d
 Container rec-web-1 Running 
 Container rec-side-1 Running 
 Container rec-db-1 Running 
```

- `db` takes `LEVEL` from the shell (1 by default) and has an anonymous volume at `/data`.
- `web` depends on `db` with `restart: true`; `side` depends on `db` the plain way.
- The second `up -d` changed nothing: all three are `Running`.

### The config hash

Compose labels each container with a hash of its service's configuration, and `config --hash` computes the same hash from the file:

```console runnable
$ docker inspect -f "{{index .Config.Labels \"com.docker.compose.config-hash\"}}" rec-db-1; docker compose config --hash db
edbb6fd1d82bef98dc4bc89e64081817aeb9be044c6526746ad801a1b0fd080a
db edbb6fd1d82bef98dc4bc89e64081817aeb9be044c6526746ad801a1b0fd080a
$ docker compose exec db sh -c "echo kept > /data/f"
$ docker compose ps -a --format "{{.Service}} {{.ID}}"
db d310d14beb1e
side d574d79171c4
web f4ab070e4c9d
$ LEVEL=2 docker compose config --hash db
db 90d553f8e10c5fdd395eebdcb67913fa63577d708863697932856c6a46857527
```

- The label and `config --hash db` agree: the container matches the file.
- A file `f` is written into `db`'s anonymous volume, to see what happens to it.
- With `LEVEL=2`, the hash is different. That is what `up` compares.

`up` with `LEVEL=2`, with `docker events` recording the container events at the same time:

```console runnable
$ docker events --filter type=container --format "{{.Action}} {{.Actor.Attributes.name}}" > /tmp/ev.txt 2>&1 & e=$!; sleep 0.5; LEVEL=2 docker compose up -d; sleep 1; kill $e; grep -v "exec_\|top\|attach" /tmp/ev.txt
 Container rec-side-1 Running 
 Container rec-web-1 Stopping 
 Container rec-web-1 Stopped 
 Container rec-db-1 Recreate 
 Container rec-db-1 Recreated 
 Container rec-db-1 Starting 
 Container rec-db-1 Started 
 Container rec-web-1 Starting 
 Container rec-web-1 Started 
kill rec-web-1
die rec-web-1
create d310d14beb1e_rec-db-1
kill rec-db-1
die rec-db-1
destroy rec-db-1
rename rec-db-1
start rec-db-1
start rec-web-1
$ docker compose ps -a --format "{{.Service}} {{.ID}}"
db 60e83e702993
side d574d79171c4
web f4ab070e4c9d
$ docker compose exec db cat /data/f
kept
```

The events, in order:

- **`kill rec-web-1`, `die rec-web-1`**: `web` is stopped first, because it depends on `db` with `restart: true`. `kill` is the event for the signal sent by the stop, `die` for the exit.
- **`create d310d14beb1e_rec-db-1`**: the new `db` container, created under a temporary name, the old container's short ID (`d310d14beb1e`) and its name.
- **`kill rec-db-1`, `die rec-db-1`, `destroy rec-db-1`**: the old container is stopped and removed.
- **`rename rec-db-1`**: the new container takes the service's name.
- **`start rec-db-1`, `start rec-web-1`**: `db` starts, then `web` starts again.
- `side` stayed `Running`: a plain `depends_on` does not stop a service when its dependency is recreated.
- `db` has a new ID; `web` and `side` kept theirs, since `web` was only stopped and started.
- `/data/f` is still there: the new container was given the old container's anonymous volume. This is the reference's "(preserving mounted volumes)".

```diagram compose-recreate
When the config hash of db changes, up stops web (restart: true), creates the new db under a temporary name, removes the old one, renames the new one, then starts db and web. side is not touched.
```

### What the hash leaves out, and the other reasons to recreate

From the source (`pkg/compose/hash.go`):

```go
func ServiceHash(o types.ServiceConfig) (string, error) {
	// remove the Build config when generating the service hash
	o.Build = nil
	o.PullPolicy = ""
	o.Scale = nil
	if o.Deploy != nil {
		deploy := *o.Deploy
		deploy.Replicas = nil
		o.Deploy = &deploy
	}
	o.DependsOn = nil
	o.Profiles = nil

	bytes, err := json.Marshal(o)
	if err != nil {
		return "", err
	}
	return digest.SHA256.FromBytes(bytes).Encoded(), nil
}
```

The hash is the SHA-256 of the service's configuration as JSON, without `build`, `pull_policy`, `scale`, `deploy.replicas`, `depends_on` and `profiles`. Changing one of those never recreates a container. For example, adding `web` to `side`'s `depends_on`:

```console runnable
$ sed -i 's/depends_on: \[db\]/depends_on: [db, web]/' compose.yaml; LEVEL=2 docker compose up -d
 Container rec-db-1 Running 
 Container rec-web-1 Running 
 Container rec-side-1 Running 
```

The hash is one of several checks. From `pkg/compose/reconcile.go`:

```go
func (r *reconciler) mustRecreate(expected types.ServiceConfig, expectedHash string, parentRecreated bool, oc ObservedContainer, policy string) bool {
	switch policy {
	case api.RecreateNever:
		return false
	case api.RecreateForce:
		return true
	}
	if parentRecreated {
		return true
	}
	if oc.ConfigHash != expectedHash {
		return true
	}
	if oc.ImageDigest != expected.CustomLabels[api.ImageDigestLabel] {
		return true
	}
	if oc.ImageVolumeDigest != expected.CustomLabels[api.ImageVolumeDigestLabel] {
		return true
	}
	if oc.State == container.StateRunning && r.hasNetworkMismatch(expected, oc) {
		return true
	}
	return r.hasVolumeMismatch(expected, oc)
}
```

A container is recreated when:

- the policy says `never` (no) or `force` (yes): the flags below;
- a service it shares a namespace or volumes with (`network_mode: service:…`, `ipc`, `pid`, `volumes_from`) is being recreated (`parentRecreated`);
- the config hash differs;
- the image changed: the digest of the image it was created from differs from the image the service now points to, for example after a `pull` or a `build`;
- the digest of an image mounted as a volume changed;
- it is running and is not on the networks the file asks for;
- its volumes do not match the file.

An exited container that needs none of this is not recreated; `up` starts it.

### `--no-recreate`, `--force-recreate` and `--always-recreate-deps`

```console runnable
$ LEVEL=3 docker compose up -d --no-recreate; docker compose exec db printenv LEVEL
 Container rec-db-1 Running 
 Container rec-web-1 Running 
 Container rec-side-1 Running 
2
```

**`--no-recreate`**: existing containers are left as they are, even though `LEVEL=3` changed the hash. `db` still has `LEVEL=2`. New services would still be created.

```console runnable
$ LEVEL=2 docker compose up -d --force-recreate side
 Container rec-db-1 Running 
 Container rec-web-1 Running 
 Container rec-side-1 Recreate 
 Container rec-side-1 Recreated 
 Container rec-side-1 Starting 
 Container rec-side-1 Started 
$ LEVEL=2 docker compose up -d --force-recreate
 Container rec-web-1 Stopping 
 Container rec-web-1 Stopped 
 Container rec-db-1 Recreate 
 Container rec-db-1 Recreated 
 Container rec-web-1 Recreate 
 Container rec-web-1 Recreated 
 Container rec-side-1 Recreate 
 Container rec-side-1 Recreated 
 Container rec-db-1 Starting 
 Container rec-db-1 Started 
 Container rec-web-1 Starting 
 Container rec-web-1 Started 
 Container rec-side-1 Starting 
 Container rec-side-1 Started 
```

**`--force-recreate`** recreates the services it applies to whether they changed or not. With `side` named, only `side`; its dependencies `db` and `web` stayed `Running`. With no service named, all three.

```console runnable
$ LEVEL=2 docker compose up -d --always-recreate-deps side
 Container rec-side-1 Running 
 Container rec-web-1 Stopping 
 Container rec-web-1 Stopped 
 Container rec-db-1 Recreate 
 Container rec-db-1 Recreated 
 Container rec-web-1 Recreate 
 Container rec-web-1 Recreated 
 Container rec-db-1 Starting 
 Container rec-db-1 Started 
 Container rec-web-1 Starting 
 Container rec-web-1 Started 
```

**`--always-recreate-deps`** is the opposite: `side`'s dependencies, `db` and `web` (after the `sed` above), were recreated, and `side` itself was not, since it had not changed.

The named services and their dependencies get separate policies, from the source (`cmd/compose/create.go`):

```go
func (opts createOptions) recreateStrategy() string {
	if opts.noRecreate {
		return api.RecreateNever
	}
	if opts.forceRecreate {
		return api.RecreateForce
	}
	if opts.noInherit {
		return api.RecreateForce
	}
	return api.RecreateDiverged
}

func (opts createOptions) dependenciesRecreateStrategy() string {
	if opts.noRecreate {
		return api.RecreateNever
	}
	if opts.recreateDeps {
		return api.RecreateForce
	}
	return api.RecreateDiverged
}
```

- `recreateStrategy` applies to the services named on the command line (all services when none are named). `dependenciesRecreateStrategy` applies to the other services `up` starts because they are dependencies.
- `diverged` is the default: recreate only what `mustRecreate` finds changed.
- `--force-recreate` forces the first; `--always-recreate-deps` forces the second; `--no-recreate` sets both to `never`.
- `noInherit` is `-V`, next.

The three flags that conflict with `--no-recreate`:

```console runnable
$ docker compose up -d --no-recreate --force-recreate; echo "exit $?"
--force-recreate and --no-recreate are incompatible
exit 1
$ docker compose up -d --no-recreate -V; echo "exit $?"
--no-recreate and --renew-anon-volumes are incompatible
exit 1
$ docker compose up -d --no-recreate --always-recreate-deps; echo "exit $?"
--always-recreate-deps and --no-recreate are incompatible
exit 1
```

### `-V`: new anonymous volumes, and the old ones left behind

`-V` (`--renew-anon-volumes`) recreates the containers with **new, empty** anonymous volumes instead of passing the old ones on:

```console runnable
$ docker volume ls -q | wc -l; docker compose exec db sh -c "ls /data"
1
f
$ LEVEL=2 docker compose up -d -V
 Container rec-web-1 Stopping 
 Container rec-web-1 Stopped 
 Container rec-db-1 Recreate 
 Container rec-db-1 Recreated 
 Container rec-web-1 Recreate 
 Container rec-web-1 Recreated 
 Container rec-side-1 Recreate 
 Container rec-side-1 Recreated 
 Container rec-db-1 Starting 
 Container rec-db-1 Started 
 Container rec-web-1 Starting 
 Container rec-web-1 Started 
 Container rec-side-1 Starting 
 Container rec-side-1 Started 
$ docker compose exec db sh -c "ls /data | wc -l"; docker volume ls -q | wc -l
0
2
```

- `-V` recreated all three services, changed or not: as the source above shows, it forces the recreate.
- `/data` is empty in the new `db`.
- There are now **two** volumes. The old one was not removed. On its own project, `/root/lab/m08/ud/leak`, with one service and one anonymous volume:

```console runnable
$ cat compose.yaml; docker compose up -d 2>/dev/null; docker volume ls -q | wc -l
services:
  db:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    init: true
    volumes:
      - /data
1
$ docker compose up -d -V 2>/dev/null; docker volume ls --format "{{.Name}} {{.Labels}}" | cut -c1-12,65-
57c147ed876a com.docker.volume.anonymous=
93d1063e1195 com.docker.volume.anonymous=
$ docker compose down -v 2>/dev/null; docker volume ls -q | wc -l
1
```

- The `cut` keeps the first 12 characters of each 64-character volume name and the labels after it. `com.docker.volume.anonymous` is the label the daemon puts on anonymous volumes.
- `down -v` removes the anonymous volumes of the containers it removes. The old volume belongs to no container any more, so it stays. Clean such volumes with `docker volume prune`, which removes unused anonymous volumes.

### `--no-deps` and `--no-start`

```console runnable
$ docker compose down -v >/dev/null 2>&1; docker compose up -d --no-deps web; docker compose ps -a --format "{{.Service}} {{.State}}"
 Network rec_default Creating 
 Network rec_default Creating 
 Network rec_default Created 
 Network rec_default Created 
 Container rec-web-1 Creating 
 Container rec-web-1 Created 
 Container rec-web-1 Starting 
 Container rec-web-1 Started 
web running
$ docker compose up -d web 2>&1 | grep -v Network
 Container rec-web-1 Running 
 Container rec-db-1 Creating 
 Container rec-db-1 Created 
 Container rec-db-1 Starting 
 Container rec-db-1 Started 
```

- **`--no-deps web`** created and started `web` alone, without `db`. `web` runs anyway: `depends_on` only orders the start, and `sleep infinity` does not need `db`.
- A later `up -d web` without the flag created and started the missing `db`, and left `web` running. `db` was created, not recreated, so `restart: true` did not apply.

```console runnable
$ docker compose down -v >/dev/null 2>&1; docker compose up --no-start; docker compose ps -a --format "{{.Service}} {{.State}}"
 Network rec_default Creating 
 Network rec_default Creating 
 Network rec_default Created 
 Network rec_default Created 
 Container rec-db-1 Creating 
 Container rec-db-1 Created 
 Container rec-web-1 Creating 
 Container rec-web-1 Created 
 Container rec-side-1 Creating 
 Container rec-side-1 Created 
db created
side created
web created
$ docker compose up -d 2>&1 | tail -3; docker compose ps -a --format "{{.Service}} {{.State}}"
 Container rec-web-1 Started 
 Container rec-side-1 Starting 
 Container rec-side-1 Started 
db running
side running
web running
$ docker compose down -v 2>&1 | tail -2; docker volume ls -q | wc -l
 Network rec_default Removing 
 Network rec_default Removed 
1
```

- **`--no-start`** creates the networks, volumes and containers and stops there: the containers are `created`. It is `docker compose create` under another name, and it needs no `-d`.
- The volume left after `down -v` is the one `-V` left behind earlier in this project.

```quiz
id: hash-no-recreate
question: "Which change to a running service makes the next `docker compose up -d` recreate its container?"
options:
  - text: "Adding a variable to its `environment`"
    correct: true
  - "Adding a service to its `depends_on`"
  - "Changing its `pull_policy`"
  - "Changing its `build.context` while `image` stays the same"
explain: "The config hash leaves out `build`, `pull_policy`, `scale`, `deploy.replicas`, `depends_on` and `profiles`. `environment` is part of it."
```

```quiz
id: renew-anon
question: "After `docker compose up -d -V`, what happened to the anonymous volumes of the old containers?"
options:
  - text: "They still exist, unused, and `down -v` will not remove them"
    correct: true
  - "They were removed, and new empty ones created"
  - "They were mounted again in the new containers"
  - "They were renamed after the new containers"
explain: "`-V` creates new anonymous volumes and does not remove the old ones. `down -v` only removes volumes of containers it removes; clean the rest with `docker volume prune`."
```

## `-t` and `--scale`

`-t` does apply when `up` replaces running containers. With `slow` running, recreating `stubborn`:

```console runnable
$ t0=$EPOCHREALTIME; docker compose up -d --force-recreate stubborn 2>/dev/null; echo "took $(echo "$EPOCHREALTIME - $t0" | bc) s"
took 10.226253 s
$ t0=$EPOCHREALTIME; docker compose up -d --force-recreate -t 1 stubborn 2>/dev/null; echo "took $(echo "$EPOCHREALTIME - $t0" | bc) s"
took 1.197183 s
$ t0=$EPOCHREALTIME; docker compose up -d --force-recreate graceful 2>/dev/null; echo "took $(echo "$EPOCHREALTIME - $t0" | bc) s"
took 2.240853 s
```

- Without `-t`, the old `stubborn` got its 10 seconds; with `-t 1`, one.
- `graceful` took 2 seconds without `-t`, from its `stop_grace_period`.

`--scale SERVICE=NUM` sets the number of containers for one service, overriding `scale:` or `deploy.replicas` in the file:

```console runnable
$ docker compose up -d --scale graceful=3 2>&1; docker compose ps --format "{{.Name}}"
 Container slow-stubborn-1 Running 
 Container slow-graceful-1 Running 
 Container slow-graceful-3 Creating 
 Container slow-graceful-2 Creating 
 Container slow-graceful-2 Created 
 Container slow-graceful-3 Created 
 Container slow-graceful-3 Starting 
 Container slow-graceful-3 Started 
 Container slow-graceful-2 Starting 
 Container slow-graceful-2 Started 
slow-graceful-1
slow-graceful-2
slow-graceful-3
slow-stubborn-1
$ docker compose up -d --scale graceful=1 -t 0 2>&1; docker compose ps --format "{{.Name}}"
 Container slow-graceful-1 Running 
 Container slow-stubborn-1 Running 
 Container slow-graceful-2 Stopping 
 Container slow-graceful-3 Stopping 
 Container slow-graceful-2 Stopped 
 Container slow-graceful-2 Removing 
 Container slow-graceful-2 Removed 
 Container slow-graceful-3 Stopped 
 Container slow-graceful-3 Removing 
 Container slow-graceful-3 Removed 
slow-graceful-1
slow-stubborn-1
$ docker compose up -d --scale graceful 2>&1; echo "exit $?"
invalid --scale option "graceful". Should be SERVICE=NUM
exit 1
$ docker compose up -d --scale graceful=two 2>&1; echo "exit $?"
strconv.Atoi: parsing "two": invalid syntax
exit 1
$ docker compose up -d --scale nope=2 2>&1; echo "exit $?"
no such service: nope: not found
exit 1
```

- Scaling up created `graceful-2` and `graceful-3` next to the existing `graceful-1`.
- Scaling down removed the highest numbers, 3 and 2, and kept 1. `-t 0` made the stop immediate.
- `--scale` takes one `SERVICE=NUM`; repeat the flag for several services. `strconv.Atoi` is the Go function that turns the text into a number.

## Pulls and builds from `up`

### `--pull` and `--quiet-pull`

The project `/root/lab/m08/ud/pull` uses `busybox:1.36`, which is not on the machine yet:

```console runnable
$ cat compose.yaml
services:
  old:
    image: busybox:1.36
    command: ["sleep", "infinity"]
    init: true
$ docker compose up -d --pull never; echo "exit $?"
 Network pull_default Creating 
 Network pull_default Creating 
 Network pull_default Created 
 Network pull_default Created 
 Container pull-old-1 Creating 
 service:old:1 Error response from daemon: No such image: busybox:1.36 
Error response from daemon: No such image: busybox:1.36
exit 1
$ docker compose up -d --pull policy; echo "exit $?"
invalid --pull option "policy"
exit 1
$ docker compose up -d --pull sometimes; echo "exit $?"
invalid --pull option "sometimes"
exit 1
```

- **`--pull never`**: no pull, so creating the container fails. ` service:old:1 …` is the progress event for replica 1 of service `old`; the last line is the same error, printed as the command's result.
- **`--pull policy`** fails, although the help lists `policy` as the default. When the flag is not given, each service's own `pull_policy` applies; that is what "policy" means, and it is not a value you can type.

The values `--pull` accepts, from the source (`cmd/compose/create.go`):

```go
if !slices.Contains(validPullPolicies, opts.Pull) {
	return fmt.Errorf("invalid --pull option %q", opts.Pull)
}
for i, service := range project.Services {
	service.PullPolicy = opts.Pull
	project.Services[i] = service
}
…
var validPullPolicies = []string{
	types.PullPolicyAlways, types.PullPolicyNever, types.PullPolicyBuild,
	types.PullPolicyMissing, types.PullPolicyIfNotPresent,
}
```

Five values: `always`, `never`, `build`, `missing` and `if_not_present` (another name for `missing`). The help lists three. The value replaces `pull_policy` on **every** service.

```console runnable
$ docker compose up -d --pull missing; echo "exit $?"
 Image busybox:1.36 Pulling 
 821d9dafb26d Pulling fs layer 0B
 f015501df97a Download complete 0B
 821d9dafb26d Download complete 0B
 821d9dafb26d Pull complete 0B
 Image busybox:1.36 Pulled 
 Container pull-old-1 Creating 
 Container pull-old-1 Created 
 Container pull-old-1 Starting 
 Container pull-old-1 Started 
exit 0
$ docker compose up -d --pull always; echo "exit $?"
 Image busybox:1.36 Pulling 
 Image busybox:1.36 Pulled 
 Container pull-old-1 Running 
exit 0
$ docker compose up -d --pull if_not_present; echo "exit $?"
 Container pull-old-1 Running 
exit 0
$ docker compose up -d --pull build; echo "exit $?"
 Container pull-old-1 Running 
exit 0
```

- **`missing`** pulled the image because it was absent: one line per layer (`821d9dafb26d`), and one for the image's config (`f015501df97a`).
- **`always`** asked the registry again. The image had not changed, so there were no layer lines, and the container was not recreated: the image digest was the same.
- **`if_not_present`** and **`build`** did nothing here: the image was present, and `build` only matters for services with a `build` section.

`--quiet-pull` keeps the `Pulling` and `Pulled` lines and drops the per-layer lines. After removing the image:

```console runnable
$ docker compose up -d --quiet-pull; echo "exit $?"
 Image busybox:1.36 Pulling 
 Image busybox:1.36 Pulled 
 Network pull_default Creating 
 Network pull_default Creating 
 Network pull_default Created 
 Network pull_default Created 
 Container pull-old-1 Creating 
 Container pull-old-1 Created 
 Container pull-old-1 Starting 
 Container pull-old-1 Started 
exit 0
```

`pull_policy: always` in the file, and `--pull` overriding it:

```console runnable
$ cat compose.yaml; docker compose up -d; echo "exit $?"
services:
  old:
    image: busybox:1.36
    pull_policy: always
    command: ["sleep", "infinity"]
    init: true
 Image busybox:1.36 Pulling 
 Image busybox:1.36 Pulled 
 Network pull_default Creating 
 Network pull_default Creating 
 Network pull_default Created 
 Network pull_default Created 
 Container pull-old-1 Creating 
 Container pull-old-1 Created 
 Container pull-old-1 Starting 
 Container pull-old-1 Started 
exit 0
$ docker compose up -d --pull never; echo "exit $?"
 Container pull-old-1 Running 
exit 0
```

With `pull_policy: always`, every `up` asks the registry. `--pull never` replaced it for this run.

### `--build`, `--no-build` and `--quiet-build`

The project `/root/lab/m08/ud/bld` has a service with only a `build` section:

```console runnable
$ cat Dockerfile compose.yaml
FROM busybox:1.37
RUN echo built > /built
CMD ["sleep", "infinity"]
services:
  app:
    build: .
    init: true
$ docker compose up -d --no-build; echo "exit $?"
 Network bld_default Creating 
 Network bld_default Creating 
 Network bld_default Created 
 Network bld_default Created 
 Container bld-app-1 Creating 
 service:app:1 Error response from daemon: No such image: bld-app:latest 
Error response from daemon: No such image: bld-app:latest
exit 1
```

**`--no-build`** never builds. The image a service without `image:` gets is named after the project and the service, `bld-app:latest`; it does not exist yet, so the container cannot be created.

The first plain `up` builds it (the `grep -v` removes the `sha256`, `DONE`, `transferring` and `CACHED` lines of the build):

```console runnable
$ docker compose up -d 2>&1 | grep -v "^#[0-9]* \(sha256\|DONE\|transferring\|CACHED\)"; echo "exit $?"
 Image bld-app Building 
#1 [internal] load local bake definitions
#1 reading from stdin 472B done

#2 [internal] load build definition from Dockerfile

#3 [internal] load metadata for docker.io/library/busybox:1.37

#4 [internal] load .dockerignore

#5 [1/2] FROM docker.io/library/busybox:1.37@sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e
#5 resolve docker.io/library/busybox:1.37@sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e done

#6 [2/2] RUN echo built > /built

#7 exporting to image
#7 exporting layers 0.0s done
#7 exporting manifest sha256:a1a827f64f64f5dfb055fe9f531a17792dc12664f68d0ac0b3557c78c5cc7480 done
#7 exporting config sha256:3925b5c08387ba6643be2c43a8db3281fa5f63cab1b8fdac2b7e85b67ac35938 done
#7 exporting attestation manifest sha256:0f3c391c938cf36944b09e7fb058e135d0c759fa38372d713450749932dd8a7e done
#7 exporting manifest list sha256:d642a99356973a9c57858dacbd0273c9c97d23e18d885e4bac494a3804e5622a done
#7 naming to docker.io/library/bld-app:latest done
#7 unpacking to docker.io/library/bld-app:latest done

#8 resolving provenance for metadata file
 Image bld-app Built 
 Container bld-app-1 Creating 
 Container bld-app-1 Created 
 Container bld-app-1 Starting 
 Container bld-app-1 Started 
exit 0
$ docker compose up -d; echo "exit $?"
 Container bld-app-1 Running 
exit 0
```

- **`#1 [internal] load local bake definitions`**, **`reading from stdin 472B`**: Compose builds with Bake. It writes a Bake definition of the project's builds, 472 bytes here, and passes it to Buildx on stdin.
- `#2` to `#8` are the usual BuildKit steps: the Dockerfile, the base image, the `RUN`, the export and the `naming to docker.io/library/bld-app:latest`.
- **`Image bld-app Building`** and **`Built`** frame the build.
- The second `up` did not build: the image exists. A plain `up` builds only images that are missing.

```console runnable
$ docker compose up -d --build 2>&1 | grep -c "^#"; echo "exit $?"
27
exit 0
$ docker compose up -d --build --quiet-build; echo "exit $?"
 Image bld-app Building 
 Image bld-app Built 
 Container bld-app-1 Running 
exit 0
$ docker compose up -d --build --no-build; echo "exit $?"
--build and --no-build are incompatible
exit 1
$ docker image ls --format "{{.Repository}}:{{.Tag}}" | grep bld
bld-app:latest
```

- **`--build`** builds every time: 27 build lines. The result was the same image, from the cache, so the container stayed `Running`.
- **`--quiet-build`** hides the build output and keeps `Building` and `Built`.
- `--build` and `--no-build` together are refused.

`--quiet-pull` does not hide build output:

```console runnable
$ docker compose up -d --build --quiet-pull; echo "exit $?"
 Image bld-app Building 
#1 [internal] load local bake definitions
#1 reading from stdin 472B done
#1 DONE 0.0s

#2 [internal] load build definition from Dockerfile
#2 transferring dockerfile: 105B done
#2 DONE 0.0s

#3 [internal] load metadata for docker.io/library/busybox:1.37
#3 DONE 0.0s

#4 [internal] load .dockerignore
#4 transferring context: 2B done
#4 DONE 0.0s

#5 [1/2] FROM docker.io/library/busybox:1.37@sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e
#5 resolve docker.io/library/busybox:1.37@sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e done
#5 DONE 0.0s

#6 [2/2] RUN echo built > /built
#6 CACHED

#7 exporting to image
#7 exporting layers done
#7 exporting manifest sha256:a1a827f64f64f5dfb055fe9f531a17792dc12664f68d0ac0b3557c78c5cc7480 done
#7 exporting config sha256:3925b5c08387ba6643be2c43a8db3281fa5f63cab1b8fdac2b7e85b67ac35938 done
#7 exporting attestation manifest sha256:179ac2bd1768a5c3d8e93e7d07fa17b39c8249a24610086eae9c3fa613ee9e62 done
#7 exporting manifest list sha256:ca38db8c234a6068bd712dc3cc16a02239841a9947d506467819b80e6b7c6939 done
#7 naming to docker.io/library/bld-app:latest done
#7 unpacking to docker.io/library/bld-app:latest done
#7 DONE 0.0s

#8 resolving provenance for metadata file
#8 DONE 0.0s
 Image bld-app Built 
 Container bld-app-1 Running 
exit 0
```

`#6 CACHED` is the `RUN` step taken from the build cache. The source sets the build's progress to quiet when `--quiet-pull` is given, but the Bake build prints its output anyway. Use `--quiet-build`.

The build output goes to **stdout**, the progress lines to stderr. With a project whose `web` is built and whose `tool` has both `build:` and `image: dn-tool:custom` (the `dn` project of the `down` section), after `down --rmi all`:

```console runnable
$ docker compose up -d > out.txt 2> err.txt; echo "exit $?"; grep -c "^#" out.txt; grep -v "^#\|^$" out.txt; grep -v "Creat\|Start\|Built\|Building" err.txt
exit 0
36
 Image dn-tool:custom Pulling 
 Image dn-tool:custom failed to resolve reference "docker.io/library/dn-tool:custom": docker.io/library/dn-tool:custom: not found 
```

- `out.txt` has 36 build lines and nothing else: `grep -v "^#\|^$"` found no other line.
- In `err.txt`, apart from the `Creating`, `Starting` and `Building` lines: a service with both `image:` and `build:` is **pulled first**. `dn-tool:custom` is not on Docker Hub, the pull failed, and Compose built it instead, without failing the command.

## Prompts and `-y`

Some changes cannot be applied without losing data, and `up` asks first. The project `/root/lab/m08/ud/ask` has a named volume with a label:

```console runnable
$ docker compose up -d 2>&1 | tail -1; docker compose exec db sh -c "echo precious > /data/f"
 Container ask-db-1 Started 
$ sed -i 's/tier: "1"/tier: "2"/' compose.yaml; docker compose up -d < /dev/null; echo "exit $?"
Volume "ask_data" exists but doesn't match configuration in compose file. Recreate (data will be lost)? Container ask-db-1 Running 
exit 0
$ docker compose exec db cat /data/f
precious
```

- The file's volume `data` had `labels: tier: "1"`; the `sed` changes it to `"2"`.
- A volume's labels cannot be changed after it is created, so applying the change means removing the volume and its data. Compose asks: `Volume "ask_data" exists but doesn't match configuration in compose file. Recreate (data will be lost)?`
- stdin is `/dev/null` here, so there is no answer, which counts as no. The prompt has no newline, so the next progress line is printed after it. The volume was kept, the data too, and the status is 0.

`-y` answers yes:

```console runnable
$ docker compose up -d -y; echo "exit $?"
 Container ask-db-1 Stopping 
 Container ask-db-1 Stopped 
 Container ask-db-1 Removing 
 Container ask-db-1 Removed 
 Volume ask_data Removing 
 Volume ask_data Removed 
 Volume ask_data Creating 
 Volume ask_data Creating 
 Volume ask_data Created 
 Volume ask_data Created 
 Container ask-db-1 Creating 
 Container ask-db-1 Created 
 Container ask-db-1 Starting 
 Container ask-db-1 Started 
exit 0
$ docker compose exec db cat /data/f; docker volume inspect -f "{{.Labels}}" ask_data
cat: can't open '/data/f': No such file or directory
map[com.docker.compose.config-hash:5de7f1263bebb041bd4f9cbc52013f3dfe8dda99f8747ed2decc667be5108721 com.docker.compose.project:ask com.docker.compose.version:5.5.1 com.docker.compose.volume:data tier:2]
```

- The container using the volume was removed, then the volume, then both were created again. The file is gone.
- The new volume's labels: `tier:2`, and the labels Compose adds: `com.docker.compose.config-hash` (the hash of the volume's configuration, which `up` compares to the file), `project`, `version` and `volume`.
- In a script, `-y` means "accept data loss". Without it, a script (no terminal) always gets the "no" answer.

`--y`, with two dashes, is an old spelling:

```console runnable
$ sed -i 's/tier: "2"/tier: "3"/' compose.yaml; docker compose up -d --y 2>&1 | head -3; echo "exit $?"
time="2026-09-30T03:58:16Z" level=warning msg="--y is deprecated, please use --yes instead"
time="2026-09-30T03:58:16Z" level=warning msg="--y is deprecated, please use --yes instead"
time="2026-09-30T03:58:16Z" level=warning msg="--y is deprecated, please use --yes instead"
exit 0
$ docker compose up -d --y 2>&1 | grep -c "is deprecated"; docker compose up -d --yes; echo "exit $?"
4
 Container ask-db-1 Running 
exit 0
```

It works, with the warning printed four times, once each time Compose reads its flags.

```quiz
id: yes-script
question: "A deploy script runs `docker compose up -d` after the `labels` of a named volume changed. The script has no terminal. What happens to the volume?"
options:
  - text: "Compose prints the recreate question, takes no answer as no, and keeps the old volume"
    correct: true
  - "Compose recreates the volume, losing its data"
  - "Compose fails with status 1"
  - "Compose waits for an answer until the script times out"
explain: "Without a terminal, the question gets no answer, which counts as no. `-y` (`--yes`) is how a script says yes."
```

## `down`, flag by flag

```console runnable
$ docker compose down --help
Usage:  docker compose down [OPTIONS] [SERVICES]

Stop and remove containers, networks

Options:
      --dry-run          Execute command in dry run mode
      --remove-orphans   Remove containers for services not defined in
                         the Compose file
      --rmi string       Remove images used by services. "local" remove
                         only images that don't have a custom tag
                         ("local"|"all")
  -t, --timeout int      Specify a shutdown timeout in seconds
  -v, --volumes          Remove named volumes declared in the "volumes"
                         section of the Compose file and anonymous
                         volumes attached to containers
```

The project `/root/lab/m08/ud/dn` has one of each kind of resource. The volume `dn-shared` is created beforehand with `docker volume create dn-shared`, and `Dockerfile` is `FROM busybox:1.37` with `CMD ["sleep", "infinity"]`:

```console runnable
$ cat compose.yaml
services:
  db:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    init: true
    volumes:
      - data:/data
      - /cache
      - shared:/shared
  web:
    build: .
    init: true
    depends_on: [db]
    networks: [default, back]
  tool:
    build: .
    image: dn-tool:custom
    init: true
networks:
  back: {}
volumes:
  data: {}
  shared:
    external: true
    name: dn-shared
```

- `db` mounts a named volume (`data`), an anonymous one (`/cache`) and an **external** one (`shared`, the existing `dn-shared`).
- `web` is built, gets the image name `dn-web`, and joins the default network and `back`.
- `tool` is built too, but named by its `image:`, `dn-tool:custom`.

```console runnable
$ docker compose up -d 2>&1 | grep -v "^#\|^$"
 Image dn-tool:custom Pulling 
 Image dn-tool:custom failed to resolve reference "docker.io/library/dn-tool:custom": docker.io/library/dn-tool:custom: not found 
 Image dn-web Building 
 Image dn-tool:custom Building 
 Image dn-tool:custom Built 
 Image dn-web Built 
 Network dn_back Creating 
 Network dn_back Creating 
 Volume dn_data Creating 
 Volume dn_data Creating 
 Network dn_default Creating 
 Network dn_default Creating 
 Volume dn_data Created 
 Volume dn_data Created 
 Network dn_back Created 
 Network dn_back Created 
 Network dn_default Created 
 Network dn_default Created 
 Container dn-db-1 Creating 
 Container dn-tool-1 Creating 
 Container dn-tool-1 Created 
 Container dn-db-1 Created 
 Container dn-web-1 Creating 
 Container dn-web-1 Created 
 Container dn-db-1 Starting 
 Container dn-tool-1 Starting 
 Container dn-db-1 Started 
 Container dn-web-1 Starting 
 Container dn-tool-1 Started 
 Container dn-web-1 Started 
$ docker volume ls --format "{{.Name}}" | cut -c1-20; docker network ls --filter label=com.docker.compose.project=dn --format "{{.Name}}"; docker image ls --format "{{.Repository}}:{{.Tag}}" | grep -E "dn-|busybox"
dn-shared
dn_data
f56638a068b64fe9eea1
dn_back
dn_default
dn-tool:custom
dn-web:latest
busybox:1.37
```

Three volumes (external, named, and the anonymous one, its name cut to 20 characters), two networks and three images.

### A plain `down`

```console runnable
$ docker compose down
 Container dn-web-1 Stopping 
 Container dn-tool-1 Stopping 
 Container dn-tool-1 Stopped 
 Container dn-tool-1 Removing 
 Container dn-tool-1 Removed 
 Container dn-web-1 Stopped 
 Container dn-web-1 Removing 
 Container dn-web-1 Removed 
 Container dn-db-1 Stopping 
 Container dn-db-1 Stopped 
 Container dn-db-1 Removing 
 Container dn-db-1 Removed 
 Network dn_back Removing 
 Network dn_default Removing 
 Network dn_back Removed 
 Network dn_default Removed 
$ docker volume ls --format "{{.Name}}" | cut -c1-20; docker network ls --filter label=com.docker.compose.project=dn --format "{{.Name}}"
dn-shared
dn_data
f56638a068b64fe9eea1
$ docker compose down; echo "exit $?"
exit 0
```

- The containers are stopped and removed in reverse dependency order: `web` (which depends on `db`) and `tool` first, `db` last.
- Both networks are removed. All three volumes and all images stay, as the reference says: "By default, the only things removed are: Containers for services defined in the Compose file. Networks defined in the networks section of the Compose file. The default network, if one is used."
- A second `down` prints nothing and returns 0.

### `-v`

```console runnable
$ docker compose up -d 2>/dev/null; docker compose down -v
 Container dn-tool-1 Stopping 
 Container dn-web-1 Stopping 
 Container dn-tool-1 Stopped 
 Container dn-tool-1 Removing 
 Container dn-tool-1 Removed 
 Container dn-web-1 Stopped 
 Container dn-web-1 Removing 
 Container dn-web-1 Removed 
 Container dn-db-1 Stopping 
 Container dn-db-1 Stopped 
 Container dn-db-1 Removing 
 Container dn-db-1 Removed 
 Volume dn_data Removing 
 Network dn_default Removing 
 Network dn_back Removing 
 Volume dn_data Removed 
 Network dn_default Removed 
 Network dn_back Removed 
$ docker volume ls --format "{{.Name}}" | cut -c1-20
dn-shared
f56638a068b64fe9eea1
```

- **`Volume dn_data Removed`**: `-v` removes the named volumes of the file.
- `dn-shared` stays: "Networks and volumes defined as external are never removed" (from the reference).
- `f56638a068b64fe9eea1` stays too, and it is the **old** anonymous volume. The first, plain `down` removed `db`'s container but not its anonymous volume. The next `up` created a new container, which got a new, empty anonymous volume: the reference says anonymous volumes "are not automatically mounted by a subsequent `up`". `down -v` removed that new one together with its container (anonymous volumes are removed with their container, so they have no `Volume` line), but it cannot know about the first one.

So every plain `down` followed by `up` leaves one unused anonymous volume per anonymous mount. Use `down -v` when you are done with the data, named volumes for data you want to keep, and `docker volume prune` for what is already left behind.

### `--rmi`

```console runnable
$ docker compose up -d 2>/dev/null; docker compose down --rmi local 2>&1 | grep Image; docker image ls --format "{{.Repository}}:{{.Tag}}" | grep -E "dn-|busybox"
 Image dn-tool:custom Removing 
 Image dn-web:latest Removing 
 Image dn-tool:custom Removed 
 Image dn-web:latest Removed 
busybox:1.37
$ docker compose up -d 2>/dev/null >/dev/null; docker compose down --rmi all 2>&1 | grep -i image; docker image ls --format "{{.Repository}}:{{.Tag}}" | grep -E "dn-|busybox"
 Dangling images Removing 
 Image dn-tool:custom Removing 
 Image dn-web:latest Removing 
 Image busybox:1.37 Removing 
 Dangling images Removed 
 Image dn-tool:custom Removed 
 Image busybox:1.37 Removed 
 Image dn-web:latest Removed 
$ docker compose down --rmi some; echo "exit $?"
invalid value for --rmi: "some"
exit 1
```

- **`--rmi local`** removed `dn-web:latest` **and `dn-tool:custom`**. The help says `local` removes "only images that don't have a custom tag", but `dn-tool:custom` is a custom tag, and it went. What `local` really selects is the images Compose **built** for this project: it labels them with the project, and removes the labelled ones. `busybox:1.37`, pulled, stays.
- **`--rmi all`** also removes images named in `image:` that Compose did not build, here `busybox:1.37`, and has a `Dangling images` step for untagged images. `busybox:1.37` is removed even though other projects may use it.
- Any other value is refused.

From the source (`pkg/compose/image_pruner.go`):

```go
if opts.Mode == ImagePruneAll {
	namedImages, err := p.namedImages(ctx)
	if err != nil {
		return nil, err
	}
	images = append(images, namedImages...)
}

projectImages, err := p.labeledLocalImages(ctx)
```

`all` adds the `image:` names (`namedImages`) to the images built for the project (`labeledLocalImages`), which both modes remove.

### Naming services

```console runnable
$ docker compose ps -a --format "{{.Service}} {{.State}}"
db running
tool running
web running
$ docker compose down db
 Container dn-db-1 Stopping 
 Container dn-db-1 Stopped 
 Container dn-db-1 Removing 
 Container dn-db-1 Removed 
 Network dn_default Removing 
 Network dn_default Resource is still in use 
$ docker compose ps -a --format "{{.Service}} {{.State}}"; docker network ls --filter label=com.docker.compose.project=dn --format "{{.Name}}"
tool running
web running
dn_back
dn_default
$ docker compose down web; docker compose ps -a --format "{{.Service}} {{.State}}"
 Container dn-web-1 Stopping 
 Container dn-web-1 Stopped 
 Container dn-web-1 Removing 
 Container dn-web-1 Removed 
 Network dn_default Removing 
 Network dn_default Resource is still in use 
 Network dn_back Removed 
tool running
```

- **`down db`** removed only `db`. `web`, which depends on it, kept running: `down SERVICE` does not take the dependents down.
- Compose then tries to remove the networks the service used. `dn_default` is still used by `web` and `tool`: **`Resource is still in use`**, reported as progress, not as an error.
- **`down web`**: `dn_back`, used only by `web`, was removed. `dn_default` stayed for `tool`.

Unknown services, and `-p` without a file:

```console runnable
$ docker compose down nope; echo "exit $?"
no such service: nope
exit 1
$ docker compose -p dn down nope; echo "exit $?"
time="2026-09-30T03:59:00Z" level=info msg="Any of the services [nope] not running in project \"dn\""
exit 0
$ cd /; docker compose -p dn down; echo "exit $?"
time="2026-09-30T03:59:01Z" level=warning msg="Warning: No resource found to remove for project \"dn\"."
exit 0
```

- With the Compose file, an unknown service is an error.
- With `-p dn` and no `-f`, `down` **does not read the Compose file**, even in the project's folder: it rebuilds the project from the containers' labels. It cannot tell a typo from a service whose containers are gone, so it only logs `Any of the services [nope] not running` and returns 0.
- From `/`, with nothing left of project `dn`, `down` warns `No resource found to remove` and still returns 0. (In the project's folder, the second `down` above printed nothing: with the file, Compose had the networks to check.)

### `-t`

Back in `slow`:

```console runnable
$ docker compose up -d 2>/dev/null; t0=$EPOCHREALTIME; docker compose down 2>/dev/null; echo "took $(echo "$EPOCHREALTIME - $t0" | bc) s"
took 10.299253 s
$ docker compose up -d 2>/dev/null; t0=$EPOCHREALTIME; docker compose down -t 1 2>/dev/null; echo "took $(echo "$EPOCHREALTIME - $t0" | bc) s"
took 1.323630 s
$ docker compose up -d 2>/dev/null; t0=$EPOCHREALTIME; docker compose stop -t 0 2>/dev/null; echo "took $(echo "$EPOCHREALTIME - $t0" | bc) s"; docker compose ps -a --format "{{.Service}} {{.Status}}"
took .173560 s
graceful Exited (137) Less than a second ago
stubborn Exited (137) Less than a second ago
```

- `down` waits for each container's own timeout, 10 s for `stubborn`; `-t 1` overrides it for every container.
- `-t 0` does not wait: the containers are killed at once (exit 137). `stop -t` works the same way.

### One-off containers and `--remove-orphans`

`docker compose run` makes **one-off** containers, labelled `com.docker.compose.oneoff=True`. With `dn` running:

```console runnable
$ docker compose up -d 2>&1 | tail -1; docker compose run -d --name dn-live db sleep 300; docker compose run --name dn-done db true; docker ps -a --filter label=com.docker.compose.oneoff=True --format "{{.Names}} {{.State}}"
 Container dn-web-1 Started 
 Container dn-live Creating 
 Container dn-live Created 
2c90bf725944e97c2cc48139cffd419721b663a3ac46bee4548ca483e782684b
 Container dn-done Creating 
 Container dn-done Created 
dn-done exited
dn-live running
$ docker compose up -d --remove-orphans 2>&1 | grep -v "Running"; docker ps -a --filter label=com.docker.compose.oneoff=True --format "{{.Names}} {{.State}}"
 Container dn-done Stopping 
 Container dn-done Stopped 
 Container dn-done Removing 
 Container dn-done Removed 
dn-live running
$ docker compose run --name dn-done db true; docker compose down 2>&1 | grep -c "dn-live\|dn-done"; docker ps -a --filter label=com.docker.compose.oneoff=True --format "{{.Names}} {{.State}}"
 Container dn-done Creating 
 Container dn-done Created 
0
dn-done exited
dn-live running
```

- `dn-live` runs `sleep 300` in the background (`run -d` prints its full ID); `dn-done` ran `true` and exited.
- **`up --remove-orphans`** removed `dn-done`, the finished one-off, and left `dn-live` running.
- A plain **`down`** does not touch one-offs at all: both are still there, and `dn-live` still runs, after the project's own containers were removed.

`down --remove-orphans` removes them, running or not (the same setup, run again):

```console runnable
$ docker compose up -d >/dev/null 2>&1; docker compose run -d --name dn-live db sleep 300 >/dev/null 2>&1; docker compose run --name dn-done db true >/dev/null 2>&1; docker compose down --remove-orphans 2>&1 | grep "dn-"; echo "exit ${PIPESTATUS[0]}"
 Container dn-tool-1 Stopping 
 Container dn-web-1 Stopping 
 Container dn-tool-1 Stopped 
 Container dn-tool-1 Removing 
 Container dn-tool-1 Removed 
 Container dn-web-1 Stopped 
 Container dn-web-1 Removing 
 Container dn-web-1 Removed 
 Container dn-db-1 Stopping 
 Container dn-done Stopping 
 Container dn-live Stopping 
 Container dn-done Stopped 
 Container dn-done Removing 
 Container dn-done Removed 
 Container dn-db-1 Stopped 
 Container dn-db-1 Removing 
 Container dn-db-1 Removed 
 Container dn-live Stopped 
 Container dn-live Removing 
 Container dn-live Removed 
 Container dn-done Stopping 
 Container dn-done Error Error while Stopping
 Container dn-done Removed 
exit 0
```

- `dn-live` and `dn-done` are stopped and removed together with `db`, the service they were run from.
- Then `dn-done` is handled **a second time**, and its stop fails (`Error while Stopping`: it is already gone). `${PIPESTATUS[0]}` is the status of `docker compose` before the pipe into `grep`: 0, so the error is harmless.

Why, from the source (`pkg/compose/down.go`):

```go
include := oneOffExclude
if options.RemoveOrphans {
	// down stops the application: one-off containers — RUNNING ones
	// included — are part of what goes down. Those attached to a declared
	// service are stopped/removed by the per-service loop below (they
	// match isService); the orphan branch at the end catches the
	// remainder (finished one-offs and model-absent services — see
	// isOrphaned). This is deliberately broader than `up
	// --remove-orphans`, which only cleans up FINISHED one-offs and never
	// kills a live `compose run` session.
	include = oneOffInclude
}
```

The per-service loop removed both one-offs of `db`; the orphan step then picked up `dn-done` again as a "finished one-off" from the list it had read at the start.

```quiz
id: rmi-local
question: "A service has `build: .` and `image: shop/api:2`. Another uses `image: redis:7`. What does `docker compose down --rmi local` remove?"
options:
  - text: "`shop/api:2`, because Compose built it; `redis:7` stays"
    correct: true
  - "Nothing: `shop/api:2` has a custom tag, and `redis:7` was pulled"
  - "Both images"
  - "`redis:7` only"
explain: "`local` removes the images Compose built for the project, whatever their tag. `all` adds the images named in `image:`, such as `redis:7`."
```

```quiz
id: down-oneoff
question: "`docker compose run -d db sleep 600` is still running. Which command stops and removes it?"
options:
  - text: "`docker compose down --remove-orphans`"
    correct: true
  - "`docker compose down`"
  - "`docker compose up -d --remove-orphans`"
  - "`docker compose rm -f`"
explain: "A plain `down` ignores one-off containers, and `up --remove-orphans` only removes finished ones. `down --remove-orphans` removes one-offs, running ones included."
```

## `start`, `stop` and `restart`

These three work on containers that already exist. None of them creates, recreates or removes anything.

```console runnable
$ docker compose start --help
Usage:  docker compose start [SERVICE...]

Start services

Options:
      --dry-run            Execute command in dry run mode
      --wait               Wait for services to be running|healthy.
                           Implies detached mode.
      --wait-timeout int   Maximum duration in seconds to wait for the
                           project to be running|healthy
$ docker compose stop --help
Usage:  docker compose stop [OPTIONS] [SERVICE...]

Stop services

Options:
      --dry-run       Execute command in dry run mode
  -t, --timeout int   Specify a shutdown timeout in seconds
$ docker compose restart --help
Usage:  docker compose restart [OPTIONS] [SERVICE...]

Restart service containers

Options:
      --dry-run       Execute command in dry run mode
      --no-deps       Don't restart dependent services
  -t, --timeout int   Specify a shutdown timeout in seconds
```

The project `/root/lab/m08/ud/ssr`:

```yaml
services:
  db:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    init: true
    environment:
      LEVEL: ${LEVEL:-1}
  web:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    init: true
    depends_on:
      db:
        condition: service_started
        restart: true
  side:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    init: true
    depends_on: [db]
```

### `stop` and `start`

```console runnable
$ docker compose up -d 2>&1 | tail -1
 Container ssr-side-1 Started 
$ docker compose stop db; docker compose ps -a --format "{{.Service}} {{.State}}"
 Container ssr-db-1 Stopping 
 Container ssr-db-1 Stopped 
db exited
side running
web running
$ docker compose start web; docker compose ps -a --format "{{.Service}} {{.State}}"
 Container ssr-db-1 Starting 
 Container ssr-db-1 Started 
db running
side running
web running
$ docker compose stop; docker compose start side; docker compose ps -a --format "{{.Service}} {{.State}}"
 Container ssr-side-1 Stopping 
 Container ssr-web-1 Stopping 
 Container ssr-web-1 Stopped 
 Container ssr-side-1 Stopped 
 Container ssr-db-1 Stopping 
 Container ssr-db-1 Stopped 
 Container ssr-db-1 Starting 
 Container ssr-db-1 Started 
 Container ssr-side-1 Starting 
 Container ssr-side-1 Started 
db running
side running
web exited
$ docker compose stop nope; echo "exit $?"
no such service: nope
exit 1
```

- **`stop db`** stopped `db` only. `web` and `side`, which depend on it, kept running.
- **`start web`** started `db`, the dependency that was stopped; `web` was already running.
- **`stop`** with no service stops everything, dependents first (`side` and `web`, then `db`). **`start side`** then started `db` and `side`, and not `web`: `start` includes dependencies, not dependents.

### `restart`

```console runnable
$ docker compose start; docker compose restart db
 Container ssr-web-1 Starting 
 Container ssr-web-1 Started 
 Container ssr-db-1 Restarting 
 Container ssr-db-1 Started 
 Container ssr-web-1 Restarting 
 Container ssr-web-1 Started 
$ docker compose restart --no-deps db
 Container ssr-db-1 Restarting 
 Container ssr-db-1 Started 
$ docker compose restart side
 Container ssr-side-1 Restarting 
 Container ssr-side-1 Started 
$ LEVEL=5 docker compose restart db >/dev/null 2>&1; docker compose exec db printenv LEVEL
1
```

- **`restart db`** restarted `db` and then `web`, because `web` depends on it with `restart: true`. `side`, a plain `depends_on`, was left alone.
- **`--no-deps`** restarts only the named services.
- **`restart side`** restarted `side` alone: nothing depends on it.
- `LEVEL=5` had no effect: `restart` restarts the same container with its old configuration. The reference: "If you make changes to your `compose.yml` configuration, these changes are not reflected after running this command." Use `up -d` to apply changes.

From the source (`pkg/compose/restart.go`, `prepareRestartProject`):

```go
if options.NoDeps {
	project, err = project.WithSelectedServices(options.Services, types.IgnoreDependencies)
	if err != nil {
		return nil, err
	}
}

// ignore depends_on relations which are not impacted by restarting service or not required
project, err = project.WithServicesTransform(func(_ string, s types.ServiceConfig) (types.ServiceConfig, error) {
	for name, r := range s.DependsOn {
		if !r.Restart {
			delete(s.DependsOn, name)
		}
	}
	return s, nil
})
if err != nil {
	return nil, err
}

if len(options.Services) != 0 {
	project, err = project.WithSelectedServices(options.Services, types.IncludeDependents)
	if err != nil {
		return nil, err
	}
}
```

Only `depends_on` entries with `restart: true` are kept, then the named services are selected **with their dependents**. That is why `restart db` included `web` and not `side`. The restart itself calls the daemon's restart with the `-t` timeout, and runs the service's `pre_stop` and `post_start` hooks around it (lifecycle hooks, in the Compose in depth module).

`restart` also starts containers that are stopped:

```console runnable
$ docker compose stop side 2>/dev/null; docker compose restart side; docker compose ps -a --format "{{.Service}} {{.State}}"
 Container ssr-side-1 Restarting 
 Container ssr-side-1 Started 
db running
side running
web running
```

A summary of what each command does to the other services:

| Command | Dependencies (`depends_on` of the named service) | Dependents (services that depend on it) |
| --- | --- | --- |
| `up SERVICE` | created and started | not touched |
| `up`, when a dependency is recreated | recreated if its configuration changed | stopped and started again if `restart: true` |
| `start SERVICE` | started | not started |
| `stop SERVICE` | not stopped | not stopped |
| `restart SERVICE` | not restarted | restarted if `restart: true` (not with `--no-deps`) |
| `down SERVICE` | not removed | not removed |

```quiz
id: restart-deps
question: "`web` depends on `db` with `restart: true`; `worker` depends on `db` with no options. What does `docker compose restart db` restart?"
options:
  - text: "`db`, then `web`"
    correct: true
  - "`db` only"
  - "`db`, `web` and `worker`"
  - "`db`, and it recreates `web` and `worker`"
explain: "`restart` keeps only the `depends_on` entries with `restart: true` and adds the dependents of the named services. `--no-deps` restarts `db` alone."
```

```quiz
id: restart-config
question: "You change a service's `environment` in `compose.yaml`. Which command applies the change?"
options:
  - text: "`docker compose up -d`"
    correct: true
  - "`docker compose restart`"
  - "`docker compose stop` then `docker compose start`"
  - "`docker compose restart --no-deps`"
explain: "`restart`, `stop` and `start` reuse the existing containers. `up` compares the config hash and recreates the container."
```

## Practice

```command
id: up-wait-timeout
question: "Start the project in the background and return only when every service is running, or healthy if it has a healthcheck, giving up after 60 seconds."
accept:
  - docker compose up --wait --wait-timeout 60
  - docker compose up --wait-timeout 60 --wait
  - docker compose up -d --wait --wait-timeout 60
pattern: '^docker compose up( -d| --detach)?( --wait --wait-timeout[ =]60| --wait-timeout[ =]60 --wait)$'
```

```task
id: precise-down
title: Take a project down precisely
goal: |
  The project in `/root/lab/m08/td` is running, and so is a one-off container, `td-shell`, started with `docker compose run -d`. With **one** `docker compose down` command, run in `/root/lab/m08/td`, remove:

  - every container of the project, `td-shell` included;
  - the project's network;
  - the named volume `td_data`;
  - the image `td-app:v1`, which the project builds.

  Keep the external volume `td-keep`, and keep `busybox:1.37`, which other projects use.
setup: |
  docker compose -p td down -v --remove-orphans -t 0 >/dev/null 2>&1
  docker rmi td-app:v1 >/dev/null 2>&1
  docker volume rm td-keep >/dev/null 2>&1
  rm -rf /root/lab/m08/td && mkdir -p /root/lab/m08/td
  printf 'FROM busybox:1.37\nCMD ["sleep", "infinity"]\n' > /root/lab/m08/td/Dockerfile
  printf 'services:\n  db:\n    image: busybox:1.37\n    command: ["sleep", "infinity"]\n    init: true\n    volumes:\n      - data:/data\n      - keep:/keep\n  app:\n    build: .\n    image: td-app:v1\n    init: true\n    depends_on: [db]\nvolumes:\n  data: {}\n  keep:\n    external: true\n    name: td-keep\n' > /root/lab/m08/td/compose.yaml
  docker volume create td-keep >/dev/null
  cd /root/lab/m08/td && docker compose up -d >/dev/null 2>&1
  cd /root/lab/m08/td && docker compose run -d --name td-shell db sleep 600 >/dev/null 2>&1
hints:
  - "A plain `down` ignores one-off containers such as `td-shell`. Which flag makes it remove them, running or not?"
  - "`-v` removes the named volumes of the file; external volumes are never removed."
  - "`--rmi local` removes the images Compose built for the project, whatever their tag. `--rmi all` would also remove `busybox:1.37`."
checks:
  - name: No container of the project is left, td-shell included
    run: docker ps -aq --filter label=com.docker.compose.project=td | wc -l
    expect: "0"
  - name: The project's network is gone
    run: docker network ls -q --filter label=com.docker.compose.project=td | wc -l
    expect: "0"
  - name: td_data is gone and td-keep is kept
    run: docker volume ls -q --filter name=td | sort | xargs
    expect: td-keep
  - name: td-app:v1 is gone and busybox:1.37 is kept
    run: echo "td-app $(docker image ls -q td-app:v1 | wc -l) busybox $(docker image ls -q busybox:1.37 | wc -l)"
    expect: td-app 0 busybox 1
solution: |
  cd /root/lab/m08/td
  docker compose down --remove-orphans -v --rmi local
```

```exercise
id: fix-wait-project
title: Make `up --wait` succeed
prompt: |
  In `/root/lab/m08/ex3`, `docker compose up --wait` must return 0, with `api` healthy and `seed`, a one-shot job, having run to completion (exit 0) before `api` starts. Right now it fails. Fix `compose.yaml`, keeping both services, their commands, their volume and `api`'s healthcheck test.
file: /root/lab/m08/ex3/compose.yaml
lang: yaml
starter: |
  services:
    seed:
      image: busybox:1.37
      command: ["sh", "-c", "echo seeded > /shared/seed"]
      volumes:
        - shared:/shared
    api:
      image: busybox:1.37
      command: ["sh", "-c", "sleep 2; touch /tmp/ready; sleep infinity"]
      init: true
      volumes:
        - shared:/shared
      healthcheck:
        test: ["CMD", "test", "-f", "/tmp/ready"]
        interval: 1s
        retries: 1
  volumes:
    shared: {}
before: |
  docker compose -p ex3 down -v -t 0 >/dev/null 2>&1
  mkdir -p /root/lab/m08/ex3
checks:
  - name: "`docker compose up --wait` returns 0"
    run: |
      cd /root/lab/m08/ex3
      out=$(docker compose up --wait 2>&1); c=$?
      echo "exit $c"
      [ "$c" -eq 0 ] || printf '%s\n' "$out" | tail -3
    expect: exit 0
  - name: api is healthy
    run: "docker inspect -f '{{.State.Health.Status}}' ex3-api-1 2>&1"
    expect: healthy
  - name: seed ran and exited 0
    run: "docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' ex3-seed-1 2>&1"
    expect: exited 0
  - name: api reads the file seed wrote
    run: docker exec ex3-api-1 cat /shared/seed 2>&1
    expect: seeded
solution: |
  services:
    seed:
      image: busybox:1.37
      command: ["sh", "-c", "echo seeded > /shared/seed"]
      volumes:
        - shared:/shared
    api:
      image: busybox:1.37
      command: ["sh", "-c", "sleep 2; touch /tmp/ready; sleep infinity"]
      init: true
      volumes:
        - shared:/shared
      depends_on:
        seed:
          condition: service_completed_successfully
      healthcheck:
        test: ["CMD", "test", "-f", "/tmp/ready"]
        interval: 1s
        retries: 10
  volumes:
    shared: {}
```

```mistakes Common mistakes
- **Checking for status 0 after Ctrl-C.** An interrupted `up` returns 130, not the 0 the reference promises.
- **Pressing Ctrl-C twice with the menu off and waiting for the kill.** Only the menu turns the second Ctrl-C into a kill; without it, the graceful stop runs to the end.
- **Using `up -t` to make Ctrl-C faster.** The Ctrl-C stop ignores `-t`; set `stop_grace_period` on the service.
- **Signalling `docker compose` three times from a script.** The third signal kills Compose in the middle of its stop and leaves containers running.
- **Expecting `up web` to stop `db` when `web` exits.** `up` only stops the other containers when you interrupt it; otherwise the dependencies keep running.
- **Adding `--no-attach job` to a run that relies on `--abort-on-container-exit`.** The abort flags only watch attached (or named) services, so `job`'s exit is ignored.
- **Running `up --wait` with a one-shot job nothing depends on.** It fails with `exited (0)`. Depend on the job with `service_completed_successfully`, or name the services to wait for.
- **Reading a passing `--wait` as "working" without a healthcheck.** A crash-looping container with `restart: always` passes.
- **Expecting `restart` to apply changes to the Compose file.** It restarts the old containers; `up -d` recreates them.
- **Running `down` then `up` on a service with an anonymous volume, again and again.** Each round leaves one unused volume behind, and so does `up -V`; `down -v` cannot find them later. Use named volumes, and `docker volume prune`.
- **Trusting the help's "`local` removes only images that don't have a custom tag".** `--rmi local` removes every image Compose built for the project, custom tag or not.
- **Typing `--pull policy`, the default the help shows.** It is refused; leave `--pull` out to use each service's `pull_policy`.
- **Using `--quiet-pull` to hide build output.** It does not; use `--quiet-build`.
- **Expecting a plain `down` to stop `docker compose run` sessions.** It ignores one-off containers; `down --remove-orphans` removes them, running ones included.
- **Running `docker compose -p NAME down SERVICE` with a typo.** Without a file, an unknown service is logged at info level and the command returns 0.
```
