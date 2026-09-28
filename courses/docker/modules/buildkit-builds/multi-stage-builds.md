---
id: multi-stage-builds
title: Multi-stage builds
summary: Build tools, compilers and source code make images huge, and none of them are needed at run time. Multi-stage builds let one Dockerfile use a full toolchain to build and then ship only the result. Learn stages, `COPY --from`, `FROM scratch`, `--target`, and how BuildKit decides which stages to run.
minutes: 16
objectives:
  - Write a Dockerfile with several `FROM` stages, named with `AS`
  - Copy results between stages, and from other images, with `COPY --from`
  - Build a minimal image `FROM scratch`
  - Build a specific stage with `--target`, and predict which stages BuildKit skips
sources:
  - title: Multi-stage builds
    url: https://docs.docker.com/build/building/multi-stage/
  - title: Multi-stage builds (concepts)
    url: https://docs.docker.com/get-started/docker-concepts/building-images/multi-stage-builds/
  - title: "Dockerfile reference: COPY --from"
    url: https://docs.docker.com/reference/dockerfile/#copy---from
resources:
  - title: "distroless images"
    url: https://github.com/GoogleContainerTools/distroless
    kind: tool
    note: "Runtime-only base images with no shell or package manager, made for the final stage of a multi-stage build."
  - title: "Build and push with GitHub Actions"
    url: https://docs.docker.com/build/ci/github-actions/
    kind: docs
    note: "How CI runs a test stage with --target before building and pushing the release stage."
  - title: "Awesome Compose"
    url: https://github.com/docker/awesome-compose
    kind: guide
    note: "Many of the samples use multi-stage Dockerfiles for Go, Java, Node.js and more."
  - title: "dive"
    url: https://github.com/wagoodman/dive
    kind: tool
    note: "Compare a single-stage and a multi-stage image and see what the build tools cost."
---

## One Dockerfile, several images

Building software needs much more than running it: a compiler or bundler, development headers, a package manager's cache, the source code itself. Put all of that in one image and you ship hundreds of megabytes of tools, plus their security vulnerabilities, to every server.

A **multi-stage** Dockerfile has several `FROM` lines. Each starts a new **stage** from its own base image. Stages can copy files from earlier ones, and only the **last** stage becomes the image, unless you pick another with `--target`:

```dockerfile
# stage 1: build with node
FROM node:22-alpine AS build
RUN mkdir /out && node -e "require('fs').writeFileSync('/out/index.html', '<h1>built by node ' + process.version + '</h1>\n')"

# stage 2: serve with nginx, no node inside
FROM nginx:alpine
COPY --from=build /out/index.html /usr/share/nginx/html/
```

```diagram multi-stage
```

```console
$ docker build -t site:1.0 .
$ docker run --rm site:1.0 sh -c 'cat /usr/share/nginx/html/index.html; command -v node || echo no-node'
<h1>built by node v22.22.2</h1>
no-node
$ docker build --target build -t site:build .
$ docker image ls --format '{{.Repository}}:{{.Tag}} {{.Size}}' site
site:1.0 52MB
site:build 192MB
```

The final image is nginx plus one file. Everything node needed stayed in the `build` stage, which you can still build on its own, as `site:build` here, when you want to look inside it.

## COPY --from

`COPY --from=` accepts three kinds of source:

- a **stage name**: `COPY --from=build /out/ /srv/`
- a **stage number**, counting from 0 (names are clearer, and survive reordering)
- an **image**: `COPY --from=busybox:musl /bin/busybox /busybox` copies straight out of any image, without a stage

That last form makes tiny images possible. `FROM scratch` is the empty image, with no files at all. Put a single static binary on top and you get an image of a few hundred kilobytes:

```dockerfile
FROM scratch
COPY --from=busybox:musl /bin/busybox /busybox
ENTRYPOINT ["/busybox", "echo", "from scratch"]
```

A `scratch` image has no shell, no `ls`, no CA certificates and no users. Only statically linked programs run in it, and debugging needs other tools ([[debugging]]).

```quiz
id: last-stage
question: A Dockerfile has three stages, `deps`, `build` and `runtime`, in that order. Which one does `docker build -t app .` turn into the image?
options:
  - "`deps`"
  - "`build`"
  - text: "`runtime`, the last stage"
    correct: true
  - All three, as three images
explain: The last stage is the default target. `--target NAME` picks another.
```

## --target, and stages BuildKit skips

`--target NAME` stops at that stage and makes it the image. Common uses: a `dev` stage with extra tools, a `test` stage that runs the test suite, a `debug` stage.

BuildKit only runs the stages the target actually needs. Given this Dockerfile:

```dockerfile
FROM alpine:3.22 AS base
RUN echo base > /base.txt

FROM base AS test
RUN echo "running tests" && test -f /base.txt

FROM base AS prod
CMD ["cat", "/base.txt"]
```

a plain `docker build .` builds `base` and `prod`, and **skips `test`**, because `prod` does not depend on it. That is efficient, and a trap: tests in a stage nothing copies from never run unless something asks for them. In CI, build `--target test` explicitly, or make the final stage `COPY --from=test` a marker file so the tests become a dependency.

```quiz
id: skipped-stage
question: In the Dockerfile above, when does the `test` stage run?
options:
  - On every build, because it comes before `prod`
  - text: Only when you build `--target test`, or when a later stage copies from it
    correct: true
  - Never, stages cannot contain RUN
  - Only with `--no-cache`
explain: BuildKit builds the dependency graph of the target and skips everything else.
```

