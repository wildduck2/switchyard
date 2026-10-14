---
id: volumes-in-compose
title: Volumes and bind mounts in Compose
summary: Everything from the storage module works in Compose, with less typing and a few new rules. Learn to declare named volumes, write mounts in short and long syntax, use relative bind mounts, and understand exactly what `down` keeps and what `down -v` destroys.
minutes: 24
objectives:
  - Declare named volumes and see how Compose names them
  - Read `docker compose config` to see what a mount became before starting anything
  - Write volume, bind and tmpfs mounts in short and long syntax
  - Use relative bind mounts, and control whether a missing host path is created
  - Recognise an anonymous volume, and why it loses data across `down` and `up`
  - Set a volume's real name, labels and driver options
  - "Share a volume with `external: true`, which `down -v` will not touch"
  - Keep data across `down` and `up`, and remove it deliberately with `down -v`
sources:
  - title: "Compose file reference: volumes"
    url: https://docs.docker.com/reference/compose-file/volumes/
  - title: "Compose file reference: services.volumes"
    url: https://docs.docker.com/reference/compose-file/services/#volumes
  - title: docker compose down
    url: https://docs.docker.com/reference/cli/docker/compose/down/
resources:
  - title: "Volumes: use a volume with Docker Compose"
    url: https://docs.docker.com/engine/storage/volumes/#use-a-volume-with-docker-compose
    kind: docs
    note: "The storage docs' own Compose examples, including external volumes."
  - title: "Compose Watch"
    url: https://docs.docker.com/compose/how-tos/file-watch/
    kind: docs
    note: "Sync source changes into containers without bind mounts, and rebuild when dependencies change."
  - title: "Compose file reference: tmpfs"
    url: https://docs.docker.com/reference/compose-file/services/#tmpfs
    kind: reference
    note: "The short tmpfs key, next to the long mount syntax used in this lesson."
  - title: docker volume prune
    url: https://docs.docker.com/reference/cli/docker/volume/prune/
    kind: reference
    note: "What clears the anonymous volumes a repeated down and up leaves behind."
---

## Named volumes

```yaml
name: voldemo
services:
  db:
    image: redis:alpine
    command: ["redis-server", "--appendonly", "yes"]
    volumes:
      - redis-data:/data
  web:
    image: nginx:alpine
    ports: ["8111:80"]
    volumes:
      - ./html:/usr/share/nginx/html:ro
volumes:
  redis-data:
```

- Every named volume a service uses must be listed under the top-level `volumes:` key. Compose creates it as `<project>_<name>`, here `voldemo_redis-data`.
- `./html` is a **bind mount**, relative to the folder of the Compose file. That makes projects portable: the paths work wherever the folder is checked out.
- `:ro` works as with `-v`.

### Read it back before starting it

`docker compose config` prints the file as Compose understands it, with every short form expanded and every name worked out. Nothing is started, so it is the cheapest way to check a mount is what you meant:

```console runnable
$ docker compose config
name: voldemo
services:
  db:
    command:
      - redis-server
      - --appendonly
      - 'yes'
    image: redis:alpine
    networks:
      default: null
    volumes:
      - type: volume
        source: redis-data
        target: /data
        volume: {}
  web:
    image: nginx:alpine
    networks:
      default: null
    ports:
      - mode: ingress
        target: 80
        published: "8111"
        protocol: tcp
    volumes:
      - type: bind
        source: /home/learner/lab/m08/vol/html
        target: /usr/share/nginx/html
        read_only: true
        bind: {}
networks:
  default:
    name: voldemo_default
volumes:
  redis-data:
    name: voldemo_redis-data
```

Four things to read off it:

- **`volumes:` → `redis-data:` → `name: voldemo_redis-data`.** The `<project>_<name>` rule is not a guess you have to make — it is printed. The key stays `redis-data`, which is what services refer to; `name` is what the daemon will call it.
- **`source: ~/lab/m08/vol/html`.** The relative bind was resolved against the folder holding the Compose file, not the shell's working directory. `docker compose -f ~/lab/m08/vol/compose.yaml up` from anywhere on the machine mounts the same folder.
- **`read_only: true`.** This is what `:ro` became. Every short entry has turned into a long one, which is why the two syntaxes below are not two features.
- **`networks: default: name: voldemo_default`.** Volumes are not special: the same `<project>_` prefix is applied to the network.

