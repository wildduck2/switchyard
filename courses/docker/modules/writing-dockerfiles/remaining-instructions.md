---
id: remaining-instructions
title: The rest of the Dockerfile
summary: "The instructions so far build most images. The rest cover what they cannot: downloads verified by checksum, sources checked out from Git, copies that keep directories or leave files out, a stricter shell, volumes, and instructions that run in someone else's build. Learn them, and the directives that go before everything else."
minutes: 20
objectives:
  - Place parser directives, and know what `syntax`, `escape` and `check` change
  - Use `ADD` for archives, URLs pinned with `--checksum`, and Git repositories at a ref
  - Copy with `COPY --parents`, `--exclude` and `--link`, and change the shell with `SHELL`
  - Know what `VOLUME`, `STOPSIGNAL` and `ONBUILD` put in an image, and what they do later
sources:
  - title: "Dockerfile reference: parser directives"
    url: https://docs.docker.com/reference/dockerfile/#parser-directives
  - title: "Dockerfile reference: ADD"
    url: https://docs.docker.com/reference/dockerfile/#add
  - title: "Dockerfile reference: COPY"
    url: https://docs.docker.com/reference/dockerfile/#copy
  - title: "Dockerfile reference: ONBUILD"
    url: https://docs.docker.com/reference/dockerfile/#onbuild
resources:
  - title: Dockerfile release notes
    url: https://docs.docker.com/build/buildkit/dockerfile-release-notes/
    kind: reference
    note: "Which Dockerfile version added each flag, for builders older than the one you use."
  - title: Custom Dockerfile syntax
    url: https://docs.docker.com/build/buildkit/frontend/
    kind: docs
    note: "What the syntax directive fetches, the stable and labs channels, and pinning a version."
  - title: "Best practices: ADD or COPY"
    url: https://docs.docker.com/build/building/best-practices/#add-or-copy
    kind: guide
    note: "When each one is the right choice, and why ADD with a checksum beats curl in a RUN."
  - title: "SHELL and pipefail"
    url: https://docs.docker.com/build/building/best-practices/#using-pipes
    kind: guide
    note: "Why a failing command in a pipe goes unnoticed, and the SHELL line that fixes it."
---

## Directives come first

A **parser directive** is a comment of the form `# name=value` that changes how the whole Dockerfile is read. Three exist:

| Directive | What it does |
| --- | --- |
| `# syntax=docker/dockerfile:1` | builds with the latest 1.x Dockerfile frontend from Docker Hub, instead of the one built into the builder |
| ``# escape=` `` | makes the backtick the line-continuation character instead of the backslash, for Windows paths such as `C:\app` |
| `# check=error=true` | configures the build checks, from the lesson on build checks |

Directives are looked for only at the very top. Once the parser has seen an instruction, a blank line or any other comment, a directive is an ordinary comment, and the file is read without it:

```console
$ cat Dockerfile
# escape=`
FROM alpine:3.22
RUN echo one `
  two
$ docker build --progress=plain . 2>&1 | grep ' one'
#5 [2/2] RUN echo one   two
#5 0.131 one two
$ sed -i '1i # a comment first' Dockerfile
$ docker build . 2>&1 | tail -1
ERROR: failed to build: failed to solve: dockerfile parse error on line 5: unknown instruction: two
```

Everything in this lesson works with the frontend built into Docker Engine 29. On an older builder, `# syntax=docker/dockerfile:1` brings the newer features without upgrading it.

## ADD: archives, URLs, and Git

The lesson on core instructions said to use `COPY` for files unless you need what only `ADD` does. This is what it does:

```diagram add-sources
ADD unpacks a local archive, copies a download as it is, and checks out a Git ref.
```

A **local archive**, `.tar` or compressed, is unpacked into the destination. A **download** is not, unless you add `--unpack=true`:

```dockerfile
FROM alpine:3.22
ADD tool.tar.gz /opt/local/
ADD --checksum=sha256:b8de0b8166eb6125f91f8bcea9b973a8ecc594156762b75abcdf37204fd2b32a \
    http://localhost:8000/tool-1.2.tar.gz /opt/remote/
```

