---
id: named-build-contexts
title: Named build contexts
summary: "A build can read from more than one context. Learn to give extra directories, images, Git repositories and OCI layouts a name with `--build-context`, use them from `FROM`, `COPY --from` and `RUN --mount`, and swap a base image or a stage without editing the Dockerfile, on the command line and in Compose."
minutes: 12
objectives:
  - Add named contexts to a build and use them from `FROM`, `COPY --from` and `RUN --mount=from`
  - Name a directory, an image, a Git repository or an OCI layout as a context
  - Replace a base image or a stage of the Dockerfile from the command line
  - Set named contexts in Compose with `additional_contexts`, including another service's image
sources:
  - title: "Build context: named contexts"
    url: https://docs.docker.com/build/concepts/context/#named-contexts
  - title: "docker buildx build: --build-context"
    url: https://docs.docker.com/reference/cli/docker/buildx/build/#build-context
  - title: "Compose Build Specification: additional_contexts"
    url: https://docs.docker.com/reference/compose-file/build/#additional_contexts
resources:
  - title: "Dockerfile reference: COPY --from"
    url: https://docs.docker.com/reference/dockerfile/#copy---from
    kind: reference
    note: "COPY --from takes a stage, an image or a named context, and what each one means."
  - title: "Dockerfile reference: RUN --mount=type=bind"
    url: https://docs.docker.com/reference/dockerfile/#run---mounttypebind
    kind: reference
    note: "Mounting files from a stage, an image or a named context into one RUN step, without copying them into a layer."
  - title: "Using named contexts in Bake"
    url: https://docs.docker.com/build/bake/contexts/
    kind: docs
    note: "The same idea in Bake files, where one target's result can be another target's context."
---

## More than one context

[[writing-dockerfiles]] sent one directory, the **build context**, to the builder. A build can have more: each `--build-context NAME=SOURCE` adds a **named context**, and the Dockerfile uses the name wherever it could name a stage or an image:

```dockerfile
FROM alpine:3.22
COPY --from=docs . /usr/share/doc/app/
RUN --mount=from=scripts,target=/scripts /scripts/run.sh > /ran.txt
CMD ["sh", "-c", "cat /etc/alpine-release /ran.txt; ls /usr/share/doc/app"]
```

This Dockerfile lives in `app/`, and the directories `docs` and `scripts` are next to `app/`, outside its context. Named contexts bring them in:

```console
$ docker build -t ctx:1 --build-context docs=./docs \
    --build-context scripts=./scripts app
$ docker run --rm ctx:1
3.22.6
script ran on 3.22.6
manual.md
```

```diagram named-contexts
```

- `COPY --from=docs` copies from the named context, as it would from a stage. `RUN --mount=from=scripts` mounts it for one step only, so the scripts never land in a layer.
- Each local context is sent separately and reads **its own** `.dockerignore`: a `docs/.dockerignore` listing `manual.md` leaves `/usr/share/doc/app` empty.
- The progress shows each one as `[context docs] load from client`.

Without the flags, BuildKit takes `docs` for an image name and looks for it on Docker Hub:

```console
$ docker build -t ctx:1 app
ERROR: failed to build: failed to solve: docs: failed to resolve source metadata for docker.io/library/docs:latest: docker.io/library/docs:latest: not found
```

```quiz
id: missing-name
question: "A Dockerfile has `COPY --from=assets /dist /srv`, no stage is called `assets`, and you build without `--build-context`. What happens?"
options:
  - The step is skipped
  - BuildKit copies `/dist` from the main context
  - text: BuildKit looks for an image named `assets` and fails with `not found`
    correct: true
  - BuildKit asks for the missing context
explain: A name that is neither a stage nor a named context is an image reference, `docker.io/library/assets:latest`.
```

## Kinds of sources

| `SOURCE` | Is |
| --- | --- |
| `./docs` or `/abs/path` | a directory on the client |
| `docker-image://alpine:3.21` | an image, which can be pinned with `@sha256:…` |
| `https://github.com/docker/buildx.git#v0.33.0:docs` | a Git repository, at a tag or branch, and a subdirectory of it |
| `oci-layout:///root/lab/mp/ctx/layout` | an OCI layout directory, such as `-o type=oci,dest=DIR,tar=false` writes |

A Git context is fetched by the builder, not the client:

```sh
docker build -t ctx:git --build-context src=https://github.com/docker/buildx.git#v0.33.0:docs -f - . <<'EOF'
FROM alpine:3.22
COPY --from=src /reference/buildx.md /buildx.md
EOF
```

With the `docker` driver, `docker-image://` also finds images that exist only in `docker images`. A `docker-container` builder has no access to that store and tries to pull them:

```console
$ docker buildx build --builder cb --build-context base=docker-image://other:1 .
ERROR: failed to build: failed to solve: failed to resolve source metadata for docker.io/library/other:1: pull access denied, repository does not exist or may require authorization: server message: insufficient_scope: authorization failed
```

