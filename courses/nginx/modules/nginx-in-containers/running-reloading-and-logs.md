---
id: running-reloading-and-logs
title: "Running, reloading and logs"
summary: "Day-to-day work with an nginx container: publish its port, mount the content and conf.d from the node, change content with no reload and configuration with nginx -t and a reload run inside the container, avoid the single-file mount that keeps an old inode, read the access and error logs apart with docker logs and keep Docker's log file from growing forever, and upgrade by replacing the container, since nginx in the foreground ignores the binary upgrade signal."
minutes: 35
objectives:
  - "Run nginx with a port published on one address and bind mounts for the content and conf.d"
  - "Test and reload the configuration inside a running container, and poll for the result"
  - "Explain why an edit to a single-file mount may never reach the container, and avoid it"
  - "Read the access and error logs apart with docker logs, find Docker's log file, and bound its size"
  - "Upgrade nginx by replacing the container, and say why a binary upgrade is not an option"
sources:
  - title: "Docker Hub: nginx (hosting content, configuration)"
    url: https://hub.docker.com/_/nginx
  - title: "Docker docs: docker container run"
    url: https://docs.docker.com/reference/cli/docker/container/run/
  - title: "Docker docs: JSON File logging driver"
    url: https://docs.docker.com/engine/logging/drivers/json-file/
  - title: "nginx FAQ: Can I run nginx with daemon off or master_process off in production?"
    url: https://nginx.org/en/docs/faq/daemon_master_process_off.html
  - title: "nginx: Controlling nginx"
    url: https://nginx.org/en/docs/control.html
resources:
  - title: "Docker docs: Bind mounts"
    url: https://docs.docker.com/engine/storage/bind-mounts/
    kind: docs
    note: "Bind mounts in full, read-only mounts and what a mount over a non-empty folder hides."
---

## A site from the node's files

The usual way to run nginx from the official image without building anything: the content and the configuration stay on the node, and the container mounts them. Write a small site:

```sh runnable
mkdir -p ~/lab/run/html ~/lab/run/conf.d
echo "v1" > ~/lab/run/html/index.html
tee ~/lab/run/conf.d/site.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name _;
    root /usr/share/nginx/html;

    location = /health {
        access_log off;
        default_type text/plain;
        return 200 "ok\n";
    }
}
EOF
```

- **No `location /`**: a request that matches no location is served with the server's own settings, here static files from `root`.
- **`/health`** answers without touching a file, and **`access_log off`** keeps the probes that will ask it out of the log.

Start it, on the module's network (the second lesson made it; the reset at the start of a lesson removes it, so make it again):

```console runnable
$ docker network inspect lab > /dev/null 2>&1 || docker network create --subnet 192.0.2.0/24 lab > /dev/null; docker image inspect nginx:1.31.8 > /dev/null 2>&1 || docker pull -q nginx:1.31.8

$ docker run -d --name web --network lab -p 127.0.0.1:8092:80 -v ~/lab/run/html:/usr/share/nginx/html:ro -v ~/lab/run/conf.d:/etc/nginx/conf.d:ro nginx:1.31.8
5d1c9a7e3b0f2d4c6e8a1b3c5d7e9f0a2b4c6d8e0f1a3b5c7d9e1f3a5b7c9d0e

$ i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8092/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8092/; docker logs web 2>/dev/null | grep 10-listen
v1
/docker-entrypoint.sh: Launching /docker-entrypoint.d/10-listen-on-ipv6-by-default.sh
10-listen-on-ipv6-by-default.sh: info: /etc/nginx/conf.d/default.conf is not a file or does not exist
```
<!-- capture: the container id, v1, and the IPv6 script's "not a file or does not exist" -->

