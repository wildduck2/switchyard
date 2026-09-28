---
id: volumes-in-compose
title: Volumes and bind mounts in Compose
summary: Everything from the storage module works in Compose, with less typing and a few new rules. Learn to declare named volumes, write mounts in short and long syntax, use relative bind mounts, and understand exactly what `down` keeps and what `down -v` destroys.
minutes: 15
objectives:
  - Declare named volumes and see how Compose names them
  - Write volume, bind and tmpfs mounts in short and long syntax
  - Use relative bind mounts, and control whether a missing host path is created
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

One difference from plain `docker run --mount` matters: Compose **creates a missing bind source folder** by default, in both syntaxes. A typo in `./confg` gives the container an empty folder. With `create_host_path: false` Compose fails loudly instead:

```console
Error response from daemon: invalid mount config for type "bind": bind source path does not exist: /root/lab/m08/notes/nope
```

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

## What down keeps, and down -v

Data in named volumes survives the whole lifecycle:

```console
$ docker compose exec db redis-cli set course docker
OK
$ docker compose down
$ docker compose up -d
$ docker compose exec db redis-cli get course
docker
```

| Command | Containers, networks | Named volumes | Anonymous volumes |
| --- | --- | --- | --- |
| `docker compose down` | removed | kept | kept |
| `docker compose down -v` | removed | **removed** | removed |

`down -v` is the "start from scratch" button: handy for tests, and a disaster when typed on a server out of habit. Images the project built are removed only with `--rmi local`.

A volume created outside the project can be used with `external: true`. Compose then never creates or deletes it, not even with `down -v`, which makes it a good choice for production data.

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
- **Typos in bind paths** that Compose happily creates as empty folders.
- **Absolute bind paths** that only exist on your laptop. Keep them relative to the project.
```

## Practice

```task
id: voldemo
title: Data that survives down and up
goal: |
  In `/root/lab/m08/vol`, create `html/index.html` containing `compose bind mount`, and the `voldemo` Compose file from this lesson. Start it, store the key `course` with the value `docker` in Redis, then run `docker compose down` and `docker compose up -d` again.
checks:
  - name: The bind-mounted page is served
    run: curl -s localhost:8111
    expect: compose bind mount
    within: 20
  - name: The key survived down and up
    run: docker exec voldemo-db-1 redis-cli get course
    expect: docker
solution: |
  mkdir -p /root/lab/m08/vol/html && cd /root/lab/m08/vol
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
  cd /root
```

```task
id: voldemo-down
title: Remove the project and its data
goal: |
  Remove the `voldemo` project together with its volumes. The button below starts it if needed.
setup: |
  mkdir -p /root/lab/m08/vol/html && cd /root/lab/m08/vol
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
  cd /root/lab/m08/vol && docker compose down -v
  cd /root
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
file: /root/lab/m08/notes/compose.yaml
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
  mkdir -p /root/lab/m08/notes/config && echo 'color=blue' > /root/lab/m08/notes/config/app.conf
  cd /root/lab/m08/notes && docker compose down -v >/dev/null 2>&1; true
checks:
  - name: The project starts with the three mounts
    run: cd /root/lab/m08/notes && docker compose up -d >/dev/null 2>&1; docker inspect -f '{{range .Mounts}}{{.Type}}:{{.Name}}:{{.Destination}}:{{.RW}} {{end}}' notes-app-1 | tr ' ' '\n' | grep . | sort | tr '\n' ' '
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
