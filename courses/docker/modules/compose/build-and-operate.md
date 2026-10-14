---
id: build-and-operate
title: Building and operating services
summary: Compose is also where images get built during development, and where you run the stack day to day. Learn the `build` section, when Compose rebuilds and when it does not, scaling services, one-off commands with `run`, and the operations commands that replace a dozen `docker` invocations.
minutes: 32
objectives:
  - Build service images with `build`, including context, target and build arguments
  - Know when `up` rebuilds, and force it with `--build`
  - Scale services with `--scale` and with `scale` in the file
  - Operate a stack with `exec`, `run --rm`, `logs`, `restart`, `stop`, `start`, `top` and `ls`
  - "Explain why `stop` and `restart` take ten seconds, and the two ways to fix it"
sources:
  - title: "Compose file reference: build"
    url: https://docs.docker.com/reference/compose-file/build/
  - title: docker compose
    url: https://docs.docker.com/reference/cli/docker/compose/
  - title: docker compose up
    url: https://docs.docker.com/reference/cli/docker/compose/up/
resources:
  - title: "docker compose build"
    url: https://docs.docker.com/reference/cli/docker/compose/build/
    kind: reference
    note: "Build without starting, with --no-cache, --pull and build arguments."
  - title: "docker compose run"
    url: https://docs.docker.com/reference/cli/docker/compose/run/
    kind: reference
    note: "One-off containers with the service's configuration: migrations, shells, test runs."
  - title: "Compose Watch"
    url: https://docs.docker.com/compose/how-tos/file-watch/
    kind: docs
    note: "Rebuild or sync automatically while you edit code. The natural next step after this lesson."
  - title: "Compose file reference: scale"
    url: https://docs.docker.com/reference/compose-file/services/#scale
    kind: reference
    note: "Set the number of containers for a service in the file itself."
---

## Building from Compose

A service can build its image instead of pulling one:

```yaml
name: builddemo
services:
  api:
    build: ./api                  # the build context, with a Dockerfile inside
    image: builddemo-api:dev      # the name to give the built image
    ports: ["8113:8000"]
  worker:
    image: busybox
    command: ["sh", "-c", "while true; do echo working; sleep 5; done"]
```

The long form exposes everything `docker build` can do:

```yaml
    build:
      context: ./api
      dockerfile: Dockerfile.prod
      target: prod
      args:
        APP_VERSION: 2.0.0
```

Without `image:`, Compose names the image `<project>-<service>`.

Every other key of the `build` section, how Compose hands the build to Bake, and what `up` does when a service has both `image` and `build` (it tries to pull the image before it builds) are in the build section lesson of the Compose in depth module.

**When does Compose build?** `docker compose up` builds an image only when it **does not exist yet**. After you change the code, a plain `up -d` keeps using the old image. Use `docker compose up -d --build`, or `docker compose build` first.

```console runnable
$ echo 'rebuilt' > api/index.html
$ docker compose up -d && curl -s localhost:8113/
compose build ok
$ docker compose up -d --build && curl -s localhost:8113/
rebuilt
```

The lines Compose prints say which it did. A plain `up -d` with nothing to do reports the containers as `Running` and touches neither:

```console runnable
$ docker compose up -d
 Container builddemo-worker-1  Running
 Container builddemo-api-1  Running
$ docker compose up -d --build
 Image builddemo-api:dev  Built
 Container builddemo-worker-1  Running
 Container builddemo-api-1  Recreate
 Container builddemo-api-1  Recreated
 Container builddemo-api-1  Starting
 Container builddemo-api-1  Started
```

`Built`, then `Recreate` for the one service whose image changed and `Running` for the one it did not - Compose recreates a container when its image is new, so `--build` and the restart come together.

Without `image:`, the built image is named `<project>-<service>` with the tag `latest`, and that is the one case where `down` can clean up after itself:

```console runnable
$ docker compose -p noimage up -d
 Image noimage-api  Built
 Container noimage-api-1  Creating
$ docker image ls --format '{{.Repository}}:{{.Tag}}' | grep noimage
noimage-api:latest
$ docker compose -p noimage down --rmi local
 Network noimage_default  Removing
 Image noimage-api:latest  Removed
 Dangling images  Removed
 Network noimage_default  Removed
```

`--rmi local` removes only images with no `image:` name of their own, which is why `builddemo-api:dev` survives a `down --rmi local` in the first project and `noimage-api:latest` does not.

