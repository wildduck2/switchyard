---
id: pre-start-init-containers
title: "Init containers with pre_start"
summary: "`pre_start` gives one service a list of init containers: each step runs in its own short-lived container, one after the other, after the service's container is created and before it starts, and a step that exits with anything but 0 keeps the service from starting. This lesson runs every part of it with real output: the ephemeral containers and their labels, where their output goes (nowhere you can see, and why), what a failing step leaves behind and who removes it, every field of a step and what it does not inherit from the service, which volumes, secrets, networks and names a step shares with the service, exactly when a step runs again, how hook images are pulled and pinned, and when a one-shot service is still the better tool. It also shows four places where the docs and the reference are wrong."
minutes: 40
objectives:
  - Write `pre_start` steps with `command`, `image`, `user`, `working_dir`, `environment` and `privileged`, and predict the user, directory, entrypoint and environment each step runs with
  - Find, read and remove the container a failing step leaves behind, and explain why its output never appears in `up`
  - Predict which volumes, secrets, networks and DNS names a step can use
  - Predict exactly which commands run the steps again, and write steps that can run many times
  - Pull and pin hook images, and choose between `pre_start` and a one-shot service
sources:
  - title: Use init containers in Compose
    url: https://docs.docker.com/compose/how-tos/init-containers/
  - title: "Services: pre_start"
    url: https://docs.docker.com/reference/compose-file/services/#pre_start
  - title: Use lifecycle hooks
    url: https://docs.docker.com/compose/how-tos/lifecycle/
resources:
  - title: Compose source
    url: https://github.com/docker/compose/tree/main/pkg/compose
    kind: tool
    note: "pkg/compose/pre_start.go (the step containers), service_containers.go (when steps run), down.go (removing kept step containers), pull.go (hook image pulls) and cmd/compose/config.go (digest pinning). Quoted here from v5.5.1."
---

The lifecycle hooks lesson ran work next to a service in two ways: an **init service**, a whole service that runs to completion before the others start, and the `post_start` and `pre_stop` **hooks**, which run commands inside the service's own container. `pre_start` is a third way, and it sits between the two. Like an init service, each step is a separate container that must finish with status 0. Like a hook, it belongs to one service: it has no name of its own, does not show up in `docker compose ps`, and inherits the service's image unless it names another one.

From the docs:

> Init containers are short-lived containers that run before a service's main container starts. They execute sequentially, each running to completion before the next begins. If any step exits with a non-zero code, the service will not start.

Every capture below ran in `~/lab/ps` with Docker CLI 29.8.1 and Compose v5.5.1, on `busybox:1.37` unless the capture says otherwise. Two things apply to all of them:

- Lines that start with a space, such as ` Container basic-app-1 Started `, are Compose's progress events. Without a terminal they are printed one per line, and each `Creating` and `Created` line of a network or volume appears twice.
- A step's container gets a random Docker name, like any container started without `--name`, so the names below (`thirsty_wescoff`, `charming_jones`) change on every run.

## A first init container

This project has a database, `db`, with a healthcheck, and an application, `app`, with two steps. The first step stands in for a schema migration and the second for loading seed data. Both write a line to the named volume `data`, and `app`'s main command prints the file when it starts:

```yaml
services:
  db:
    image: busybox:1.37
    command: ["sh", "-c", "sleep 1; touch /tmp/ok; sleep infinity"]
    init: true
    healthcheck:
      test: ["CMD", "test", "-f", "/tmp/ok"]
      interval: 1s
  app:
    image: busybox:1.37
    command: ["sh", "-c", "cat /data/steps; sleep infinity"]
    init: true
    volumes:
      - data:/data
    depends_on:
      db:
        condition: service_healthy
    pre_start:
      - command: ["sh", "-c", "echo migrate >> /data/steps; echo migrated"]
      - command: ["sh", "-c", "echo seed >> /data/steps; echo seeded"]
volumes:
  data: {}
```

- **`pre_start`** is a list. Each item is one step, and the steps run in the order they are written.
- **`command`** is what the step runs. Neither step names an `image`, so both run in `busybox:1.37`, the service's image.
- `depends_on` still applies to the service as a whole. The steps run after `db` is healthy, so a real migration step could connect to the database.

```console runnable
$ docker compose up -d
 Network basic_default Creating 
 Network basic_default Creating 
 Volume basic_data Creating 
 Volume basic_data Creating 
 Volume basic_data Created 
 Volume basic_data Created 
 Network basic_default Created 
 Network basic_default Created 
 Container basic-db-1 Creating 
 Container basic-db-1 Created 
 Container basic-app-1 Creating 
 Container basic-app-1 Created 
 Container basic-db-1 Starting 
 Container basic-db-1 Started 
 Container basic-db-1 Waiting 
 Container basic-db-1 Healthy 
 Container basic-app-1 Starting 
 Container basic-app-1 Started 
```

Nothing in this output mentions a step. The steps ran between ` Container basic-app-1 Starting ` and ` Container basic-app-1 Started `, but `up` prints no progress line for them. The Engine's events show them. `--since` is the Unix time taken just before the `up`, `--until $(date +%s)` makes the command stop at the current time instead of waiting for new events, and `grep -v exec_` hides the `exec_create`, `exec_start` and `exec_die` events of `db`'s healthcheck:

```console runnable
$ docker events --since 1790742107 --until $(date +%s) --filter type=container --format '{{.Action}} {{.Actor.Attributes.name}}' | grep -v exec_
create basic-db-1
create basic-app-1
start basic-db-1
health_status: healthy basic-db-1
create thirsty_wescoff
start thirsty_wescoff
die thirsty_wescoff
destroy thirsty_wescoff
create modest_hopper
start modest_hopper
die modest_hopper
destroy modest_hopper
start basic-app-1
```

Read it from the top:

- **`create basic-db-1`, `create basic-app-1`**: `up` creates every container of the project first, `app`'s included. A step needs the service's container to exist, because it borrows that container's volumes.
- **`start basic-db-1`, `health_status: healthy basic-db-1`**: `app` depends on `db` being healthy, so nothing happens for `app` until the healthcheck passes.
- **`create`, `start`, `die`, `destroy thirsty_wescoff`**: step 0. Compose creates a new container for it, starts it, waits for it to exit (`die`), and removes it (`destroy`) because it exited with 0.
- **`modest_hopper`**: step 1, in its own new container. It starts only after step 0's container has been removed.
- **`start basic-app-1`**: the service's own container starts last. If `app` had `post_start` hooks, they would run now, inside `basic-app-1`.

The steps are gone once they succeed, so the project looks like any other:

```console runnable
$ docker compose ps -a --format "{{.Name}} {{.Status}}"
basic-app-1 Up 1 second
basic-db-1 Up 2 seconds (healthy)
$ docker ps -a --format "{{.Names}}"
basic-app-1
basic-db-1
$ docker compose logs app
app-1  | migrate
app-1  | seed
```

- `ps -a` includes stopped containers, and still lists only the two services. A successful step leaves no container behind, not even an exited one.
- `logs app` shows what `app`'s own `cat /data/steps` printed: both steps wrote to the volume, in order, before `app` started.

```diagram compose-pre-start
Every container is created first; the dependency conditions are met; then each step of app runs in its own container and is removed when it exits 0; app's container starts last.
```

## Where a step's output goes

The steps also printed `migrated` and `seeded` on their standard output. Those two words appear nowhere above, and they do not appear in an attached `up` either:

```console runnable
$ cat ~/att.log
 Network basic_default Creating 
 Volume basic_data Creating 
 Network basic_default Creating 
 Volume basic_data Creating 
 Volume basic_data Created 
 Volume basic_data Created 
 Network basic_default Created 
 Network basic_default Created 
 Container basic-db-1 Creating 
 Container basic-db-1 Created 
 Container basic-app-1 Creating 
 Container basic-app-1 Created 
Attaching to app-1, db-1
 Container basic-db-1 Starting 
 Container basic-db-1 Started 
 Container basic-db-1 Waiting 
 Container basic-db-1 Healthy 
 Container basic-app-1 Starting 
app-1  | migrate
app-1  | seed
 Container basic-app-1 Started 
app-1 exited with code 143
db-1 exited with code 143
```

`~/att.log` holds the output of a plain `docker compose up`, run in the background and stopped with `docker compose stop -t 1` from another shell. `app-1  | migrate` and `app-1  | seed` come from `app`'s own `cat`, not from the steps. `exited with code 143` is 128 + 15: the stop sent SIGTERM (signal 15), and it ended each container's main process.

Compose means to show the steps' output. From the source (`pkg/compose/pre_start.go`), each step's log lines are sent to the display under the name `app pre_start[0] ->`:

```go
	source := fmt.Sprintf("%s pre_start[%d] ->", service.Name, index)
	logs, err := s.apiClient().ContainerLogs(ctx, containerID, client.ContainerLogsOptions{
		ShowStdout: true,
		ShowStderr: true,
		Follow:     true,
	})
```

and the same stream fills a buffer with the last lines of the step, which the error of a failing step should include (a comment in the source: "The log stream is always opened even when listener is nil, so the tail is populated in detached mode and can appear in error messages"). The stream is opened **before** the container is started, so that a step that exits fast cannot finish before Compose starts reading. The Engine does not follow the logs of a container that is not running when the request arrives; it sends what the container has printed so far, which is nothing, and closes the stream. The same thing, with the `docker` CLI:

