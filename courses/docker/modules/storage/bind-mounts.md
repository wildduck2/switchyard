---
id: bind-mounts
title: Bind mounts
summary: A bind mount puts a file or folder from the host straight into a container. Both sides see the same files, live. That is perfect for source code and config in development, and dangerous when a container can write where it should not. Learn the syntax, the missing-source trap, read-only mounts, and what "host" really means.
minutes: 15
objectives:
  - Bind-mount host files and folders with `--mount type=bind` and with `-v`
  - Explain the difference when the host path does not exist
  - Protect the host with read-only bind mounts
  - Know that paths refer to the daemon's host, and that mounts hide what was there
sources:
  - title: Bind mounts
    url: https://docs.docker.com/engine/storage/bind-mounts/
  - title: Sharing local files with containers
    url: https://docs.docker.com/get-started/docker-concepts/running-containers/sharing-local-files/
resources:
  - title: "Bind mounts: options for --mount"
    url: https://docs.docker.com/engine/storage/bind-mounts/#options-for---mount
    kind: reference
    note: "src, dst, ro, bind-propagation and bind-create-src, with examples."
  - title: "Configure bind propagation"
    url: https://docs.docker.com/engine/storage/bind-mounts/#configure-bind-propagation
    kind: docs
    note: "Advanced: whether mounts created inside a bind mount show up on the other side."
  - title: "Compose Watch"
    url: https://docs.docker.com/compose/how-tos/file-watch/
    kind: docs
    note: "An alternative to bind-mounting source code: sync or rebuild automatically when files change."
  - title: "Docker Desktop: file sharing"
    url: https://docs.docker.com/desktop/settings-and-maintenance/settings/#file-sharing
    kind: docs
    note: "On macOS and Windows the daemon runs in a VM. This is how host folders reach it, and why they can be slower."
---

## The host's files, inside a container

A **bind mount** maps a path on the host to a path in the container. There is no copy: both sides see the same files, and a change on one side appears on the other immediately.

```sh
mkdir -p /root/lab/m06/site
echo 'bind mount works' > /root/lab/m06/site/index.html
docker run -d --name bind-web -p 8086:80 \
  --mount type=bind,src=/root/lab/m06/site,dst=/usr/share/nginx/html,ro \
  nginx:alpine
```

Edit `index.html` on the host and reload the page: nginx serves the new version without a restart. That is why bind mounts are the standard way to run code in development, and to hand a container a config file.

The same with `-v`, where a first field that starts with `/` or `.` means a host path:

```sh
docker run -d -v /root/lab/m06/site:/usr/share/nginx/html:ro nginx:alpine
docker run --rm -v .:/project alpine:3.22 ls /project    # the current folder
```

```diagram mount-types
```

## When the host path is missing

Here the two flags behave differently, and it matters:

```console
$ docker run --rm --mount type=bind,src=/root/lab/m06/nope,dst=/x alpine:3.22 true
docker: Error response from daemon: invalid mount config for type "bind": bind source path does not exist: /root/lab/m06/nope
$ echo $?
125
$ docker run --rm -v /root/lab/m06/nope:/x alpine:3.22 true
$ ls -d /root/lab/m06/nope
/root/lab/m06/nope
```

`--mount` refuses and exits with 125. `-v` quietly **creates an empty folder** (owned by root) and mounts that. A typo in a `-v` path does not fail, it gives the application an empty folder, and it can even create a folder where a file was meant to be. If you do want creation with `--mount`, say so with `bind-create-src`.

```quiz
id: missing-src
question: "`docker run -v ./conf/app.yml:/etc/app.yml myapp` runs in a folder where `conf/app.yml` does not exist. What does the app find at `/etc/app.yml`?"
options:
  - The default config from the image
  - text: An empty directory, which Docker also created on the host
    correct: true
  - Nothing; the container does not start
  - An empty file
explain: "`-v` creates missing host paths as directories. `--mount` would have failed with a clear error."
```

## Read-only, and what a mount hides

By default a container can write to a bind mount, which means it can change or delete files on your host, as root. Add `ro` unless the container really must write:

```console
$ docker run --rm --mount type=bind,src=/root/lab/m06/site,dst=/site,ro alpine:3.22 touch /site/x
touch: /site/x: Read-only file system
$ docker inspect -f '{{range .Mounts}}{{.Type}}:{{.RW}}{{end}}' bind-web
bind:false
```

A bind mount also **hides** whatever the image had at the target path, like a USB stick mounted over a folder. Unlike an empty volume, nothing is copied from the image. Mount an empty host folder over `/etc/nginx` and nginx finds no configuration at all.

```quiz
id: bind-hide
question: An empty host folder is bind-mounted at `/usr/share/nginx/html` of `nginx:alpine`. What does the container see there?
options:
  - nginx's default page, copied into the host folder
  - text: An empty folder; the image's files are hidden
    correct: true
  - The image's files, read-only
  - An error at start
explain: Only empty volumes are pre-filled from the image. Bind mounts always show the host's contents.
```

## Whose host?

The path in a bind mount is resolved by the **daemon**, on the machine where `dockerd` runs, not where you typed the command. With a remote daemon (`DOCKER_HOST=ssh://...`) your laptop's files are not available. Docker Desktop runs the daemon in a Linux VM and shares selected host folders into it, which is why bind mounts there can be slower than on Linux.

In your sandbox, the CLI and the daemon run in the same place, so `/root/lab/...` works on both sides.

