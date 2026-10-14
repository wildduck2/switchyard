---
id: backup-restore-and-sharing
title: Backup, restore, and sharing volumes
summary: "Docker has no volume backup command: a helper container mounts the volume and a host directory and runs tar. Run the docs' example with --volumes-from and --strip 1, archive with -C instead, check a restore by checksum, copy volume to volume through a pipe, use docker cp, back up PostgreSQL with pg_dump and with a stop, and share volumes, read-only and through --volumes-from, knowing which mount wins at a path."
minutes: 30
objectives:
  - Back up a volume with tar in a helper container, with --volumes-from or by name, and read the archive
  - Restore into a new volume, keep owners and modes, and prove the copy with checksums and a test start
  - Copy a volume through a pipe or with docker cp, without a file on the host
  - Back up a database consistently, with its dump tool or a stop
  - Share volumes read-write and read-only, and predict what --volumes-from mounts, in which mode, and which mount wins at a path
sources:
  - title: "Volumes: back up, restore, or migrate data volumes"
    url: https://docs.docker.com/engine/storage/volumes/#back-up-restore-or-migrate-data-volumes
  - title: "Volumes: mount a volume subdirectory"
    url: https://docs.docker.com/engine/storage/volumes/#mount-a-volume-subdirectory
  - title: "docker container run: --volumes-from"
    url: https://docs.docker.com/reference/cli/docker/container/run/#volumes-from
resources:
  - title: "pg_dump"
    url: https://www.postgresql.org/docs/current/app-pgdump.html
    kind: reference
    note: "PostgreSQL's dump tool: consistent backups of a running database."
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

Docker has no command to export a volume. "Volumes are useful for backups, restores, and migrations. Use the `--volumes-from` flag to create a new container that mounts that volume" (from the docs, *Volumes*): a short-lived container mounts the volume and a host directory, and `tar` copies from one to the other.

### The docs' example

The docs create a container with an anonymous volume at `/dbdata`, using `ubuntu`:

```console runnable
$ docker run -v /dbdata --name dbstore ubuntu:24.04 /bin/bash; docker ps -a --format '{{.Names}} {{.Status}}'; docker inspect -f '{{range .Mounts}}{{.Name}} {{.Destination}}{{end}}' dbstore
dbstore Exited (0) Less than a second ago
25eed0964d1ebb2556a54dd5a29cb868d1cb77dcf8d32a80f5ccbe0053cd0c50 /dbdata
```

- **`Exited (0)`**: `/bin/bash` with no terminal exits at once. The container never needs to run: it only holds the volume.
- **The volume**: anonymous, at `/dbdata`.

Some data, written through `--volumes-from`, with one file owned by uid 1000 and mode `640`:

```console runnable
$ docker run --rm --volumes-from dbstore ubuntu:24.04 bash -c 'echo hello > /dbdata/a.txt; mkdir /dbdata/sub; echo deep > /dbdata/sub/b.txt; chown 1000:1000 /dbdata/a.txt; chmod 640 /dbdata/a.txt'
```

The backup, as the docs write it:

```console runnable
$ docker run --rm --volumes-from dbstore -v $(pwd):/backup ubuntu:24.04 tar cvf /backup/backup.tar /dbdata
tar: Removing leading `/' from member names
/dbdata/
/dbdata/a.txt
/dbdata/sub/
/dbdata/sub/b.txt
```

- **`--volumes-from dbstore`**: the new container gets `dbstore`'s volume at `/dbdata`.
- **`-v $(pwd):/backup`**: a bind mount of the current host directory, so the archive lands on the host.
- **`tar cvf /backup/backup.tar /dbdata`**: `c` creates, `v` lists each file, `f` names the archive.
- **Removing leading `/` from member names**: GNU tar stores `dbdata/a.txt`, not `/dbdata/a.txt`, so extracting never writes to an absolute path.
- **`--rm`**: the helper is gone when `tar` exits.

```console runnable
$ ls -l backup.tar; tar tvf backup.tar
-rw-r--r-- 1 root root 10240 Oct 13 09:10 backup.tar
drwxr-xr-x root/root         0 2026-10-13 09:10 dbdata/
-rw-r----- ubuntu/ubuntu     6 2026-10-13 09:10 dbdata/a.txt
drwxr-xr-x root/root         0 2026-10-13 09:10 dbdata/sub/
-rw-r--r-- root/root         5 2026-10-13 09:10 dbdata/sub/b.txt
```

- **10240 bytes**: tar writes in 512-byte blocks and pads the archive to 10240 bytes, its default record size.
- **`ubuntu/ubuntu`** on `a.txt`: tar stores the owner as a number **and** a name. In the `ubuntu` container uid 1000 is the user `ubuntu`, and node1's `tar` prints the stored names.
- **`-rw-r-----`**: the mode is kept.

### Restore

The docs restore into a second container's anonymous volume:

```console runnable
$ docker run -v /dbdata --name dbstore2 ubuntu:24.04 /bin/bash; docker run --rm --volumes-from dbstore2 -v $(pwd):/backup ubuntu:24.04 bash -c "cd /dbdata && tar xvf /backup/backup.tar --strip 1"
dbdata/a.txt
dbdata/sub/
dbdata/sub/b.txt
```

- **`cd /dbdata && tar xvf /backup/backup.tar --strip 1`**: `x` extracts. **`--strip 1`** (short for `--strip-components=1`) drops the first part of each name, `dbdata/`, so `dbdata/a.txt` becomes `a.txt` in `/dbdata`.
- `dbdata/` itself isn't listed: with its first part removed, nothing is left of the name.

```console runnable
$ docker run --rm --volumes-from dbstore2 ubuntu:24.04 ls -lnR /dbdata
/dbdata:
total 8
-rw-r----- 1 1000 1000    6 Oct  5 14:05 a.txt
drwxr-xr-x 2    0    0 4096 Oct  5 14:05 sub

/dbdata/sub:
total 4
-rw-r--r-- 1 0 0 5 Oct  5 14:05 b.txt
```

Owner `1000 1000` and mode `-rw-r-----` came back: tar running as root restores the stored owners. Without `--strip 1`:

```console runnable
$ docker run --rm --volumes-from dbstore2 -v $(pwd):/backup ubuntu:24.04 bash -c "cd /dbdata && tar xf /backup/backup.tar"; docker run --rm --volumes-from dbstore2 ubuntu:24.04 find /dbdata
/dbdata
/dbdata/a.txt
/dbdata/dbdata
/dbdata/dbdata/a.txt
/dbdata/dbdata/sub
/dbdata/dbdata/sub/b.txt
/dbdata/sub
/dbdata/sub/b.txt
```

**`/dbdata/dbdata`**: the archive's paths start with `dbdata/`, extracted inside `/dbdata`.

```console runnable
$ docker inspect -f '{{range .Mounts}}{{.Name}}{{end}}' dbstore dbstore2
25eed0964d1ebb2556a54dd5a29cb868d1cb77dcf8d32a80f5ccbe0053cd0c50
a04ea83445c47f81d71d529975bdbc25d614725bd6d1b60db98bf0380c5bb46d
```

Two containers, two anonymous volumes: the data now lives in both.

```diagram volume-backup
```

### -C instead of --strip

With a named volume, mount it directly and archive **from inside** it with `-C`, so the names start with `./`:

```console runnable
$ docker run --rm -v appdata:/data:ro -v $(pwd):/backup alpine:3.22 tar czf /backup/appdata.tgz -C /data .; ls -l appdata.tgz; tar tzvf appdata.tgz
-rw-r--r-- 1 root root 200410 Oct 13 09:16 appdata.tgz
drwxr-xr-x root/root         0 2026-10-13 09:16 ./
-rw-r--r-- root/root         6 2026-10-13 09:16 ./msg.txt
lrwxrwxrwx root/root         0 2026-10-13 09:16 ./link -> msg.txt
drwxr-xr-x 1000/1000         0 2026-10-13 09:16 ./img/
-rw-r--r-- 1000/1000    200000 2026-10-13 09:16 ./img/blob.bin
```

- **`-v appdata:/data:ro`**: the volume, read-only: a backup never needs to write.
- **`-C /data .`**: change into `/data`, archive `.`. The names are `./msg.txt`, `./img/blob.bin`, and restore into any directory without `--strip`.
- **`z`**: gzip. 200 kB of random bytes don't compress: **200410** bytes.
- **`1000/1000`**: BusyBox's `tar` in `alpine` stores the numbers; there are no names for uid 1000 in `alpine`.
- **`./link -> msg.txt`**: a symbolic link is stored as a link.

```console runnable
$ docker volume create appdata-restore >/dev/null; docker run --rm -v appdata-restore:/data -v $(pwd):/backup:ro alpine:3.22 tar xzf /backup/appdata.tgz -C /data; for v in appdata appdata-restore; do docker run --rm -v $v:/data:ro alpine:3.22 sh -c 'cd /data && find . -type f | sort | xargs sha256sum | sha256sum'; done
066a4a02064d3503758dd333ff726c387b23c6b3e9ae9a2e6bfb1280e189bde8  -
066a4a02064d3503758dd333ff726c387b23c6b3e9ae9a2e6bfb1280e189bde8  -
```

Restored into a new volume, then compared: a checksum over every file's checksum, the same for both volumes. A backup you have never restored is a hope; this is the cheapest test there is.

```console runnable
$ docker run --rm -v appdata-restore:/data:ro alpine:3.22 ls -ln /data /data/img
/data:
total 8
drwxr-xr-x    2 1000     1000          4096 Oct  5 14:07 img
lrwxrwxrwx    1 0        0                7 Oct  5 14:07 link -> msg.txt
-rw-r--r--    1 0        0                6 Oct  5 14:07 msg.txt

