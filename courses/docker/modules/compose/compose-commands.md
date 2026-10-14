---
id: compose-commands
title: The rest of the Compose CLI
summary: "`docker compose --help` lists more than thirty commands, and the earlier lessons used about half of them. This lesson runs the rest against one small project, with real output: `version`; `pull`, `push` and `images` and the services each one skips; `create` and `start` without `up`; `pause`, `unpause`, `kill`, `rm` and `wait` and their exit statuses; `port`, `volumes`, `stats`, `top` and `events`; `cp`, `commit` and `export` and which replica each one picks; `scale` and the anonymous volumes it leaves behind; `attach` and its signals; one-off containers, which most of these commands ignore; and the experimental `alpha viz` and `alpha generate`."
minutes: 46
objectives:
  - Pull, push and list a project's images, and predict which services `pull` and `push` skip
  - Create, start, pause, kill, remove and wait for service containers without `up`, and read each command's exit status
  - Select containers by state with `ps --status`, and give a one-off the service's ports and network names with `--service-ports` and `--use-aliases`
  - Read a running project's ports, volumes, resource use, processes and events
  - Copy files in and out of service containers, and snapshot or export one, knowing which replica each command picks
  - Scale a service, attach to it, and generate a graph or a Compose file with the `alpha` commands
sources:
  - title: docker compose (command reference)
    url: https://docs.docker.com/reference/cli/docker/compose/
  - title: docker compose pull
    url: https://docs.docker.com/reference/cli/docker/compose/pull/
  - title: docker compose push
    url: https://docs.docker.com/reference/cli/docker/compose/push/
  - title: docker compose images
    url: https://docs.docker.com/reference/cli/docker/compose/images/
  - title: docker compose create
    url: https://docs.docker.com/reference/cli/docker/compose/create/
  - title: docker compose pause
    url: https://docs.docker.com/reference/cli/docker/compose/pause/
  - title: docker compose kill
    url: https://docs.docker.com/reference/cli/docker/compose/kill/
  - title: docker compose rm
    url: https://docs.docker.com/reference/cli/docker/compose/rm/
  - title: docker compose wait
    url: https://docs.docker.com/reference/cli/docker/compose/wait/
  - title: docker compose port
    url: https://docs.docker.com/reference/cli/docker/compose/port/
  - title: docker compose stats
    url: https://docs.docker.com/reference/cli/docker/compose/stats/
  - title: docker compose events
    url: https://docs.docker.com/reference/cli/docker/compose/events/
  - title: docker compose cp
    url: https://docs.docker.com/reference/cli/docker/compose/cp/
  - title: docker compose commit
    url: https://docs.docker.com/reference/cli/docker/compose/commit/
  - title: docker compose export
    url: https://docs.docker.com/reference/cli/docker/compose/export/
  - title: docker compose scale
    url: https://docs.docker.com/reference/cli/docker/compose/scale/
  - title: docker compose attach
    url: https://docs.docker.com/reference/cli/docker/compose/attach/
  - title: "Experimental features, which docker compose alpha prints a link to"
    url: https://docs.docker.com/go/experimental/
resources:
  - title: Compose source
    url: https://github.com/docker/compose/tree/main/pkg/compose
    kind: tool
    note: "cp.go, commit.go, export.go, remove.go, wait.go, scale.go, push.go and containers.go (getSpecifiedContainer, which picks the replica). Quoted here from v5.5.1."
  - title: docker container attach
    url: https://docs.docker.com/reference/cli/docker/container/attach/
    kind: reference
    note: "`docker compose attach` runs the same code as `docker attach`, including detach keys and `--sig-proxy`."
  - title: docker system events
    url: https://docs.docker.com/reference/cli/docker/system/events/
    kind: reference
    note: "Every event type and action that `docker compose events` can show."
---

The Compose lessons so far used `up`, `down`, `ps`, `logs`, `exec`, `run`, `build`, `config`, `restart`, `stop`, `start`, `ls`, `watch` and `publish`, and listed `top` in a table. `docker compose --help` lists more. This lesson runs each of the others against one small project and shows what it prints, what it picks and how it exits. Everything below was run with Compose v5.5.1 and the Docker 29.8.1 CLI.

The project lives in `~/lab/m08/ops`. It is called `ops` and has three services:

```yaml
name: ops
services:
  web:
    image: busybox:1.37
    command: httpd -f -p 8080 -h /www
    ports:
      - "8080"
      - "5353:5353/udp"
    volumes:
      - pages:/www
      - /cache
  worker:
    image: alpine:3.22
    command: sh -c 'trap "echo worker got HUP" HUP; trap "echo worker got TERM; exit 0" TERM; while true; do sleep 1; done'
    depends_on: [web]
  app:
    build: ./app
    image: ops-app:dev
volumes:
  pages:
```

- **`web`** serves `/www` with BusyBox's `httpd`. `"8080"` publishes container port 8080 on a host port the daemon picks. `"5353:5353/udp"` publishes UDP port 5353 on the same host port. `/www` is the named volume `pages`, and `/cache` is an anonymous volume.
- **`worker`** is a shell loop that prints a line when it receives `SIGHUP` and exits cleanly on `SIGTERM`. It depends on `web`.
- **`app`** is built from `./app/Dockerfile`, which is two lines:

```dockerfile
FROM busybox:1.37
CMD ["echo", "built"]
```

It also has `image: ops-app:dev`, so the image it builds is called `ops-app:dev` and `app` prints `built` and exits.

## version

```console runnable
$ docker compose version
Docker Compose version v5.5.1
$ docker compose version --short
5.5.1
$ docker compose version --format json
{"version":"v5.5.1"}
```

- **No flag** prints a sentence, which is what a person reads.
- **`--short`** prints the number alone, without the `v`. Scripts compare this.
- **`--format json`** (or `-f json`) prints one JSON object with the `v`. The reference lists two values for `--format`: `pretty` (the default) and `json`.

`docker compose version` is the plugin's own version. `docker version` does not print it.

## Images: pull, push and images

### pull

`pull` downloads the image of every service, without creating anything. In this project, that fails:

```console runnable
$ docker compose pull; echo "exit status $?"
 Image ops-app:dev Pulling 
 Image busybox:1.37 Pulling 
 Image alpine:3.22 Pulling 
 Image ops-app:dev failed to resolve reference "docker.io/library/ops-app:dev": docker.io/library/ops-app:dev: not found 
 16fc4f52163f Pulling fs layer 0B
 37a98a5c0ed3 Download complete 0B
 237cf59f8e65 Download complete 0B
 16fc4f52163f Download complete 0B
 16fc4f52163f Pull complete 0B
 Image alpine:3.22 Pulled 
 af820adcc158 Pulling fs layer 0B
 9eac587a9921 Download complete 0B
 af820adcc158 Download complete 0B
 af820adcc158 Pull complete 0B
 Image busybox:1.37 Pulled 
time="2026-09-30T02:36:40Z" level=warning msg="WARNING: Some service image(s) must be built from source by running:\n    docker compose build app"
Error response from daemon: failed to resolve reference "docker.io/library/ops-app:dev": docker.io/library/ops-app:dev: not found
exit status 1
```

Line by line:

- **`Image … Pulling`**, one line per image, all three at once. `pull` works on images, not on services, and pulls them in parallel.
- **`failed to resolve reference "docker.io/library/ops-app:dev"`**. `app` has both `build:` and `image:`. `pull` tries the name in `image:`, which has no registry in it, so it becomes `docker.io/library/ops-app:dev`. There is no such image on Docker Hub. It exists only once someone runs `docker compose build`.
- **The lines that start with a short hex ID** are layers: `Pulling fs layer`, `Download complete`, `Pull complete`. The `0B` at the end is the size field of each progress event, which stays at `0B` in this plain output.
- **`Image alpine:3.22 Pulled`** and **`Image busybox:1.37 Pulled`**. The other two images arrived despite the failure.
- **The `WARNING`** tells you which service to build instead.
- **`exit status 1`**, because one image failed.

Two flags deal with this:

```console runnable
$ docker compose pull --ignore-buildable; echo "exit status $?"
 Image ops-app:dev Skipped Image can be built
 Image alpine:3.22 Pulling 
 Image busybox:1.37 Pulling 
 Image alpine:3.22 Pulled 
 Image busybox:1.37 Pulled 
exit status 0
$ docker compose pull --policy missing; echo "exit status $?"
 Image alpine:3.22 Skipped Image is already present locally
 Image busybox:1.37 Skipped Image is already present locally
 Image ops-app:dev Pulling 
 Image ops-app:dev failed to resolve reference "docker.io/library/ops-app:dev": docker.io/library/ops-app:dev: not found 
time="2026-09-30T02:36:43Z" level=warning msg="WARNING: Some service image(s) must be built from source by running:\n    docker compose build app"
Error response from daemon: failed to resolve reference "docker.io/library/ops-app:dev": docker.io/library/ops-app:dev: not found
exit status 1
```

- **`--ignore-buildable`** skips every service that has a `build:` section (`Skipped Image can be built`). This is the flag for CI jobs that pull the base images and build the rest.
- **`--policy missing`** skips images that are already in the image store (`Skipped Image is already present locally`) and pulls the others. `ops-app:dev` is missing, so it still tries it and still fails. The other value is `--policy always`.
- **`--ignore-pull-failures`** (not shown) pulls what it can and does not fail for the rest.

`-q` removes the per-layer lines (from the source, the layer events are sent only `if !quietPull`). The per-image lines stay, even with `-q`:

```console runnable
$ docker compose pull -q --ignore-buildable; echo "exit status $?"
 Image ops-app:dev Skipped Image can be built
 Image busybox:1.37 Pulling 
 Image alpine:3.22 Pulling 
 Image busybox:1.37 Pulled 
 Image alpine:3.22 Pulled 
exit status 0
```

With service names, `pull` pulls only those services' images. `--include-deps` adds the services they depend on:

```console runnable
$ docker compose pull worker; echo "exit status $?"
 Image alpine:3.22 Pulling 
 Image alpine:3.22 Pulled 
exit status 0
$ docker compose pull --include-deps worker; echo "exit status $?"
 Image alpine:3.22 Pulling 
 Image busybox:1.37 Pulling 
 Image alpine:3.22 Pulled 
 Image busybox:1.37 Pulled 
exit status 0
```

`worker` depends on `web`, so `--include-deps worker` pulls `busybox:1.37` too.

### push

`push` is the other direction: it pushes the images of the services you build. The lab runs a registry on `localhost:5000` and a second project in `~/lab/m08/push`:

```console runnable
$ cat compose.yaml
name: pushdemo
services:
  api:
    build:
      context: ./api
      tags:
        - localhost:5000/ops/api:latest
    image: localhost:5000/ops/api:1.0
  front:
    build: ./api
    image: localhost:5000/ops/front:1.0
    depends_on: [api]
  cache:
    image: busybox:1.37
  tool:
    build: ./api
```

- **`api`** is built and named `localhost:5000/ops/api:1.0`. `build.tags` gives the same image a second name, `localhost:5000/ops/api:latest`.
- **`front`** is built too, and depends on `api`.
- **`cache`** only has `image:`. Nothing builds it.
- **`tool`** only has `build:`. Its image gets the default name `pushdemo-tool`.

Pushing before building:

```console runnable
$ docker compose push; echo "exit status $?"
 cache Skipped 
 tool Skipped 
 localhost:5000/ops/front:1.0 Pushing 
 localhost:5000/ops/api:latest Pushing 
 localhost:5000/ops/api:1.0 Pushing 
 localhost:5000/ops/api:1.0 tag does not exist: localhost:5000/ops/api:1.0 
 localhost:5000/ops/front:1.0 tag does not exist: localhost:5000/ops/api:1.0 
 localhost:5000/ops/api:latest tag does not exist: localhost:5000/ops/api:1.0 
tag does not exist: localhost:5000/ops/api:1.0
exit status 1
```

- **`cache Skipped`** and **`tool Skipped`**. From the source, a service is pushed only when it has both `build` and `image`:

  ```go
  if service.Build == nil || service.Image == "" {
  ```

  `cache` pulls someone else's image, so there is nothing of yours to push. `tool` has no name to push to.
- **Three pushes, not two.** Each service is pushed under its `image:` name and every name in `build.tags`.
- **`tag does not exist`**: the images have not been built. All three lines show the same message, the first failure's, and the command exits 1.

After `docker compose build`, the images exist:

```console runnable
$ docker images --format "{{.Repository}}:{{.Tag}}" | grep -E "ops|pushdemo" | sort
localhost:5000/ops/api:1.0
localhost:5000/ops/api:latest
localhost:5000/ops/front:1.0
ops-app:dev
pushdemo-tool:latest
$ docker compose push; echo "exit status $?"
 tool Skipped 
 cache Skipped 
 localhost:5000/ops/front:1.0 Pushing 
 localhost:5000/ops/api:1.0 Pushing 
 localhost:5000/ops/api:latest Pushing 
 af820adcc158  
 44136fa355b3  
 9db9fb90cfdf  
 localhost:5000/ops/api:1.0 Pushed 
 44136fa355b3  
 af820adcc158  
 9db9fb90cfdf  
 localhost:5000/ops/api:latest Pushed 
 44136fa355b3  
 af820adcc158  
 23fe59b6a013  
 localhost:5000/ops/front:1.0 Pushed 
exit status 0
$ crane ls localhost:5000/ops/api; crane ls localhost:5000/ops/front
1.0
latest
1.0
```

The hex IDs are the blobs of each image (two layers and the config), printed without a status in plain output. `crane ls` lists the tags in the registry: `1.0` and `latest` for `ops/api`, `1.0` for `ops/front`.

`-q` hides the blob lines, and service names push only those services:

```console runnable
$ docker compose push -q; echo "exit status $?"
 tool Skipped 
 cache Skipped 
 localhost:5000/ops/front:1.0 Pushing 
 localhost:5000/ops/api:1.0 Pushing 
 localhost:5000/ops/api:latest Pushing 
 localhost:5000/ops/front:1.0 Pushed 
 localhost:5000/ops/api:1.0 Pushed 
 localhost:5000/ops/api:latest Pushed 
exit status 0
$ docker compose push front; echo "exit status $?"
 localhost:5000/ops/front:1.0 Pushing 
 23fe59b6a013  
 af820adcc158  
 44136fa355b3  
 localhost:5000/ops/front:1.0 Pushed 
exit status 0
```

`--include-deps front` also pushes the images of the services `front` depends on, here both names of `api`:

```console runnable
$ docker compose push --include-deps front; echo "exit status $?"
 localhost:5000/ops/front:1.0 Pushing 
 localhost:5000/ops/api:1.0 Pushing 
 localhost:5000/ops/api:latest Pushing 
 af820adcc158  
 44136fa355b3  
 23fe59b6a013  
 localhost:5000/ops/front:1.0 Pushed 
 44136fa355b3  
 9db9fb90cfdf  
 af820adcc158  
 localhost:5000/ops/api:latest Pushed 
 44136fa355b3  
 9db9fb90cfdf  
 af820adcc158  
 localhost:5000/ops/api:1.0 Pushed 
exit status 0
```

When one registry is down, one failed push stops the whole command. Here `front` is renamed to `localhost:5999/ops/front:1.0`, a port nothing listens on:

```console runnable
$ docker tag localhost:5000/ops/api:1.0 localhost:5999/ops/api:1.0; sed -i "s|image: localhost:5000/ops/front:1.0|image: localhost:5999/ops/front:1.0|" compose.yaml; docker compose build front >/dev/null 2>&1; docker compose push; echo "exit status $?"
 cache Skipped 
 tool Skipped 
 localhost:5999/ops/front:1.0 Pushing 
 localhost:5000/ops/api:1.0 Pushing 
 localhost:5000/ops/api:latest Pushing 
 44136fa355b3  
 a6d3129dc335  
 localhost:5999/ops/front:1.0 failed to do request: Head "https://localhost:5999/v2/ops/front/blobs/sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a": dial tcp [::1]:5999: connect: connection refused 
 localhost:5000/ops/api:1.0 failed to do request: Head "https://localhost:5999/v2/ops/front/blobs/sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a": dial tcp [::1]:5999: connect: connection refused 
 localhost:5000/ops/api:latest failed to do request: Head "https://localhost:5999/v2/ops/front/blobs/sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a": dial tcp [::1]:5999: connect: connection refused 
failed to do request: Head "https://localhost:5999/v2/ops/front/blobs/sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a": dial tcp [::1]:5999: connect: connection refused
exit status 1
$ docker compose push --ignore-push-failures; echo "exit status $?"
 cache Skipped 
 tool Skipped 
 localhost:5999/ops/front:1.0 Pushing 
 localhost:5000/ops/api:1.0 Pushing 
 localhost:5000/ops/api:latest Pushing 
 af820adcc158  
 44136fa355b3  
 localhost:5999/ops/front:1.0 failed to do request: Head "https://localhost:5999/v2/ops/front/blobs/sha256:bf373f9d096d889abe1216d18c0766aae7d146efc547f3065b3ac068d9746e5f": dial tcp [::1]:5999: connect: connection refused 
 9db9fb90cfdf  
 af820adcc158  
 44136fa355b3  
 localhost:5000/ops/api:1.0 Pushed 
 af820adcc158  
 44136fa355b3  
 9db9fb90cfdf  
 localhost:5000/ops/api:latest Pushed 
exit status 0
```

- **Without the flag**, the pushes to `localhost:5000` are cancelled as soon as the push to `localhost:5999` fails. Their lines show that other push's error, and the command exits 1.
- **With `--ignore-push-failures`**, the failure becomes a warning line, the two `api` pushes finish, and the command exits 0. Check the output, not the exit status, when you use it.
- **`https://localhost:5999`**. The daemon tries HTTPS first, even for `localhost`, and the error is that attempt's.

`--dry-run` does not push, but it asks the registry about each name first, and fails for names the registry has never seen. Against a fresh registry, with the images built and all three names on `localhost:5000`:

```console runnable
$ docker compose push --dry-run; echo "exit status $?"; crane ls localhost:5000/ops/api
 tool Skipped 
 cache Skipped 
 localhost:5000/ops/api:1.0 Pushing 
 localhost:5000/ops/front:1.0 Pushing 
 localhost:5000/ops/api:latest Pushing 
 localhost:5000/ops/api:1.0 Error response from daemon: manifest unknown: manifest unknown 
 localhost:5000/ops/api:latest Error response from daemon: manifest unknown: manifest unknown 
 localhost:5000/ops/front:1.0 error during connect: Get "http://%2Fvar%2Frun%2Fdocker.sock/v1.55/distribution/localhost:5000/ops/front:1.0/json": Error response from daemon: manifest unknown: manifest unknown 
Error response from daemon: manifest unknown: manifest unknown
exit status 1
Error: reading tags for localhost:5000/ops/api: GET http://localhost:5000/v2/ops/api/tags/list?n=1000: NAME_UNKNOWN: repository name not known to registry; map[name:ops/api]
```

The request in the error is `GET /distribution/<name>/json`, the Engine API call that asks the daemon to look a name up in its registry. The dry run makes it for each name, and the registry answers `manifest unknown`. `crane ls` confirms the registry is still empty. After a real push, the same dry run passes, and prints a made-up progress line:

```console runnable
$ docker compose push -q >/dev/null 2>&1; docker compose push --dry-run; echo "exit status $?"
 cache Skipped 
 tool Skipped 
 localhost:5000/ops/front:1.0 Pushing 
 localhost:5000/ops/api:latest Pushing 
 localhost:5000/ops/api:1.0 Pushing 
 localhost:5000/ops/api:1.0 100/100 Mb 
 localhost:5000/ops/api:1.0 Pushed 
 localhost:5000/ops/api:latest 100/100 Mb 
 localhost:5000/ops/api:latest Pushed 
 localhost:5000/ops/front:1.0 100/100 Mb 
 localhost:5000/ops/front:1.0 Pushed 
exit status 0
```

So a dry run of a first push always fails, and a passing dry run only proves the names already exist in the registry. It does not check that you may write to them.

### images

`images` lists the image each container uses, one row per container:

```console runnable
$ docker compose images
CONTAINER           REPOSITORY          TAG                 PLATFORM            IMAGE ID            SIZE                CREATED
ops-app-1           ops-app             dev                 linux/arm64         9d0e28512f86        6.14MB              2 years ago
ops-web-1           busybox             1.37                linux/arm64/v8      bdf57e528e45        6.14MB              2 years ago
ops-worker-1        alpine              3.22                linux/arm64/v8      5291449c3df7        13.3MB              12 days ago
```

- **CONTAINER**: the container, not the service. From the source, `images` lists the project's containers, stopped ones included, and inspects each one's image. A service with three replicas has three rows, and a service with no container has none, even if its image exists.
- **REPOSITORY** and **TAG**: the image name.
- **PLATFORM**: operating system and architecture. `ops-app` was built here and says `linux/arm64`; the pulled images carry the variant, `v8`.
- **IMAGE ID**: the first 12 hex digits of the image ID.
- **SIZE**: the image's size.
- **CREATED**: the creation time recorded in the image. `ops-app:dev` was built a minute earlier but says `2 years ago`, the same time as `busybox:1.37`: its Dockerfile adds no layer, only a `CMD`, and the image kept its base's creation time.

`-q` prints the full IDs (in a different order), `--format json` prints every field, and a service name narrows the list:

```console runnable
$ docker compose images -q
bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e
9d0e28512f86f633fc519209a5b7b79cfc921ba441be557364637b0904fb5742
5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
$ docker compose images --format json | jq .
[
  {
    "ID": "sha256:9d0e28512f86f633fc519209a5b7b79cfc921ba441be557364637b0904fb5742",
    "ContainerName": "ops-app-1",
    "Repository": "ops-app",
    "Tag": "dev",
    "Platform": "linux/arm64",
    "Size": 6141269,
    "Created": "2024-09-26T21:31:42Z",
    "LastTagTime": "2026-09-30T02:36:48.79670525Z"
  },
…
]
$ docker compose images web
CONTAINER           REPOSITORY          TAG                 PLATFORM            IMAGE ID            SIZE                CREATED
ops-web-1           busybox             1.37                linux/arm64/v8      bdf57e528e45        6.14MB              2 years ago
```

In JSON, `Size` is in bytes, `Created` is the image's creation time, and `LastTagTime` is when the name was last given to the image on this host.

```quiz
id: pull-push-skip
question: "A service has `build: .` and `image: registry.example.com/shop/api:2`. Which two commands skip it, and with which flag or condition?"
options:
  - text: "`pull` skips it with `--ignore-buildable`; `push` never skips it, because it has both `build` and `image`"
    correct: true
  - "`pull` always skips it; `push` skips it unless `--include-deps` is set"
  - "Both skip it, because images that can be built are never pulled or pushed"
  - "`pull` skips it only with `--policy missing`; `push` skips it because it has a `build` section"
explain: "`pull` tries every image unless `--ignore-buildable` is set. `push` pushes only services that have both `build` and `image`, under the `image` name and each of `build.tags`."
```

## Containers without up

### create and start

`up` does four things: build or pull images, create the network and volumes, create the containers, start them. `create` stops after the containers:

```console runnable
$ docker compose build -q app; docker compose create; echo "exit status $?"
 Image ops-app:dev Building 
 Image ops-app:dev Built 
 Network ops_default Creating 
 Network ops_default Creating 
 Volume ops_pages Creating 
 Volume ops_pages Creating 
 Volume ops_pages Created 
 Volume ops_pages Created 
 Network ops_default Created 
 Network ops_default Created 
 Container ops-web-1 Creating 
 Container ops-app-1 Creating 
 Container ops-app-1 Created 
 Container ops-web-1 Created 
 Container ops-worker-1 Creating 
 Container ops-worker-1 Created 
exit status 0
$ docker compose ps -a --format 'table {{.Name}}\t{{.State}}\t{{.Status}}'
NAME           STATE     STATUS
ops-app-1      created   Created
ops-web-1      created   Created
ops-worker-1   created   Created
```

- **`Network ops_default`** and **`Volume ops_pages`** are created first. Each `Creating` and `Created` line appears twice in the plain output.
- **`ops-worker-1` is created after `ops-web-1`**, because `worker` depends on `web`. `app` has no dependency and is created alongside `web`.
- **`ps` needs `-a`**. Without it, `ps` shows running containers only, and none is running.
- **`created`** is the state of a container that exists but has never started. It has no process and uses no memory, but its name, network endpoint and volumes are set.

`create` takes most of `up`'s flags: `--build`, `--no-build`, `--pull`, `--quiet-pull`, `--force-recreate`, `--no-recreate`, `--remove-orphans`, `--scale` and `-y`. It does not have `-d`, `--wait` or anything about logs, because nothing runs.

`start` starts containers that exist, and creates nothing:

```console runnable
$ docker compose start; echo "exit status $?"
 Container ops-web-1 Starting 
 Container ops-app-1 Starting 
 Container ops-web-1 Started 
 Container ops-worker-1 Starting 
 Container ops-app-1 Started 
 Container ops-worker-1 Started 
exit status 0
$ docker compose ps -a --format 'table {{.Name}}\t{{.State}}\t{{.Status}}'
NAME           STATE     STATUS
ops-app-1      exited    Exited (0) Less than a second ago
ops-web-1      running   Up Less than a second
ops-worker-1   running   Up Less than a second
```

`worker` starts after `web`, in dependency order. `app` printed `built` and exited with 0. `start` also has `--wait` and `--wait-timeout`, which wait until the services are running or healthy, as `up --wait` does.

Why split `up` in two? `create` checks that everything can be created (names, networks, volumes, images) without running any code. A later `start` is then fast, and it can be run by something else, such as a service manager at boot.

### pause and unpause

`pause` freezes every process of the service's containers with the cgroup freezer. The processes stay in memory but get no CPU time:

```console runnable
$ docker compose pause web; echo "exit status $?"
 Container ops-web-1 Paused 
exit status 0
$ docker compose ps --format 'table {{.Name}}\t{{.State}}\t{{.Status}}'
NAME           STATE     STATUS
ops-web-1      paused    Up 26 seconds (Paused)
ops-worker-1   running   Up 26 seconds
$ curl -s -m 2 localhost:$(docker compose port web 8080 | cut -d: -f2); echo "curl exit $?"
curl exit 28
```

- **`paused`** is its own state. `Status` still says `Up`, followed by `(Paused)`.
- **`curl exit 28`** is curl's timeout. The port is still published and the kernel still accepts the connection, but `httpd` never runs to answer, so curl gives up after the 2 seconds of `-m 2`. A paused service looks like a hung one, not like a stopped one.

Pausing twice is an error, and so is `unpause` with no service when one running container is not paused:

```console runnable
$ docker compose pause web; echo "exit status $?"
Error response from daemon: container 776e9f5aa15b19321c156c6cf1cca92ac66d028d13facead91dd164404ef9c94 is already paused
exit status 1
$ docker compose unpause; echo "exit status $?"
Error response from daemon: Container c6429112097b6bd82a3f647866f18b84460348f850ef0049911df68818ef025b is not paused
exit status 1
```

The ID `c6429112…` is `ops-worker-1`, which was never paused. The events from that moment (shown in the events section below) have an `unpause` for `ops-web-1`: `web` was unpaused even though the command failed and exited 1. With no service, `pause` and `unpause` act on every running container, and they work when all of them are in the right state:

```console runnable
$ docker compose pause; echo "exit status $?"
 Container ops-worker-1 Paused 
 Container ops-web-1 Paused 
exit status 0
$ docker compose unpause; echo "exit status $?"
 Container ops-worker-1 Unpaused 
 Container ops-web-1 Unpaused 
exit status 0
```

So in scripts, name the services: `docker compose unpause web`.

### kill

`kill` sends a signal to the main process of each container, which is PID 1 inside it. The default is `SIGKILL`; `-s` picks another:

```console runnable
$ docker compose kill -s HUP worker; echo "exit status $?"
 Container ops-worker-1 Killing 
 Container ops-worker-1 Killed 
exit status 0
$ docker compose logs worker
worker-1  | worker got HUP
$ docker compose kill -s SIGUSR1 worker; echo "exit status $?"
 Container ops-worker-1 Killing 
 Container ops-worker-1 Killed 
exit status 0
$ docker compose ps -a worker --format '{{.Name}} {{.State}} {{.Status}}'
ops-worker-1 running Up 32 seconds
```

- **`-s HUP`** reached the shell's trap, which printed `worker got HUP`. The container kept running. `Killed` in Compose's output only means the signal was delivered.
- **`-s SIGUSR1`** did nothing. The shell is PID 1 in its container, and the kernel does not apply the default action (terminate) of a signal to PID 1 when that process has no handler for it. The name works with or without `SIG`, as `-s HUP` and `-s SIGUSR1` show.

Without `-s`, `SIGKILL` cannot be caught or ignored, even by PID 1:

```console runnable
$ docker compose up -d worker; docker compose kill worker; echo "exit status $?"
 Container ops-web-1 Running 
 Container ops-worker-1 Running 
 Container ops-worker-1 Killing 
 Container ops-worker-1 Killed 
exit status 0
$ docker compose ps -a worker --format '{{.Name}} {{.State}} {{.Status}}'
ops-worker-1 exited Exited (137) Less than a second ago
```

137 is 128 + 9, the number of `SIGKILL`. Unlike `stop`, `kill` sends no `SIGTERM` first and waits for nothing, so the `TERM` trap never ran.

The errors:

```console runnable
$ docker compose kill -s BOGUS web; echo "exit status $?"
 Container ops-web-1 Killing 
 Container ops-web-1 Error Error while Killing
Error response from daemon: cannot kill container: 776e9f5aa15b19321c156c6cf1cca92ac66d028d13facead91dd164404ef9c94: invalid signal: BOGUS
exit status 1
$ docker compose kill app; echo "exit status $?"
No container to kill
exit status 0
```

The signal name is checked by the daemon, not by Compose. `app` has already exited, and killing a service with no running container is not an error. `kill` also has `--remove-orphans`, which removes containers of services no longer in the file.

### rm

`rm` removes stopped containers. It asks first:

```console runnable
$ docker compose stop worker; docker volume ls -q | sort
 Container ops-worker-1 Stopping 
 Container ops-worker-1 Stopped 
85581848ecfb08cf3f41b6400693041cf767c702aea6ba98981b465ada09c6b6
ops_pages
$ docker compose rm worker < /dev/null; echo "exit status $?"
Going to remove ops-worker-1exit status 0
$ echo y | docker compose rm worker; echo "exit status $?"
Going to remove ops-worker-1 Container ops-worker-1 Removing 
 Container ops-worker-1 Removed 
exit status 0
```

- **The two volumes** are `ops_pages` and the anonymous volume behind `web`'s `/cache`, named by a 64-hex ID.
- **`Going to remove ops-worker-1`** is the question. With no terminal, no `[y/N]` and no line break are printed. The answer defaults to no, so with nothing on standard input, `rm` removes nothing and still exits 0. The reference's example shows an `Are you sure? [yN]` line that this version does not print.
- **`echo y |`** answers yes.

`-f` skips the question, `-s` stops running containers first, and `-v` also removes their anonymous volumes:

```console runnable
$ docker compose rm -f web; echo "exit status $?"
No stopped containers
exit status 0
$ docker compose rm -s -f -v web; echo "exit status $?"
 Container ops-web-1 Stopping 
 Container ops-web-1 Stopped 
Going to remove ops-web-1
 Container ops-web-1 Removing 
 Container ops-web-1 Removed 
exit status 0
$ docker volume ls -q | sort
ops_pages
```

- **`rm -f web`** did nothing: `web` was running, and `rm` removes only stopped containers.
- **`-s -f -v`**: stop, remove without asking, and remove the anonymous `/cache` volume. With `-f`, the `Going to remove` line is printed as information.
- **`ops_pages` stays.** `-v` removes anonymous volumes only. Named volumes are removed by `down -v`.

The reference also says (from the reference):

> Running the command with no options also removes one-off containers created by `docker compose run`

That is not what happens. From the source, `rm` lists containers with `oneOffExclude`. A one-off container that has exited is left alone:

```console runnable
$ docker compose run --no-deps worker echo one-off done
…
 Container ops-worker-run-58c3a4856ee8 Creating 
 Container ops-worker-run-58c3a4856ee8 Created 
one-off done
$ docker compose ps -a --format "{{.Name}} {{.State}}"
ops-worker-run-58c3a4856ee8 exited
$ docker compose rm -f; echo "exit status $?"
No stopped containers
exit status 0
$ docker compose ps -a --format "{{.Name}} {{.State}}"
ops-worker-run-58c3a4856ee8 exited
```

One-off containers get their own section below.

### wait

`wait` blocks until the containers of the named services stop, and exits with a container's exit status. The lab's `wait.yaml` is a second project, `waitdemo`, with a job that exits 3 after 2 seconds and a side service that never ends:

```yaml
name: waitdemo
services:
  job:
    image: busybox:1.37
    command: sh -c 'sleep 2; echo job done; exit 3'
  side:
    image: busybox:1.37
    command: sleep infinity
```

```console runnable
$ docker compose -f wait.yaml up -d; docker compose -f wait.yaml wait job; echo "exit status $?"
 Network waitdemo_default Creating 
…
 Container waitdemo-job-1 Started 
container "cc037c23eb3ac6794359588e242b4f95a0d37e3b455c90249f4cad82790d0c17" exited with status code 3
exit status 3
```

- **`container "<id>" exited with status code 3`** is printed for each container as it stops, with the full container ID.
- **`exit status 3`**: `wait` passes the exit status on. This is how a script runs a migration or a test job with `up -d` and then learns whether it passed.

Three things differ from what the help text suggests:

```console runnable
$ docker compose -f wait.yaml wait job; echo "exit status $?"
no containers for project "waitdemo"
exit status 1
$ docker compose -f wait.yaml up -d; S=$EPOCHREALTIME; docker compose -f wait.yaml wait --down-project; echo "exit status $?"; echo "took $(echo "$EPOCHREALTIME - $S" | bc | cut -c1-4)s"
 Container waitdemo-side-1 Running 
 Container waitdemo-job-1 Starting 
 Container waitdemo-job-1 Started 
docker: 'docker compose wait' requires at least 1 argument

Usage:  docker compose wait SERVICE [SERVICE...] [OPTIONS]

See 'docker compose wait --help' for more information
exit status 1
took .014s
```

- **Waiting for a container that has already stopped** fails. `wait` only looks at running containers; `job` had exited, `side` was not asked for, so from `wait`'s point of view the project has no containers.
- **At least one service is required.** The help says "Block until containers of all (or specified) services stop", but there is no "all": without a service name, `wait` exits 1 at once.

The third is `--down-project`, which the help describes as "Drops project when the first container stops". A third project, `wait2`, has two jobs, one exiting 3 after 2 seconds and one exiting 5 after 6 seconds, plus a `side` service that runs `sleep infinity`:

```console runnable
$ cat wait2.yaml
name: wait2
services:
  job:
    image: busybox:1.37
    command: sh -c 'sleep 2; exit 3'
  slow:
    image: busybox:1.37
    command: sh -c 'sleep 6; exit 5'
  side:
    image: busybox:1.37
    command: sleep infinity
$ docker compose -f wait2.yaml up -d 2>/dev/null; S=$EPOCHREALTIME; docker compose -f wait2.yaml wait job slow; echo "exit status $?"; echo "took $(echo "$EPOCHREALTIME - $S" | bc | cut -c1-4)s"
container "70e3e487a7aa8231d269912f74a24d71bcd62cba8f01719eaf69bad9acb9e50f" exited with status code 3
container "b5999d807cb9c9ccf9819d51df0a48988faf26a97e6557e22b404273992ca784" exited with status code 5
exit status 5
took 6.10s
$ docker compose -f wait2.yaml up -d 2>/dev/null; S=$EPOCHREALTIME; docker compose -f wait2.yaml wait --down-project job slow 2>&1 | grep -v "Stopp\|Remov"; echo "exit status ${PIPESTATUS[0]}"; echo "took $(echo "$EPOCHREALTIME - $S" | bc | cut -c1-4)s"
container "70e3e487a7aa8231d269912f74a24d71bcd62cba8f01719eaf69bad9acb9e50f" exited with status code 3
container "b5999d807cb9c9ccf9819d51df0a48988faf26a97e6557e22b404273992ca784" exited with status code 5
exit status 5
took 16.4s
$ docker compose -f wait2.yaml ps -a -q | wc -l
0
```

- **`wait job slow`** returned after 6 seconds, when the slower one stopped, with its status, 5. It waits for every container it was given, and exits with the status of the last one to stop.
- **`--down-project`** also waited for both, then ran `down` on the whole project, including `side`, which it stopped. The `grep -v` hides the `Stopping` and `Removing` lines. The 16.4 seconds are the 6 seconds of `slow` plus the 10 seconds `side` got to stop after `SIGTERM`, which `sleep` ignores as PID 1. From the source, the `down` also removes orphans:

  ```go
  return statusCode, s.Down(ctx, projectName, api.DownOptions{
      RemoveOrphans: true,
  })
  ```

- **Nothing is left**: `ps -a -q` counts 0 containers.

The first-container-stops behaviour the help describes belongs to `up --abort-on-container-exit`. `wait --down-project` is for "wait for these jobs, then tear everything down".