```console runnable
$ docker create --name lf busybox:1.37 sh -c "echo line one; sleep 1; echo line two"
136debc0d557c1f8ec412523a0e9b6cd317bc1d322981fcb106155be20fe7c92
$ docker start lf
lf
$ cat ~/lf.log
logs -f returned
$ docker logs lf
line one
line two
```

- `docker logs -f lf` was started in the background right after `docker create`, with its output going to `~/lf.log` and `logs -f returned` written after it exited.
- It returned at once, without a single line, although `-f` means "keep following".
- The container did print both lines; a `docker logs` after the fact shows them.

So with Compose v5.5.1, a step's output is never displayed, and it is missing from the error message too, as the next section shows. To see what a step printed, make it write to a volume the service can read, or read its container with `docker logs` when it fails.

```quiz
id: step-output
question: "A step runs `./manage.py migrate`, which prints each migration it applies. Where do you see those lines after a successful `docker compose up`?"
options:
  - text: "Nowhere: the step's container was removed, and Compose v5.5.1 never shows a step's output"
    correct: true
  - text: "In `docker compose logs app`, prefixed with `app pre_start[0] ->`"
    why: "That prefix is what the source means to print, but the log stream is opened before the step starts and the Engine closes it at once. `docker compose logs` only reads the service's own containers."
  - text: "In the attached `up` output, between `Starting` and `Started`"
    why: "The attached output shows nothing from the steps; the lines there come from the service's own container."
  - text: "In `docker logs` of the step's container"
    why: "A successful step's container is removed right after it exits, so there is nothing left to read."
explain: "To keep a step's output, write it to a shared volume. When a step fails, its container is kept and `docker logs` shows everything it printed."
```

## When a step fails

The project in `~/lab/ps/fail` has three steps. The second one prints a line on standard output and one on standard error, then exits with 3. `web` depends on `app`:

```yaml
services:
  app:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    init: true
    pre_start:
      - command: ["sh", "-c", "echo step one ok"]
      - command: ["sh", "-c", "echo checking schema; echo 'schema is broken' >&2; exit 3"]
      - command: ["sh", "-c", "echo never runs"]
  web:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    init: true
    depends_on: [app]
```

```console runnable
$ docker compose up -d; echo "exit $?"
 Network fail_default Creating 
 Network fail_default Creating 
 Network fail_default Created 
 Network fail_default Created 
 Container fail-app-1 Creating 
 Container fail-app-1 Created 
 Container fail-web-1 Creating 
 Container fail-web-1 Created 
service "app" pre_start[1] exited with code 3 (hook container 4c666bb1a46c retained for inspection)
exit 1
```

- **`pre_start[1]`** is the step's position in the list, counted from 0: the second step failed. The first step ran and succeeded; the third never ran.
- **`exited with code 3`** is the step's exit status. `up` itself returns 1.
- **`hook container 4c666bb1a46c retained for inspection`**: a failed step's container is kept, and this is the start of its ID.
- The source adds the last lines of the step's output between the exit code and the parenthesis, `exited with code 3: <output> (hook container …)`, when it has any. Because the log stream closed at once, it has none, and `schema is broken` is missing from the message.

Neither service was started:

```console runnable
$ docker compose ps -a --format "{{.Name}} {{.State}}"
fail-app-1 created
fail-web-1 created
$ docker ps -a --format "{{.Names}} {{.Status}} {{.Label \"com.docker.compose.hook\"}}"
charming_jones Exited (3) Less than a second ago pre_start
fail-web-1 Created 
fail-app-1 Created 
```

- `app` is `created`: its container exists, but a failed step means it is never started.
- `web` is `created` too. It depends on `app`, and `up` stopped when `app` failed.
- `charming_jones` is the kept step container. `docker compose ps -a` does not list it; plain `docker ps -a` does. The third column is its `com.docker.compose.hook` label.

The kept container is an ordinary stopped container, so the usual commands work on it:

```console runnable
$ docker logs 4c666bb1a46c
checking schema
schema is broken
$ docker inspect -f '{{.State.ExitCode}} {{json .Config.Cmd}}' 4c666bb1a46c
3 ["sh","-c","echo checking schema; echo 'schema is broken' >&2; exit 3"]
$ docker inspect -f '{{json .Config.Labels}}' 4c666bb1a46c
{"com.docker.compose.hook":"pre_start","com.docker.compose.project":"fail","com.docker.compose.service":"app","com.docker.compose.version":"5.5.1"}
$ docker inspect -f '{{.HostConfig.AutoRemove}} {{json .HostConfig.VolumesFrom}} {{.HostConfig.NetworkMode}}' 4c666bb1a46c
false ["4feaafe5f83039ed9dd0235cff3dc7ee7452e0092ae8d1658ad64df4dc780ec2"] fail_default
```

- **`docker logs`** shows both lines the step printed, standard output and standard error mixed, which is what the error message left out.
- **`.Config.Cmd`** is the step's `command`, exactly as written in the file.
- **The labels** are the only four Compose sets on a step container. `com.docker.compose.hook` is `pre_start`, and `project` and `service` say whose step it is. A service's own containers also carry `com.docker.compose.config-hash`, `container-number`, `oneoff` and more; `docker compose ps` only lists containers with those, which is why it never shows a step.
- **`AutoRemove`** is `false`: the step is not run with `--rm`. Compose removes a successful step's container itself, and keeps a failed one on purpose.
- **`VolumesFrom`** holds the full ID of `fail-app-1`. A step borrows every mount of the service's container, the way `docker run --volumes-from` does; the section on sharing below shows what that includes.
- **`NetworkMode`** is `fail_default`, the service's network.

A container to look at is useful, but nothing about it is permanent. Running `up` again removes it before the steps run again, and `docker compose down` removes it too:

```console runnable
$ docker compose up; echo "exit $?"
Attaching to app-1, web-1
service "app" pre_start[1] exited with code 3 (hook container 8045cdf7b4a9 retained for inspection)
exit 1
$ docker ps -a --format "{{.Names}} {{.Status}} {{.Label \"com.docker.compose.hook\"}}"
elated_clarke Exited (3) Less than a second ago pre_start
fail-web-1 Created 
fail-app-1 Created 
$ docker compose down
 Container fail-web-1 Stopping 
 Container fail-web-1 Stopped 
 Container fail-web-1 Removing 
 Container fail-web-1 Removed 
 Container fail-app-1 Stopping 
 Container fail-app-1 Stopped 
 Container fail-app-1 Removing 
 Container fail-app-1 Removed 
 Network fail_default Removing 
 Network fail_default Removed 
$ docker ps -a --format "{{.Names}} {{.Status}}"
```

- The attached `up` printed `Attaching to app-1, web-1` and then the same kind of error. The containers already existed, so there were no `Creating` lines.
- `charming_jones` is gone and `elated_clarke` has taken its place: before running the steps, Compose removes every step container with the same project, service and `pre_start` labels.
- `down` removed `elated_clarke` without a progress line of its own; the last `docker ps -a` lists nothing. From the source (`pkg/compose/down.go`), the kept containers are "created without a ConfigHashLabel, so getContainers and the normal teardown path never see them; without this step they would survive compose down".

The ID in the error message changes on every run, so a script is better off finding the kept container by its label:

```command
id: find-kept-steps
question: "List every container, running or not, that Compose kept after a failed `pre_start` step, in any project."
accept:
  - docker ps -a --filter label=com.docker.compose.hook=pre_start
  - docker ps --all --filter label=com.docker.compose.hook=pre_start
  - docker container ls -a --filter label=com.docker.compose.hook=pre_start
  - docker ps -a --filter "label=com.docker.compose.hook=pre_start"
pattern: '^docker (ps|container ls|container ps|container list) (-a|--all) (--filter|-f)[ =]"?label=com\.docker\.compose\.hook=pre_start"?$'
```

### Two failing services, and who removes what

When two services' steps fail in the same `up`, the message names only one. Here `a` and `b` each have one step, which exits with 4 and 5:

```yaml
services:
  a:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    pre_start:
      - command: ["sh", "-c", "echo a failed; exit 4"]
  b:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    pre_start:
      - command: ["sh", "-c", "echo b failed; exit 5"]
```

```console runnable
$ docker compose up -d; echo "exit $?"
 Network keep_default Creating 
 Network keep_default Creating 
 Network keep_default Created 
 Network keep_default Created 
 Container keep-b-1 Creating 
 Container keep-a-1 Creating 
 Container keep-a-1 Created 
 Container keep-b-1 Created 
service "a" pre_start[0] exited with code 4 (hook container 09c118a847aa retained for inspection)
exit 1
$ docker events --since 1790742384 --until $(date +%s) --filter type=container --format '{{.Action}} {{.Actor.Attributes.name}} {{.Actor.Attributes.exitCode}}'
create keep-b-1 <no value>
create keep-a-1 <no value>
create zen_leakey <no value>
create hardcore_hodgkin <no value>
start hardcore_hodgkin <no value>
start zen_leakey <no value>
die hardcore_hodgkin 4
die zen_leakey 5
```

`a` and `b` do not depend on each other, so their steps ran at the same time, and both failed: `die … 4` and `die … 5`. `up` reported the first error only. Look for kept containers by label rather than trusting the message to list them all.

Another run of the same project, after the same `up -d` had failed on `a`, shows which commands remove kept step containers:

```console runnable
$ docker compose up -d b; echo "exit $?"
service "b" pre_start[0] exited with code 5 (hook container d4ab303df147 retained for inspection)
exit 1
$ docker ps -a --format "{{.Names}} {{.Status}} {{.Label \"com.docker.compose.service\"}}"
affectionate_meninsky Exited (5) Less than a second ago b
hardcore_curran Exited (4) Less than a second ago a
keep-a-1 Created a
keep-b-1 Created b
$ docker compose rm -sf
 Container keep-a-1 Stopping 
 Container keep-b-1 Stopping 
 Container keep-a-1 Stopped 
 Container keep-b-1 Stopped 
Going to remove keep-a-1, keep-b-1
 Container keep-b-1 Removing 
 Container keep-a-1 Removing 
 Container keep-b-1 Removed 
 Container keep-a-1 Removed 
$ docker ps -a --format "{{.Names}} {{.Status}} {{.Label \"com.docker.compose.service\"}}"
affectionate_meninsky Exited (5) Less than a second ago b
hardcore_curran Exited (4) Less than a second ago a
$ docker compose down a
 Network keep_default Removing 
 Network keep_default Removed 
$ docker ps -a --format "{{.Names}} {{.Status}} {{.Label \"com.docker.compose.service\"}}"
affectionate_meninsky Exited (5) Less than a second ago b
$ docker compose down
$ docker ps -a --format "{{.Names}} {{.Status}} {{.Label \"com.docker.compose.service\"}}"
```

- **`up -d b`** replaced `b`'s kept container with a new one, `affectionate_meninsky`, and left `a`'s, `hardcore_curran`, alone. The clean-up before the steps only looks at the service being started.
- **`rm -sf`** stopped and removed the two service containers and ignored both step containers.
- **`down a`** removed `a`'s step container, silently, and not `b`'s: with service names, `down` only removes those services' kept steps. The service containers were already gone, so its only progress lines are for the network.
- **`down`** without names removed the rest. It printed nothing at all, because there was nothing else left to remove.

### Interrupting a step

The project in `~/lab/ps/slow` has one step that sleeps for 6 seconds. `docker compose up -d` ran in the background, and while the step was running:

```console runnable
$ docker compose ps -a --format "{{.Name}} {{.State}}"
slow-app-1 created
$ docker ps --format "{{.Names}} {{.Status}} {{.Label \"com.docker.compose.hook\"}}"
musing_williams Up 1 second pre_start
```

The service is `created` for as long as its steps run; the step's container is the only one running. Then the script sent SIGINT, the signal Ctrl-C sends, to the `docker` process running `up`:

```console runnable
$ cat ~/slow.log
 Network slow_back Creating 
 Network slow_back Creating 
 Network slow_front Creating 
 Network slow_front Creating 
 Volume slow_data Creating 
 Volume slow_data Creating 
 Volume slow_data Created 
 Volume slow_data Created 
 Network slow_back Created 
 Network slow_back Created 
 Network slow_front Created 
 Network slow_front Created 
 Container slow-app-1 Creating 
 Container slow-app-1 Created 

exit 130
$ docker ps -a --format "{{.Names}} {{.Status}} {{.Label \"com.docker.compose.hook\"}}"
slow-app-1 Created 
```

- `up` returned 130, 128 + 2 for SIGINT, with no error message.
- The step's container is gone. From the source: "Ctrl-C is a user cancellation, not a hook failure: remove the container and return the raw context error without decorating it with the tail or retaining the container for post-mortem inspection."
- `slow-app-1` stays `created`. The next `up` runs the step again from the start.

```quiz
id: kept-container
question: "`up` fails with `service \"api\" pre_start[2] exited with code 1 (hook container 5b1e0c7d2a44 retained for inspection)`. Which statement is true?"
options:
  - text: "Steps 0 and 1 succeeded and their containers were removed; `docker logs 5b1e0c7d2a44` shows what step 2 printed"
    correct: true
  - text: "Step 2 is the second step in the list"
    why: "Steps are counted from 0, so `pre_start[2]` is the third step."
  - text: "`docker compose ps -a` lists the kept container as an exited `api` container"
    why: "It has no config-hash or container-number label, so `docker compose ps` never lists it. `docker ps -a --filter label=com.docker.compose.hook=pre_start` does."
  - text: "The kept container stays until you remove it with `docker rm`"
    why: "The next `up` of `api` removes it before running the steps again, and `docker compose down` removes it too."
explain: "A failed step's container is kept for inspection only until Compose runs the steps again or takes the project down. Read it with `docker logs` and `docker inspect` in the meantime."
```

```quiz
id: two-failures
question: "Services `a` and `b` are independent and both have a failing step. `docker compose up -d` reports only `a`'s failure. What happened to `b`'s step?"
options:
  - text: "It ran and failed too; its container is kept and only the first error was reported"
    correct: true
  - text: "It never ran, because `up` stops at the first failing step"
    why: "Independent services start in parallel. The events showed both steps started and both died, with 4 and 5."
  - text: "It ran and its container was removed, because only the reported failure is kept"
    why: "Both containers were kept; `docker ps -a` listed one for each service."
explain: "Find kept steps by the `com.docker.compose.hook=pre_start` label instead of relying on the error message."
```

## The fields of a step

From the reference, a step takes seven fields:

> - `command`: The command to run. Optional when the chosen image's entrypoint already runs the intended command.
> - `image`: The image used for the ephemeral container. If omitted, the parent service's image is used.
> - `user`: The user to run the command. If not set, defaults to the user declared in `image` (or to the main service command's user when `image` is omitted).
> - `privileged`: Lets the `pre_start` command run with privileged access.
> - `working_dir`: The working directory in which to run the command. If not set, it is run in the same working directory as the main service command.
> - `environment`: Sets the environment variables to run the `pre_start` command. The command inherits the `environment` set for the service's main command, and this section lets you append or override values.
> - `per_replica: false`: Whether the step runs once for the service as a whole before any replica starts.

To test each one, the project in `~/lab/ps/fields` builds its own image. Its `WORKDIR` is `/img`, and its entrypoint script records who ran it in `/data/log` before running its arguments:

```console runnable
$ cat Dockerfile entry.sh
FROM busybox:1.37
WORKDIR /img
COPY --chmod=755 entry.sh /entry.sh
ENTRYPOINT ["/entry.sh"]
CMD ["sh", "-c", "echo image CMD ran >> /data/log; chmod 666 /data/log"]
#!/bin/sh
echo "entrypoint ran as $(id -u)" >> /data/log 2>/dev/null
exec "$@"
```

- **`echo "entrypoint ran as $(id -u)" >> /data/log 2>/dev/null`**: every container of this image, the service's and each step's, adds a line with its user ID before doing anything else. `2>/dev/null` hides the error if it cannot write.
- **`exec "$@"`** then runs the command the container was given, in place of the script.
- **`CMD`** is the image's default command: it adds a line and makes the log writable by every user.

The service overrides the image's user and working directory, and sets two variables:

```yaml
services:
  app:
    build: .
    image: psimg:1
    user: "1234:1234"
    working_dir: /srv
    environment:
      A: from-service
      B: from-service
    command: ["sleep", "infinity"]
    init: true
    volumes:
      - data:/data
    pre_start:
      - environment:
          C: unused
      - command: ["sh", "-c", "echo \"hook 1: user=$$(id -u) dir=$$(pwd) A=$$A B=$$B\" >> /data/log"]
      - command: ["sh", "-c", "echo \"hook 2: user=$$(id -u) dir=$$(pwd) A=$$A B=$$B\" >> /data/log"]
        user: "42"
        working_dir: /tmp
        environment:
          B: from-hook
      - command: ["sh", "-c", "echo \"hook 3: CapEff=$$(grep CapEff /proc/self/status | cut -f2)\" >> /data/log"]
        privileged: true
volumes:
  data: {}
```

- **Step 0** has no `command`, only an `environment` entry, so it runs the image's default command.
- **Step 1** sets nothing but `command`, and writes the user, directory and variables it sees.
- **Step 2** runs the same command with its own `user`, `working_dir` and a value for `B`.
- **Step 3** is `privileged` and writes its effective capability set, the `CapEff` line of `/proc/self/status`.
- **`$$`** is how a Compose file writes a literal `$`. With a single `$`, Compose would fill `$A` and `$(id -u)` in from the shell running `docker compose` when it reads the file, and warn that `A` is not set; the step would receive empty strings.

```console runnable
$ docker compose up -d --quiet-build; echo "exit $?"
 Image psimg:1 Pulling 
 Image psimg:1 failed to resolve reference "docker.io/library/psimg:1": docker.io/library/psimg:1: not found 
 Image psimg:1 Building 
 Image psimg:1 Built 
 Network fields_default Creating 
 Network fields_default Creating 
 Volume fields_data Creating 
 Volume fields_data Creating 
 Volume fields_data Created 
 Volume fields_data Created 
 Network fields_default Created 
 Network fields_default Created 
 Container fields-app-1 Creating 
 Container fields-app-1 Created 
 Container fields-app-1 Starting 
 Container fields-app-1 Started 
