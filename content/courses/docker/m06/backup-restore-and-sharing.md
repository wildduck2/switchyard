---
id: backup-restore-and-sharing
title: Backup, restore, and sharing volumes
summary: A volume is only as safe as its last backup, and Docker has no `volume backup` command. The trick is a short-lived helper container that mounts the volume and a host folder and runs `tar`. Learn to back up, restore and migrate volumes that way, and to share one volume between containers safely.
minutes: 15
objectives:
  - Back up a volume to a tar file through a helper container and a bind mount
  - Restore a backup into a new volume, and check it
  - Share a volume between containers, read-write and read-only, and with `--volumes-from`
  - Know when a backup needs the application stopped
sources:
  - title: "Volumes: back up, restore, or migrate data volumes"
    url: https://docs.docker.com/engine/storage/volumes/#back-up-restore-or-migrate-data-volumes
  - title: "Volumes: mount a volume subdirectory"
    url: https://docs.docker.com/engine/storage/volumes/#mount-a-volume-subdirectory
  - title: "docker container run: --volumes-from"
    url: https://docs.docker.com/reference/cli/docker/container/run/#volumes-from
resources:
  - title: "Volumes: populate a volume using a container"
    url: https://docs.docker.com/engine/storage/volumes/#populate-a-volume-using-a-container
    kind: docs
    note: "The copy rule again, from the angle of seeding a volume on purpose."
  - title: "docker container cp"
    url: https://docs.docker.com/reference/cli/docker/container/cp/
    kind: reference
    note: "Another way in and out: copy files between a container that mounts the volume and the host."
  - title: "GNU tar manual"
    url: https://www.gnu.org/software/tar/manual/tar.html
    kind: reference
    note: "The full tar reference. Alpine's BusyBox tar supports the options used here: c, x, t, f and -C."
  - title: "Back up PostgreSQL (pg_dump)"
    url: https://www.postgresql.org/docs/current/backup-dump.html
    kind: docs
    note: "Why databases want a logical dump, not a copy of their data folder while they are running."
---

## A helper container does the work

Docker has no command to export a volume, but it does not need one. Start a throwaway container that mounts the volume **and** a host folder, and let `tar` copy from one to the other:

```sh
mkdir -p /root/lab/m06/backup
docker run --rm \
  -v appdata:/data:ro \
  -v /root/lab/m06/backup:/backup \
  alpine:3.22 tar cf /backup/appdata.tar -C /data .
```

- `-v appdata:/data:ro` mounts the volume, read-only because a backup should never change it.
- `-v /root/lab/m06/backup:/backup` is a bind mount, so the tar file lands on the host.
- `tar cf ... -C /data .` archives the volume's contents with paths relative to its root (`./msg.txt`), which makes restoring into any folder easy.
- `--rm` removes the helper when `tar` finishes.

```diagram volume-backup
```

```console
$ tar tf /root/lab/m06/backup/appdata.tar
./
./msg.txt
```

## Restore, migrate, verify

Restoring is the same trick in reverse, into a new, empty volume:

```sh
docker volume create appdata-restore
docker run --rm \
  -v appdata-restore:/data \
  -v /root/lab/m06/backup:/backup:ro \
  alpine:3.22 tar xf /backup/appdata.tar -C /data
docker run --rm -v appdata-restore:/data alpine:3.22 cat /data/msg.txt
```

To **migrate** a volume to another machine, copy the tar file there (`scp`, a USB stick) and restore it. A backup you have never restored is a hope, not a backup: restoring into a scratch volume and reading a file back, as above, is the cheapest test there is.

```quiz
id: tar-c
question: Why does the backup command use `tar cf ... -C /data .` rather than `tar cf ... /data`?
options:
  - It is faster
  - text: Paths in the archive are relative to the volume's root, so it can be unpacked into any mount point
    correct: true
  - "`-C` compresses the archive"
  - tar cannot read absolute paths
explain: With `/data` the archive holds `data/msg.txt`, which only restores cleanly into a container that mounts at `/data`.
```

