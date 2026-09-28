---
id: volume-drivers-and-options
title: Volume drivers and options
summary: "A volume is not always a directory on the host. Give the local driver a filesystem type, a device and mount options, and the volume becomes an NFS export, a piece of memory shared by several containers, or a host directory under a volume's name. Learn what each option does, when the daemon mounts it, why changing options means recreating the volume, and where volume plugins take over."
minutes: 16
objectives:
  - Create volumes with the local driver's `type`, `device` and `o` options, from the CLI, `--mount` and Compose
  - Mount an NFS export as a volume, and read the errors a wrong option gives
  - Tell a tmpfs volume from a `--tmpfs` mount, and a bind-type volume from a bind mount
  - Change a volume's options by recreating it, and know when a volume plugin is the better tool
sources:
  - title: Volumes
    url: https://docs.docker.com/engine/storage/volumes/
  - title: docker volume create
    url: https://docs.docker.com/reference/cli/docker/volume/create/
  - title: "Compose file reference: volumes"
    url: https://docs.docker.com/reference/compose-file/volumes/
resources:
  - title: "nfs(5)"
    url: https://man7.org/linux/man-pages/man5/nfs.5.html
    kind: reference
    note: "Every NFS mount option the o= option can carry: nfsvers, soft, timeo and the rest."
  - title: "mount(8)"
    url: https://man7.org/linux/man-pages/man8/mount.8.html
    kind: reference
    note: "The type, device and options that the local driver hands to the kernel."
  - title: "Docker volume plugins"
    url: https://docs.docker.com/engine/extend/plugins_volume/
    kind: docs
    note: "The protocol a volume driver other than local speaks with the daemon."
---

## A driver, and its options

Every volume has a **driver**. `local` is the default, and without options it makes a directory, `/var/lib/docker/volumes/<name>/_data`. Given options, it mounts something on that directory instead, with the same three things `mount` takes:

| `-o` | Means | Example |
| --- | --- | --- |
| `type` | the filesystem type | `nfs`, `cifs`, `tmpfs`, `ext4`, or `none` for a bind |
| `device` | what to mount | `:/media` on an NFS server, `tmpfs`, `/dev/sdb1`, a host path |
| `o` | the mount options, comma-separated | `addr=127.0.0.1,nfsvers=4.2`, `size=64m`, `bind` |

```diagram volume-options
```

The daemon checks the option names when you create the volume, and nothing else:

```console
$ docker volume create -o foo=bar bad
Error response from daemon: create bad: invalid option: "foo"
$ docker volume create -o type=tmpfs half
Error response from daemon: create half: missing required option: "device"
$ docker volume create -o size=10m sized
Error response from daemon: create sized: quota size requested but no quota support
```

`size` works only when Docker's data root is on XFS mounted with project quotas. Everything else is used at mount time: the daemon mounts the volume when the first container that uses it starts, and unmounts it when the last one stops.

## NFS through the local driver

Here `nfs` is a container on this node running the kernel's NFS server, with its port 2049 published; the practice below starts it, from `/root/lab/m06/nfs`. It serves its `/export` as `/`, and `/export/media` exists. The volume names the export in `device`, and the server in `o`:

```console
$ docker volume create -o type=nfs -o o=addr=127.0.0.1,nfsvers=4.2 -o device=:/media media
media
$ docker volume inspect media -f '{{.Driver}} {{json .Options}}'
local {"device":":/media","o":"addr=127.0.0.1,nfsvers=4.2","type":"nfs"}
$ docker run -d --name gallery -v media:/usr/share/nginx/html nginx:alpine
$ grep volumes/media /proc/mounts | cut -d' ' -f1-3
:/media /var/lib/docker/volumes/media/_data nfs4
$ docker exec nfs ls /export/media
50x.html
index.html
```

The copy rule held: the volume was empty, so the image's files were copied into it, onto the NFS server. The mount is the daemon's, on the node, so `addr` must be reachable from there, not from the container; a host name works too, because Docker resolves `addr` before it calls the kernel. Removing the volume forgets it, and the files stay on the server.

A wrong option shows up when a container starts, as the kernel's answer:

```console
$ docker volume create -o type=nfs -o o=addr=127.0.0.1,nfsvers=4.2 -o device=:/nope wrong
wrong
$ docker run --rm -v wrong:/data alpine:3.22 true
docker: Error response from daemon: error while mounting volume '/var/lib/docker/volumes/wrong/_data': failed to mount local volume: mount :/nope:/var/lib/docker/volumes/wrong/_data, data: addr=127.0.0.1,nfsvers=4.2: no such file or directory
```

