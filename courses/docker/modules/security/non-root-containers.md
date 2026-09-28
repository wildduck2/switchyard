---
id: non-root-containers
title: Running as non-root
summary: The single most effective hardening step is also one of the simplest. Learn to create a user in an image and switch to it with `USER`, give it exactly the files it must write, override the user at run time, and deal with the permission problems that appear with volumes and bind mounts.
minutes: 15
objectives:
  - Create a system user in an Alpine image and switch to it with `USER`
  - Give that user ownership of only the files it must write, with `COPY --chown` and `chown`
  - Override the user at run time with `--user`, and use root in an emergency with `exec -u 0`
  - Fix permission problems with named volumes and bind mounts
sources:
  - title: "Building best practices: USER"
    url: https://docs.docker.com/build/building/best-practices/#user
  - title: "Dockerfile reference: USER"
    url: https://docs.docker.com/reference/dockerfile/#user
  - title: "Running containers: user"
    url: https://docs.docker.com/engine/containers/run/#user
resources:
  - title: "Dockerfile reference: COPY --chown"
    url: https://docs.docker.com/reference/dockerfile/#copy---chown
    kind: reference
    note: "Set owner and mode while copying, without an extra layer."
  - title: "nginx-unprivileged"
    url: https://github.com/nginx/docker-nginx-unprivileged
    kind: tool
    note: "An nginx image built to run as a normal user on port 8080: a worked example of this lesson."
  - title: "distroless images: nonroot tags"
    url: https://github.com/GoogleContainerTools/distroless
    kind: tool
    note: "Minimal base images with a ready-made nonroot user (UID 65532)."
  - title: "OWASP Docker Security Cheat Sheet"
    url: https://cheatsheetseries.owasp.org/cheatsheets/Docker_Security_Cheat_Sheet.html
    kind: guide
    note: "Rule: set a user. With examples for several distributions."
---

## Why and how

A root process that escapes its container is root on the host. A process running as UID 10001 that escapes is a nobody. Most applications need no root at all: they read their code, write a few files, and listen on a port.

```dockerfile
FROM python:3.12-alpine
RUN adduser -D -u 10001 app
WORKDIR /srv
COPY --chown=app:app index.html .
USER app
CMD ["python", "-m", "http.server", "8000"]
```