```console
$ docker run --rm img find /opt -type f
/opt/remote/tool-1.2.tar.gz
/opt/local/bin/tool
```

`--checksum` is the reason to use `ADD` for downloads. Without it, BuildKit fetches the URL on every build and uses whatever the server returns. With it, a file with a different digest fails the build:

```console
$ docker build . 2>&1 | tail -1
ERROR: failed to build: failed to solve: digest mismatch sha256:e5ef952ac0aec7f5c1c1395a45c9ba416ef672fc1193656ffe8cded97afb7aaa: sha256:b8de0b8166eb6125f91f8bcea9b973a8ecc594156762b75abcdf37204fd2b32a
```

The first digest is what arrived and the second is what you asked for. A file BuildKit already holds with the right digest is used without downloading it again, even with `--no-cache`: the digest proves it is the same file.

A **Git URL** is checked out, at the ref after `#`: a branch, a tag or a commit, optionally followed by `:subdir`. The `.git` directory is left out unless you add `--keep-git-dir=true`, and `--checksum` takes the commit the ref must point to:

```dockerfile
ADD https://github.com/moby/buildkit.git#v0.33.0 /src/buildkit
ADD --keep-git-dir=true --checksum=96b66e0a00c4552885ecdd02b49868acbb35987e \
    http://localhost:8000/site.git#v1 /srv
```

```console
$ git ls-remote http://localhost:8000/site.git refs/tags/v1
96b66e0a00c4552885ecdd02b49868acbb35987e	refs/tags/v1
$ docker build . 2>&1 | tail -1
ERROR: failed to build: failed to solve: failed to load cache key: expected checksum to match 0123456789abcdef0123456789abcdef01234567, got 96b66e0a00c4552885ecdd02b49868acbb35987e
```

That build pinned a commit other than the one `v1` points to. A tag can be moved to another commit; a checksum cannot. Private repositories use an SSH address such as `git@github.com:org/repo.git#main` and the agent you pass with `docker build --ssh default`.

```quiz
id: add-remote-archive
question: "`ADD https://example.com/app-2.0.tar.gz /opt/` builds, but the image has `/opt/app-2.0.tar.gz` instead of the files inside it. Why?"
options:
  - text: "ADD unpacks local archives only; a download is copied as it is unless you add --unpack=true"
    correct: true
  - text: "The destination needs a trailing /app"
    why: "The destination is fine; downloads are not unpacked."
  - text: "ADD needs --checksum before it unpacks anything"
    why: "--checksum verifies the download; it does not unpack it."
  - text: "Only COPY unpacks archives"
    why: "COPY never unpacks anything."
explain: "Add --unpack=true, or unpack it in a RUN."
```

## COPY's other options

Besides `--chown` and `--chmod`, `COPY` takes three options that change what is copied and how. `ADD` takes `--exclude` and `--link` too.

- **`--exclude`** leaves out paths that match a pattern, for one instruction, where `.dockerignore` applies to the whole build.
- **`--parents`** keeps the directories of the source paths, which a wildcard otherwise flattens.
- **`--link`** copies into a layer of its own instead of on top of the previous ones.

```dockerfile
FROM alpine:3.22
COPY --parents src/*/config.yaml /out/
COPY --exclude=*.md --exclude=docs . /app/
```

```console
$ docker run --rm img find /out /app -type f
/out/src/api/config.yaml
/out/src/web/config.yaml
/app/src/api/config.yaml
/app/src/api/main.go
/app/src/web/config.yaml
/app/Dockerfile
```

Without `--parents`, both files are copied to `/out/config.yaml`, and the build keeps whichever came last, without a warning.

A linked layer does not depend on the layers before it, so BuildKit can reuse it from a cache even when an earlier step changed, and put it on top of a new base image without copying again. In return, it cannot see the earlier layers: if the destination is a symbolic link in them, `--link` does not follow it.

```command
id: copy-parents
question: "Write the Dockerfile instruction that copies every `services/*/package.json` into `/src/`, keeping each file's directories."
accept:
  - COPY --parents services/*/package.json /src/
pattern: '^COPY --parents services/\*/package\.json /src/?$'
placeholder: COPY …
```

