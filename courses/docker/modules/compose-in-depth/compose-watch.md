---
id: compose-watch
title: Live development with watch
summary: "Rebuilding an image for every edit is slow, and bind-mounting the source hides what the image really contains. Compose watch sits between the two: it watches your files and, per rule, copies changes into the running container, restarts it, runs a command in it, or rebuilds the image. Write the rules, choose the right action for each kind of file, and run watch alongside your terminal."
minutes: 14
objectives:
  - Describe watch rules with `develop.watch`, their paths, targets and ignore patterns
  - Choose between the sync, rebuild, restart, sync+restart and sync+exec actions
  - Run `docker compose watch` and keep it running while you work
sources:
  - title: Use Compose Watch
    url: https://docs.docker.com/compose/how-tos/file-watch/
  - title: "Compose file reference: develop"
    url: https://docs.docker.com/reference/compose-file/develop/
  - title: docker compose watch
    url: https://docs.docker.com/reference/cli/docker/compose/watch/
resources:
  - title: "Compose Watch vs bind mounts"
    url: https://docs.docker.com/compose/how-tos/file-watch/#compose-watch-versus-bind-mounts
    kind: docs
    note: "When a bind mount is still the better tool, and why watch keeps the container's own files."
---

## Why not a bind mount

The usual way to see edits without rebuilding is to bind-mount the source over the image's copy. It works, with costs: the container no longer runs what the image contains, file access through Docker Desktop's file sharing is much slower than inside its VM (measured in [[developer-workflows]]), and a mount of the whole project also hides what the image installed there, such as `node_modules`.

**Watch** keeps the image's files and updates them instead. You describe, per path, what a change should do:

```yaml
services:
  web:
    build: .
    ports: ["8080:80"]
    develop:
      watch:
        - action: sync               # copy changed files into the container
          path: ./site
          target: /usr/share/nginx/html
          ignore: ["*.tmp", "drafts/"]
        - action: rebuild            # rebuild the image and recreate the container
          path: package.json
```

`path` is on your machine, relative to the Compose file; `target` is in the container. `ignore` patterns are relative to `path`, and files the build context's `.dockerignore` excludes are ignored too; `include` does the opposite, limiting a rule to matching files.

Syncing writes into the running container, so the container's user must be able to write to `target` (`COPY --chown` in the Dockerfile takes care of it), and the image needs `stat`, `mkdir` and `rmdir`. An image built `FROM scratch` or a distroless one cannot be synced into; rebuild those instead.

## Five actions

```diagram compose-watch-actions
Each rule turns a file change into the cheapest action that makes the container current.
```

| Action | What a change does | Use it for |
| --- | --- | --- |
| `sync` | copies the file into the running container | code a dev server reloads by itself, static files |
| `sync+restart` | copies it, then restarts the container | configuration read once at startup |
| `sync+exec` | copies it, then runs `exec.command` in the container | a server that reloads on a signal, such as `nginx -s reload` |
| `restart` | restarts the container, copying nothing | a change in a file already bind mounted |
| `rebuild` | builds the image and recreates the container | dependency manifests, the Dockerfile, anything compiled into the image |

`rebuild` needs the service to have `build:`. The other actions work on any service, including ones that run a stock image.

## Running watch

`docker compose watch` builds and starts the project, then watches until you stop it. `docker compose up --watch` does the same with the services' logs shown as well. Both stay in the foreground, and `--watch` cannot be combined with `-d`. With one terminal, run watch in the background and keep its output in a file:

```sh
docker compose up -d
docker compose watch --no-up > watch.log 2>&1 &
```

`--no-up` starts watching the services that already run. Stop it with `kill %1` or `pkill -f 'compose watch'`. When you edit a file, the log tells what happened:

```console
Watch enabled
Syncing service "web" after 1 changes were detected
 Image watch-web Built
 Container watch-web-1 Recreated
```

A sync is not the same as a rebuild: the files the container gets this way are not in the image. When you are done, build once more so the image matches what you tested.

A sync only copies files that change while watch runs. Add `initial_sync: true` to a `sync+restart` or `sync+exec` rule to copy the rule's current files into containers that already exist when a watch session starts. It only copies: the restart or command runs on the next change.