exit 0
$ docker compose exec app cat /data/log
entrypoint ran as 0
image CMD ran
entrypoint ran as 0
hook 1: user=0 dir=/img A=from-service B=from-service
entrypoint ran as 42
hook 2: user=42 dir=/tmp A=from-service B=from-hook
entrypoint ran as 0
hook 3: CapEff=000001ffffffffff
entrypoint ran as 1234
$ docker compose exec app sh -c "echo service: user=\$(id -u) dir=\$(pwd) CapEff=\$(grep CapEff /proc/self/status | cut -f2)"
service: user=1234 dir=/srv CapEff=0000000000000000
```

`Image psimg:1 Pulling` and `failed to resolve reference` come first because a service with both `image` and `build` is pulled before it is built (the up and down lesson showed this). Then, line by line in the log:

- **`entrypoint ran as 0`, `image CMD ran`**: step 0, with no `command`, ran the image's `ENTRYPOINT` with the image's `CMD` as its arguments, as `docker run psimg:1` would.
- **`entrypoint ran as 0`** again, before `hook 1`: step 1 has a `command`, and it still went through `/entry.sh`. A step's `command` replaces the image's `CMD` only; the image's `ENTRYPOINT` always runs, and a step has no `entrypoint` field to change it.
- **`hook 1: user=0 dir=/img`**: step 1 ran as root, the image's user, and in `/img`, the image's `WORKDIR`. The service runs as `1234` in `/srv`. **The reference is wrong here**: a step without `user` or `working_dir` does not get the service's.
- **`A=from-service B=from-service`**: a step does inherit the service's `environment`.
- **`hook 2: user=42 dir=/tmp A=from-service B=from-hook`**: `user` and `working_dir` on the step set its user and directory. Its `environment` is added to the service's, and wins for `B`.
- **`hook 3: CapEff=000001ffffffffff`**: a `privileged` step gets every capability. Each `f` is four capabilities; `1ff ffff ffff` is 41 bits set, one for each capability this kernel knows.
- **`entrypoint ran as 1234`**: the service's own container, which started after the steps, as `1234`.
- **`service: user=1234 dir=/srv CapEff=0000000000000000`**: the service, for comparison. It runs as a user other than root, so its effective set is empty.

The source (`pkg/compose/pre_start.go`) shows why step 1 got root and `/img`. The step's container is configured from the step alone, plus the service's environment:

```go
	cfg := &container.Config{
		Image:      image,
		Cmd:        hook.Command,
		User:       hook.User,
		WorkingDir: hook.WorkingDir,
		Env:        append(ToMobyEnv(service.Environment), ToMobyEnv(hook.Environment)...),
```

- **`Image`** is the step's `image`, or the service's image when the step has none.
- **`Cmd`** is the step's `command`. There is no `Entrypoint` line, so the image's entrypoint is used.
- **`User`** and **`WorkingDir`** come from the step. Left empty, the Engine uses the image's `USER` and `WORKDIR`, the same as a `docker run` without `-u` and `-w`.
- **`Env`** is the service's environment followed by the step's. When a name appears twice, the later value wins.

`docker compose config` shows the steps with one change: each step gets the service's image written in.

```console runnable
$ docker compose config --format json | jq -c ".services.app.pre_start"
[{"command":null,"image":"psimg:1","environment":{"C":"unused"}},{"command":["sh","-c","echo \"hook 1: user=$$(id -u) dir=$$(pwd) A=$$A B=$$B\" >> /data/log"],"image":"psimg:1"},{"command":["sh","-c","echo \"hook 2: user=$$(id -u) dir=$$(pwd) A=$$A B=$$B\" >> /data/log"],"image":"psimg:1","user":"42","working_dir":"/tmp","environment":{"B":"from-hook"}},{"command":["sh","-c","echo \"hook 3: CapEff=$$(grep CapEff /proc/self/status | cut -f2)\" >> /data/log"],"image":"psimg:1","privileged":true}]
```

- `"image":"psimg:1"` appears in all four steps although none of them set it.
- `"command":null` is step 0's missing command.
- The `$$` are kept, so the output is itself a valid Compose file.

### What a step does not take from the service

A step's container gets nothing else from the service. This service sets eleven more things, and has a step that fails with `false`, so that its container is kept to inspect:

```yaml
services:
  app:
    image: busybox:1.37
    entrypoint: ["sh", "-c"]
    command: ["sleep infinity"]
    init: true
    restart: always
    ports:
      - "8080:80"
    mem_limit: 64m
    cap_add: [NET_ADMIN]
    read_only: true
    hostname: apphost
    extra_hosts:
      - "api.example.com:10.0.0.9"
    labels:
      team: payments
    pre_start:
      - command: ["false"]
```

```console runnable
$ docker compose up -d; echo "exit $?"
 Network what_default Creating 
 Network what_default Creating 
 Network what_default Created 
 Network what_default Created 
 Container what-app-1 Creating 
 Container what-app-1 Created 
service "app" pre_start[0] exited with code 1 (hook container 50d5c69d093c retained for inspection)
exit 1
$ docker inspect -f 'Entrypoint={{json .Config.Entrypoint}} Cmd={{json .Config.Cmd}} Hostname={{.Config.Hostname}}' 50d5c69d093c
Entrypoint=null Cmd=["false"] Hostname=50d5c69d093c
$ docker inspect -f 'Init={{.HostConfig.Init}} Restart={{.HostConfig.RestartPolicy.Name}} Ports={{json .HostConfig.PortBindings}} Memory={{.HostConfig.Memory}}' 50d5c69d093c
Init=<nil> Restart=no Ports={} Memory=0
$ docker inspect -f 'CapAdd={{json .HostConfig.CapAdd}} ReadOnly={{.HostConfig.ReadonlyRootfs}} ExtraHosts={{json .HostConfig.ExtraHosts}}' 50d5c69d093c
CapAdd=null ReadOnly=false ExtraHosts=null
$ docker inspect -f 'Labels={{json .Config.Labels}}' 50d5c69d093c
Labels={"com.docker.compose.hook":"pre_start","com.docker.compose.project":"what","com.docker.compose.service":"app","com.docker.compose.version":"5.5.1"}
```

The same three `inspect` commands on the service's container:

```console runnable
$ docker inspect -f 'Entrypoint={{json .Config.Entrypoint}} Cmd={{json .Config.Cmd}} Hostname={{.Config.Hostname}}' what-app-1
Entrypoint=["sh","-c"] Cmd=["sleep infinity"] Hostname=apphost
$ docker inspect -f 'Init={{.HostConfig.Init}} Restart={{.HostConfig.RestartPolicy.Name}} Ports={{json .HostConfig.PortBindings}} Memory={{.HostConfig.Memory}}' what-app-1
Init=true Restart=always Ports={"80/tcp":[{"HostIp":"","HostPort":"8080"}]} Memory=67108864
$ docker inspect -f 'CapAdd={{json .HostConfig.CapAdd}} ReadOnly={{.HostConfig.ReadonlyRootfs}} ExtraHosts={{json .HostConfig.ExtraHosts}}' what-app-1
CapAdd=["CAP_NET_ADMIN"] ReadOnly=true ExtraHosts=["api.example.com:10.0.0.9"]
```

| Service setting | Service container | Step container |
| --- | --- | --- |
| `entrypoint: ["sh", "-c"]` | `["sh","-c"]` | `null`: the image's entrypoint (busybox has none) |
| `hostname: apphost` | `apphost` | the container's short ID |
| `init: true` | `true` | `<nil>`: no init process |
| `restart: always` | `always` | `no` |
| `ports: ["8080:80"]` | published | `{}`: nothing published |
| `mem_limit: 64m` | `67108864` bytes | `0`: no limit |
| `cap_add: [NET_ADMIN]` | `["CAP_NET_ADMIN"]` | `null` |
| `read_only: true` | `true` | `false`: a writable filesystem |
| `extra_hosts` | the entry | `null`: no extra `/etc/hosts` line |
| `labels: {team: payments}` | set | only the four Compose labels |

The pattern: a step takes its image, command, user, directory and privileges from its own fields, and **only** the environment, the mounts and the networks from the service. A step does not run under the service's memory limit or with its extra capabilities, and it can write to its root filesystem even when the service's is read-only.

### Values Compose refuses

`per_replica: true` passes validation and fails at `up`, after the containers are created:

```console runnable
$ docker compose config -q; echo "exit $?"
exit 0
$ docker compose up -d; echo "exit $?"
 Network rep_default Creating 
 Network rep_default Creating 
 Network rep_default Created 
 Network rep_default Created 
 Container rep-app-1 Creating 
 Container rep-app-1 Created 
service "app" pre_start[0]: per_replica is not yet supported; remove per_replica or set it to false
exit 1
$ docker compose ps -a --format "{{.Name}} {{.State}}"
rep-app-1 created
```

`config -q` checks the file against the schema, where `per_replica` is a valid boolean; only `up` knows that `true` is not implemented. `rep-app-1` stays `created`, like after any failed step.

Two mistakes the schema does catch, each with the message Compose prints:

```console runnable
$ docker compose config -q; echo "exit $?"
validating /home/learner/lab/ps/rep/compose.yaml: services.app.pre_start.0.command must be a null
exit 1
$ docker compose config -q; echo "exit $?"
validating /home/learner/lab/ps/rep/compose.yaml: services.app.pre_start.0 additional properties 'entrypoint' not allowed
exit 1
```

- The first file had `command: true`. YAML reads an unquoted `true` as a boolean, while a command must be a string, a list or null, and the message names only `null`. `command: "true"` or `command: ["true"]` is what was meant.
- The second file had `command: echo hi` with `entrypoint: sh`. A step has no `entrypoint`; to run something other than the image's entrypoint, use an image whose entrypoint suits the step.

```quiz
id: step-user
question: "A service runs as `user: \"1000\"` with `working_dir: /app`, in an image whose Dockerfile has no `USER` and `WORKDIR /`. A step without `user` or `working_dir` runs `touch marker`. As whom, and where?"
options:
  - text: "As root, in `/`: the image's user and working directory"
    correct: true
  - text: "As 1000, in `/app`, the same as the service"
    why: "That is what the reference says, but a step's container sets `User` and `WorkingDir` from the step only; the Engine then falls back to the image's."
  - text: "As 1000, in `/`"
    why: "Neither the user nor the directory comes from the service."
  - text: "It is refused: a step must set `user` when the service does"
    why: "Nothing requires it; the step just runs as the image's user."
explain: "Set `user` and `working_dir` on the step whenever it must match the service. Only `environment`, mounts and networks come from the service."
```

```quiz
id: step-entrypoint
question: "The service's image has `ENTRYPOINT [\"/docker-entrypoint.sh\"]`, and the service sets `entrypoint: [\"/app/run\"]` in the Compose file. A step with `command: [\"migrate\"]` runs what?"
options:
  - text: "`/docker-entrypoint.sh migrate`"
    correct: true
  - text: "`/app/run migrate`"
    why: "The service's `entrypoint` is not passed to the step's container, which has no `Entrypoint` of its own."
  - text: "`migrate` alone"
    why: "A step's `command` replaces the image's `CMD`, not its `ENTRYPOINT`."
explain: "A step always runs the entrypoint of its image, with `command` as the arguments. Use a different `image` for a step that must not go through it."
```

## What a step shares with the service

From the docs, a step "joins the same networks as the service, so it can reach services declared in `depends_on`", and "shares the service's volume mounts, so files written to a shared volume are immediately visible to the service". This project tests every kind of mount, both kinds of secret and two networks, with `app` scaled to two replicas:

```yaml
services:
  db:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    init: true
    networks: [back]
  app:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    init: true
    scale: 2
    networks: [front, back]
    depends_on: [db]
    volumes:
      - data:/data
      - ./site:/site
      - /anon
    tmpfs: /scratch
    secrets: [from_file, from_env]
    pre_start:
      - command:
          - sh
          - -c
          - |
            for d in /data /site /anon /scratch; do echo hook > $$d/marker; done
            echo "hook ip: $$(hostname -i)" >> /data/net
            echo "app resolves to: $$(nslookup app | awk '/^Address/ && !/:53/ {print $$2}' | xargs)" >> /data/net
            echo "db resolves to: $$(nslookup db | awk '/^Address/ && !/:53/ {print $$2}' | xargs)" >> /data/net
            ls /run/secrets >> /data/net 2>&1
networks:
  front: {}
  back: {}
volumes:
  data: {}
secrets:
  from_file:
    file: ./s.txt
  from_env:
    environment: TOKEN
```

- **The four mounts**: `data` is a named volume, `./site` a bind mount, `/anon` an anonymous volume (one per replica) and `/scratch` a tmpfs.
- **The two secrets**: `from_file` is read from `./s.txt`; `from_env` is taken from the variable `TOKEN` in the shell that runs `docker compose`, which was exported as `TOKEN=from-env`.
- **The step** writes `hook` into a file on each mount, then records its own IP address, what the names `app` and `db` resolve to, and which secrets it can see. The `awk` keeps the `Address` lines of `nslookup`'s answer and drops the DNS server's own address, which ends in `:53`.

```console runnable
$ docker compose up -d; echo "exit $?"
 Network share_back Creating 
 Network share_back Creating 
 Volume share_data Creating 
 Volume share_data Creating 
 Network share_front Creating 
 Network share_front Creating 
 Volume share_data Created 
 Volume share_data Created 
 Network share_back Created 
 Network share_back Created 
 Container share-db-1 Creating 
 Network share_front Created 
 Network share_front Created 
 Container share-db-1 Created 
 Container share-app-2 Creating 
 Container share-app-1 Creating 
 Container share-app-2 Created 
 Container share-app-1 Created 
 Container share-db-1 Starting 
 Container share-db-1 Started 
 Container share-app-1 Starting 
 Container share-app-1 Started 
 Container share-app-2 Starting 
 Container share-app-2 Started 
exit 0
$ docker compose exec app cat /data/net
hook ip: 172.18.0.3
app resolves to: 172.18.0.3
db resolves to: 172.18.0.2
from_file
```

- **`db resolves to: 172.18.0.2`**: the step is on `back`, `db`'s network, and reaches `db` by name.
- **`app resolves to: 172.18.0.3`**: the step's own address. Both replicas of `app` were created but not started, and a container that is not running has no DNS entry, so while the steps run, the service's name points at the step itself. A step that calls `http://app/` talks to itself.
- **`from_file`** only: the step sees the secret that comes from a file, not the one from the environment.

Each replica then reads the four markers:

```console runnable
$ docker compose exec --index 1 app sh -c 'for d in /data /site /anon /scratch; do echo "$d: $(cat $d/marker 2>&1)"; done; hostname -i'
/data: hook
/site: hook
/anon: hook
/scratch: cat: can't open '/scratch/marker': No such file or directory
172.20.0.2
$ docker compose exec --index 2 app sh -c 'for d in /data /site /anon /scratch; do echo "$d: $(cat $d/marker 2>&1)"; done; hostname -i'
/data: hook
/site: hook
/anon: cat: can't open '/anon/marker': No such file or directory
/scratch: cat: can't open '/scratch/marker': No such file or directory
172.18.0.4
$ docker compose exec --index 1 app ls /run/secrets
from_env
from_file
```

| Mount | Replica 1 | Replica 2 | Why |
| --- | --- | --- | --- |
| named volume `data` | sees `hook` | sees `hook` | one volume, shared by every replica |
| bind mount `./site` | sees `hook` | sees `hook` | one host folder |
| anonymous volume `/anon` | sees `hook` | empty | each replica has its own; the step borrowed replica 1's |
| tmpfs `/scratch` | empty | empty | a tmpfs is not passed on by volumes-from; the step wrote to its own filesystem |
| secret from a file | yes | yes | a secret from a file is a bind mount, so volumes-from passes it on |
| secret from `environment` | no | no | Compose copies it into the service's container when it starts, after the steps |

Replica 1 is not a coincidence. From the source (`pkg/compose/service_containers.go`), Compose picks "the replica with the lowest container-number so the choice is deterministic regardless of the order the daemon returns containers in", and the step's container is created with `VolumesFrom` set to that replica. This is what the docs mean by "Per-instance mounts such as `tmpfs` or anonymous volumes cannot be addressed by a single shared run": data a step prepares for the service belongs in a named volume or a bind mount.

`hostname -i` printed one address. The inspect of a running step in `~/lab/ps/slow`, whose service is on two networks, shows both, and the names the step answers to:

```console runnable
$ docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{$v.IPAddress}} {{json $v.Aliases}} {{json $v.DNSNames}}{{println}}{{end}}' 296ae9636251
slow_back 172.18.0.2 ["slow-app-0","app"] ["musing_williams","slow-app-0","app","296ae9636251"]
slow_front 172.20.0.2 ["slow-app-0","app"] ["musing_williams","slow-app-0","app","296ae9636251"]
$ docker run --rm -v slow_data:/data busybox:1.37 cat /data/ips
lo 127.0.0.1/8
eth0 172.18.0.2/16
eth1 172.20.0.2/16
```

- The step is on **both** of the service's networks, `slow_back` and `slow_front`, with one interface on each (`eth0` and `eth1`, written to the volume by the step with `ip -4 -o addr`).
- **`Aliases`** are `slow-app-0` and `app`. A service's own containers get their name, `<project>-<service>-<number>` counting from 1, and the service's name; the step is built as number 0. Sharing the alias `app` is why `app` resolved to the step.
- **`DNSNames`** adds the container's random name and its short ID, as for every container.
- The step publishes no ports (the table in the previous section), so nothing outside the Docker networks can reach it.

```quiz
id: step-mounts
question: "`web` runs 3 replicas. A step writes `/cache/index` for the service to read at startup. Which mount makes the file visible to all three replicas?"
options:
  - text: "A named volume or a bind mount on `/cache`"
    correct: true
  - text: "An anonymous volume on `/cache`"
    why: "Each replica has its own anonymous volume, and the step only borrows replica 1's; replicas 2 and 3 get empty ones."
  - text: "A tmpfs on `/cache`"
    why: "A tmpfs is not passed on to the step at all; the file ends up in the step's own filesystem and is removed with it."
  - text: "Any of them: the step runs once for each replica"
    why: "Steps run once for the service; `per_replica: true` is refused."
explain: "The step is created with volumes-from the lowest-numbered replica. Only mounts that every replica shares carry its work to all of them."
```

## When steps run again

The docs say:

> A `pre_start` step is skipped on subsequent `docker compose up` runs if it previously succeeded, its definition hasn't changed, or when the service container restarts under its `restart` policy. It reruns if the definition changes, the previous run failed, or the service is recreated with `--force-recreate`.

To count the runs, this step adds a line to `/data/runs`. The main command also crashes once, the first time it runs, to test the restart policy:

```yaml
services:
  app:
    image: busybox:1.37
    command: ["sh", "-c", "test -f /data/crashed || { touch /data/crashed; sleep 2; exit 1; }; sleep infinity"]
    init: true
    restart: on-failure
    volumes:
      - data:/data
    pre_start:
      - command: ["sh", "-c", "echo run >> /data/runs; ip -4 -o addr | awk '{print $$2, $$4}' > /data/ips"]
volumes:
  data: {}
```

After each command, `runs:` is the number of lines in `/data/runs`, read with a separate `docker run --rm -v again_data:/data busybox:1.37 wc -l /data/runs`:

```console runnable
$ docker compose up -d
 Network again_default Creating 
 Volume again_data Creating 
 Volume again_data Creating 
 Network again_default Creating 
 Volume again_data Created 
 Volume again_data Created 
 Network again_default Created 
 Network again_default Created 
 Container again-app-1 Creating 
 Container again-app-1 Created 
 Container again-app-1 Starting 
 Container again-app-1 Started 
runs: 1
$ docker inspect -f '{{.RestartCount}} {{.State.Status}}' again-app-1
1 running
runs: 1
$ docker compose up -d
 Container again-app-1 Running 
runs: 1
$ docker compose restart
 Container again-app-1 Restarting 
 Container again-app-1 Started 
runs: 1
$ docker compose stop
 Container again-app-1 Stopping 
 Container again-app-1 Stopped 
$ docker compose up -d
 Container again-app-1 Starting 
 Container again-app-1 Started 
runs: 2
$ docker compose stop
 Container again-app-1 Stopping 
 Container again-app-1 Stopped 
$ docker compose start
 Container again-app-1 Starting 
 Container again-app-1 Started 
runs: 3
```

- **`RestartCount` 1, `running`, `runs: 1`**: the main command crashed after 2 seconds, and the Engine restarted the container because of `restart: on-failure`. Restarts by the Engine never involve Compose, so the step did not run. This part of the docs is right.
- **`up -d` on a running service**: `Running`, nothing to do, no step.
- **`restart`** restarts the container in place; it runs `pre_stop` and `post_start` hooks, not `pre_start`.
- **`stop`, then `up -d`: `runs: 2`**. Nothing changed, the step succeeded last time, and `up` ran it again. **The docs are wrong here.**
- **`stop`, then `start`: `runs: 3`**. `start` runs the steps too.

```console runnable
$ docker compose up -d --scale app=2
 Container again-app-1 Running 
 Container again-app-2 Creating 
 Container again-app-2 Created 
 Container again-app-2 Starting 
 Container again-app-2 Started 
runs: 3
$ docker compose up -d --scale app=1
 Container again-app-1 Running 
 Container again-app-2 Stopping 
 Container again-app-2 Stopped 
 Container again-app-2 Removing 
 Container again-app-2 Removed 
runs: 3
$ docker compose up -d --force-recreate
 Container again-app-1 Recreate 
 Container again-app-1 Recreated 
 Container again-app-1 Starting 
 Container again-app-1 Started 
runs: 4
$ docker compose up -d --no-recreate
 Container again-app-1 Running 
runs: 4
$ docker compose up -d
 Container again-app-1 Recreate 
 Container again-app-1 Recreated 
 Container again-app-1 Starting 
 Container again-app-1 Started 
runs: 5
$ docker compose run --rm app echo one-off
 Container again-app-run-45c8834f7e8a Creating 
 Container again-app-run-45c8834f7e8a Created 
one-off
runs: 5
$ docker compose down
 Container again-app-1 Stopping 
 Container again-app-1 Stopped 
 Container again-app-1 Removing 
 Container again-app-1 Removed 
 Network again_default Removing 
 Network again_default Removed 
$ docker compose create
 Network again_default Creating 
 Network again_default Creating 
 Network again_default Created 
 Network again_default Created 
 Container again-app-1 Creating 
 Container again-app-1 Created 
runs: 5
$ docker compose start
 Container again-app-1 Starting 
 Container again-app-1 Started 
runs: 6
```

- **`--scale app=2`**: the new replica started without a step, because replica 1 was already running. Scaling down does not run anything either.
- **`--force-recreate`**: a new container, so the step runs: `runs: 4`.
- **`--no-recreate`**, after one space was added to the step's command (`echo run >>` became `echo run  >>`): the definition changed, but `--no-recreate` keeps the running container, and no step runs.
- **`up -d`** with the edited file: the config hash changed, so the container was recreated and the step ran: `runs: 5`. `pre_start` is part of the hash, like every service field except the few the up and down lesson listed (`build`, `pull_policy`, `scale`, `deploy.replicas`, `depends_on` and `profiles`).
- **`run`** starts a one-off container of `app` without the steps. A one-off container is never counted as one of the service's containers.
- **`create`** creates the container and runs nothing; the following **`start`** runs the step: `runs: 6`.

The real rule is in the source (`pkg/compose/service_containers.go`), where Compose starts a service:

```go
	serviceContainers := containers.filter(isService(service.Name), isNotOneOff)
	toStart := serviceContainers.filter(isNotRunning)
	if len(toStart) == 0 {
		return nil
	}

	// pre_start runs once per service, only when no replica is already running
	// (e.g. initial up, force-recreate, or spec change). per_replica: false is
	// the only currently supported mode. Pick the replica with the lowest
	// container-number so the choice is deterministic regardless of the order
	// the daemon returns containers in.
	if len(service.PreStart) > 0 && len(serviceContainers) == len(toStart) {
		if err := s.runPreStart(ctx, project, service, lowestNumberedContainer(toStart), listener); err != nil {
			return err
		}
	}
```

- **`serviceContainers`** is every container of the service, one-off containers excluded; **`toStart`** is the ones not running.
- **`len(serviceContainers) == len(toStart)`**: the steps run when Compose starts the service and **none** of its containers is running. Compose does not remember whether a step succeeded before, or with which definition.
- `up` and `start` come through here, and so do the dependencies `run` starts (below). `restart`, the Engine's restart policy and `run`'s own one-off container do not.

`run` does start the dependencies of its service, through the same code, so their steps do run. Here `db` has a step and `app` depends on it:

```yaml
services:
  db:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    init: true
    volumes:
      - data:/data
    pre_start:
      - command: ["sh", "-c", "echo db step >> /data/runs"]
  app:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    init: true
    depends_on: [db]
    volumes:
      - data:/data
volumes:
  data: {}
```

```console runnable
$ docker compose run --rm app cat /data/runs
 Volume runs_data Creating 
 Volume runs_data Creating 
 Network runs_default Creating 
 Network runs_default Creating 
 Volume runs_data Created 
 Volume runs_data Created 
 Network runs_default Created 
 Network runs_default Created 
 Container runs-db-1 Creating 
 Container runs-db-1 Created 
 Container runs-db-1 Starting 
 Container runs-db-1 Started 
 Container runs-app-run-4d1659a59780 Creating 
 Container runs-app-run-4d1659a59780 Created 
db step
$ docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{json $v.Aliases}} {{json $v.DNSNames}}{{end}}' runs-db-1
runs_default ["runs-db-1","db"] ["runs-db-1","db","571d2931ff29"]
```

- `db` was not running, so `run` created and started it, and its step ran between `Starting` and `Started`. The one-off container printed `db step`.
- The `inspect` shows the aliases of a service's own container, for comparison with the step's: `runs-db-1` and `db`.

So a step runs after every `stop`, and every start of a stopped project. Write steps that are safe to run many times: a migration tool that skips applied migrations, a `chown` that sets the same owner again, a download that checks whether the file is there.

```diagram compose-pre-start-reruns
Steps run whenever up or start starts a service none of whose containers is running; a running replica, restart, the restart policy, create and run's own one-off container never run them.
```

```quiz
id: rerun-stop
question: "A project's `app` has a `pre_start` step that inserts seed rows into a table. It ran once, successfully. You run `docker compose stop` at night and `docker compose up -d` in the morning, with no change to any file. What happens?"
options:
  - text: "The step runs again, so it must not fail or duplicate the rows"
    correct: true
  - text: "The step is skipped, because it succeeded and its definition did not change"
    why: "That is what the docs say, but the source runs the steps whenever none of the service's containers is running, and after `stop` none is."
  - text: "The step runs again only if the image changed"
    why: "Compose keeps no record of past runs; it only checks whether a container of the service is running."
explain: "`up` and `start` run the steps every time they start a stopped service. Only a running replica, `restart`, the restart policy and `run`'s one-off container avoid them."
```

```quiz
id: rerun-scale
question: "`api` has one running replica and a `pre_start` step. You run `docker compose up -d --scale api=3`. How many times does the step run?"
options:
  - text: "Zero"
    correct: true
  - text: "Once, before the two new replicas start"
    why: "A replica was already running, so the condition `len(serviceContainers) == len(toStart)` is false."
  - text: "Twice, once for each new replica"
    why: "Steps never run per replica; `per_replica: true` is refused."
explain: "The docs agree: \"`pre_start` does not re-trigger when you scale a service up.\""
```

## Hook images and pulls

A step with an `image` of its own needs that image, and there is no `pull_policy` on a step. From the docs, "The hook image follows the parent service's `pull_policy`". This service uses `busybox:1.36` and its step `busybox:1.36-musl`; neither is in the image store yet:

```yaml
services:
  app:
    image: busybox:1.36
    pull_policy: never
    command: ["sleep", "infinity"]
    init: true
    pre_start:
      - image: busybox:1.36-musl
        command: ["true"]
```

```console runnable
$ docker image ls --format "{{.Repository}}:{{.Tag}}"
busybox:1.37
$ docker compose up -d; echo "exit $?"
 Network pull_default Creating 
 Network pull_default Creating 
 Network pull_default Created 
 Network pull_default Created 
 Container pull-app-1 Creating 
 service:app:1 Error response from daemon: No such image: busybox:1.36 
Error response from daemon: No such image: busybox:1.36
exit 1
$ docker compose pull; echo "exit $?"
 Image busybox:1.36 Skipped 
exit 0
$ docker image ls --format "{{.Repository}}:{{.Tag}}"
busybox:1.37
```

With `pull_policy: never`, neither `up` nor `pull` fetches anything. `pull` reports the service's image as `Skipped` and does not mention the step's image at all. Then with `pull_policy: missing`:

```console runnable
$ docker compose up -d; echo "exit $?"
 Image busybox:1.36-musl Pulling 
 Image busybox:1.36 Pulling 
 821d9dafb26d Pulling fs layer 0B
 f015501df97a Download complete 0B
 821d9dafb26d Download complete 0B
 821d9dafb26d Pull complete 0B
 Image busybox:1.36 Pulled 
 a12bd3844df3 Pulling fs layer 0B
 58c798e0a9cb Download complete 0B
 a12bd3844df3 Download complete 0B
 a12bd3844df3 Extracting 1B
 a12bd3844df3 Pull complete 0B
 Image busybox:1.36-musl Pulled 
 Container pull-app-1 Creating 
 Container pull-app-1 Created 
 Container pull-app-1 Starting 
 Container pull-app-1 Started 
exit 0
$ docker image ls --format "{{.Repository}}:{{.Tag}}"
busybox:1.37
busybox:1.36-musl
busybox:1.36
$ docker compose pull; echo "exit $?"
 Image busybox:1.36 Skipped Image is already present locally
 Image busybox:1.36-musl Skipped Image is already present locally
exit 0
```

- `up` pulled both images at the same time, before creating anything. The lines between `Pulling` and `Pulled` are the layers, named by the first 12 characters of their digests.
- `pull` now lists the step's image too, as `Skipped`, with the reason `Image is already present locally`: under `missing`, only absent images are pulled.

With `pull_policy: always`, `pull` fetches both again:

```console runnable
$ docker compose pull; echo "exit $?"
 Image busybox:1.36 Pulling 
 Image busybox:1.36-musl Pulling 
 Image busybox:1.36 Pulled 
 Image busybox:1.36-musl Pulled 
exit 0
$ docker compose images
CONTAINER           REPOSITORY          TAG                 PLATFORM            IMAGE ID            SIZE                CREATED
pull-app-1          busybox             1.36                linux/arm64/v8      73aaf090f3d8        6.14MB              3 years ago
```

`docker compose images` lists the images of the project's containers, one row per container, so the step's image, whose container is gone, is not in it.

One policy is translated. From the source (`pkg/compose/pull.go`): "Unlike the service image, a hook image can't be built, so `build` falls back to pull-if-missing instead of exempting it from pulling." A service with `pull_policy: build` builds its own image and pulls a missing hook image.

### Pinning hook images

`config --resolve-image-digests` pins the step's image along with the service's:

```console runnable
$ docker compose config --resolve-image-digests | sed -n "/image:/p"
    image: docker.io/library/busybox:1.36@sha256:73aaf090f3d85aa34ee199857f03fa3a95c8ede2ffd4cc2cdb5b94e566b11662
        image: docker.io/library/busybox:1.36-musl@sha256:3c6ae8008e2c2eedd141725c30b20d9c36b026eb796688f88205845ef17aa213
$ docker compose config --lock-image-digests
time="2026-09-30T04:25:57Z" level=warning msg="service \"app\": pre_start hook images are not pinned in the override file produced by --lock-image-digests, use the full --resolve-image-digests output to pin them"
services:
  app:
    image: docker.io/library/busybox:1.36@sha256:73aaf090f3d85aa34ee199857f03fa3a95c8ede2ffd4cc2cdb5b94e566b11662
```

- **`--resolve-image-digests`** prints the whole model with every image replaced by `name:tag@sha256:digest`, asked from the registry. The second `image:` line, indented deeper, is the step's.
- **`--lock-image-digests`** prints only an override file that pins images, meant to be added with a second `-f`. It leaves steps out and warns. The source explains why: "hook sequences are appended when compose files are merged, so a lock override cannot pin a hook image without duplicating the hook". A `pre_start` list in an override file adds steps; it cannot change one.

`down --rmi all` does not remove a hook image either:

```console runnable
$ docker compose down --rmi all
 Container pull-app-1 Stopping 
 Container pull-app-1 Stopped 
 Container pull-app-1 Removing 
 Container pull-app-1 Removed 
 Dangling images Removing 
 Image busybox:1.36 Removing 
 Network pull_default Removing 
 Image busybox:1.36 Removed 
 Dangling images Removed 
 Network pull_default Removed 
$ docker image ls --format "{{.Repository}}:{{.Tag}}"
busybox:1.37
busybox:1.36-musl
```

`busybox:1.36`, the service's image, was removed; `busybox:1.36-musl` is still there. Remove hook images yourself with `docker rmi`.

```quiz
id: lock-hooks
question: "A team pins images by committing the output of `docker compose config --lock-image-digests` as `compose.lock.yaml`. One service has a `pre_start` step with `image: flyway/flyway:11`. What happens to that step?"
options:
  - text: "It stays on the moving tag; the lock file leaves steps out, and Compose warns about it"
    correct: true
  - text: "It is pinned, like the service's image"
    why: "Only `--resolve-image-digests` pins hook images. The lock output keeps just service images and `type: image` volumes."
  - text: "It runs twice, because the lock file repeats the step"
    why: "That is the problem the lock file avoids by leaving steps out: lists of steps are appended when files are merged."
explain: "To pin hook images, use the full `--resolve-image-digests` output as the Compose file, or write the digest in the step's `image` yourself."
```

## Fixing volume ownership

The docs' second example is a service that runs as a user other than root and writes to a named volume. A new named volume is owned by root when the image has nothing at the mount point, so the service cannot write to it:

```yaml
services:
  app:
    image: busybox:1.37
    user: "1000:1000"
    command: ["sh", "-c", "echo hello > /data/hello.txt && echo wrote && sleep infinity"]
    init: true
    volumes:
      - data:/data
volumes:
  data: {}
```

```console runnable
$ docker compose logs app
app-1  | sh: can't create /data/hello.txt: Permission denied
$ docker compose ps -a --format "{{.Name}} {{.Status}}"
own-app-1 Exited (1) 1 second ago
$ docker run --rm -v own_data:/data busybox:1.37 ls -ldn /data
drwxr-xr-x    2 0        0             4096 Sep 30 04:26 /data
```

- `Permission denied`: user 1000 may not create files in `/data`.
- `ls -ldn` shows the folder itself (`-d`) with numeric IDs (`-n`): owner `0`, group `0`, and `drwxr-xr-x`, writable by its owner only.

A step running as root fixes the ownership before the service starts:

```console runnable
$ cat compose.yaml
services:
  app:
    image: busybox:1.37
    user: "1000:1000"
    command: ["sh", "-c", "echo hello > /data/hello.txt && echo wrote && sleep infinity"]
    init: true
    volumes:
      - data:/data
    pre_start:
      - image: busybox:1.37
        user: root
        command: ["chown", "-R", "1000:1000", "/data"]
volumes:
  data: {}
$ docker compose logs app
app-1  | wrote
$ docker compose exec app ls -ln /data
total 4
-rw-r--r--    1 1000     1000             6 Sep 30 04:26 hello.txt
```

- `image: busybox:1.37` is the service's image already; the docs' example names `busybox` because a real application image may have no `chown`.
- `user: root` is what the example needs to say, but not for the reason you might think: a step does not inherit the service's `1000:1000`, so it would run as the image's user even without the line. Writing `user: root` states the intent, and keeps working if the image one day sets a `USER`.
- `chown -R` is safe to run on every start: setting the same owner again changes nothing.

## pre_start or a one-shot service

Before `pre_start`, the same job was a separate service that runs to completion, with `service_completed_successfully` (the lifecycle hooks lesson). The one-shot version of a migration:

```yaml
services:
  migrate:
    image: busybox:1.37
    command: ["sh", "-c", "echo migrated > /data/schema"]
    restart: "no"
    volumes:
      - data:/data
  app:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    init: true
    volumes:
      - data:/data
    depends_on:
      migrate:
        condition: service_completed_successfully
volumes:
  data: {}
```

```console runnable
$ docker compose up -d
 Network oneshot_default Creating 
 Network oneshot_default Creating 
 Volume oneshot_data Creating 
 Volume oneshot_data Creating 
 Volume oneshot_data Created 
 Volume oneshot_data Created 
 Network oneshot_default Created 
 Network oneshot_default Created 
 Container oneshot-migrate-1 Creating 
 Container oneshot-migrate-1 Created 
 Container oneshot-app-1 Creating 
 Container oneshot-app-1 Created 
 Container oneshot-migrate-1 Starting 
 Container oneshot-migrate-1 Started 
 Container oneshot-migrate-1 Waiting 
 Container oneshot-migrate-1 Exited 
 Container oneshot-app-1 Starting 
 Container oneshot-app-1 Started 
$ docker compose ps -a --format "{{.Name}} {{.Status}}"
oneshot-app-1 Up Less than a second
oneshot-migrate-1 Exited (0) Less than a second ago
```

The one-shot service is a service like any other: it has progress lines, a container that stays after it exits, and its own logs. The two side by side, from the captures in this lesson:

| | One-shot service | `pre_start` step |
| --- | --- | --- |
| In `docker compose ps -a` | yes, as `Exited (0)` | never |
| Progress lines in `up` | `Starting`, `Waiting`, `Exited` | none |
| Its output | `docker compose logs migrate` | not shown; `docker logs` of a kept failed step only |
| After success | the exited container stays | the container is removed |
| After a failure | `service "migrate" didn't complete successfully: exit 3` | `service "app" pre_start[1] exited with code 3 (hook container … retained for inspection)` |
| Image | must be written again | the service's, unless `image` is set |
| Several steps in order | one service each, chained with `depends_on` | one list |
| Several services wait for it | yes, each with `depends_on` | no, a step belongs to one service |
| Can be run on its own | `docker compose run migrate`, `up migrate` | no |
| Runs again | whenever `up` or `start` starts it: an exited container is started again | whenever `up` or `start` starts its service with no container running |

The docs' advice matches the table: `pre_start` for setup that belongs to one service, a one-shot service "when the setup work is a shared concern that multiple services depend on, or when it needs to be addressable independently of any single service". And for plain files and passwords, neither: the docs point to `configs` and `secrets`, which Compose mounts with the path, owner and mode you choose.

```quiz
id: step-or-oneshot
question: "`api` and `worker` both need the database schema migrated before they start. Where does the migration belong?"
options:
  - text: "In a one-shot `migrate` service that both depend on with `service_completed_successfully`"
    correct: true
  - text: "In a `pre_start` step of `api`, with `worker` depending on `api`"
    why: "It works, but it ties `worker` to `api` being up, and the migration can only run as part of `api`."
  - text: "In a `pre_start` step of each service"
    why: "Both would run the migration, possibly at the same time, since independent services start in parallel."
  - text: "In a `post_start` hook of the database"
    why: "post_start runs next to the database's main process, and neither `api` nor `worker` waits for it."
explain: "A step belongs to one service. Work that several services wait for is still a one-shot service."
```

## Practice

```task
id: own-volume
title: Let a non-root service write to its volume
goal: |
  In `~/lab/cid/own`, the service **app** runs as user `1000:1000` and writes `/data/hello.txt` into the named volume **data** when it starts. Right now it exits with `Permission denied`.

  Fix it with a `pre_start` step of **app**, so that `docker compose up -d` leaves **app** running and `/data/hello.txt` owned by user 1000. Keep **app** running as `1000:1000`, and do not add another service. Bring the project up.
setup: |
  # This task runs busybox:1.37 but never asked for it, so it inherited whatever an earlier
  # lesson left in the image store. A run where that image's config blob was missing failed every
  # task here with `failed to read config content: NotFound`. A pull is a no-op when it is intact
  # and repairs it when it is not.
  docker pull -q busybox:1.37 >/dev/null 2>&1
  docker compose -p own down -v -t 0 >/dev/null 2>&1
  docker rm -f -v $(docker ps -aq --filter label=com.docker.compose.project=own) >/dev/null 2>&1
  rm -rf /home/learner/lab/cid/own && mkdir -p /home/learner/lab/cid/own
  printf 'services:\n  app:\n    image: busybox:1.37\n    user: "1000:1000"\n    command: ["sh", "-c", "echo hello > /data/hello.txt && echo wrote && sleep infinity"]\n    init: true\n    volumes:\n      - data:/data\nvolumes:\n  data: {}\n' > /home/learner/lab/cid/own/compose.yaml
  # app is meant to fail here with Permission denied: that is the state the learner
  # starts from, so up's non-zero exit must not be taken for a broken setup
  cd /home/learner/lab/cid/own && docker compose up -d >/dev/null 2>&1 || true
hints:
  - "A step runs as the image's user unless it sets `user`; busybox's is root."
  - "`chown -R 1000:1000 /data` in the step. The step borrows the service's mounts, so `/data` is the same volume."
  - "Changing the file changes the config hash, so a plain `docker compose up -d` recreates **app** and runs the step."
checks:
  - name: app is running
    run: |
      cd /home/learner/lab/cid/own
      s=$(docker inspect -f '{{.State.Status}}' own-app-1 2>&1); echo "$s"
      # when it is not running, say what the project looks like instead of leaving the next
      # reader with "no such object" and nothing else. Read-only: this starts nothing.
      [ "$s" = running ] || { docker compose ps -a 2>&1; docker compose logs --no-log-prefix --tail 20 2>&1; \
        docker ps -a --filter label=com.docker.compose.project=own --format '{{.Names}} {{.Status}}' 2>&1; \
        docker volume ls --filter label=com.docker.compose.project=own --format '{{.Name}}' 2>&1; }
    expect: running
    within: 15
  - name: hello.txt is owned by user 1000
    run: cd /home/learner/lab/cid/own && docker compose exec -T app stat -c '%u %n' /data/hello.txt 2>&1
    expect: 1000 /data/hello.txt
  - name: app still runs as 1000:1000, and has a pre_start step
    run: cd /home/learner/lab/cid/own && docker compose config --format json | jq -r '.services.app.user, (.services.app.pre_start | length > 0)'
    expect: |-
      1000:1000
      true
  - name: No other service, and no step container left behind
    run: cd /home/learner/lab/cid/own && echo "services $(docker compose config --services | wc -l) kept $(docker ps -aq --filter label=com.docker.compose.hook=pre_start | wc -l)"
    expect: services 1 kept 0
solution: |
  cd /home/learner/lab/cid/own
  cat > compose.yaml <<'EOF'
  services:
    app:
      image: busybox:1.37
      user: "1000:1000"
      command: ["sh", "-c", "echo hello > /data/hello.txt && echo wrote && sleep infinity"]
      init: true
      volumes:
        - data:/data
      pre_start:
        - user: root
          command: ["chown", "-R", "1000:1000", "/data"]
  volumes:
    data: {}
  EOF
  docker compose up -d
  cd ~
```

```exercise
id: fix-step-sharing
title: Make the step's file reach the service
prompt: |
  In `~/lab/cid/conf`, a `pre_start` step writes a settings file that **web** prints when it starts. **web** exits at once because it cannot find the file. Fix `compose.yaml` so that `docker compose up -d` leaves **web** running and its log shows `mode=prod`. Keep the step's command exactly as it is, keep **web**'s `working_dir` and `command`, and do not add a service.
file: /home/learner/lab/cid/conf/compose.yaml
lang: yaml
starter: |
  services:
    web:
      image: busybox:1.37
      working_dir: /conf
      command: ["sh", "-c", "cat /conf/settings && sleep infinity"]
      init: true
      tmpfs: /conf
      pre_start:
        - command: ["sh", "-c", "echo mode=prod > settings"]
before: |
  # This task runs busybox:1.37 but never asked for it, so it inherited whatever an earlier
  # lesson left in the image store. A run where that image's config blob was missing failed every
  # task here with `failed to read config content: NotFound`. A pull is a no-op when it is intact
  # and repairs it when it is not.
  docker pull -q busybox:1.37 >/dev/null 2>&1
  docker compose -p conf down -v -t 0 >/dev/null 2>&1
  docker rm -f -v $(docker ps -aq --filter label=com.docker.compose.project=conf) >/dev/null 2>&1
  mkdir -p /home/learner/lab/cid/conf
checks:
  - name: "`docker compose up -d` returns 0"
    run: |
      cd /home/learner/lab/cid/conf
      out=$(docker compose up -d 2>&1); c=$?
      echo "exit $c"
      # the WHOLE output when it fails: `| tail -3` here used to cut the error off and leave
      # only Compose's progress lines, so three full runs reported this failure without once
      # recording why it happened
      [ "$c" -eq 0 ] || printf '%s\n' "$out"
    expect: exit 0
  - name: web is running
    run: docker inspect -f '{{.State.Status}}' conf-web-1 2>&1
    expect: running
    within: 10
  - name: web printed the settings the step wrote
    run: cd /home/learner/lab/cid/conf && docker compose logs --no-log-prefix web 2>&1
    expect: mode=prod
  - name: The step and web's command are unchanged, and there is one service
    run: cd /home/learner/lab/cid/conf && docker compose config --format json | jq -c '[(.services | keys), .services.web.pre_start[0].command, .services.web.working_dir]'
    expect: '[["web"],["sh","-c","echo mode=prod > settings"],"/conf"]'
solution: |
  services:
    web:
      image: busybox:1.37
      working_dir: /conf
      command: ["sh", "-c", "cat /conf/settings && sleep infinity"]
      init: true
      volumes:
        - conf:/conf
      pre_start:
        - command: ["sh", "-c", "echo mode=prod > settings"]
          working_dir: /conf
  volumes:
    conf: {}
```

```mistakes Common mistakes
- **Looking for a step's output in `up` or `docker compose logs`.** Compose v5.5.1 never shows it. Write it to a volume, or read a failed step's kept container with `docker logs`.
- **Trusting the error message to list every failure.** Independent services run their steps in parallel, and `up` reports only the first failure. Search for `label=com.docker.compose.hook=pre_start`.
- **Expecting the step to run as the service's `user` and in its `working_dir`.** It uses the image's, whatever the reference says. Set `user` and `working_dir` on the step.
- **Expecting the service's `entrypoint`, limits, capabilities or read-only root in the step.** A step gets only the service's environment, mounts and networks.
- **Passing data through a tmpfs, an anonymous volume or an `environment:` secret.** The step cannot see the first and the last, and sees only replica 1's anonymous volume. Use a named volume or a bind mount.
- **Calling the service by its own name from a step.** While the steps run, the name resolves to the step itself.
- **Writing a step that is only safe once.** It runs again on every `stop` and `up`, and every `start`, not only when its definition changes.
- **Setting `per_replica: true`.** The schema accepts it, and `up` refuses it after creating the containers.
- **Pinning hook images with `--lock-image-digests`.** It leaves steps out; use `--resolve-image-digests`, or a digest in the step's `image`.
- **Expecting `down --rmi all` to remove hook images.** It removes service images only.
```