## Consistency: stop the writer

`tar` copies files one by one. If an application writes while the backup runs, the archive can hold a mix of old and new files, which for a database means a corrupt copy. Either stop the application's container during the backup (`docker stop`, back up, `docker start`), or use the application's own tool, such as `pg_dump` for PostgreSQL, that produces a consistent export while it runs.

```quiz
id: backup-consistency
question: What is the risk of backing up a running database's volume with tar?
options:
  - tar cannot read volumes that are in use
  - text: Files change during the copy, so the archive may be inconsistent
    correct: true
  - The database stops
  - The volume is deleted
explain: Stop the container first, or use the database's dump tool.
```

## Sharing a volume

One volume can be mounted into many containers at once. All of them see the same files, live:

```sh
docker volume create shared
docker run -d --name writer --mount src=shared,dst=/data alpine:3.22 \
  sh -c 'while true; do date +%s >> /data/ticks; sleep 1; done'
docker run -d --name reader --mount src=shared,dst=/data,ro alpine:3.22 sleep 1d
docker exec reader tail -n 2 /data/ticks
```

Give every container that only needs to read a **read-only** mount. Docker does not coordinate writers: two containers writing the same file at once corrupt it just as two processes on one machine would.

`--volumes-from CONTAINER` is a shortcut that mounts every volume of another container at the same paths, which is handy for helper containers:

```sh
docker run --rm --volumes-from writer -v /root/lab/m06/backup:/backup alpine:3.22 \
  tar cf /backup/shared.tar -C /data .
```

`volume-subpath` (Lesson 2) is the other sharing tool: one volume, a separate folder per container.

```command
id: backup-cmd
question: With a throwaway `alpine:3.22` container, archive the contents of the volume `pgdata`, mounted read-only at `/data`, into `/backup/pgdata.tar`, where `/backup` is the host's current folder bind-mounted with `-v "$(pwd)":/backup`.
accept:
  - docker run --rm -v pgdata:/data:ro -v "$(pwd)":/backup alpine:3.22 tar cf /backup/pgdata.tar -C /data .
  - docker run --rm -v "$(pwd)":/backup -v pgdata:/data:ro alpine:3.22 tar cf /backup/pgdata.tar -C /data .
pattern: '^docker (container )?run --rm (-v pgdata:/data:ro -v "\$\(pwd\)":/backup|-v "\$\(pwd\)":/backup -v pgdata:/data:ro) alpine:3\.22 tar (-)?cf /backup/pgdata\.tar -C /data \.$'
```

```mistakes
- **Never testing a restore.** Restore into a scratch volume and read something back.
- **Backing up a busy database with tar.** Stop it or use its dump tool.
- **Mounting the volume writable in the backup container.** Use `:ro`.
- **Archiving absolute paths** (`tar cf x.tar /data`), then restoring into the wrong folder.
- **Several writers on one volume** without the application being built for it.
```

## Practice

```task
id: backup-restore
title: Back up and restore a volume
goal: |
  The button below makes sure the volume `appdata` holds `/msg.txt` with `persisted`. Back it up into `/root/lab/m06/backup/appdata.tar` with an `alpine:3.22` helper container, with paths relative to the volume root. Then restore that file into a new volume `appdata-restore`.
setup: |
  docker volume create appdata >/dev/null
  docker run --rm -v appdata:/data alpine:3.22 sh -c 'echo persisted > /data/msg.txt'
  mkdir -p /root/lab/m06/backup
checks:
  - name: The archive holds ./msg.txt
    run: tar tf /root/lab/m06/backup/appdata.tar | grep -cx '\./msg\.txt'
    expect: "1"
  - name: appdata-restore has the restored file
    run: docker run --rm -v appdata-restore:/d alpine:3.22 cat /d/msg.txt
    expect: persisted
solution: |
  mkdir -p /root/lab/m06/backup
  docker run --rm -v appdata:/data:ro -v /root/lab/m06/backup:/backup alpine:3.22 tar cf /backup/appdata.tar -C /data .
  docker volume create appdata-restore
  docker run --rm -v appdata-restore:/data -v /root/lab/m06/backup:/backup:ro alpine:3.22 tar xf /backup/appdata.tar -C /data
```

