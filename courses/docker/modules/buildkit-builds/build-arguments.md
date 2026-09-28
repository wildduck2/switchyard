---
id: build-arguments
title: Build arguments and scope
summary: Build arguments turn one Dockerfile into many builds. Learn where an `ARG` is visible, how to parameterize the base image itself, which arguments BuildKit fills in for you, and how the platform arguments make fast cross-platform builds possible.
minutes: 14
objectives:
  - Declare `ARG` before `FROM` to parameterize base images, and redeclare it inside a stage to use it there
  - Explain per-stage scope and pass values with `--build-arg`
  - Use the automatic platform arguments such as `TARGETARCH` and `BUILDPLATFORM`
  - Turn a build argument into a runtime `ENV`, and know what the history records
sources:
  - title: Build variables
    url: https://docs.docker.com/build/building/variables/
  - title: "Dockerfile reference: ARG"
    url: https://docs.docker.com/reference/dockerfile/#arg
  - title: "Dockerfile reference: understand how ARG and FROM interact"
    url: https://docs.docker.com/reference/dockerfile/#understand-how-arg-and-from-interact
resources:
  - title: "Faster multi-platform builds: Dockerfile cross-compilation guide"
    url: https://www.docker.com/blog/faster-multi-platform-builds-dockerfile-cross-compilation-guide/
    kind: article
    note: "The BUILDPLATFORM and TARGETARCH pattern explained step by step, with Go examples."
  - title: "Multi-platform builds"
    url: https://docs.docker.com/build/building/multi-platform/
    kind: docs
    note: "Cross-compilation, emulation and multiple native nodes compared."
  - title: "UndefinedArgInFrom"
    url: https://docs.docker.com/reference/build-checks/undefined-arg-in-from/
    kind: reference
    note: "The build check that catches a FROM line using an ARG that was never declared."
  - title: "Bake"
    url: https://docs.docker.com/build/bake/
    kind: docs
    note: "Define build arguments, targets and platforms in a file instead of long command lines."
---

## Arguments before FROM

[[writing-dockerfiles]] used `ARG` inside a stage. An `ARG` can also come **before the first `FROM`**, where it can parameterize the base image itself:

```dockerfile
ARG ALPINE_VERSION=3.22
FROM alpine:${ALPINE_VERSION}
```

```sh
docker build --build-arg ALPINE_VERSION=3.21 -t on-321 .
```

This is how teams test an application against the next base image version without editing the Dockerfile.

## Scope: where an ARG is visible

An `ARG` is visible from the line that declares it to the **end of its stage**:

- An `ARG` before the first `FROM` is in the **global scope**. `FROM` lines can use it, but **build steps cannot**, unless the stage declares it again, without a value, to pull the global one in.
- An `ARG` inside a stage is visible only in that stage. The next `FROM` starts with a clean slate.

```dockerfile
ARG APP_VERSION=1.0
FROM alpine:3.22
RUN echo "version: $APP_VERSION"      # prints "version: " (empty)

FROM alpine:3.22
ARG APP_VERSION                        # bring the global one into this stage
RUN echo "version: $APP_VERSION"      # prints "version: 1.0"
```

The empty output is not an error, so this bug is easy to miss. Docker's `UndefinedVar` build check catches some of these cases, but not this one: it skips shell-form `RUN`, `CMD` and `ENTRYPOINT`, whose variables the shell expands.

```quiz
id: global-arg
question: "`ARG TAG=3.22` is the first line, followed by `FROM alpine:${TAG}` and `RUN echo $TAG`. What does the RUN step print?"
options:
  - "`3.22`"
  - text: An empty line
    correct: true
  - "`${TAG}`"
  - The build fails
explain: A global ARG is visible to FROM lines only. Add `ARG TAG` inside the stage to use it there.
```

## Arguments BuildKit fills in

Some arguments exist without being passed:

| Argument | Meaning, for example |
| --- | --- |
| `TARGETPLATFORM` | the platform being built: `linux/arm/v7` |
| `TARGETOS`, `TARGETARCH`, `TARGETVARIANT` | its parts: `linux`, `arm`, `v7` |
| `BUILDPLATFORM`, `BUILDOS`, `BUILDARCH` | the platform of the machine running the build |

They live in the global scope, so declare them inside a stage to use them:

```dockerfile
FROM alpine:3.22
ARG TARGETARCH
RUN echo "built for $TARGETARCH" > /arch
```

Their real power shows in multi-platform builds. Instead of emulating every `RUN` step for other CPUs, run the compiler **natively** and ask it for the target architecture:

```dockerfile
FROM --platform=$BUILDPLATFORM golang:1.25-alpine AS build
ARG TARGETOS TARGETARCH
WORKDIR /src
COPY . .
RUN GOOS=$TARGETOS GOARCH=$TARGETARCH go build -o /out/app .

FROM alpine:3.22
COPY --from=build /out/app /usr/local/bin/app
ENTRYPOINT ["app"]
```

`FROM --platform=$BUILDPLATFORM` keeps the build stage on the fast native platform; only the tiny final stage is per-target, and it only copies files.

