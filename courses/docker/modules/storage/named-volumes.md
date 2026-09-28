---
id: named-volumes
title: Named volumes
summary: A volume is storage that Docker manages for you, outside any container. Give it a name and it outlives every container that uses it. Learn to create, mount, inspect and remove volumes, the difference between `-v` and `--mount`, and the copy rule that pre-fills an empty volume from the image.
minutes: 16
objectives:
  - Create, list, inspect and remove volumes with `docker volume`
  - Mount a volume with `-v` and with `--mount`, and know when only `--mount` will do
  - Predict when Docker copies image files into a volume, and when it hides them
  - Mount volumes read-only, and mount a single subdirectory with `volume-subpath`
sources:
  - title: Volumes
    url: https://docs.docker.com/engine/storage/volumes/
  - title: Persisting container data
    url: https://docs.docker.com/get-started/docker-concepts/running-containers/persisting-container-data/
  - title: docker volume create
    url: https://docs.docker.com/reference/cli/docker/volume/create/
resources:
  - title: "Volumes: options for --mount"
    url: https://docs.docker.com/engine/storage/volumes/#options-for---mount
    kind: reference
    note: "Every volume mount option in one table: src, dst, ro, volume-subpath, volume-nocopy and volume-opt."
  - title: "Use a volume driver"
    url: https://docs.docker.com/engine/storage/volumes/#use-a-volume-driver
    kind: docs
    note: "Volumes backed by NFS, CIFS or block devices through the local driver's options."
  - title: "Compose file reference: volumes"
    url: https://docs.docker.com/reference/compose-file/volumes/
    kind: reference
    note: "The same named volumes, declared in a Compose file. [[compose]] uses them."
  - title: "docker volume inspect"
    url: https://docs.docker.com/reference/cli/docker/volume/inspect/
    kind: reference
    note: "Read a volume's driver, labels, options and mount point, with Go templates."
---

## Storage that outlives containers

A **volume** is a folder that Docker creates and manages outside every container. You mount it into a container at some path; whatever the application writes there goes into the volume, not into the writable layer. Remove the container and the volume stays, ready for the next one.

```sh
docker volume create appdata
docker volume ls
docker volume inspect appdata
```

```console
$ docker volume inspect appdata
[
    {
        "CreatedAt": "2026-09-27T12:31:10Z",
        "Driver": "local",
        "Labels": null,
        "Mountpoint": "/var/lib/docker/volumes/appdata/_data",
        "Name": "appdata",
        "Options": null,
        "Scope": "local"
    }
]
```

The `Mountpoint` is where the data sits on the daemon's host. Treat it as Docker's business: the documentation calls touching it directly "unsupported, undefined behavior". Read and write volume data through containers.

## Mounting: -v and --mount

Two flags do the same job:

```sh
docker run --rm -v appdata:/data alpine:3.22 sh -c 'echo persisted > /data/msg.txt'
docker run --rm --mount type=volume,src=appdata,dst=/data,ro alpine:3.22 cat /data/msg.txt
```

- `-v NAME:PATH[:OPTIONS]` is short. The first field decides the type: a plain name means a volume, a path starting with `/` or `.` means a bind mount (Lesson 4).
- `--mount type=volume,src=NAME,dst=PATH[,OPTIONS]` is explicit, and the documentation prefers it. Some options only exist there, such as `volume-subpath` and driver options.

If the volume named in either flag does not exist, Docker creates it on the spot. That is convenient, and it also means a typo in the name silently gives you a new, empty volume.

Add `ro` (or `readonly`) to mount a volume read-only. The application can read the data but any write fails with `Read-only file system`.

```quiz
id: v-type
question: What does `-v data:/var/lib/app` mount?
options:
  - text: A volume named `data`, created if it does not exist
    correct: true
  - The host folder `./data`
  - The host folder `/data`
  - A tmpfs
explain: A name without `/` or `.` is a volume. Write `./data` for a folder next to you.
```