/data/img:
total 196
-rw-r--r--    1 1000     1000        200000 Oct  5 14:07 blob.bin
```

Owners, the link and the directory, as they were.

```quiz
id: tar-c
question: Why does the backup use `tar czf ... -C /data .` rather than `tar czf ... /data`?
options:
  - text: "The names in the archive start at the volume's root, so it unpacks into any directory"
    correct: true
  - text: "It is faster"
    why: "Both read the same files."
  - text: "-C compresses the archive"
    why: "z compresses. -C changes directory."
  - text: "tar cannot read absolute paths"
    why: "It can, and strips the leading /, giving data/msg.txt."
explain: "With /data, the archive holds data/msg.txt, which needs --strip 1, or a mount at /, to restore cleanly."
```

### Without a file: volume to volume

`tar` can write to standard output and read from standard input, and `docker run -i` connects them:

```console runnable
$ docker run --rm -v appdata:/data:ro alpine:3.22 tar cz -C /data . | docker run --rm -i -v appcopy:/data alpine:3.22 tar xz -C /data; docker run --rm -v appcopy:/data:ro alpine:3.22 cat /data/msg.txt
hello
```

- **`tar cz -C /data .`**: no `f`, so the archive goes to stdout.
- **`docker run --rm -i … tar xz -C /data`**: `-i` keeps stdin open, and tar reads the archive from it into the new volume `appcopy`.

To **migrate** to another machine, put `ssh` in the middle of the same pipe: `… tar cz -C /data . | ssh otherhost docker run --rm -i -v appdata:/data alpine:3.22 tar xz -C /data`. Or copy the archive file there and restore it as above.

### docker cp

`docker cp` reads and writes the volumes of a container, even a container that never ran:

```console runnable
$ docker create --name holder -v appdata:/data alpine:3.22 >/dev/null; docker cp holder:/data/msg.txt -; echo; docker cp holder:/data - | tar t | head -4
msg.txt0000644000000000000000000000000615260727426010602 0ustar0000000000000000hello