```quiz
id: wait-exit-status
question: "`docker compose up -d` starts `migrate` (exits 0 after 5 s) and `seed` (exits 2 after 1 s). The script then runs `docker compose wait migrate seed`. What happens?"
options:
  - text: "It returns after about 5 seconds with exit status 0, the status of `migrate`, the last container to stop"
    correct: true
  - "It returns after about 1 second with exit status 2, because the first container to stop ends the wait"
  - "It returns at once with exit status 1, because `wait` needs `--down-project` to wait for more than one service"
  - "It returns after 5 seconds with exit status 2, the highest status of the two"
explain: "`wait` waits for every container it was given and exits with the status of the last one to stop, so a failure that happens first is hidden. Wait for each job on its own when every status matters."
```

### Asking `ps` for one state

Every state this chapter produced can be selected rather than picked out by eye. `--status` takes a
container state and may be repeated. A project with `web` running and `side` long since exited:

```console runnable
$ docker compose ps -a --format '{{.Name}} {{.State}}'
cmdf-side-1 exited
cmdf-web-1 running
$ docker compose ps -a --status running --format '{{.Name}} {{.State}}'
cmdf-web-1 running
$ docker compose ps -a --status exited --format '{{.Name}} {{.State}}'
cmdf-side-1 exited
$ docker compose ps -a --status running --status exited --format '{{.Name}} {{.State}}'
cmdf-side-1 exited
cmdf-web-1 running
```

Repeating it is an OR, not an AND. The help names every value it takes:

```console runnable
$ docker compose ps --help | grep -A3 'status stringArray'
      --status stringArray   Filter services by status. Values: [paused |
                             restarting | removing | running | dead |
                             created | exited]
```

A value outside that list is not an error. It matches nothing, and the command still succeeds:

```console runnable
$ docker compose ps -a --status nosuchstate --format '{{.Name}} {{.State}}'; echo "exit=$?"
exit=0
$ docker compose ps -a --status nosuchstate; echo "exit=$?"
NAME      IMAGE     COMMAND   SERVICE   CREATED   STATUS    PORTS
exit=0
```

Exit 0 with nothing listed, and with the default format only the header row. Worth remembering in a
script: `--status` cannot tell you that you typed the state wrong, so a condition built on an empty
result reads a typo as "nothing is in that state". Note also that `--status` needs `-a` to see a
stopped container at all - the `-a` rule from this chapter applies first, and the filter runs on
what is left.

## Looking at a running project

### port

`port` prints the host address that a container port is published on. `web` publishes `"8080"` on a port the daemon picks, which changes every time the container is created, so scripts ask for it:

```console runnable
$ docker compose ps web --format "{{.Ports}}"
0.0.0.0:5353->5353/udp, [::]:5353->5353/udp, 0.0.0.0:32768->8080/tcp, [::]:32768->8080/tcp
$ docker compose port web 8080
0.0.0.0:32768
$ docker compose port --protocol udp web 5353
0.0.0.0:5353
```

- **`ps`** shows every mapping, for IPv4 (`0.0.0.0`) and IPv6 (`[::]`).
- **`port web 8080`** prints one address, the IPv4 one, as `address:port`. The daemon picked 32768, the first port of its ephemeral range.
- **`--protocol udp`** is needed for UDP ports. The default is `tcp`.
- **`--index`** (not shown) picks a replica when the service has several; the default is the first.

The errors print what is published instead:

```console runnable
$ docker compose port web 5353; echo "exit status $?"
no port 5353/tcp for container ops-web-1: 5353/udp, 5353/udp, 8080/tcp, 8080/tcp
exit status 1
$ docker compose port web 9999; echo "exit status $?"
no port 9999/tcp for container ops-web-1: 5353/udp, 5353/udp, 8080/tcp, 8080/tcp
exit status 1
$ docker compose port worker 80; echo "exit status $?"
no port 80/tcp for container ops-worker-1: 
exit status 1
```

Each port appears twice in the list, once per IP family. `5353/tcp` does not exist: the file publishes 5353 for UDP only. `worker` publishes nothing, so its list is empty.

To use the port in a command, cut the address off:

```console runnable
$ curl -s localhost:$(docker compose port web 8080 | cut -d: -f2)
<h1>hello</h1>
```

(The page was copied in with `cp`, below.)

### volumes

`volumes` lists the volumes the project's containers use:

```console runnable
$ docker compose volumes
DRIVER    VOLUME NAME
local     ops_pages
$ docker compose volumes -q
ops_pages
$ docker compose volumes --format '{{.Name}} {{.Driver}}'
ops_pages local
$ docker compose volumes web worker
DRIVER    VOLUME NAME
local     ops_pages
```

- **Only `ops_pages`.** The anonymous volume behind `/cache` exists, but `volumes` does not list it. Use `docker volume ls` or `docker inspect ops-web-1 --format '{{json .Mounts}}'` to see it.
- **`-q`** prints names only, and **`--format`** takes a Go template, as `docker volume ls` does.
- **Service names** are accepted, but here `volumes web worker` still printed `ops_pages`, and `worker` has no volume at all.

### stats

`stats` is `docker stats` for the project's containers:

```console runnable
$ docker compose stats --no-stream
CONTAINER ID   NAME           CPU %     MEM USAGE / LIMIT   MEM %     NET I/O         BLOCK I/O   PIDS
c6429112097b   ops-worker-1   0.16%     672KiB / 1.926GiB   0.03%     1.07kB / 126B   0B / 0B     2
776e9f5aa15b   ops-web-1      0.00%     620KiB / 1.926GiB   0.03%     752B / 84B      0B / 0B     1
```

- **`--no-stream`** prints one sample and exits. Without it, `stats` redraws the table until Ctrl-C.
- **CPU %**: the share of one CPU used since the previous sample.
- **MEM USAGE / LIMIT**: memory used, and the limit. No service sets `mem_limit`, so the limit is the memory of the whole machine, here 1.926 GiB.
- **MEM %**: usage divided by limit.
- **NET I/O**: bytes received / sent on the container's network interfaces.
- **BLOCK I/O**: bytes read / written on block devices. Both are 0 here: nothing reads or writes a disk.
- **PIDS**: processes and threads. `worker` has 2, the shell and its current `sleep 1`.

`--format` takes a template, `-a` adds stopped containers, and `--format json` prints every field:

```console runnable
$ docker compose stats --no-stream --format 'table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.PIDs}}'
NAME           CPU %     MEM USAGE / LIMIT   PIDS
ops-worker-1   0.12%     672KiB / 1.926GiB   2
ops-web-1      0.00%     620KiB / 1.926GiB   1
$ docker compose stats --no-stream -a --format "{{.Name}} {{.MemUsage}}"
ops-worker-1 668KiB / 1.926GiB
ops-web-1 620KiB / 1.926GiB
ops-app-1 0B / 0B
$ docker compose stats --no-stream --format json web | jq .
{
  "BlockIO": "0B / 0B",
  "CPUPerc": "0.00%",
  "Container": "776e9f5aa15b19321c156c6cf1cca92ac66d028d13facead91dd164404ef9c94",
  "ID": "776e9f5aa15b",
  "MemPerc": "0.03%",
  "MemUsage": "620KiB / 1.926GiB",
  "Name": "ops-web-1",
  "NetIO": "1.33kB / 126B",
  "PIDs": "1"
}
```

`ops-app-1` has exited, so it has `0B / 0B`. Every value in the JSON is a string, already formatted for people. `--no-trunc` prints full container IDs.

### top

`top` runs `ps` inside each container and prints one table for the project:

```console runnable
$ docker compose top
SERVICE  #   UID   PID    PPID   C   STIME  TTY  TIME      CMD
web      1   root  11739  11714  0   02:50  ?    00:00:00  httpd -f -p 8080 -h /www
worker   1   root  11834  11812  0   02:50  ?    00:00:00  sh -c trap "echo worker got HUP" HUP; trap "echo worker got TERM; exit 0" TERM; while true; do sleep 1; done
worker   1   root  11865  11834  0   02:50  ?    00:00:00  sleep 1
```

- **SERVICE** and **#**: the service and the replica number. Each process is one row.
- **UID**: the user, as a name.
- **PID** and **PPID**: process IDs as the host sees them, not as the container does. Inside `web`, `httpd` is PID 1. The PPID of each main process is its `containerd-shim`.
- **C**, **STIME**, **TTY**, **TIME**, **CMD**: CPU use, start time, terminal, CPU time and command line, as in `ps -ef`.

The reference's example prints a container name and then a table without the SERVICE and # columns. This version prints one table with them.

A paused container's processes are still listed. A stopped project prints nothing and exits 0:

```console runnable
$ docker compose pause web; docker compose top web; docker compose unpause web
 Container ops-web-1 Paused 
SERVICE  #   UID   PID    PPID   C   STIME  TTY  TIME      CMD
web      1   root  14174  14149  0   02:52  ?    00:00:00  httpd -f -p 8080 -h /www
 Container ops-web-1 Unpaused 
$ docker compose stop; docker compose top; echo "exit status $?"
 Container ops-worker-1 Stopping 
 Container ops-worker-1 Stopped 
 Container ops-web-1 Stopping 
 Container ops-web-1 Stopped 
exit status 0
```

### events

`events` streams the daemon's container events for the project's containers. It was started in the background before the `pause` and `kill` commands above:

```console runnable
$ docker compose events > /home/learner/lab/m08/ev.txt 2>&1 &
$ docker compose events --json > /home/learner/lab/m08/ev.json 2>&1 &
```

What the first one wrote:

```console runnable
$ cat /home/learner/lab/m08/ev.txt
2026-09-30 02:37:15.828597 container pause 776e9f5aa15b19321c156c6cf1cca92ac66d028d13facead91dd164404ef9c94 (image=busybox:1.37, name=ops-web-1)

2026-09-30 02:37:17.991573 container unpause 776e9f5aa15b19321c156c6cf1cca92ac66d028d13facead91dd164404ef9c94 (name=ops-web-1, image=busybox:1.37)

2026-09-30 02:37:18.048445 container kill c6429112097b6bd82a3f647866f18b84460348f850ef0049911df68818ef025b (image=alpine:3.22, name=ops-worker-1, signal=1)

2026-09-30 02:37:20.142566 container kill c6429112097b6bd82a3f647866f18b84460348f850ef0049911df68818ef025b (image=alpine:3.22, name=ops-worker-1, signal=10)

2026-09-30 02:37:21.280258 container kill c6429112097b6bd82a3f647866f18b84460348f850ef0049911df68818ef025b (name=ops-worker-1, image=alpine:3.22, signal=9)

2026-09-30 02:37:21.341978 container die c6429112097b6bd82a3f647866f18b84460348f850ef0049911df68818ef025b (name=ops-worker-1, execDuration=32, exitCode=137, image=alpine:3.22)

```

Each event is a line followed by an empty line:

- **Date and time** to the microsecond, in the machine's time zone (UTC in the lab).
- **`container`**, the type. From the source, Compose drops every other type (network, volume, image) and the events of one-off containers from `run`:

  ```go
  // TODO: support other event types
  if event.Type != "container" {
      continue
  }

  if event.Actor.Attributes[api.OneoffLabel] == "True" {
      // ignore
      continue
  }
  ```
- **The action**: `pause`, `unpause`, `kill`, `die`. The `unpause` at 02:37:17 is the one from the failed `docker compose unpause` above.
- **The full container ID.**
- **Attributes in parentheses**, in a different order each time: `image`, `name`, and per action more. The container's `com.docker.compose.*` labels are removed from them. `kill` has `signal` as a number: 1 is `HUP`, 10 is `SIGUSR1` on this machine, 9 is `SIGKILL`. `die` has `exitCode` and `execDuration`, the seconds the container ran.

`--json` prints one object per line, with the service name added:

```console runnable
$ head -3 /home/learner/lab/m08/ev.json
{"action":"pause","attributes":{"image":"busybox:1.37","name":"ops-web-1"},"id":"776e9f5aa15b19321c156c6cf1cca92ac66d028d13facead91dd164404ef9c94","service":"web","time":"2026-09-30T02:37:15.828597304Z","type":"container"}
{"action":"unpause","attributes":{"image":"busybox:1.37","name":"ops-web-1"},"id":"776e9f5aa15b19321c156c6cf1cca92ac66d028d13facead91dd164404ef9c94","service":"web","time":"2026-09-30T02:37:17.991573555Z","type":"container"}
{"action":"kill","attributes":{"image":"alpine:3.22","name":"ops-worker-1","signal":"1"},"id":"c6429112097b6bd82a3f647866f18b84460348f850ef0049911df68818ef025b","service":"worker","time":"2026-09-30T02:37:18.048445722Z","type":"container"}
$ jq -c "{action, service}" /home/learner/lab/m08/ev.json
{"action":"pause","service":"web"}
{"action":"unpause","service":"web"}
{"action":"kill","service":"worker"}
{"action":"kill","service":"worker"}
{"action":"kill","service":"worker"}
{"action":"die","service":"worker"}
```

