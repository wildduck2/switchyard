---
id: live-reload
title: Live reload
summary: "Seeing an edit in a running container takes one of three things: a rebuild, a bind mount with a server that reloads itself, or Compose watch. Run a Node app that restarts on change behind a bind mount, watch the mount hide the modules the image installed, fix it with an anonymous volume and fall into that volume's trap, then do the same with watch. Measure what a bind mount costs through Docker Desktop, and choose for each kind of file."
minutes: 18
objectives:
  - Reload code through a bind mount with a server that watches its files
  - Keep what the image installed under a bind mount with an anonymous volume, and renew it after a rebuild
  - Do the same with Compose watch, and read what it logs
  - Know what bind mounts cost on Docker Desktop and WSL 2, and choose between the approaches
sources:
  - title: Use Compose Watch
    url: https://docs.docker.com/compose/how-tos/file-watch/
  - title: Bind mounts
    url: https://docs.docker.com/engine/storage/bind-mounts/
  - title: WSL 2 best practices
    url: https://docs.docker.com/desktop/features/wsl/best-practices/
resources:
  - title: "docker compose up: --renew-anon-volumes"
    url: https://docs.docker.com/reference/cli/docker/compose/up/
    kind: reference
    note: "Recreate anonymous volumes instead of reusing them from the previous containers."
  - title: "Synchronized file shares"
    url: https://docs.docker.com/desktop/features/synchronized-file-sharing/
    kind: docs
    note: "Docker Desktop's cached copy of a host folder, for large projects on bind mounts."
  - title: "Node.js: --watch"
    url: https://nodejs.org/api/cli.html#--watch
    kind: reference
    note: "Node's built-in restart on file change."
---

## Three ways to see an edit

An image holds a copy of your code from the moment it was built. To see a change in a running container:

1. **Rebuild** the image and recreate the container. Always correct, and slow for every keystroke.
2. **Bind-mount** the source over the image's copy, and run a server that restarts or reloads when its files change. The container sees your files, not the image's.
3. **Compose watch**, from [[compose-in-depth]]: it copies changed files into the container, or rebuilds, per rule.

The second and third need something in the container that notices a change. Many frameworks have one (a dev server, `uvicorn --reload`, `nodemon`); Node has one built in, `node --watch`, which restarts the script when a file it loaded changes. Nothing else is needed for the examples below.

## A bind mount and a server that watches

The project in `~/lr` has an image that installs a module, standing in for `node_modules`, and a server that uses it:

```dockerfile
FROM node:24-alpine
WORKDIR /app
RUN mkdir node_modules && echo "module.exports = \"greeting from the image\";" > node_modules/greeting.js
COPY server.js .
CMD ["node", "--watch", "server.js"]
```

```js
const http = require("node:http");
const greeting = require("greeting");
const msg = "v1";
http.createServer((req, res) => res.end(`${msg}: ${greeting}\n`)).listen(3000, () => console.log(`listening ${msg}`));
```

`require("greeting")` finds `node_modules/greeting.js` next to the script. The Compose file bind-mounts the project over `/app`:

```yaml
services:
  app:
    build: .
    ports: ["3000:3000"]
    volumes:
      - .:/app
```

```console runnable
$ docker compose up -d --build
…
$ docker compose logs --no-log-prefix app
node:internal/modules/cjs/loader:1568
  throw err;
  ^

Error: Cannot find module 'greeting'
Require stack:
- /app/server.js
    at Module._resolveFilename (node:internal/modules/cjs/loader:1564:15)
…
  code: 'MODULE_NOT_FOUND',
  requireStack: [ '/app/server.js' ]
}

Node.js v24.21.0
Failed running 'server.js'. Waiting for file changes before restarting...
$ docker compose exec app ls -la /app
total 20
drwxr-xr-x    2 node     node          4096 Sep 28 21:49 .
drwxr-xr-x    1 root     root          4096 Sep 28 21:49 ..
-rw-r--r--    1 node     node           193 Sep 28 21:49 Dockerfile
-rw-r--r--    1 node     node            83 Sep 28 21:49 compose.yaml
-rw-r--r--    1 node     node           210 Sep 28 21:49 server.js
```

