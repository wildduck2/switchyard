---
id: build-and-operate
title: Building and operating services
summary: Compose is also where images get built during development, and where you run the stack day to day. Learn the `build` section, when Compose rebuilds and when it does not, scaling services, one-off commands with `run`, and the operations commands that replace a dozen `docker` invocations.
minutes: 20
objectives:
  - Build service images with `build`, including context, target and build arguments
  - Know when `up` rebuilds, and force it with `--build`
  - Scale services with `--scale` and with `scale` in the file
  - Operate a stack with `exec`, `run --rm`, `logs`, `restart`, `stop`, `start`, `top` and `ls`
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

```console
$ echo 'rebuilt' > api/index.html
$ docker compose up -d && curl -s localhost:8113/
compose build ok
$ docker compose up -d --build && curl -s localhost:8113/
rebuilt
```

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

```console
$ docker compose up -d --scale worker=3
$ docker compose ps --format '{{.Name}}'
builddemo-api-1
builddemo-worker-1
builddemo-worker-2
builddemo-worker-3
```

Two things to know:

- `--scale` is not remembered. The next plain `docker compose up -d` goes back to the number in the file (one) and removes the extra containers. Put `scale: 3` in the service to make it stick.
- A scaled service cannot publish a fixed host port: three containers cannot all own port 8080. Publish a range, or put a proxy in front.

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

`exec` needs the service running; `run` starts a fresh container, named like `builddemo-api-run-3f2a...`, which is exactly right for migrations, tests and admin shells. Add `--rm` or those containers pile up.

A `restart:` key per service works like `docker run --restart`, and `restart: unless-stopped` or `always` is the usual production choice.

### `-T`, and a help text that disagrees with itself

`exec` and `run` both take `-T`, whose long spelling is `--no-tty`. Scripts carry it everywhere,
and on this Compose it changes nothing - because it is already on:

```console
$ docker compose exec --help | grep -A2 no-tty
  -T, --no-tty            Disable pseudo-TTY allocation. By default
                          'docker compose exec' allocates a TTY. (default
                          true)
```

Those three lines contradict each other: the prose says a TTY is allocated by default, and
`(default true)` sits on the flag whose job is to stop that. The flag's default is the one telling
the truth. With and without it, the bytes coming back are identical:

```console
$ docker compose exec web echo hello | od -c | head -1
0000000   h   e   l   l   o  \n
$ docker compose exec -T web echo hello | od -c | head -1
0000000   h   e   l   l   o  \n
```

To see what the flag is actually about, turn it off by hand. From an interactive shell - stdin a
terminal - a pseudo-TTY is allocated, and a terminal ends its lines with CRLF:

```console
$ docker compose exec --no-tty=false web echo hello | od -c | head -1
0000000   h   e   l   l   o  \r  \n
```

That `\r` is the whole point of `-T`. A program parsing the output of `compose exec` would get an
extra byte on every line it never asked for. The flag was needed back when the TTY was allocated
by default; now it is insurance, and costs nothing.

The other half is why the default changed. A pseudo-TTY needs a terminal on stdin to attach to,
and in a script there is none - so the same command that worked above fails:

```console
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
- **Publishing a fixed port on a scaled service.**
```

## Practice

```task
id: builddemo
title: Build, run and scale
goal: |
  In `/root/lab/m08/build`, create `api/index.html` containing `compose build ok` and `api/Dockerfile` based on `python:3.12-alpine` that serves it with `python -m http.server 8000` from its working directory. Write the `builddemo` Compose file from this lesson and start it with the image built and **3** worker containers.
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
  mkdir -p /root/lab/m08/build/api && cd /root/lab/m08/build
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
  cd /root
```

```exercise
id: buildlab
title: Target, arguments and a fixed scale
prompt: |
  `/root/lab/m08/buildlab/app/Dockerfile` has a `dev` and a `prod` stage and a build argument `APP_VERSION`. Write `compose.yaml` for the project `buildlab`:

  - `app` builds `./app`, stage **prod**, with `APP_VERSION` set to `2.0.0`, and names the image `buildlab-app:2.0.0`
  - `worker` from `busybox` running `sleep 1d`, with **2** containers set in the file, so that a plain `up -d` keeps two

  The checker builds and starts the project with a plain `docker compose up -d --build`.
file: /root/lab/m08/buildlab/compose.yaml
lang: yaml
starter: |
  name: buildlab
  services:
lint:
  - name: Picks the build target
    match: 'target: prod'
before: |
  mkdir -p /root/lab/m08/buildlab/app && cd /root/lab/m08/buildlab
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
    run: cd /root/lab/m08/buildlab && docker compose up -d --build >/dev/null 2>&1 && echo started
    expect: started
  - name: app runs the prod stage of version 2.0.0
    run: sleep 1; docker logs buildlab-app-1
    expect: version 2.0.0
  - name: The image is named buildlab-app:2.0.0
    run: docker inspect -f '{{.Config.Image}}' buildlab-app-1
    expect: buildlab-app:2.0.0
  - name: Two workers run after a plain up
    run: cd /root/lab/m08/buildlab && docker compose up -d >/dev/null 2>&1; docker ps -q --filter label=com.docker.compose.project=buildlab --filter label=com.docker.compose.service=worker | wc -l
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