## SHELL

Shell-form `RUN`, `CMD` and `ENTRYPOINT` run through `["/bin/sh", "-c"]`. `SHELL` changes that for the instructions after it. A common reason is a pipe: its result is the last command's, so a failed download piped into `tar` goes unnoticed. `pipefail` makes the pipe fail when any part fails:

```dockerfile
FROM alpine:3.22
RUN false | echo piped
SHELL ["/bin/sh", "-o", "pipefail", "-c"]
RUN false | echo piped again
```

```console
$ docker build . 2>&1 | tail -1
ERROR: failed to build: failed to solve: process "/bin/sh -o pipefail -c false | echo piped again" did not complete successfully: exit code: 1
```

The first `RUN` passed and printed `piped`. On Windows images, `SHELL ["powershell", "-Command"]` is the usual line.

## VOLUME

`VOLUME /data` records a path in the image's configuration. Every container from the image gets an anonymous volume there, unless `-v` or `--mount` puts something else at that path:

```console
$ docker inspect -f '{{json .Config.Volumes}}' img
{"/data":{}}
$ docker run -d --name c1 img sleep 1d
$ docker inspect -f '{{range .Mounts}}{{.Type}} {{.Destination}}{{end}}' c1
volume /data
```

Files a later `RUN` writes to `/data` stay in the image with BuildKit; the old builder threw them away, and older guides warn about that. The drawbacks are the ones [[storage]] showed for anonymous volumes: every `docker run` makes a new one, and they stay after the container unless it is removed with `-v` or ran with `--rm`. An image built `FROM` this one cannot undeclare the volume, which is why many images leave `VOLUME` out and let you choose a mount.

```quiz
id: volume-anon
question: "An image declares `VOLUME /var/lib/app`. You run it ten times with `docker run -d img`, then remove the containers with `docker rm -f`. What is left?"
options:
  - text: "Ten anonymous volumes, one per container"
    correct: true
  - text: "Nothing: volumes declared by an image are removed with the container"
    why: "Only docker rm -v, or --rm, removes a container's anonymous volumes."
  - text: "One volume, shared by all ten containers"
    why: "Each container gets its own anonymous volume."
  - text: "Ten bind mounts of /var/lib/app on the host"
    why: "VOLUME creates volumes, not bind mounts."
explain: "docker volume prune removes unused anonymous volumes."
```

## STOPSIGNAL, HEALTHCHECK, and MAINTAINER

- **`STOPSIGNAL SIGQUIT`** sets the signal `docker stop` sends first, in `.Config.StopSignal`. [[production]] covers why nginx uses `SIGQUIT` and how stopping works.
- **`HEALTHCHECK`** sets a command Docker runs to decide whether the container is healthy; [[production]] covers it too.
- **`MAINTAINER`** is deprecated, and the build checks say so: `MaintainerDeprecated: Maintainer instruction is deprecated in favor of using label`. Use `LABEL org.opencontainers.image.authors="…"`.

## ONBUILD

`ONBUILD` stores an instruction in the image without running it. It runs in the build of the next image that starts `FROM` this one, right after its `FROM`, with that build's context:

```dockerfile
FROM alpine:3.22
WORKDIR /app
ONBUILD COPY . /app/
ONBUILD RUN echo "built $(ls /app | wc -l) files" > /app/BUILT
CMD ["cat", "/app/BUILT"]
```

```console
$ docker build -t base .
$ docker inspect -f '{{json .Config.OnBuild}}' base
["COPY . /app/","RUN echo \"built $(ls /app | wc -l) files\" > /app/BUILT"]
$ cd ../app && cat Dockerfile
FROM base
$ docker build --progress=plain -t app . 2>&1 | grep ONBUILD
#6 [2/3] ONBUILD COPY . /app/
#7 [3/3] ONBUILD RUN echo "built $(ls /app | wc -l) files" > /app/BUILT
$ docker run --rm app
built 3 files
```

The three files are `app`'s Dockerfile, `one` and `two`. The triggers run once: `app` has no `OnBuild` of its own, so an image built `FROM app` runs nothing extra. `FROM` and `ONBUILD` itself cannot be triggers. Since a child's Dockerfile does not show what its base will do, `ONBUILD` suits bases made for one team's projects, and surprises everyone else; the official images dropped their `onbuild` variants years ago for that reason.

