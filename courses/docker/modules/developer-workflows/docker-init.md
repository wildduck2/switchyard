---
id: docker-init
title: Scaffolding with docker init
summary: "`docker init` asks a few questions about a project and writes a Dockerfile, a Compose file, a `.dockerignore` and a README for it. Follow a real run on a Python app prompt by prompt, read every line it generated, then check the result: the build checks find two warnings, and the container takes ten seconds to stop even after they are fixed. Learn why, fix it, and know what else to change before you rely on generated files."
minutes: 16
objectives:
  - Run `docker init`, answer its prompts, and know which templates it offers and where it comes from
  - Explain every line of the Dockerfile, compose.yaml and .dockerignore it generates
  - Find and fix what the generated files get wrong, with `docker build --check` and a timed stop
sources:
  - title: docker init
    url: https://docs.docker.com/reference/cli/docker/init/
  - title: Containerize a Python application
    url: https://docs.docker.com/guides/python/containerize/
  - title: Build checks
    url: https://docs.docker.com/build/checks/
resources:
  - title: "Build check rule: FromAsCasing"
    url: https://docs.docker.com/reference/build-checks/from-as-casing/
    kind: reference
    note: "Why `FROM … as` is flagged when the other keywords are upper case."
  - title: "Build check rule: JSONArgsRecommended"
    url: https://docs.docker.com/reference/build-checks/json-args-recommended/
    kind: reference
    note: "What the shell form of CMD and ENTRYPOINT does to signals."
  - title: "Docker guides by language"
    url: https://docs.docker.com/guides/
    kind: guide
    note: "Each language guide starts from `docker init` and builds on its files."
---

## What it is and where it comes from

`docker init` is a CLI plugin that ships with Docker Desktop. Run in a project's folder, it asks what the project is and writes four files for it: a `Dockerfile`, a `compose.yaml`, a `.dockerignore` and a `README.Docker.md`. On the Mac this course was written on (the home folder shortened to `~`):

```console runnable
$ docker init --version
Version:    v1.4.0
Git commit: 9ccb7a9
$ docker info --format '{{range .ClientInfo.Plugins}}{{if eq .Name "init"}}{{.Path}} {{.Version}}{{end}}{{end}}'
~/.docker/cli-plugins/docker-init v1.4.0
```

That path is a link into the application, `/Applications/Docker.app/Contents/Resources/cli-plugins/docker-init`. An Engine installed without Docker Desktop does not have the plugin, which is why the sandbox's nodes answer:

```console runnable
$ docker init
docker: unknown command: docker init

Run 'docker --help' for more information
```

So this lesson follows a run made on the Mac, and the sandbox gets the files it wrote. `--version` is the command's only flag; everything else is asked interactively, in a terminal. There is no way to pass the answers as flags, so it cannot run in a script or in CI.

It offers eight templates: ASP.NET Core, Go, Java (Maven, packaged as an uber jar), Node, PHP with Apache, Python, Rust, and **Other**, a general-purpose starting point. It looks at the folder first and puts the platform it detects at the top of the list, marked `(detected)`.

## A run, prompt by prompt

The project is one file, `app.py`, a web server from Python's standard library that answers `hello from python` on port 8000, and an empty `requirements.txt`. The whole run, shown once as its final screen (a terminal redraws each prompt as you type, which a recording shows twice):

```console runnable
$ docker init

Welcome to the Docker Init CLI!

This utility will walk you through creating the following files with sensible defaults for your project:
  - .dockerignore
  - Dockerfile
  - compose.yaml
  - README.Docker.md

Let's get started!

? What application platform does your project use? Python
? What version of Python do you want to use? 3.14.3
? What port do you want your app to listen on? 8000
? What is the command you use to run your app (e.g., gunicorn 'myapp.example:app' --bind=0.0.0.0:8000)? python app.py

✔ Created → .dockerignore
✔ Created → Dockerfile
✔ Created → compose.yaml
✔ Created → README.Docker.md

→ Your Docker files are ready!
  Review your Docker files and tailor them to your application.
  Consult README.Docker.md for information about using the generated files.

What's next?
  Start your application by running → docker compose up --build
  Your application will be available at http://localhost:8000
```