data/
data/img/
data/img/blob.bin
data/link
```

- **`docker create`**: a container that mounts `appdata`, never started.
- **`docker cp holder:/data/msg.txt -`**: with `-` as the destination, the output is a **tar archive** on stdout, even for one file: the header (`msg.txt`, mode `0000644`, owner `0`, `ustar`) and then `hello`. The header's NUL bytes don't print.
- **`docker cp holder:/data - | tar t`**: the whole volume, named `data/…`.

```console runnable
$ echo 'from the host' > note.txt; docker cp note.txt holder:/data/; docker run --rm -v appdata:/data:ro alpine:3.22 cat /data/note.txt; docker rm holder >/dev/null
from the host
```

A file from the host into the volume, through the container. `docker cp` is fine for a few files; for a whole volume, `tar` in a helper keeps owners and modes under your control.

## Consistency: stop the writer

`tar` copies files one by one. If the application writes while the backup runs, the archive can hold one file from before a change and another from after it: for a database, a copy it may refuse to open. A PostgreSQL to try both safe ways:

```bash runnable
docker run -d --name db -e POSTGRES_PASSWORD=labpass -v pgdata:/var/lib/postgresql/data postgres:17-alpine
```

The application's own tool makes a consistent export while it runs:

```console runnable
$ docker exec db psql -U postgres -qc 'CREATE TABLE t (n int); INSERT INTO t SELECT generate_series(1,1000);'; docker exec db pg_dump -U postgres -t t postgres > t.sql; grep -c . t.sql; grep -m1 'COPY' t.sql
1035
COPY public.t (n) FROM stdin;
```

- **`pg_dump`**: the table as SQL, 1035 lines, with the rows in a **`COPY … FROM stdin`** block. It "makes consistent backups even if the database is being used concurrently" (from the PostgreSQL docs, *pg_dump*).

Or stop the container, copy the files, and start it again:

```console runnable
$ docker stop db >/dev/null; docker run --rm -v pgdata:/data:ro -v $(pwd):/backup alpine:3.22 tar czf /backup/pgdata.tgz -C /data .; docker start db >/dev/null; ls -l pgdata.tgz
-rw-r--r-- 1 root root 4528947 Oct 13 09:16 pgdata.tgz
```

4.5 MB, compressed. The test that matters, a second server on the restored volume:

```console runnable
$ docker volume create pgrestore >/dev/null; docker run --rm -v pgrestore:/data -v $(pwd):/backup:ro alpine:3.22 tar xzf /backup/pgdata.tgz -C /data; docker run -d --name db2 -v pgrestore:/var/lib/postgresql/data postgres:17-alpine >/dev/null; for i in $(seq 1 30); do docker exec db2 pg_isready -U postgres >/dev/null 2>&1 && break; sleep 1; done; docker exec db2 psql -U postgres -tAc 'SELECT count(*) FROM t'
1000
```

**1000** rows. `docker pause` is in between:

```console runnable
$ docker pause db >/dev/null; docker inspect -f '{{.State.Status}}' db; docker run --rm -v pgdata:/data:ro alpine:3.22 du -sh /data; docker unpause db >/dev/null
paused
38.4M	/data
```

- **`paused`**: the processes are frozen through the cgroup freezer, and nothing writes while the copy runs.
- The files are as they were at one instant, as after a power cut. Whether the application recovers from that depends on the application: `pg_dump`, or a stop, is the safe way.

```quiz
id: backup-consistency
question: What is the risk of backing up a running database's volume with tar?
options:
  - text: "Files change during the copy, so the archive may be inconsistent"
    correct: true
  - text: "tar cannot read volumes that are in use"
    why: "A volume can be mounted by any number of containers at once."
  - text: "The database stops"
    why: "Reading its files doesn't stop it."
explain: "Stop the container first, or use the database's dump tool, such as pg_dump."
```

## Sharing a volume

One volume can be mounted into many containers at once, and all of them see the same files, live:

```bash runnable
docker run -d --name writer --mount src=shared,dst=/data alpine:3.22 \
  sh -c 'while true; do date +%s >> /data/ticks; sleep 1; done'
