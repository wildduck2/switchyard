---
id: least-privilege-containers
title: "Least privilege in containers"
summary: "The official image starts nginx's master as root, as the node does, and Docker gives that root a reduced but real set of capabilities. This lesson runs the nginx-unprivileged image, where nothing is root, as uid 101 and as an arbitrary uid, watches the official image fail under --user, --read-only and --cap-drop ALL and fixes each, finds the three capabilities its master needs, sees when NET_BIND_SERVICE matters, reads CapEff and CapBnd, and adds no-new-privileges, ulimits, sysctls and ptrace to the picture."
minutes: 40
objectives:
  - "Run the nginx-unprivileged image and say what it changes: no user line, port 8080, the pid file and temporary files in /tmp, group 0 ownership"
  - "Explain why the official image fails under --user and --read-only, and fix --read-only with tmpfs mounts"
  - "Drop every capability and add back only CHOWN, SETGID and SETUID for the official image, reading the errors on the way"
  - "Say when NET_BIND_SERVICE is needed, from net.ipv4.ip_unprivileged_port_start"
  - "Read CapEff, CapBnd and NoNewPrivs, and turn on no-new-privileges"
  - "Set what nginx cannot set from inside a container: open-file limits, network sysctls, and ptrace for a debugger"
sources:
  - title: "nginx-unprivileged image (README)"
    url: https://github.com/nginx/docker-nginx-unprivileged
  - title: "nginx-unprivileged: the Alpine slim Dockerfile"
    url: https://github.com/nginx/docker-nginx-unprivileged/blob/main/mainline/alpine-slim/Dockerfile
  - title: "Docker docs: docker container run (--user, --read-only, --tmpfs, --cap-add, --cap-drop, --security-opt, --ulimit, --sysctl)"
    url: https://docs.docker.com/reference/cli/docker/container/run/
  - title: "Docker docs: Runtime privilege and Linux capabilities"
    url: https://docs.docker.com/engine/containers/run/#runtime-privilege-and-linux-capabilities
  - title: "capabilities(7)"
    url: https://man7.org/linux/man-pages/man7/capabilities.7.html
  - title: "Linux kernel: No New Privileges flag"
    url: https://docs.kernel.org/userspace-api/no_new_privs.html
resources:
  - title: "Docker docs: Seccomp security profiles for Docker"
    url: https://docs.docker.com/engine/security/seccomp/
    kind: docs
    note: "The system calls Docker's default profile blocks, the layer below capabilities."
  - title: "Docker docs: Rootless mode"
    url: https://docs.docker.com/engine/security/rootless/
    kind: docs
    note: "Running the Docker daemon itself without root, so root in a container maps to an ordinary user on the host."
---

## Who runs what in the official image

[[hardening-nginx]] split nginx into a root master and unprivileged workers, and read what the kernel gives each. The official image keeps that split: the master is root inside the container, and the workers are `nginx`, uid 101, the account the Dockerfile creates. Start one and look:

```console runnable
$ docker network inspect lab > /dev/null 2>&1 || docker network create --subnet 192.0.2.0/24 lab > /dev/null; docker image inspect nginx:1.31.8 > /dev/null 2>&1 || docker pull -q nginx:1.31.8

$ docker run -d --name web --network lab -p 127.0.0.1:8092:80 nginx:1.31.8 > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8092/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; docker top web -o pid,uid,args | awk 'NR > 1 {$1 = ""; print substr($0, 2)}' | sort -u
0 nginx: master process nginx -g daemon off;
101 nginx: worker process
```
<!-- capture: uid 0 for the master and 101 for the workers -->

