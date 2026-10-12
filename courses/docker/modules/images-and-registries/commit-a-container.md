---
id: commit-a-container
title: Creating an image from a container
summary: "Turn a container's writable layer into an image with `docker container commit`: read `docker diff` line by line, see what a commit keeps (files, deletions, scratch files, the container's own command) and what it never takes (volume data), use every option, test which Dockerfile instructions `--change` accepts (two more than the docs list), watch the pause around a commit in the event stream, and flatten a container with `export` and `import`."
minutes: 30
objectives:
  - Read `docker diff` output, including changed folders and volume mount points
  - Commit a container with a message, an author and changed configuration, and predict what the image contains
  - Know which `--change` instructions are accepted and which are refused, and why
  - Explain the pause around a commit and when `--no-pause` is risky
  - Compare `commit` with `export` and `import`, and say when to write a Dockerfile instead
sources:
  - title: docker container commit
    url: https://docs.docker.com/reference/cli/docker/container/commit/
  - title: docker container diff
    url: https://docs.docker.com/reference/cli/docker/container/diff/
  - title: docker container export
    url: https://docs.docker.com/reference/cli/docker/container/export/
  - title: docker image import
    url: https://docs.docker.com/reference/cli/docker/image/import/
  - title: "Understanding the image layers: try it out"
    url: https://docs.docker.com/get-started/docker-concepts/building-images/understanding-image-layers/
resources:
  - title: "Dockerfile reference"
    url: https://docs.docker.com/reference/dockerfile/
    kind: reference
    note: "The instructions that --change takes, with their exact syntax."
  - title: "OCI image spec: image configuration"
    url: https://github.com/opencontainers/image-spec/blob/main/config.md
    kind: spec
    note: "The config fields a commit copies from the container and --change edits."
  - title: "Linux cgroup freezer"
    url: https://docs.kernel.org/admin-guide/cgroup-v2.html#core-interface-files
    kind: reference
    note: "cgroup.freeze, the kernel feature behind docker pause and the pause around a commit."
---

A Dockerfile is the normal way to make an image. But every container already has a writable layer full of changes, and `docker container commit` turns that layer into a new image layer: "It can be useful to commit a container's file changes or settings into a new image. This lets you debug a container by running an interactive shell, or export a working dataset to another server" (from the docs, *docker container commit*). This lesson commits a real container on Docker 29.8.1: what `docker diff` sees, what goes into the image and what doesn't, every option, which Dockerfile instructions `--change` accepts (more than the docs list), pausing, and `export` with `import`, which flatten a container into a one-layer image.

## What changed: `docker diff`

```console runnable
$ docker run -d --name snap -v snapdata:/data alpine:3.22 sleep 1d >/dev/null; docker exec snap sh -c 'apk add -q --no-cache curl; echo note > /root/note.txt; rm /etc/motd; echo kept > /data/kept.txt; echo scratch > /tmp/s.txt'; docker diff snap | head -20; docker diff snap | wc -l
C /root
A /root/note.txt
A /data
C /etc
C /etc/apk
C /etc/apk/world
D /etc/motd
C /usr
C /usr/bin
A /usr/bin/wcurl
A /usr/bin/curl
C /usr/lib
A /usr/lib/libpsl.so.5.3.5
A /usr/lib/libcares.so.2
A /usr/lib/libidn2.so.0.4.0
A /usr/lib/libzstd.so.1
A /usr/lib/libcurl.so.4
A /usr/lib/libbrotlidec.so.1.1.0
A /usr/lib/libidn2.so.0
A /usr/lib/libunistring.so.5
40
```

A container with a volume at `/data`, then five changes made with `docker exec`: install curl, write `/root/note.txt`, delete `/etc/motd`, write `/data/kept.txt` (in the volume) and `/tmp/s.txt`. `docker diff` lists every path that differs from the image, one per line, with a letter:

- **`A`**: added. `/root/note.txt`, `/usr/bin/curl`, and every library curl needed.
- **`C`**: changed. A folder is `C` when something inside it was added or deleted: `/root`, `/etc`, `/usr/bin`. `/etc/apk/world`, the list of installed packages, is a changed file.
- **`D`**: deleted. `/etc/motd`.

40 lines in all; the first 20 are shown. Most come from `apk add`.