With the server down, the mount does not fail. NFS mounts are `hard` by default, and wait for the server: here, `docker run` sat in `Created` for eight minutes, and carried on when the server came back. A running container waits the same way, and so does removing it. `soft` makes the calls fail with I/O errors instead, after `timeo` tenths of a second and `retrans` retries: with the defaults, a start failed after three minutes here, and with `soft,timeo=10,retrans=1`, at once, with `connection refused`. `hard` protects the data, and `soft` everything else on the host. In this sandbox, whose NFS server is a container that may be gone before its clients, the practice uses `soft,timeo=10,retrans=1`.

SMB shares work the same way, with `type=cifs`, `device=//server/share` and the user name and password in `o`, where anyone who can run `docker volume inspect` can read them.

`--mount` creates a volume with options on first use, with `volume-opt` for each option; the one holding commas goes in double quotes, inside the single quotes that keep the shell away:

```console
$ docker run --rm --mount 'type=volume,src=media2,dst=/data,volume-opt=type=nfs,volume-opt=device=:/media,"volume-opt=o=addr=127.0.0.1,nfsvers=4.2"' alpine:3.22 ls /data
50x.html
index.html
```

In Compose, the options are `driver_opts`:

```yaml
services:
  web:
    image: nginx:alpine
    volumes:
      - site:/usr/share/nginx/html
volumes:
  site:
    driver_opts:
      type: nfs
      o: addr=127.0.0.1,nfsvers=4.2
      device: ":/media"
```

```quiz
id: nfs-when
question: "You create an NFS volume whose `device` names an export path the server does not have. When do you find out?"
options:
  - text: "When the first container that uses it starts: the mount fails, and so does the start"
    correct: true
  - text: "At once: docker volume create fails"
    why: "Creating checks only the option names; nothing is mounted yet."
  - text: "When the container first writes to the volume"
    why: "The daemon mounts the volume before the container starts."
  - text: "Never: the container writes to a local directory instead"
    why: "A failed mount stops the container from starting."
explain: "The error is the kernel's answer to the mount, here `no such file or directory`. A server that does not answer at all is different: a hard mount waits for it."
```

## Memory and host directories, as volumes

`type=tmpfs` puts a volume in memory. Unlike `--tmpfs`, which gives each container its own, a tmpfs volume is shared by the containers that use it at the same time, and emptied when the last of them stops:

```console
$ docker volume create -o type=tmpfs -o device=tmpfs -o o=size=64m,uid=1000,mode=0700 scratch
$ docker run -d --name t1 -v scratch:/s alpine:3.22 sleep 1d
$ docker run -d --name t2 -v scratch:/s alpine:3.22 sleep 1d
$ docker exec t1 sh -c 'echo kept > /s/f'; docker exec t2 cat /s/f
kept
$ docker rm -f t2 && docker restart t1
t2
t1
$ docker exec t1 ls -A /s | wc -l
0
$ docker exec t1 df -h /s
Filesystem                Size      Used Available Use% Mounted on
tmpfs                    64.0M         0     64.0M   0% /s
```

The image's files never reach a tmpfs volume: Docker copies them when it creates the container, and the volume is unmounted, and emptied, before the container starts.

`type=none` with `o=bind` makes a volume of a host directory, which must exist. It is still a volume: it has a name, `docker volume ls` lists it, and the copy rule fills it when it is empty, which a bind mount never does:

```console
$ mkdir -p /root/lab/m06/opts/site
$ docker volume create -o type=none -o o=bind -o device=/root/lab/m06/opts/site site
$ docker run --rm -v site:/usr/share/nginx/html nginx:alpine true
$ ls /root/lab/m06/opts/site
50x.html
index.html
```

## Changing the options

Options are fixed when the volume is created. Creating it again under the same name does not change them, and does not complain:

```console
$ docker volume create -o type=nfs -o o=addr=10.0.0.9,nfsvers=4.2 -o device=:/media media
media
$ docker volume inspect media -f '{{.Options.o}}'
addr=127.0.0.1,nfsvers=4.2
```

To change them, remove the containers that use the volume, remove the volume, and create both again. Compose notices the difference and asks first:

```console
$ docker compose up -d
? Volume "app_site" exists but doesn't match configuration in compose file. Recreate (data will be lost)? (y/N)
```