- **`-p 127.0.0.1:8092:80`**: host address, host port, container port. Without the address, Docker publishes on every address of the node, which on a real server means the internet; name the address you mean.
- **`-v ~/lab/run/html:/usr/share/nginx/html:ro`** is a bind mount: the container sees the node's folder at that path, live. **`:ro`** makes it read-only inside the container, so nothing in the container can change the site.
- **`-v ~/lab/run/conf.d:/etc/nginx/conf.d:ro`** mounts over the image's `conf.d`, which hides what it held: the image's `default.conf` and its welcome server are gone, and only `site.conf` is read. The IPv6 script says so: `default.conf` does not exist, and it has nothing to edit.
- The workers run as uid 101, not as the learner, so the mounted files must be readable by others (mode 644 and folders 755, what the learner's `umask` gives).

## Changing content

The content is a live view of the node's folder:

```console runnable
$ echo "v2" > ~/lab/run/html/index.html; curl -sS -m 10 http://127.0.0.1:8092/
v2
```

No reload: nginx opens the file for each request (unless `open_file_cache` says otherwise), and the file it opens is the node's.

## Changing configuration: test and reload inside

nginx reads its configuration only at start and at a reload, so a changed file waits for one. The commands run inside the container with `docker exec`, against the files the container sees:

```sh runnable
tee ~/lab/run/conf.d/site.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name _;
    root /usr/share/nginx/html;

    location = /health {
        access_log off;
        default_type text/plain;
        return 200 "ok\n";
    }

    location = /version {
        default_type text/plain;
        return 200 "config v2\n";
    }
}
EOF
```

```console runnable
$ docker exec web nginx -t
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ docker exec web nginx -s reload; i=0; until [ "$(curl -sS -m 2 http://127.0.0.1:8092/version 2>/dev/null)" = "config v2" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8092/version
2026/11/18 10:14:05 [notice] 47#47: signal process started
config v2
```
<!-- capture: the test, the signal process line from nginx -s, and config v2 after the poll -->

- **`docker exec web nginx -t`** runs a second nginx in the container that only tests: the same program, files and mounts as the running one, so the test means what it means on the node.
- **`docker exec web nginx -s reload`** runs nginx once more, to read `/run/nginx.pid` (1, the master) and send it `HUP`; **`signal process started`** is that short-lived process's notice. Then the same rule as on the node ([[reloads-and-upgrades]]): the command returns before the new workers take over, so the next command polls for the new answer, with a bound.
- **`docker kill -s HUP web`** does the same from outside: Docker sends the signal to PID 1, which is the master. It needs no pid file and no nginx in the container, but tests nothing: run `nginx -t` first either way.

What the master logged:

```console runnable
$ docker logs web 2>&1 | grep -E 'SIGHUP|reconfiguring|gracefully' | tail -n 4
2026/11/18 10:14:05 [notice] 1#1: signal 1 (SIGHUP) received from 47, reconfiguring
2026/11/18 10:14:05 [notice] 1#1: reconfiguring
2026/11/18 10:14:05 [notice] 31#31: gracefully shutting down
2026/11/18 10:14:05 [notice] 30#30: gracefully shutting down
```
<!-- capture: the HUP from the exec'd process's PID, and the old workers shutting down; the PIDs and worker count vary -->

A reload fails the same way it fails on the node: the master logs `[emerg]` and keeps the old configuration. In a container, that line is in `docker logs`.

## Single-file mounts keep the old file

A bind mount of a single file is common (`-v ./nginx.conf:/etc/nginx/nginx.conf`), and it has a trap. A file to mount alone:

```sh runnable
tee ~/lab/run/one.conf > /dev/null <<'EOF'
server {
    listen 80;
    default_type text/plain;
    return 200 "one v1\n";
}
EOF
```

```console runnable
$ docker run -d --name one --network lab -p 127.0.0.1:8093:80 -v ~/lab/run/one.conf:/etc/nginx/conf.d/default.conf:ro nginx:1.31.8 > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8093/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8093/
one v1

$ ls -i ~/lab/run/one.conf; sed -i 's/one v1/one v2/' ~/lab/run/one.conf; ls -i ~/lab/run/one.conf; docker exec one grep return /etc/nginx/conf.d/default.conf
1316022 /home/learner/lab/run/one.conf
1316047 /home/learner/lab/run/one.conf
    return 200 "one v1\n";
```
<!-- capture: two different inode numbers, and the container still reading one v1 -->

- **`ls -i`** prints the inode number, the file's identity on the file system. It changed: **`sed -i`** writes a new file and renames it over the old name. Many editors save the same way.
- **The container still reads `one v1`**: a bind mount of a file binds the inode, not the name. The old inode lives on, deleted on the node and still mounted in the container, and no reload can reach the new one.

Only a new container sees the new file. After that, write in place, which keeps the inode:

```console runnable
$ docker rm -f one > /dev/null; docker run -d --name one --network lab -p 127.0.0.1:8093:80 -v ~/lab/run/one.conf:/etc/nginx/conf.d/default.conf:ro nginx:1.31.8 > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8093/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8093/
one v2

$ sed 's/one v2/one v3/' ~/lab/run/one.conf > ~/lab/run/one.tmp; cat ~/lab/run/one.tmp > ~/lab/run/one.conf; docker exec one nginx -s reload 2>/dev/null; i=0; until [ "$(curl -sS -m 2 http://127.0.0.1:8093/ 2>/dev/null)" = "one v3" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8093/
one v3
```
<!-- capture: v2 after the new container, then v3 after writing in place and reloading -->

**`cat new > file`** truncates the file and writes into the same inode, as `tee file` does. The rules: mount folders, not files, whenever you can; when it must be a file, write it in place; and when in doubt, `docker exec ... cat` shows what the container reads. Caddy's image documentation warns about the same trap for its `Caddyfile`.

```console runnable
$ docker rm -f one > /dev/null
```

## Logs

The image links `access.log` to the container's standard output and `error.log` to its standard error, and Docker keeps the two streams apart:

```console runnable
$ for p in / /nothing /health; do curl -sS -m 10 -o /dev/null http://127.0.0.1:8092$p; done; docker logs web 2>/dev/null | tail -n 2
192.0.2.1 - - [18/Nov/2026:10:16:30 +0000] "GET / HTTP/1.1" 200 3 "-" "curl/8.18.0" "-"
192.0.2.1 - - [18/Nov/2026:10:16:30 +0000] "GET /nothing HTTP/1.1" 404 153 "-" "curl/8.18.0" "-"

$ docker logs web 2>&1 > /dev/null | tail -n 1
2026/11/18 10:16:30 [error] 32#32: *7 open() "/usr/share/nginx/html/nothing" failed (2: No such file or directory), client: 192.0.2.1, server: _, request: "GET /nothing HTTP/1.1", host: "127.0.0.1:8092"
```
<!-- capture: two access lines (no /health line), and the error line for /nothing -->

- **`docker logs web 2>/dev/null`**: `docker logs` writes the container's standard output to its own standard output, and the container's standard error to its standard error. Dropping the second leaves the access log: `/` and `/nothing`, and no line for `/health`, which has `access_log off`.
- **`2>&1 > /dev/null`**: the order matters. Standard error first goes where standard output goes now, the pipe; then standard output goes to `/dev/null`. Only the error log reaches `tail`: the `open() ... failed` line for the missing file, at level `error`.
- Other useful options: **`--since 10m`** and **`--until`** cut by time, **`-t`** adds Docker's own timestamps, **`-n 20`** the last lines, and **`-f`** follows the log until you press Ctrl-C.

Where Docker keeps them:

```console runnable
$ docker info -f '{{.LoggingDriver}}'; sudo tail -n 1 "$(docker inspect -f '{{.LogPath}}' web)"
json-file
{"log":"192.0.2.1 - - [18/Nov/2026:10:16:30 +0000] \"GET /nothing HTTP/1.1\" 404 153 \"-\" \"curl/8.18.0\" \"-\"\n","stream":"stdout","time":"2026-11-18T10:16:30.412873521Z"}
```
<!-- capture: the json-file driver, and the last line of the container's log file -->

- **`json-file`** is Docker's default logging driver: one file per container, under `/var/lib/docker/containers/ID/`, readable by root only, hence `sudo`.
- **Each line** is a JSON object: **`log`**, the line as nginx wrote it, **`stream`**, `stdout` or `stderr`, and **`time`**, when Docker received it.

By default that file is never rotated: the driver's `max-size` "Defaults to -1 (unlimited)", and `max-file` only counts when `max-size` is set. A busy nginx fills the disk. Set both per container, or for every container in `/etc/docker/daemon.json` under `log-opts`:

```console runnable
$ docker create --name logdemo --log-opt max-size=10m --log-opt max-file=3 nginx:1.31.8 > /dev/null; docker inspect -f '{{json .HostConfig.LogConfig}}' logdemo; docker rm logdemo > /dev/null
{"Type":"json-file","Config":{"max-file":"3","max-size":"10m"}}
```

- **`docker create`** makes the container without starting it, enough to read its settings.
- **`max-size=10m`, `max-file=3`**: Docker rotates at 10 MB and keeps three files, 30 MB at most. `docker logs` reads across them.

What changes for nginx's logging in a container:

- **No `USR1` and no logrotate** for these logs: nginx writes to a pipe, and Docker rotates its own file.
- **Formats still matter**: a collector that reads Docker's files (Fluent Bit, Vector, the Datadog or Loki agents) parses the `log` field, so the JSON access log format of [[logging]], with `escape=json`, saves a parser.
- **`access_log ... buffer=32k flush=5s`** works as on the node and cuts the writes to the pipe; the lines then arrive up to five seconds late.
- **Health checks** call the server every few seconds: keep them out of the access log, as `/health` does here.

## Upgrades replace the container

On the node, [[reloads-and-upgrades]] replaced the nginx program under a running master with `USR2`. In a container the program is a file of the image, and the image does not change; a new version is a new image, so a new container. The signal does nothing anyway:

```console runnable
$ docker kill -s USR2 web > /dev/null; i=0; until docker logs web 2>&1 | grep -q 'changing binary signal is ignored' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; docker logs web 2>&1 | grep -E 'SIGUSR2|changing binary'
2026/11/18 10:18:12 [notice] 1#1: signal 12 (SIGUSR2) received, ignoring
2026/11/18 10:18:12 [crit] 1#1: the changing binary signal is ignored: you should shutdown or terminate before either old or new binary's process
```
<!-- capture: the USR2 notice (no "from PID": the sender is outside the container's PID namespace) and the crit line -->

- **`received, ignoring`**: nginx takes `USR2` only when its parent process has changed since it started, which is how a daemon knows it was the one that forked away. A master in the foreground keeps its parent, here none at all as PID 1, so the signal is always ignored. That is the second row of the table in [[reloads-and-upgrades]].
- **No `from PID`**: Docker sent the signal from outside the container's PID namespace, and inside it the sender has no number.

The nginx FAQ, [Can I run nginx with daemon off or master_process off in production?](https://nginx.org/en/docs/faq/daemon_master_process_off.html), says it in one line: "Bear in mind that non-stop upgrade is not an option with "daemon off"." The container way:

1. Pull or build the new image: `nginx:1.31.9`, or the same tag rebuilt with a security fix ([[hardening-nginx]]).
2. Start a new container from it beside the old one, and wait until it answers.
3. Move traffic to it: a load balancer or proxy in front, a Compose or Kubernetes rollout, a DNS change.
4. Stop the old container with `docker stop`, which asks for a graceful shutdown (the next lesson).

With a single container and a published port, steps 2 and 3 cannot overlap, because two containers cannot publish the same host port: `docker rm -f` and `docker run` leave a gap of a second or two. That gap is why production runs more than one nginx, or puts something in front of them.

```console runnable
$ docker rm -f web > /dev/null
```

```mistakes
- **Publishing without an address.** `-p 8080:80` listens on every address of the host; write `-p 127.0.0.1:8080:80` when only the host should reach it.
- **Mounting a single file and editing it with `sed -i` or an editor.** The container keeps the old inode; mount the folder, or write in place.
- **Reloading without `nginx -t` first.** `docker kill -s HUP` tests nothing; a refused reload shows only in `docker logs`.
- **Leaving Docker's log file unbounded.** `json-file` rotates nothing until `max-size` is set.
- **Sending `USR2` to upgrade.** A foreground master ignores it; replace the container.
```

## Practice

```quiz
id: rr-content
question: "The site's folder is bind-mounted into the container, and you replace `index.html` on the node. What must you do before the next request sees it?"
options:
  - "`docker exec web nginx -s reload`"
  - "Restart the container"
  - text: "Nothing; nginx opens the file for each request, and the mount shows the node's folder"
    correct: true
  - "Rebuild the image"
explain: "Content needs no reload; configuration does."
```

```quiz
id: rr-inode
question: "`nginx.conf` is mounted as a single file. You edit it on the node with `sed -i` and reload. The container still serves the old configuration. Why?"
options:
  - "The reload failed silently"
  - text: "`sed -i` made a new file; the mount still holds the old inode, which the container keeps reading"
    correct: true
  - "Bind mounts are copied when the container starts"
  - "nginx caches nginx.conf across reloads"
explain: "Recreate the container, and from then on write in place, or mount the folder."
```

```quiz
id: rr-reload
question: "Which commands reload nginx in a running container named web? Choose all that apply."
options:
  - text: "`docker exec web nginx -s reload`"
    correct: true
  - text: "`docker kill -s HUP web`"
    correct: true
  - "`docker restart web`"
  - "`docker stop -s HUP web`"
explain: "Both send HUP to the master, PID 1. A restart is a stop and a start: not a reload."
```

```quiz
id: rr-split
question: "What does `docker logs web 2>/dev/null` show for the official image?"
options:
  - text: "The access log, which the image links to standard output"
    correct: true
  - "The error log"
  - "Both, interleaved"
  - "Nothing; docker logs writes everything to standard error"
explain: "`docker logs` keeps the container's two streams apart; `2>&1 > /dev/null` gives the error log alone."
```

```quiz
id: rr-rotate
question: "A container has run for months with Docker's default logging. How large is its log file?"
options:
  - "At most 10 MB"
  - "At most 100 MB, in three files"
  - text: "As large as everything it has written: json-file does not rotate unless max-size is set"
    correct: true
  - "Empty; nginx in a container does not log"
explain: "Set `--log-opt max-size` and `max-file`, or `log-opts` in daemon.json."
```

```quiz
id: rr-usr2
question: "Why is nginx in a container upgraded by replacing the container?"
options:
  - text: "The program is part of an image that does not change, and a master that is not a daemon ignores USR2"
    correct: true
  - "Containers cannot receive signals"
  - "USR2 would kill the container"
  - "nginx refuses to run two masters in one network namespace"
explain: "The FAQ: non-stop upgrade is not an option with daemon off. Start a new container, move traffic, stop the old one gracefully."
```

```task
id: rr-live
title: Change a running container's configuration
goal: |
  The container `live` serves `live v1` on `127.0.0.1:8096`, with its configuration mounted read-only from `~/lab/live/conf.d`. Make `/` answer `live v2` and add `/health`, answering exactly `ok`, by changing the configuration on the node and reloading nginx inside the running container. Do not restart or recreate `live`.
setup: |
  @include shared/nginx-image.sh
  @include shared/network.sh
  docker rm -f live > /dev/null 2>&1
  mkdir -p /home/learner/lab/live/conf.d
  tee /home/learner/lab/live/conf.d/site.conf > /dev/null <<'EOF'
  server {
      listen 80;
      default_type text/plain;

      location / {
          return 200 "live v1\n";
      }
  }
  EOF
  docker run -d --name live --network lab -p 127.0.0.1:8096:80 -v /home/learner/lab/live/conf.d:/etc/nginx/conf.d:ro nginx:1.31.8 > /dev/null
  i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8096/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  docker inspect -f '{{.Id}} {{.State.StartedAt}}' live > /home/learner/lab/live/.started
hints:
  - "Rewrite `~/lab/live/conf.d/site.conf` on the node with `tee`: the container sees the folder."
  - "`docker exec live nginx -t`, then `docker exec live nginx -s reload`."
checks:
  - name: / answers live v2
    run: curl -sS -m 5 http://127.0.0.1:8096/ 2>&1
    expect: live v2
    within: 30
  - name: /health answers ok
    run: curl -sS -m 5 http://127.0.0.1:8096/health 2>&1
    expect: ok
    within: 30
  - name: live was neither restarted nor recreated
    run: |
      now=$(docker inspect -f '{{.Id}} {{.State.StartedAt}}' live 2>/dev/null)
      [ "$now" = "$(cat /home/learner/lab/live/.started)" ] && echo "same container, same start" || echo "live was restarted or recreated: reload instead"
    expect: same container, same start
  - name: The configuration in the container passes nginx -t
    run: docker exec live nginx -t 2>&1 | tail -n 1
    expect: "nginx: configuration file /etc/nginx/nginx.conf test is successful"
solution: |
  tee ~/lab/live/conf.d/site.conf > /dev/null <<'EOF'
  server {
      listen 80;
      default_type text/plain;

      location / {
          return 200 "live v2\n";
      }

      location = /health {
          return 200 "ok\n";
      }
  }
  EOF
  docker exec live nginx -t && docker exec live nginx -s reload
```