docker run -d --name reader --mount src=shared,dst=/data,ro alpine:3.22 sleep 1d
```

```console runnable
$ docker exec reader tail -n 2 /data/ticks; docker exec reader sh -c 'echo x >> /data/ticks'
1791209257
1791209258
sh: can't create /data/ticks: Read-only file system
```

The reader sees the writer's last lines and can't write: **`Read-only file system`**.

```console runnable
$ docker inspect -f '{{.Name}} {{range .Mounts}}{{.Name}} RW={{.RW}}{{end}}' writer reader
/writer shared RW=true
/reader shared RW=false
```

The same volume, `RW=true` in one container and `RW=false` in the other: read-only is a property of the **mount**, not of the volume. Give every container that only reads a read-only mount. Docker doesn't coordinate writers: two containers writing one file at once corrupt it just as two processes on one host would.

### --volumes-from

"The `--volumes-from` flag mounts all the defined volumes from the referenced containers. You can specify more than one container by repetitions of the `--volumes-from` argument. The container ID may be optionally suffixed with `:ro` or `:rw` to mount the volumes in read-only or read-write mode, respectively. By default, Docker mounts the volumes in the same mode (read write or read only) as the reference container" (from the docs, *docker container run*).

```bash runnable
docker run -d --name binder -v /home/learner/lab/c:/host-c:ro -v appdata:/app alpine:3.22 sleep 1d
```

```console runnable
$ docker run --rm --volumes-from binder --volumes-from reader alpine:3.22 sh -c 'ls /host-c | head -2; ls /app | head -1; tail -n 1 /data/ticks'
appdata.tgz
note.txt
img
1791209258
```

From `binder`, the bind mount `/host-c` and the volume `/app`; from `reader`, `/data`. **All** mounts are copied, bind mounts included, at the same paths.

```console runnable
$ docker run --rm --volumes-from dbstore:ro ubuntu:24.04 touch /dbdata/x; docker run --rm --volumes-from dbstore --volumes-from dbstore2 ubuntu:24.04 true
touch: cannot touch '/dbdata/x': Read-only file system
```

- **`--volumes-from dbstore:ro`**: read-only, `Read-only file system`.
- **`dbstore` and `dbstore2`**, both with a volume at `/dbdata`: no error.

```console runnable
$ docker create --name vf --volumes-from binder:rw alpine:3.22 >/dev/null; docker inspect -f '{{range .Mounts}}{{.Type}} {{.Destination}} RW={{.RW}}{{println}}{{end}}' vf
volume /app RW=true
bind /host-c RW=false
```

**`:rw`** doesn't make `binder`'s read-only bind mount writable: **`RW=false`**. From the source, `daemon/volumes.go`:

```go
	// 2. Read volumes from other containers.
	for _, v := range ctr.HostConfig.VolumesFrom {
		containerID, mode, err := parser.ParseVolumesFrom(v)
		if err != nil {
			return errdefs.InvalidParameter(err)
		}

		c, err := daemon.GetContainer(containerID)
		if err != nil {
			return errdefs.InvalidParameter(err)
		}

		for _, m := range c.MountPoints {
			cp := &volumemounts.MountPoint{
				Type:        m.Type,
				Name:        m.Name,
				Source:      m.Source,
				RW:          m.RW && parser.ReadWrite(mode),
				Driver:      m.Driver,
				Destination: m.Destination,
				Propagation: m.Propagation,
				Spec:        m.Spec,
				CopyData:    false,
			}

			if cp.Source == "" {
				v, err := daemon.volumes.Get(ctx, cp.Name, volumeopts.WithGetDriver(cp.Driver), volumeopts.WithGetReference(ctr.ID))
				if err != nil {
					return err
				}
				cp.Volume = &volumeWrapper{v: v, s: daemon.volumes}
			}
			dereferenceIfExists(cp.Destination)
			mountPoints[cp.Destination] = cp
		}
	}