### What exists once it is up

```console runnable
$ docker compose up -d
 Container voldemo-db-1 Starting
 Container voldemo-web-1 Started
 Container voldemo-db-1 Started
$ docker volume ls --filter label=com.docker.compose.project=voldemo
DRIVER    VOLUME NAME
local     voldemo_redis-data
```

The filter works because Compose labels what it creates, which is also how `down` later finds what to remove:

```console runnable
$ docker volume inspect voldemo_redis-data
[
    {
        "CreatedAt": "2026-10-08T11:18:42Z",
        "Driver": "local",
        "Labels": {
            "com.docker.compose.config-hash": "8977dfa27c2b89e420b43a91efcab4a88a9e5012f0777d20438f73639ee08312",
            "com.docker.compose.project": "voldemo",
            "com.docker.compose.version": "5.5.1",
            "com.docker.compose.volume": "redis-data"
        },
        "Mountpoint": "/var/lib/docker/volumes/voldemo_redis-data/_data",
        "Name": "voldemo_redis-data",
        "Options": null,
        "Scope": "local"
    }
]
```

- `com.docker.compose.project` is the project the volume belongs to, and what the `--filter` above matched.
- `com.docker.compose.volume` is the key from the file — `redis-data`, not the prefixed name. It is how Compose matches a declaration to a volume that already exists.
- `com.docker.compose.config-hash` is a fingerprint of the declaration. Change the volume's options in the file and the hash no longer matches what is on the machine, which is what lets Compose notice.
- `Options: null` means nothing was handed to the volume driver. `driver_opts` below is what fills it in.
- `Mountpoint` is where the bytes actually are, on whichever machine the daemon runs on — not necessarily the one you typed the command on.

The bind mount is not a volume and does not appear in `docker volume ls` at all. It shows up on the container:

```console runnable
$ docker inspect -f '{{range .Mounts}}{{.Type}} {{.Source}} -> {{.Destination}} rw={{.RW}}{{println}}{{end}}' voldemo-web-1
bind /home/learner/lab/m08/vol/html -> /usr/share/nginx/html rw=false
```

`rw=false` is the `:ro` arriving where it matters.

## Short and long syntax

The short syntax mirrors `-v`. The long syntax mirrors `--mount`, and supports every option:

```yaml
    volumes:
      - type: volume
        source: notes-data
        target: /data
      - type: bind
        source: ./config
        target: /etc/notes
        read_only: true
        bind:
          create_host_path: false
      - type: tmpfs
        target: /tmp/cache
        tmpfs:
          size: 8388608
```

One difference from plain `docker run --mount` matters: Compose **creates a missing bind source folder** by default, in both syntaxes. With `create_host_path: false` it fails loudly instead:

```console runnable
$ docker compose up -d
Error response from daemon: invalid mount config for type "bind": bind source path does not exist: /home/learner/lab/m08/notes/nope
```

Without it, a typo is silent. Here the file asks for `./confg`, and `up` succeeds:

```console runnable
$ docker compose up -d
 Container bindmiss-app-1 Started
$ ls -p
compose.yaml
confg/
```

The container is running with an empty folder where its configuration should be, and the only sign is a directory that was not there before.

```quiz
id: compose-bind-missing
question: A service bind-mounts `./certs` (short syntax) but the folder does not exist. What happens on `docker compose up`?
options:
  - text: Compose creates an empty `./certs` folder and mounts it
    correct: true
  - The service fails to start
  - Compose creates a named volume called certs
  - The mount is skipped
explain: 'Use the long syntax with `bind.create_host_path: false` when a missing folder should be an error.'
```

## Anonymous volumes

A volume entry with a target and no source is an **anonymous volume**:

```yaml
name: anon
services:
  app:
    image: alpine:3.22
    command: ["sleep", "1d"]
    volumes:
      - /scratch
```

`config` shows it as a volume mount with no `source`, and it needs no top-level declaration:

```console runnable
$ docker compose config | grep -A3 volumes:
    volumes:
      - type: volume
        target: /scratch
        volume: {}
```

