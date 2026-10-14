---
id: compose-watch
title: Live development with watch
summary: "Compose watch copies your edits into running containers, restarts them, runs a command in them or rebuilds their image, one rule per path. Run every action on your node and read what it really does: the 500 ms batches, how patterns match (and where the docs are wrong), whose files land in the container, why a delete can fail while the copy works, what initial_sync copies, and how watch stops."
minutes: 40
objectives:
  - Write `develop.watch` rules with path, target, ignore, include, exec and initial_sync, and predict which changes each rule acts on
  - Choose between sync, sync+exec, sync+restart, restart and rebuild, and read each one's lines in the watch log
  - Explain how a sync reaches a container (an archive copy owned by the container's user, and `rm -rf` run in the container for deletes) and fix the permission and missing-binary failures
  - Run `docker compose watch` or `up --watch` in the background, and know what the lock file, stopping, `--no-up`, `--quiet`, `--prune` and `--dry-run` do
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
  - title: "docker/compose: pkg/compose/watch.go (v5.5.1)"
    url: https://github.com/docker/compose/blob/v5.5.1/pkg/compose/watch.go
    kind: reference
    note: "How rules match changes, the order of actions in a batch, initial_sync, and the exec that deletes files."
  - title: "docker/compose: internal/sync/tar.go (v5.5.1)"
    url: https://github.com/docker/compose/blob/v5.5.1/internal/sync/tar.go
    kind: reference
    note: "The syncer: one archive copy per container, and `rm -rf` for paths that no longer exist."
---

Everything in this lesson ran on your node, which has Docker Compose v5.5.1. Lines quoted "(from the source)" are from that version of Compose; the watch code lives in `pkg/compose/watch.go`, `pkg/watch/` and `internal/sync/tar.go`.

## Why not a bind mount

The usual way to see edits without rebuilding is to bind-mount the source over the image's copy. It works, with costs: the container no longer runs what the image contains, file access through Docker Desktop's file sharing is much slower than inside its VM (measured in [[developer-workflows]]), and a mount of the whole project also hides what the image installed there, such as `node_modules`.

**Watch** keeps the image's files and updates them instead. The docs put it this way (from the docs): "Watch mode does not replace this functionality but exists as a companion specifically suited to developing in containers." You describe, per path, what a change should do, and Compose does it while a `watch` session runs.

## A project to watch

The project in `~/lab/cw/web` serves a small site with nginx. The Dockerfile bakes the configuration, a version file and the site into the image:

```console runnable
$ find . -type f | sort
./Dockerfile
./compose.yaml
./nginx.conf
./site/index.html
./version.txt
$ cat Dockerfile
FROM nginx:alpine
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY version.txt /usr/share/nginx/html/version.txt
COPY site /usr/share/nginx/html
$ cat nginx.conf
server {
    listen 80;
    root /usr/share/nginx/html;
    add_header X-Mode one;
}
```

`add_header X-Mode one;` puts a header in every response, so you can see which configuration nginx is running. The Compose file has three watch rules, one per kind of file:

```console runnable
$ cat compose.yaml
name: cw
services:
  web:
    build: .
    ports: ["8080:80"]
    develop:
      watch:
        - action: sync
          path: ./site
          target: /usr/share/nginx/html
          ignore: ["*.tmp", "drafts/"]
        - action: sync+exec
          path: ./nginx.conf
          target: /etc/nginx/conf.d/default.conf
          exec:
            command: nginx -s reload
        - action: rebuild
          path: version.txt
```

`develop.watch` is a list of rules. Every rule has an `action` and a `path` on your machine; the other fields depend on the action:

- **Rule 1**, `sync`: a change under `./site` is copied into the running container, to the same place under `target`. `site/blog/post.html` goes to `/usr/share/nginx/html/blog/post.html`. `ignore` lists patterns this rule skips.
- **Rule 2**, `sync+exec`: a change to `./nginx.conf` is copied to `target`, then `exec.command` runs in the container. `nginx -s reload` tells the running nginx to read its configuration again.
- **Rule 3**, `rebuild`: a change to `version.txt` builds the image again and replaces the container. It has no `target`; the reference says (from the reference) "`target` attribute only applies when `action` is configured for `sync`" (meaning the sync actions).

The reference also gives each action's minimum Compose version: `develop` itself 2.22.0, `sync+restart` 2.23.0, `restart` and `sync+exec` 2.32.0. `docker compose config` shows the rules the way Compose uses them:

```console runnable
$ docker compose config | sed -n "/develop:/,/networks:/p"
    develop:
      watch:
        - path: /home/learner/lab/cw/web/site
          action: sync
          target: /usr/share/nginx/html
          ignore:
            - '*.tmp'
            - drafts/
        - path: /home/learner/lab/cw/web/nginx.conf
          action: sync+exec
          target: /etc/nginx/conf.d/default.conf
          exec:
            command:
              - nginx
              - -s
              - reload
        - path: /home/learner/lab/cw/web/version.txt
          action: rebuild
    networks:
```

Two things changed. The paths are absolute: "All paths are relative to the project directory, apart from ignore file patterns" (from the docs), and Compose resolves them when it loads the file. And the exec command became a list of three words. Compose splits a string command into words like a shell would, but no shell runs it, so pipes, `&&` and `$VARIABLE` in a command need `sh -c '…'` (you will see one below).

## Starting watch

`docker compose watch` stays in the foreground until you stop it. To keep the terminal, run it in the background with its output in a file:

```console runnable
$ docker compose watch > watch.log 2>&1 &
```

Before watching, it does what `up` does: builds the image, creates the network and the container and starts it. The capture waited until `Watch enabled` appeared in the log. The first `grep` hides BuildKit's build steps (lines starting with `#`, shown later) and the second hides empty lines:

```console runnable
$ grep -v "^#" watch.log | grep -v "^$"
 Image cw-web Building
 Image cw-web Built
 Network cw_default Creating
 Network cw_default Creating
 Network cw_default Created
 Network cw_default Created
 Container cw-web-1 Creating
 Container cw-web-1 Created
 Container cw-web-1 Starting
 Container cw-web-1 Started
Watch enabled
```

For a service with both `build` and `develop`, watch sets `pull_policy: build` before this first `up`, so the image is always built, never pulled (from the source). `Watch enabled` means the file watcher runs. On Linux it uses inotify; if the kernel runs out of inotify instances, Compose says so (from the source): "hit OS limits creating a watcher.\nRun 'sysctl fs.inotify.max_user_instances' to check your inotify limits."

Two processes run it:

```console runnable
$ ps -eo pid,ppid,args | grep "[c]ompose watch"
16303     1 docker compose watch
16322 16303 /usr/libexec/docker/cli-plugins/docker-compose compose watch
```

`docker compose watch` is the Docker CLI. Compose is a CLI plugin, and the CLI runs the plugin binary `/usr/libexec/docker/cli-plugins/docker-compose` as its child, which does the work. The CLI's parent is PID 1 because the shell that started it in the background has exited.

Watch also takes a lock, so that two sessions do not act on the same project at once. The lock is a file named after the project, holding the plugin's PID. `XDG_RUNTIME_DIR` is not set on your node, so the file is in `~/.docker/docker-compose/`. It has no newline at the end, hence the `echo`:

```console runnable
$ ls -l ~/.docker/docker-compose/; cat ~/.docker/docker-compose/cw.pid; echo
total 4
-rw-r--r-- 1 learner learner 5 Sep 30 13:38 cw.pid
16322
```

A second watch of the same project stops right away:

```console runnable
$ docker compose watch
cannot take exclusive lock for project "cw": process with PID 16322 is still running
```

## Sync: what a change does

The site says `hello v1`. Change it and measure how long until nginx serves the new file. `$EPOCHREALTIME` is bash's clock in microseconds, and the loop asks nginx every 20 ms:

```console runnable
$ curl -s localhost:8080/
hello v1
$ t0=$EPOCHREALTIME; echo "hello v2" > site/index.html; until [ "$(curl -s localhost:8080/)" = "hello v2" ]; do sleep 0.02; done; awk -v a=$t0 -v b=$EPOCHREALTIME "BEGIN { printf \"served after %.2f s\n\", b - a }"
served after 0.52 s
$ tail -n 1 watch.log
Syncing service "web" after 1 changes were detected
```

Most of the half second is waiting on purpose. Compose collects changes until none has arrived for 500 ms, then handles them together as one **batch** (from the source, `pkg/watch/debounce.go`):

```go
const QuietPeriod = 500 * time.Millisecond
```

The log line is all a sync prints: the service and the number of changes in the batch. Compare the file in the container with the one on your node:

```console runnable
$ docker compose exec web ls -ln --full-time /usr/share/nginx/html
total 12
-rw-r--r--    1 0        0              497 2026-09-15 14:18:52 +0000 50x.html
-rw-r--r--    1 1000     1000             9 2026-09-30 13:38:49 +0000 index.html
-rw-r--r--    1 0        0                4 2026-09-30 13:16:19 +0000 version.txt
$ ls -ln --full-time site/index.html
-rw-r--r-- 1 1000 1000 9 2026-09-30 13:38:49.114169013 +0000 site/index.html
```

`index.html` in the container has the same size and the same modification time as yours, to the second (GNU `ls` on your node also prints the nanoseconds; BusyBox `ls` in the container stops at seconds). (`version.txt` shows 13:16:19 because an earlier run of this capture built the same content; BuildKit reused that cached `COPY` layer, times and all. `50x.html` comes from the nginx image.)

The times match because of how the copy works. For each container of the service, Compose's syncer packs the changed files in a tar archive and sends it through the Engine's archive API, the same endpoint `docker cp` uses, to be unpacked at `/`. A tar entry carries its file's time, so the time survives. It also passes `CopyUIDGID: true` (from the source, `pkg/compose/watch.go`):

```go
	_, err := t.s.apiClient().CopyToContainer(ctx, id, client.CopyToContainerOptions{
		DestinationPath: "/",
		Content:         archive,
		CopyUIDGID:      true,
	})
```

With it, the Engine gives the new files to the container's user when the image sets one. This image sets none, so the files keep the IDs they have on your node: the learner's, `1000 1000`. A later section shows a container with a user.

A new directory with a file in it is two changes, the directory and the file:

```console runnable
$ mkdir site/blog && echo post > site/blog/post.html && sleep 2 && docker compose exec web ls -ln /usr/share/nginx/html/blog && tail -n 1 watch.log
total 4
-rw-r--r--    1 1000     1000             5 Sep 30 13:38 post.html
Syncing service "web" after 2 changes were detected
```

A deleted file cannot be copied. Save the time first, to read the Engine's events afterwards:

```bash runnable
date +%s > ~/cw-t
```

```console runnable
$ rm site/blog/post.html && sleep 2 && docker compose exec web ls /usr/share/nginx/html/blog && tail -n 1 watch.log
Syncing service "web" after 1 changes were detected
$ docker events --since $(cat ~/cw-t) --until $(date +%s) --format "{{.Action}}" | grep -v "ls /usr"
exec_create: ls -ln /usr/share/nginx/html/blog
exec_start: ls -ln /usr/share/nginx/html/blog
exec_die
exec_create: rm -rf /usr/share/nginx/html/blog/post.html
exec_start: rm -rf /usr/share/nginx/html/blog/post.html
exec_die
extract-to-dir
```

The `ls` printed nothing: `blog` is empty in the container. The first three events are the `ls -ln` of the previous step, which ran in the same second (the `grep -v` only removes this step's own `ls /usr…`). Then comes the delete: Compose ran `rm -rf /usr/share/nginx/html/blog/post.html` **inside the container** with an exec, then sent an archive anyway (`extract-to-dir`), empty this time. The syncer checks each changed path on your machine; a path that still exists is copied, and one that is gone becomes an argument of `rm` (from the source, `internal/sync/tar.go`):

```go
		deleteCmd = append([]string{"rm", "-rf"}, pathsToDelete...)
```

So `rm` is the one program a sync runs in your container, and only for deletes. The docs list different prerequisites (from the docs): "Make sure your service image contains the following binaries:" `stat`, `mkdir` and `rmdir`. Compose v5.5.1 runs none of them; a later section syncs into an image without `rm` and shows what breaks.

## What a rule ignores

A rule skips a changed path if it matches the rule's `ignore`, the build context's `.dockerignore`, a built-in list of editor files, or a built-in `.git` rule. Create eight paths at once, some meant to be skipped:

```console runnable
$ echo x > site/a.tmp; mkdir -p site/drafts site/sub site/.git; echo d > site/drafts/d.html; echo y > site/sub/y.tmp; echo s > site/.index.html.swp; echo b > site/index.html~; echo v > site/4913; echo g > site/.git/HEAD; sleep 2
$ tail -n 1 watch.log
Syncing service "web" after 4 changes were detected
$ docker compose exec web find /usr/share/nginx/html -newer /usr/share/nginx/html/50x.html | sort
/usr/share/nginx/html
/usr/share/nginx/html/.git
/usr/share/nginx/html/.git/HEAD
/usr/share/nginx/html/blog
/usr/share/nginx/html/index.html
/usr/share/nginx/html/sub
/usr/share/nginx/html/sub/y.tmp
/usr/share/nginx/html/version.txt
```

`-newer 50x.html` lists what is newer than the image's own files: the web root itself, `index.html` and `blog` from the steps before, and `version.txt`, which has its time from your machine. The four changes were `sub`, `sub/y.tmp`, `.git` and `.git/HEAD`. Note that `sub`, `drafts` and `.git` are new directories:

| Path | Synced? | Why |
| --- | --- | --- |
| `site/a.tmp` | no | the rule's `*.tmp` |
| `site/drafts/`, `site/drafts/d.html` | no | the rule's `drafts/` matches the directory, and a path is ignored when its parent is |
| `site/sub/y.tmp` | **yes** | see below |
| `site/.index.html.swp`, `site/index.html~`, `site/4913` | no | the built-in editor list |
| `site/.git/`, `site/.git/HEAD` | **yes** | see below |

**The editor list** is built in (from the source, `pkg/watch/ephemeral.go`): JetBrains' `**/*___jb_old___`, `**/*___jb_tmp___` and `**/.idea/**`; Emacs' `**/.#*` and `**/#*#`; Vim's `**/4913`, `**/*~`, `**/.*.swp`, `**/.*.swx`, `**/.*.swo` and `**/.*.swn`; Kate's `**/.*.kate-swp`; and Go's `**/*-go-tmp-umask`. Vim writes `4913` to test whether it may create files in a directory.

Two different things let `sub/y.tmp` and `.git/HEAD` through. To separate them, the project `pat` in `~/lab/cw4` has the same `*.tmp` rule, and `site/sub` and `site/.git` exist before watch starts:

```console runnable
$ cat compose.yaml; find site | sort
name: pat
services:
  web:
    build: .
    develop:
      watch:
        - action: sync
          path: ./site
          target: /usr/share/nginx/html
          ignore: ["*.tmp"]
site
site/.git
site/sub
$ docker compose up -d 2>&1 | tail -n 1; docker compose watch --no-up > watch.log 2>&1 &
 Container pat-web-1 Started
$ echo y > site/sub/y.tmp; echo g > site/.git/HEAD; sleep 3; tail -n 1 watch.log; docker compose exec web find /usr/share/nginx/html/sub /usr/share/nginx/html/.git
Syncing service "web" after 2 changes were detected
/usr/share/nginx/html/sub
/usr/share/nginx/html/sub/y.tmp
/usr/share/nginx/html/.git
/usr/share/nginx/html/.git/HEAD
```

Both synced again, in directories that already existed.

**`*.tmp` matches only at the top of `site`.** "The `ignore` patterns are relative to the `path` defined in the current `watch` action" (from the docs). Compose makes each pattern absolute by putting the rule's path in front, so `*.tmp` became `~/lab/cw4/site/*.tmp`, and `*` never matches across a `/`. To skip `.tmp` files at any depth, write `**/*.tmp`; `**` "matches an arbitrary number of nested folders" (from the reference), including none.

**The built-in `.git` rule matches only `/.git`.** The docs say "`.git` directories are ignored automatically" (from the docs), but the rule is anchored at the root of the file system (from the source):

```go
	dotGitIgnore, err := watch.NewDockerPatternMatcher("/", []string{".git/"})
```

A `.git` inside a watched path goes into the container like any other directory. Add both fixes to the rule and watch again:

```console runnable
$ grep ignore compose.yaml; docker compose watch --no-up > watch.log 2>&1 &
          ignore: ["**/*.tmp", "**/.git/"]
$ echo y2 > site/sub/y2.tmp; echo g2 > site/.git/ORIG_HEAD; echo top > site/top.tmp; sleep 3; cat watch.log; docker compose exec web find /usr/share/nginx/html/sub /usr/share/nginx/html/.git
Watch enabled
/usr/share/nginx/html/sub
/usr/share/nginx/html/sub/y.tmp
/usr/share/nginx/html/.git
/usr/share/nginx/html/.git/HEAD
```

No sync at all: `**/*.tmp` skipped the nested file and the one at the top, and `**/.git/` skipped the file in `.git` (the files listed are the ones from before).

**A new directory is copied whole.** Now create a directory with a `.tmp` file and a `.git` in it, in one go:

```console runnable
$ mkdir site/new && echo t > site/new/x.tmp && echo p > site/new/page.html && mkdir site/new/.git && echo g > site/new/.git/HEAD; sleep 3; tail -n 1 watch.log; docker compose exec web find /usr/share/nginx/html/new | sort
Syncing service "web" after 2 changes were detected
/usr/share/nginx/html/new
/usr/share/nginx/html/new/.git
/usr/share/nginx/html/new/.git/HEAD
/usr/share/nginx/html/new/page.html
/usr/share/nginx/html/new/x.tmp
```

Everything arrived, `x.tmp` and `.git` included. The patterns filter change events, one path at a time: the events for `x.tmp` and `.git` were ignored, but the event for the directory `new` was not, and the syncer copies a directory with all it contains (from the source, `internal/sync/tar.go`: "writes the given source path into tarWriter at the given dest (recursively for directories)"). Once the directory exists, the patterns work for new files in it:

```console runnable
$ echo t2 > site/new/x2.tmp; sleep 3; grep -c Syncing watch.log; docker compose exec web ls /usr/share/nginx/html/new
1
page.html
x.tmp
```

Still one sync in this session, and no `x2.tmp`. This is also what happened in the first test: `sub` and `.git` were new directories. To keep something out of the container even when its directory is new, ignore the directory itself, as `drafts/` did, or the way the docs ignore `node_modules/`.

## Batches

Five saves 0.2 s apart are one batch, because no gap reaches 500 ms. Three saves 0.8 s apart are three batches:

```console runnable
$ for i in 1 2 3 4 5; do echo $i > site/burst$i.html; sleep 0.2; done; sleep 2; tail -n 1 watch.log
Syncing service "web" after 5 changes were detected
$ for i in 1 2 3; do echo $i > site/slow$i.html; sleep 0.8; done; sleep 2; tail -n 3 watch.log
Syncing service "web" after 1 changes were detected
Syncing service "web" after 1 changes were detected
Syncing service "web" after 1 changes were detected
```

Every new event restarts the 500 ms timer, and the same event twice in a batch counts once. A branch switch or a code generator changes many files at once:

```console runnable
$ mkdir site/many && for i in $(seq 1 1200); do echo $i > site/many/f$i.html; done; sleep 4; tail -n 3 watch.log | cut -c1-150
time="2026-09-30T13:39:04Z" level=warning msg="Very large batch of file changes detected: 1201 files. This may impact performance."
Large batch of file changes detected. If you just switched branches, this is expected.
Syncing service "web" after 1201 changes were detected
$ docker compose exec web sh -c "ls /usr/share/nginx/html/many | wc -l"
1200
```

Above 1,000 changes, Compose warns twice, once as a log message and once in its output, then syncs everything: 1,201 changes (the directory and 1,200 files) arrived in one archive. Clean up:

```console runnable
$ rm -r site/many site/burst* site/slow* site/sub site/.git site/drafts site/a.tmp site/.index.html.swp site/index.html~ site/4913; sleep 3; tail -n 1 watch.log
Syncing service "web" after 1213 changes were detected
```

1,213 is 1,201 for `many`, 5 bursts, 3 slow files, `sub` and `sub/y.tmp`, and `.git` and `.git/HEAD`. The ignored paths were not counted; they did not exist in the container anyway. In the source, one batch makes one `rm -rf` per container, with every deleted path as an argument.

## Sync and exec

The configuration rule copies `nginx.conf` and then runs `nginx -s reload`:

```console runnable
$ curl -sI localhost:8080/ | grep X-Mode
X-Mode: one
$ sed -i "s/X-Mode one/X-Mode two/" nginx.conf && sleep 3 && curl -sI localhost:8080/ | grep X-Mode && tail -n 2 watch.log
X-Mode: two
Syncing service "web" after 1 changes were detected
2026/09/30 13:39:11 [notice] 77#77: signal process started
```

The second log line is not from Compose: it is what `nginx -s reload` itself printed. The command's output goes into watch's output. Compose runs the command after the sync, in every container of the service.

Now save a broken configuration, with the `;` after the header removed. Save the time again first:

```bash runnable
date +%s > ~/cw-t
```

```console runnable
$ sed -i "s/X-Mode two;/X-Mode three/" nginx.conf && sleep 3 && curl -sI localhost:8080/ | grep X-Mode && tail -n 4 watch.log
X-Mode: two
Syncing service "web" after 1 changes were detected
2026/09/30 13:39:14 [emerg] 87#87: unexpected "}" in /etc/nginx/conf.d/default.conf:5
nginx: [emerg] unexpected "}" in /etc/nginx/conf.d/default.conf:5
time="2026-09-30T13:39:14Z" level=warning msg="Error handling changed files: "
$ docker events --since $(cat ~/cw-t) --until $(date +%s) --filter event=exec_die --format "{{.Action}} exitCode={{.Actor.Attributes.exitCode}}"
exec_die exitCode=1
$ docker compose exec web cat /etc/nginx/conf.d/default.conf
server {
    listen 80;
    root /usr/share/nginx/html;
    add_header X-Mode three
}
```

`nginx -s reload` checked the new file, refused it and exited with 1, and nginx kept serving `two` from the configuration it had loaded. Compose reports the failure with an empty message: `Error handling changed files: ` and nothing after it. The exit code is only in the Engine's `exec_die` event. And the broken file **is** in the container: the sync happened before the command. A restart of this container now would fail. Fix the file:

```console runnable
$ sed -i "s/X-Mode three/X-Mode three;/" nginx.conf && sleep 3 && curl -sI localhost:8080/ | grep X-Mode && tail -n 2 watch.log
X-Mode: three
Syncing service "web" after 1 changes were detected
2026/09/30 13:39:17 [notice] 99#99: signal process started
```

## Rebuild

Note the container and the image before changing `version.txt`, and save the image ID to a file. Also save the log's current length, to read only the new lines afterwards:

```console runnable
$ docker compose ps --format "{{.Name}} {{.ID}} {{.Image}}"; docker image inspect -f "{{.Id}}" cw-web | tee ~/cw-old
cw-web-1 470b90ae709a cw-web
sha256:5f52385bed5ea597ae770accc83b04379438057a819a6c0c29b2141e44e034ca
```

```bash runnable
lines=$(wc -l < watch.log)
echo $lines > ~/cw-lines
```

```console runnable
$ echo 2.0 > version.txt
```

The capture waited for `Container cw-web-1 Started` in the log:

```console runnable
$ tail -n +$(cat ~/cw-lines) watch.log | grep -v "^#" | grep -v "^$"
2026/09/30 13:39:17 [notice] 99#99: signal process started
Rebuilding service(s) ["web"] after changes were detected...
 Image cw-web Building
 Image cw-web Built
service(s) ["web"] successfully built
 Container cw-web-1 Recreate
 Container cw-web-1 Recreated
 Container cw-web-1 Starting
 Container cw-web-1 Started
```

The first line is the last line of the previous step. Then the rebuild: Compose builds the image and replaces the container: `Recreate`, `Recreated`, then the new one starts. Between `Building` and `Built`, BuildKit's own step lines went into the log, because a rebuild always uses the plain progress output (from the source, `buildOpts.Progress = string(progressui.PlainMode)`). The last of them:

```console runnable
$ tail -n +$(cat ~/cw-lines) watch.log | grep "^#" | tail -n 5
#10 unpacking to docker.io/library/cw-web:latest
#10 unpacking to docker.io/library/cw-web:latest 0.0s done
#10 DONE 0.0s
#11 resolving provenance for metadata file
#11 DONE 0.0s
```

The docs say a rebuild behaves (from the docs) "the same as running `docker compose up --build <svc>`". Close, with one difference in the source: it builds only the services whose rule fired, never their dependencies ("Restrict the build to ONLY the watched services, not any of their dependencies", from the source). The site shows both changes:

```console runnable
$ curl -s localhost:8080/version.txt; curl -s localhost:8080/
2.0
hello v2
$ docker compose ps --format "{{.Name}} {{.ID}} {{.Image}}"; docker image inspect -f "{{.Id}}" cw-web
cw-web-1 38bc420b3e6c cw-web
sha256:72b32a656c221f2bdf098b77b8cdb7738527618eeafb41736a42222cb2709dfb
```

A new container, `38bc420b3e6c`, from a new image. `hello v2` is there because the Dockerfile copies `site/` and your `site/index.html` says `hello v2`. Anything that was only synced into the old container, and not in the build context, is gone now.

The docs warn about old images (from the docs): "When a service is rebuilt, the previous image version becomes dangling. By default, Compose removes these superseded dangling images after each rebuild". Look for dangling images, and for the old image:

```console runnable
$ docker images --filter dangling=true --format "{{.ID}}" | wc -l
0
$ docker image inspect "$(cat ~/cw-old)"
[]
Error response from daemon: No such image: sha256:5f52385bed5ea597ae770accc83b04379438057a819a6c0c29b2141e44e034ca
```

None, and the old image is gone (`[]` is inspect's empty result list before the error). Your node's Engine uses the containerd image store, and there the old image was gone after the rebuild whether or not Compose pruned: the next section rebuilds with `--prune=false` and finds the same. So nothing is left to dangle. The docs describe the classic `overlay2` storage, where an image that loses its tag stays as `<none>` until something removes it, which is what `--prune` (on by default) does.

## Stopping watch

Stop watch with a signal to the PID in the lock file:

```console runnable
$ kill $(cat ~/.docker/docker-compose/cw.pid); sleep 2; tail -n 2 watch.log; ps -eo pid,args | grep "[c]ompose watch"; ls ~/.docker/docker-compose/
 Container cw-web-1 Started

cw.pid
$ docker compose ps --format "{{.Name}} {{.Status}}"
cw-web-1 Up 3 seconds
```

Watch printed no message when it stopped, both processes are gone, and the container **keeps running**. The lock file is still there with the dead PID. That does not block the next session, because the lock only refuses when the PID in the file still runs. Start one without `up` (`--no-up`) and without pruning:

```console runnable
$ docker compose watch --no-up --prune=false > watch2.log 2>&1 &
$ cat watch2.log
Watch enabled
$ echo 3.0 > version.txt
```

After the rebuild:

```console runnable
$ docker images -a --format "{{.ID}} {{.Repository}}:{{.Tag}}" | grep -v -e alpine -e nginx
6d30743a8193 cw-web:latest
fd7dc98638c8 busybox:latest
$ kill $(cat ~/.docker/docker-compose/cw.pid)
```

One `cw-web`, even though nothing pruned. (`busybox` is an image this node pulled for later examples in this lesson.)

## A service with only an image

The docs say (from the docs): "It doesn't track changes for services that rely on pre-built images specified by the `image` attribute." Try it with a service that runs `nginx:alpine` as it is:

```console runnable
$ cat compose.yaml
name: stock
services:
  static:
    image: nginx:alpine
    ports: ["8081:80"]
    develop:
      watch:
        - action: sync
          path: ./site
          target: /usr/share/nginx/html
$ docker compose watch > watch.log 2>&1 &
$ cat watch.log
 Network stock_default Creating
 Network stock_default Creating
 Network stock_default Created
 Network stock_default Created
 Container stock-static-1 Creating
 Container stock-static-1 Created
 Container stock-static-1 Starting
 Container stock-static-1 Started
Watch enabled
$ curl -s localhost:8081/ | grep -o "<title>.*</title>"
<title>Welcome to nginx!</title>
$ echo "static v2" > site/index.html; sleep 2; curl -s localhost:8081/; tail -n 1 watch.log
static v2
Syncing service "static" after 1 changes were detected
$ kill $(cat ~/.docker/docker-compose/stock.pid)
```

Nothing was built, and the sync worked: nginx's own welcome page was replaced by your file. Sync, sync+exec, sync+restart and restart only need a container; rebuild needs something to build. With this `compose.yaml`:

```yaml
name: stock
services:
  static:
    image: nginx:alpine
    develop:
      watch:
        - action: rebuild
          path: ./site
```

```console runnable
$ docker compose watch --no-up
can't watch service "static" with action rebuild without a build context
```

And with no `develop` section at all (only `image: nginx:alpine`):

```console runnable
$ docker compose watch --no-up
none of the selected services is configured for watch, consider setting a 'develop' section
```

`up --watch` cannot run detached:

```console runnable
$ docker compose up --watch -d
--detach cannot be combined with --abort-on-container-exit, --abort-on-container-failure, --attach, --attach-dependencies or --watch
```

## Rules that fail late or never fire

**An exec without a command.** The reference says `command` "is required" (from the reference), but nothing checks it when watch starts. This rule has no `exec` at all:

```yaml
name: stock
services:
  static:
    image: nginx:alpine
    develop:
      watch:
        - action: sync+exec
          path: ./site
          target: /usr/share/nginx/html
```

With the container started by `docker compose up -d`:

```console runnable
$ docker compose watch --no-up > watch.log 2>&1 &
$ echo "static v2" > site/index.html; sleep 3; cat watch.log | cut -c1-200; docker compose exec static cat /usr/share/nginx/html/index.html
Watch enabled
Syncing service "static" after 1 changes were detected
time="2026-09-30T13:39:31Z" level=warning msg="Error handling changed files: Error response from daemon: No exec command specified"
static v2
$ kill $(cat ~/.docker/docker-compose/stock.pid)
```

Watch started, the file was synced, and only then did the Engine refuse to create an exec with no command.

**A path that is also bind mounted.** Here `./site` is mounted into the container and watched:

```yaml
name: stock
services:
  static:
    image: nginx:alpine
    volumes:
      - ./site:/usr/share/nginx/html
    develop:
      watch:
        - action: sync
          path: ./site
          target: /usr/share/nginx/html
```

```console runnable
$ timeout 8 docker compose watch --no-up
time="2026-09-30T13:39:35Z" level=warning msg="path '/home/learner/lab/cw2/site' also declared by a bind mount volume, this path won't be monitored!\n"
none of the selected services is configured for watch, consider setting a 'develop' section
```

Compose dropped the rule with a warning (the `\n` is printed as two characters), and with its only rule gone the service had nothing to watch. The check covers `sync` and `sync+restart` (from the source). A bind mount already shows your files in the container, so a `restart` rule on the same path is the right tool when the process must restart to see a change.

**A glob as `path`, and a path that does not exist yet.** "Glob patterns aren't supported" (from the docs):

```console runnable
$ cat compose.yaml
name: stock
services:
  static:
    image: nginx:alpine
    ports: ["8081:80"]
    develop:
      watch:
        - action: sync
          path: ./site/*.html
          target: /usr/share/nginx/html
        - action: sync
          path: ./later
          target: /usr/share/nginx/html/later
```

With the container started by `docker compose up -d` again:

```console runnable
$ ls; docker compose watch --no-up > watch.log 2>&1 &
compose.yaml
site
up.log
$ cat watch.log
Watch enabled
$ echo "static v3" > site/index.html; sleep 2; curl -s localhost:8081/; tail -n 1 watch.log
<!DOCTYPE html>
<html>
<head>
<title>Welcome to nginx!</title>
<style>
html { color-scheme: light dark; }
body { width: 35em; margin: 0 auto;
font-family: Tahoma, Verdana, Arial, sans-serif; }
</style>
</head>
<body>
<h1>Welcome to nginx!</h1>
<p>If you see this page, nginx is successfully installed and working.
Further configuration is required for the web server, reverse proxy,
API gateway, load balancer, content cache, or other features.</p>

<p>For online documentation and support please refer to
<a href="https://nginx.org/">nginx.org</a>.<br/>
To engage with the community please visit
<a href="https://community.nginx.org/">community.nginx.org</a>.<br/>
For enterprise grade support, professional services, additional
security features and capabilities please refer to
<a href="https://f5.com/nginx">f5.com/nginx</a>.</p>

<p><em>Thank you for using nginx.</em></p>
</body>
</html>
Watch enabled
$ mkdir later && echo "made later" > later/new.html; sleep 2; curl -s localhost:8081/later/new.html; tail -n 1 watch.log
made later
Syncing service "static" after 1 changes were detected
$ kill $(cat ~/.docker/docker-compose/stock.pid)
```

`./site/*.html` is taken literally, as a file named `*.html`, so no change ever matches it, silently. `./later` did not exist when watch started; Compose watched its closest existing parent, the project directory, and the rule worked as soon as the directory appeared.

## up --watch

`docker compose up --watch` starts the project attached, like `up` without `-d`, and watches too. Back to the first `stock` file (image only, sync `./site`, port 8081). The capture removed `~/.docker/docker-compose` first, to see whether this command takes a lock. Its output uses colors even in a file, which the `sed` removes:

```console runnable
$ docker compose up --watch > up.log 2>&1 &
$ curl -s -o /dev/null localhost:8081/; echo "static v2" > site/index.html; sleep 2; curl -s -o /dev/null localhost:8081/; sleep 1; sed "s/\x1b\[[0-9;]*m//g" up.log | cut -c1-120
 Network stock_default Creating
 Network stock_default Creating
 Network stock_default Created
 Network stock_default Created
 Container stock-static-1 Creating
 Container stock-static-1 Created
        ⦿ Watch enabled
Attaching to static-1
 Container stock-static-1 Starting
static-1  | /docker-entrypoint.sh: /docker-entrypoint.d/ is not empty, will attempt to perform configuration
static-1  | /docker-entrypoint.sh: Looking for shell scripts in /docker-entrypoint.d/
static-1  | /docker-entrypoint.sh: Launching /docker-entrypoint.d/10-listen-on-ipv6-by-default.sh
 Container stock-static-1 Started
static-1  | 10-listen-on-ipv6-by-default.sh: info: Getting the checksum of /etc/nginx/conf.d/default.conf
static-1  | 10-listen-on-ipv6-by-default.sh: info: Enabled listen on IPv6 in /etc/nginx/conf.d/default.conf
static-1  | /docker-entrypoint.sh: Sourcing /docker-entrypoint.d/15-local-resolvers.envsh
static-1  | /docker-entrypoint.sh: Launching /docker-entrypoint.d/20-envsubst-on-templates.sh
static-1  | /docker-entrypoint.sh: Launching /docker-entrypoint.d/30-tune-worker-processes.sh
static-1  | /docker-entrypoint.sh: Configuration complete; ready for start up
static-1  | 2026/09/30 13:39:42 [notice] 1#1: using the "epoll" event method
static-1  | 2026/09/30 13:39:42 [notice] 1#1: nginx/1.31.6
static-1  | 2026/09/30 13:39:42 [notice] 1#1: built by gcc 15.2.0 (Alpine 15.2.0)
static-1  | 2026/09/30 13:39:42 [notice] 1#1: OS: Linux 6.12.76-linuxkit
static-1  | 2026/09/30 13:39:42 [notice] 1#1: getrlimit(RLIMIT_NOFILE): 1048576:1048576
static-1  | 2026/09/30 13:39:42 [notice] 1#1: start worker processes
static-1  | 2026/09/30 13:39:42 [notice] 1#1: start worker process 30
static-1  | 2026/09/30 13:39:42 [notice] 1#1: start worker process 31
static-1  | 2026/09/30 13:39:42 [notice] 1#1: start worker process 32
static-1  | 2026/09/30 13:39:42 [notice] 1#1: start worker process 33
static-1  | 172.18.0.1 - - [30/Sep/2026:13:39:44 +0000] "GET / HTTP/1.1" 200 896 "-" "curl/8.22.0" "-"
          ⦿ Syncing service "static" after 1 changes were detected
static-1  | 172.18.0.1 - - [30/Sep/2026:13:39:46 +0000] "GET / HTTP/1.1" 200 10 "-" "curl/8.22.0" "-"
```

Everything goes to one stream: Compose's progress, the container's log lines prefixed with `static-1  |`, and watch's lines marked with `⦿`. The two access-log lines are the two `curl`s, before the sync (896 bytes, nginx's page) and after it (10 bytes, `static v2` and a newline). The docs' reason to prefer the `watch` command (from the docs): "if you don't want to get the application logs mixed with the (re)build logs and filesystem sync events."

```console runnable
$ ps -eo pid,args | grep "[c]ompose up"; ls -A ~/.docker/docker-compose/ 2>&1
18334 docker compose up --watch
18353 /usr/libexec/docker/cli-plugins/docker-compose compose up --watch
ls: /home/learner/.docker/docker-compose/: No such file or directory
```

No lock file: only the `watch` command takes the lock (it is the one caller of `locker.NewPidfile` in the source), so nothing stops two `up --watch` sessions on the same project. Stop it the same way as watch. The `[c]` keeps `pgrep` from matching the shell that runs this very command line:

```console runnable
$ kill $(pgrep -f "[c]li-plugins/docker-compose compose up"); sleep 3; sed "s/\x1b\[[0-9;]*m//g" up.log | tail -n 4 | cut -c1-120; docker compose ps -a --format "{{.Name}} {{.Status}}"
 Compose Stopping Gracefully Stopping... press Ctrl+C again to force
 Container stock-static-1 Stopping
 Container stock-static-1 Stopped

stock-static-1 Exited (0) 2 seconds ago
```

`up --watch` treats the signal like Ctrl+C and **stops the containers**, as attached `up` does. `watch` left them running.

## Sync and restart, and restart alone

`sync+restart` copies the file, then restarts the service's containers; `restart` restarts them without copying anything. A new project, `rs`, bakes `nginx.conf` into the image like before:

```console runnable
$ cat compose.yaml
name: rs
services:
  web:
    build: .
    ports: ["8082:80"]
    develop:
      watch:
        - action: sync+restart
          path: ./nginx.conf
          target: /etc/nginx/conf.d/default.conf
        - action: restart
          path: ./restart.flag
$ docker compose watch > watch.log 2>&1 &
$ curl -sI localhost:8082/ | grep X-Mode; docker inspect -f "{{.State.StartedAt}} {{.RestartCount}}" rs-web-1
X-Mode: one
2026-09-30T13:36:00.457337805Z 0
$ sed -i "s/X-Mode one/X-Mode two/" nginx.conf; sleep 3; tail -n 4 watch.log
Syncing service "web" after 1 changes were detected
 Container rs-web-1 Restarting
 Container rs-web-1 Started
service(s) ["web"] restarted
$ curl -sI localhost:8082/ | grep X-Mode; docker inspect -f "{{.State.StartedAt}} {{.RestartCount}}" rs-web-1
X-Mode: two
2026-09-30T13:36:01.742650167Z 0
```

Sync, then `Restarting` and `Started` from the restart, then Compose's summary. `StartedAt` moved forward by the restart. `RestartCount` stays 0: it only counts restarts made by a restart policy (see [[engine-administration]]).

`restart.flag` does not exist. Like `./later` above, its rule watches the closest existing parent, and creating the file is a change:

```console runnable
$ ls restart.flag; touch restart.flag; sleep 3; tail -n 3 watch.log; docker inspect -f "{{.State.StartedAt}}" rs-web-1
ls: restart.flag: No such file or directory
 Container rs-web-1 Restarting
 Container rs-web-1 Started
service(s) ["web"] restarted
2026-09-30T13:36:04.77161846Z
```

A restart and no sync line. Now the same broken configuration as before:

```console runnable
$ sed -i "s/X-Mode two;/X-Mode three/" nginx.conf; sleep 3; tail -n 4 watch.log; docker compose ps -a --format "{{.Name}} {{.Status}}"
Syncing service "web" after 1 changes were detected
 Container rs-web-1 Restarting
 Container rs-web-1 Started
service(s) ["web"] restarted
rs-web-1 Exited (1) 2 seconds ago
$ docker compose logs web | tail -n 2
web-1  | 2026/09/30 13:36:07 [emerg] 1#1: unexpected "}" in /etc/nginx/conf.d/default.conf:5
web-1  | nginx: [emerg] unexpected "}" in /etc/nginx/conf.d/default.conf:5
```

Compose reported a successful restart, but nginx read the broken file at startup and exited with 1. With `sync+exec`, nginx refused the file and kept running; with `sync+restart`, the service is down until you fix it:

```console runnable
$ sed -i "s/X-Mode three/X-Mode three;/" nginx.conf; sleep 3; tail -n 4 watch.log; docker compose ps -a --format "{{.Name}} {{.Status}}"; curl -sI localhost:8082/ | grep X-Mode
Syncing service "web" after 1 changes were detected
 Container rs-web-1 Restarting
 Container rs-web-1 Started
service(s) ["web"] restarted
rs-web-1 Up 2 seconds
X-Mode: three
```

The sync worked on the stopped container (the archive API does not need it running) and the restart started it with the good file. Use `sync+restart` for programs that read their configuration only at startup, and `sync+exec` when the program can reload and check its configuration itself. The source restarts with `NoDeps: false`, so services that depend on the restarted one restart as well.

## include, .dockerignore and nested patterns

`include` is the opposite of `ignore`: "Only files that match these patterns will be considered when applying a watch rule" (from the reference). The `.dockerignore` of the service's build context applies as well. The project `inc` has two rules:

```console runnable
$ cat compose.yaml; cat .dockerignore
name: inc
services:
  web:
    build: .
    develop:
      watch:
        - action: sync
          path: ./site
          target: /usr/share/nginx/html
          include: ["*.html"]
        - action: sync
          path: ./assets
          target: /usr/share/nginx/html/assets
          ignore: ["**/*.tmp"]
assets/notes.md
**/*.log
$ docker compose watch > watch.log 2>&1 &
$ echo a > site/a.html; echo c > site/style.css; echo b > site/sub/b.html; echo j > assets/app.js; echo n > assets/notes.md; echo l > assets/debug.log; echo t > assets/deep/x.tmp; echo y > assets/deep/y.js; sleep 3; tail -n 2 watch.log
Watch enabled
Syncing service "web" after 3 changes were detected
$ docker compose exec web find /usr/share/nginx/html -newer /usr/share/nginx/html/50x.html -type f | sort
/usr/share/nginx/html/a.html
/usr/share/nginx/html/assets/app.js
/usr/share/nginx/html/assets/deep/y.js
```

Eight files, three synced:

| File | Synced? | Why |
| --- | --- | --- |
| `site/a.html` | yes | matches `include` |
| `site/style.css` | no | outside `include` |
| `site/sub/b.html` | **no** | `*.html` became `…/site/*.html` and does not reach into `sub` |
| `assets/app.js` | yes | nothing ignores it |
| `assets/notes.md` | no | `.dockerignore`: `assets/notes.md` |
| `assets/debug.log` | no | `.dockerignore`: `**/*.log` |
| `assets/deep/x.tmp` | no | the rule's `**/*.tmp`, at any depth |
| `assets/deep/y.js` | yes | nothing ignores it |

`include` patterns are anchored at the rule's path like `ignore` patterns. `.dockerignore` patterns are anchored at the build context, the way a build reads them, so `assets/notes.md` works although the rule's path is `./assets`. If the context has `<Dockerfile name>.dockerignore`, Compose reads that file instead, like the build does. Fix the `include`:

```console runnable
$ grep include compose.yaml; docker compose watch --no-up > watch.log 2>&1 &
          include: ["**/*.html"]
$ echo b2 > site/sub/b.html; echo a2 > site/a.html; sleep 3; tail -n 1 watch.log; docker compose exec web cat /usr/share/nginx/html/sub/b.html /usr/share/nginx/html/a.html
Syncing service "web" after 2 changes were detected
b2
a2
```

`**/*.html` matches `a.html` at the top as well. The reference's example rule `include: "*.go"` with `path: ./src` has the same problem: a change in a package under `src/` does not trigger it. The quotes are needed: in YAML, a value starting with `*` is an alias, so write `"*.go"` or `["**/*.html"]`.

## Several containers, and the exec options

With two containers of a service, a sync goes to each (up to 16 at a time, from the source) and so does the exec. `exec` has four more fields: `user`, `privileged`, `working_dir` and `environment`. Without them, the command runs like the service's main process. This project uses all but `privileged`:

```console runnable
$ cat compose.yaml
name: rep
services:
  web:
    build: .
    scale: 2
    develop:
      watch:
        - action: sync+exec
          path: ./site
          target: /usr/share/nginx/html
          exec:
            command: sh -c 'echo "ran in $$(hostname) as $$(id -un) in $$PWD with MODE=$$MODE"'
            user: nginx
            working_dir: /usr/share/nginx/html
            environment:
              MODE: dev
```

`$$` is how a Compose file writes a literal `$`: Compose interpolates `$VARIABLE` everywhere in the file, including commands. After interpolation the container's `sh` gets `$(hostname)`, `$(id -un)`, `$PWD` and `$MODE` and expands them itself.

```console runnable
$ docker compose watch > watch.log 2>&1 &
$ docker compose ps --format "{{.Name}} {{.ID}}"
rep-web-1 ecb5373a82b4
rep-web-2 50ad4b21d7ef
$ echo page > site/page.html; echo more > site/more.html; sleep 3; tail -n 3 watch.log
Syncing service "web" after 2 changes were detected
ran in 50ad4b21d7ef as nginx in /usr/share/nginx/html with MODE=dev
ran in ecb5373a82b4 as nginx in /usr/share/nginx/html with MODE=dev
$ docker compose exec --index 1 web cat /usr/share/nginx/html/page.html; docker compose exec --index 2 web cat /usr/share/nginx/html/page.html
page
page
```

One batch of two changes ran the command once per container, not once per file. The hostnames are the container IDs, and the command ran as `nginx`, in the web root, with `MODE=dev`. The two runs happen at the same time, so their order in the log changes from one batch to the next.

## Whose files, and when a delete fails

The docs' second prerequisite (from the docs): "`watch` also requires that the container's `USER` can write to the target path so it can update files." Test it with an image whose user is 1000 and whose `/app` belongs to root:

```console runnable
$ cat Dockerfile
FROM busybox
RUN mkdir /app
USER 1000
CMD ["sleep", "infinity"]
$ docker compose watch > watch.log 2>&1 &
$ echo a > src/a.txt; echo b > src/b.txt; sudo chown 1234:1234 src/b.txt; sleep 3; tail -n 1 watch.log; docker compose exec app sh -c "id; ls -ln /app"
Syncing service "app" after 2 changes were detected
uid=1000 gid=0(root) groups=0(root)
total 8
-rw-r--r--    1 1000     0                2 Sep 30 13:36 a.txt
-rw-r--r--    1 1000     0                2 Sep 30 13:36 b.txt
$ docker compose exec app sh -c "echo more >> /app/a.txt"
```

The copy worked, although user 1000 cannot write to `/app`: the Engine unpacked the archive as root. Both files belong to `1000 0`, the container's user (uid 1000 has no entry in `/etc/passwd`, so its group is 0). `b.txt`'s owner on your machine, 1234, did not matter; that is `CopyUIDGID`. The app can write its files. Now delete one:

```console runnable
$ rm src/a.txt; sleep 3; tail -n 3 watch.log | cat -v; docker compose exec app ls /app
Syncing service "app" after 1 changes were detected
^B^@^@^@^@^@^@1rm: can't remove '/app/a.txt': Permission denied
time="2026-09-30T13:36:28Z" level=warning msg="Error handling changed files: deleting paths in 0f659abefd08bd857bdca35049fcfe12dbe9643c777783d7e551ffde87108815: exit code 1"
a.txt
b.txt
```

`rm` ran as the container's user, 1000, and removing a file needs write permission on its directory, which is root's. The file stays in the container, and watch does not try again.

`cat -v` makes the 8 bytes before `rm:` visible. They are the Engine's stream header for an exec without a terminal: one byte for the stream (2, stderr), three zero bytes, and the length in four bytes, 0 0 0 49. Byte 49 is the character `1`, and `rm: can't remove '/app/a.txt': Permission denied` with its newline is 49 bytes. Compose copies the exec's raw stream into its output without decoding it (from the source, `io.Copy(t.s.stdout(), conn.Reader)`).

The fix is to give the directory to the user in the Dockerfile. Watch without `--no-up` builds the changed image and replaces the container:

```console runnable
$ cat Dockerfile; docker compose watch > watch.log 2>&1 &
FROM busybox
RUN mkdir /app && chown 1000:1000 /app
USER 1000
CMD ["sleep", "infinity"]
$ echo c > src/c.txt; sleep 3; rm src/c.txt; sleep 3; tail -n 2 watch.log; docker compose exec app ls -ln /app
Syncing service "app" after 1 changes were detected
Syncing service "app" after 1 changes were detected
total 0
```

Copied and deleted. The docs' `COPY --chown` gives the image's files to the user; the directory itself has to be the user's too, or deletes fail.

**An image without `rm`.** This one removes `rm` from busybox, which is what an image built `FROM scratch` or a distroless image looks like to watch:

```console runnable
$ cat Dockerfile
FROM busybox
RUN rm /bin/rm
CMD ["sleep", "infinity"]
$ docker compose watch > watch.log 2>&1 &
$ echo one > data/a.txt; sleep 3; tail -n 1 watch.log; docker compose exec app ls -l /data
Syncing service "app" after 1 changes were detected
total 4
-rw-r--r--    1 1000     1000             4 Sep 30 13:39 a.txt
$ rm data/a.txt; sleep 3; tail -n 2 watch.log | cat -v; docker compose exec app ls /data
^A^@^@^@^@^@^@yOCI runtime exec failed: exec failed: unable to start container process: exec: "rm": executable file not found in $PATH^M
time="2026-09-30T13:39:55Z" level=warning msg="Error handling changed files: deleting paths in 11a48c3b9ad6a560b45aa55bd5b99b6cba57299c2c87ccff285c594dde2fabd3: exit code 127"
a.txt
```

Copies work in any image. Deletes fail with exit code 127, command not found, and this time the header says stream 1 and `y`, byte 121, the length of the runtime's message including its `\r\n` (`^M` is the `\r`). So the real requirements are `rm` in the image and a user who can write the directories you delete from. `stat`, `mkdir` and `rmdir` are not needed.

## initial_sync

A sync only copies what changes while watch runs. Edits made while it was stopped stay out of the container until you touch those files again. `initial_sync: true` copies a rule's files when a watch session starts, "if containers for the service already exist" (from the reference). The project `init`:

```console runnable
$ cat compose.yaml
name: init
services:
  web:
    build: .
    develop:
      watch:
        - action: sync
          path: ./site
          target: /usr/share/nginx/html
          initial_sync: true
          ignore: ["*.tmp"]
        - action: sync+exec
          path: ./extra
          target: /usr/share/nginx/html/extra
          initial_sync: true
          exec:
            command: "true"
$ find site extra -type f | sort
extra/e.html
site/index.html
site/keep.html
site/sub/.git/HEAD
site/sub/compose.yaml
site/sub/page.html
site/sub/y.tmp
```

`keep.html` was given an old time on purpose:

```bash runnable
touch -d '2020-01-01 00:00:00' site/keep.html
```

Start the container, change `keep.html` inside it, then start watch without `up`:

```console runnable
$ docker compose up -d 2>&1 | tail -n 1
 Container init-web-1 Started
$ docker compose exec web sh -c "echo container edit > /usr/share/nginx/html/keep.html"
$ docker compose watch --no-up > watch.log 2>&1 &
$ cat watch.log; docker compose exec web sh -c "cd /usr/share/nginx/html && find . -newer 50x.html | sort; cat index.html keep.html"
Watch enabled
.
./index.html
./sub
./sub/page.html
host copy
host keep
$ docker compose exec web ls -l --full-time /usr/share/nginx/html/keep.html
-rw-r--r--    1 1000     1000            10 2020-01-01 00:00:00 +0000 /usr/share/nginx/html/keep.html
```

No log line for the initial sync, and more happened than the docs suggest:

- **It copies every file, without comparing.** `keep.html` in the container was newer and different; your older copy replaced it, 2020 time and all. The reference says Compose checks "that the files from the path attribute are in sync"; in the source it walks the directory and copies everything.
- **It matches patterns against file names only.** `sub/y.tmp` was skipped: the initial walk compares each file's base name with the patterns, so `*.tmp` works at every depth here, unlike for live changes. The same walk skips `.git` directories anywhere.
- **It skips Compose and Docker files by name.** `sub/compose.yaml` was not copied. The initial sync also ignores files called `Dockerfile`, the default Compose file names and the service's Dockerfile name, at any depth.
- **It does not run for sync+exec.** `extra/e.html` is missing. The docs say "When using a `sync+x` action" (from the docs), but the source only allows two actions:

```go
func isSync(trigger types.Trigger) bool {
	return trigger.Action == types.WatchActionSync || trigger.Action == types.WatchActionSyncRestart
}
```

For `sync+restart`, the initial sync only copies. The restart happens on the next change.

## --quiet, several actions in one batch, and choosing services

The project `q` has a `db` service without `develop` next to `web`:

```console runnable
$ cat compose.yaml
name: q
services:
  web:
    build: .
    ports: ["8083:80"]
    develop:
      watch:
        - action: sync
          path: ./site
          target: /usr/share/nginx/html
        - action: rebuild
          path: version.txt
  db:
    image: busybox
    command: sleep infinity
$ docker compose watch --quiet > watch.log 2>&1 &
$ cat watch.log
 Image q-web Building
 Image q-web Built
 Network q_default Creating
 Network q_default Creating
 Network q_default Created
 Network q_default Created
 Container q-web-1 Creating
 Container q-db-1 Creating
 Container q-web-1 Created
 Container q-db-1 Created
 Container q-db-1 Starting
 Container q-web-1 Starting
 Container q-db-1 Started
 Container q-web-1 Started
Watch enabled
```

`--quiet` ("hide build output", from the reference) removed BuildKit's `#` lines; Compose's own `Image q-web Building` and `Built` stay. Change a rebuild file and a sync file in the same save, one batch:

```console runnable
$ echo 2.0 > version.txt; echo "q v2" > site/index.html
$ grep -c "^#" watch.log; sed -n "/Watch enabled/,\$p" watch.log
0
Watch enabled
Rebuilding service(s) ["web"] after changes were detected...
 Image q-web Building
 Image q-web Built
service(s) ["web"] successfully built
 Container q-db-1 Running
 Container q-web-1 Recreate
 Container q-web-1 Recreated
 Container q-web-1 Starting
 Container q-web-1 Started
Syncing service "web" after 1 changes were detected
$ curl -s localhost:8083/version.txt; curl -s localhost:8083/
2.0
q v2
```

No `#` lines in the whole log. In a batch, Compose rebuilds first, then syncs, then restarts, then runs the exec commands, each for the services whose rules fired. The sync came after the new container started, so `q v2` landed in the new container (this image does not contain `site/`). `db` was only checked (`Running`), not recreated.

`docker compose watch [SERVICE...]` limits watch to the services you name. A service without `develop` has nothing to watch:

```console runnable
$ kill $(cat ~/.docker/docker-compose/q.pid); docker compose watch db --no-up
none of the selected services is configured for watch, consider setting a 'develop' section
```

`--dry-run` is a Compose option for every command; with watch, it logs what it would do. Back in the image-without-`rm` project:

```console runnable
$ kill $(cat ~/.docker/docker-compose/bare.pid); docker compose --dry-run watch --no-up > dry.log 2>&1 &
$ echo two > data/b.txt; sleep 3; cat dry.log; docker compose exec app ls /data
Watch enabled
Syncing service "app" after 1 changes were detected
a.txt
```

It logged the sync and copied nothing.

The command's options, from the reference and as they behaved here:

| Option | Default | Reference | On your node |
| --- | --- | --- | --- |
| `--no-up` | off | "Do not build & start services before watching" | only `Watch enabled`; the containers must already exist |
| `--quiet` | off | "hide build output" | no BuildKit step lines, in the first build and in rebuilds |
| `--prune` | `true` | "Prune dangling images on rebuild" | nothing to prune with the containerd image store |
| `--dry-run` | off | "Execute command in dry run mode" | `Syncing …` logged, nothing copied |

## Five actions

```diagram compose-watch-actions
Each rule turns a file change into the cheapest action that makes the container current.
```

| Action | What a change does | Use it for |
| --- | --- | --- |
| `sync` | copies the file into the running containers (or `rm -rf` if it was deleted) | code a dev server reloads by itself, static files |
| `sync+exec` | copies it, then runs `exec.command` in each container | a server that reloads on a command, such as `nginx -s reload` |
| `sync+restart` | copies it, then restarts the containers | configuration read once at startup |
| `restart` | restarts the containers, copying nothing | a file the container already sees through a bind mount, or a trigger file |
| `rebuild` | builds the image and recreates the containers | dependency manifests, the Dockerfile, anything compiled into the image |

Only `rebuild` needs `build:`; the others work on a service that runs any image. A sync is not the same as a rebuild: the files the container gets this way are not in the image. When you are done, build once more so the image matches what you tested.

## Practice

```quiz
id: pick-action
question: "An nginx container serves static files, and you also edit its `nginx.conf`. nginx reloads its configuration on `nginx -s reload` without dropping connections. Which action fits the rule for `nginx.conf`?"
options:
  - text: "`sync+exec` with `exec.command: nginx -s reload`"
    correct: true
  - text: "`sync`"
    why: The new file would be in the container, but nginx would keep running the old configuration.
  - text: "`sync+restart`"
    why: "It works for a good file, but a broken one stops nginx until you fix it; the reload refuses a broken file and keeps nginx running."
  - text: "`restart` without sync"
    why: Nothing copies the new file into the container, so the restart loads the old one.
explain: "`sync+exec` copies the file, and `nginx -s reload` checks it before nginx switches to it."
```

```quiz
id: nested-ignore
question: "A sync rule has `path: ./site` and `ignore: [\"*.tmp\"]`. The directory `site/js` already exists. Your editor writes `site/a.tmp` and `site/js/b.tmp`. Which reach the container?"
options:
  - text: "Only `site/js/b.tmp`"
    correct: true
  - text: Neither
    why: "The pattern becomes `<path>/*.tmp`, and `*` does not match across `/`."
  - text: Both
    why: "`site/a.tmp` matches `*.tmp` at the top of the path."
  - text: "Only `site/a.tmp`"
    why: It is the one the pattern matches, so it is the one skipped.
explain: "Patterns are anchored at the rule's path. Write `**/*.tmp` to skip them at any depth. And if `js` were new, it would be copied whole, `.tmp` files included, whatever the pattern."
```

```quiz
id: synced-owner
question: "The container runs as `USER 1000`. A file owned by uid 1234 on your machine is synced into it. Who owns it in the container?"
options:
  - text: uid 1000, the container's user
    correct: true
  - text: uid 1234, as on your machine
    why: "Compose copies with `CopyUIDGID`, which gives new files to the container's user."
  - text: root, because the Engine writes the files
    why: The Engine writes them as root, then gives them to the container's user.
  - text: Nobody; the sync fails because user 1000 cannot write
    why: The copy goes through the Engine and works even into a directory owned by root.
explain: Copies work regardless of the user. Deletes are the part that needs permissions.
```

```quiz
id: delete-fails
question: "Copies into the container work, but files you delete on your machine stay in it, and the log shows `Error handling changed files: deleting paths in … exit code 1`. What is the likely cause?"
options:
  - text: "The container's user cannot write to the directory, so its `rm -rf` fails"
    correct: true
  - text: "The image has no `stat`"
    why: "Compose v5.5.1 never runs `stat` in the container."
  - text: The file was ignored
    why: An ignored file produces no sync line and no error.
  - text: The container is stopped
    why: "Then the error would say the container is not running."
explain: "Deletes are `rm -rf` run in the container as its user. A missing `rm` gives exit code 127 instead."
```

```quiz
id: initial-sync-exec
question: "A rule has `action: sync+exec` and `initial_sync: true`. You edited its files while watch was stopped. What happens when you start `docker compose watch --no-up`?"
options:
  - text: Nothing is copied until you change a file again
    correct: true
  - text: The files are copied, then the command runs
    why: Compose's initial sync only runs for `sync` and `sync+restart`.
  - text: The files are copied without running the command
    why: That is what happens with `sync+restart`.
  - text: Watch refuses to start
    why: The field is accepted; it does nothing for this action.
explain: The docs say `sync+x`, but the source's `isSync` only includes `sync` and `sync+restart`.
```

```quiz
id: stop-watch
question: "You stop a `docker compose watch` session with `kill`, and in another project an `up --watch` session the same way. What happens to their containers?"
options:
  - text: "watch's keep running; up --watch's stop"
    correct: true
  - text: Both keep running
    why: "`up --watch` is attached like `up`, and stops its containers on a signal."
  - text: Both stop
    why: The watch command only watches; the containers it started keep running.
  - text: Both are removed
    why: Neither removes containers; that is `down`.
explain: The watch command also leaves its lock file behind, which does not block the next session.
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

```command
id: watch-api-quiet
question: "The project already runs. Watch only its `api` service, without building or starting anything first and without BuildKit's step output, in the foreground."
accept:
  - docker compose watch --no-up --quiet api
  - docker compose watch --quiet --no-up api
  - docker compose watch api --no-up --quiet
pattern: '^docker compose watch(?=(\s+\S+)*\s+--no-up(\s|$))(?=(\s+\S+)*\s+--quiet(\s|$))(?=(\s+\S+)*\s+api(\s|$))(\s+(--no-up|--quiet|api)){3}$'
placeholder: docker compose watch …
```

```task
id: live-site
title: Edit, and see it live
goal: |
  `~/lab/cid/live` builds **web** from its Dockerfile, which copies `version.txt` and the `site` folder into nginx's web root, and publishes it on port **8140**. Add watch rules so that a change under `site/` is copied to `/usr/share/nginx/html` without a rebuild, and a change to `version.txt` rebuilds the image. Start the project and leave `docker compose watch` running in the background.
hints:
  - "`sync` for `./site` with `target: /usr/share/nginx/html`, and `rebuild` for `version.txt`."
  - "`docker compose up -d --build`, then `docker compose watch --no-up > watch.log 2>&1 &`."
setup: |
  pkill -f '[c]ompose watch' 2>/dev/null
  docker compose -p live down >/dev/null 2>&1
  rm -rf /home/learner/lab/cid/live && mkdir -p /home/learner/lab/cid/live/site && cd /home/learner/lab/cid/live
  echo 'live site' > site/index.html
  echo '1.0' > version.txt
  printf 'FROM nginx:alpine\nCOPY version.txt /usr/share/nginx/html/version.txt\nCOPY site /usr/share/nginx/html\n' > Dockerfile
  printf 'name: live\nservices:\n  web:\n    build: .\n    ports: ["8140:80"]\n' > compose.yaml
checks:
  - name: web has a sync rule for site and a rebuild rule for version.txt
    run: cd /home/learner/lab/cid/live && docker compose config --format json | jq -r '.services.web.develop.watch[] | "\(.action) \(.path) \(.target // "")"' | sort
    expect: |-
      rebuild /home/learner/lab/cid/live/version.txt
      sync /home/learner/lab/cid/live/site /usr/share/nginx/html
  - name: A new file under site/ shows up without a rebuild
    run: cd /home/learner/lab/cid/live && echo synced > site/probe.html && curl -s --max-time 3 localhost:8140/probe.html
    expect: synced
    within: 20
  - name: Changing version.txt rebuilds the image
    run: cd /home/learner/lab/cid/live && echo 2.0 > version.txt && curl -s --max-time 3 localhost:8140/version.txt
    expect: "2.0"
    within: 120
solution: |
  cd /home/learner/lab/cid/live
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
  cd ~
```

```task
id: reload-conf
title: Reload nginx without restarting it
goal: |
  `~/lab/cid/reload` builds **web** from nginx with its own `nginx.conf` and `site/`, published on port **8141**. Add two watch rules. Changes to `nginx.conf` go to `/etc/nginx/conf.d/default.conf` and nginx reloads them with `nginx -s reload`, without restarting the container. Changes under `site/` go to `/usr/share/nginx/html`, except `.tmp` files at any depth (`site/deep` already exists). Start the project and leave watch running in the background.
hints:
  - "`sync+exec` for `./nginx.conf` with `exec.command: nginx -s reload`."
  - "`ignore: [\"*.tmp\"]` only skips `.tmp` files directly in `site/`; you need `**/*.tmp`."
  - "`docker compose up -d --build`, then `docker compose watch --no-up > watch.log 2>&1 &`."
setup: |
  pkill -f '[c]ompose watch' 2>/dev/null
  docker compose -p reload down >/dev/null 2>&1
  rm -rf /home/learner/lab/cid/reload && mkdir -p /home/learner/lab/cid/reload/site/deep && cd /home/learner/lab/cid/reload
  echo 'reload lab' > site/index.html
  printf 'server {\n    listen 80;\n    root /usr/share/nginx/html;\n    add_header X-Lab one;\n}\n' > nginx.conf
  printf 'FROM nginx:alpine\nCOPY nginx.conf /etc/nginx/conf.d/default.conf\nCOPY site /usr/share/nginx/html\n' > Dockerfile
  printf 'name: reload\nservices:\n  web:\n    build: .\n    ports: ["8141:80"]\n' > compose.yaml
checks:
  - name: nginx.conf is synced to the conf.d file and followed by nginx -s reload
    run: cd /home/learner/lab/cid/reload && docker compose config --format json | jq -r '.services.web.develop.watch[] | select(.action == "sync+exec") | "\(.path) \(.target) \(.exec.command | join(" "))"'
    expect: /home/learner/lab/cid/reload/nginx.conf /etc/nginx/conf.d/default.conf nginx -s reload
  - name: A change to nginx.conf is served
    run: "cd /home/learner/lab/cid/reload && sed -i 's/X-Lab one/X-Lab two/' nginx.conf && curl -sI --max-time 3 localhost:8141/ | grep -o 'X-Lab: two'"
    expect: "X-Lab: two"
    within: 20
  - name: nginx reloaded its configuration instead of restarting
    run: cd /home/learner/lab/cid/reload && docker compose logs web | grep -c 'reconfiguring'
    match: '[1-9][0-9]*'
    within: 10
  - name: A nested .tmp file is skipped while a nested page is synced
    run: cd /home/learner/lab/cid/reload && echo t > site/deep/x.tmp && echo y > site/deep/y.html && sleep 3 && docker compose exec -T web ls /usr/share/nginx/html/deep
    expect: y.html
solution: |
  cd /home/learner/lab/cid/reload
  cat > compose.yaml <<'EOF'
  name: reload
  services:
    web:
      build: .
      ports: ["8141:80"]
      develop:
        watch:
          - action: sync+exec
            path: ./nginx.conf
            target: /etc/nginx/conf.d/default.conf
            exec:
              command: nginx -s reload
          - action: sync
            path: ./site
            target: /usr/share/nginx/html
            ignore: ["**/*.tmp"]
  EOF
  docker compose up -d --build
  nohup docker compose watch --no-up > watch.log 2>&1 &
  sleep 3
  cd ~
```

```checklist
id: watch-ready
title: Before you rely on watch
intro: Check these once per project; each one is a failure this lesson ran into.
items:
  - id: patterns
    text: "`ignore` and `include` patterns that should work at any depth start with `**/`, and patterns starting with `*` are quoted."
  - id: git
    text: "A watched directory that contains `.git` or `node_modules` has it in `ignore` as a directory (`**/.git/`, `node_modules/`); Compose's own `.git` rule does not match there, and file patterns do not stop a new directory from being copied whole."
  - id: owner
    text: "The container's user owns the directories under each sync `target`, so deletes work, and the image has `rm`."
  - id: mounts
    text: "No watched `path` is also bind mounted into the same service; Compose drops such a rule."
  - id: exec
    text: "Every `sync+exec` rule has `exec.command`, and commands that need a shell use `sh -c` with `$$` for `$`."
  - id: rebuild
    text: "Before you push, build the image again: synced files are not in it."
```

```mistakes Common mistakes
- **Syncing configuration a process only reads at startup.** The file changes and nothing happens; use `sync+restart` or `sync+exec`.
- **Using `sync+restart` for a server that can check and reload its configuration.** A typo stops the service until you fix it. `sync+exec` with the server's reload command keeps the old configuration running.
- **`*.tmp` in `ignore` or `*.go` in `include`.** Both match only at the top of the rule's path. Write `**/*.tmp` and `**/*.go`.
- **Expecting `ignore` to filter a new directory.** A directory that appears is copied with everything in it. Ignore the directory itself (`node_modules/`, `build/`) to keep it out.
- **Trusting the built-in `.git` rule.** It only matches `/.git`. Ignore `.git` yourself if a watched path contains one.
- **A glob as `path`.** `./src/*.js` is a file name that never matches, and watch does not warn. Use a directory as `path` and `include` for the pattern.
- **Syncing into a path the service also bind-mounts.** Compose drops the rule with a warning; choose one mechanism per path.
- **Deleting files in a container whose user cannot write the directory, or that has no `rm`.** Copies keep working, deletes fail with one log line each and the files stay. `chown` the target directory to the user in the Dockerfile.
- **Expecting `initial_sync` to compare, or to work for `sync+exec`.** It copies every file under the path, overwriting changes made in the container, and only for `sync` and `sync+restart`.
- **Closing the terminal that runs watch.** It stops watching; run it in the background with its output in a file. After `kill`, the containers keep running and a stale lock file stays, which is harmless.
- **Shipping what you synced.** Synced files are not in the image; build once more before you push.
```