```

- **`RW: m.RW && parser.ReadWrite(mode)`**: `:ro` can remove write access; `:rw` can't add it.
- **`CopyData: false`**: the copy rule of *Named volumes* doesn't run again.
- **`mountPoints[cp.Destination] = cp`**: one entry per destination, so a later container's mount replaces an earlier one at the same path:

```console runnable
$ docker create --name xb --volumes-from xa --volumes-from reader alpine:3.22 >/dev/null; docker inspect -f '{{range .Mounts}}{{.Name}} {{.Destination}}{{end}}' xb; docker create --name xc --volumes-from reader --volumes-from xa alpine:3.22 >/dev/null; docker inspect -f '{{range .Mounts}}{{.Name}} {{.Destination}}{{end}}' xc
shared /data
appdata /data
```

`xa` has `appdata` at `/data`, `reader` has `shared` there. The **last** `--volumes-from` wins. Bind mounts and `-v` come after, in step 3 of the same function:

```console runnable
$ docker run --rm --volumes-from reader -v appdata:/data alpine:3.22 ls /data | head -2
img
link
```

`-v appdata:/data` replaced `reader`'s `/data`: `img` and `link` are `appdata`'s.

`--volumes-from` shares a container's volumes without naming them, which is how the docs' backup reaches an anonymous volume. With named volumes, `-v name:/path` says the same thing explicitly. The other sharing tool is a subpath, one directory of a volume per container (*Named volumes*).

```command
id: backup-cmd
question: With a throwaway `alpine:3.22` container, archive the contents of the volume `pgdata`, mounted read-only at `/data`, into `/backup/pgdata.tar`, where `/backup` is the host's current folder bind-mounted with `-v "$(pwd)":/backup`.
accept:
  - docker run --rm -v pgdata:/data:ro -v "$(pwd)":/backup alpine:3.22 tar cf /backup/pgdata.tar -C /data .
  - docker run --rm -v "$(pwd)":/backup -v pgdata:/data:ro alpine:3.22 tar cf /backup/pgdata.tar -C /data .
pattern: '^docker (container )?run --rm (-v pgdata:/data:ro -v "\$\(pwd\)":/backup|-v "\$\(pwd\)":/backup -v pgdata:/data:ro) alpine:3\.22 tar (-)?cf /backup/pgdata\.tar -C /data \.$'
```

```quiz
id: volumes-from-order
question: "`docker run --volumes-from a --volumes-from b -v data:/data …`, where `a` and `b` both have a volume at `/data`. What is mounted at `/data`?"
options:
  - text: "The volume data"
    correct: true
  - text: "a's volume"
    why: "b's would replace it, and -v replaces both."
  - text: "b's volume"
    why: "-v and bind mounts are applied after --volumes-from."
  - text: "Nothing: the container fails with a duplicate mount point"
    why: "Duplicates are refused between -v and --mount, not against --volumes-from."
explain: "--volumes-from is applied in order, the last one winning per path; -v and --mount are applied after."
```

## Practice

```task
id: backup-restore
title: Back up and restore a volume
goal: |
  The button below makes sure the volume `appdata` holds `/msg.txt` with `persisted`. Back it up into `~/lab/m06/backup/appdata.tar` with an `alpine:3.22` helper container, with paths relative to the volume root. Then restore that file into a new volume `appdata-restore`.
setup: |
  docker volume create appdata >/dev/null
  docker run --rm -v appdata:/data alpine:3.22 sh -c 'echo persisted > /data/msg.txt'
  mkdir -p /home/learner/lab/m06/backup
checks:
  - name: The archive holds ./msg.txt
    run: tar tf /home/learner/lab/m06/backup/appdata.tar | grep -cx '\./msg\.txt'
    expect: "1"
  - name: appdata-restore has the restored file
    run: docker run --rm -v appdata-restore:/d alpine:3.22 cat /d/msg.txt
    expect: persisted
solution: |
  mkdir -p /home/learner/lab/m06/backup
  docker run --rm -v appdata:/data:ro -v /home/learner/lab/m06/backup:/backup alpine:3.22 tar cf /backup/appdata.tar -C /data .
  docker volume create appdata-restore
  docker run --rm -v appdata-restore:/data -v /home/learner/lab/m06/backup:/backup:ro alpine:3.22 tar xf /backup/appdata.tar -C /data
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