```quiz
id: onbuild-once
question: "`base` has `ONBUILD COPY . /app/`. `app` is `FROM base`, and `tool` is `FROM app`. Whose build context is copied into /app when `tool` is built?"
options:
  - text: "None: the trigger ran in app's build, and app does not pass it on"
    correct: true
  - text: "tool's, because ONBUILD runs in every descendant"
    why: "Triggers run in the next build only; they are not copied into the child's configuration."
  - text: "base's, stored when base was built"
    why: "ONBUILD stores the instruction, not files."
  - text: "Both app's and tool's"
    why: "The trigger ran once, in app's build."
explain: "/app holds what app's build copied, from app's context."
```

## Practice

```exercise
id: pinned-tool
title: A download you can trust
prompt: |
  Release 1.2 of **tool** is published at `http://localhost:8000/tool-1.2.tar.gz`, with the SHA-256

  `b8de0b8166eb6125f91f8bcea9b973a8ecc594156762b75abcdf37204fd2b32a`

  Write a Dockerfile, based on `alpine:3.22`, that downloads it, fails the build if the file is not that one, and unpacks it into `/opt/tool`, so that `/opt/tool/bin/tool` exists. Running the image runs the tool.

  The checker builds it in `/root/lab/m04/rest/tool`, then again after changing the file on the server.
file: /root/lab/m04/rest/tool/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22
lint:
  - name: Verifies the download
    match: '--checksum=sha256:b8de0b81'
setup: |
  mkdir -p /root/lab/m04/rest/www /root/lab/m04/rest/tool
  echo 'H4sIAAAAAAAC/+3SMQ7CMBBE0a19CmN6EjssOU+CIjkSwhIJ98emjGgdkPivme22mBnneyOVtVmv+s5smx/ui3oVq7KD57IOj/xS/tOY+19Tun21/y5s+u/PvhPb0n91x0NTJrBEM11jsq5swfpTcEYAAAAAAAAAAAAAAAAA/LgX2m/aowAoAAA=' | base64 -d > /root/lab/m04/rest/www/tool-1.2.tar.gz
  docker rm -f files >/dev/null 2>&1
  docker run -d --name files -p 8000:80 -v /root/lab/m04/rest/www:/usr/share/nginx/html:ro nginx:alpine >/dev/null
checks:
  - name: The image runs tool 1.2
    run: cd /root/lab/m04/rest/tool && docker build -q -t tool:1.2 . >/dev/null && docker run --rm tool:1.2
    expect: tool 1.2
  - name: The tool is unpacked into /opt/tool
    run: docker run --rm --entrypoint ls tool:1.2 /opt/tool/bin
    expect: tool
  - name: A changed download fails the build
    run: |-
      cd /root/lab/m04/rest && cp www/tool-1.2.tar.gz /tmp/tool.good && printf x >> www/tool-1.2.tar.gz
      docker builder prune -af >/dev/null
      docker build -q tool >/dev/null 2>&1; r=$?
      cp /tmp/tool.good www/tool-1.2.tar.gz && echo $r
    expect: "1"
solution: |
  FROM alpine:3.22
  ADD --unpack=true --checksum=sha256:b8de0b8166eb6125f91f8bcea9b973a8ecc594156762b75abcdf37204fd2b32a \
      http://localhost:8000/tool-1.2.tar.gz /opt/tool/
  CMD ["/opt/tool/bin/tool"]
```

```task
id: site-from-git
title: A site from a tag
goal: |
  The repository `http://localhost:8000/site.git` has the tags `v1` and `v2`. Build **site:v1** from `alpine:3.22` with the repository's `v1` in `/srv`, including its `.git` directory, and with the build pinned to the commit `v1` points to now. Write the Dockerfile in `/root/lab/m04/rest/site`.
hints:
  - "`git ls-remote http://localhost:8000/site.git refs/tags/v1` prints the commit."
  - "`ADD --keep-git-dir=true --checksum=<commit> http://localhost:8000/site.git#v1 /srv`"