Without a terminal to answer, the answer is no; `docker compose up -d -y` says yes. For NFS, nothing is lost: the data is on the server.

## Beyond the local driver

The local driver mounts what the node's kernel can mount. For anything else, a **volume plugin** is a driver of its own, installed into the daemon, such as the sshfs plugin in [[contexts-api-and-plugins]]; its options mean whatever the plugin says. Either way, the container sees a directory, and the image and the command do not change.

```command
id: tmpfs-volume
question: Create a volume named cache, held in memory and limited to 64 MB.
accept:
  - docker volume create -o type=tmpfs -o device=tmpfs -o o=size=64m cache
  - docker volume create --opt type=tmpfs --opt device=tmpfs --opt o=size=64m cache
pattern: '^(?=.*type=tmpfs)(?=.*device=tmpfs)(?=.*o=size=64[mM]\b)docker volume create( (-d|--driver)[ =]local)?( (-o|--opt)[ =]\S+){3} cache$'
placeholder: docker volume create …
```

## Practice

```task
id: nfs-gallery
title: A site on NFS
goal: |
  The container **nfs** serves NFSv4 on port 2049 of this node, exporting its `/export` as `/`. Create a volume **media** with the local driver that mounts the export's `/media`, soft, with `timeo=10` and `retrans=1`, and run **gallery** from `nginx:alpine`, detached, serving that volume at `/usr/share/nginx/html` and published on port 8080. The default nginx page must end up on the NFS server.
hints:
  - "`-o type=nfs -o o=addr=127.0.0.1,nfsvers=4.2,soft,timeo=10,retrans=1 -o device=:/media`"
  - "An empty volume is filled from the image the first time a container mounts it."
setup: |
  docker rm -f gallery nfs >/dev/null 2>&1; docker volume rm -f media >/dev/null 2>&1
  mkdir -p /root/lab/m06/nfs && cd /root/lab/m06/nfs
  cat > start.sh <<'EOF'
  #!/bin/sh
  # An NFSv4 server: the kernel's nfsd, serving /export as / from this container's network namespace
  set -e
  mount -t nfsd nfsd /proc/fs/nfsd
  echo '/export *(rw,fsid=0,no_subtree_check,no_root_squash,insecure)' > /etc/exports
  exportfs -r
  rpc.nfsd -N 3 --no-udp 8
  rpc.mountd -N 2 -N 3 --no-udp
  trap 'rpc.nfsd 0; exit 0' TERM INT
  echo "serving /export over NFSv4 on port 2049"
  while :; do sleep 1; done
  EOF
  chmod +x start.sh
  printf 'FROM alpine:3.22\nRUN apk add --no-cache nfs-utils\nCOPY start.sh /\nVOLUME /export\nCMD ["/start.sh"]\n' > Dockerfile
  docker build -q -t nfs-server . >/dev/null
  docker run -d --name nfs --privileged -p 2049:2049 nfs-server >/dev/null
  docker exec nfs mkdir -p /export/media
checks:
  - name: media is an NFS volume of /media
    run: docker volume inspect media -f '{{.Driver}} {{.Options.type}} {{.Options.device}}'
    expect: local nfs :/media
  - name: media mounts soft, with short timeouts
    run: docker volume inspect media -f '{{.Options.o}}' | tr , '\n' | grep -xE 'soft|timeo=10|retrans=1' | sort | paste -sd' '
    expect: retrans=1 soft timeo=10
  - name: gallery serves the volume
    run: docker inspect gallery -f '{{.State.Running}} {{.Config.Image}} {{range .Mounts}}{{.Name}}:{{.Destination}}{{end}}'
    expect: true nginx:alpine media:/usr/share/nginx/html
  - name: The page is stored on the NFS server
    run: docker exec nfs cat /export/media/index.html | grep -o 'Welcome to nginx!' | head -1
    expect: Welcome to nginx!
  - name: Port 8080 serves it
    run: curl -s localhost:8080 | grep -o 'Welcome to nginx!' | head -1
    expect: Welcome to nginx!
    wait: 5
solution: |
  docker volume create -o type=nfs -o o=addr=127.0.0.1,nfsvers=4.2,soft,timeo=10,retrans=1 -o device=:/media media
  docker run -d --name gallery -v media:/usr/share/nginx/html -p 8080:80 nginx:alpine
```