Before the first answer, the platform question showed the list, with the detected platform first:

```console
? What application platform does your project use?  [Use arrows to move, type to filter]
> Python - (detected) suitable for a Python server application
  Go - suitable for a Go server application
  Node - suitable for a Node server application
  Rust - suitable for a Rust server application
  ASP.NET Core - suitable for an ASP.NET Core application
  PHP with Apache - suitable for a PHP web application
  Java - suitable for a Java application that uses Maven and packages as an uber jar
  Other - general purpose starting point for containerizing your application
  Don't see something you need? Let us know!
  Quit
```

Each question showed a default in brackets, taken by pressing Enter: `(3.14.3)` for the version, which is the Python installed on that Mac, and `(8000)` for the port. The command question has no default. Other templates ask other things: Node asks for the package manager, whether to run a build script and where its output goes; Go asks for the folder of the main package.

Run it again in the same folder and it stops before any question:

```console
! Warning → The following Docker files already exist in this directory:
  - .dockerignore
  - Dockerfile
  - compose.yaml
  - README.Docker.md

? Do you want to overwrite them? (y/N)
```

`N` is the default. Answering `y` overwrites all four; the documentation warns that overwritten files cannot be recovered, so copy them away first if you changed them.

```quiz
id: init-rerun
question: "You edited the Dockerfile that `docker init` generated, then ran `docker init` again and answered `y` to the overwrite question. What happens to your edits?"
options:
  - text: "They are lost: all four files are written again and nothing is backed up"
    correct: true
  - text: "They are kept, because docker init only writes the files that are missing"
    why: "It lists every existing file and overwrites them all, or none."
  - text: "docker init saves the old files as `Dockerfile.bak` and so on"
    why: "It keeps no backup. Rename or copy the files yourself before answering yes."
  - text: "It merges your changes with the new template"
    why: "It writes the template as it is."
explain: "The default answer is `N`. Answer `y` only after copying the files you changed."
```

## The Dockerfile

The whole generated file, comments included:

```dockerfile
# syntax=docker/dockerfile:1

# Comments are provided throughout this file to help you get started.
# If you need more help, visit the Dockerfile reference guide at
# https://docs.docker.com/go/dockerfile-reference/

# Want to help us make this template better? Share your feedback here: https://forms.gle/ybq9Krt8jtBL3iCk7

ARG PYTHON_VERSION=3.14.3
FROM python:${PYTHON_VERSION}-slim as base

# Prevents Python from writing pyc files.
ENV PYTHONDONTWRITEBYTECODE=1

# Keeps Python from buffering stdout and stderr to avoid situations where
# the application crashes without emitting any logs due to buffering.
ENV PYTHONUNBUFFERED=1

WORKDIR /app

# Create a non-privileged user that the app will run under.
# See https://docs.docker.com/go/dockerfile-user-best-practices/
ARG UID=10001
RUN adduser \
    --disabled-password \
    --gecos "" \
    --home "/nonexistent" \
    --shell "/sbin/nologin" \
    --no-create-home \
    --uid "${UID}" \
    appuser

# Download dependencies as a separate step to take advantage of Docker's caching.
# Leverage a cache mount to /root/.cache/pip to speed up subsequent builds.
# Leverage a bind mount to requirements.txt to avoid having to copy them into
# into this layer.
RUN --mount=type=cache,target=/root/.cache/pip \
    --mount=type=bind,source=requirements.txt,target=requirements.txt \
    python -m pip install -r requirements.txt

# Switch to the non-privileged user to run the application.
USER appuser

# Copy the source code into the container.
COPY . .

# Expose the port that the application listens on.
EXPOSE 8000

# Run the application.
CMD python app.py
```

Line by line:

- `# syntax=docker/dockerfile:1` makes BuildKit fetch the latest 1.x Dockerfile frontend from Docker Hub before building, as [[buildkit-builds]] showed. A build's first steps show it: `resolve image config for docker-image://docker.io/docker/dockerfile:1`.
- `ARG PYTHON_VERSION=3.14.3` before `FROM` is a build argument usable only in `FROM` lines. The image is pinned to a patch release, the one installed where `docker init` ran, not to `3.14`; change it with `--build-arg PYTHON_VERSION=3.14` or edit the line.
- `FROM python:${PYTHON_VERSION}-slim as base` names the stage `base`. Nothing refers to that name; it only makes adding stages later easier.
- `PYTHONDONTWRITEBYTECODE=1` stops Python from writing `.pyc` files, and `PYTHONUNBUFFERED=1` sends `print` output straight to `docker logs` instead of holding it in a buffer.
- `adduser` makes `appuser` with UID 10001, no password, no home folder and no login shell. A UID above 10000 is unlikely to match a real user on the host.
- The dependency step uses two mounts from [[writing-dockerfiles]]: a **cache mount** keeps pip's downloads between builds, and a **bind mount** reads `requirements.txt` from the context without copying it into a layer. It runs as root, before `USER`, so the packages are installed system-wide.
- `USER appuser` comes before `COPY . .`, but `COPY` without `--chown` still makes the files owned by root. The app can read its code and cannot change it, which is what you want.
- `EXPOSE 8000` documents the port; it publishes nothing.
- `CMD python app.py` is the **shell form**. It comes back below.

## compose.yaml, .dockerignore and the README

The Compose file, without its comments:

```yaml
services:
  server:
    build:
      context: .
    ports:
      - 8000:8000
```

One service, `server`, built from the folder and published on port 8000 of every interface. The rest of the file is a commented example of a PostgreSQL service `db` with a health check, a `db-data` volume and a `db-password` secret read from `db/password.txt`, and a `depends_on` with `condition: service_healthy` to paste under `server`. Uncommenting it gives a working pattern from [[compose]].

The `.dockerignore`, after its comment lines:

```text
**/.DS_Store
**/__pycache__
**/.venv
**/.classpath
**/.dockerignore
**/.env
**/.git
**/.gitignore
**/.project
**/.settings
**/.toolstarget
**/.vs
**/.vscode
**/*.*proj.user
**/*.dbmdl
**/*.jfm
**/bin
**/charts
**/docker-compose*
**/compose.y*ml
**/Dockerfile*
**/node_modules
**/npm-debug.log
**/obj
**/secrets.dev.yaml
**/values.dev.yaml
LICENSE
README.md
```

It is the same list for every template, which is why a Python project gets `node_modules` and Visual Studio's `obj` in it. `**/` matches at any depth. It keeps secrets out of the image (`.env`, `secrets.dev.yaml`) and keeps the context small (`.git`, `.venv`). It also excludes the Dockerfile, the Compose file and itself, which does not break the build: the builder reads the Dockerfile separately, before the context (`load build definition from Dockerfile` is the build's first step), and `.dockerignore` only filters what `COPY` can see.

`README.Docker.md` tells you to run `docker compose up --build`, to build with `--platform=linux/amd64` when the cloud's CPU differs from your machine's (a Mac with Apple silicon deploying to amd64 servers), and to push with `docker push myregistry.com/myapp`.

```quiz
id: ignore-dockerfile
question: "The generated `.dockerignore` contains `**/Dockerfile*`. What does that do to `docker build .`?"
options:
  - text: "Nothing to the build: the Dockerfile is read separately; the line only keeps it out of what `COPY . .` copies"
    correct: true
  - text: "The build fails, because the builder cannot find the Dockerfile"
    why: "The Dockerfile is sent as the build definition, before and apart from the context."
  - text: "The build works, but the image has the Dockerfile in /app"
    why: "That is what the line prevents."
  - text: "It excludes the Dockerfile only from multi-stage builds"
    why: ".dockerignore works the same for every build; it filters the context."
explain: "`.dockerignore` shapes the build context. The Dockerfile travels on its own."
```