(`…` stands for the build output and eight more stack lines.) The mount **hides** everything the image had in `/app`, as [[storage]] showed: `/app` is now the project folder, which has no `node_modules`. The image built fine and is not used. `node --watch` did not exit either: it waits for a change, so the container shows `running` while the app is dead. Check the logs, not only the state.

## An anonymous volume over the modules

A second mount, deeper in the tree, puts the image's folder back:

```yaml
    volumes:
      - .:/app
      - /app/node_modules
```

`/app/node_modules` with no source is an **anonymous volume**. A new, empty volume is filled with what the image has at that path, the copy-up from [[storage]], and mounted over the bind mount's subfolder:

```console runnable
$ docker compose up -d
…
$ curl localhost:3000
v1: greeting from the image
$ docker compose exec app ls /app /app/node_modules
/app:
Dockerfile
compose.yaml
node_modules
server.js

/app/node_modules:
greeting.js
$ docker inspect lr-app-1 --format '{{range .Mounts}}{{.Type}} {{.Name}} {{.Source}} -> {{.Destination}}{{println}}{{end}}'
bind  /home/learner/lr -> /app
volume 75cf877b6d92469f01962c32645a4d9bcf128fc18163f1da01aea6b1d7d3a983 /var/lib/docker/volumes/75cf877b6d92469f01962c32645a4d9bcf128fc18163f1da01aea6b1d7d3a983/_data -> /app/node_modules
```

Edit the code on the host, and the server restarts by itself:

```console runnable
$ sed -i 's/const msg = "v1"/const msg = "v2"/' server.js
$ curl localhost:3000
v2: greeting from the image
$ docker compose logs --no-log-prefix app | tail -n 3
Change detected in '/app/server.js'
Restarting 'server.js'
listening v2
```

One side effect: to mount the volume at `/app/node_modules`, Docker created that folder in the bind-mounted source, on the host, empty and owned by root:

```console runnable
$ ls -la /home/learner/lr | grep node_modules
drwxr-xr-x 2 root    root    4096 Sep 28 21:49 node_modules
$ ls -A /home/learner/lr/node_modules | wc -l
0
```

Add it to `.gitignore` if your project does not already ignore it.

## The volume outlives the image

Now change what the image installs, the greeting in the Dockerfile, and rebuild:

```console runnable
$ sed -i 's/greeting from the image/greeting from the NEW image/' Dockerfile
$ docker compose up -d --build
…
 Container lr-app-1 Recreated
 Container lr-app-1 Starting
 Container lr-app-1 Started
$ curl localhost:3000
v2: greeting from the image
$ docker inspect lr-app-1 --format '{{range .Mounts}}{{.Type}} {{.Name}}{{println}}{{end}}'
bind 
volume 75cf877b6d92469f01962c32645a4d9bcf128fc18163f1da01aea6b1d7d3a983
```

The image changed, the container was recreated, and the app still gets the **old** module. When Compose recreates a container, it carries the old container's anonymous volumes over to the new one, the same volume `75cf…`, so data in them survives. Here that data is a stale copy of what the previous image installed; a new volume would be filled from the new image, and this one is not new. It is the classic "I added a dependency, rebuilt, and it is not there" of Node projects.

`--renew-anon-volumes`, or `-V`, creates new anonymous volumes instead:

```console runnable
$ docker compose up -d --renew-anon-volumes
…
$ curl localhost:3000
v2: greeting from the NEW image
$ docker inspect lr-app-1 --format '{{range .Mounts}}{{.Type}} {{.Name}}{{println}}{{end}}'
bind 
volume 0b1c8fea4738da721c917c0f75980f5f189c4572636df13ea604c15b64250aa8
$ docker volume ls -q
0b1c8fea4738da721c917c0f75980f5f189c4572636df13ea604c15b64250aa8
75cf877b6d92469f01962c32645a4d9bcf128fc18163f1da01aea6b1d7d3a983
```

(A volume of another project on the node is left out of both listings.) The old volume is not deleted; nothing uses it now. `docker compose down -v` removes the anonymous volumes of the project's current containers, and only those:

```console runnable
$ docker compose down -v
 Container lr-app-1 Stopping
 Container lr-app-1 Stopped
 Container lr-app-1 Removing
 Container lr-app-1 Removed
 Network lr_default Removing
 Network lr_default Removed
$ docker volume ls -q --filter dangling=true
75cf877b6d92469f01962c32645a4d9bcf128fc18163f1da01aea6b1d7d3a983
$ docker volume rm 75cf877b6d92469f01962c32645a4d9bcf128fc18163f1da01aea6b1d7d3a983
75cf877b6d92469f01962c32645a4d9bcf128fc18163f1da01aea6b1d7d3a983
```

Each `-V` leaves one orphan per anonymous volume. Remove them as above, or with `docker volume prune`, which removes unused anonymous volumes only (named ones need `--all`).

```quiz
id: stale-anon
question: "A Compose service bind-mounts `.:/app` and has an anonymous volume at `/app/node_modules`. You add a package to package.json and run `docker compose up -d --build`. The image has the package; the app says it is missing. Why?"
options:
  - text: "The recreated container got the old anonymous volume back, with the old node_modules in it"
    correct: true
  - text: "The bind mount hides /app/node_modules"
    why: "The anonymous volume is mounted over that path, which is why the modules were visible at all."
  - text: "--build does not rebuild when only package.json changes"
    why: "The image does have the package; the container just does not see the image's copy."
  - text: "Anonymous volumes are read-only"
    why: "They are writable, and the container sees whatever they hold."
explain: "`docker compose up -d --build -V` gives the container a new volume filled from the new image; then remove the old one."
```

```command
id: renew
question: "Rebuild and restart the project in the current folder, in the background, giving its containers new anonymous volumes."
accept:
  - docker compose up -d --build --renew-anon-volumes
  - docker compose up -d --build -V
  - docker compose up --build -d -V
  - docker compose up --build -d --renew-anon-volumes
  - docker compose up -d -V --build
pattern: '^docker compose up( -d| --build| -V| --renew-anon-volumes){3}$'
placeholder: docker compose …
```

## Watch instead

Compose watch avoids both problems: nothing is mounted, so nothing is hidden, and a dependency change triggers a rebuild. The same project, with the bind mount and the volume gone:

```yaml
services:
  app:
    build: .
    ports: ["3000:3000"]
    develop:
      watch:
        - action: sync
          path: ./server.js
          target: /app/server.js
        - action: rebuild
          path: ./Dockerfile
```

In a real Node project the `rebuild` rule watches `package.json`, and `node_modules` goes in `ignore` of the sync rule. Start the project, then watch it in the background, as [[compose-in-depth]] showed:

```console runnable
$ docker compose up -d --build
…
$ docker compose watch --no-up > watch.log 2>&1 &
$ curl localhost:3000
v1: greeting from the NEW image
$ sed -i 's/const msg = "v1"/const msg = "v2"/' server.js
$ curl localhost:3000
v2: greeting from the NEW image
$ cat watch.log
Watch enabled
Syncing service "app" after 1 changes were detected
$ docker compose logs --no-log-prefix app | tail -n 3
Change detected in '/app/server.js'
Restarting 'server.js'
listening v2
```

The edit reached the app within a second (a loop polled `curl` until it saw `v2`, timed with `date`). Watch copied the file into the container, and `node --watch` noticed the copy as it noticed the mount before. Then a change to the Dockerfile:

```console runnable
$ sed -i 's/greeting from the NEW image/greeting after a rebuild/' Dockerfile
$ curl localhost:3000
v2: greeting after a rebuild
$ cat watch.log
Watch enabled
Syncing service "app" after 1 changes were detected
Rebuilding service(s) ["app"] after changes were detected...
 Image lr-app Building
…
#8 [3/4] RUN mkdir node_modules && echo "module.exports = "greeting after a rebuild";" > node_modules/greeting.js
#8 DONE 0.1s

#9 [4/4] COPY server.js .
#9 DONE 0.0s
…
 Image lr-app Built
service(s) ["app"] successfully built
 Container lr-app-1 Recreate
 Container lr-app-1 Recreated
 Container lr-app-1 Starting
 Container lr-app-1 Started
```

