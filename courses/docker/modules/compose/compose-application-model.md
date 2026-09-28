---
id: compose-application-model
title: The Compose application model
summary: Typing a `docker run` line per container stops scaling at the second container. Compose describes the whole application, its services, networks and volumes, in one `compose.yaml`, and brings it up or tears it down with one command. Learn the file, the project it becomes, and the lifecycle commands you will use every day.
minutes: 16
objectives:
  - Write a `compose.yaml` with services, images and published ports
  - Explain projects, and how Compose names containers, networks and volumes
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
# /root/lab/m08/hello/compose.yaml
name: hello
services:
  web:
    image: nginx:alpine
    ports:
      - "8110:80"
```

```console
$ cd /root/lab/m08/hello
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

## Projects and names

Everything Compose creates belongs to a **project**. The project name comes from `-p` or `COMPOSE_PROJECT_NAME` if you set one, else from the `name:` key, else from the folder name. It prefixes everything:

| Object | Name |
| --- | --- |
| container | `hello-web-1` (project, service, number) |
| default network | `hello_default` |
| named volume `data` | `hello_data` |

```diagram compose-model
```

Every container also carries labels such as `com.docker.compose.project=hello` and `com.docker.compose.service=web`. Compose finds its own objects through them, and so can you:

```sh
docker ps --filter label=com.docker.compose.project=hello
```

Setting `name:` in the file makes the names predictable, whichever folder the file lives in.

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

`docker compose config` is the best debugging tool Compose has. It shows exactly what Compose understood, including the default network it added and every port in long form.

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

```sh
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
```

## Practice

```task
id: hello-up
title: Your first Compose project
goal: |
  In `/root/lab/m08/hello`, write a `compose.yaml` with the project name `hello` and one service `web` from `nginx:alpine`, published on host port **8110**. Start it in the background.
checks:
  - name: The web service of project hello is running
    run: docker ps --filter label=com.docker.compose.project=hello --format '{{.Label "com.docker.compose.service"}} {{.State}}'
    expect: web running
  - name: It serves the nginx page on 8110
    run: curl -s localhost:8110 | grep -o 'Welcome to nginx!' | head -1
    expect: Welcome to nginx!
    within: 20
solution: |
  mkdir -p /root/lab/m08/hello && cd /root/lab/m08/hello
  printf 'name: hello\nservices:\n  web:\n    image: nginx:alpine\n    ports:\n      - "8110:80"\n' > compose.yaml
  docker compose up -d
  cd /root
```

```task
id: hello-down
title: Tear it down
goal: |
  Remove the `hello` project with Compose, containers and network included. The button below starts it if it is not running.
setup: |
  mkdir -p /root/lab/m08/hello && cd /root/lab/m08/hello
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
  cd /root/lab/m08/hello && docker compose down
  cd /root
```

```exercise
id: translate
title: From docker run to compose.yaml
prompt: |
  Turn these two commands into a `compose.yaml` with the project name `translate`:

  - `docker run -d --name web -p 8114:80 nginx:alpine`
  - `docker run -d --name cache -v cache-data:/data redis:alpine`

  The checker starts your file with `docker compose up -d` and inspects the result.
file: /root/lab/m08/translate/compose.yaml
lang: yaml
starter: |
  name: translate
  services:
lint:
  - name: Declares the named volume at the top level
    match: '^volumes:'
checks:
  - name: The file is valid and has web and cache
    run: cd /root/lab/m08/translate && docker compose config --services | sort | tr '\n' ' '
    expect: cache web
  - name: Both services start
    run: cd /root/lab/m08/translate && docker compose up -d >/dev/null 2>&1; docker ps --filter label=com.docker.compose.project=translate --format '{{.Label "com.docker.compose.service"}}' | sort | tr '\n' ' '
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