## The copy rule

What happens when you mount a volume on a folder the image already has files in?

- **Empty volume**: Docker first **copies** the image's files at that path into the volume. The container sees them as usual, and now they live in the volume.
- **Non-empty volume**: the volume **hides** the image's files. The container sees only what the volume holds.

```console
$ docker run -d --name nginx-vol -v nginx-html:/usr/share/nginx/html nginx:alpine
$ docker run --rm -v nginx-html:/v alpine:3.22 ls /v
index.html
```

The fresh `nginx-html` volume was filled with nginx's default page, which is how databases and web servers start with sensible defaults on their first run. The copy happens once: later image versions do not update a volume that already has files. Add `volume-nocopy` to skip it.

```quiz
id: copy-rule
question: A volume that already holds `index.html` from last week is mounted on `/usr/share/nginx/html` of a new nginx image. Which `index.html` does nginx serve?
options:
  - The new image's
  - text: The one in the volume; the volume hides the image's files
    correct: true
  - Both, merged
  - None; the mount fails
explain: Only empty volumes are filled from the image.
```

## One folder of a volume

`volume-subpath` mounts a single subdirectory of a volume, which must already exist. Several containers can then share one volume without seeing each other's files:

```sh
docker volume create logs
docker run --rm --mount src=logs,dst=/logs alpine:3.22 mkdir -p /logs/app1 /logs/app2
docker run -d --name app1 --mount src=logs,dst=/var/log/app1,volume-subpath=app1 alpine:3.22 sleep 1d
```

`type=volume` is the default for `--mount`, so it can be left out, as here.

## Removing volumes

`docker volume rm NAME` deletes a volume and its data. It refuses while any container, running or stopped, still uses it:

```console
$ docker volume rm nginx-html
Error response from daemon: remove nginx-html: volume is in use - [2040f11bb378...]
```

Remove the container first. Lesson 3 covers cleaning up many volumes at once.

```command
id: ro-mount-cmd
question: Using `--mount`, run `alpine:3.22` with the volume `appdata` mounted read-only at `/data`, printing `/data/msg.txt` and removing the container afterwards.
accept:
  - docker run --rm --mount type=volume,src=appdata,dst=/data,ro alpine:3.22 cat /data/msg.txt
  - docker run --rm --mount type=volume,source=appdata,target=/data,readonly alpine:3.22 cat /data/msg.txt
  - docker run --rm --mount src=appdata,dst=/data,ro alpine:3.22 cat /data/msg.txt
pattern: '^docker (container )?run --rm --mount (type=volume,)?(src|source)=appdata,(dst|target|destination)=/data,(ro|readonly) alpine:3\.22 cat /data/msg\.txt$'
```

```mistakes
- **A typo in the volume name.** Docker quietly creates a new empty volume, and your data seems gone.
- **`-v data:/app` when you meant the folder `./data`.** Without `./` it is a volume.
- **Expecting a new image version to update files in an existing volume.** The copy happens only into an empty volume.
- **Editing files under `/var/lib/docker/volumes` directly.** Go through a container.
```

## Practice

```task
id: appdata
title: Data that outlives its container
goal: |
  Create a volume named `appdata`. From a throwaway (`--rm`) `alpine:3.22` container, write `persisted` into `/data/msg.txt` on that volume. The check reads it back from a new container with a read-only mount.
checks:
  - name: A new container reads persisted from the volume
    run: docker run --rm --mount type=volume,src=appdata,dst=/data,ro alpine:3.22 cat /data/msg.txt
    expect: persisted
  - name: No container was kept around
    run: docker ps -aq --filter volume=appdata | wc -l
    expect: "0"
solution: |
  docker volume create appdata
  docker run --rm -v appdata:/data alpine:3.22 sh -c 'echo persisted > /data/msg.txt'
```