## Checking what it generated

The files build and run. Copied into the sandbox, the project answers, and runs as `appuser`:

```console runnable
$ docker compose up -d --build
…
 Container init-py-server-1 Started
$ curl localhost:8000
hello from python
$ docker compose exec server sh -c 'tr "\0" " " < /proc/1/cmdline; echo; id'
/bin/sh -c python app.py
uid=10001(appuser) gid=10001(appuser) groups=10001(appuser),100(users)
$ docker compose ps --format '{{.Name}} {{.Ports}}'
init-py-server-1 0.0.0.0:8000->8000/tcp, [::]:8000->8000/tcp
```

(Here and below, `…` stands for build output left out.) The build checks from [[writing-dockerfiles]] find two problems:

```console runnable
$ docker build --check .
…
Check complete, 2 warnings have been found!

WARNING: FromAsCasing - https://docs.docker.com/go/dockerfile/rule/from-as-casing/
'as' and 'FROM' keywords' casing do not match
Dockerfile:10
--------------------
   8 |     
   9 |     ARG PYTHON_VERSION=3.14.3
  10 | >>> FROM python:${PYTHON_VERSION}-slim as base
  11 |     
  12 |     # Prevents Python from writing pyc files.
--------------------

WARNING: JSONArgsRecommended - https://docs.docker.com/go/dockerfile/rule/json-args-recommended/
JSON arguments recommended for CMD to prevent unintended behavior related to OS signals
Dockerfile:51
--------------------
  49 |     
  50 |     # Run the application.
  51 | >>> CMD python app.py
  52 |     
--------------------
$ echo $?
1
```

`--check` runs the checks without building, and exits with 1 when it finds anything, so it can fail a CI job. The first warning is cosmetic. The second one is real, and the `cmdline` above shows it: PID 1 is `/bin/sh -c python app.py`, a shell, and Python is its child. Stopping the container proves it:

```console runnable
$ s=$(date +%s); docker compose stop; echo "stop took $(( $(date +%s) - s ))s"
 Container init-py-server-1 Stopping
 Container init-py-server-1 Stopped
stop took 10s
$ docker compose ps -a --format '{{.Name}} {{.Status}}'
init-py-server-1 Exited (137) Less than a second ago
```

The stop took **10 seconds** and ended in exit code 137, 128 + 9: SIGKILL. Docker sent SIGTERM to PID 1, nothing acted on it, and after the 10-second grace period it sent SIGKILL.

Fix both lines, `AS` in upper case and `CMD` in exec form:

```dockerfile
FROM python:${PYTHON_VERSION}-slim AS base
…
CMD ["python", "app.py"]
```

```console runnable
$ docker build --check .
…
Check complete, no warnings found.
$ docker compose up -d --build
…
$ docker compose exec server sh -c 'tr "\0" " " < /proc/1/cmdline; echo'
python app.py
```

Python is PID 1 now, and the stop still takes **10 seconds**, still `Exited (137)`. The signal reaches Python, and Python ignores it: the kernel does not apply a signal's default action to PID 1 in a PID namespace, so a signal the process has no handler for does nothing. Python installs no handler for SIGTERM, and neither does its `http.server`. [[configuring-containers]] showed the two ways out: handle SIGTERM in the app, or run an init process as PID 1 that does. In Compose, that is one line under the service:

```yaml
services:
  server:
    build:
      context: .
    ports:
      - 8000:8000
    init: true
```

```console runnable
$ docker compose up -d
…
$ docker compose exec server sh -c 'tr "\0" " " < /proc/1/cmdline; echo'
/sbin/docker-init -- python app.py
$ s=$(date +%s); docker compose stop >/dev/null 2>&1; echo "stop took $(( $(date +%s) - s ))s"
stop took 0s
$ docker compose ps -a --format '{{.Status}}'
Exited (143) Less than a second ago
```