- `adduser -D -u 10001 app` creates a user without a password (Alpine's BusyBox syntax; Debian images use `useradd`). A fixed, high UID avoids clashing with users on the host.
- `COPY --chown=app:app` gives the user its files in the same step, without an extra `chown` layer.
- `USER app` applies to every later `RUN`, and to the container at run time. Put it after the steps that need root, such as installing packages.

```console
$ docker image inspect -f '{{.Config.User}}' nonroot-web:1.0
app
$ docker run --rm nonroot-web:1.0 id
uid=10001(app) gid=10001(app) groups=10001(app)
```

Ports below 1024 are not a reason to stay root: Docker lets processes in a container's own network namespace bind any port (`net.ipv4.ip_unprivileged_port_start` is 0 there). Many images still use 8080 by convention.

## Only the files it must write

Being non-root also means the application cannot change its own code or configuration:

```console
$ docker exec nr sh -c 'touch /etc/x; touch /srv/y'
touch: /etc/x: Permission denied
touch: /srv/y: Permission denied
```

Note `/srv`: `WORKDIR` created it as root, so the app cannot write there either, only to the file it owns. Create exactly the writable folders it needs and hand them over:

```dockerfile
RUN mkdir -p /srv/uploads && chown app:app /srv/uploads
```

```quiz
id: workdir-owner
question: An image runs `WORKDIR /app`, `COPY --chown=app:app . .` and `USER app`. The app then fails to create `/app/cache`. Why?
options:
  - COPY --chown does not work on Alpine
  - text: WORKDIR created /app as root; only the copied files belong to app, not the folder
    correct: true
  - The app user has no home folder
  - USER must come before COPY
explain: Create writable folders explicitly and chown them, or chown the folder itself.
```

## Choosing the user at run time

```sh
docker run --user 10001:10001 alpine:3.22 id      # any image, as a given UID and GID
docker run --user 0 nonroot-web:1.0 id -u         # back to root, for one run
docker exec -u 0 nr sh                            # a root shell in a running non-root container
```

`--user` works with names that exist in the image, or with any numeric UID and GID, which is how platforms such as OpenShift run images as arbitrary users. `exec -u 0` is for emergencies while debugging, not for running the app.

## Volumes and bind mounts

Mounted storage has its own ownership, which trips up non-root containers:

- **Named volumes**: an empty volume is filled from the image, **including the owner** of the target folder. If the image's `/data` belongs to `app`, so does the new volume. If the folder does not exist in the image, the volume belongs to root and the app cannot write.
- **Bind mounts**: the host folder keeps its host owner. A folder that `-v` created is owned by root, and UID 10001 gets `Permission denied`. Create it yourself and `chown 10001:10001` it on the host, or run with `--user` matching the folder's owner.

```console
$ docker run --rm -v owndata:/data vol-own
-rw-r--r--    1 10001    10001            3 Sep 27 14:00 f
$ docker run --rm -v /root/t10/hostdir:/data vol-own
sh: can't create /data/f: Permission denied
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
explain: Bind mounts are different; they keep the host folder's owner.
```

```command
id: user-run-cmd
question: Run a throwaway `alpine:3.22` container as UID 1000 and GID 1000 that prints `id`.
accept:
  - docker run --rm --user 1000:1000 alpine:3.22 id
  - docker run --rm -u 1000:1000 alpine:3.22 id
  - docker run --rm --user=1000:1000 alpine:3.22 id
pattern: '^docker (container )?run --rm (--user|-u)[ =]1000:1000 alpine:3\.22 id$'
```

```mistakes
- **No `USER` at all.** The default is root.
- **`chown -R` over the whole application.** Give write access only where it is needed.
- **Putting `USER` before steps that need root**, such as `apk add`.
- **Bind-mounting root-owned host folders** into non-root containers, then "fixing" it with root.
```

## Practice

```task
id: nonroot-web
title: A web server that is not root
goal: |
  In `/root/lab/m10/nonroot`, create `index.html` containing `<h1>non-root</h1>` and the Dockerfile from this lesson. Build it as `nonroot-web:1.0` and run it in the background as `nr`, published on host port **8127** (container port 8000).
checks:
  - name: The image runs as user 10001
    run: docker image inspect -f '{{.Config.User}}' nonroot-web:1.0; docker run --rm nonroot-web:1.0 id -u
    match: '(app|10001)(:\S+)?\n10001'
  - name: The page is served by a non-root process
    run: curl -s localhost:8127/; docker top nr -o user,pid | awk 'NR > 1 {print $1}' | sort -u
    expect: |-
      <h1>non-root</h1>
      10001
    within: 20
solution: |
  mkdir -p /root/lab/m10/nonroot && cd /root/lab/m10/nonroot
  echo '<h1>non-root</h1>' > index.html
  printf 'FROM python:3.12-alpine\nRUN adduser -D -u 10001 app\nWORKDIR /srv\nCOPY --chown=app:app index.html .\nUSER app\nCMD ["python", "-m", "http.server", "8000"]\n' > Dockerfile
  docker build -t nonroot-web:1.0 .
  docker run -d --name nr -p 8127:8000 nonroot-web:1.0
  cd /root
```

```exercise
id: uploader
title: A non-root app with one writable folder
prompt: |
  This image runs as root and writes uploads to `/data`. Change it so that it runs as a user `app` with UID **10001**, can still write to `/data`, including a **new named volume** mounted there, and can no longer write to `/app`.

  The checker builds it as `uploader:check` and runs it with a fresh volume.
file: /root/lab/m10/uploader/Dockerfile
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
    run: cd /root/lab/m10/uploader && docker build -q -t uploader:check . >/dev/null && docker run --rm uploader:check id -u
    expect: "10001"
  - name: It writes to a fresh named volume at /data
    run: docker run --rm -v uploads-check:/data uploader:check
    expect: upload
  - name: It cannot write to /app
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