```quiz
id: when-build
question: You edit the source of a service that has `build:` and run `docker compose up -d`. What happens?
options:
  - Compose notices and rebuilds
  - text: Nothing changes; the existing image is reused until you pass `--build`
    correct: true
  - The container restarts with the new files
  - Compose fails
explain: Compose checks whether the image exists, not whether the source changed. Compose Watch can rebuild automatically.
```

## Scaling

```console runnable
$ docker compose up -d --scale worker=3
$ docker compose ps --format '{{.Name}}'
builddemo-api-1
builddemo-worker-1
builddemo-worker-2
builddemo-worker-3
```

Two things to know, and both are visible.

**`--scale` is not remembered.** The next plain `docker compose up -d` goes back to the number in the file and says so:

```console runnable
$ docker compose up -d
 Container builddemo-worker-3  Removed
 Container builddemo-worker-2  Stopped
 Container builddemo-worker-2  Removing
 Container builddemo-worker-2  Removed
$ docker compose ps --format '{{.Name}}' | sort
builddemo-api-1
builddemo-worker-1
```

No flag, no warning, two containers gone. `scale: 3` on the service makes it stick, and then a plain `up -d` brings up three.

**A scaled service cannot publish a fixed host port.** `scale: 2` on the `api` service, which publishes `8113:8000`:

```console runnable
$ docker compose -f c4.yaml up -d
 Container builddemo-api-2  Starting
Error response from daemon: failed to set up container networking: driver failed programming
external connectivity on endpoint builddemo-api-2 (0a9fba488a2e…): Bind for 0.0.0.0:8113 failed:
port is already allocated
$ echo $?
1
$ docker compose -f c4.yaml ps --format '{{.Name}}  {{.State}}'
builddemo-api-1  running
builddemo-worker-1  running
```

The first replica took the port and the second could not, so `up` exits 1 with a partially started project - the failure is per container, not a refusal up front. A published **range** is the fix, and note which replica gets which port:

```console runnable
$ docker compose -f c5.yaml up -d && docker compose -f c5.yaml ps --format '{{.Name}}  {{.Ports}}'
builddemo-api-1  0.0.0.0:8114->8000/tcp, [::]:8114->8000/tcp
builddemo-api-2  0.0.0.0:8113->8000/tcp, [::]:8113->8000/tcp
```

`ports: ["8113-8114:8000"]` gives each replica one port from the range, assigned in no particular order - `api-1` got 8114 here. Nothing outside can predict which, which is why the usual answer is a proxy in front rather than a range.

## Day-to-day commands

| Command | Does |
| --- | --- |
| `docker compose exec api sh` | a shell in the running `api` container |
| `docker compose exec --index 2 worker hostname` | pick a replica |
| `docker compose run --rm api python manage.py migrate` | a **new** one-off container with api's configuration |
| `docker compose logs -f --tail 20 worker` | follow the last lines of all worker replicas |
| `docker compose restart worker` | restart a service |
| `docker compose stop api` / `start api` | stop and start without removing |
| `docker compose top` | processes in every container |
| `docker compose ls` | all running projects on this host |
| `docker compose down --rmi local` | also remove images the project built without an `image:` name |

Run against a project with one `api` and three `worker` replicas, that table looks like this:

```console runnable
$ docker compose exec api sh -c 'pwd; ls'
/srv
index.html
$ docker compose ps worker --format '{{.Name}}  {{.ID}}'
builddemo-worker-1  1bcbc565ea13
builddemo-worker-2  a963003b28fc
builddemo-worker-3  dfbcda0f2979
$ docker compose exec worker hostname
1bcbc565ea13
$ docker compose exec --index 2 worker hostname
a963003b28fc
$ docker compose exec --index 9 worker hostname
service "worker" is not running container #9
$ docker compose logs --tail 2 worker
worker-3  | working
worker-1  | working
worker-1  | working
worker-2  | working
$ docker compose top api
SERVICE  #   UID   PID      PPID     C   STIME  TTY  TIME      CMD
api      1   root  2680985  2680961  0   13:35  ?    00:00:00  python -m http.server 8000
$ docker compose ls
NAME                STATUS              CONFIG FILES
builddemo           running(4)          /home/learner/lab/compose/bo/compose.yaml
```

A container's hostname is its own ID, so `hostname` is how you prove which replica answered: with no `--index` it is replica **1**, and an index that does not exist is refused by number. `logs` prefixes each line with `<service>-<index>` and interleaves the replicas in the order lines arrive, not by replica. `top` is a table per service with the host's PIDs - `docker compose top` with no service does every container in the project. And `compose ls` carries a `CONFIG FILES` column, which is how you find the file a project you did not start was built from.

`exec` needs the service running, and says so with an exit code a script can use:

```console runnable
$ docker compose stop api
$ docker compose exec api true
service "api" is not running
$ echo $?
1
```

`run` starts a fresh container, named like `builddemo-api-run-86644e92bc13`, which is exactly right for migrations, tests and admin shells - and it passes the container's exit status back:

```console runnable
$ docker compose run --rm api python -c 'import sys; sys.exit(3)'
$ echo $?
3
```

That is what makes `compose run` usable as a test step in CI. Two things about it to keep in mind: without `--rm` the containers pile up under names you did not choose, and a `run` container **does not publish the service's ports** - `ps` shows `8000/tcp` with no host side, because `run` is for one-off work rather than for joining the stack. Pass `--service-ports` when you do want them.

### Why `restart` takes ten seconds

```console runnable
$ docker compose restart worker
restart worker   10.4s
$ docker compose restart api
restart api      10.3s
$ docker compose restart -t 1 api
   with -t 1      1.3s
```

Neither service is slow to start; both are slow to **stop**. `docker stop`, and so `restart` and `down`, sends `SIGTERM`, waits ten seconds, then sends `SIGKILL`. A process running as PID 1 does not die from a signal whose disposition is the kernel default - that protection exists so an init process cannot be killed by accident - so a `sh -c 'while true; ...'` loop and `python -m http.server`, neither of which installs a handler, both sit there until the ten seconds are up.

Two fixes, and they are the ones [[production]] and the capstone use: handle `SIGTERM` in the application, which is what `signal.signal(signal.SIGTERM, …)` in the capstone's API is for, or shorten the wait with `-t`/`--timeout` or `stop_grace_period:` in the file. Ten seconds per container is nothing in development and a long outage in a rolling deployment.

A `restart:` key per service works like `docker run --restart`, and `restart: unless-stopped` or `always` is the usual production choice. It is unrelated to the `restart` command above, which is one of Compose's less fortunate name collisions.

### `-T`, and a help text that disagrees with itself

`exec` and `run` both take `-T`, whose long spelling is `--no-tty`. Scripts carry it everywhere,
and on this Compose it changes nothing - because it is already on:

```console runnable
$ docker compose exec --help | grep -A2 no-tty
  -T, --no-tty            Disable pseudo-TTY allocation. By default
                          'docker compose exec' allocates a TTY. (default
                          true)
```

Those three lines contradict each other: the prose says a TTY is allocated by default, and
`(default true)` sits on the flag whose job is to stop that. The flag's default is the one telling
the truth. With and without it, the bytes coming back are identical:

```console runnable
$ docker compose exec web echo hello | od -c | head -1
0000000   h   e   l   l   o  \n
$ docker compose exec -T web echo hello | od -c | head -1
0000000   h   e   l   l   o  \n
```

To see what the flag is actually about, turn it off by hand. From an interactive shell - stdin a
terminal - a pseudo-TTY is allocated, and a terminal ends its lines with CRLF:

```console runnable
$ docker compose exec --no-tty=false web echo hello | od -c | head -1
0000000   h   e   l   l   o  \r  \n
```

That `\r` is the whole point of `-T`. A program parsing the output of `compose exec` would get an
extra byte on every line it never asked for. The flag was needed back when the TTY was allocated
by default; now it is insurance, and costs nothing.

The other half is why the default changed. A pseudo-TTY needs a terminal on stdin to attach to,
and in a script there is none - so the same command that worked above fails:

```console runnable
$ docker compose exec --no-tty=false web echo hello; echo "exit=$?"
cannot attach stdin to a TTY-enabled container because stdin is not a terminal
exit=1
```

`run` says the same thing with one extra word - `-T, --no-tty  Disable pseudo-TTY allocation
(default: auto-detected) (default true)` - so it reads the same way. Keep `-T` in scripts out of
habit if you like; just do not expect it to be the thing that fixes a mangled line.


```quiz
id: exec-vs-run
question: The `db` service is stopped. Which command gives you a shell with db's image and configuration?
options:
  - "`docker compose exec db sh`"
  - text: "`docker compose run --rm db sh`"
    correct: true
  - "`docker compose start db sh`"
  - "`docker compose logs db`"
explain: exec needs a running container. run creates a new one.
```

```command
id: build-up-cmd
question: Rebuild the images of the current Compose project and start it in the background with 3 containers of the `worker` service.
accept:
  - docker compose up -d --build --scale worker=3
  - docker compose up --build -d --scale worker=3
  - docker compose up -d --scale worker=3 --build
  - docker compose up --build --scale worker=3 -d
pattern: '^docker compose up (?=.*(-d|--detach)( |$))(?=.*--build( |$))(?=.*--scale[ =]worker=3( |$))((-d|--detach|--build|--scale[ =]worker=3) ?){3}$'
```