The fields are `action`, `attributes`, `id`, `service`, `time` (with nanoseconds) and `type`. The reference's example shows `"time": "2015-11-20T18:01:03.615550"`, without the time zone; the real value ends in `Z`.

`--since` replays past events, and `--until` ends the stream instead of following it:

```console runnable
$ docker compose events --since 30s --until 0s | awk '{print $2, $3, $4}'
02:37:15.828597 container pause
  
02:37:17.991573 container unpause
  
02:37:18.048445 container kill
  
02:37:20.142566 container kill
  
02:37:21.280258 container kill
  
02:37:21.341978 container die
  
EOF
```

- **`--since 30s`** means 30 seconds ago. Timestamps and dates are accepted too, as in `docker events`.
- **`--until 0s`** means now: replay, then stop.
- **`EOF`** is an error message, and it is on standard error, not in the event stream. The `awk` did not see it. With `--until`, `events` always ends that way:

```console runnable
$ docker compose up -d web; docker compose restart web >/dev/null 2>&1; docker compose events --since 1m --until 0s > ev.out 2> ev.err; echo "exit status $?"; wc -l < ev.out; cat ev.err
…
exit status 1
6
EOF
```

  A script that uses `--until` must ignore the exit status 1 and the `EOF`.

```quiz
id: port-udp
question: "`docker compose port web 5353` prints `no port 5353/tcp for container shop-web-1: 5353/udp, 5353/udp` and exits 1. What do you run instead?"
options:
  - text: "`docker compose port --protocol udp web 5353`"
    correct: true
  - "`docker compose port web 5353/udp`"
  - "`docker compose port --index 2 web 5353`"
  - "`docker compose ps --ports web`"
explain: "`port` looks for TCP unless `--protocol udp` is given. The list after the colon shows what is published, twice because of IPv4 and IPv6."
```

## Files and snapshots

### cp

`cp` copies between a service container and the host, like `docker cp`, with `SERVICE:PATH` in place of `CONTAINER:PATH`:

```console runnable
$ docker compose cp web:/etc/hostname ./hostname.txt; echo "exit status $?"; cat hostname.txt
 ops-web-1 Copying ops-web-1:/etc/hostname to ./hostname.txt
 ops-web-1 Copied ops-web-1:/etc/hostname to ./hostname.txt
exit status 0
7012a9b71efa
$ echo "<h1>hello</h1>" > index.html; docker compose cp index.html web:/www/index.html; echo "exit status $?"
 ops-web-1 Copying index.html to ops-web-1:/www/index.html
 ops-web-1 Copied index.html to ops-web-1:/www/index.html
exit status 0
$ docker compose exec web cat /www/index.html
<h1>hello</h1>
```

- **`Copying` and `Copied`** name the container that was picked.
- **The hostname** is the short container ID, which is the default hostname.
- **`/www` is the `pages` volume.** Copying into a path inside a volume writes into the volume, and `httpd` serves the file at once, as the `curl` in the `port` section showed.

A directory is copied with its content, and the errors are:

```console runnable
$ docker compose cp web:/www ./www-copy; ls -la www-copy
 ops-web-1 Copying ops-web-1:/www to ./www-copy
 ops-web-1 Copied ops-web-1:/www to ./www-copy
total 12
drwxr-xr-x 2 learner learner 4096 Sep 30 02:50 .
drwxr-xr-x 4 learner learner 4096 Sep 30 02:50 ..
-rw-r--r-- 1 learner learner   15 Sep 30 02:50 index.html
$ docker compose cp web:/nope .; echo "exit status $?"
 ops-web-1 Copying ops-web-1:/nope to .
Error response from daemon: Could not find the file /nope in container 7012a9b71efa23ce029920bf2daebd76c26c20c82c9f42996dbf2fcb4892c4fa
exit status 1
$ docker compose cp index.html nosuch:/tmp/; echo "exit status $?"
no container found for service "nosuch"
exit status 1
```

Copying between two services (`web:/a worker:/b`) is refused with `copying between services is not supported` (from the source). Copy to the host, then on.

`-L`, spelled `--follow-link` in full, follows a symbolic link in the source instead of copying
the link itself:

```console runnable
$ docker compose exec web ln -s /etc/hostname /tmp/link; docker compose cp web:/tmp/link ./link1; ls -l link1; docker compose cp -L web:/tmp/link ./link2; ls -l link2
 ops-web-1 Copying ops-web-1:/tmp/link to ./link1
 ops-web-1 Copied ops-web-1:/tmp/link to ./link1
lrwxrwxrwx 1 learner learner 13 Sep 30 02:50 link1 -> /etc/hostname
 ops-web-1 Copying ops-web-1:/tmp/link to ./link2
 ops-web-1 Copied ops-web-1:/tmp/link to ./link2
-rw-r--r-- 1 learner learner 13 Sep 30 02:50 link2
```

`link1` is a link to `/etc/hostname`, which on the host is the host's file, not the container's. `link2` is a copy of the container's file, 13 bytes: 12 hex digits and a newline.

`-a`, or `--archive`, is documented as copying "all uid/gid information" (from the docs). Here both commands give `1000 1000`, the IDs the file has on the node, the learner's: the daemon unpacks a copy as root and keeps the IDs in it, with or without `-a`:

```console runnable
$ docker compose cp -a index.html web:/tmp/a.html; docker compose exec web ls -ln /tmp/a.html
 ops-web-1 Copying index.html to ops-web-1:/tmp/a.html
 ops-web-1 Copied index.html to ops-web-1:/tmp/a.html
-rw-r--r--    1 1000     1000            15 Sep 30 02:50 /tmp/a.html
$ docker compose cp index.html web:/tmp/b.html; docker compose exec web ls -ln /tmp/b.html
 ops-web-1 Copying index.html to ops-web-1:/tmp/b.html
 ops-web-1 Copied index.html to ops-web-1:/tmp/b.html
-rw-r--r--    1 1000     1000            15 Sep 30 02:50 /tmp/b.html
$ ls -ln index.html
-rw-r--r-- 1 1000 1000 15 Sep 30 02:50 index.html
```

#### Which container cp picks

With several containers per service, the two directions behave differently. The lab asks for a second `web`:

```console runnable
$ docker compose up -d --scale web=2 web 2>&1 | tail -3
 Container ops-web-2 Created 
 Container ops-web-2 Starting 
Error response from daemon: failed to set up container networking: driver failed programming external connectivity on endpoint ops-web-2 (9b3538db6d6185bd76e799f6de3eb1f3d56adff3ccd13d630d818f7e6b1493f8): Bind for 0.0.0.0:5353 failed: port is already allocated
```

`ops-web-2` was created but cannot start: `"5353:5353/udp"` publishes a fixed host port, and `ops-web-1` already has it. So `web` now has one running container and one in the `created` state. `cp` copies into both:

```console runnable
$ docker compose cp index.html web:/tmp/c.html; echo "exit status $?"
 ops-web-1 Copying index.html to ops-web-1:/tmp/c.html
 ops-web-2 Copying index.html to ops-web-2:/tmp/c.html
 ops-web-1 Copied index.html to ops-web-1:/tmp/c.html
 ops-web-2 Copied index.html to ops-web-2:/tmp/c.html
exit status 0
$ docker compose cp --index 2 index.html web:/tmp/d.html; echo "exit status $?"
 ops-web-2 Copying index.html to ops-web-2:/tmp/d.html
 ops-web-2 Copied index.html to ops-web-2:/tmp/d.html
exit status 0
```

- **Into the service**: every container of the service, stopped and created ones included. A container does not need to run to receive files.
- **`--index 2`**: only container number 2.

Out of the service, `cp` takes one container, and it is not number 1:

```console runnable
$ docker compose cp web:/etc/hostname ./h2.txt; echo "exit status $?"; cat h2.txt
 ops-web-2 Copying ops-web-2:/etc/hostname to ./h2.txt
 ops-web-2 Copied ops-web-2:/etc/hostname to ./h2.txt
exit status 0
ba31d8060344
$ docker compose ps --format "{{.Name}} {{.ID}}"
ops-web-1 7012a9b71efa
ops-worker-1 e35c4b969b6d
```

The file came from `ops-web-2`, the container that never started, and `ps` does not even list it. From the source:

```go
if direction == fromService {
    return containers[:1], err
}
```

`containers` is the daemon's list, which puts the newest container first. So `cp web:… .` copies from the most recently created container of the service, whatever its state. Always pass `--index` when you copy out of a scaled service.

One-off containers from `run` are left out unless you pass `--all`:

```console runnable
$ docker compose run -d --name ops-oneoff web sleep 300 >/dev/null 2>&1; docker compose cp index.html web:/tmp/e.html; echo "exit status $?"; docker exec ops-oneoff ls /tmp
 ops-web-1 Copying index.html to ops-web-1:/tmp/e.html
 ops-web-2 Copying index.html to ops-web-2:/tmp/e.html
 ops-web-1 Copied index.html to ops-web-1:/tmp/e.html
 ops-web-2 Copied index.html to ops-web-2:/tmp/e.html
exit status 0
$ docker compose cp --all index.html web:/tmp/f.html; echo "exit status $?"; docker exec ops-oneoff ls /tmp
 ops-web-1 Copying index.html to ops-web-1:/tmp/f.html
 ops-oneoff Copying index.html to ops-oneoff:/tmp/f.html
 ops-web-2 Copying index.html to ops-web-2:/tmp/f.html
 ops-web-1 Copied index.html to ops-web-1:/tmp/f.html
 ops-oneoff Copied index.html to ops-oneoff:/tmp/f.html
 ops-web-2 Copied index.html to ops-web-2:/tmp/f.html
exit status 0
f.html
```

`ops-oneoff` got `f.html` only.

```quiz
id: cp-which-replica
question: "`web` has three replicas. You run `docker compose cp web:/var/log/app.log .`. Which container does the file come from?"
options:
  - text: "The most recently created container of `web`, whatever its state"
    correct: true
  - "Container number 1"
  - "All three, one after the other, each overwriting the last"
  - "None: `cp` refuses to copy out of a service with more than one container"
explain: "Out of a service, `cp` takes the first container of the daemon's list, which is the newest. Pass `--index` to choose. Into a service, `cp` copies to every container."
```

### commit

`commit` makes an image from a service container, as `docker commit` does. First, a change inside `web`:

```console runnable
$ docker compose exec web sh -c "echo patched > /etc/motd"
$ docker compose commit web ops-web:patched; echo "exit status $?"
 ops-web-1 Committing 
 ops-web-1 Committed as sha256:67e417006b815d28b992b91bd5ff23380ba103020c927f1ad281ab0ee82360f2 
exit status 0
$ docker run --rm ops-web:patched cat /etc/motd
patched
```

The image has the container's file system changes as a new layer, and the container's configuration, including its command:

```console runnable
$ docker image inspect ops-web:patched --format "{{json .Comment}} {{json .Author}} {{json .Config.Cmd}}"
"" "" ["httpd","-f","-p","8080","-h","/www"]
```

The flags set the image's metadata:

```console runnable
$ docker compose commit -m "add motd" -a "Ops Team <ops@example.com>" -c "ENV STAGE=patched" -c "EXPOSE 9090" web ops-web:patched2
 ops-web-1 Committing 
 ops-web-1 Committed as sha256:461fa73d71179a825a772263a8765e414a2b21a50bf6de5d98305b22f55b0d38 
$ docker image inspect ops-web:patched2 --format "{{.Comment}} | {{.Author}} | {{.Config.Env}} | {{.Config.ExposedPorts}}"
add motd | Ops Team <ops@example.com> | [PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin STAGE=patched] | map[5353/udp:{} 8080/tcp:{} 9090/tcp:{}]
$ docker image history ops-web:patched2 --format "{{.CreatedBy}} | {{.Comment}}" | head -2
httpd -f -p 8080 -h /www | add motd
BusyBox 1.37.0 (glibc), Debian 13 | 
```

- **`-m`** is the commit message. It is the image's `Comment` and the new layer's comment in `docker image history`.
- **`-a`** is the author.
- **`-c`** applies a Dockerfile instruction to the image's configuration. `ENV STAGE=patched` added a variable. `EXPOSE 9090` added a port to the two the container already published. `-c` can be repeated. `CMD`, `ENTRYPOINT`, `ENV`, `EXPOSE`, `LABEL`, `ONBUILD`, `USER`, `VOLUME` and `WORKDIR` are allowed, as for `docker commit`.
- **The history** shows the new layer's `CreatedBy` as the container's command line.