```task
id: clone-volume
title: Clone a volume, owners and all
goal: |
  The button below fills the volume `src-vol`, with a directory owned by uid **1000**. Make a new volume `dst-vol` with exactly the same contents, owners included, **without writing any file on the host**.
hints:
  - "`tar` without `f` writes the archive to stdout; `docker run -i` passes stdin to the container."
  - "`docker run --rm -v src-vol:/data:ro alpine:3.22 tar c -C /data . | docker run --rm -i -v dst-vol:/data alpine:3.22 tar x -C /data`"
setup: |
  docker volume rm -f src-vol dst-vol >/dev/null 2>&1
  docker run --rm -v src-vol:/data alpine:3.22 sh -c 'echo v1 > /data/version; mkdir /data/uploads; head -c 50000 /dev/urandom > /data/uploads/a.bin; chown -R 1000:1000 /data/uploads' >/dev/null
checks:
  - name: dst-vol has the same files and contents
    run: for v in src-vol dst-vol; do docker run --rm -v $v:/data:ro alpine:3.22 sh -c 'cd /data && find . -type f | sort | xargs sha256sum' | sha256sum; done | uniq | wc -l
    expect: "1"
  - name: uploads is still owned by uid 1000
    run: docker run --rm -v dst-vol:/data:ro alpine:3.22 stat -c '%u' /data/uploads/a.bin
    expect: "1000"
solution: |
  docker run --rm -v src-vol:/data:ro alpine:3.22 tar c -C /data . | docker run --rm -i -v dst-vol:/data alpine:3.22 tar x -C /data
```

```exercise
id: backup-script
title: A reusable backup script
prompt: |
  Write `backup.sh VOLUME DEST_DIR`. It archives the contents of `VOLUME` into `DEST_DIR/VOLUME.tar`, creating `DEST_DIR` if needed, with paths relative to the volume root. It must mount the volume read-only and leave no container behind.

  The checker fills a volume `bk-src` with `a.txt` and `sub/b.txt`, runs `sh backup.sh bk-src ~/lab/m06/bk-out`, and restores the result into a fresh volume.
file: /home/learner/lab/m06/backup.sh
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
  rm -rf /home/learner/lab/m06/bk-out
  docker volume rm -f bk-src bk-check >/dev/null 2>&1
  docker run --rm -v bk-src:/d alpine:3.22 sh -c 'mkdir -p /d/sub && echo alpha > /d/a.txt && echo beta > /d/sub/b.txt'
checks:
  - name: The archive has the files at its root
    run: sh /home/learner/lab/m06/backup.sh bk-src /home/learner/lab/m06/bk-out >/dev/null 2>&1; tar tf /home/learner/lab/m06/bk-out/bk-src.tar 2>/dev/null | sed 's#^\./##' | grep -v '^$' | sort | tr '\n' ' '
    expect: a.txt sub/ sub/b.txt
  - name: It restores into a fresh volume
    run: docker run --rm -v bk-check:/d -v /home/learner/lab/m06/bk-out:/b:ro alpine:3.22 sh -c 'tar xf /b/bk-src.tar -C /d && cat /d/a.txt /d/sub/b.txt'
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

```mistakes Common mistakes
- **Never testing a restore.** Restore into a scratch volume, compare checksums, start the application on it.
- **Backing up a busy database with tar.** Stop it, or use its dump tool, such as `pg_dump`.
- **Mounting the volume writable in the backup container.** Use `:ro`.
- **Archiving absolute paths** (`tar cf x.tar /data`), then restoring into the wrong directory. Use `-C /data .`, or `--strip 1`.
- **Restoring as a non-root user.** Only root restores the stored owners.
- **Expecting `--volumes-from x:rw` to make x's read-only mounts writable.** It can only take write access away.
- **Several writers on one volume** without the application being built for it.
```