```command
id: target-cmd
question: Build only the stage named `test` of the Dockerfile in the current folder, tagged `app:test`.
accept:
  - docker build --target test -t app:test .
  - docker build -t app:test --target test .
  - docker buildx build --target test -t app:test .
  - docker build --target=test -t app:test .
pattern: '^docker (buildx )?build (--target[ =]test (-t|--tag)[ =]app:test|(-t|--tag)[ =]app:test --target[ =]test) \.$'
```

```mistakes
- **Copying the whole build stage into the final one.** Copy only the artifacts: the binary, the bundle, the static files.
- **Expecting a test stage to run on every build.** BuildKit skips stages the target does not need.
- **Using stage numbers** in `COPY --from=0`. Name the stages.
- **Running dynamically linked programs `FROM scratch`.** They need libraries that are not there. Use a static build, or a small base such as Alpine or distroless.
```

## Practice

```task
id: node-site
title: Build with node, serve with nginx
goal: |
  In `/root/lab/m05/site`, write a two-stage Dockerfile:

  1. a stage named `build` from `node:22-alpine` that writes `/out/index.html` containing `<h1>built by node ` followed by node's version and `</h1>`, using `node -e` (create `/out` first)
  2. a final stage from `nginx:alpine` that copies that file to `/usr/share/nginx/html/`

  Build it as `site:1.0` and run it in the background as `site`, published on host port **8085**.
hints:
  - "`node -e \"require('fs').writeFileSync('/out/index.html', '<h1>built by node ' + process.version + '</h1>\\n')\"`"
  - "`COPY --from=build /out/index.html /usr/share/nginx/html/`"
checks:
  - name: The page says it was built by node 22
    run: wget -qO- localhost:8085
    match: '<h1>built by node v22\.\d+\.\d+</h1>'
    within: 20
  - name: node is not in the final image
    run: docker run --rm site:1.0 sh -c 'command -v node || echo no-node'
    expect: no-node
solution: |
  mkdir -p /root/lab/m05/site && cd /root/lab/m05/site
  cat > Dockerfile <<'EOF'
  FROM node:22-alpine AS build
  RUN mkdir /out && node -e "require('fs').writeFileSync('/out/index.html', '<h1>built by node ' + process.version + '</h1>\n')"
  FROM nginx:alpine
  COPY --from=build /out/index.html /usr/share/nginx/html/
  EOF
  docker build -t site:1.0 .
  docker run -d --name site -p 8085:80 site:1.0
  cd /root
```

```task
id: tiny
title: An image from scratch
goal: |
  In `/root/lab/m05/tiny`, build `tiny:1.0` from `scratch`, containing only the static `busybox` binary copied from the `busybox:musl` image to `/busybox`, with the entrypoint `/busybox echo from scratch`. It must be smaller than 5 MB.
hints:
  - "`COPY --from=busybox:musl /bin/busybox /busybox`"
checks:
  - name: It prints from scratch
    run: docker run --rm tiny:1.0
    expect: from scratch
  - name: It is smaller than 5 MB
    run: '[ "$(docker image inspect -f "{{.Size}}" tiny:1.0)" -lt 5000000 ] && echo small'
    expect: small
  - name: It really is FROM scratch, with one file
    run: docker image inspect -f '{{len .RootFS.Layers}}' tiny:1.0
    expect: "1"
solution: |
  mkdir -p /root/lab/m05/tiny && cd /root/lab/m05/tiny
  printf 'FROM scratch\nCOPY --from=busybox:musl /bin/busybox /busybox\nENTRYPOINT ["/busybox", "echo", "from scratch"]\n' > Dockerfile
  docker build -t tiny:1.0 .
  cd /root
```

```exercise
id: test-stage
title: A test stage that always runs
prompt: |
  `/root/lab/m05/tested` contains `app.sh` and `test.sh`. Write a multi-stage Dockerfile based on `alpine:3.22` with:

  - a stage `test` that copies both scripts and runs `sh test.sh`, which fails if `app.sh` is broken
  - a final stage that contains **only** `app.sh` in `/app`, runs it by default, and **depends on the test stage**, so a plain `docker build .` cannot skip the tests

  The checker builds it once as it is, then breaks `app.sh` and expects the build to fail.
file: /root/lab/m05/tested/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22 AS test
lint:
  - name: Has a stage named test
    match: '^FROM .* AS test'
  - name: The final stage copies from the test stage
    match: 'COPY --from=test'
before: |
  mkdir -p /root/lab/m05/tested && cd /root/lab/m05/tested
  printf 'echo "app ok"\n' > app.sh
  printf 'out=$(sh app.sh) && [ "$out" = "app ok" ] && echo pass > /tests-passed\n' > test.sh
checks:
  - name: A plain build succeeds and runs the app
    run: cd /root/lab/m05/tested && docker build -q -t tested:ok . >/dev/null && docker run --rm tested:ok
    expect: app ok
  - name: The final image does not contain test.sh
    run: docker run --rm tested:ok sh -c 'find / -name test.sh -not -path "/proc/*" 2>/dev/null | wc -l'
    expect: "0"
  - name: Breaking app.sh makes a plain build fail
    run: cd /root/lab/m05/tested && cp app.sh app.sh.bak && printf 'echo "broken"\n' > app.sh && if docker build -q -t tested:broken . >/dev/null 2>&1; then r=built-anyway; else r=failed; fi; mv app.sh.bak app.sh; echo $r
    expect: failed
solution: |
  FROM alpine:3.22 AS test
  WORKDIR /src
  COPY app.sh test.sh ./
  RUN sh test.sh

  FROM alpine:3.22
  WORKDIR /app
  COPY --from=test /tests-passed /tmp/tests-passed
  COPY app.sh .
  CMD ["sh", "app.sh"]
```
