---
id: compose-application-model
title: The Compose application model
summary: Typing a `docker run` line per container stops scaling at the second container. Compose describes the whole application, its services, networks and volumes, in one `compose.yaml`, and brings it up or tears it down with one command. Learn the file, the project it becomes, and the lifecycle commands you will use every day.
minutes: 24
objectives:
  - Write a `compose.yaml` with services, images and published ports
  - Read `docker compose config` to see what Compose understood
  - Explain projects, and how Compose names containers, networks and volumes
  - Know which of `-p`, the environment, `name:` and the folder wins, and why
  - Find a project's objects through the labels Compose writes on them
  - Run the lifecycle with `up -d`, `ps`, `logs`, `config` and `down`
  - Translate `docker run` commands into Compose services
sources:
  - title: How Compose works
    url: https://docs.docker.com/compose/intro/compose-application-model/
  - title: Docker Compose quickstart
    url: https://docs.docker.com/compose/gettingstarted/
  - title: docker compose up
    url: https://docs.docker.com/reference/cli/docker/compose/up/
resources:
  - title: "Compose file reference"
    url: https://docs.docker.com/reference/compose-file/
    kind: reference
    note: "Every key a compose.yaml can hold. Keep it open while writing files."
  - title: "Specify a project name"
    url: https://docs.docker.com/compose/how-tos/project-name/
    kind: docs
    note: "The name: key, -p, COMPOSE_PROJECT_NAME and the folder name, in order of precedence."
  - title: "docker compose down"
    url: https://docs.docker.com/reference/cli/docker/compose/down/
    kind: reference
    note: "What down removes by default, and the flags that remove volumes and images too."
  - title: "Awesome Compose"
    url: https://github.com/docker/awesome-compose
    kind: guide
    note: "Dozens of real multi-service samples to read after this module."
  - title: "The Compose Specification"
    url: https://github.com/compose-spec/compose-spec
    kind: spec
    note: "The open standard behind compose.yaml, shared by Docker Compose and other tools."
---

## One file for the whole application

Here is a web server as a Compose application:

```yaml
# /home/learner/lab/m08/hello/compose.yaml
name: hello
services:
  web:
    image: nginx:alpine
    ports:
      - "8110:80"
```

```console runnable
$ cd /home/learner/lab/m08/hello
$ docker compose up -d
 Network hello_default Created
 Container hello-web-1 Created
 Container hello-web-1 Started
$ docker compose ps
NAME          IMAGE          COMMAND                  SERVICE   CREATED         STATUS         PORTS
hello-web-1   nginx:alpine   "/docker-entrypoint.…"   web       2 seconds ago   Up 1 second    0.0.0.0:8110->80/tcp, [::]:8110->80/tcp
```

- A **service** is one kind of container in your application: its image, command, ports, environment and so on. Most keys map to a `docker run` flag you already know.
- `docker compose` looks for `compose.yaml` in the current folder, then in each parent folder (older names such as `docker-compose.yml` still work).
- `up -d` creates whatever is missing and starts everything in the background. Run it again after editing the file and Compose changes only what changed.

### What Compose understood

`docker compose config` prints the file back after defaults, variables and short forms have been worked out. It starts nothing, so it is the first thing to run when a file does not do what you expected:

```console runnable
$ docker compose config
name: hello
services:
  web:
    image: nginx:alpine
    networks:
      default: null
    ports:
      - mode: ingress
        target: 80
        published: "8110"
        protocol: tcp
networks:
  default:
    name: hello_default
```

The file had five lines in it. Two things appeared that nobody wrote:

- **A network.** Compose adds `default` to every service that does not name one, and the `networks:` block at the bottom says it will be called `hello_default`. This is why services can reach each other by name without a `docker network create`.
- **The port, in full.** `"8110:80"` became four fields. `target` is the port inside the container, `published` the one on the host, and `mode: ingress` is how a published port behaves in Swarm — meaningless here, but part of the same shared schema.

### up is not a start button

`up -d` creates what is missing, changes what has changed, and leaves the rest alone. Running it a second time on an unchanged file does almost nothing, and says so:

```console runnable
$ docker compose up -d
 Container hello-web-1 Running
```

Add `environment: {GREETING: hello}` to the service and run the same command. A container's environment cannot be changed after it is created, so this one cannot be reused:

```console runnable
$ docker compose up -d
 Container hello-web-1 Recreate
 Container hello-web-1 Recreated
 Container hello-web-1 Starting
 Container hello-web-1 Started
```