The daemon gives it a 64-character id instead of a name:

```console runnable
$ docker compose up -d
 Container anon-app-1 Started
$ docker inspect -f '{{range .Mounts}}{{.Name}}{{end}}' anon-app-1
f739e0cdb46cd57c83d9015da9da918e5ef42aa92713282672c74913a8443201
```

They are worth recognising mainly so you can replace them, because they do not keep data across the one operation everybody assumes they do:

```console runnable
$ docker exec anon-app-1 sh -c 'echo kept > /scratch/note'
$ docker compose down
 Network anon_default Removed
$ docker compose up -d
 Container anon-app-1 Started
$ docker inspect -f '{{range .Mounts}}{{.Name}}{{end}}' anon-app-1
9c46d3119fbcb843dd5122867d4b9ee049f12cb75d028cfa00dbb8e1b4328d96
$ docker exec anon-app-1 cat /scratch/note
cat: can't open '/scratch/note': No such file or directory
```

Read that carefully, because two different things happened. The volume *was* kept — `down` without `-v` removes no volumes. What was not kept is the **attachment**: the second id is a different volume, so `up` created a fresh empty one and mounted that, and the first is still on the machine, still holding `note`, attached to nothing.

Which is also why `down -v` does not get you back to a clean machine:

```console runnable
$ docker compose down -v
 Network anon_default Removed
$ docker volume ls -q | grep -c f739e0cdb46c
1
```

`down -v` removes the volumes of the containers it is removing, plus the named volumes the file declares. The one left over from the earlier `up` is neither, so it stays, and only a prune clears it:

```console runnable
$ docker volume prune -f
Total reclaimed space: 10B
```

Every `down` and `up` of a project with an anonymous volume leaves one more behind. A **named** volume is reattached by name, so the data comes back and nothing accumulates — which is the whole argument for naming them.

```quiz
id: anon-orphan
question: A Compose service has `- /cache` in its volumes. You run `up`, `down`, then `up` again. What is on the machine?
options:
  - text: Two volumes — the new one the service is using, and the first one, now attached to nothing
    correct: true
  - One volume, reattached, with its contents intact
  - One volume, reattached, but emptied by `down`
  - No volumes, because `down` removed the first one
explain: "`down` keeps volumes but `up` does not reattach an anonymous one, so each cycle adds an orphan. `down -v` removes only the volume in use, and `docker volume prune` clears the rest."
```

## A tmpfs, two ways

A tmpfs mount is memory, never written to disk and gone with the container. The long syntax takes it as a mount type; the service-level `tmpfs:` key is the short form, and takes the engine's own options after a colon:

```yaml
services:
  app:
    image: alpine:3.22
    command: ["sleep", "1d"]
    tmpfs:
      - /tmp/scratch:size=8m
```

Both arrive as real tmpfs filesystems, and the size is visible from inside:

```console runnable
$ docker exec opts-app-1 sh -c "grep -E ' /cache | /tmp/scratch ' /proc/mounts"
tmpfs /cache tmpfs rw,relatime,size=16384k 0 0
tmpfs /tmp/scratch tmpfs rw,nosuid,nodev,noexec,relatime,size=8192k 0 0
```

`8m` became `size=8192k`, and the short key also brought `nosuid,nodev,noexec` — the engine's defaults for `--tmpfs`, which the long mount syntax does not add. If a tmpfs needs to hold something executable, that difference is the reason it does not.

## Naming, labelling and driver options

The top-level entry takes more than an empty key:

```yaml
volumes:
  cache:
    name: team-cache
    labels:
      owner: platform
    driver_opts:
      type: tmpfs
      device: tmpfs
      o: size=16m
```

- **`name:`** opts out of the `<project>_` prefix entirely. The volume is called exactly `team-cache`, which is how two projects share one volume without either of them being the owner.
- **`labels:`** are added to the ones Compose writes itself, so `docker volume ls --filter label=owner=platform` finds every volume a team owns across projects.
- **`driver_opts`** are handed to the volume driver untouched. For the built-in `local` driver they are `mount(8)` arguments, so this volume is a 16 MB tmpfs that happens to be addressed by name.

