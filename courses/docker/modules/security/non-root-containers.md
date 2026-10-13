---
id: non-root-containers
title: Running as non-root
summary: "The simplest hardening step that works. Create a user with a fixed UID and switch to it with `USER`, in the right order around `WORKDIR` and package installs; give it exactly the files it writes with `COPY --chown`, and know where a misspelt name silently becomes root; override users and groups at run time; and get ownership right in named volumes, bind mounts, tmpfs and Compose, including images that drop root in their entrypoint."
minutes: 40
objectives:
  - Create a user with a fixed UID in Alpine and Debian images, and switch to it with `USER` after the steps that need root
  - Predict the owner of folders made by `WORKDIR` and files copied with `COPY --chown`, including numeric IDs, missing names and `--link`
  - Override the user and groups at run time with `--user` and `--group-add`, and use root in an emergency with `exec -u 0`
  - Explain how named volumes, bind mounts and tmpfs get their owner, and fix permission errors without root or `chmod 777`
  - Recognise images that drop root themselves, and read an entrypoint that switches users with `gosu` or `su-exec`
sources:
  - title: "Building best practices: USER"
    url: https://docs.docker.com/build/building/best-practices/#user
  - title: "Dockerfile reference: USER"
    url: https://docs.docker.com/reference/dockerfile/#user
  - title: "Dockerfile reference: COPY --chown"
    url: https://docs.docker.com/reference/dockerfile/#copy---chown
  - title: "Running containers: user"
    url: https://docs.docker.com/engine/containers/run/#user
resources:
  - title: "BuildKit v0.33.0: solver/llbsolver/ops/user_linux.go"
    url: https://github.com/moby/buildkit/blob/v0.33.0/solver/llbsolver/ops/user_linux.go
    kind: reference
    note: "How --chown names are looked up, and why an unknown name becomes 0."
  - title: "nginx-unprivileged"
    url: https://github.com/nginx/docker-nginx-unprivileged
    kind: tool
    note: "An nginx image built to run as a normal user on port 8080: a worked example of this lesson."
  - title: "su-exec"
    url: https://github.com/ncopa/su-exec
    kind: tool
    note: "Switch user and exec, for entrypoints: Alpine's small alternative to gosu."
  - title: "gosu"
    url: https://github.com/tianon/gosu
    kind: tool
    note: "The tool the docs recommend instead of sudo for dropping root in an entrypoint."
  - title: "distroless images: nonroot tags"
    url: https://github.com/GoogleContainerTools/distroless
    kind: tool
    note: "Minimal base images with a ready-made nonroot user (UID 65532)."
  - title: "OWASP Docker Security Cheat Sheet"
    url: https://cheatsheetseries.owasp.org/cheatsheets/Docker_Security_Cheat_Sheet.html
    kind: guide
    note: "Rule: set a user. With examples for several distributions."
---

"The default user within a container is `root` (uid = 0)" (from the docs), and *The Docker security model* showed what that means: the same UID 0 as the host's root, held back by capabilities, seccomp and masked paths. A process running as UID 10001 that gets past those walls is a nobody on the host. Most applications need no root at all: they read their code, write a few files, and listen on a port. "If a service can run without privileges, use `USER` to change to a non-root user" (from the docs).

This lesson builds images that run as a normal user, measures what that user can and can't do, and goes through every place where ownership bites: `WORKDIR`, `COPY`, named volumes, bind mounts, tmpfs and Compose, with Docker 29.8.1 and BuildKit v0.33.0.

## The USER instruction

```dockerfile
USER <user>[:<group>]
USER <UID>[:<GID>]
```

"The `USER` instruction sets the user name (or UID) and optionally the user group (or GID) to use as the default user and group for the remainder of the current stage. The specified user is used for `RUN` instructions and at runtime runs the relevant `ENTRYPOINT` and `CMD` commands" (from the docs).

```console runnable
$ cd /home/learner/lab/nr/web && cat Dockerfile && docker build -q -t nonroot-web:1.0 . >/dev/null && echo built
FROM python:3.12-alpine
RUN adduser -D -u 10001 app
WORKDIR /srv
COPY --chown=app:app index.html .
USER app
CMD ["python", "-m", "http.server", "8000"]
built
```

A small web server:

- `FROM python:3.12-alpine`: Python on Alpine, whose user tools come from BusyBox.
- `RUN adduser -D -u 10001 app`: creates the user `app`. `-D` means no password (the account can't log in with one), `-u 10001` fixes the UID. Without `-u`, BusyBox picks the next free number. A fixed, high UID is the same in every build and doesn't clash with the usual system or human users on a host (1000 is the first human user on most distributions).
- `WORKDIR /srv`: the folder the next steps and the container start in, created now, as root.
- `COPY --chown=app:app index.html .`: the file, owned by `app` from the start, in the same layer.
- `USER app`: from here on, every `RUN`, and the container itself, runs as `app`. It comes after everything that needs root.
- `CMD [...]`: Python's built-in web server on port 8000.

```console runnable
$ docker image inspect -f '{{.Config.User}}' nonroot-web:1.0; docker run --rm nonroot-web:1.0 id
app
uid=10001(app) gid=10001(app) groups=10001(app)
```

The image's configuration records `User: app`, and the container's process is `uid=10001(app) gid=10001(app) groups=10001(app)`: the user, its primary group, and its group list.

```console runnable
$ docker run --rm nonroot-web:1.0 sh -c 'grep app /etc/passwd /etc/group; ls -ld /srv /srv/index.html'
/etc/passwd:app:x:10001:10001::/home/app:/bin/sh
/etc/group:app:x:10001:
drwxr-xr-x    1 root     root          4096 Oct  5 01:37 /srv
-rw-r--r--    1 app      app             18 Oct  5 01:37 /srv/index.html
```

`adduser` wrote two lines. In `/etc/passwd`: name `app`, password `x` (none set), UID 10001, GID 10001, an empty comment, home `/home/app`, shell `/bin/sh`. In `/etc/group`: a group `app` with GID 10001. `/srv` belongs to `root`: `WORKDIR` made it before `USER`. `index.html` belongs to `app`.

```console runnable
$ for i in busybox alpine:3.22 python:3.12-alpine nginx:alpine; do printf '%-20s [%s]\n' $i "$(docker image inspect -f '{{.Config.User}}' $i)"; done
busybox              []
alpine:3.22          []
python:3.12-alpine   []
nginx:alpine         []
```

None of these common images sets a user: `Config.User` is empty, and an empty user means root. A non-root container is something the image or the `docker run` has to ask for.

```console runnable
$ docker run -d --name nr -p 8127:8000 nonroot-web:1.0 >/dev/null; sleep 1; curl -s localhost:8127/; docker top nr -o user,pid,args
<h1>non-root</h1>
USER                PID                 COMMAND
10001               25252               python -m http.server 8000
```

The page is served, and `docker top` shows the process as `10001`: a number, because the node's own `/etc/passwd` has no user 10001. To the host's kernel, UIDs are numbers; names only exist in each system's `/etc/passwd`.

### What the user can't do

```console runnable
$ docker exec nr sh -c 'touch /etc/x; touch /srv/y; touch /srv/index.html && echo index.html is writable; touch /tmp/z && echo /tmp is writable'
touch: /etc/x: Permission denied
touch: /srv/y: Permission denied
index.html is writable
/tmp is writable
```

`/etc` and `/srv` belong to root with mode `755`: `app` can read, but not create files there. `index.html` is its own, so it can change it. `/tmp` is writable by everyone (mode `1777`). An attacker who takes over this server can't change its configuration or install anything:

```console runnable
$ docker exec nr sh -c 'apk add --no-cache curl 2>&1 | tail -2; echo nobody:x:0:0::/:/bin/sh >> /etc/passwd'
ERROR: Unable to open log: Permission denied
sh: can't create /etc/passwd: Permission denied
```

`apk` can't open its log or database, and `/etc/passwd` can't be edited to make another root account. The image's files are protected by ordinary file permissions, which is the point of the whole lesson.

### Users and groups are numbers

```console runnable
$ cd /home/learner/lab/nr/grp && cat Dockerfile && docker build -q -t grp:1 . >/dev/null && docker run --rm grp:1 id
FROM alpine:3.22
RUN adduser -D -u 10001 app && addgroup app wheel
USER app
uid=10001(app) gid=10001(app) groups=10(wheel),10001(app)
```

Here `app` is also a member of `wheel` (`addgroup app wheel` adds it in `/etc/group`). With `USER app`, the process gets the primary group from `/etc/passwd` (`gid=10001`) and every group that lists `app` in `/etc/group`: `10(wheel)`.

```console runnable
$ cd /home/learner/lab/nr/grp && diff Dockerfile Dockerfile.group; docker build -q -f Dockerfile.group -t grp:2 . >/dev/null && docker run --rm grp:2 id
--- Dockerfile
+++ Dockerfile.group
@@ -1,3 +1,3 @@
 FROM alpine:3.22
 RUN adduser -D -u 10001 app && addgroup app wheel
-USER app
+USER app:app
uid=10001(app) gid=10001(app) groups=10001(app)
```

With `USER app:app`, `wheel` is gone. "Note that when specifying a group for the user, the user will have *only* the specified group membership. Any other configured group memberships will be ignored" (from the docs).

```console runnable
$ cd /home/learner/lab/nr/grp && cat Dockerfile.uid && docker build --progress plain --no-cache -f Dockerfile.uid -t grp:3 . 2>&1 | grep -A2 'RUN id' | tail -2; docker run --rm grp:3 sh -c 'id; touch /x'
FROM alpine:3.22
USER 4242
RUN id
#5 0.051 uid=4242 gid=0(root) groups=0(root)
#5 DONE 0.1s
uid=4242 gid=0(root) groups=0(root)
touch: /x: Permission denied
```

`USER 4242`, a UID with no entry in `/etc/passwd`: no error, during the build or at run time. The process is `uid=4242 gid=0(root) groups=0(root)`. "When the user doesn't have a primary group then the image (or the next instructions) will be run with the `root` group" (from the docs). The root **group** isn't root: `touch /x` is refused, because `/` is writable only by its owner. But every file with group write permission for `root` is writable, so give a numeric `USER` a group too: `USER 4242:4242`.

```console runnable
$ docker run --rm --user 5555:6666 alpine:3.22 sh -c 'id; echo $HOME; ls -ld /root'
uid=5555 gid=6666 groups=6666
/
drwx------    2 root     root          4096 Sep 17 17:35 /root
```

The same with `--user 5555:6666` on a plain `alpine:3.22`: no names, `$HOME` is `/`, since there's no entry to read a home from, and `/root` stays closed (`drwx------`). Programs that write to `$HOME` (caches, config files) fail; set `HOME` with `-e HOME=/tmp` or create the user.

### Creating users on Debian and Ubuntu

The docs' example uses Debian's tools:

```dockerfile
RUN groupadd -r postgres && useradd --no-log-init -r -g postgres postgres
```

- `groupadd -r postgres`: a **system** group, `-r`, with a GID from the system range.
- `useradd -r -g postgres postgres`: a system user with that group as its primary group.
- `--no-log-init`: don't add the user to the `lastlog` and `faillog` databases.

```console runnable
$ cd /home/learner/lab/nr/deb && cat Dockerfile && docker build -q -t pg-user:1 . >/dev/null && docker run --rm pg-user:1 sh -c 'id; grep postgres /etc/passwd'
FROM debian:bookworm-slim
RUN groupadd -r postgres && useradd --no-log-init -r -g postgres postgres
USER postgres
uid=999(postgres) gid=999(postgres) groups=999(postgres)
postgres:x:999:999::/home/postgres:/bin/sh
```

`postgres` got UID and GID 999: the top of the system range.

```console runnable
$ cd /home/learner/lab/nr/deb && diff Dockerfile Dockerfile.other; docker build -q -f Dockerfile.other -t pg-user:2 . >/dev/null && docker run --rm pg-user:2 id
--- Dockerfile
+++ Dockerfile.other
@@ -1,3 +1,4 @@
 FROM debian:bookworm-slim
+RUN useradd -r backup-agent
 RUN groupadd -r postgres && useradd --no-log-init -r -g postgres postgres
 USER postgres
uid=998(postgres) gid=998(postgres) groups=998(postgres)
```

One more system user added earlier (`backup-agent`), and `postgres` became 998. "Users and groups in an image are assigned a non-deterministic UID/GID in that the "next" UID/GID is assigned regardless of image rebuilds. So, if it's critical, you should assign an explicit UID/GID" (from the docs). It's critical as soon as a volume or a bind mount is involved: files keep the number, not the name (*Volumes and bind mounts*, below). Use `useradd -u 10001` or `adduser -u 10001`.

```console runnable
$ docker run --rm debian:bookworm-slim sh -c 'grep -E "^(UID|GID|SYS_UID|SYS_GID)_(MIN|MAX)" /etc/login.defs'
UID_MIN			 1000
UID_MAX			60000
GID_MIN			 1000
GID_MAX			60000
```

Debian's ranges, from `/etc/login.defs`: normal users from 1000 to 60000, groups the same. System accounts (`-r`) take the numbers below 1000, counting down from 999.

```console runnable
$ docker run --rm debian:bookworm-slim sh -c 'useradd -u 1000000 big; ls -ls /var/log/faillog /var/log/lastlog'
useradd warning: big's uid 1000000 outside of the UID_MIN 1000 and UID_MAX 60000 range.
0 -rw-r--r-- 1 root root 0 Sep 18 00:00 /var/log/faillog
0 -rw-rw-r-- 1 root utmp 0 Sep 18 00:00 /var/log/lastlog
```

The reason for `--no-log-init`, in the docs' words: "Due to an unresolved bug in the Go archive/tar package's handling of sparse files, attempting to create a user with a significantly large UID inside a Docker container can lead to disk exhaustion because `/var/log/faillog` in the container layer is filled with NULL (\0) characters." On `debian:bookworm-slim`, `useradd -u 1000000` warns that the UID is outside `UID_MIN`/`UID_MAX`, and both files stay at 0 blocks (the first column of `ls -s`). The flag costs nothing; keep it for other bases.

The docs also say: "Avoid installing or using `sudo` as it has unpredictable TTY and signal-forwarding behavior that can cause problems" (from the docs), and "avoid switching `USER` back and forth frequently" (from the docs).

## Order in the Dockerfile

```console runnable
$ cd /home/learner/lab/nr/own && cat Dockerfile.apk; docker build --progress plain -f Dockerfile.apk -t own:apk . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ ERROR|^ERROR' | head -3
FROM alpine:3.22
RUN adduser -D -u 10001 app
USER app
RUN apk add --no-cache curl
#6 0.055 ERROR: Unable to lock database: Permission denied
#6 0.055 ERROR: Failed to open apk database: Permission denied
ERROR: failed to build: failed to solve: process "/bin/sh -c apk add --no-cache curl" did not complete successfully: exit code: 99
```

`USER app` before `apk add`: the build fails with exit code 99, `Unable to lock database: Permission denied`. `USER` applies to `RUN` too, so everything that needs root goes before it.

```console runnable
$ cd /home/learner/lab/nr/own && cat Dockerfile.good; docker build -q -f Dockerfile.good -t own:good . >/dev/null && docker run --rm own:good sh -c 'id -un; ls -ld /srv /srv/data; ls -l /srv/data'
FROM alpine:3.22
RUN apk add --no-cache curl \
 && adduser -D -u 10001 app \
 && mkdir -p /srv/data && chown app:app /srv/data
WORKDIR /srv
USER app
RUN touch /srv/data/ok
app
drwxr-xr-x    1 root     root          4096 Oct  5 01:38 /srv
drwxr-xr-x    1 app      app           4096 Oct  5 01:38 /srv/data
total 0
-rw-r--r--    1 app      app              0 Oct  5 01:38 ok
```

The working order: install packages, create the user and its writable folder in one `RUN`, then `WORKDIR` and `USER`. `RUN touch /srv/data/ok` after `USER` runs as `app` and works, because `/srv/data` is `app`'s. `/srv` itself stays root's.

```console runnable
$ docker history --format '{{.CreatedBy}}' own:good | head -4
RUN /bin/sh -c touch /srv/data/ok # buildkit
USER app
WORKDIR /srv
RUN /bin/sh -c apk add --no-cache curl  && a…
```

`USER` and `WORKDIR` add no layer, only configuration, as `docker history` shows: the `CreatedBy` of each step, newest first.

### WORKDIR and USER

"If the `WORKDIR` doesn't exist, it will be created even if it's not used in any subsequent Dockerfile instruction" (from the docs). Who owns it depends on the order:

```console runnable
$ cd /home/learner/lab/nr/own && cat Dockerfile.wd; docker build -q -f Dockerfile.wd -t own:wd . >/dev/null && docker run --rm own:wd ls -ld /srv /srv/data /srv/data/x
FROM alpine:3.22
RUN adduser -D -u 10001 app
USER app
WORKDIR /srv/data
RUN touch /srv/data/x
drwxr-xr-x    1 root     root          4096 Oct  5 01:37 /srv
drwxr-xr-x    1 app      app           4096 Oct  5 01:37 /srv/data
-rw-r--r--    1 app      app              0 Oct  5 01:37 /srv/data/x
```

`USER app` **before** `WORKDIR /srv/data`: BuildKit created `/srv/data` owned by `app`, and the `touch` worked. The parent it had to create on the way, `/srv`, belongs to root.

```console runnable
$ cd /home/learner/lab/nr/own && diff Dockerfile.wd Dockerfile.wd2; docker build -q -f Dockerfile.wd2 -t own:wd2 . 2>&1 | grep -E 'touch:|exit code'
--- Dockerfile.wd
+++ Dockerfile.wd2
@@ -1,5 +1,5 @@
 FROM alpine:3.22
 RUN adduser -D -u 10001 app
-USER app
 WORKDIR /srv/data
+USER app
 RUN touch /srv/data/x
ERROR: failed to build: failed to solve: process "/bin/sh -c touch /srv/data/x" did not complete successfully: exit code: 1
```

`WORKDIR` **before** `USER`: the folder is root's, and `touch` fails with exit code 1. This is the classic surprise: `WORKDIR /app`, `COPY --chown=app:app . .`, `USER app`, and the app can't create `/app/cache`, because the copied files are its, but the folder isn't.

## COPY --chown and --chmod

"Sets ownership of copied files. Without this flag, files are created with UID and GID of 0" (from the docs). "If you omit the group, either as `--chown=<user>` or `--chown=<user>:`, a username uses the primary GID from its `/etc/passwd` entry. A numeric UID uses the same numeric value for the GID, without looking up `/etc/passwd`" (from the docs).

```console runnable
$ cd /home/learner/lab/nr/own && cat Dockerfile && docker build -q -t own:1 . >/dev/null && docker run --rm own:1 ls -ln /srv /srv/conf
FROM alpine:3.22
RUN adduser -D -u 10001 app
WORKDIR /srv
COPY a.txt plain.txt
COPY --chown=app:app a.txt named.txt
COPY --chown=10001 a.txt uid-only.txt
COPY --chown=app a.txt user-only.txt
COPY --chown=4000:4000 a.txt nobody-known.txt
COPY --chmod=640 --chown=app:app a.txt mode.txt
COPY --chown=app:app conf/ conf/
/srv:
total 28
drwxr-xr-x    2 10001    10001         4096 Oct  5 01:37 conf
-rw-r-----    1 10001    10001            6 Oct  5 01:37 mode.txt
-rw-r--r--    1 10001    10001            6 Oct  5 01:37 named.txt
-rw-r--r--    1 4000     4000             6 Oct  5 01:37 nobody-known.txt
-rw-r--r--    1 0        0                6 Oct  5 01:37 plain.txt
-rw-r--r--    1 10001    10001            6 Oct  5 01:37 uid-only.txt
-rw-r--r--    1 10001    10001            6 Oct  5 01:37 user-only.txt

/srv/conf:
total 4
-rw-r--r--    1 10001    10001            4 Oct  5 01:37 app.conf
```

Every form, after `adduser -D -u 10001 app`, with `ls -ln` for numbers:

| Instruction | Owner |
|---|---|
| `COPY a.txt plain.txt` | `0 0`, root |
| `--chown=app:app` | `10001 10001` |
| `--chown=10001` | `10001 10001`: the UID used as the GID |
| `--chown=app` | `10001 10001`: the GID from `app`'s line in `/etc/passwd` |
| `--chown=4000:4000` | `4000 4000`: any numbers, no user needed |
| `--chmod=640 --chown=app:app` | `10001 10001`, mode `rw-r-----` |
| `--chown=app:app conf/ conf/` | the folder and everything in it |

`--chown` costs nothing extra: the files are written with that owner in the `COPY` layer. A separate `RUN chown` is another story:

```console runnable
$ cd /home/learner/lab/nr/size && ls -l blob.bin; for f in run flag; do docker build -q -f Dockerfile.$f -t size:$f . >/dev/null; echo "== $f"; docker history --format '{{.Size}}\t{{.CreatedBy}}' size:$f | head -3; done
-rw-r--r-- 1 learner learner 20000000 Oct  5 01:42 blob.bin
== run
20MB	RUN /bin/sh -c chown -R app:app /srv # build…
20MB	COPY blob.bin /srv/ # buildkit
41kB	RUN /bin/sh -c adduser -D -u 10001 app # bui…
== flag
20MB	COPY --chown=app:app blob.bin /srv/ # buildk…
41kB	RUN /bin/sh -c adduser -D -u 10001 app # bui…
0B	CMD ["/bin/sh"]
```

A 20 MB file, given to `app` two ways. With `COPY` and then `RUN chown -R`, the `chown` layer is 20 MB too: changing a file's owner in a new layer stores the whole file again. With `COPY --chown`, there's one 20 MB layer.

```console runnable
$ docker image ls --format '{{.Repository}}:{{.Tag}} {{.Size}}' size
size:flag 53.4MB
size:run 93.4MB
```

The image with `RUN chown` is 40 MB bigger: with the containerd image store, the size counts each layer's compressed copy and its unpacked files, so 20 MB of random data counts twice.

### A name that doesn't exist

The docs say: "When using names instead of numeric IDs, BuildKit resolves them using `/etc/passwd` and `/etc/group` in the container's root filesystem. If these files are missing or don't contain the specified names, the build fails." On BuildKit v0.33.0 it doesn't:

```console runnable
$ cd /home/learner/lab/nr/own && cat Dockerfile.bad; docker build -q -f Dockerfile.bad -t own:bad . 2>&1 | tail -3
FROM alpine:3.22
COPY --chown=ghost:ghost a.txt /srv/
sha256:491ec471a6d5e6b8b65746f522f909078d78275cf598c28718b6146ad7a6e687
```

`COPY --chown=ghost:ghost` in an image with no `ghost`: the build succeeds and prints the image ID.

```console runnable
$ cd /home/learner/lab/nr/own && docker build -q -f Dockerfile.bad -t own:bad . >/dev/null && docker run --rm own:bad ls -ln /srv
total 4
-rw-r--r--    1 0        0                6 Oct  5 01:37 a.txt
```

And the file belongs to `0 0`, root.

```console runnable
$ cd /home/learner/lab/nr/own && cat Dockerfile.ghost; docker build -q -f Dockerfile.ghost -t own:ghost . >/dev/null && docker run --rm own:ghost ls -ln /srv
# syntax=docker/dockerfile:1
FROM alpine:3.22
COPY --chown=ghost:ghost a.txt /srv/
total 4
-rw-r--r--    1 0        0                6 Oct  5 01:37 a.txt
```

The same with the newest Dockerfile frontend, `# syntax=docker/dockerfile:1`. The lookup happens in BuildKit's solver, not the frontend (from the source, `solver/llbsolver/ops/user_linux.go`):

```go
			users, err := user.ParsePasswdFilter(ufile, func(uu user.User) bool {
				return uu.Name == u.ByName.Name
			})
			if err != nil {
				return nil, err
			}

			if len(users) > 0 {
				us.UID = users[0].Uid
				us.GID = users[0].Gid
			}
		case *pb.UserOpt_ByID:
			us.UID = int(u.ByID)
			us.GID = int(u.ByID)
		}
```

`us` starts at zero. A name is looked up in `/etc/passwd`, and only if a line matches do the UID and GID change; no match leaves `0` and no error. A numeric ID (`UserOpt_ByID`) sets both UID and GID to that number. A typo in `--chown` gives you root-owned files without a warning, so check the result with `ls -ln`, or use numbers.

```console runnable
$ cd /home/learner/lab/nr/own && cat Dockerfile.link; docker build -q -f Dockerfile.link -t own:link . >/dev/null && docker run --rm own:link ls -ln /srv
FROM alpine:3.22
RUN adduser -D -u 10001 app
COPY --link --chown=app:app a.txt /srv/named.txt
COPY --link --chown=10001:10001 a.txt /srv/numeric.txt
Dockerfile.link:3
--------------------
   1 |     FROM alpine:3.22
   2 |     RUN adduser -D -u 10001 app
   3 | >>> COPY --link --chown=app:app a.txt /srv/named.txt
   4 |     COPY --link --chown=10001:10001 a.txt /srv/numeric.txt
   5 |
--------------------
ERROR: failed to build: failed to solve: invalid user index: -1
```

With `--link`, the files are copied into an empty layer, which has no `/etc/passwd`: "names can't be resolved and `--chown` must use numeric IDs" (from the docs). Here a name fails the build with `invalid user index: -1`, and `--chown=10001:10001` is the form that works.

`--chmod` takes octal (`640`, `755`) or, since Dockerfile 1.14, symbolic modes: `--chmod=u=rwX,go=rX` gives folders `755` and files `644`, keeping the execute bit on files that have it (from the docs). The same flags work on `ADD`.

## Choosing the user at run time

"When starting a container, you can override the `USER` instruction by passing the `-u` option" (from the docs), in any of these forms: `user`, `user:group`, `uid`, `uid:gid`, `user:gid`, `uid:group` (from the docs).

```console runnable
$ docker run --rm --user app grp:1 id; docker run --rm --user app:wheel grp:1 id; docker run --rm --user 10001 grp:1 id; docker run --rm --user 10001:10 grp:1 id; docker run --rm --user app:10 grp:1 id; docker run --rm --user 10001:wheel grp:1 id
uid=10001(app) gid=10001(app) groups=10(wheel),10001(app)
uid=10001(app) gid=10(wheel) groups=10(wheel)
uid=10001(app) gid=10001(app) groups=10(wheel),10001(app)
uid=10001(app) gid=10(wheel) groups=10(wheel)
uid=10001(app) gid=10(wheel) groups=10(wheel)
uid=10001(app) gid=10(wheel) groups=10(wheel)
```

Six forms against the image with `app` in `wheel`:

- `--user app` and `--user 10001`: the same, `gid=10001(app)` and both groups. A UID that exists in `/etc/passwd` is looked up, like a name.
- `--user app:wheel`, `10001:10`, `app:10`, `10001:wheel`: a group was given, so `wheel` is the only one.

```console runnable
$ docker run --rm --user 0 nonroot-web:1.0 id -u; docker run --rm -u root nonroot-web:1.0 whoami
0
root
```

`--user 0` or `-u root` brings root back for one run of an image that was built non-root.

```console runnable
$ docker run --rm --user nosuch alpine:3.22 id; echo "exit $?"
docker: Error response from daemon: unable to find user nosuch: no matching entries in passwd file

Run 'docker run --help' for more information
exit 125
```

"If you pass a username, the user must exist in the container" (from the docs): `unable to find user nosuch: no matching entries in passwd file`, exit status 125, Docker's own error code.

```console runnable
$ docker run --rm --user app:nosuch grp:1 id; echo "exit $?"
docker: Error response from daemon: unable to find group nosuch: no matching entries in group file

Run 'docker run --help' for more information
exit 125
```

A group name has to exist in `/etc/group` the same way.

```console runnable
$ docker run --rm --user 2147483647 alpine:3.22 id -u; docker run --rm --user 2147483648 alpine:3.22 id -u; echo "exit $?"
2147483647
docker: Error response from daemon: uids and gids must be in range 0-2147483647

Run 'docker run --help' for more information
exit 125
```

"If you pass a numeric user ID, it must be in the range of 0-2147483647" (from the docs): 2147483647 works, one more doesn't.

### More groups: --group-add

```console runnable
$ docker run --rm --user 10001 --group-add wheel --group-add 2000 grp:1 id
uid=10001(app) gid=10001(app) groups=10(wheel),10(wheel),2000,10001(app)
```

`--group-add` adds supplementary groups, by name or number: `wheel` and `2000` here, a GID with no name. `wheel` is listed twice: once from `/etc/group`, where `app` is a member, once from `--group-add`. *The Docker security model* used `--group-add 2375` to reach the Docker socket.

```console runnable
$ docker run --rm --user app --group-add nosuch grp:1 id; echo "exit $?"
docker: Error response from daemon: unable to find group nosuch: no matching entries in group file

Run 'docker run --help' for more information
exit 125
```

A name in `--group-add` must exist too.

### exec and the container's user

```console runnable
$ docker run -d --name g1 --user 10001:10 --group-add 2000 grp:1 sleep 1d >/dev/null; docker inspect -f 'User={{.Config.User}} GroupAdd={{json .HostConfig.GroupAdd}}' g1; docker exec g1 id; docker exec -u app g1 id
User=10001:10 GroupAdd=["2000"]
uid=10001(app) gid=10(wheel) groups=10(wheel),2000
uid=10001(app) gid=10001(app) groups=10(wheel),2000,10001(app)
```

The container records `User=10001:10` and `GroupAdd=["2000"]`. `docker exec` without `-u` runs as the container's user, with the same groups. `docker exec -u app` replaces the user: the group comes from `/etc/passwd` again (`gid=10001`), `wheel` from `/etc/group`, and the `--group-add` group stays.

```console runnable
$ docker exec nr id; docker exec -u 0 nr id; docker exec -u nobody nr id
uid=10001(app) gid=10001(app) groups=10001(app)
uid=0(root) gid=0(root) groups=0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video)
uid=65534(nobody) gid=65534(nobody) groups=65534(nobody)
```

In the running `nr` server: the default is `app`. `docker exec -u 0` is a root shell in a non-root container, with every group `root` is a member of in Alpine's `/etc/group`; for debugging, never for the application. `-u nobody` is any user that exists in the image.

```console runnable
$ docker run -d --name ux alpine:3.22 sleep 1d >/dev/null; docker exec -u ghost ux id; echo "exit $?"; docker exec -u 777:777 ux id
Error response from daemon: unable to find user ghost: no matching entries in passwd file
exit 1
uid=777 gid=777 groups=777
```

`docker exec -u ghost` fails like `docker run` does, with exit status 1 instead of 125. A numeric `-u 777:777` needs no entry.

### Ports below 1024

A non-root process can listen on port 80 in a container: Docker sets `net.ipv4.ip_unprivileged_port_start` to `0` in each container's own network namespace (*Capabilities and privileges*).

```console runnable
$ docker run --rm busybox cat /proc/sys/net/ipv4/ip_unprivileged_port_start; docker run --rm --network host busybox cat /proc/sys/net/ipv4/ip_unprivileged_port_start
0
0
```

With `--network host`, the container uses the host's namespace and the host's value. This sandbox's node is itself a container, so its value is `0` too, and both servers on port 81 start:

```console runnable
$ docker run -d --name nb --user 10001 busybox httpd -f -p 81 >/dev/null; docker run -d --name hb --user 10001 --network host busybox httpd -f -p 81 >/dev/null; sleep 1; docker logs hb; docker ps -a --filter name=b --format '{{.Names}} {{.Status}}' | sort
hb Up 1 second
nb Up 1 second
```

On a Linux host, the kernel's default is 1024, and a non-root server with `--network host` gets `bind: Permission denied` below that. Use a port above 1023 in the container and publish it wherever you like: `-p 80:8080`.

## Images that drop root themselves

Some programs start as root and switch users on their own:

```console runnable
$ docker run -d --name ngx nginx:alpine >/dev/null; sleep 1; docker top ngx -o user,pid,args
USER                PID                 COMMAND
root                31539               nginx: master process nginx -g daemon off;
101                 31578               nginx: worker process
101                 31579               nginx: worker process
101                 31580               nginx: worker process
101                 31581               nginx: worker process
```

`nginx:alpine` has no `USER`, and its master process runs as `root`. The four workers, which handle the requests, run as `101`:

```console runnable
$ docker exec ngx grep -E '^user' /etc/nginx/nginx.conf; docker exec ngx id nginx
user  nginx;
uid=101(nginx) gid=101(nginx) groups=101(nginx),101(nginx)
```

`user nginx;` in its configuration: the master starts as root, opens its ports and files, and starts workers as `nginx`, UID 101.

```console runnable
$ docker run -d --name ngx101 --user 101 nginx:alpine >/dev/null; sleep 2; docker logs ngx101 2>&1 | grep -E 'emerg|warn' | head -3; docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' ngx101
2026/10/05 01:40:08 [warn] 1#1: the "user" directive makes sense only if the master process runs with super-user privileges, ignored in /etc/nginx/nginx.conf:2
nginx: [warn] the "user" directive makes sense only if the master process runs with super-user privileges, ignored in /etc/nginx/nginx.conf:2
2026/10/05 01:40:08 [emerg] 1#1: mkdir() "/var/cache/nginx/client_temp" failed (13: Permission denied)
exited 1
```

Forcing the whole server to user 101 doesn't work: nginx warns that `user` "makes sense only if the master process runs with super-user privileges", then can't create `/var/cache/nginx/client_temp`, and exits with 1. A program like this needs an image built for a normal user: other paths, a port above 1023. The `nginxinc/nginx-unprivileged` images are that.

### An entrypoint that drops root

The docs show a starter script that fixes ownership as root, then runs the program as a user:

```bash
#!/usr/bin/env bash
set -e

if [ "$1" = 'postgres' ]; then
    chown -R postgres "$PGDATA"

    if [ -z "$(ls -A "$PGDATA")" ]; then
        gosu postgres initdb
    fi

    exec gosu postgres "$@"
fi

exec "$@"
```

`gosu USER COMMAND` switches to the user and replaces itself with the command. Alpine's equivalent is `su-exec`:

```console runnable
$ cd /home/learner/lab/nr/gate && cat entrypoint.sh Dockerfile && docker build -q -t gate . >/dev/null && echo built
#!/bin/sh
set -e
if [ "$(id -u)" = 0 ]; then
  chown -R app:app /data
  exec su-exec app "$@"
fi
exec "$@"
FROM alpine:3.22
RUN apk add --no-cache su-exec && adduser -D -u 10001 app && mkdir /data
COPY entrypoint.sh /usr/local/bin/
ENTRYPOINT ["entrypoint.sh"]
CMD ["sh", "-c", "id; echo ok > /data/f; ls -ln /data"]
built
```

- If the container runs as root (`id -u` is `0`), the script gives `/data` to `app`, then `exec su-exec app "$@"`: the command (`CMD`, or what follows the image name) replaces the script, as `app`.
- Otherwise it just runs the command.

```console runnable
$ mkdir -p /home/learner/lab/nr/gate/hostdata && ls -ldn /home/learner/lab/nr/gate/hostdata && docker run --rm -v /home/learner/lab/nr/gate/hostdata:/data gate; ls -ldn /home/learner/lab/nr/gate/hostdata
drwxr-xr-x 2 1000 1000 4096 Oct  5 01:39 /home/learner/lab/nr/gate/hostdata
uid=10001(app) gid=10001(app) groups=10001(app)
total 4
-rw-r--r--    1 10001    10001            3 Oct  5 01:39 f
drwxr-xr-x 2 10001 10001 4096 Oct  5 01:39 /home/learner/lab/nr/gate/hostdata
```

A bind-mounted folder owned by you (UID 1000, from `mkdir`), and the command, as `app`, can write to it. Note the last line: **the node's folder now belongs to 10001**. The entrypoint changed ownership on the host.

```console runnable
$ docker run -d --name gated gate sleep 1d >/dev/null; docker top gated -o user,pid,args; docker exec gated grep -E '^(Uid|CapEff)' /proc/1/status
USER                PID                 COMMAND
10001               31107               sleep 1d
Uid:	10001	10001	10001	10001
CapEff:	0000000000000000
```

Nothing of root is left: `exec` made `sleep 1d` PID 1, as 10001, with no effective capabilities (`CapEff` is all zeros: a non-root process loses them when it starts a program).

```console runnable
$ docker run --rm --user 10001 gate id
uid=10001(app) gid=10001(app) groups=10001(app)
```

`--user 10001` skips the root branch entirely, so the script just runs the command.

```console runnable
$ docker run --rm --user 10001 -v /home/learner/lab/nr/gate/fresh:/data gate; echo "exit $?"
uid=10001(app) gid=10001(app) groups=10001(app)
sh: can't create /data/f: Permission denied
total 0
exit 0
```

Then nobody fixes the folder: the write fails. The exit status is 0 because the last command, `ls`, worked; a real script should stop at the first error.

This pattern needs root at the start, so `--cap-drop ALL` would break the `chown` (it needs `CHOWN`). It's fine for images like databases, where the first start has to prepare a volume. For your own applications, build the image right and let the folders belong to the user from the start.

## Volumes and bind mounts

Storage mounted into a container has its own owner, and the image's `USER` doesn't change it.

### Named volumes

```console runnable
$ cd /home/learner/lab/nr/vol && cat Dockerfile && docker build -q -t vol-own . >/dev/null && docker run --rm -v owndata:/data vol-own
FROM alpine:3.22
RUN adduser -D -u 10001 app && mkdir /data && chown app:app /data
USER app
CMD ["sh", "-c", "echo ok > /data/f && ls -ln /data"]
total 4
-rw-r--r--    1 10001    10001            3 Oct  5 01:39 f
```

The image creates `/data` and gives it to `app`. A new, empty volume mounted there is filled from the image, **including the owner** of the folder, so `app` can write.

```console runnable
$ docker run --rm -v owndata:/v alpine:3.22 ls -ldn /v; docker volume inspect -f '{{.Mountpoint}}' owndata; ls -ldn $(docker volume inspect -f '{{.Mountpoint}}' owndata)
drwxr-xr-x    2 10001    10001         4096 Oct  5 01:39 /v
/var/lib/docker/volumes/owndata/_data
drwxr-xr-x    2 10001    10001         4096 Oct  5 01:39 /var/lib/docker/volumes/owndata/_data
```

The volume's folder on the node, `/var/lib/docker/volumes/owndata/_data`, belongs to 10001.

```console runnable
$ docker run --rm -v other:/elsewhere vol-own sh -c 'ls -ldn /elsewhere; touch /elsewhere/f'
drwxr-xr-x    2 0        0             4096 Oct  5 01:39 /elsewhere
touch: /elsewhere/f: Permission denied
```

The same image, the volume mounted somewhere the image has no folder: the new folder belongs to root, and `app` can't write.

```console runnable
$ docker run --rm --mount type=volume,src=nocopy,dst=/data,volume-nocopy vol-own; docker run --rm -v nocopy:/v alpine:3.22 ls -ldn /v
sh: can't create /data/f: Permission denied
drwxr-xr-x    2 0        0             4096 Oct  5 01:39 /v
```

With `volume-nocopy`, nothing is copied from the image, not even the owner: root again.

```console runnable
$ docker run --rm -v owndata:/data alpine:3.22 sh -c 'ls -ldn /data'; docker run --rm -v owndata:/data vol-own
drwxr-xr-x    2 10001    10001         4096 Oct  5 01:39 /data
total 4
-rw-r--r--    1 10001    10001            3 Oct  5 01:39 f
```

The copy happens only once, into an **empty** volume. Later containers, even from other images, find the files and owner as they were left.

```console runnable
$ cd /home/learner/lab/nr/vol2 && docker run --rm -v keep:/data vol-own; diff Dockerfile Dockerfile.v2; docker build -q -f Dockerfile.v2 -t vol-own:v2 . >/dev/null && docker run --rm -v keep:/data vol-own:v2
total 4
-rw-r--r--    1 10001    10001            3 Oct  5 01:39 f
--- Dockerfile
+++ Dockerfile.v2
@@ -1,4 +1,4 @@
 FROM alpine:3.22
-RUN adduser -D -u 10001 app && mkdir /data && chown app:app /data
+RUN adduser -D -u 10002 app && mkdir /data && chown app:app /data
 USER app
 CMD ["sh", "-c", "echo ok > /data/f && ls -ln /data"]
sh: can't create /data/f: Permission denied
```

Which is the trap of the next version: the image's `app` became 10002, the volume's files are still 10001's, and the new version can't write. Keep a UID once a volume has used it, or migrate the files with a one-off root container (`docker run --rm -v keep:/data alpine:3.22 chown -R 10002:10002 /data`).

### Bind mounts

```console runnable
$ docker run --rm -v /home/learner/lab/nr/vol/created:/data vol-own; ls -ldn /home/learner/lab/nr/vol/created
sh: can't create /data/f: Permission denied
drwxr-xr-x 2 0 0 4096 Oct  5 01:39 /home/learner/lab/nr/vol/created
```

A bind mount shows the node's folder as it is. `-v` created the missing folder, owned by root, and `app` can't write.

```console runnable
$ mkdir -p /home/learner/lab/nr/vol/mine && sudo chown 10001:10001 /home/learner/lab/nr/vol/mine && docker run --rm -v /home/learner/lab/nr/vol/mine:/data vol-own
total 4
-rw-r--r--    1 10001    10001            3 Oct  5 01:39 f
```

Create the folder and give it to the container's UID on the host: `sudo chown 10001:10001`, since only root can give a file away. Now it works, and the files it writes belong to 10001 on the host.

```console runnable
$ mkdir -p /home/learner/lab/nr/vol/shared && docker run --rm --user 0:0 -v /home/learner/lab/nr/vol/shared:/out alpine:3.22 touch /out/by-root; docker run --rm --user 4321:4321 -v /home/learner/lab/nr/vol/shared:/out alpine:3.22 sh -c 'touch /out/by-4321'; chmod 777 /home/learner/lab/nr/vol/shared; docker run --rm --user 4321:4321 -v /home/learner/lab/nr/vol/shared:/out alpine:3.22 touch /out/by-4321; ls -ln /home/learner/lab/nr/vol/shared
touch: /out/by-4321: Permission denied
total 0
-rw-r--r-- 1 4321 4321 0 Oct  5 01:39 by-4321
-rw-r--r-- 1    0    0 0 Oct  5 01:39 by-root
```

Any UID works the same way: root writes `by-root`, UID 4321 is refused until the folder is opened to everyone (`chmod 777`), then writes `by-4321`, owned by 4321 on the node. `777` lets every user on the host write there too: prefer giving the folder to the container's UID, or `--user` matching the folder's owner (`--user "$(id -u):$(id -g)"` is the common form for tools that write into your project folder).

### tmpfs

```console runnable
$ docker run --rm --user 10001 --tmpfs /data:uid=10001,gid=10001,mode=0700 alpine:3.22 sh -c 'ls -ldn /data; touch /data/f && echo written'
drwx------    2 10001    10001           40 Oct  5 01:39 /data
written
```

A tmpfs mount can be created for the user directly: `uid=10001,gid=10001,mode=0700`, the mount options of the tmpfs file system.

```console runnable
$ docker run --rm --user 10001 --tmpfs /data alpine:3.22 sh -c 'ls -ldn /data; touch /data/f && echo written'
drwxrwxrwt    2 0        0               40 Oct  5 01:39 /data
written
```

Without options, a tmpfs from `--tmpfs` is root's, mode `1777` (`drwxrwxrwt`, like `/tmp`): writable by everyone, which also works.

## Compose

```console runnable
$ cd /home/learner/lab/nr/cmp && cat compose.yaml && docker compose -p nrc up 2>&1 | grep 'app-1  |'
services:
  app:
    image: alpine:3.22
    user: "10001:10001"
    group_add:
      - "2000"
    command: sh -c 'id; touch /data/f && echo data writable; touch /scratch/f && echo scratch writable'
    volumes:
      - appdata:/data
    tmpfs:
      - /scratch:uid=10001,gid=10001,mode=0700
volumes:
  appdata:
app-1  | uid=10001 gid=10001 groups=2000,10001
app-1  | touch: /data/f: Permission denied
app-1  | scratch writable
```

`user: "10001:10001"` is `--user`, `group_add` is `--group-add`, and the `tmpfs` entry takes the same options. The named volume `appdata` is mounted on `/data`, a folder `alpine:3.22` doesn't have: the new volume is root's and the write fails, the same rule as above. The tmpfs, created for 10001, works.

```console runnable
$ cd /home/learner/lab/nr/cmp && docker compose -p nrc config | sed -n '/user:/p;/group_add:/,/- "2000"/p'; docker inspect -f '{{.Config.User}} {{json .HostConfig.GroupAdd}}' nrc-app-1
    group_add:
      - "2000"
    user: 10001:10001
10001:10001 ["2000"]
```

`docker compose config` shows the service's `user` and `group_add`, and the container records the same `User` and `GroupAdd` as `docker run` would.

```console runnable
$ cd /home/learner/lab/nr/cmp && docker compose -p nrc down -v 2>&1 | tail -1
 Network nrc_default Removed
```

`down -v` removes the container, the network, and the volume.

## A checklist

1. Install packages and do everything else that needs root first.
2. Create the user with a fixed UID and GID: `adduser -D -u 10001 app` (Alpine) or `groupadd -g 10001 app && useradd --no-log-init -u 10001 -g app app` (Debian):

```console runnable
$ docker run --rm debian:bookworm-slim sh -c 'groupadd -g 10001 app && useradd --no-log-init -u 10001 -g app app && id app'
uid=10001(app) gid=10001(app) groups=10001(app)
```

3. Create each folder the application writes to, and give exactly those to the user.
4. Copy the application with `COPY --chown` only where it must be writable; code and configuration can stay root's.
5. `USER 10001:10001` or `USER app`, as late as possible.
6. Listen on a port above 1023.
7. Check the result: `docker run --rm IMAGE id`, `ls -ln` on the writable folders, and `docker top` on the running container.

```quiz
id: workdir-owner
question: A Dockerfile has `WORKDIR /app`, `COPY --chown=app:app . .` and `USER app`, in that order. The app fails to create `/app/cache`. Why?
options:
  - COPY --chown doesn't work on Alpine
  - text: WORKDIR created /app as root before USER; only the copied files belong to app, not the folder
    correct: true
  - The app user has no home folder
  - USER must come before COPY
explain: "Create the folder and chown it in a RUN, or put USER before WORKDIR: BuildKit then creates the folder for that user."
```

```quiz
id: uid-no-group
question: An image ends with `USER 4242`, and no user 4242 exists in `/etc/passwd`. What does the process get?
options:
  - An error at build time
  - An error when the container starts
  - text: UID 4242 and the root group, GID 0
    correct: true
  - UID 4242 and GID 4242
explain: "A user without a primary group runs with the root group. Write `USER 4242:4242`."
```

```quiz
id: unknown-chown
question: "`COPY --chown=ghost:ghost app/ /srv/` runs in an image with no user or group called `ghost`. What happens with BuildKit v0.33.0?"
options:
  - The build fails
  - text: The build succeeds and the files belong to root, 0:0
    correct: true
  - BuildKit creates the user ghost
  - The files get the UID of the user running the build
explain: The solver looks the names up and keeps 0 when nothing matches, with no error. Check with `ls -ln`, or use numeric IDs.
```

```quiz
id: volume-owner
question: An image creates `/data` owned by UID 10001 and runs as that user. A new, empty named volume is mounted at `/data`. Can the app write to it?
options:
  - text: Yes, the empty volume takes the folder's contents and ownership from the image
    correct: true
  - No, volumes are always owned by root
  - Only with --privileged
  - Only after a restart
explain: Only an empty volume is filled, and not with `volume-nocopy`. A bind mount keeps the host folder's owner.
```

```quiz
id: new-uid
question: Version 2 of an image changes its user from UID 10001 to 10002. The old named volume is mounted at the same path. What happens?
options:
  - Docker changes the files' owner to the new user
  - text: The files still belong to 10001, so the new version can't write them
    correct: true
  - The volume is emptied and filled again from the image
  - Nothing changes, because the user name stayed app
explain: "Files store numbers. Keep the UID, or chown the volume once with a root container."
```

```quiz
id: entrypoint-drop
question: An entrypoint script runs `chown -R app /data` and then `exec su-exec app "$@"`. Who is PID 1 in the running container?
options:
  - The script, as root
  - su-exec, as root, with the command as its child
  - text: The command itself, as app, with no effective capabilities
    correct: true
  - The command, as root, with the user app's permissions
explain: "`exec` replaces the shell with su-exec, which switches the user and replaces itself with the command."
```

```command
id: user-run-cmd
question: Run a throwaway `alpine:3.22` container as UID 1000 and GID 1000 that prints `id`.
accept:
  - docker run --rm --user 1000:1000 alpine:3.22 id
  - docker run --rm -u 1000:1000 alpine:3.22 id
  - docker run --rm --user=1000:1000 alpine:3.22 id
pattern: '^docker (container )?run (--rm (--user|-u)[ =]1000:1000|(--user|-u)[ =]1000:1000 --rm) alpine:3\.22 id$'
```

```command
id: exec-root-cmd
question: Open an interactive root shell, `sh`, in the running non-root container `nr`.
accept:
  - docker exec -it -u 0 nr sh
  - docker exec -it --user root nr sh
  - docker exec -u 0 -it nr sh
pattern: '^docker (container )?exec ((-it|-ti|-i -t) (-u|--user)[ =](0|root)|(-u|--user)[ =](0|root) (-it|-ti|-i -t)) nr sh$'
```

```mistakes
- **No `USER` at all.** The default is root.
- **`USER` before `apk add` or `apt-get install`.** The install fails; root steps come first.
- **Letting the next free UID decide.** Rebuilds can shift it; volumes keep the old number.
- **A numeric `USER` without a group.** It runs with the root group.
- **Trusting a name in `--chown`.** A typo silently gives root-owned files.
- **`RUN chown -R` over copied files.** It stores them a second time; use `COPY --chown`.
- **`chown -R` over the whole application.** Give write access only where it's needed.
- **Bind-mounting root-owned host folders** into non-root containers, then "fixing" it with root or `chmod 777`.
- **Changing the UID in a new version** of an image whose volumes are already in use.
- **`sudo` in an image.** Use `gosu` or `su-exec` in an entrypoint, or nothing.
```

## Practice

```task
id: nonroot-web
title: A web server that isn't root
goal: |
  In `~/lab/m10/nonroot`, create `index.html` containing `<h1>non-root</h1>` and the Dockerfile from this lesson. Build it as `nonroot-web:1.0` and run it in the background as `nr`, published on host port **8127** (container port 8000).
checks:
  - name: The image runs as user 10001
    run: docker image inspect -f '{{.Config.User}}' nonroot-web:1.0; docker run --rm nonroot-web:1.0 id -u
    match: '(app|10001)(:\S+)?\n10001'
  - name: The page is served by a non-root process
    run: curl -s localhost:8127/; docker top nr -o pid,user | awk 'NR > 1 {print $2}' | sort -u
    expect: |-
      <h1>non-root</h1>
      10001
    within: 20
solution: |
  mkdir -p /home/learner/lab/m10/nonroot && cd /home/learner/lab/m10/nonroot
  echo '<h1>non-root</h1>' > index.html
  printf 'FROM python:3.12-alpine\nRUN adduser -D -u 10001 app\nWORKDIR /srv\nCOPY --chown=app:app index.html .\nUSER app\nCMD ["python", "-m", "http.server", "8000"]\n' > Dockerfile
  docker build -t nonroot-web:1.0 .
  docker run -d --name nr -p 8127:8000 nonroot-web:1.0
  cd /home/learner
```

```task
id: shared-dir
title: A host folder for one UID
goal: |
  Create `~/lab/m10/share` on the node, owned by UID and GID **4321** with mode **750**. Then run `alpine:3.22` in the background as `sharer` (`sleep 1d`), as user `4321:4321`, with the folder mounted at `/share`, and use it to create `/share/ok`.
hints:
  - "Only root can give a folder to another UID: `sudo chown`, then `sudo chmod`, since the folder is no longer yours."
checks:
  - name: The folder belongs to 4321 with mode 750
    run: stat -c '%u:%g %a' /home/learner/lab/m10/share
    expect: "4321:4321 750"
  - name: sharer runs as 4321:4321
    run: docker inspect -f '{{.Config.User}}' sharer; docker exec sharer id -u
    expect: |-
      4321:4321
      4321
  - name: ok was written by the container's user
    run: sudo stat -c '%u:%g' /home/learner/lab/m10/share/ok
    expect: "4321:4321"
solution: |
  mkdir -p /home/learner/lab/m10/share
  sudo chown 4321:4321 /home/learner/lab/m10/share
  sudo chmod 750 /home/learner/lab/m10/share
  docker run -d --name sharer --user 4321:4321 -v /home/learner/lab/m10/share:/share alpine:3.22 sleep 1d
  docker exec sharer touch /share/ok
```

```exercise
id: uploader
title: A non-root app with one writable folder
prompt: |
  This image runs as root and writes uploads to `/data`. Change it so that it runs as a user `app` with UID **10001**, can still write to `/data`, including a **new named volume** mounted there, and can no longer write to `/app`.

  The checker builds it as `uploader:check` and runs it with a fresh volume.
file: /home/learner/lab/m10/uploader/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22
  WORKDIR /app
  RUN printf 'echo upload > /data/upload.txt && cat /data/upload.txt\n' > run.sh
  CMD ["sh", "run.sh"]
lint:
  - name: Switches to a user
    match: '^USER '
before: docker volume rm -f uploads-check >/dev/null 2>&1; true
checks:
  - name: It runs as 10001
    run: cd /home/learner/lab/m10/uploader && docker build -q -t uploader:check . >/dev/null && docker run --rm uploader:check id -u
    expect: "10001"
  - name: It writes to a fresh named volume at /data
    run: docker run --rm -v uploads-check:/data uploader:check
    expect: upload
  - name: It can't write to /app
    run: docker run --rm uploader:check sh -c 'touch /app/x 2>/dev/null && echo writable || echo protected'
    expect: protected
solution: |
  FROM alpine:3.22
  RUN adduser -D -u 10001 app && mkdir /data && chown app:app /data
  WORKDIR /app
  RUN printf 'echo upload > /data/upload.txt && cat /data/upload.txt\n' > run.sh
  USER app
  CMD ["sh", "run.sh"]
```