`Running`, `Recreated`, `Started` — the verb in that output is Compose telling you how much it had to do. Watching it is the quickest way to notice that an edit you thought was harmless replaces a container.

## Projects and names

Everything Compose creates belongs to a **project**. The project name prefixes everything:

| Object | Name |
| --- | --- |
| container | `hello-web-1` (project, service, number) |
| default network | `hello_default` |
| named volume `data` | `hello_data` |

```diagram compose-model
```

### Where the name comes from

Four places can set it, and they are tried in this order: the `-p` flag, then `COMPOSE_PROJECT_NAME`, then the `name:` key in the file, then the name of the folder. The same service, started four ways:

```console runnable
$ docker compose up -d
 Container shop-web-1 Started
$ docker compose ps --format '{{.Name}}'
shop-web-1
```

No `name:` key, so the folder `~/lab/m08/shop` named it. Set the environment variable and the folder stops mattering:

```console runnable
$ COMPOSE_PROJECT_NAME=fromenv docker compose up -d
 Container fromenv-web-1 Started
$ COMPOSE_PROJECT_NAME=fromenv docker compose ps --format '{{.Name}}'
fromenv-web-1
```

Now add `name: fromfile` to the file and keep the variable set. The variable still wins:

```console runnable
$ COMPOSE_PROJECT_NAME=fromenv docker compose up -d
 Container fromenv-web-1 Started
```

Which is worth knowing, because it is the opposite of the usual rule that the file is the truth. A `name:` key makes the project predictable wherever the file is checked out, but it does not defend against an exported variable. `-p` beats both:

```console runnable
$ COMPOSE_PROJECT_NAME=fromenv docker compose -p fromflag up -d
 Container fromflag-web-1 Started
```

Note also that every command after `up` needs the same answer. `docker compose ps` with the variable unset would look in the project named after the folder and report nothing running — the containers are fine, you are asking about a different project.

The name is not free-form, since it becomes part of container, network and volume names:

```console runnable
$ docker compose -p Shop_Front up -d
invalid project name "Shop_Front": must consist only of lowercase alphanumeric characters, hyphens, and underscores as well as start with a letter or number
```

### The labels that make it a project

A project is not a thing the daemon knows about. It is a set of labels Compose writes on everything it creates, and reads back to work out what belongs to what:

```console runnable
$ docker inspect -f '{{range $k, $v := .Config.Labels}}{{$k}}={{$v}}{{println}}{{end}}' hello-web-1
com.docker.compose.config-hash=13b7714de09f02e1d362de36afa25487b3b209f63533b12fb0063696e1a44fbe
com.docker.compose.container-number=1
com.docker.compose.depends_on=
com.docker.compose.image=sha256:84dd96a0337ae0f15be81afa8c6bd99d06a514a2ab71a1503aba91ce4392ecc2
com.docker.compose.oneoff=False
com.docker.compose.project.config_files=/home/learner/lab/m08/hello/compose.yaml
com.docker.compose.project.working_dir=/home/learner/lab/m08/hello
com.docker.compose.project=hello
com.docker.compose.replace=web-1
com.docker.compose.service=web
com.docker.compose.version=5.5.1
maintainer=NGINX Docker Maintainers <docker-maint@nginx.com>
```

- `project`, `service` and `container-number` are the three parts of the container's name, kept separately so Compose does not have to parse the name back apart.
- `config-hash` is a fingerprint of this service's resolved declaration. This is what `up` compares to decide between `Running` and `Recreated` above.
- `project.config_files` and `project.working_dir` record which file this came from and where it was run, which is what `docker compose ls` reports without being told.
- `oneoff=False` distinguishes a service container from one started by `docker compose run`, so `up` and `down` leave those alone.
- `maintainer` is not Compose's. It came from the image, and is a reminder that these labels share one namespace with whatever the image author set.

Anything you can filter on, you can find:

```console runnable
$ docker ps --filter label=com.docker.compose.project=shop --format '{{.Names}}\t{{.Image}}'
shop-cache-1	redis:alpine
shop-web-1	nginx:alpine
```

```quiz
id: project-name
question: A file without `name:` sits in `/home/me/shop/compose.yaml` and defines the service `db`. What is the container called after `docker compose up`?
options:
  - "`db`"
  - text: "`shop-db-1`"
    correct: true
  - "`compose-db-1`"
  - "`db_shop_1`"
explain: Without `name:`, the folder name becomes the project name.
```