Without a name, the image is untagged:

```console runnable
$ docker compose commit web; echo "exit status $?"
 ops-web-1 Committing 
 ops-web-1 Committed as sha256:00f450f9b97641126a188872d46b518aae7a699bd6ec697a882155fa39d93ab2 
exit status 0
$ docker images --filter dangling=true --format "{{.Repository}} {{.Tag}} {{.ID}}"
<none> <none> 00f450f9b976
```

`-p` (pause) is on by default: the container is paused while the image is written, so no process changes files halfway. The events show it:

```console runnable
$ (docker compose events --json > /home/learner/lab/m08/ev.json &) ; sleep 1; docker compose commit web ops-web:p3 >/dev/null 2>&1; docker compose commit -p=false web ops-web:p4 >/dev/null 2>&1; sleep 1; pkill -x docker-compose; jq -r "select(.service==\"web\") | .action" /home/learner/lab/m08/ev.json

pause
commit
unpause
commit
```

The first commit is wrapped in `pause` and `unpause`. The second, with `-p=false`, is not. A paused `web` does not answer requests, so `-p=false` avoids a short outage at the cost of a possibly inconsistent snapshot. (The empty first line is not an event. A re-run that printed the file itself found four lines: `pause`, `commit`, `unpause`, `commit`.)

Which container, and the errors:

```console runnable
$ docker compose commit --index 2 web x:y; echo "exit status $?"
service "web" is not running container #2
exit status 1
$ docker compose commit nosuch x:y; echo "exit status $?"
service "nosuch" is not running
exit status 1
$ docker compose commit web "Bad Name"; echo "exit status $?"
 ops-web-1 Committing 
invalid reference format: repository name (library/Bad Name) must be lowercase
exit status 1
$ docker compose stop worker; docker compose commit worker ops-worker:stopped; echo "exit status $?"
 Container ops-worker-1 Stopping 
 Container ops-worker-1 Stopped 
service "worker" is not running
exit status 1
```

- **`commit` only takes running containers.** `docker commit` accepts a stopped one; `docker compose commit` does not. From the source, it picks with `getSpecifiedContainer(…, oneOffInclude, false, …)`: `false` means running only, and one-off containers are included, sorted after the service's own. Without `--index`, it takes the lowest-numbered running replica.
- **The image name is checked by the daemon**, after the `Committing` line.

`--dry-run` prints `Committed` without an ID, and makes no image:

```console runnable
$ docker compose commit --dry-run web ops-web:dry; echo "exit status $?"; docker image inspect ops-web:dry >/dev/null 2>&1 || echo "no ops-web:dry image"
 ops-web-1 Committing 
 ops-web-1 Committed 
exit status 0
no ops-web:dry image
```

#### What a commit does not contain

Volumes and the files Docker mounts are not part of the container's file system, so they are not in the image:

```console runnable
$ docker compose exec web sh -c "echo patched > /etc/motd; echo page > /www/index.html; echo c > /cache/c.txt"
$ docker compose commit web ops-web:patched
 ops-web-1 Committing 
 ops-web-1 Committed as sha256:8ff2b3c3ff61a462708f4e669300d620e33e44173d10da41e5a6b2ad5fcb61be 
$ docker run --rm ops-web:patched sh -c "cat /etc/motd; ls -A /www /cache"
patched
/cache:

/www:
$ docker diff ops-web-1
C /etc
A /etc/motd
A /www
A /cache
```

- **`/etc/motd`** is in the image: it was written to the container's own layer.
- **`/www` and `/cache` are empty.** The page and `c.txt` went into the `pages` volume and the anonymous volume. The image only has the empty directories that Docker created as mount points, which `docker diff` lists as added (`A`).

Committing a service is a way to keep a debugging state or hand a broken container to someone. It is not a build: nothing records how the image was made, and the next `docker compose up` still uses the image in the file.

### export

`export` writes the container's file system as a tar archive:

```console runnable
$ docker compose export -o web.tar web; echo "exit status $?"; ls -l web.tar
 ops-web-1 Exporting 
exit status 0
-rw------- 1 learner learner 4344832 Sep 30 02:52 web.tar
$ tar -tf web.tar | head -12
.dockerenv
bin/
bin/[
bin/[[
bin/acpid
bin/add-shell
bin/addgroup
bin/adduser
bin/adjtimex
bin/ar
bin/arch
bin/arp
```

- **`-o`** names the file. From the source, it is written with mode `0600`, which is why `ls -l` shows `-rw-------`.
- **No `Exported` line.** From the source, `Exported` is sent only in dry-run mode; a real export ends after `Exporting`.
- **`.dockerenv`** is the empty file Docker puts in every container.
- **One flat archive**: no layers, no image configuration. It is `docker export`, not `docker save`.

The same mounts are missing as in a commit, and the files Docker bind-mounts (`/etc/hostname`, `/etc/hosts`, `/etc/resolv.conf`) are empty placeholders:

```console runnable
$ docker compose export -o web.tar web; tar -tf web.tar | grep -E "^(www|cache|etc/motd|etc/hostname|etc/hosts|etc/resolv.conf)"
 ops-web-1 Exporting 
cache/
etc/hostname
etc/hosts
etc/motd
etc/resolv.conf
www/
$ tar -tvf web.tar etc/hostname etc/hosts etc/resolv.conf
-rwxr-xr-x 0/0         0 2026-09-30 02:53:24 etc/hostname
-rwxr-xr-x 0/0         0 2026-09-30 02:53:24 etc/hosts
-rwxr-xr-x 0/0         0 2026-09-30 02:53:24 etc/resolv.conf
```

Without `-o`, the archive goes to standard output, which is useful in a pipe. A terminal is refused (`output option is required when exporting to terminal`, from the source):

```console runnable
$ docker compose export web | tar -t | wc -l
 ops-web-1 Exporting 
455
$ docker compose export web > web2.tar; cmp web.tar web2.tar && echo same
 ops-web-1 Exporting 
same
```

The `Exporting` line goes to standard error, so it does not end up in the archive. Both ways give the same 455 entries, byte for byte.

`export` also takes running containers only, with `--index` for a replica. A folder that does not exist is refused, and `--dry-run` writes nothing:

```console runnable
$ docker compose export -o /nope/dir/web.tar web; echo "exit status $?"
failed to export container: invalid output path: directory "/nope/dir" does not exist
exit status 1
$ docker compose export --dry-run -o dry.tar web; echo "exit status $?"; ls dry.tar
 ops-web-1 Exporting 
 ops-web-1 Exported 
exit status 0
ls: dry.tar: No such file or directory
$ docker compose stop worker; docker compose export -o w.tar worker; echo "exit status $?"
 Container ops-worker-1 Stopping 
 Container ops-worker-1 Stopped 
service "worker" is not running
exit status 1
```

`docker import web.tar` turns the archive back into a one-layer image, without a command or any other configuration.

```quiz
id: export-mounts
question: "`web` writes its uploads to a named volume at `/data`. You run `docker compose export -o web.tar web`. What does the archive have at `data/`?"
options:
  - text: "An empty directory: volumes are not part of the container's file system"
    correct: true
  - "The uploads, because `export` includes every mount"
  - "A symbolic link to the volume's folder on the host"
  - "Nothing: `export` refuses containers that have volumes"
explain: "`export` and `commit` read the container's own file system. Mount points appear as empty directories, and files Docker bind-mounts, like `/etc/hosts`, as empty files. Back up volumes separately."
```

## scale

`scale` sets the number of containers of one or more services, as `up --scale` does, without touching the others. It fails on `web`, for the reason `cp` showed:

```console runnable
$ docker compose scale web=3; echo "exit status $?"
 Container ops-web-1 Running 
 Container ops-web-3 Creating 
 Container ops-web-3 Created 
 Container ops-web-3 Starting 
Error response from daemon: failed to set up container networking: driver failed programming external connectivity on endpoint ops-web-3 (0581d96518dcc281b836fdb08ac6c7f40a3b4031d349e280ea8f787d3bbb3a3d): Bind for 0.0.0.0:5353 failed: port is already allocated
exit status 1
$ docker compose ps --format "{{.Name}} {{.Ports}}"
ops-web-1 0.0.0.0:5353->5353/udp, [::]:5353->5353/udp, 0.0.0.0:32771->8080/tcp, [::]:32771->8080/tcp
ops-worker-1 
```

Only one container can own host port 5353. A service that you scale must publish ports without a fixed host port (`"8080"`, as `web` does for TCP), or a range such as `"8000-8010:8080"`. The same goes for `container_name`: two containers cannot have one name.

Scaling down removes the highest-numbered containers:

```console runnable
$ docker compose scale web=1; echo "exit status $?"
 Container ops-web-1 Running 
 Container ops-web-2 Stopping 
 Container ops-web-3 Stopping 
 Container ops-web-2 Stopped 
 Container ops-web-2 Removing 
 Container ops-web-3 Stopped 
 Container ops-web-3 Removing 
 Container ops-web-2 Removed 
 Container ops-web-3 Removed 
exit status 0
```

`scale` does more than count. From the source, it runs `create` and then `start` for the services named, so stopped containers of the service are started, and so are the services it depends on:

```console runnable
$ docker compose stop; docker compose scale worker=2; echo "exit status $?"
 Container ops-worker-1 Stopping 
 Container ops-worker-1 Stopped 
 Container ops-web-1 Stopping 
 Container ops-web-1 Stopped 
 Container ops-worker-2 Creating 
 Container ops-worker-2 Created 
 Container ops-web-1 Starting 
 Container ops-web-1 Started 
 Container ops-worker-2 Starting 
 Container ops-worker-2 Started 
 Container ops-worker-1 Starting 
 Container ops-worker-1 Started 
exit status 0
$ docker compose ps -a --format "{{.Name}} {{.State}}"
ops-oneoff running
ops-web-1 running
ops-worker-1 running
ops-worker-2 running
```

- **`ops-worker-2`** is new.
- **`ops-worker-1`** was stopped and is running again.
- **`ops-web-1`** was stopped too, and `scale worker=2` started it, because `worker` depends on `web`.
- **`ops-oneoff`**, the one-off container from the `cp` section, kept running through `stop`. `stop` does not touch one-off containers.

`--no-deps` leaves the dependencies alone. On an empty project, it creates the network, the volumes and the named service only:

```console runnable
$ docker compose down -v --remove-orphans >/dev/null 2>&1; docker compose scale --no-deps worker=1; echo "exit status $?"
 Network ops_default Creating 
 Network ops_default Creating 
 Volume ops_pages Creating 
 Volume ops_pages Creating 
 Volume ops_pages Created 
 Volume ops_pages Created 
 Network ops_default Created 
 Network ops_default Created 
 Container ops-worker-1 Creating 
 Container ops-worker-1 Created 
 Container ops-worker-1 Starting 
 Container ops-worker-1 Started 
exit status 0
$ docker compose ps -a --format "{{.Name}} {{.State}}"
ops-worker-1 running
```

The arguments are `SERVICE=NUMBER`, and anything else is refused before any work:

```console runnable
$ docker compose scale web; echo "exit status $?"
invalid scale specifier: web
exit status 1
$ docker compose scale web=x; echo "exit status $?"
invalid scale specifier: can't parse replica value as int: web=x
exit status 1
$ docker compose scale nosuch=2; echo "exit status $?"
no such service: nosuch
exit status 1
```

### Scaling down leaves volumes behind

A second project, `sc`, has one service with an ephemeral port and an anonymous volume, so it scales:

```console runnable
$ cat compose.yaml
name: sc
services:
  api:
    image: busybox:1.37
    command: httpd -f -p 8080
    ports:
      - "8080"
    volumes:
      - /scratch
$ docker compose scale api=3; echo "exit status $?"
 Container sc-api-1 Running 
 Container sc-api-3 Creating 
 Container sc-api-2 Creating 
 Container sc-api-3 Created 
 Container sc-api-2 Created 
 Container sc-api-2 Starting 
 Container sc-api-2 Started 
 Container sc-api-3 Starting 
 Container sc-api-3 Started 
exit status 0
$ docker compose ps --format "{{.Name}} {{.Ports}}"
sc-api-1 0.0.0.0:32778->8080/tcp, [::]:32778->8080/tcp
sc-api-2 0.0.0.0:32779->8080/tcp, [::]:32779->8080/tcp
sc-api-3 0.0.0.0:32780->8080/tcp, [::]:32780->8080/tcp
$ docker volume ls -q --filter label=com.docker.volume.anonymous | wc -l
3
```

Three containers, three host ports, and three anonymous volumes, one per container. Now back to one:

```console runnable
$ docker compose scale api=1; echo "exit status $?"
 Container sc-api-1 Running 
 Container sc-api-2 Stopping 
 Container sc-api-3 Stopping 
 Container sc-api-3 Stopped 
 Container sc-api-3 Removing 
 Container sc-api-3 Removed 
 Container sc-api-2 Stopped 
 Container sc-api-2 Removing 
 Container sc-api-2 Removed 
exit status 0
$ docker volume ls -q --filter label=com.docker.volume.anonymous | wc -l
3
$ docker volume ls -q --filter dangling=true | wc -l
2
```

The two containers are gone and their two volumes are not. They are dangling: no container uses them. `up` does the same when it scales down:

```console runnable
$ docker compose up -d --scale api=3 2>&1 | tail -2; docker compose up -d 2>&1 | tail -3; docker volume ls -q --filter dangling=true | wc -l
 Container sc-api-3 Starting 
 Container sc-api-3 Started 
 Container sc-api-2 Stopped 
 Container sc-api-2 Removing 
 Container sc-api-2 Removed 
4
```

`--scale` is not remembered, so the plain `up -d` went back to the one container in the file and left two more volumes. And `down -v` does not find them, because they no longer belong to any of the project's containers:

```console runnable
$ docker compose down -v; docker volume ls -q | wc -l
 Container sc-api-1 Stopping 
 Container sc-api-1 Stopped 
 Container sc-api-1 Removing 
 Container sc-api-1 Removed 
 Network sc_default Removing 
 Network sc_default Removed 
4
$ docker volume prune -f --filter label=com.docker.volume.anonymous | tail -1; docker volume ls -q | wc -l
Total reclaimed space: 0B
0
```

`docker volume prune` removes unused anonymous volumes (without `-a`, it leaves named ones alone), and it cleaned up all four. On a host where services scale up and down all day, run it, or avoid anonymous volumes in services that scale.

```quiz
id: scale-volumes
question: "`api` declares the anonymous volume `/tmp/cache`. You run `docker compose scale api=5`, then `docker compose scale api=2`, then `docker compose down -v`. How many of those anonymous volumes are left?"
options:
  - text: "Three, from the replicas that `scale api=2` removed"
    correct: true
  - "None: `down -v` removes every anonymous volume of the project"
  - "Five: `down -v` only removes named volumes"
  - "Two, from the containers that `down -v` removed"
explain: "Scaling down removes containers without their anonymous volumes. `down -v` removes the volumes of the containers it removes, the last two, but the other three no longer belong to any container. `docker volume prune` removes them."
```

## attach

`attach` connects your terminal to the main process of one service container, like `docker attach`: you see its output live, and your input and signals go to it. The lab's `att.yaml` is a project `att` with two replicas of a counter:

```yaml
name: att
services:
  ticker:
    image: busybox:1.37
    command: sh -c 'i=0; trap "echo ticker got INT; exit 0" INT; while true; do i=$$((i+1)); echo "tick $$i"; sleep 1; done'
    init: true
    deploy:
      replicas: 2
```

- **`$$`** is a literal `$` in a Compose file, so the shell sees `$((i+1))` and `$i`.
- **The `INT` trap** prints a line and exits 0.
- **`init: true`** runs Docker's init as PID 1, which passes signals on to the shell. Without it, the shell would be PID 1, and signals it has no trap for would be ignored, as with `worker` above.

To reproduce a Ctrl-C without a terminal, the attach runs in its own process group, and `kill -INT -- -$P` signals the whole group, as the terminal does:

```console runnable
$ docker compose -f att.yaml up -d >/dev/null 2>&1; sleep 2
$ setsid docker compose -f att.yaml attach --no-stdin ticker > /home/learner/lab/m08/att.txt 2>&1 < /dev/null &
$ P=$!; sleep 2.5; kill -INT -- -$P; wait $P; echo "exit status $?" >> /home/learner/lab/m08/att.txt
$ sleep 1; cat /home/learner/lab/m08/att.txt
tick 4
tick 5
ticker got INT

exit status 130
$ docker compose -f att.yaml ps -a --format '{{.Name}} {{.State}}'
att-ticker-1 exited
att-ticker-2 running
```

- **`tick 4`, `tick 5`**: attach starts with the output produced after it connects, not the container's history. (`logs` shows the history.)
- **`--no-stdin`** leaves standard input unattached.
- **`ticker got INT`**: `--sig-proxy` is on by default, so the `SIGINT` was passed to the container, whose trap ran and exited. Ctrl-C in `attach` stops the container, not just the `attach`.
- **`att-ticker-1 exited`**: without `--index`, `attach` picks the lowest-numbered running replica. `att-ticker-2` never saw the signal.
- **`exit status 130`** is `attach`'s own status, not the container's, which exited 0.

With `--sig-proxy=false`, signals are not passed on. The first one is ignored, and the second ends `attach` with status 255. This script sends `SIGINT` up to three times, 2 seconds apart:

```bash runnable
setsid docker compose -f att.yaml attach --no-stdin --sig-proxy=false ticker > /home/learner/lab/m08/att.txt 2>&1 < /dev/null &
P=$!; sleep 2.5
for n in 1 2 3; do
  kill -0 $P 2>/dev/null || break
  kill -INT -- -$P; sleep 2
  if kill -0 $P 2>/dev/null; then echo "running 2 s after INT number $n"; else echo "gone after INT number $n"; fi
done
```

```text
running 2 s after INT number 1
gone after INT number 2
tick 4
tick 5
tick 6
tick 7
exit status 255
att-ticker-1 running
att-ticker-2 running
```

`SIGTERM` gave the same result, and both containers kept running. A single signal left `attach` running for 20 seconds, until the script killed it. (Output that goes to a file, as here, is not a terminal; the Docker CLI hands signals to its plugins differently when it is.)

With the default `--sig-proxy`, `SIGTERM` is passed on too. The shell has no `TERM` trap, so it died:

```text
tick 18
tick 19

exit status 130
att-ticker-1 exited Exited (143) 2 seconds ago
att-ticker-2 running Up 20 seconds
```

143 is 128 + 15, `SIGTERM`. `attach` exited 130 again, whatever the container's status.

`--index` picks the replica, and a missing one is an error:

```console runnable
$ docker compose -f att.yaml attach --index 3 ticker; echo "exit status $?"
service "ticker" is not running container #3
exit status 1
```

To leave without stopping anything, attach with standard input from a terminal, to a container started with `stdin_open: true` and `tty: true`, and press the detach keys: Ctrl-P Ctrl-Q, or the sequence in `--detach-keys`, or `detachKeys` in `~/.docker/config.json` (from the source, `attach` reads it when the flag is empty). It needs a real terminal, so it is not captured here.

```quiz
id: attach-ctrl-c
question: "You run `docker compose attach web` to watch the output, then press Ctrl-C. `web`'s main process exits on `SIGINT`. What happens?"
options:
  - text: "The signal is passed to the container, `web` stops, and `attach` exits"
    correct: true
  - "Only `attach` exits; the container keeps running"
  - "Both replicas of `web` stop"
  - "Nothing, until you press Ctrl-C two more times"
explain: "`--sig-proxy` is on by default. Use `--sig-proxy=false` or `docker compose logs -f` to watch without stopping anything."
```

## One-off containers

`docker compose run` makes one-off containers, named `<project>-<service>-run-<id>`, or as `--name` says. They carry the label `com.docker.compose.oneoff=True`, and most commands in this lesson skip them. Three were running here:

```console runnable
$ docker compose ps --format '{{.Name}} {{.State}}'
$ docker compose ps -a --format '{{.Name}} {{.State}}'
ops-oneoff running
ops-worker-run-38ae990e2263 running
ops-worker-run-455b771d7bea running
$ docker ps --filter label=com.docker.compose.project=ops --format '{{.Names}} {{.Label "com.docker.compose.oneoff"}}'
ops-worker-run-455b771d7bea True
ops-worker-run-38ae990e2263 True
ops-oneoff True
$ docker compose stop; echo "exit status $?"; docker ps --format "{{.Names}}" | sort
exit status 0
ops-oneoff
ops-worker-run-38ae990e2263
ops-worker-run-455b771d7bea
```

`ps` hid them although they were running, and `ps -a` showed them. `stop` stopped nothing. `down` leaves them running too, and then cannot remove the network they use:

```console runnable
$ docker compose down; echo "exit status $?"; docker ps -a --format "{{.Names}}" | sort
 Container ops-web-1 Stopping 
 Container ops-web-1 Stopped 
 Container ops-web-1 Removing 
 Container ops-web-1 Removed 
 Network ops_default Removing 
 Network ops_default Resource is still in use 
exit status 0
ops-oneoff
ops-worker-run-38ae990e2263
ops-worker-run-455b771d7bea
```

`Resource is still in use` and still exit 0. `down --remove-orphans` is what removes them:

```console runnable
$ docker compose down --remove-orphans; echo "exit status $?"; docker ps -a --format "{{.Names}}" | sort
 Container ops-oneoff Stopping 
 Container ops-worker-run-455b771d7bea Stopping 
 Container ops-worker-run-38ae990e2263 Stopping 
 Container ops-oneoff Stopped 
 Container ops-oneoff Removing 
 Container ops-oneoff Removed 
 Container ops-worker-run-455b771d7bea Stopped 
 Container ops-worker-run-455b771d7bea Removing 
 Container ops-worker-run-455b771d7bea Removed 
 Container ops-worker-run-38ae990e2263 Stopped 
 Container ops-worker-run-38ae990e2263 Removing 
 Container ops-worker-run-38ae990e2263 Removed 
 Network ops_default Removing 
 Network ops_default Removed 
exit status 0
```

What each command of this lesson does with them, from the captures and, where marked, the source:

| Command | One-off containers |
| --- | --- |
| `ps` | hidden; shown with `-a` |
| `stop` | not stopped |
| `rm` | never removed, not even stopped ones (source: `oneOffExclude`) |
| `down` | left; the network stays if they run |
| `down --remove-orphans` | removed |
| `cp` | skipped; included with `--all` |
| `commit`, `export`, `attach` | included, after the service's own replicas (source: `oneOffInclude`) |
| `wait`, `images` | included (source) |
| `events` | skipped (source) |

Run one-off commands with `--rm` and the question goes away.

### Two things a one-off is not given

A one-off is not the service, and two of the differences catch people out. Each has a flag that
closes the gap, and both flags describe a **replacement** for the service rather than an addition
to it.

**Its ports are not published.** The Compose file's `ports` are ignored for a `run` container, so
nothing of it is reachable from outside the network. `--service-ports` applies them. With the
service stopped so that 8081 is free:

```console runnable
$ docker compose run -d --name c-no --no-deps web sleep 300
$ docker port c-no
$ docker compose run -d --name c-sp --service-ports --no-deps web sleep 300
$ docker port c-sp
80/tcp -> 0.0.0.0:8081
80/tcp -> [::]:8081
```

Nothing at all for the first, the service's own mapping for the second. The default is the way it
is because a published port belongs to one container at a time, which the next command shows by
asking for a mapping the running service already holds:

```console runnable
$ docker compose up -d web >/dev/null
$ docker compose run -d --name c-clash --service-ports --no-deps web sleep 300; echo "exit=$?"
 Container c-clash Creating 
 Container c-clash Created 
Error response from daemon: failed to set up container networking: driver failed programming external connectivity on endpoint c-clash (<id>): Bind for 0.0.0.0:8081 failed: port is already allocated
failed to start containers: <id>
exit=1
```

Exit 1, and the two progress lines before the error are not decoration - the container was created
and only then failed to start, so it is still there afterwards:

```console runnable
$ docker inspect c-clash -f '{{.State.Status}}'
created
$ docker compose ps -a --format '{{.Name}} {{.State}}'
c-clash created
cmdg-web-1 running
```

A one-off left in `created` is the one case where a failed `run` leaves something for `--rm` to
have cleaned up and it did not, because `--rm` removes a container that *ran*. To publish a port
beside the live service rather than instead of it, give `run` its own `-p` on a free port.

**It does not answer to the service's names.** A one-off joins the project network with only its
own container name as an alias, so the service's name and each `networks.aliases` entry stay
unresolvable through it. `--use-aliases` hands it all of them:

```console runnable
$ docker inspect c-na -f '{{range .NetworkSettings.Networks}}{{.Aliases}}{{end}}'
[c-na]
$ docker inspect c-ua -f '{{range .NetworkSettings.Networks}}{{.Aliases}}{{end}}'
[c-ua web web-alias second-alias]
```