```console runnable
$ docker diff snap | grep -E '^(A|C|D) /(root|etc/motd|tmp|data)'
C /tmp
A /tmp/s.txt
D /etc/motd
C /root
A /root/note.txt
A /data
```

Just the paths that matter here:

- **`A /tmp/s.txt`**: `/tmp` is an ordinary folder in the container's writable layer, so it's a change like any other.
- **`A /data`**: the folder `/data` was created in the writable layer as the mount point for the volume. `kept.txt`, inside the volume, isn't listed: a volume isn't part of the container's filesystem.

## Committing

```console runnable
$ docker commit -m 'add curl and a note' -a 'Lab <lab@example.com>' snap learn/snap:1
sha256:bb0e3d0352a6b99d5b614240a5d1be9a814b065bda506e60c75c06b3aa8da07d
```

`docker commit [OPTIONS] CONTAINER [REPOSITORY[:TAG]]`. It prints the new image's ID. The options:

- **`-m`, `--message`**: "Commit message".
- **`-a`, `--author`**: "Author (e.g., `John Hannibal Smith <hannibal@a-team.com>`)".
- **`-c`, `--change`**: "Apply Dockerfile instruction to the created image".
- **`--no-pause`**: "Disable pausing container during commit".

(The four descriptions are from the docs.) The container keeps running.

```console runnable
$ docker history --format '{{.CreatedBy}} | {{.Size}} | {{.Comment}}' learn/snap:1 | head -3; docker image inspect -f '{{.Author}} | {{json .Config.Cmd}}' learn/snap:1
sleep 1d | 5.47MB | add curl and a note
CMD ["/bin/sh"] | 0B | buildkit.dockerfile.v0
ADD alpine-minirootfs-3.22.6-aarch64.tar.gz … | 9.2MB | buildkit.dockerfile.v0
Lab <lab@example.com> | ["sleep","1d"]
```

- **The new top row of history**: `CREATED BY` is the container's command, `sleep 1d`. `SIZE` 5.47MB is the writable layer. `COMMENT` is the `-m` message.
- **The rows below**: alpine's own two steps, unchanged.
- **`Author`**: the `-a` value.
- **`Config.Cmd`**: `["sleep","1d"]`. **A commit keeps the container's configuration**: its command, environment and working directory become the image's defaults, unless `--change` says otherwise.

```console runnable
$ docker run --rm learn/snap:1 sh -c 'cat /root/note.txt; curl --version | head -1; ls /etc/motd; ls /data /tmp'
note
curl 8.14.1 (aarch64-alpine-linux-musl) libcurl/8.14.1 OpenSSL/3.5.8 zlib/1.3.2 brotli/1.1.0 zstd/1.5.7 c-ares/1.34.8 libidn2/2.3.7 libpsl/0.21.5 nghttp2/1.69.0
ls: /etc/motd: No such file or directory
/data:

/tmp:
s.txt
```

A new container from the image:

- **`note`**: the file written in the container is in the image.
- **`curl 8.14.1`**: so is the installed package.
- **`ls: /etc/motd: No such file or directory`**: the deletion is in the image too, as a whiteout (*Image layers and history*).
- **`/data:` is empty**: "Commits do not include any data contained in mounted volumes" (from the docs). The folder is there, `kept.txt` isn't.
- **`/tmp:` has `s.txt`**: everything in the writable layer is committed, including scratch files and caches. That's how commits grow.

```console runnable
$ docker image inspect -f '{{len .RootFS.Layers}} layers' alpine:3.22 learn/snap:1; docker image ls --format '{{.Repository}}:{{.Tag}} {{.Size}}' | grep -E '^(alpine:3.22|learn/snap:1) '
1 layers
2 layers
learn/snap:1 21.2MB
alpine:3.22 13.6MB
```

`alpine:3.22` has one layer, `learn/snap:1` two: one commit, one new layer on top. 21.2MB against 13.6MB.

## `--change`

"The `--change` option will apply `Dockerfile` instructions to the image that's created. Supported `Dockerfile` instructions: `CMD`|`ENTRYPOINT`|`ENV`|`EXPOSE`|`LABEL`|`ONBUILD`|`USER`|`VOLUME`|`WORKDIR`" (from the docs).