```console runnable
$ docker volume inspect team-cache
[
    {
        "CreatedAt": "2026-10-08T11:19:15Z",
        "Driver": "local",
        "Labels": {
            "com.docker.compose.config-hash": "889b436e9bf7acc31cba842d99bcefc157c7edef869ac07316eba20c3e7bef33",
            "com.docker.compose.project": "opts",
            "com.docker.compose.version": "5.5.1",
            "com.docker.compose.volume": "cache",
            "owner": "platform"
        },
        "Mountpoint": "/var/lib/docker/volumes/team-cache/_data",
        "Name": "team-cache",
        "Options": {
            "device": "tmpfs",
            "o": "size=16m",
            "type": "tmpfs"
        },
        "Scope": "local"
    }
]
```

`Options` is the `null` from earlier, filled in. `Name` has no prefix. `owner: platform` sits beside Compose's own labels rather than replacing them.

## External volumes

`external: true` says the volume already exists and is not this project's to manage:

```yaml
volumes:
  team-data:
    external: true
```

`config` shows what that means — a name, and no intention of creating it:

```console runnable
$ docker compose config | sed -n '/^volumes:/,$p'
volumes:
  team-data:
    name: team-data
    external: true
```

Note the name is `team-data`, with no project prefix: an external volume is referred to by its real name, since the point is that something else made it.

`down -v`, the command that exists to destroy a project's data, will not touch it:

```console runnable
$ docker compose down -v
 Network extdemo_default Removed
$ docker volume ls --filter name=team-data
DRIVER    VOLUME NAME
local     team-data
$ docker run --rm -v team-data:/d alpine:3.22 cat /d/note
survives
```

That is the reason to mark production data external, and it costs one failure mode: a missing external volume is an error rather than something Compose quietly creates.

```console runnable
$ docker compose up -d
external volume "nowhere-data" not found
```

## What down keeps, and down -v

Data in a **named** volume survives the whole lifecycle, because a name is something `up` can look up again:

```console runnable
$ docker compose exec db redis-cli set course docker
OK
$ docker compose down
$ docker compose up -d
$ docker compose exec db redis-cli get course
docker
```

| Command | Containers, networks | Named volumes | Anonymous volumes | External volumes |
| --- | --- | --- | --- | --- |
| `docker compose down` | removed | kept | kept, but orphaned | kept |
| `docker compose down -v` | removed | **removed** | **removed** — the one in use | kept |

"Kept, but orphaned" is the trap from the section above: kept on the machine, not kept as your data. `down -v` is the "start from scratch" button — handy for tests, and a disaster when typed on a server out of habit. Images the project built are removed only with `--rmi local`.

```quiz
id: down-v
question: After `docker compose down -v`, what is left of a project that had a named volume `pgdata`?
options:
  - The volume, detached
  - text: Nothing, apart from images and anything declared external
    correct: true
  - The containers, stopped
  - A backup of the volume
explain: "`-v` removes the project's named and anonymous volumes."
```

```command
id: down-v-cmd
question: Stop the Compose project in the current folder and remove its containers, networks and volumes.
accept:
  - docker compose down -v
  - docker compose down --volumes
pattern: '^docker compose down (-v|--volumes)$'
```

```mistakes
- **`down -v` on a machine with data you need.** Mark production volumes `external: true`.
- **Using a named volume without declaring it** at the top level. Compose refuses the file.
- **Anonymous volumes in a long-lived project.** Every `down` and `up` silently swaps in an empty one and leaves the old behind. Name them.
- **Typos in bind paths** that Compose happily creates as empty folders. `bind.create_host_path: false` turns that into an error.
- **Absolute bind paths** that only exist on your laptop. Keep them relative to the project, which resolves against the Compose file's folder.
- **Expecting the `tmpfs:` key and a `type: tmpfs` mount to behave identically.** The short key also sets `noexec`.
```

## Practice