```quiz
id: target-arch
question: Why does the example use `FROM --platform=$BUILDPLATFORM` for the build stage?
options:
  - To pin the Go version
  - text: So the compiler runs natively, and cross-compiles for `TARGETARCH`, instead of running under emulation
    correct: true
  - Because Go images only exist for amd64
  - It is required for every multi-stage build
explain: Emulation makes RUN steps many times slower. Cross-compiling keeps them native.
```

## From build argument to runtime

As in [[writing-dockerfiles]]: an `ARG` does not reach the container. Copy it into `ENV` when the application needs it:

```dockerfile
ARG APP_VERSION=dev
ENV APP_VERSION=$APP_VERSION
```

Two more details:

- BuildKit does not warn about a `--build-arg` that no `ARG` declares: a typo in its name is silently ignored, and the default is used.
- Values used by `RUN` steps are recorded in the image history. Build arguments are for versions and switches, never for secrets. Lesson 5 shows how to handle secrets.

```command
id: arg-cmd
question: Build the current folder as `app:edge`, setting the build argument `ALPINE_VERSION` to `3.24`.
accept:
  - docker build --build-arg ALPINE_VERSION=3.24 -t app:edge .
  - docker build -t app:edge --build-arg ALPINE_VERSION=3.24 .
  - docker buildx build --build-arg ALPINE_VERSION=3.24 -t app:edge .
pattern: '^docker (buildx )?build (--build-arg[ =]ALPINE_VERSION=3\.24 (-t|--tag)[ =]app:edge|(-t|--tag)[ =]app:edge --build-arg[ =]ALPINE_VERSION=3\.24) \.$'
```

```mistakes
- **Using a global ARG inside a stage without redeclaring it.** It is silently empty.
- **Expecting an ARG from one stage in the next.** Each stage has its own scope.
- **Forgetting `ARG TARGETARCH`** before using it in a `RUN` step.
- **Passing secrets as build arguments.** The history keeps them.
```

## Practice

```task
id: args-demo
title: Parameterize the base image and the version
goal: |
  In `/root/lab/m05/args`, write a Dockerfile that:

  - takes `ALPINE_VERSION` (default `3.22`) before `FROM` and uses it for `alpine:${ALPINE_VERSION}`
  - takes `APP_VERSION` (default `dev`) and exposes it to containers as the environment variable `APP_VERSION`
  - writes the target architecture into `/arch` at build time

  Build it with `APP_VERSION=1.2.3` and `ALPINE_VERSION=3.21` as `args-demo:1.2.3`.
hints:
  - "`ARG TARGETARCH` inside the stage, then `RUN echo \"$TARGETARCH\" > /arch`."
checks:
  - name: Version, Alpine release and architecture are right
    run: docker run --rm args-demo:1.2.3 sh -c 'echo $APP_VERSION; cut -d. -f1,2 /etc/alpine-release; cat /arch'
    match: '1\.2\.3\n3\.21\n(amd64|arm64|arm|386|ppc64le|s390x|riscv64)'
solution: |
  mkdir -p /root/lab/m05/args && cd /root/lab/m05/args
  cat > Dockerfile <<'EOF'
  ARG ALPINE_VERSION=3.22
  FROM alpine:${ALPINE_VERSION}
  ARG APP_VERSION=dev
  ENV APP_VERSION=$APP_VERSION
  ARG TARGETARCH
  RUN echo "$TARGETARCH" > /arch
  EOF
  docker build --build-arg APP_VERSION=1.2.3 --build-arg ALPINE_VERSION=3.21 -t args-demo:1.2.3 .
  cd /root
```

```exercise
id: scope-fix
title: Fix the empty version
prompt: |
  This Dockerfile should print `version: 1.0` by default and `version: 2.0` when built with `--build-arg APP_VERSION=2.0`, but it prints `version: ` with nothing after it. Fix it, keeping `ARG APP_VERSION=1.0` as the first line.
file: /root/lab/m05/scope/Dockerfile
lang: dockerfile
starter: |
  ARG APP_VERSION=1.0
  FROM alpine:3.22
  RUN echo "version: $APP_VERSION" > /version.txt
  CMD ["cat", "/version.txt"]
lint:
  - name: Keeps the global ARG first
    match: '^ARG APP_VERSION=1\.0'
checks:
  - name: The default build prints version 1.0
    run: cd /root/lab/m05/scope && docker build -q -t scope-check:default . >/dev/null && docker run --rm scope-check:default
    expect: "version: 1.0"
  - name: --build-arg APP_VERSION=2.0 prints version 2.0
    run: cd /root/lab/m05/scope && docker build -q --build-arg APP_VERSION=2.0 -t scope-check:2 . >/dev/null && docker run --rm scope-check:2
    expect: "version: 2.0"
solution: |
  ARG APP_VERSION=1.0
  FROM alpine:3.22
  ARG APP_VERSION
  RUN echo "version: $APP_VERSION" > /version.txt
  CMD ["cat", "/version.txt"]
```