```console runnable
$ docker commit -c 'CMD ["curl", "--version"]' -c 'ENV MODE=lab' -c 'WORKDIR /root' -c 'EXPOSE 8080' -c 'LABEL stage=lab' -c 'USER nobody' snap learn/snap:2 >/dev/null && docker image inspect -f '{{json .Config}}' learn/snap:2 | jq -c '{Cmd, Env, WorkingDir, ExposedPorts, Labels, User}'
{"Cmd":["curl","--version"],"Env":["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin","MODE=lab"],"WorkingDir":"/root","ExposedPorts":{"8080/tcp":{}},"Labels":{"stage":"lab"},"User":"nobody"}
```

Six `-c` flags, one instruction each:

- **`CMD ["curl", "--version"]`**: replaces `sleep 1d`.
- **`ENV MODE=lab`**: added after `PATH`.
- **`WORKDIR /root`**, **`USER nobody`**: set.
- **`EXPOSE 8080`**: `ExposedPorts` `{"8080/tcp":{}}`, the protocol defaults to tcp.
- **`LABEL stage=lab`**: in `Labels`.

```console runnable
$ docker run --rm learn/snap:2 | head -1
curl 8.14.1 (aarch64-alpine-linux-musl) libcurl/8.14.1 OpenSSL/3.5.8 zlib/1.3.2 brotli/1.1.0 zstd/1.5.7 c-ares/1.34.8 libidn2/2.3.7 libpsl/0.21.5 nghttp2/1.69.0
write /dev/stdout: broken pipe
```

The new default command runs: curl's version. `head -1` closed the pipe after one line, so the CLI's next write failed: `write /dev/stdout: broken pipe`, harmless.

```console runnable
$ docker commit -c 'HEALTHCHECK --interval=5s CMD true' -c 'ONBUILD RUN echo child' -c 'ENTRYPOINT ["/bin/sh", "-c"]' -c 'VOLUME /cache' snap learn/snap:4 >/dev/null && docker image inspect -f '{{json .Config.Healthcheck}} {{json .Config.OnBuild}} {{json .Config.Entrypoint}} {{json .Config.Volumes}}' learn/snap:4
{"Test":["CMD-SHELL","true"],"Interval":5000000000} ["RUN echo child"] ["/bin/sh","-c"] {"/cache":{}}
```

The other four from the docs' list, plus one that isn't on it:

- **`HEALTHCHECK --interval=5s CMD true`**: accepted, although the docs' list doesn't have it. `Test` `["CMD-SHELL","true"]` (the shell form), `Interval` 5000000000 nanoseconds, 5 seconds.
- **`ONBUILD RUN echo child`**: stored as a trigger, for images built `FROM` this one.
- **`ENTRYPOINT ["/bin/sh", "-c"]`** and **`VOLUME /cache`**: set.

### What `--change` refuses

```console runnable
$ docker commit -c 'RUN echo hi' snap learn/snap:3; docker commit -c 'COPY a b' snap learn/snap:3; docker commit -c 'HEALTHCHECK CMD true' snap learn/snap:3
Error response from daemon: RUN is not a valid change command
Error response from daemon: COPY is not a valid change command
sha256:37f960092f1c266be0c1badd8526e3fb898cdee4f2fc7d5da8543b05bfc2bc4a
```

`RUN` and `COPY` are refused: `is not a valid change command`. A commit can only change configuration, never run a command or add files. The third, `HEALTHCHECK CMD true`, printed an image ID: accepted.

```console runnable
$ docker commit -c 'STOPSIGNAL SIGINT' -c 'ARG X=1' -c 'SHELL ["/bin/bash"]' snap learn/snap:5 2>&1; docker commit -c 'MAINTAINER lab' snap learn/snap:5 2>&1 | cut -c1-19
Error response from daemon: ARG is not a valid change command
Error response from
```

`STOPSIGNAL SIGINT` was accepted, then `ARG X=1` refused the whole commit. `-c` instructions are checked in order, and one bad one fails the commit.

```console runnable
$ docker commit -c 'STOPSIGNAL SIGINT' snap learn/snap:5 >/dev/null && docker image inspect -f '{{.Config.StopSignal}}' learn/snap:5; docker commit -c 'MAINTAINER lab' snap learn/snap:5; docker commit -c 'SHELL ["/bin/bash"]' snap learn/snap:5
SIGINT
Error response from daemon: MAINTAINER is not a valid change command
Error response from daemon: SHELL is not a valid change command
```

