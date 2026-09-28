---
id: read-only-rootfs
title: Read-only root filesystem
summary: If nothing in a container can change its own files, an attacker cannot plant tools, modify code, or leave anything behind that survives a restart. Learn to run containers with a read-only root filesystem, find the few paths an application really writes, and give it exactly those as tmpfs mounts or volumes, from the CLI and in Compose.
minutes: 13
objectives:
  - Run a container with `--read-only` and explain what it protects
  - Find the paths an application writes, and why it fails without them
  - Provide writable paths with tmpfs mounts for temporary data and volumes for real data
  - Configure `read_only` and `tmpfs` in Compose
sources:
  - title: "docker container run: --read-only"
    url: https://docs.docker.com/reference/cli/docker/container/run/#read-only
  - title: tmpfs mounts
    url: https://docs.docker.com/engine/storage/tmpfs/
  - title: "Compose file reference: read_only"
    url: https://docs.docker.com/reference/compose-file/services/#read_only
resources:
  - title: "Compose file reference: tmpfs"
    url: https://docs.docker.com/reference/compose-file/services/#tmpfs
    kind: reference
    note: "tmpfs paths for a service, short and with options."
  - title: "docker container diff"
    url: https://docs.docker.com/reference/cli/docker/container/diff/
    kind: reference
    note: "Run the app normally once and diff it: the list is exactly the paths it writes."
  - title: "OWASP Docker Security Cheat Sheet"
    url: https://cheatsheetseries.owasp.org/cheatsheets/Docker_Security_Cheat_Sheet.html
    kind: guide
    note: "Rule: set the filesystem and volumes to read-only."
---

## An immutable container

`--read-only` mounts the container's root filesystem read-only. Everything from the image stays exactly as built:

```console
$ docker run --rm --read-only alpine:3.22 touch /etc/x
touch: /etc/x: Read-only file system
```

What it buys you: malware cannot be dropped into `/usr/bin`, configuration cannot be altered, and a restarted container is guaranteed to be the image again. Combined with a non-root user and dropped capabilities, the attacker's room to move is tiny.

## Finding what the app writes

Most applications write *something*: a PID file, temporary files, caches. Start nginx read-only and it refuses to run:

```console
$ docker run --read-only nginx:alpine
nginx: [emerg] mkdir() "/var/cache/nginx/client_temp" failed (30: Read-only file system)
```

To find all such paths, run the application normally once and ask `docker diff` ([[storage]]):

```console
$ docker run -d --name probe nginx:alpine && docker diff probe
C /run
A /run/nginx.pid
C /var/cache/nginx
A /var/cache/nginx/client_temp
...
```

Then give each path the right kind of storage:

| Path holds | Use |
| --- | --- |
| temporary files, PID files, caches | `--tmpfs`, gone on restart |
| data that must survive | a named volume |
| configuration | a read-only bind mount or baked into the image |

```sh
docker run -d --name ro-nginx --read-only \
  --tmpfs /var/cache/nginx --tmpfs /run \
  -p 8125:80 nginx:alpine
```

Mounts keep their own mode: a volume or tmpfs stays writable in a read-only container.

```quiz
id: ro-volume
question: A container runs with `--read-only` and `-v uploads:/data`. Can the app write to `/data`?
options:
  - text: Yes, mounts keep their own read-write mode
    correct: true
  - No, --read-only covers every mount
  - Only if it runs as root
  - Only for tmpfs mounts
explain: --read-only applies to the root filesystem from the image. Add :ro to make a mount read-only too.
```

## In Compose

```yaml
services:
  web:
    image: nginx:alpine
    read_only: true
    tmpfs:
      - /var/cache/nginx
      - /run
    ports: ["8128:80"]
```

```quiz
id: diff-find
question: What is the quickest way to learn which paths an application writes, before making it read-only?
options:
  - Read its source code
  - text: Run it normally once and look at `docker diff`
    correct: true
  - Use --privileged and watch for errors
  - Check docker stats
explain: The writable layer records every added and changed path.
```