```mistakes
- **Editing code and running `up -d`** without `--build`, then debugging the old image.
- **Relying on `--scale`** surviving the next `up`. Put `scale:` in the file.
- **`docker compose run` without `--rm`**, collecting one-off containers.
- **Publishing a fixed port on a scaled service**, which starts the first replica and then fails with `port is already allocated`, leaving the project half up.
- **Expecting `compose run` to publish ports.** It does not, unless you pass `--service-ports`.
- **Living with ten-second stops** because nothing in the container handles `SIGTERM`.
```

## Practice

```task
id: builddemo
title: Build, run and scale
goal: |
  In `~/lab/m08/build`, create `api/index.html` containing `compose build ok` and `api/Dockerfile` based on `python:3.12-alpine` that serves it with `python -m http.server 8000` from its working directory. Write the `builddemo` Compose file from this lesson and start it with the image built and **3** worker containers.
checks:
  - name: The built api serves the page on 8113
    run: curl -s localhost:8113/
    expect: compose build ok
    within: 20
  - name: The image builddemo-api:dev exists
    run: docker image inspect -f '{{.Config.Cmd}}' builddemo-api:dev
    expect: '[python -m http.server 8000]'
  - name: Three workers run
    run: docker ps -q --filter label=com.docker.compose.project=builddemo --filter label=com.docker.compose.service=worker | wc -l
    expect: "3"
solution: |
  mkdir -p /home/learner/lab/m08/build/api && cd /home/learner/lab/m08/build
  echo 'compose build ok' > api/index.html
  printf 'FROM python:3.12-alpine\nWORKDIR /srv\nCOPY index.html .\nCMD ["python", "-m", "http.server", "8000"]\n' > api/Dockerfile
  cat > compose.yaml <<'EOF'
  name: builddemo
  services:
    api:
      build: ./api
      image: builddemo-api:dev
      ports: ["8113:8000"]
    worker:
      image: busybox
      command: ["sh", "-c", "while true; do echo working; sleep 5; done"]
  EOF
  docker compose up -d --build --scale worker=3
  cd ~
```

```exercise
id: buildlab
title: Target, arguments and a fixed scale
prompt: |
  `~/lab/m08/buildlab/app/Dockerfile` has a `dev` and a `prod` stage and a build argument `APP_VERSION`. Write `compose.yaml` for the project `buildlab`:

  - `app` builds `./app`, stage **prod**, with `APP_VERSION` set to `2.0.0`, and names the image `buildlab-app:2.0.0`
  - `worker` from `busybox` running `sleep 1d`, with **2** containers set in the file, so that a plain `up -d` keeps two

  The checker builds and starts the project with a plain `docker compose up -d --build`.
file: /home/learner/lab/m08/buildlab/compose.yaml
lang: yaml
starter: |
  name: buildlab
  services:
lint:
  - name: Picks the build target
    match: 'target: prod'
before: |
  mkdir -p /home/learner/lab/m08/buildlab/app && cd /home/learner/lab/m08/buildlab
  cat > app/Dockerfile <<'EOF'
  FROM alpine:3.22 AS base
  ARG APP_VERSION=dev
  RUN echo "version $APP_VERSION" > /version
  FROM base AS dev
  CMD ["sh", "-c", "cat /version; echo dev tools; sleep 1d"]
  FROM base AS prod
  CMD ["sh", "-c", "cat /version; sleep 1d"]
  EOF
  docker compose down --rmi local >/dev/null 2>&1; true
checks:
  - name: The project builds and starts
    run: cd /home/learner/lab/m08/buildlab && docker compose up -d --build >/dev/null 2>&1 && echo started
    expect: started
  - name: app runs the prod stage of version 2.0.0
    run: sleep 1; docker logs buildlab-app-1
    expect: version 2.0.0
  - name: The image is named buildlab-app:2.0.0
    run: docker inspect -f '{{.Config.Image}}' buildlab-app-1
    expect: buildlab-app:2.0.0
  - name: Two workers run after a plain up
    run: cd /home/learner/lab/m08/buildlab && docker compose up -d >/dev/null 2>&1; docker ps -q --filter label=com.docker.compose.project=buildlab --filter label=com.docker.compose.service=worker | wc -l
    expect: "2"
solution: |
  name: buildlab
  services:
    app:
      build:
        context: ./app
        target: prod
        args:
          APP_VERSION: 2.0.0
      image: buildlab-app:2.0.0
    worker:
      image: busybox
      command: ["sleep", "1d"]
      scale: 2
```