`c-na` answers to one name, `c-ua` to four. What that means from elsewhere on the network, read
from a plain container attached to it - first with only the ordinary one-off running:

```console runnable
$ for n in web web-alias second-alias; do printf '%s ' "$n"; nslookup $n 2>&1 | grep -A1 "^Name:" | grep "^Address:" || echo "no record"; done
web no record
web-alias no record
second-alias no record
```

then with that one stopped and the `--use-aliases` one started in its place:

```console runnable
$ for n in web web-alias second-alias; do printf '%s ' "$n"; nslookup $n 2>&1 | grep -A1 "^Name:" | grep "^Address:" || echo "no record"; done
web Address: 172.20.0.3
web-alias Address: 172.20.0.3
second-alias Address: 172.20.0.3
```

All three now resolve, and to the one-off. That makes `--use-aliases` the flag for a one-off other
containers must reach by the service's name: a stand-in while the real service is down, or a `run`
that something else connects back to.

The probe deserves a word. busybox `nslookup` exits **0 even for a name that does not exist**, so
`nslookup x && echo resolves` reports success for everything. That is why the loop greps for an
`Address:` line underneath `Name:` instead of trusting the exit status - and why the first reading
says `no record` rather than printing an error.


## alpha: experimental commands

`docker compose alpha` holds commands that may change or disappear:

```console runnable
$ docker compose alpha --help
Usage:  docker compose alpha [OPTIONS] COMMAND

Experimental commands

EXPERIMENTAL:
  docker compose alpha is an experimental feature.
  Experimental features provide early access to product functionality. These
  features may change between releases without warning, or can be removed from a
  future release. Learn more about experimental features in our documentation:
  https://docs.docker.com/go/experimental/

Options:
      --dry-run   Execute command in dry run mode

Commands:
  generate    EXPERIMENTAL - Generate a Compose file from existing containers
  publish     Publish compose application
  viz         EXPERIMENTAL - Generate a graphviz graph from your compose file

Run 'docker compose alpha COMMAND --help' for more information on a command.
```

`alpha publish` is the older name of `docker compose publish`, taught in the lesson on OCI artifacts. The other two:

### alpha viz

`viz` prints the project as a graph in Graphviz's `dot` language, one node per service and one arrow per `depends_on`:

```console runnable
$ docker compose alpha viz --ports 2>/dev/null
digraph "ops" {
	layout=dot;
	"web" [style="filled" label=<<font point-size="15">web</font><font point-size="10"><br/><br/><b>Ports:</b><br/>:8080 (tcp, ingress)<br/>5353:5353 (udp, ingress)</font>>];
	"worker" [style="filled" label=<<font point-size="15">worker</font>>];
	"app" [style="filled" label=<<font point-size="15">app</font>>];

	"worker" -> "web";
}

```

- **`digraph "ops"`**: a directed graph named after the project.
- **Each node's `label`** is HTML-like: the service name in 15-point type, then what the flags add. `--ports` adds the ports, `--image` the image and `--networks` the networks. `:8080` has no host port, as in the file.
- **`"worker" -> "web"`**: `worker` depends on `web`.
- **`2>/dev/null`** hides the `viz command is EXPERIMENTAL` line, which goes to standard error.

`--spaces` and `--indentation-size` change the indentation from one tab:

```console runnable
$ docker compose alpha viz --spaces --indentation-size 2 2>/dev/null | head -4
digraph "ops" {
  layout=dot;
  "web" [style="filled" label=<<font point-size="15">web</font>>];
  "worker" [style="filled" label=<<font point-size="15">worker</font>>];
```

With Graphviz installed, `docker compose alpha viz | dot -Tpng -o ops.png` draws it.

### alpha generate

`generate` goes the other way: it writes a Compose file from containers that exist.

```console runnable
$ docker compose alpha generate ops-web-1 ops-worker-1
generate command is EXPERIMENTAL
services:
  web:
    environment:
      PATH: /usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
    image: busybox:1.37
    networks:
      ops_default:
        aliases:
          - ops-web-1
          - web
    ports:
      - host_ip: invalid IP
        target: 5353
        published: "5353"
        protocol: udp
      - host_ip: invalid IP
        target: 8080
        protocol: tcp
    scale: 1
    volumes:
      - type: volume
        source: fcf24d8d73e16407beccefa5ec7534cf8b641f7ffd78d7fb861398520b731f7a
        target: /cache
      - type: volume
        source: ops_pages
        target: /www
  worker:
    environment:
      PATH: /usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
    image: alpine:3.22
    networks:
      ops_default:
        aliases:
          - ops-worker-1
          - worker
    scale: 1
networks:
  ops_default: {}
volumes:
  fcf24d8d73e16407beccefa5ec7534cf8b641f7ffd78d7fb861398520b731f7a: {}
  ops_pages: {}

```

What it got right and wrong, compared with `compose.yaml`:

- **Right**: the images, the named volume `ops_pages` at `/www`, the published UDP port, the network and its aliases.
- **Missing**: `command`. `web` would run BusyBox's default shell and exit, and so would `worker`. It is also missing `depends_on`, and the anonymous `/cache` volume has become a named volume called by its 64-hex ID.
- **Added**: `PATH` from the image, and `scale: 1`.
- **Broken**: `host_ip: invalid IP` on every port.

The last one stops the file from loading at all. A plain container, run with `docker run -d --name loner -p 9080:80 -e MODE=demo -v loner-data:/data --restart unless-stopped nginx:alpine`, gives the same:

```console runnable
$ mkdir -p /home/learner/lab/m08/gen && cd /home/learner/lab/m08/gen && docker compose alpha generate --name gen loner > compose.yaml; docker rm -f loner >/dev/null; docker compose up -d; echo "exit status $?"; docker compose ps --format "{{.Name}} {{.Ports}}"; docker compose down -v >/dev/null 2>&1
generate command is EXPERIMENTAL
services.loner.ports.[]: invalid ip address: invalid IP
exit status 1
services.loner.ports.[]: invalid ip address: invalid IP
```

`--name gen` put `name: gen` at the top of the file. The generated `loner` service also has every `ENV` of the `nginx` image (`NGINX_VERSION`, `NJS_VERSION` and more) and its `maintainer` label, and is on the network `bridge`, but has no `restart:`. Treat the output as a draft: delete the `host_ip` lines and the image's variables, and add the command, the restart policy and the dependencies yourself. With no container, or a name that does not exist, it refuses:

```console runnable
$ docker compose alpha generate; echo "exit status $?"
generate command is EXPERIMENTAL
at least one container must be specified
exit status 1
$ docker compose alpha generate nosuch; echo "exit status $?"
generate command is EXPERIMENTAL
no container(s) found with the following name(s): nosuch
exit status 1
```

`--format json` prints the same model as JSON, and `--project-dir` sets the folder the file is meant for.

## Practice

```command
id: port-index
question: "Print the host address on which the second container of service `web` publishes its container port 8080."
accept:
  - docker compose port --index 2 web 8080
  - docker compose port --index=2 web 8080
  - docker compose port web 8080 --index 2
  - docker compose port web 8080 --index=2
pattern: '^docker compose port ((--index[ =]2 web 8080)|(web 8080 --index[ =]2))$'
```

```task
id: copy-port-commit
title: Copy a page into every replica, find a port, and snapshot a replica
goal: |
  `~/lab/m08/task` is project `shop`: two replicas of `web`, each serving `/srv` on container port 8080, published on a host port the daemon picks. The page `~/lab/m08/task/index.html` is not in the containers yet.

  1. Copy `index.html` into `/srv/` of **both** `web` containers.
  2. Write the host address of the **second** container's port 8080 (as `docker compose` prints it) to `~/lab/m08/task/port2.txt`.
  3. Make an image **`shop-web:snap`** from a running `web` container, with the commit message **`snapshot`**.
setup: |
  docker compose -p shop down -v >/dev/null 2>&1
  docker image rm shop-web:snap >/dev/null 2>&1
  rm -rf /home/learner/lab/m08/task && mkdir -p /home/learner/lab/m08/task && cd /home/learner/lab/m08/task
  printf 'name: shop\nservices:\n  web:\n    image: busybox:1.37\n    command: sh -c "mkdir -p /srv && exec httpd -f -p 8080 -h /srv"\n    ports:\n      - "8080"\n    deploy:\n      replicas: 2\n' > compose.yaml
  printf '<h1>shop</h1>\n' > index.html
  docker compose up -d >/dev/null 2>&1
hints:
  - "Into a service, `docker compose cp` copies to every container of it."
  - "`docker compose port --index 2 web 8080` prints the address; redirect it into the file."
  - "`docker compose commit -m snapshot web shop-web:snap` commits the first running replica."
checks:
  - name: Both containers serve the page
    run: "for i in 1 2; do docker exec shop-web-$i cat /srv/index.html 2>&1; done | sort | uniq -c | sed 's/^ *//'"
    expect: 2 <h1>shop</h1>
  - name: port2.txt holds the second container's address
    run: cd /home/learner/lab/m08/task && test "$(cat port2.txt 2>/dev/null)" = "$(docker compose port --index 2 web 8080)" && echo match
    expect: match
  - name: shop-web:snap has the message and the page
    run: "docker image inspect shop-web:snap --format '{{.Comment}}' 2>&1 && docker run --rm shop-web:snap cat /srv/index.html 2>&1"
    expect: |-
      snapshot
      <h1>shop</h1>
solution: |
  cd /home/learner/lab/m08/task
  docker compose cp index.html web:/srv/index.html
  docker compose port --index 2 web 8080 > port2.txt
  docker compose commit -m snapshot web shop-web:snap
```

```exercise
id: scalable-web
title: Make a service scalable
prompt: |
  The checks bring this project up and run `docker compose scale web=3`, which fails as it is. Change the file so that `web` can run three containers, each publishing container port 80 on its own host port. Keep the image and the command.
file: /home/learner/lab/m08/ex/compose.yaml
lang: yaml
starter: |
  name: scaled
  services:
    web:
      image: busybox:1.37
      container_name: scaled-web
      command: httpd -f -p 80 -h /tmp
      ports:
        - "8081:80"
before: |
  docker compose -p scaled down -v >/dev/null 2>&1
  mkdir -p /home/learner/lab/m08/ex
checks:
  - name: scale web=3 succeeds
    run: cd /home/learner/lab/m08/ex && docker compose down -v >/dev/null 2>&1; docker compose up -d >/dev/null 2>&1 && docker compose scale web=3 >/dev/null 2>&1; echo "exit status $?"
    expect: exit status 0
  - name: Three web containers run
    run: cd /home/learner/lab/m08/ex && docker compose ps -q web | wc -l
    expect: "3"
  - name: The third container publishes port 80
    run: cd /home/learner/lab/m08/ex && docker compose port --index 3 web 80 | grep -c '^0.0.0.0:'
    expect: "1"
solution: |
  name: scaled
  services:
    web:
      image: busybox:1.37
      command: httpd -f -p 80 -h /tmp
      ports:
        - "80"
```

```mistakes Common mistakes
- **Running `docker compose pull` in CI on a project that builds images.** It fails on the images that only exist after a build. Add `--ignore-buildable`.
- **Trusting `push --dry-run`.** A first push always fails the dry run, and a passing one only proves the names already exist in the registry.
- **Reading the exit status of `push --ignore-push-failures`.** It is 0 even when a push failed; read the output.
- **Running `unpause` or `pause` with no service** while some containers are in the other state. It fails, after doing part of the work.
- **Expecting `kill -s SOMESIGNAL` to stop a container.** PID 1 ignores signals it has no handler for. Only the default, `SIGKILL`, always works.
- **Expecting `rm` to remove one-off containers**, as the reference says. It never does; `down --remove-orphans` does.
- **Calling `wait` without a service, or after the job has exited.** It needs a service name and only waits for running containers.
- **Reading `wait`'s exit status as "everything passed".** It is the status of the last container to stop. Wait for each job separately.
- **Copying out of a scaled service without `--index`.** `cp` takes the newest container, whatever its state.
- **Expecting volume data in a `commit` or an `export`.** Mount points are empty in both. And both refuse stopped containers.
- **Scaling a service with a fixed host port or a `container_name`.** The second container cannot start.
- **Scaling down and forgetting the anonymous volumes.** Neither `scale` nor `down -v` removes them; `docker volume prune` does.
- **Pressing Ctrl-C in `attach` to leave.** The signal goes to the container. Use `logs -f`, `--sig-proxy=false` or the detach keys.
- **Treating the exit status 1 of `events --until` as a failure.** It always ends with `EOF` and status 1.
- **Using `alpha generate` output as is.** Every port has `host_ip: invalid IP`, and the commands are missing.
```