```command
id: bind-ro-cmd
question: Using `--mount`, run `nginx:alpine` in the background with the host folder `/srv/site` mounted read-only at `/usr/share/nginx/html`.
accept:
  - docker run -d --mount type=bind,src=/srv/site,dst=/usr/share/nginx/html,ro nginx:alpine
  - docker run -d --mount type=bind,source=/srv/site,target=/usr/share/nginx/html,readonly nginx:alpine
  - docker run -d --mount type=bind,src=/srv/site,dst=/usr/share/nginx/html,readonly nginx:alpine
pattern: '^docker (container )?run -d --mount type=bind,(src|source)=/srv/site,(dst|target|destination)=/usr/share/nginx/html,(ro|readonly) nginx:alpine$'
```

```mistakes
- **Writable bind mounts of important host folders.** The container's root can change your files. Use `ro`.
- **Typos in `-v` host paths.** They silently create empty folders. `--mount` fails loudly.
- **Bind-mounting over a folder the image needs**, such as its config folder, and wondering where the files went.
- **Using bind mounts for production data.** They tie the container to one host's folder layout. Use volumes.
```

## Practice

```task
id: bind-web
title: Serve host files, live
goal: |
  Create `/root/lab/m06/site/index.html` containing `bind mount works`. Run `nginx:alpine` in the background as `bind-web`, published on port **8086**, with that folder bind-mounted **read-only** at `/usr/share/nginx/html` using `--mount`. Then change the file on the host to `edited on the host`, without touching the container.
checks:
  - name: nginx serves the edited file
    run: wget -qO- localhost:8086
    expect: edited on the host
    within: 20
  - name: The mount is a read-only bind mount
    run: docker inspect -f '{{range .Mounts}}{{.Type}}:{{.RW}}{{end}}' bind-web
    expect: bind:false
solution: |
  mkdir -p /root/lab/m06/site
  echo 'bind mount works' > /root/lab/m06/site/index.html
  docker run -d --name bind-web -p 8086:80 --mount type=bind,src=/root/lab/m06/site,dst=/usr/share/nginx/html,ro nginx:alpine
  sleep 1
  echo 'edited on the host' > /root/lab/m06/site/index.html
```

```task
id: mount-exit
title: A mount that fails loudly
goal: |
  Try to bind-mount the missing host folder `/root/lab/m06/nope` at `/x` of a throwaway `alpine:3.22` container using `--mount`, and write the exit code of that `docker run` into `/root/lab/m06/mount-exit.txt`.
hints:
  - "`docker run --rm --mount type=bind,src=/root/lab/m06/nope,dst=/x alpine:3.22 true; echo $? > /root/lab/m06/mount-exit.txt`"
setup: mkdir -p /root/lab/m06 && rm -rf /root/lab/m06/nope
checks:
  - name: The exit code was 125
    run: cat /root/lab/m06/mount-exit.txt
    expect: "125"
  - name: Docker did not create the folder
    run: test -e /root/lab/m06/nope && echo exists || echo absent
    expect: absent
solution: |
  docker run --rm --mount type=bind,src=/root/lab/m06/nope,dst=/x alpine:3.22 true; echo $? > /root/lab/m06/mount-exit.txt
```

```exercise
id: dev-script
title: A development server script
prompt: |
  Write `dev.sh`, a script you run from a project folder. It serves that folder's `public` subfolder with `nginx:alpine`, **read-only**, as a background container named `dev-web` on port **8090**, replacing any earlier `dev-web`. In a folder without `public`, the `docker run` must **fail** instead of creating an empty `public`.

  The checker runs it from `/root/lab/m06/proj`, edits a file, then runs it from a folder with no `public`.
file: /root/lab/m06/dev.sh
lang: shell
starter: |
  #!/bin/sh
  # serve ./public with nginx:alpine as dev-web on port 8090
lint:
  - name: Uses --mount for the bind mount
    match: '--mount[ =]type=bind'
  - name: Mounts it read-only
    match: 'type=bind,[^ ]*(,ro|,readonly)'
before: |
  docker rm -f dev-web >/dev/null 2>&1
  rm -rf /root/lab/m06/proj /root/lab/m06/empty-proj
  mkdir -p /root/lab/m06/proj/public /root/lab/m06/empty-proj
  echo '<h1>dev</h1>' > /root/lab/m06/proj/public/index.html
checks:
  - name: From the project folder, it serves public/index.html
    run: cd /root/lab/m06/proj && sh /root/lab/m06/dev.sh >/dev/null 2>&1; sleep 1; wget -qO- localhost:8090
    expect: <h1>dev</h1>
  - name: Edits on the host show up without a restart
    run: echo '<h1>edited</h1>' > /root/lab/m06/proj/public/index.html; wget -qO- localhost:8090
    expect: <h1>edited</h1>
  - name: The mount is a read-only bind mount
    run: docker inspect -f '{{range .Mounts}}{{.Type}}:{{.RW}}{{end}}' dev-web
    expect: bind:false
  - name: Without a public folder, nothing is created
    run: cd /root/lab/m06/empty-proj && sh /root/lab/m06/dev.sh >/dev/null 2>&1; test -e public && echo created || echo refused
    expect: refused
solution: |
  #!/bin/sh
  # serve ./public with nginx:alpine as dev-web on port 8090
  docker rm -f dev-web >/dev/null 2>&1
  docker run -d --name dev-web -p 8090:80 \
    --mount type=bind,src="$(pwd)/public",dst=/usr/share/nginx/html,ro \
    nginx:alpine
```