setup: |
  rm -rf /root/lab/m04/rest/site /root/lab/m04/rest/www/site.git /tmp/site-work
  mkdir -p /root/lab/m04/rest/www /root/lab/m04/rest/site
  git init -q -b main /tmp/site-work && cd /tmp/site-work
  git config user.email lab@example.com && git config user.name lab
  echo v1 > VERSION && git add VERSION && git commit -qm one && git tag v1
  echo v2 > VERSION && git commit -qam two && git tag v2
  git clone -q --bare /tmp/site-work /root/lab/m04/rest/www/site.git && git -C /root/lab/m04/rest/www/site.git update-server-info
  rm -rf /tmp/site-work
  docker rm -f files >/dev/null 2>&1
  docker run -d --name files -p 8000:80 -v /root/lab/m04/rest/www:/usr/share/nginx/html:ro nginx:alpine >/dev/null
checks:
  - name: site:v1 has v1 in /srv
    run: docker run --rm site:v1 cat /srv/VERSION
    expect: v1
  - name: /srv keeps its .git directory
    run: docker run --rm site:v1 sh -c 'test -f /srv/.git/HEAD && echo kept'
    expect: kept
  - name: The Dockerfile pins the commit of v1
    run: grep -c -e "--checksum=$(git ls-remote http://localhost:8000/site.git refs/tags/v1 | cut -f1)" /root/lab/m04/rest/site/Dockerfile
    expect: "1"
solution: |
  cd /root/lab/m04/rest/site
  commit=$(git ls-remote http://localhost:8000/site.git refs/tags/v1 | cut -f1)
  printf 'FROM alpine:3.22\nADD --keep-git-dir=true --checksum=%s http://localhost:8000/site.git#v1 /srv\n' "$commit" > Dockerfile
  docker build -t site:v1 .
  cd /root
```

```exercise
id: onbuild-base
title: A base that builds its children
prompt: |
  Write the Dockerfile of **lab/base:1**, from `alpine:3.22`. An application's Dockerfile is then only `FROM lab/base:1`: building it copies the application's build context into `/app`, and running it runs `/app/start.sh`.

  The checker builds your base, then two applications, each with its own `start.sh`.
file: /root/lab/m04/rest/base/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22
lint:
  - name: Stores a trigger
    match: '^ONBUILD '
before: |
  for a in one two; do
    mkdir -p /root/lab/m04/rest/apps/$a
    printf 'FROM lab/base:1\n' > /root/lab/m04/rest/apps/$a/Dockerfile
    printf '#!/bin/sh\necho "hello from %s"\n' "$a" > /root/lab/m04/rest/apps/$a/start.sh
    chmod 755 /root/lab/m04/rest/apps/$a/start.sh
  done
checks:
  - name: lab/base:1 builds and stores triggers
    run: cd /root/lab/m04/rest && docker build -q -t lab/base:1 base >/dev/null && docker inspect -f '{{if .Config.OnBuild}}has triggers{{end}}' lab/base:1
    expect: has triggers
  - name: The first application runs its start.sh
    run: cd /root/lab/m04/rest/apps && docker build -q -t lab/one one >/dev/null && docker run --rm lab/one
    expect: hello from one
  - name: The second application runs its own
    run: cd /root/lab/m04/rest/apps && docker build -q -t lab/two two >/dev/null && docker run --rm lab/two
    expect: hello from two
solution: |
  FROM alpine:3.22
  WORKDIR /app
  ONBUILD COPY . /app/
  CMD ["/app/start.sh"]
```

```mistakes Common mistakes
- **A directive after a comment or a blank line.** It is read as a comment; directives go on the first lines.
- **`ADD` of a URL without `--checksum`.** The build uses whatever the server returns that day.
- **Expecting `ADD` to unpack a download.** Only local archives are unpacked; add `--unpack=true`.
- **A wildcard `COPY` into one directory for files with the same name.** Each overwrites the last; use `--parents`.
- **Pipes in `RUN` without `pipefail`.** A failed first command goes unnoticed.
- **`VOLUME` in an image others build on.** They cannot remove it, and every container makes a new volume.
```