On their own: `STOPSIGNAL` works (`Config.StopSignal` is `SIGINT`), `MAINTAINER` and `SHELL` are refused.

| Accepted by `--change` on Docker 29.8.1 | Refused |
| --- | --- |
| `CMD`, `ENTRYPOINT`, `ENV`, `EXPOSE`, `LABEL`, `ONBUILD`, `USER`, `VOLUME`, `WORKDIR` (the docs' list), and `HEALTHCHECK`, `STOPSIGNAL` | `RUN`, `COPY`, `ARG`, `MAINTAINER`, `SHELL` |

## Pausing

"By default, the container being committed and its processes will be paused while the image is committed. This reduces the likelihood of encountering data corruption during the process of creating the commit. If this behavior is undesired, set the `--pause` option to false" (from the docs).

```console runnable
$ echo default:; cat /root/ev_default.txt; echo no-pause:; cat /root/ev_no-pause.txt
default:
pause
commit
unpause
no-pause:
commit
```

`docker events` recorded each commit: by default **`pause`, `commit`, `unpause`**: every process in the container is frozen while its writable layer is read, then thawed. With `--no-pause`, only `commit`: the processes keep running, and a file being written during the commit can be captured half-written.

```console runnable
$ docker commit --pause=false snap learn/snap:3 >/dev/null && echo committed; docker commit --no-pause snap learn/snap:3 >/dev/null && echo committed
committed
committed
```

The docs say `--pause` "option to false", the help lists `--no-pause`. Both work.

```console runnable
$ docker container commit --help | sed -n '/^Options/,$p'
Options:
  -a, --author string    Author (e.g., "John Hannibal Smith
                         <hannibal@a-team.com>")
  -c, --change list      Apply Dockerfile instruction to the created image
  -m, --message string   Commit message
      --no-pause         Disable pausing container during commit
```

`--help` lists only `--no-pause`: `--pause=false` is still accepted, but hidden.

```console runnable
$ docker commit snap learn/snap:7 >/dev/null; docker image inspect -f '{{.Container}} {{.Comment}} {{.Author}}' learn/snap:7; docker inspect -f '{{.Id}}' snap

template parsing error: template: :1:2: executing "" at <.Container>: map has no entry for key "Container"
b66bcc8b3d7bec04cfc7db83520d05511e3130385cb3d46e4e66ae4fa5f63559
```

The image doesn't record which container it came from: with the containerd image store, `image inspect` has no `Container` field, and the template fails (`map has no entry for key "Container"`). The last line is the container's ID, from `docker inspect`; the image has no field that holds it.

## `export` and `import`: a flat image

`docker export` writes a container's whole filesystem as one tar: every layer merged. `docker import` makes an image from such a tar. "The `docker export` command doesn't export the contents of volumes associated with the container. If a volume is mounted on top of an existing directory in the container, `docker export` exports the contents of the underlying directory, not the contents of the volume" (from the docs, *docker container export*).

```console runnable
$ docker export snap | tar -t | grep -c ''; docker export snap | docker import -c 'CMD ["sh"]' -m 'flattened' - learn/flat:1 | cut -c1-19; docker image inspect -f '{{len .RootFS.Layers}} layers {{json .Config.Cmd}} {{json .Config.Env}}' learn/flat:1; docker history --format '{{.CreatedBy}} | {{.Comment}}' learn/flat:1
548
sha256:983bb62adce1
1 layers ["sh"] null
 | flattened
```

- **548 entries**: the whole root filesystem, alpine's files and the container's changes merged.
- **`docker import -c 'CMD ["sh"]' -m 'flattened' - learn/flat:1`**: reads the tar from stdin (`-`); `-c` and `-m` work like `commit`'s. You can also "specify a `URL` or `-` (dash) to take data directly from `STDIN`" (from the docs, *docker image import*).
- **`1 layers`**: everything in one layer. Alpine's layer isn't shared any more.
- **`Env` `null`**: the tar holds files and nothing else. `PATH`, the user, the working directory, ports: all of the image config is lost, except what `-c` sets.
- **History**: one row, `CREATED BY` empty, the comment `flattened`.

| | `commit` | `export` + `import` |
| --- | --- | --- |
| Result | One new layer on the image's layers | One layer, all merged |
| Configuration | Kept from the container, `-c` changes it | Lost, only `-c` sets it |
| History | Kept, plus one row | One row |
| Base layers shared with other images | Yes | No |

```console runnable
$ docker rm -f -v snap >/dev/null; docker volume rm snapdata >/dev/null; docker rmi learn/snap:1 learn/snap:2 learn/snap:3 learn/flat:1 | grep -c Untagged
4
```

Cleanup: container, volume, and the four images.

```quiz
id: commit-volume
question: "A container has a volume at `/var/lib/data` with 2 GB in it, plus 50 MB of files written elsewhere. What does `docker commit` put in the new image?"
options:
  - Both, 2.05 GB
  - text: The 50 MB from the writable layer; the volume's data isn't included
    correct: true
  - Only the volume
  - Nothing, a running container can't be committed
explain: "\"Commits do not include any data contained in mounted volumes\" (from the docs). The mount point folder is committed, empty."
```

```quiz
id: change-run
question: "Which `--change` value does `docker commit` refuse?"
options:
  - "`HEALTHCHECK CMD true`"
  - "`STOPSIGNAL SIGINT`"
  - text: "`RUN apk add curl`"
    correct: true
  - "`ONBUILD RUN echo child`"
explain: "A commit changes only configuration. `RUN`, `COPY`, `ARG`, `MAINTAINER` and `SHELL` are refused; `HEALTHCHECK` and `STOPSIGNAL` work although the docs don't list them. `ONBUILD RUN` is a stored trigger, not a command run now."
```

```quiz
id: commit-cmd
question: "You commit a container that was started with `docker run -d alpine:3.22 sleep 1d`, with no `--change`. What is the new image's default command?"
options:
  - "`/bin/sh`, alpine's default"
  - text: "`sleep 1d`, the container's command"
    correct: true
  - None
  - "`docker commit`"
explain: The commit keeps the container's configuration, including its command. Set another one with `-c 'CMD [...]'`.
```

```quiz
id: import-config
question: "An image made with `docker export` and `docker import` has which `Env`?"
options:
  - The original image's, including `PATH`
  - The container's
  - text: None at all, unless `-c 'ENV ...'` sets one
    correct: true
  - Docker's default `PATH`
explain: An export holds only files. All of the configuration is lost in the round trip.
```

```command
id: commit-cmd-change
question: Commit the container `web` as `learn/web:2` with the default command `nginx -g "daemon off;"` in exec form and the message `fixed`.
accept:
  - "docker commit -c 'CMD [\"nginx\", \"-g\", \"daemon off;\"]' -m fixed web learn/web:2"
  - "docker container commit -c 'CMD [\"nginx\", \"-g\", \"daemon off;\"]' -m fixed web learn/web:2"
  - "docker commit -m fixed -c 'CMD [\"nginx\", \"-g\", \"daemon off;\"]' web learn/web:2"
pattern: '^docker (container )?commit ((-c|--change)[ =]''CMD \["nginx", ?"-g", ?"daemon off;"\]'' (-m|--message)[ =](fixed|"fixed"|''fixed'')|(-m|--message)[ =](fixed|"fixed"|''fixed'') (-c|--change)[ =]''CMD \["nginx", ?"-g", ?"daemon off;"\]'') web learn/web:2$'
```

```mistakes
- **Using commit instead of a Dockerfile.** Nobody can see how a committed layer was made, rebuild it, or update its base. Commit to debug or to rescue a state; then write the Dockerfile.
- **Committing secrets and caches.** Everything in the writable layer goes in: shell history, `/tmp`, package caches, a token you typed.
- **Expecting volume data in the image.** It's never there.
- **`--change 'RUN ...'`.** Refused. Run the command in the container first, then commit.
- **`export` + `import` to "shrink" an image.** It merges the layers, drops all configuration, and stops sharing base layers with other images.
- **`--no-pause` on a busy database.** The files can be captured mid-write.
```

## Practice

```task
id: snapshot
title: Commit a snapshot
goal: |
  Run a container named `snap-src` from `alpine:3.22` that writes the text `committed layer` into `/snapshot.txt`. Then commit it as the image `learn/snapshot:1.0`, whose default command is `cat /snapshot.txt`.
hints:
  - "`docker run --name snap-src alpine:3.22 sh -c 'echo \"committed layer\" > /snapshot.txt'`"
  - "Set the command with `-c 'CMD [\"cat\", \"/snapshot.txt\"]'`."
checks:
  - name: The image's command is cat /snapshot.txt
    run: docker image inspect -f '{{json .Config.Cmd}}' learn/snapshot:1.0
    expect: '["cat","/snapshot.txt"]'
  - name: Running it prints committed layer
    run: docker run --rm learn/snapshot:1.0
    expect: committed layer
solution: |
  docker run --name snap-src alpine:3.22 sh -c 'echo "committed layer" > /snapshot.txt'
  docker commit -c 'CMD ["cat", "/snapshot.txt"]' snap-src learn/snapshot:1.0
```

```task
id: read-diff
title: Make docker diff tell a story
goal: |
  Run a container named `changes` from `alpine:3.22` whose command creates `/opt/app/config.txt` containing `v1` and deletes `/etc/motd`. Then look at `docker diff changes`.
hints:
  - "`sh -c 'mkdir -p /opt/app && echo v1 > /opt/app/config.txt && rm /etc/motd'`"
checks:
  - name: docker diff shows the added file
    run: docker diff changes | grep -x 'A /opt/app/config.txt'
    expect: A /opt/app/config.txt
  - name: docker diff shows the deleted file
    run: docker diff changes | grep -x 'D /etc/motd'
    expect: D /etc/motd
solution: |
  docker run --name changes alpine:3.22 sh -c 'mkdir -p /opt/app && echo v1 > /opt/app/config.txt && rm /etc/motd'
  docker diff changes
```

```task
id: commit-meta
title: Commit with configuration
goal: |
  Commit the container `changes` from the previous task as `learn/config:1`, with:

  - environment variable `APP_ENV=prod`
  - working directory `/opt/app`
  - default command `cat config.txt`
  - the commit message `config snapshot`

  Running `learn/config:1` must print `v1`.
hints:
  - Repeat `-c` once per instruction.
setup: docker rm -f changes >/dev/null 2>&1; docker run --name changes alpine:3.22 sh -c 'mkdir -p /opt/app && echo v1 > /opt/app/config.txt && rm /etc/motd'
checks:
  - name: The image prints v1
    run: docker run --rm learn/config:1
    expect: v1
  - name: Env, working directory and message are set
    run: docker image inspect -f '{{range .Config.Env}}{{if eq . "APP_ENV=prod"}}env-ok {{end}}{{end}}{{.Config.WorkingDir}} {{.Comment}}' learn/config:1
    expect: env-ok /opt/app config snapshot
solution: docker commit -c 'ENV APP_ENV=prod' -c 'WORKDIR /opt/app' -c 'CMD ["cat", "config.txt"]' -m 'config snapshot' changes learn/config:1
```

```task
id: flatten
title: Flatten a container
goal: |
  Run a container named `flat-src` from `alpine:3.22` that writes `flat` into `/flat.txt`. Export it and import the tar as `learn/flat:1`, an image with **one** layer whose default command is `cat /flat.txt` and whose `PATH` is `/usr/bin:/bin`.
hints:
  - "`docker export flat-src | docker import -c ... - learn/flat:1`"
  - "An import has no `Env` at all, so set `-c 'ENV PATH=/usr/bin:/bin'` too."
checks:
  - name: learn/flat:1 has exactly one layer
    run: docker image inspect -f '{{len .RootFS.Layers}}' learn/flat:1
    expect: "1"
  - name: Its PATH is set and it prints flat
    run: echo "$(docker image inspect -f '{{json .Config.Env}}' learn/flat:1) $(docker run --rm learn/flat:1)"
    expect: '["PATH=/usr/bin:/bin"] flat'
solution: |
  docker run --name flat-src alpine:3.22 sh -c 'echo flat > /flat.txt'
  docker export flat-src | docker import -c 'ENV PATH=/usr/bin:/bin' -c 'CMD ["cat", "/flat.txt"]' - learn/flat:1
```