The stop took under a second. `docker-init` is PID 1, forwards SIGTERM to Python, which is not PID 1 any more and dies of it: 143 is 128 + 15, SIGTERM.

```quiz
id: why-ten-seconds
question: "After changing `CMD python app.py` to `CMD [\"python\", \"app.py\"]`, `docker stop` still takes 10 seconds and the container exits with 137. Why?"
options:
  - text: "Python is PID 1, has no SIGTERM handler, and the kernel does not apply the default action to PID 1, so the signal is ignored until SIGKILL"
    correct: true
  - text: "The exec form does not pass signals to the process"
    why: "It is the shell form that puts a shell in between. With the exec form, Python gets the signal."
  - text: "Docker sends SIGKILL first and SIGTERM after 10 seconds"
    why: "It is the other way round: SIGTERM, then SIGKILL after the grace period."
  - text: "The image was not rebuilt"
    why: "PID 1's command line shows `python app.py`, so the new image runs."
explain: "Handle SIGTERM in the app or add `init: true` (`docker run --init`); then the stop is immediate and the exit code is 143."
```

## Before relying on it

What else to change in generated files, beyond the two warnings:

- **Pin what you mean.** `3.14.3` is whatever was installed locally. Choose `3.14` to get patch releases on rebuild, or pin a digest as [[supply-chain-security]] recommends.
- **Add a lock.** `requirements.txt` without versions installs whatever is newest on each build. Pin versions, or use hashes with `pip install --require-hashes`.
- **Stop in time.** Add `init: true` or handle SIGTERM, then time `docker compose stop`.
- **Publish on loopback when developing.** `8000:8000` listens on every interface of your machine; `127.0.0.1:8000:8000` keeps it local.
- **Trim `.dockerignore`.** Keep what applies to your project and add your own build output.
- **Add a health check** if something depends on the service, as the commented `db` example does.

```command
id: build-check
question: "Run the build checks on the Dockerfile in the current folder, without building the image."
accept:
  - docker build --check .
  - docker buildx build --check .
pattern: '^docker (buildx )?build --check \.$'
placeholder: docker …
```

## Practice

```task
id: fix-generated
title: Fix a generated project
goal: |
  `~/lab/init` holds a small Python app with the files `docker init` generated for it: the Dockerfile exactly as it was written, the other three shortened. Make it right, and leave it running:

  - `docker build --check .` in that folder finds no warnings
  - the Compose service `server` runs, answers `hello from python` on `localhost:8000`, and still runs as `appuser`
  - its command is in exec form, and it stops as soon as it is asked: an init process is PID 1
hints:
  - "Two lines of the Dockerfile: `as` becomes `AS`, and `CMD python app.py` becomes `CMD [\"python\", \"app.py\"]`."
  - "Add `init: true` to the `server` service in compose.yaml, at the same indentation as `ports`."
  - "`docker compose up -d --build` rebuilds the image and recreates the container."
setup: |
  docker compose -p init down --rmi local -v >/dev/null 2>&1
  rm -rf /home/learner/lab/init && mkdir -p /home/learner/lab/init && cd /home/learner/lab/init
  cat > app.py <<'EOF'
  from http.server import BaseHTTPRequestHandler, HTTPServer

  class Hello(BaseHTTPRequestHandler):
      def do_GET(self):
          self.send_response(200)
          self.end_headers()
          self.wfile.write(b"hello from python\n")

  HTTPServer(("0.0.0.0", 8000), Hello).serve_forever()
  EOF
  : > requirements.txt
  cat > Dockerfile <<'EOF'
  # syntax=docker/dockerfile:1

  # Comments are provided throughout this file to help you get started.
  # If you need more help, visit the Dockerfile reference guide at
  # https://docs.docker.com/go/dockerfile-reference/

  # Want to help us make this template better? Share your feedback here: https://forms.gle/ybq9Krt8jtBL3iCk7

  ARG PYTHON_VERSION=3.14.3
  FROM python:${PYTHON_VERSION}-slim as base

  # Prevents Python from writing pyc files.
  ENV PYTHONDONTWRITEBYTECODE=1

  # Keeps Python from buffering stdout and stderr to avoid situations where
  # the application crashes without emitting any logs due to buffering.
  ENV PYTHONUNBUFFERED=1

  WORKDIR /app

  # Create a non-privileged user that the app will run under.
  # See https://docs.docker.com/go/dockerfile-user-best-practices/
  ARG UID=10001
  RUN adduser \
      --disabled-password \
      --gecos "" \
      --home "/nonexistent" \
      --shell "/sbin/nologin" \
      --no-create-home \
      --uid "${UID}" \
      appuser

  # Download dependencies as a separate step to take advantage of Docker's caching.
  # Leverage a cache mount to /root/.cache/pip to speed up subsequent builds.
  # Leverage a bind mount to requirements.txt to avoid having to copy them into
  # into this layer.
  RUN --mount=type=cache,target=/root/.cache/pip \
      --mount=type=bind,source=requirements.txt,target=requirements.txt \
      python -m pip install -r requirements.txt

  # Switch to the non-privileged user to run the application.
  USER appuser

  # Copy the source code into the container.
  COPY . .

  # Expose the port that the application listens on.
  EXPOSE 8000

  # Run the application.
  CMD python app.py
  EOF
  cat > compose.yaml <<'EOF'
  # Comments are provided throughout this file to help you get started.
  # If you need more help, visit the Docker Compose reference guide at
  # https://docs.docker.com/go/compose-spec-reference/

  # Here the instructions define your application as a service called "server".
  # This service is built from the Dockerfile in the current directory.
  services:
    server:
      build:
        context: .
      ports:
        - 8000:8000
  EOF
  printf '**/.DS_Store\n**/__pycache__\n**/.venv\n**/.dockerignore\n**/.env\n**/.git\n**/.gitignore\n**/docker-compose*\n**/compose.y*ml\n**/Dockerfile*\n**/node_modules\nLICENSE\nREADME.md\n' > .dockerignore
  printf '### Building and running your application\n\nWhen you are ready, start your application by running:\n`docker compose up --build`.\n' > README.Docker.md
  docker pull -q python:3.14.3-slim >/dev/null 2>&1
checks:
  - name: The build checks find no warnings
    run: cd /home/learner/lab/init && docker build --check . 2>&1 | tail -n 1
    expect: Check complete, no warnings found.
  - name: server answers on port 8000
    run: curl -s --max-time 3 localhost:8000
    expect: hello from python
    within: 30
  - name: It runs as appuser
    run: docker exec init-server-1 id -un
    expect: appuser
  - name: Its command is in exec form
    run: docker inspect init-server-1 --format '{{json .Config.Cmd}}'
    expect: '["python","app.py"]'
  - name: An init process is PID 1
    run: docker exec init-server-1 cat /proc/1/cmdline | tr '\0' ' '
    match: '/sbin/docker-init -- python app\.py'
solution: |
  cd /home/learner/lab/init
  sed -i 's/-slim as base/-slim AS base/; s/^CMD python app.py$/CMD ["python", "app.py"]/' Dockerfile
  yq -i '.services.server.init = true' compose.yaml
  docker build --check .
  docker compose up -d --build
```

```mistakes Common mistakes
- **Answering `y` to the overwrite question after editing the files.** All four are replaced and nothing is kept.
- **Running the generated files without checking them.** Run `docker build --check .` and time a `docker compose stop`.
- **Stopping at the exec form.** Python as PID 1 still ignores SIGTERM; add `init: true` or a handler.
- **Keeping the patch version it guessed.** It is the one installed on the machine where you ran it, not a choice.
- **Expecting `docker init` in CI or on a server.** It is interactive and ships with Docker Desktop only.
```