```task
id: voldemo
title: Data that survives down and up
goal: |
  In `~/lab/m08/vol`, create `html/index.html` containing `compose bind mount`, and the `voldemo` Compose file from this lesson. Start it, store the key `course` with the value `docker` in Redis, then run `docker compose down` and `docker compose up -d` again.
checks:
  - name: The bind-mounted page is served
    run: curl -s localhost:8111
    expect: compose bind mount
    within: 20
  - name: The key survived down and up
    run: docker exec voldemo-db-1 redis-cli get course
    expect: docker
solution: |
  mkdir -p /home/learner/lab/m08/vol/html && cd /home/learner/lab/m08/vol
  echo 'compose bind mount' > html/index.html
  cat > compose.yaml <<'EOF'
  name: voldemo
  services:
    db:
      image: redis:alpine
      command: ["redis-server", "--appendonly", "yes"]
      volumes:
        - redis-data:/data
    web:
      image: nginx:alpine
      ports: ["8111:80"]
      volumes:
        - ./html:/usr/share/nginx/html:ro
  volumes:
    redis-data:
  EOF
  docker compose up -d
  sleep 2
  docker exec voldemo-db-1 redis-cli set course docker
  docker compose down
  sleep 1
  docker compose up -d
  cd ~
```

```task
id: voldemo-down
title: Remove the project and its data
goal: |
  Remove the `voldemo` project together with its volumes. The button below starts it if needed.
setup: |
  mkdir -p /home/learner/lab/m08/vol/html && cd /home/learner/lab/m08/vol
  [ -f html/index.html ] || echo 'compose bind mount' > html/index.html
  [ -f compose.yaml ] || printf 'name: voldemo\nservices:\n  db:\n    image: redis:alpine\n    volumes:\n      - redis-data:/data\nvolumes:\n  redis-data:\n' > compose.yaml
  docker compose up -d >/dev/null 2>&1
checks:
  - name: voldemo_redis-data is gone
    run: docker volume inspect voldemo_redis-data >/dev/null 2>&1 && echo still-there || echo removed
    expect: removed
  - name: No voldemo containers are left
    run: docker ps -aq --filter label=com.docker.compose.project=voldemo | wc -l
    expect: "0"
solution: |
  cd /home/learner/lab/m08/vol && docker compose down -v
  cd ~
```

```exercise
id: notes-mounts
title: Three mounts in long syntax
prompt: |
  Write the Compose file for the project `notes`, with one service `app` from `alpine:3.22` running `sleep 1d`, and three mounts in **long syntax**:

  - the named volume `notes-data` at `/data`
  - the folder `./config`, next to the Compose file, **read-only** at `/etc/notes`, and failing instead of creating the folder when it is missing
  - an **8 MB** tmpfs at `/tmp/cache`

  The checker creates `config/app.conf` and starts the project.
file: /home/learner/lab/m08/notes/compose.yaml
lang: yaml
starter: |
  name: notes
  services:
    app:
      image: alpine:3.22
      command: ["sleep", "1d"]
lint:
  - name: Uses the long syntax
    match: 'type: (volume|bind|tmpfs)'
  - name: Does not create a missing config folder
    match: 'create_host_path: false'
before: |
  mkdir -p /home/learner/lab/m08/notes/config && echo 'color=blue' > /home/learner/lab/m08/notes/config/app.conf
  cd /home/learner/lab/m08/notes && docker compose down -v >/dev/null 2>&1; true
checks:
  - name: The project starts with the three mounts
    run: cd /home/learner/lab/m08/notes && docker compose up -d >/dev/null 2>&1; docker inspect -f '{{range .Mounts}}{{.Type}}:{{.Name}}:{{.Destination}}:{{.RW}} {{end}}' notes-app-1 | tr ' ' '\n' | grep . | sort | tr '\n' ' '
    expect: bind::/etc/notes:false tmpfs::/tmp/cache:true volume:notes_notes-data:/data:true
  - name: The config is readable and the tmpfs is 8 MB
    run: docker exec notes-app-1 sh -c "cat /etc/notes/app.conf; grep ' /tmp/cache ' /proc/mounts | grep -o 'size=[0-9]*k'"
    expect: |-
      color=blue
      size=8192k
solution: |
  name: notes
  services:
    app:
      image: alpine:3.22
      command: ["sleep", "1d"]
      volumes:
        - type: volume
          source: notes-data
          target: /data
        - type: bind
          source: ./config
          target: /etc/notes
          read_only: true
          bind:
            create_host_path: false
        - type: tmpfs
          target: /tmp/cache
          tmpfs:
            size: 8388608
  volumes:
    notes-data:
```