- **`docker top web -o pid,uid,args`** runs the node's `ps` over the container's processes. The `pid` column is required (Docker uses it to pick the container's processes out); `awk` removes it and the header, and `sort -u` folds the workers, however many there are, into one line.
- **uid 0** is root, inside the container's namespaces but root all the same, with the capabilities Docker allows it.

That root master is what the rest of this lesson takes away, step by step, in two directions: no root at all, or root with almost nothing.

## Running the official image as another user

The obvious move is `--user`:

```console runnable
$ docker run --rm --network lab --user 101:101 nginx:1.31.8 2>&1 | grep -E 'can not modify|\[warn\]|\[emerg\]'
10-listen-on-ipv6-by-default.sh: info: can not modify /etc/nginx/conf.d/default.conf (read-only file system?)
2026/11/18 10:30:02 [warn] 1#1: the "user" directive makes sense only if the master process runs with super-user privileges, ignored in /etc/nginx/nginx.conf:2
nginx: [warn] the "user" directive makes sense only if the master process runs with super-user privileges, ignored in /etc/nginx/nginx.conf:2
2026/11/18 10:30:02 [emerg] 1#1: mkdir() "/var/cache/nginx/client_temp" failed (13: Permission denied)
nginx: [emerg] mkdir() "/var/cache/nginx/client_temp" failed (13: Permission denied)
```
<!-- capture: the IPv6 script's "can not modify", the user warning for line 2, and the mkdir failure; each nginx line twice; the container exits -->

- **`--user 101:101`** (`user`, `user:group`, `uid` or `uid:gid`) runs the container's first process, the entrypoint, as that user instead of the image's `USER`, which for this image is root.
- **`can not modify`**: the IPv6 script cannot write `default.conf`, which belongs to root, so it leaves it alone.
- **The `[warn]`**: `user nginx;` on line 2 of `nginx.conf` (line 1 is blank) asks a master that is not root to switch users, which it cannot do; nginx ignores the line and goes on.
- **The `[emerg]`**: nginx creates its temporary folders under `/var/cache/nginx` at start, and that folder belongs to root. The container exits.

The next errors in line would be the pid file in `/run` and then, for a configuration listening on 80 under a stricter runtime, the port. Each needs a change to the image's files, and someone has made them.

## The unprivileged image

`nginx/nginx-unprivileged` is NGINX's own variant, built from the same packages, for running without root. (Before 1.31.7 and 1.30.6 its Docker Hub name was `nginxinc/nginx-unprivileged`; the old tags stay there.) Its [Dockerfile](https://github.com/nginx/docker-nginx-unprivileged/blob/main/mainline/alpine-slim/Dockerfile) takes the official one and adds five changes:

| Change | Why |
| --- | --- |
| `listen 80` becomes `listen 8080` in `default.conf` | A process without root, in a runtime that keeps the classic rule, cannot bind below 1024 |
| `user  nginx;` deleted from `nginx.conf` | A master that is not root cannot switch users; the line only warns |
| `pid` moved from `/run/nginx.pid` to `/tmp/nginx.pid` | `/run` belongs to root |
| The five `*_temp_path` directives set to `/tmp/...` in `http` | `/var/cache/nginx` belongs to root, and `/tmp` is writable by anyone |
| `/etc/nginx` and `/var/cache/nginx` owned by uid 101 and group 0, group-writable; `USER 101` | The entrypoint's scripts can edit the configuration as 101, or as any uid in group 0 |

The project's README notes that the port change "is no longer necessary as of Docker `20.03` but it's still required in other container runtimes": under Docker, any process in a container may bind any port, as the section on `NET_BIND_SERVICE` below shows. Run it:

```console runnable
$ docker image inspect nginx/nginx-unprivileged:1.31.8-alpine > /dev/null 2>&1 || docker pull -q nginx/nginx-unprivileged:1.31.8-alpine

$ docker run -d --name unpriv --network lab -p 127.0.0.1:8093:8080 nginx/nginx-unprivileged:1.31.8-alpine > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8093/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; docker top unpriv -o pid,uid,args | awk 'NR > 1 {$1 = ""; print substr($0, 2)}' | sort -u
101 nginx: master process nginx -g daemon off;
101 nginx: worker process

$ docker exec unpriv grep -E '^user|^pid|temp_path' /etc/nginx/nginx.conf; docker exec unpriv grep -m 1 listen /etc/nginx/conf.d/default.conf
pid        /tmp/nginx.pid;
    proxy_temp_path /tmp/proxy_temp;
    client_body_temp_path /tmp/client_temp;
    fastcgi_temp_path /tmp/fastcgi_temp;
    uwsgi_temp_path /tmp/uwsgi_temp;
    scgi_temp_path /tmp/scgi_temp;
    listen       8080;
```
<!-- capture: every process uid 101; no user line, the pid and the five temp paths in /tmp, and listen 8080 -->

- **`-p 127.0.0.1:8093:8080`**: the container's port is now 8080; the node's side can be anything.
- **Every process is 101**: the master never had root to give up, so there is nothing to escalate from.
- **`/tmp/nginx.pid`** and **`/tmp/...temp`**: the only places nginx writes, apart from its logs, which are the container's output.

A configuration of your own for this image must keep those rules: a `listen` above 1024 unless you know the runtime allows less, `pid /tmp/nginx.pid;`, the temp paths in `/tmp`, and no `user` line. The README lists the errors you get otherwise, `open() "/var/run/nginx.pid" failed (13: Permission denied)` among them. Note also that its tags are rebuilt every week, so pin a digest, as the first lesson of this module did for the official image.

Some platforms (OpenShift is the well-known one) run every container under a random uid, always in group 0. The group-0 ownership is for them:

```console runnable
$ docker run -d --name anyuid --network lab --user 12345:0 -p 127.0.0.1:8094:8080 nginx/nginx-unprivileged:1.31.8-alpine > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8094/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8094/; docker top anyuid -o pid,uid,args | awk 'NR > 1 {$1 = ""; print substr($0, 2)}' | sort -u
200
12345 nginx: master process nginx -g daemon off;
12345 nginx: worker process
```
<!-- capture: 200 and uid 12345, which has no account in the image -->

uid 12345 has no entry in the image's `/etc/passwd`, and nginx does not care: it never looks itself up. It writes only to `/tmp`, which is open to everyone, and the entrypoint's scripts reach `/etc/nginx` through group 0.

```console runnable
$ docker rm -f anyuid > /dev/null
```

## A read-only root file system

`--read-only` mounts the container's own files read-only: nothing in the container, root included, can change the image's files. A compromised worker cannot plant a file in the site, edit the configuration, or drop a tool in `/usr/local/bin`. The official image does not start that way as it is:

```console runnable
$ docker run --rm --network lab --read-only nginx:1.31.8 2>&1 | grep -E 'can not modify|\[emerg\]'
10-listen-on-ipv6-by-default.sh: info: can not modify /etc/nginx/conf.d/default.conf (read-only file system?)
2026/11/18 10:33:10 [emerg] 1#1: mkdir() "/var/cache/nginx/client_temp" failed (30: Read-only file system)
nginx: [emerg] mkdir() "/var/cache/nginx/client_temp" failed (30: Read-only file system)
```
<!-- capture: the same two places as under --user, with error 30 instead of 13 -->

The same two places, for another reason: **30**, `EROFS`, where `--user` gave **13**, `EACCES`. The fix is to give nginx writable memory exactly where it writes, with `--tmpfs`:

```console runnable
$ docker run -d --name ro --network lab -p 127.0.0.1:8095:80 --read-only --tmpfs /var/cache/nginx --tmpfs /run nginx:1.31.8 > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8095/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8095/ | grep -o '<title>.*</title>'
<title>Welcome to nginx!</title>

$ docker exec ro touch /usr/share/nginx/html/index.html; docker exec ro ls /var/cache/nginx /run
touch: cannot touch '/usr/share/nginx/html/index.html': Read-only file system
/run:
nginx.pid

/var/cache/nginx:
client_temp
fastcgi_temp
proxy_temp
scgi_temp
uwsgi_temp
```
<!-- capture: the welcome page, the refused touch, the pid file in /run and the five temp folders in the tmpfs -->

- **`--tmpfs /var/cache/nginx`** mounts an empty, memory-backed file system over the folder: nginx creates its five temporary folders there at each start.
- **`--tmpfs /run`** does the same for the pid file.
- **`touch` is refused**, as root: the site, the configuration and the binaries are fixed for the life of the container.
- **What is lost on restart**: everything in the tmpfs mounts. Temporary files do not matter; a `proxy_cache_path` does, and belongs on a volume (`-v cache:/var/cache/nginx/proxy`) if it should survive.

The entrypoint adapts on its own: the IPv6 script says it cannot modify `default.conf` and moves on, so this container listens on IPv4 only; templates need a writable output folder (`--tmpfs /etc/nginx/conf.d` works, and loses the image's `default.conf` with it); and the worker tuning script cannot edit `nginx.conf`. For the unprivileged image, one mount is enough, since everything goes to `/tmp`: `--read-only --tmpfs /tmp`.

```console runnable
$ docker rm -f ro > /dev/null
```

## Capabilities: drop them all, add back three

Root in a container is not all-powerful: Docker starts every container with 14 of the kernel's capabilities, the default set, and none of the rest. Each is a slice of root's power ([capabilities(7)](https://man7.org/linux/man-pages/man7/capabilities.7.html)). The default master holds them all:

```console runnable
$ docker exec web grep -E '^Cap(Eff|Bnd)' /proc/1/status
CapEff:	00000000a80425fb
CapBnd:	00000000a80425fb
```
<!-- capture: Docker's default set in both lines -->

- **`CapEff`**, effective: the capabilities the process uses right now.
- **`CapBnd`**, bounding: the ceiling, the most that this process or anything it runs can ever hold.
- **`a80425fb`** is a bit mask, one bit per capability number: `CHOWN` (bit 0), `DAC_OVERRIDE` (1), `FOWNER` (3), `FSETID` (4), `KILL` (5), `SETGID` (6), `SETUID` (7), `SETPCAP` (8), `NET_BIND_SERVICE` (10), `NET_RAW` (13), `SYS_CHROOT` (18), `MKNOD` (27), `AUDIT_WRITE` (29) and `SETFCAP` (31).

nginx's master needs very few of those. Drop them all and see what breaks:

```console runnable
$ docker run --rm --network lab --cap-drop ALL nginx:1.31.8 2>&1 | grep '\[emerg\]'
2026/11/18 10:35:21 [emerg] 1#1: chown("/var/cache/nginx/client_temp", 101) failed (1: Operation not permitted)
nginx: [emerg] chown("/var/cache/nginx/client_temp", 101) failed (1: Operation not permitted)
```
<!-- capture: the chown failure, twice; the container exits -->

**`chown(...) failed (1: Operation not permitted)`**: the master created its temporary folder (root owns `/var/cache/nginx`, so the owner's write permission is enough) and could not give it to the workers' user. That is `CAP_CHOWN`. Add it:

```console runnable
$ docker run -d --name caps --network lab -p 127.0.0.1:8096:80 --cap-drop ALL --cap-add CHOWN nginx:1.31.8 > /dev/null; i=0; until docker logs caps 2>&1 | grep -q 'cannot be respawned' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; docker logs caps 2>&1 | grep -m 1 'setgid'; docker logs caps 2>&1 | grep -m 1 'respawned'; curl -sS -m 3 http://127.0.0.1:8096/
2026/11/18 10:36:02 [emerg] 29#29: setgid(101) failed (1: Operation not permitted)
2026/11/18 10:36:02 [alert] 1#1: worker process 29 exited with fatal code 2 and cannot be respawned
curl: (28) Operation timed out after 3002 milliseconds with 0 bytes received
```
<!-- capture: a worker's setgid failure, the master's alert, and a request that hangs until curl's 3-second bound; PIDs vary -->

- **`setgid(101) failed`**: each worker starts as root and switches to `nginx`, group first, then the supplementary groups, then the user. Changing the group needs `CAP_SETGID`, and the user `CAP_SETUID`.
- **`exited with fatal code 2 and cannot be respawned`**: the master treats exit code 2 as "do not restart me", so it is left with no workers at all.
- **The hung request**: the master still holds the listening socket, so the kernel accepts connections, but no worker ever takes them. The container is "running", and serves nothing. A health check (next lesson) is what catches this.

```console runnable
$ docker rm -f caps > /dev/null; docker run -d --name caps --network lab -p 127.0.0.1:8096:80 --cap-drop ALL --cap-add CHOWN --cap-add SETGID --cap-add SETUID nginx:1.31.8 > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8096/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8096/ | grep -o '<title>.*</title>'; docker exec caps grep -E '^Cap(Eff|Bnd)' /proc/1/status
<title>Welcome to nginx!</title>
CapEff:	00000000000000c1
CapBnd:	00000000000000c1
```
<!-- capture: the welcome page, and c1 in both lines -->

**`c1`** is bits 0, 6 and 7: `CHOWN`, `SETGID` and `SETUID`, and nothing else. This master cannot read a file it has no permission for (`DAC_OVERRIDE` is gone), cannot open raw sockets (`NET_RAW`, which `ping` uses), and cannot make device files. Its workers hold nothing at all once they have switched:

```console runnable
$ docker exec caps sh -c 'for s in /proc/[0-9]*/status; do grep -q "^Uid:.*101" "$s" && grep CapEff "$s"; done | sort -u'
CapEff:	0000000000000000
```
<!-- capture: one line, all zeros, for every process running as 101 -->

Not on the list, and not needed here: **`KILL`**. The master tells its workers to reload, reopen or stop over a socket pair it keeps with each one, not with `kill()`, so it does not need permission to signal a process of another user. **`DAC_OVERRIDE`** matters on a host where root must open log files that belong to `nginx` after a reopen; in a container the logs are the output streams. **`NET_BIND_SERVICE`** needs a section of its own.

## NET_BIND_SERVICE and the unprivileged port start

The classic rule is that only a privileged process may bind a port below 1024. Linux keeps the number in a setting of each network namespace, and Docker sets it to 0 in every container it starts:

```console runnable
$ docker run --rm nginx:1.31.8 cat /proc/sys/net/ipv4/ip_unprivileged_port_start
0

$ docker run --rm --network lab --sysctl net.ipv4.ip_unprivileged_port_start=1024 --cap-drop ALL --cap-add CHOWN --cap-add SETGID --cap-add SETUID nginx:1.31.8 2>&1 | grep -m 1 '\[emerg\]'
2026/11/18 10:38:40 [emerg] 1#1: bind() to 0.0.0.0:80 failed (13: Permission denied)
```
<!-- capture: 0 in a container, and the bind failure once the classic rule is back -->

- **`0`**: every port is unprivileged, which is why the minimal set above could bind 80, and why even the unprivileged image could listen on 80 under Docker.
- **`--sysctl net.ipv4.ip_unprivileged_port_start=1024`** puts the classic rule back for this container, as some other runtimes and hosts do; then the master needs **`--cap-add NET_BIND_SERVICE`** to bind 80, or the configuration a port above 1023.

So `NET_BIND_SERVICE` belongs in the list only where the runtime keeps the rule, and only for a configuration that listens below the number. Adding it everywhere "to be safe" costs little, but knowing why is what lets you leave it out.

## no-new-privileges

One more switch: [no_new_privs](https://docs.kernel.org/userspace-api/no_new_privs.html), set with `--security-opt no-new-privileges`. Once a process has it, it and its children can never gain privileges through `execve`: a setuid binary such as `su` or `passwd` runs with the caller's uid, and file capabilities are ignored. nginx never relies on either (its master starts with root and only ever drops it), so the flag costs nothing:

```console runnable
$ docker exec unpriv grep -E '^(CapEff|CapBnd|NoNewPrivs)' /proc/1/status
CapEff:	0000000000000000
CapBnd:	00000000a80425fb
NoNewPrivs:	0

$ docker run -d --name tight --network lab --cap-drop ALL --security-opt no-new-privileges nginx/nginx-unprivileged:1.31.8-alpine > /dev/null; i=0; until docker logs tight 2>&1 | grep -q 'start worker process' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; docker exec tight grep -E '^(CapEff|CapBnd|NoNewPrivs)' /proc/1/status
CapEff:	0000000000000000
CapBnd:	0000000000000000
NoNewPrivs:	1
```
<!-- capture: the default unprivileged container with an empty CapEff but Docker's bounding set and NoNewPrivs 0; the tightened one with zeros and 1 -->

- **The default unprivileged container** already holds nothing (`CapEff` is zero, since it is not root), but its ceiling is still Docker's default: a setuid-root program in the image, if there were one, could take the whole default set back.
- **`--cap-drop ALL`** lowers the ceiling to nothing, and **`no-new-privileges`** closes the setuid door: `NoNewPrivs: 1`.

Put together for the unprivileged image: `--read-only --tmpfs /tmp --cap-drop ALL --security-opt no-new-privileges`, and nothing to add back. For the official image: `--read-only --tmpfs /var/cache/nginx --tmpfs /run --cap-drop ALL --cap-add CHOWN --cap-add SETGID --cap-add SETUID --security-opt no-new-privileges`. Compose has the same as `read_only`, `tmpfs`, `cap_drop`, `cap_add`, `security_opt` and `user`.

```console runnable
$ docker rm -f tight unpriv web > /dev/null
```

## What nginx cannot set from inside

Some limits that nginx sets for itself on a host come from the runtime in a container, because they need capabilities the container does not have.

**Open files.** [[performance-tuning]] raised `worker_rlimit_nofile` above the master's hard limit on the node. In a container the master lacks `CAP_SYS_RESOURCE`, so the hard limit is the runtime's, and a value above it fails in each worker with `setrlimit(RLIMIT_NOFILE, N) failed`. Set the limit from outside:

```console runnable
$ docker run --rm --ulimit nofile=4096:8192 nginx:1.31.8 sh -c 'ulimit -Sn; ulimit -Hn'
4096
8192
```

- **`--ulimit nofile=SOFT:HARD`** sets both limits for the container's first process and everything it starts; nginx's start-up notice `getrlimit(RLIMIT_NOFILE): 4096:8192` would show them.
- **`sh -c 'ulimit -Sn; ulimit -Hn'`** prints the soft and the hard limit; the command is not `nginx`, so the entrypoint's scripts do not run.

**Network settings.** `net.core.somaxconn` and the other `net.*` settings of [[performance-tuning]] belong to the container's network namespace: the node's values do not apply, and the container cannot write them, since `/proc/sys` is read-only inside. The runtime sets them:

```console runnable
$ docker run --rm --sysctl net.core.somaxconn=8192 nginx:1.31.8 cat /proc/sys/net/core/somaxconn
8192
```

Docker accepts `--sysctl` only for settings that are namespaced, so nothing set this way reaches the host.

**Tracing.** [[troubleshooting]] attached `strace` to nginx. Attaching needs `CAP_SYS_PTRACE`, which no default container has, and the image has no `strace` anyway. The usual way is a separate debugging container that joins nginx's PID namespace and carries both, `docker run --rm -it --pid container:web --cap-add SYS_PTRACE IMAGE-WITH-STRACE strace -p 1`, so nginx's own container keeps its short list.

Two layers this lesson leaves alone: Docker's default **seccomp** profile, which blocks a few dozen system calls in every container (nginx needs none of them), and **rootless Docker** or **user namespace remapping**, where root in a container is an ordinary user on the host. Both are Docker's settings, not the image's.

```mistakes
- **`--user` on the official image.** It fails on `/var/cache/nginx` and `/run`; use the unprivileged image, or the official image's own split of root master and 101 workers.
- **A custom `nginx.conf` in the unprivileged image with `pid /run/nginx.pid;`, `user`, or the default temp paths.** Each fails or warns; keep `/tmp`.
- **`--read-only` with no writable place.** Give nginx tmpfs mounts where it writes, and a volume for a cache that must survive.
- **`--cap-drop ALL` with only `CHOWN` added.** The workers cannot switch users, the master gives up on them, and the container runs and serves nothing.
- **Adding `NET_BIND_SERVICE` without knowing whether the runtime needs it.** Docker sets the unprivileged port start to 0; read `ip_unprivileged_port_start` before deciding.
- **Raising `worker_rlimit_nofile` or `somaxconn` inside the container.** Set `--ulimit` and `--sysctl` from outside.
```

## Practice

```quiz
id: lp-user
question: "`docker run --user 101:101 nginx:1.31.8` exits at once. Which error ends it?"
options:
  - "bind() to 0.0.0.0:80 failed (13: Permission denied)"
  - text: "mkdir() \"/var/cache/nginx/client_temp\" failed (13: Permission denied)"
    correct: true
  - "the \"user\" directive makes sense only if the master process runs with super-user privileges"
  - "setgid(101) failed"
explain: "The user line only warns, and Docker allows any port. The temporary folders are root's."
```

```quiz
id: lp-unpriv
question: "Which changes does the nginx-unprivileged image make to the official image? Choose all that apply."
options:
  - text: "default.conf listens on 8080"
    correct: true
  - text: "The pid file and the temporary paths move to /tmp"
    correct: true
  - text: "The user line is removed and the image runs as uid 101"
    correct: true
  - "It removes the entrypoint scripts"
explain: "It also gives /etc/nginx and /var/cache/nginx to uid 101 and group 0, so an arbitrary uid in group 0 works."
```

```quiz
id: lp-ro
question: "The official image runs with `--read-only`. Which tmpfs mounts does it need to start?"
options:
  - "/tmp only"
  - text: "/var/cache/nginx and /run"
    correct: true
  - "/etc/nginx and /usr/share/nginx/html"
  - "None; nginx starts without writing anything"
explain: "Temporary folders and the pid file. The unprivileged image needs /tmp alone."
```

```quiz
id: lp-caps
question: "Which capabilities does the official image's master need, with `--cap-drop ALL`, to serve on port 80 under Docker?"
options:
  - text: "CHOWN, SETGID and SETUID"
    correct: true
  - "NET_BIND_SERVICE only"
  - "CHOWN, SETGID, SETUID, KILL and DAC_OVERRIDE"
  - "None"
explain: "CHOWN gives the temporary folders to 101; SETGID and SETUID let the workers switch. Docker's unprivileged port start is 0."
```

```quiz
id: lp-hang
question: "A container started with `--cap-drop ALL --cap-add CHOWN` shows as running, but requests hang. What does its log say?"
options:
  - text: "Workers fail with setgid(101) failed, and the master logs that they exited with fatal code 2 and cannot be respawned"
    correct: true
  - "bind() failed (13: Permission denied)"
  - "Nothing; nginx is waiting for a reload"
  - "chown() failed"
explain: "The master holds the listening socket, so connections are accepted and never served."
```

```quiz
id: lp-bnd
question: "The unprivileged image runs as uid 101 with Docker's defaults. Its CapEff is zero. What does `--cap-drop ALL` add?"
options:
  - "Nothing; the process has no capabilities already"
  - text: "It empties CapBnd, the ceiling, so nothing run in the container can gain capabilities, even through a setuid-root program"
    correct: true
  - "It stops nginx from binding 8080"
  - "It makes the file system read-only"
explain: "no-new-privileges closes the setuid route as well."
```

```quiz
id: lp-limits
question: "nginx in a container logs `setrlimit(RLIMIT_NOFILE, 100000) failed` from each worker. What is the fix?"
options:
  - "Raise worker_connections"
  - "Add `--cap-add SYS_ADMIN`"
  - text: "Raise the container's limit from outside with `--ulimit nofile=100000:100000`"
    correct: true
  - "Set the limit in /etc/security/limits.conf inside the image"
explain: "The master has no CAP_SYS_RESOURCE to go above the runtime's hard limit."
```

```task
id: lp-locked
title: A locked-down container
goal: |
  Run a container named `locked` from `nginx/nginx-unprivileged:1.31.8-alpine`, published on `127.0.0.1:8097` (the image listens on 8080), that serves the folder `~/lab/locked/html` (it holds an `index.html` saying `locked down`) read-only as its site. Lock it down: a read-only root file system with a tmpfs only where nginx writes, every capability dropped and none added, and no-new-privileges.
setup: |
  @include shared/unpriv-image.sh
  @include shared/network.sh
  docker rm -f locked > /dev/null 2>&1
  mkdir -p /home/learner/lab/locked/html
  echo "locked down" > /home/learner/lab/locked/html/index.html
  chmod 644 /home/learner/lab/locked/html/index.html
hints:
  - "The unprivileged image writes only to /tmp: `--read-only --tmpfs /tmp`."
  - "`--cap-drop ALL --security-opt no-new-privileges`, and the site with `-v ~/lab/locked/html:/usr/share/nginx/html:ro`."
  - "`docker logs locked` shows any error at start; `docker rm -f locked` before trying again."
checks:
  - name: 127.0.0.1:8097 answers locked down
    run: curl -sS -m 5 http://127.0.0.1:8097/ 2>&1
    expect: locked down
    within: 30
  - name: locked runs the unprivileged Alpine image
    run: docker inspect -f '{{.Config.Image}}' locked 2>&1
    expect: nginx/nginx-unprivileged:1.31.8-alpine
  - name: The root file system is read-only
    run: docker inspect -f '{{.HostConfig.ReadonlyRootfs}}' locked 2>&1
    expect: "true"
  - name: nginx runs as uid 101
    run: docker exec locked id -u 2>&1
    expect: "101"
  - name: No capability is left, not even in the bounding set
    run: docker exec locked awk '/^CapBnd:/ {print $2}' /proc/1/status 2>&1
    expect: "0000000000000000"
  - name: no-new-privileges is on
    run: docker exec locked awk '/^NoNewPrivs:/ {print $2}' /proc/1/status 2>&1
    expect: "1"
  - name: The site is a read-only mount of ~/lab/locked/html
    run: docker inspect -f '{{range .Mounts}}{{if eq .Destination "/usr/share/nginx/html"}}{{.Source}} rw={{.RW}}{{end}}{{end}}' locked 2>&1
    expect: /home/learner/lab/locked/html rw=false
solution: |
  docker run -d --name locked --network lab -p 127.0.0.1:8097:8080 --read-only --tmpfs /tmp --cap-drop ALL --security-opt no-new-privileges -v ~/lab/locked/html:/usr/share/nginx/html:ro nginx/nginx-unprivileged:1.31.8-alpine
```