## Replacing an image or a stage

A context named like an image **replaces** that image everywhere in the Dockerfile. To try a build on Alpine 3.21 without editing `FROM alpine:3.22`:

```console
$ docker build --build-context docs=./docs --build-context scripts=./scripts \
    --build-context alpine:3.22=docker-image://alpine:3.21 -t ctx:2 app
$ docker run --rm ctx:2
3.21.8
script ran on 3.21.8
manual.md
```

```console
$ docker build --progress=plain --build-context docs=./docs --build-context scripts=./scripts \
    --build-context alpine:3.22=docker-image://alpine:3.21 -t ctx:2 app 2>&1 | grep 'context alpine'
#4 [context alpine:3.22] load metadata for alpine:3.21
#8 [context alpine:3.22] alpine:3.21
```

The same works for a stage: with `--build-context base=docker-image://other:1`, a `FROM base` uses `other:1`, even though the Dockerfile has a stage called `base`. The named context wins over the stage.

Useful for:

- **Pinning** a base by digest in CI, `alpine:3.22=docker-image://alpine:3.22@sha256:…`, while the Dockerfile keeps its readable tag.
- **Testing** a new base version, or a base image you built yourself, before changing any file.
- **Skipping** a slow stage in development, by pointing its name at an image built earlier.

A local directory can replace an image as well, but it becomes the whole root filesystem, with none of the image's programs. A Dockerfile of `FROM base` and `CMD ["cat", "/hi"]`, built with `--build-context base=./rootfs` where `rootfs` holds only `hi`, builds fine and cannot run anything:

```console
$ docker run --rm ctx:3
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "cat": executable file not found in $PATH
```

```quiz
id: swap-image
question: "Every stage of a Dockerfile starts `FROM node:22-alpine`. How do you build it once on `node:24-alpine` without changing the file?"
options:
  - "`--build-arg node=24`"
  - text: "`--build-context node:22-alpine=docker-image://node:24-alpine`"
    correct: true
  - "`--platform node:24-alpine`"
  - "`--target node:24-alpine`"
explain: A named context whose name matches an image reference replaces that image in every `FROM` and `COPY --from`.
```

```command
id: build-context
question: Build the directory `app` as `ctx:1`, with the directory `./docs` available as the context named `docs`.
accept:
  - docker build --build-context docs=./docs -t ctx:1 app
  - docker build -t ctx:1 --build-context docs=./docs app
  - docker buildx build --build-context docs=./docs -t ctx:1 app
pattern: '^docker (buildx )?build (--build-context[ =]docs=\./docs -t ctx:1|-t ctx:1 --build-context[ =]docs=\./docs) app/?$'
```

## In Compose

Compose calls them `additional_contexts`, with the same sources, plus `service:NAME` for the image another service builds:

```yaml
services:
  base:
    build: ./base
    image: ctx:base
  app:
    build:
      context: app
      additional_contexts:
        docs: ./docs
        scripts: ./scripts
        base: service:base
        alpine:3.22: docker-image://alpine:3.21
    image: ctx:compose
```

With `service:base`, Compose builds `base` first and hands its image to `app`'s build, so a shared base image is always fresh.

```mistakes
- **A typo in a context name.** The Dockerfile's name then means an image on Docker Hub, and the error says `not found` about an image you never meant.
- **Expecting the main `.dockerignore` to filter a named context.** Each local context reads its own.
- **Replacing an image with a local directory** and expecting a shell in it.
- **Pointing `docker-image://` at a local-only image with a `docker-container` builder.** It can only pull.
- **Forgetting that a named context overrides a stage of the same name.**
```

## Practice

```task
id: two-contexts
title: Build with two named contexts
goal: |
  The button below creates `/root/lab/mp/ctx`, with `app/Dockerfile` as shown in this lesson, and the directories `docs` and `scripts` next to `app`. From `/root/lab/mp/ctx`, build `app` as `ctx:1`, giving it the contexts `docs` and `scripts`.
hints:
  - "`--build-context docs=./docs --build-context scripts=./scripts`, and `app` as the main context."
setup: |
  rm -rf /root/lab/mp/ctx && mkdir -p /root/lab/mp/ctx/app /root/lab/mp/ctx/docs /root/lab/mp/ctx/scripts && cd /root/lab/mp/ctx
  echo "# Manual" > docs/manual.md
  printf '#!/bin/sh\necho "script ran on $(cat /etc/alpine-release)"\n' > scripts/run.sh; chmod +x scripts/run.sh
  printf 'FROM alpine:3.22\nCOPY --from=docs . /usr/share/doc/app/\nRUN --mount=from=scripts,target=/scripts /scripts/run.sh > /ran.txt\nCMD ["sh", "-c", "cat /etc/alpine-release /ran.txt; ls /usr/share/doc/app"]\n' > app/Dockerfile
  docker rmi ctx:1 >/dev/null 2>&1; true