```quiz
id: pick-action
question: "An nginx container serves static files, and you also edit its `nginx.conf`. nginx reloads its configuration on `nginx -s reload` without dropping connections. Which action fits the rule for `nginx.conf`?"
options:
  - text: "`sync+exec` with `exec.command: nginx -s reload`"
    correct: true
  - text: "`sync`"
    why: The new file would be in the container, but nginx would keep running the old configuration.
  - text: "`rebuild`"
    why: It works, but rebuilds the image and recreates the container for a one-file change nginx can reload itself.
  - text: "`restart` without sync"
    why: Nothing copies the new file into the container, so the restart loads the old one.
explain: Pick the cheapest action that makes the running container current.
```

```command
id: watch-bg
question: "The project already runs. Start watching it, without starting anything, in the background, with the output in `watch.log`."
accept:
  - docker compose watch --no-up > watch.log 2>&1 &
  - docker compose watch --no-up >watch.log 2>&1 &
  - docker compose watch --no-up &> watch.log &
pattern: '^docker compose watch --no-up (> ?watch\.log 2>&1|&> ?watch\.log) &$'
placeholder: docker compose …
```

## Practice

```task
id: live-site
title: Edit, and see it live
goal: |
  `/root/lab/cid/live` builds **web** from its Dockerfile, which copies `version.txt` and the `site` folder into nginx's web root, and publishes it on port **8140**. Add watch rules so that a change under `site/` is copied to `/usr/share/nginx/html` without a rebuild, and a change to `version.txt` rebuilds the image. Start the project and leave `docker compose watch` running in the background.
hints:
  - "`sync` for `./site` with `target: /usr/share/nginx/html`, and `rebuild` for `version.txt`."
  - "`docker compose up -d --build`, then `docker compose watch --no-up > watch.log 2>&1 &`."
setup: |
  pkill -f '[c]ompose watch' 2>/dev/null
  docker compose -p live down >/dev/null 2>&1
  rm -rf /root/lab/cid/live && mkdir -p /root/lab/cid/live/site && cd /root/lab/cid/live
  echo 'live site' > site/index.html
  echo '1.0' > version.txt
  printf 'FROM nginx:alpine\nCOPY version.txt /usr/share/nginx/html/version.txt\nCOPY site /usr/share/nginx/html\n' > Dockerfile
  printf 'name: live\nservices:\n  web:\n    build: .\n    ports: ["8140:80"]\n' > compose.yaml
checks:
  - name: web has a sync rule for site and a rebuild rule for version.txt
    run: cd /root/lab/cid/live && docker compose config --format json | jq -r '.services.web.develop.watch[] | "\(.action) \(.path) \(.target // "")"' | sort
    expect: |-
      rebuild /root/lab/cid/live/version.txt
      sync /root/lab/cid/live/site /usr/share/nginx/html
  - name: A new file under site/ shows up without a rebuild
    run: cd /root/lab/cid/live && echo synced > site/probe.html && curl -s --max-time 3 localhost:8140/probe.html
    expect: synced
    within: 20
  - name: Changing version.txt rebuilds the image
    run: cd /root/lab/cid/live && echo 2.0 > version.txt && curl -s --max-time 3 localhost:8140/version.txt
    expect: "2.0"
    within: 120
solution: |
  cd /root/lab/cid/live
  cat > compose.yaml <<'EOF'
  name: live
  services:
    web:
      build: .
      ports: ["8140:80"]
      develop:
        watch:
          - action: sync
            path: ./site
            target: /usr/share/nginx/html
          - action: rebuild
            path: version.txt
  EOF
  docker compose up -d --build
  nohup docker compose watch --no-up > watch.log 2>&1 &
  sleep 3
  cd /root
```

```mistakes Common mistakes
- **Syncing configuration a process only reads at startup.** The file changes and nothing happens; use `sync+restart` or `sync+exec`.
- **Syncing into a path the image also bind-mounts.** Choose one mechanism per path.
- **Closing the terminal that runs watch.** It stops watching; run it in the background with its output in a file.
- **Shipping what you synced.** Synced files are not in the image; build once more before you push.
- **Syncing into a container that cannot write the target.** Give the container's user the files with `COPY --chown`, or the sync fails.
```