```task
id: share-volume
title: One writer, one reader
goal: |
  Create a volume `shared`. Run `writer` in the background, appending the output of `date +%s` to `/data/ticks` every second, with `shared` at `/data`. Run `reader` in the background (`sleep 1d`) with the same volume mounted **read-only** at `/data`.
checks:
  - name: reader sees the ticks growing
    run: a=$(docker exec reader sh -c 'wc -l < /data/ticks' 2>/dev/null); sleep 2; b=$(docker exec reader sh -c 'wc -l < /data/ticks' 2>/dev/null); [ -n "$a" ] && [ "$b" -gt "$a" ] && echo growing
    expect: growing
  - name: reader cannot write
    run: docker exec reader sh -c 'touch /data/x 2>/dev/null && echo writable || echo read-only'
    expect: read-only
  - name: Both use the shared volume
    run: docker inspect -f '{{range .Mounts}}{{.Name}}:{{.RW}}{{end}}' writer reader | tr '\n' ' '
    expect: shared:true shared:false
solution: |
  docker volume create shared
  docker run -d --name writer --mount src=shared,dst=/data alpine:3.22 sh -c 'while true; do date +%s >> /data/ticks; sleep 1; done'
  docker run -d --name reader --mount src=shared,dst=/data,ro alpine:3.22 sleep 1d
  sleep 2
```

```exercise
id: backup-script
title: A reusable backup script
prompt: |
  Write `backup.sh VOLUME DEST_DIR`. It archives the contents of `VOLUME` into `DEST_DIR/VOLUME.tar`, creating `DEST_DIR` if needed, with paths relative to the volume root. It must mount the volume read-only and leave no container behind.

  The checker fills a volume `bk-src` with `a.txt` and `sub/b.txt`, runs `sh backup.sh bk-src /root/lab/m06/bk-out`, and restores the result into a fresh volume.
file: /root/lab/m06/backup.sh
lang: shell
starter: |
  #!/bin/sh
  # usage: backup.sh VOLUME DEST_DIR
  vol="$1"
  dest="$2"
lint:
  - name: Removes its helper container
    match: 'docker (container )?run [^\n]*--rm'
  - name: Mounts the volume read-only
    match: '(:ro\b|,ro\b|,readonly\b)'
before: |
  rm -rf /root/lab/m06/bk-out
  docker volume rm -f bk-src bk-check >/dev/null 2>&1
  docker run --rm -v bk-src:/d alpine:3.22 sh -c 'mkdir -p /d/sub && echo alpha > /d/a.txt && echo beta > /d/sub/b.txt'
checks:
  - name: The archive has the files at its root
    run: sh /root/lab/m06/backup.sh bk-src /root/lab/m06/bk-out >/dev/null 2>&1; tar tf /root/lab/m06/bk-out/bk-src.tar 2>/dev/null | sed 's#^\./##' | grep -v '^$' | sort | tr '\n' ' '
    expect: a.txt sub/ sub/b.txt
  - name: It restores into a fresh volume
    run: docker run --rm -v bk-check:/d -v /root/lab/m06/bk-out:/b:ro alpine:3.22 sh -c 'tar xf /b/bk-src.tar -C /d && cat /d/a.txt /d/sub/b.txt'
    expect: |-
      alpha
      beta
  - name: No container is left using bk-src
    run: docker ps -aq --filter volume=bk-src | wc -l
    expect: "0"
solution: |
  #!/bin/sh
  # usage: backup.sh VOLUME DEST_DIR
  vol="$1"
  dest="$2"
  mkdir -p "$dest"
  docker run --rm -v "$vol":/data:ro -v "$dest":/backup alpine:3.22 tar cf "/backup/$vol.tar" -C /data .
```