```task
id: nginx-volume
title: A web root that survives redeploys
goal: |
  1. Run `nginx:alpine` in the background as `nginx-vol`, published on port **8088**, with a new volume `nginx-html` at `/usr/share/nginx/html`.
  2. From another container, replace `index.html` in that volume with `<h1>served from a volume</h1>`.
  3. Remove `nginx-vol`, and start `nginx-vol2` from the same image and volume on port **8089**.
hints:
  - "`docker run --rm -v nginx-html:/html alpine:3.22 sh -c 'echo \"<h1>served from a volume</h1>\" > /html/index.html'`"
checks:
  - name: The new container serves the page from the volume
    run: wget -qO- localhost:8089
    expect: <h1>served from a volume</h1>
    within: 20
  - name: nginx-vol2 uses the nginx-html volume
    run: docker inspect -f '{{range .Mounts}}{{.Type}} {{.Name}}{{end}}' nginx-vol2
    expect: volume nginx-html
  - name: nginx-vol is gone
    run: docker ps -aq --filter name='^nginx-vol$' | wc -l
    expect: "0"
solution: |
  docker run -d --name nginx-vol -p 8088:80 -v nginx-html:/usr/share/nginx/html nginx:alpine
  docker run --rm -v nginx-html:/html alpine:3.22 sh -c 'echo "<h1>served from a volume</h1>" > /html/index.html'
  docker rm -f nginx-vol
  docker run -d --name nginx-vol2 -p 8089:80 -v nginx-html:/usr/share/nginx/html nginx:alpine
```

```exercise
id: mount-rewrite
title: Rewrite with --mount and a subpath
prompt: |
  This script starts `app` with three `-v` flags. Rewrite it using **only `--mount`**, keeping the first two mounts as they are (`appconfig` stays read-only), and change the third so that only the subdirectory `app` of the `logs` volume appears at `/var/log/app`. Other folders in `logs` must stay invisible to `app`.

  The checker creates `logs` with the folders `app` and `other`, runs your script, and looks inside the container.
file: /root/lab/m06/run-app.sh
lang: shell
starter: |
  #!/bin/sh
  docker rm -f app >/dev/null 2>&1
  docker run -d --name app \
    -v appstate:/var/lib/app \
    -v appconfig:/etc/app:ro \
    -v logs:/var/log/app \
    alpine:3.22 sleep 1d
lint:
  - name: No -v or --volume flags
    not: '(^|\s)(-v|--volume)(\s|=)'
  - name: Uses volume-subpath
    match: 'volume-subpath=/?app'
before: |
  docker rm -f app >/dev/null 2>&1
  docker volume rm -f logs appstate appconfig >/dev/null 2>&1
  docker volume create appconfig >/dev/null
  docker run --rm -v logs:/l alpine:3.22 sh -c 'mkdir -p /l/app /l/other && echo private > /l/other/x.log'
checks:
  - name: The script starts app
    run: sh /root/lab/m06/run-app.sh >/dev/null 2>&1; docker inspect -f '{{.State.Running}}' app
    expect: "true"
  - name: The three mounts are there, config read-only
    run: docker inspect -f '{{range .Mounts}}{{.Name}}:{{.Destination}}:{{.RW}} {{end}}' app | tr ' ' '\n' | sort | tr '\n' ' '
    expect: appconfig:/etc/app:false appstate:/var/lib/app:true logs:/var/log/app:true
  - name: app writes into logs/app and cannot see logs/other
    run: docker exec app sh -c 'echo hi > /var/log/app/app.log; test ! -e /var/log/app/other && echo isolated'; docker run --rm -v logs:/l alpine:3.22 cat /l/app/app.log
    expect: |-
      isolated
      hi
solution: |
  #!/bin/sh
  docker rm -f app >/dev/null 2>&1
  docker run -d --name app \
    --mount type=volume,src=appstate,dst=/var/lib/app \
    --mount type=volume,src=appconfig,dst=/etc/app,ro \
    --mount type=volume,src=logs,dst=/var/log/app,volume-subpath=app \
    alpine:3.22 sleep 1d
```