(`…` stands for the other build steps; BuildKit's step name shows the `RUN` line without the backslashes the Dockerfile has before the inner quotes.) The rebuild's `COPY server.js .` took the current file, `v2`, so the image caught up with what had only been synced. Stop watch with `kill %1`, or by its process ID, then `docker compose down`.

## What a bind mount costs on Docker Desktop

On Linux, a bind mount is the host's own file system, with no cost. On Docker Desktop the Engine runs in a VM, and a bind mount of a host folder goes through Desktop's file sharing, virtiofs on a current Mac, as [[docker-desktop]] showed. Two things matter for live reload: whether change events arrive, and how fast files are read and written.

**Events arrive.** On the Mac this course was written on, the same `node --watch` server, run from an image with Node 24 with its folder bind-mounted from the Mac, reloaded 0.20 seconds after the file was changed on the Mac, and logged:

```console
listening, version 1
Restarting 'server.js'
listening, version 2
```

**Small files are slow.** A script that writes 5,000 one-byte files, `stat`s them and deletes them, run in one container against a folder bind-mounted from the Mac, a named volume, and the container's own layer:

```python
import os, time, shutil, sys
for d in sys.argv[1:]:
    w = os.path.join(d, 'w'); os.makedirs(w, exist_ok=True)
    t = time.time()
    for i in range(5000):
        with open(f'{w}/f{i}', 'w') as f: f.write('x')
    a = time.time() - t; t = time.time()
    for i in range(5000):
        os.stat(f'{w}/f{i}')
    b = time.time() - t; t = time.time()
    shutil.rmtree(w)
    c = time.time() - t
    print(f'{d:10} write 5000 files {a:5.2f}s  stat 5000 {b:5.2f}s  delete {c:5.2f}s')
```

```console runnable
$ docker volume create lr-perf >/dev/null
$ docker run --rm --mount type=bind,source="$PWD",target=/bind --mount type=volume,source=lr-perf,target=/vol --entrypoint python3 IMAGE /bind/perf.py /bind /vol /tmp
/bind      write 5000 files  0.95s  stat 5000  0.22s  delete  0.44s
/vol       write 5000 files  0.06s  stat 5000  0.00s  delete  0.02s
/tmp       write 5000 files  0.07s  stat 5000  0.00s  delete  0.02s
```

(`IMAGE` was an image with Python 3.14; one run, and the numbers vary from machine to machine.) Through the share, writing was about 15 times slower and deleting about 20 times. A volume and the container's layer live on the VM's disk and cost the same. That is the case for keeping dependency folders, build output and caches, the folders with thousands of small files, in a volume or in the image, and only your source on a bind mount or synced by watch. For large projects, Desktop's **synchronized file shares** keep a cached copy of a host folder in the VM, which the documentation describes as faster for bind mounts.

**On Windows with WSL 2**, where the files live decides both. The documentation says Linux containers only receive file change events ("inotify events") if the files are stored in the Linux file system, and that performance is much higher from there: keep the project in the WSL distribution, `docker run -v ~/my-project:/sources …` from a Linux shell, not in `/mnt/c/…`, which is the Windows drive. A dev server that never reloads on Windows is usually a project on `/mnt/c`. Many watchers also have a polling mode for folders that give no events, at the cost of CPU.

```quiz
id: wsl-events
question: "On Windows with Docker Desktop and WSL 2, a dev server in a container never reloads when you save a file. The project is in `C:\\Users\\me\\app` and mounted as `/mnt/c/Users/me/app`. What fixes it?"
options:
  - text: "Move the project into the WSL distribution's file system and mount it from there"
    correct: true
  - text: "Add `:cached` to the bind mount"
    why: "That option does not create change events; they are only delivered for files in the Linux file system."
  - text: "Switch the container to host networking"
    why: "Networking has nothing to do with file change events."
  - text: "Run the container as root"
    why: "The events are missing for every user."
explain: "Files on the Windows drive give no inotify events and slower access; `~/app` inside WSL gives both."
```

## Choosing

| | Rebuild | Bind mount + reloading server | Compose watch |
| --- | --- | --- | --- |
| Container runs | exactly the image | your working copy | the image, patched with synced files |
| Edits appear | after a build | at once, both ways | after a sync, one way |
| Image's files under the mount | visible | hidden (add volumes) | visible |
| New dependencies | always | need a rebuild and `-V` | `rebuild` rule |
| Files written by the container | in the container | on your host | in the container |
| Cost on Docker Desktop | build time | file sharing on every access | a copy per change |

A bind mount fits when you want the container's output on the host too, generated code or test reports, and on Linux, where it costs nothing. Watch fits most Docker Desktop setups and images that must keep their own files. Either way, finish with a rebuild and a test of the image itself: it is what you ship.

## Practice

```task
id: renew-modules
title: A rebuild that reaches the app
goal: |
  The project in `~/lab/live` runs with its code bind-mounted over `/app` and `node_modules` in an anonymous volume, so `node --watch` reloads edits. It answers on `localhost:8080`. Since it was started, someone changed the Dockerfile: its module now says `greeting v2`.

  Make the running app answer `greeting v2`, keeping both mounts as they are, and leave no orphaned anonymous volume behind.
hints:
  - "Rebuild with `docker compose up -d --build` and try it: why is it still `greeting v1`?"
  - "`--renew-anon-volumes` (`-V`) gives the recreated container a new volume, filled from the new image."
  - "The old volume stays: `docker volume ls -q --filter dangling=true`, then `docker volume rm`, or `docker volume prune -f`."
setup: |
  docker compose -p live down -v --rmi local >/dev/null 2>&1 || true
  docker volume ls -q --filter dangling=true | grep -E '^[0-9a-f]{64}$' | xargs -r docker volume rm >/dev/null
  rm -rf /home/learner/lab/live && mkdir -p /home/learner/lab/live && cd /home/learner/lab/live
  cat > Dockerfile <<'EOF'
  FROM node:24-alpine
  WORKDIR /app
  RUN mkdir node_modules && echo 'module.exports = "greeting v1";' > node_modules/greeting.js
  COPY server.js .
  CMD ["node", "--watch", "server.js"]
  EOF
  cat > server.js <<'EOF'
  const http = require("node:http");
  const greeting = require("greeting");
  http.createServer((req, res) => res.end(`${greeting}\n`)).listen(3000, () => console.log("listening"));
  EOF
  cat > compose.yaml <<'EOF'
  services:
    app:
      build: .
      ports: ["8080:3000"]
      volumes:
        - .:/app
        - /app/node_modules
  EOF
  docker compose up -d --build --quiet-build >/dev/null 2>&1
  i=0; until curl -s localhost:8080 >/dev/null || [ $i -ge 150 ]; do sleep 0.2; i=$((i+1)); done
  sed -i 's/greeting v1/greeting v2/' Dockerfile
checks:
  - name: The app answers greeting v2
    run: curl -s --max-time 3 localhost:8080
    expect: greeting v2
    within: 30
  - name: The code is still bind-mounted over /app
    run: docker inspect live-app-1 --format '{{range .Mounts}}{{if eq .Destination "/app"}}{{.Type}} {{.Source}}{{end}}{{end}}'
    expect: bind /home/learner/lab/live
  - name: node_modules is still an anonymous volume
    run: docker inspect live-app-1 --format '{{range .Mounts}}{{if eq .Destination "/app/node_modules"}}{{.Type}} {{.Name}}{{end}}{{end}}'
    match: 'volume [0-9a-f]{64}'
  - name: No anonymous volume is left orphaned
    run: docker volume ls -q --filter dangling=true | grep -E '^[0-9a-f]{64}$' | wc -l
    expect: "0"
solution: |
  cd /home/learner/lab/live
  docker compose up -d --build --renew-anon-volumes
  docker volume ls -q --filter dangling=true | grep -E '^[0-9a-f]{64}$' | xargs -r docker volume rm
```

```mistakes Common mistakes
- **Trusting `running`.** A watching server can sit on a crash; read the logs.
- **Mounting the project over the image's dependencies.** The mount hides them; add an anonymous or named volume for that folder, or use watch.
- **Rebuilding without `-V`.** The recreated container gets the old anonymous volume and the old dependencies.
- **Forgetting what `-V` leaves.** Every renewal orphans the previous volume; prune them.
- **Keeping a WSL 2 project on `/mnt/c`.** No change events, slow access; keep it in the Linux file system.
- **Shipping what you only synced.** Watch's copies are not in the image until you rebuild.
```