checks:
  - name: ctx:1 has the manual from docs
    run: docker run --rm ctx:1 ls /usr/share/doc/app
    expect: manual.md
  - name: The script from scripts ran during the build
    run: docker run --rm ctx:1 cut -d' ' -f1-3 /ran.txt
    expect: script ran on
  - name: The script is not in the image
    run: docker run --rm ctx:1 sh -c 'ls /scripts 2>/dev/null | wc -l'
    expect: "0"
solution: |
  cd /root/lab/mp/ctx
  docker build --build-context docs=./docs --build-context scripts=./scripts -t ctx:1 app
  cd /root
```

```task
id: swap-base
title: Another base, same Dockerfile
goal: |
  Build the same project as `ctx:old`, on `alpine:3.21` instead of `alpine:3.22`, **without editing** `app/Dockerfile`.
hints:
  - A context can be named after an image.
  - "`--build-context alpine:3.22=docker-image://alpine:3.21`"
setup: |
  mkdir -p /root/lab/mp/ctx/app /root/lab/mp/ctx/docs /root/lab/mp/ctx/scripts && cd /root/lab/mp/ctx
  [ -f docs/manual.md ] || echo "# Manual" > docs/manual.md
  [ -f scripts/run.sh ] || { printf '#!/bin/sh\necho "script ran on $(cat /etc/alpine-release)"\n' > scripts/run.sh; chmod +x scripts/run.sh; }
  printf 'FROM alpine:3.22\nCOPY --from=docs . /usr/share/doc/app/\nRUN --mount=from=scripts,target=/scripts /scripts/run.sh > /ran.txt\nCMD ["sh", "-c", "cat /etc/alpine-release /ran.txt; ls /usr/share/doc/app"]\n' > app/Dockerfile
  docker rmi ctx:old >/dev/null 2>&1; true
checks:
  - name: app/Dockerfile still starts FROM alpine:3.22
    run: head -1 /root/lab/mp/ctx/app/Dockerfile
    expect: FROM alpine:3.22
  - name: ctx:old runs Alpine 3.21, and its build step ran on 3.21 too
    run: docker run --rm ctx:old sh -c "cut -d. -f1,2 /etc/alpine-release; cut -d' ' -f4 /ran.txt | cut -d. -f1,2"
    expect: |-
      3.21
      3.21
solution: |
  cd /root/lab/mp/ctx
  docker build --build-context docs=./docs --build-context scripts=./scripts \
    --build-context alpine:3.22=docker-image://alpine:3.21 -t ctx:old app
  cd /root
```

```exercise
id: compose-contexts
title: Named contexts in Compose
prompt: |
  `docker compose build` fails for this project: `app/Dockerfile` needs the contexts `docs` and `scripts`, both directories next to `app`. Add them, and build on `alpine:3.21` instead of `alpine:3.22`, still without editing the Dockerfile.

  The checker runs `docker compose build` in `/root/lab/mp/ctx` and runs `ctx:compose`.
file: /root/lab/mp/ctx/compose.yaml
lang: yaml
starter: |
  services:
    app:
      build:
        context: app
      image: ctx:compose
lint:
  - name: The build has additional contexts
    match: '^\s+additional_contexts:'
before: |
  mkdir -p /root/lab/mp/ctx/app /root/lab/mp/ctx/docs /root/lab/mp/ctx/scripts && cd /root/lab/mp/ctx
  echo "# Manual" > docs/manual.md
  printf '#!/bin/sh\necho "script ran on $(cat /etc/alpine-release)"\n' > scripts/run.sh; chmod +x scripts/run.sh
  printf 'FROM alpine:3.22\nCOPY --from=docs . /usr/share/doc/app/\nRUN --mount=from=scripts,target=/scripts /scripts/run.sh > /ran.txt\nCMD ["sh", "-c", "cat /etc/alpine-release /ran.txt; ls /usr/share/doc/app"]\n' > app/Dockerfile
  docker rmi ctx:compose >/dev/null 2>&1; true
checks:
  - name: docker compose build succeeds
    run: cd /root/lab/mp/ctx && docker compose build -q >/dev/null 2>&1 && echo built
    expect: built
  - name: ctx:compose has the manual and runs Alpine 3.21
    run: docker run --rm ctx:compose sh -c "ls /usr/share/doc/app; cut -d. -f1,2 /etc/alpine-release"
    expect: |-
      manual.md
      3.21
solution: |
  services:
    app:
      build:
        context: app
        additional_contexts:
          docs: ./docs
          scripts: ./scripts
          alpine:3.22: docker-image://alpine:3.21
      image: ctx:compose
```