```task
id: shared-scratch
title: Scratch space in memory
goal: |
  Run **producer** and **consumer** from `alpine:3.22`, detached, with `sleep 1d`, sharing `/shared` through a volume **scratch** that lives in memory and holds at most 32 MB. What one writes there, the other must read.
hints:
  - "`--tmpfs` gives each container its own; a volume with `type=tmpfs` is shared."
  - "`-o type=tmpfs -o device=tmpfs -o o=size=32m`"
setup: |
  docker rm -f producer consumer >/dev/null 2>&1; docker volume rm -f scratch >/dev/null 2>&1
checks:
  - name: scratch is a 32 MB tmpfs volume
    run: docker volume inspect scratch -f '{{.Options.type}} {{.Options.o}}'
    match: 'tmpfs (.*,)?size=(32m|32M|33554432)(,.*)?'
  - name: Both containers mount it at /shared
    run: for c in producer consumer; do docker inspect $c -f '{{.State.Running}} {{range .Mounts}}{{.Name}}:{{.Destination}}{{end}}'; done
    expect: |-
      true scratch:/shared
      true scratch:/shared
  - name: consumer reads what producer writes
    run: p=$(cat /proc/sys/kernel/random/uuid); docker exec producer sh -c "echo $p > /shared/probe" && test "$(docker exec consumer cat /shared/probe)" = "$p" && echo shared
    expect: shared
  - name: It is 32 MB of memory
    run: docker exec consumer df -h /shared | awk 'NR==2 {print $1, $2}'
    expect: tmpfs 32.0M
solution: |
  docker volume create -o type=tmpfs -o device=tmpfs -o o=size=32m scratch
  docker run -d --name producer -v scratch:/shared alpine:3.22 sleep 1d
  docker run -d --name consumer -v scratch:/shared alpine:3.22 sleep 1d
```

```task
id: stale-options
title: Options that never arrived
goal: |
  **app**, from `alpine:3.22` with `sleep 1d`, should keep its uploads in `/root/lab/m06/opts/uploads` on the node, through the volume **uploads** at `/uploads`. Someone created the volume with the local driver's bind options, yet what app writes to `/uploads` never shows up in that directory. Fix it, and keep app running.
hints:
  - "`docker volume inspect uploads` shows the options the volume really has."
  - "Creating a volume that exists changes nothing. Remove app, then the volume."
setup: |
  docker rm -f app >/dev/null 2>&1; docker volume rm -f uploads >/dev/null 2>&1
  mkdir -p /root/lab/m06/opts/uploads && rm -rf /root/lab/m06/opts/uploads/*
  docker run -d --name app -v uploads:/uploads alpine:3.22 sleep 1d >/dev/null
  docker volume create -o type=none -o o=bind -o device=/root/lab/m06/opts/uploads uploads >/dev/null
checks:
  - name: uploads binds the directory
    run: docker volume inspect uploads -f '{{.Options.type}} {{.Options.o}} {{.Options.device}}'
    expect: none bind /root/lab/m06/opts/uploads
  - name: app runs alpine:3.22 with uploads at /uploads
    run: docker inspect app -f '{{.State.Running}} {{.Config.Image}} {{range .Mounts}}{{.Name}}:{{.Destination}}{{end}}'
    expect: true alpine:3.22 uploads:/uploads
  - name: What app writes reaches the directory
    run: f=probe-$$; docker exec app touch /uploads/$f && test -e /root/lab/m06/opts/uploads/$f && rm /root/lab/m06/opts/uploads/$f && echo visible
    expect: visible
solution: |
  docker rm -f app
  docker volume rm uploads
  docker volume create -o type=none -o o=bind -o device=/root/lab/m06/opts/uploads uploads
  docker run -d --name app -v uploads:/uploads alpine:3.22 sleep 1d
```

```mistakes Common mistakes
- **Expecting `docker volume create` to test the options.** It checks their names; the mount, and its errors, come when a container starts.
- **Creating a volume again to change its options.** The old ones stay, silently. Remove it and create it anew.
- **An `addr` only containers can reach.** The daemon mounts the volume from the host's network.
- **Forgetting that NFS mounts are `hard`.** When the server stops answering, starting, using and removing the container all wait for it; `soft` with `timeo` and `retrans` bounds the wait.
- **A tmpfs volume for data that must survive.** It is emptied when the last container using it stops.
- **Passwords in `o`.** `docker volume inspect` shows them to anyone with access to the daemon.
```