```quiz
id: project-name-order
question: 'A file contains `name: web-app`, and `COMPOSE_PROJECT_NAME=staging` is exported. What is the project called?'
options:
  - text: "`staging` — the environment variable is checked before the file's `name:` key"
    correct: true
  - "`web-app` — the file is always the source of truth"
  - "`web-app-staging` — the two are combined"
  - Compose refuses to start, because the two disagree
explain: The order is `-p`, then `COMPOSE_PROJECT_NAME`, then `name:`, then the folder name. An exported variable quietly overrides the file, which is the one case where the file is not the answer.
```

### Finding the file

`docker compose` looks for `compose.yaml` in the current folder, then in each parent folder, which is why it works from anywhere inside a project:

```console runnable
$ pwd
/home/learner/lab/m08/hello/src/deep
$ docker compose ps
NAME          IMAGE          COMMAND                  SERVICE   CREATED        STATUS                  PORTS
hello-web-1   nginx:alpine   "/docker-entrypoint.…"   web       1 second ago   Up Less than a second   0.0.0.0:8110->80/tcp, [::]:8110->80/tcp
```

The older name `docker-compose.yml` still works. If both are present, Compose says which one it took rather than guessing silently:

```console runnable
$ docker compose config
time="2026-10-08T11:24:45Z" level=warning msg="Found multiple config files with supported names: /home/learner/lab/m08/both/compose.yaml, /home/learner/lab/m08/both/docker-compose.yml"
time="2026-10-08T11:24:45Z" level=warning msg="Using /home/learner/lab/m08/both/compose.yaml"
name: fromcomposeyaml
```

## The daily commands

| Command | Does |
| --- | --- |
| `docker compose up -d` | create and start the application |
| `docker compose ps` | list its containers (add `-a` for stopped ones) |
| `docker compose logs -f web` | follow one service's logs |
| `docker compose config` | print the fully resolved file, after defaults and variables |
| `docker compose down` | stop and remove its containers and networks |
| `docker compose ls` | list running projects |

`down` leaves **named volumes and images** in place, so data survives. Lesson 4 shows how to remove them on purpose.

`docker compose ls` is the one command that does not need to be run inside a project, because the labels already say where each one came from:

```console runnable
$ docker compose ls
NAME                STATUS              CONFIG FILES
hello               running(1)          /home/learner/lab/m08/hello/compose.yaml
shop                running(2)          /home/learner/lab/m08/shop/compose.yaml
```

`running(2)` is the number of containers, not services — a scaled service counts once per replica. Stopped projects are hidden unless asked for, which is how a project you forgot about goes unnoticed:

```console runnable
$ docker compose stop
$ docker compose ls --all
NAME                STATUS              CONFIG FILES
hello               running(1)          /home/learner/lab/m08/hello/compose.yaml
shop                exited(2)           /home/learner/lab/m08/shop/compose.yaml
```

`logs` prefixes every line with the service it came from, so one command can follow a whole application:

```console runnable
$ docker compose logs web
web-1  | 2026/10/08 11:24:42 [notice] 1#1: getrlimit(RLIMIT_NOFILE): 1048576:1048576
web-1  | 2026/10/08 11:24:42 [notice] 1#1: start worker processes
web-1  | 2026/10/08 11:24:42 [notice] 1#1: start worker process 30
web-1  | 2026/10/08 11:24:42 [notice] 1#1: start worker process 31
web-1  | 2026/10/08 11:24:42 [notice] 1#1: start worker process 32
web-1  | 2026/10/08 11:24:42 [notice] 1#1: start worker process 33
```

The prefix is `web-1`, the service and replica number, not the container's full name — the same shortening Compose uses in its own progress output.

```quiz
id: down-keeps
question: What does a plain `docker compose down` leave behind?
options:
  - Nothing at all
  - text: Named volumes and images
    correct: true
  - The containers, stopped
  - The network
explain: Containers and networks are removed. Data in named volumes is kept.
```

## From docker run to Compose

```sh runnable
docker network create shop
docker run -d --name web --network shop -p 8080:80 nginx:alpine
docker run -d --name cache --network shop -v cache-data:/data redis:alpine
```

```yaml
name: shop
services:
  web:
    image: nginx:alpine
    ports: ["8080:80"]
  cache:
    image: redis:alpine
    volumes: ["cache-data:/data"]
volumes:
  cache-data:
```