```command
id: ro-cmd
question: Run `alpine:3.22` in the background as `worker` (`sleep 1d`) with a read-only root filesystem and a tmpfs at `/tmp`.
accept:
  - docker run -d --name worker --read-only --tmpfs /tmp alpine:3.22 sleep 1d
  - docker run -d --read-only --tmpfs /tmp --name worker alpine:3.22 sleep 1d
  - docker run -d --name worker --tmpfs /tmp --read-only alpine:3.22 sleep 1d
pattern: '^docker (container )?run -d (?=.*--name[ =]worker )(?=.*--read-only )(?=.*--tmpfs[ =]/tmp )(--name[ =]worker |--read-only |--tmpfs[ =]/tmp ){3}alpine:3\.22 sleep 1d$'
```

```mistakes
- **Making everything read-only without testing**, then fighting cryptic startup errors. Diff first.
- **tmpfs for data that must survive.** Use a volume.
- **Assuming `--read-only` covers volumes.** Add `:ro` where needed.
- **Writable config folders** in production. Bake configuration into the image or mount it read-only.
```

## Practice

```task
id: ro-nginx
title: nginx on a read-only filesystem
goal: |
  Run `nginx:alpine` in the background as `ro-nginx` with a read-only root filesystem, published on host port **8125**, giving it the writable paths it needs as tmpfs mounts.
hints:
  - "`--tmpfs /var/cache/nginx --tmpfs /run`"
checks:
  - name: The root filesystem is read-only and nginx is up
    run: docker inspect -f '{{.HostConfig.ReadonlyRootfs}} {{.State.Status}}' ro-nginx; curl -s localhost:8125 | grep -o 'Welcome to nginx!' | head -1
    expect: |-
      true running
      Welcome to nginx!
    within: 20
  - name: The image's files cannot be changed
    run: docker exec ro-nginx sh -c 'touch /etc/x 2>&1; true'
    match: '.*Read-only file system.*'
solution: |
  docker run -d --name ro-nginx --read-only --tmpfs /var/cache/nginx --tmpfs /run -p 8125:80 nginx:alpine
```

```exercise
id: hardened
title: A read-only stack
prompt: |
  Write a Compose file for the project `hardened`:

  - `web`: `nginx:alpine`, read-only root filesystem with tmpfs mounts for the paths nginx writes, published on host port **8128**
  - `app`: `busybox`, read-only root filesystem, running `sh -c 'date > /data/started; sleep 1d'`, with a named volume `app-data` at `/data`

  The checker starts the project and tries to write where it should not.
file: /root/lab/m10/hardened/compose.yaml
lang: yaml
starter: |
  name: hardened
  services:
before: cd /root/lab/m10/hardened 2>/dev/null && docker compose down -v >/dev/null 2>&1; true
checks:
  - name: Both services start with read-only root filesystems
    run: cd /root/lab/m10/hardened && docker compose up -d >/dev/null 2>&1; sleep 2; docker inspect -f '{{.HostConfig.ReadonlyRootfs}} {{.State.Status}}' hardened-web-1 hardened-app-1
    expect: |-
      true running
      true running
  - name: web serves on 8128
    run: curl -s localhost:8128 | grep -o 'Welcome to nginx!' | head -1
    expect: Welcome to nginx!
  - name: app wrote to its volume but cannot write elsewhere
    run: docker exec hardened-app-1 sh -c 'test -s /data/started && echo data-ok; touch /bin/x 2>/dev/null || echo image-protected'
    expect: |-
      data-ok
      image-protected
solution: |
  name: hardened
  services:
    web:
      image: nginx:alpine
      read_only: true
      tmpfs:
        - /var/cache/nginx
        - /run
      ports: ["8128:80"]
    app:
      image: busybox
      read_only: true
      command: ["sh", "-c", "date > /data/started; sleep 1d"]
      volumes:
        - app-data:/data
  volumes:
    app-data:
```