No network command: Compose creates `shop_default` and attaches every service to it, with service names as DNS names. Named volumes must be declared under the top-level `volumes:` key.

```command
id: compose-logs-cmd
question: Follow the logs of the service `api` in the Compose project of the current folder.
accept:
  - docker compose logs -f api
  - docker compose logs --follow api
  - docker compose logs api -f
pattern: '^docker compose logs ((-f|--follow) api|api (-f|--follow))$'
```

```mistakes
- **Running `docker compose` in the wrong folder.** It reads the `compose.yaml` of the current folder or, failing that, of the nearest parent folder that has one, unless `-f` names a file.
- **Forgetting the top-level `volumes:` entry** for a named volume.
- **Deleting containers by hand** instead of `docker compose down`, leaving the network behind.
- **Relying on the folder name** as project name, then renaming the folder and getting a second copy of everything.
- **An exported `COMPOSE_PROJECT_NAME`** left over from another shell, which overrides the `name:` key and quietly puts everything in the wrong project.
```

## Practice

```task
id: hello-up
title: Your first Compose project
goal: |
  In `~/lab/m08/hello`, write a `compose.yaml` with the project name `hello` and one service `web` from `nginx:alpine`, published on host port **8110**. Start it in the background.
checks:
  - name: The web service of project hello is running
    run: docker ps --filter label=com.docker.compose.project=hello --format '{{.Label "com.docker.compose.service"}} {{.State}}'
    expect: web running
  - name: It serves the nginx page on 8110
    run: curl -s localhost:8110 | grep -o 'Welcome to nginx!' | head -1
    expect: Welcome to nginx!
    within: 20
solution: |
  mkdir -p /home/learner/lab/m08/hello && cd /home/learner/lab/m08/hello
  printf 'name: hello\nservices:\n  web:\n    image: nginx:alpine\n    ports:\n      - "8110:80"\n' > compose.yaml
  docker compose up -d
  cd ~
```

```task
id: hello-down
title: Tear it down
goal: |
  Remove the `hello` project with Compose, containers and network included. The button below starts it if it is not running.
setup: |
  mkdir -p /home/learner/lab/m08/hello && cd /home/learner/lab/m08/hello
  [ -f compose.yaml ] || printf 'name: hello\nservices:\n  web:\n    image: nginx:alpine\n    ports:\n      - "8110:80"\n' > compose.yaml
  docker compose up -d >/dev/null 2>&1
checks:
  - name: No containers of project hello are left
    run: docker ps -aq --filter label=com.docker.compose.project=hello | wc -l
    expect: "0"
  - name: The hello_default network is gone
    run: docker network inspect hello_default >/dev/null 2>&1 && echo still-there || echo removed
    expect: removed
solution: |
  cd /home/learner/lab/m08/hello && docker compose down
  cd ~
```

```exercise
id: translate
title: From docker run to compose.yaml
prompt: |
  Turn these two commands into a `compose.yaml` with the project name `translate`:

  - `docker run -d --name web -p 8114:80 nginx:alpine`
  - `docker run -d --name cache -v cache-data:/data redis:alpine`

  The checker starts your file with `docker compose up -d` and inspects the result.
file: /home/learner/lab/m08/translate/compose.yaml
lang: yaml
starter: |
  name: translate
  services:
lint:
  - name: Declares the named volume at the top level
    match: '^volumes:'
checks:
  - name: The file is valid and has web and cache
    run: cd /home/learner/lab/m08/translate && docker compose config --services | sort | tr '\n' ' '
    expect: cache web
  - name: Both services start
    run: cd /home/learner/lab/m08/translate && docker compose up -d >/dev/null 2>&1; docker ps --filter label=com.docker.compose.project=translate --format '{{.Label "com.docker.compose.service"}}' | sort | tr '\n' ' '
    expect: cache web
  - name: web is published on 8114
    run: docker port translate-web-1 80/tcp | grep -c '^0\.0\.0\.0:8114$'
    expect: "1"
  - name: cache keeps /data in the volume translate_cache-data
    run: docker inspect -f '{{range .Mounts}}{{.Name}}:{{.Destination}}{{end}}' translate-cache-1
    expect: translate_cache-data:/data
solution: |
  name: translate
  services:
    web:
      image: nginx:alpine
      ports:
        - "8114:80"
    cache:
      image: redis:alpine
      volumes:
        - cache-data:/data
  volumes:
    cache-data:
```
