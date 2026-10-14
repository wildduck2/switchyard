---
id: build-arguments
title: Build arguments and scope
summary: "Build arguments turn one Dockerfile into many builds. Every rule here is shown with a real build: where an `ARG` is visible and how the step title gives it away, how child stages inherit, how `ARG` becomes `ENV`, where a value misses the cache and what the history records, the platform and proxy arguments BuildKit fills in, and each of BuildKit's own `BUILDKIT_*` arguments."
minutes: 32
objectives:
  - Declare `ARG` before `FROM` to parameterize base images, and bring a global argument into a stage
  - Predict an argument's scope from the step title, including child stages
  - Pass values with `--build-arg`, from the environment, and as defaults built from other arguments
  - Turn a build argument into a runtime `ENV`, and read what `docker history` and provenance record
  - Explain where a changed value misses the cache, and why proxy arguments do not
  - Use the platform arguments and each `BUILDKIT_*` built-in argument
sources:
  - title: Build variables
    url: https://docs.docker.com/build/building/variables/
  - title: "Dockerfile reference: ARG"
    url: https://docs.docker.com/reference/dockerfile/#arg
  - title: "Dockerfile reference: understand how ARG and FROM interact"
    url: https://docs.docker.com/reference/dockerfile/#understand-how-arg-and-from-interact
  - title: "Dockerfile reference: predefined ARGs"
    url: https://docs.docker.com/reference/dockerfile/#predefined-args
  - title: "Dockerfile reference: BuildKit built-in build args"
    url: https://docs.docker.com/reference/dockerfile/#buildkit-built-in-build-args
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
  - title: "UndefinedVar"
    url: https://docs.docker.com/reference/build-checks/undefined-var/
    kind: reference
    note: "The build check that catches a misspelled variable, and why it skips shell-form RUN."
  - title: "BuildKit: frontend/dockerfile/dockerfile2llb/convert.go"
    url: https://github.com/moby/buildkit/blob/v0.33.0/frontend/dockerfile/dockerfile2llb/convert.go
    kind: reference
    note: "Where the `RUN |n` history line and the `stage-0` step title come from."
---

The builds in this lesson ran on Docker Engine 29.8.1 with its embedded BuildKit v0.33.0, on an arm64 machine, with `BUILDKIT_PROGRESS=plain` so that every step prints as text. Lines cut from the output are marked `…`.

## ARG and ENV: two kinds of variables

A Dockerfile has two kinds of variables, and they are easy to confuse:

- `ARG` declares a **build argument**. "Build arguments are variables for the Dockerfile itself" (from the docs): they exist while the image is built, you set them with `docker build --build-arg NAME=value`, and they are gone when a container runs.
- `ENV` sets an **environment variable**. It is "passed through to the build execution environment, and persist[s] in containers instantiated from the image" (from the docs). `--build-arg` cannot change it.

| | `ARG` | `ENV` |
| --- | --- | --- |
| Set from the command line | `--build-arg NAME=value` | no, only through an `ARG` |
| Visible to later build steps | yes, from its line to the end of the stage | yes, from its line to the end of the stage |
| Stored in the image's config | no | yes, in `.Config.Env` |
| Visible in a running container | no | yes, and `docker run -e` overrides it |
| Recorded in `docker history` | yes, in front of each `RUN` | yes, as its own `ENV` line |

Neither is a place for secrets: both end up in the image's metadata. The Build secrets lesson of this module shows the right tool.

## Arguments before FROM

An `ARG` can come **before the first `FROM`**. There it can parameterize the base image itself:

```dockerfile
ARG ALPINE_VERSION=3.22
FROM alpine:${ALPINE_VERSION}
RUN cat /etc/alpine-release
```

Built without and then with `--build-arg`, the `FROM` step names a different image, and the `RUN` step prints a different release:

```console runnable
$ docker build --no-cache .
…
#4 [1/2] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
…
#5 0.233 3.22.6
…
$ docker build --no-cache --build-arg ALPINE_VERSION=3.21 .
…
#4 [1/2] FROM docker.io/library/alpine:3.21@sha256:ce64758a109eb420d874a118f87920e625e12d3634e03b4a5573fd9f6e5d3507
…
#5 0.112 3.21.8
```

- `[1/2]` is step 1 of 2 in the stage. The `FROM` line shows the tag after expansion, `alpine:3.21`, and the digest BuildKit resolved it to.
- `#5 0.112 3.21.8` is a line the `RUN` step printed: `#5` is the step's number in this build, `0.112` the seconds since the step started, then the text.

This is how teams test an application against the next base image without editing the Dockerfile.

A typo in the name is caught. Here the `FROM` line says `ALPINE_VERSON`, without the second `I`:

```console runnable
$ docker build --no-cache .
…
#1 WARN: UndefinedArgInFrom: FROM argument 'ALPINE_VERSON' is not declared (did you mean ALPINE_VERSION?) (line 2)
#1 DONE 0.0s

 2 warnings found (use docker --debug to expand):
 - InvalidDefaultArgInFrom: Default value for ARG alpine:${ALPINE_VERSON} results in empty or invalid base image name (line 2)
 - UndefinedArgInFrom: FROM argument 'ALPINE_VERSON' is not declared (did you mean ALPINE_VERSION?) (line 2)
Dockerfile:2
--------------------
   1 |     ARG ALPINE_VERSION=3.22
   2 | >>> FROM alpine:${ALPINE_VERSON}
   3 |     RUN cat /etc/alpine-release
   4 |     
--------------------
ERROR: failed to build: failed to solve: failed to parse stage name "alpine:": invalid reference format
```

- `#1` is the step that loads the Dockerfile; checks run there, before anything is built. The color codes around `2 warnings found` are left out.
- `UndefinedArgInFrom` is a build check: the `FROM` line uses an argument no `ARG` declared, and the check suggests the closest name.
- `InvalidDefaultArgInFrom` is a second check: with the undeclared argument empty, the image name becomes `alpine:`.
- The build then fails, because `alpine:` with nothing after the colon is not a valid image reference. The exit code was 1.

## Scope: where an ARG is visible

An `ARG` is visible from the line that declares it to the **end of its stage**. An `ARG` before the first `FROM` is in the **global scope**: `FROM` lines can use it, but the steps inside a stage cannot. This is the example from the docs:

```dockerfile
# syntax=docker/dockerfile:1

# The following build argument is declared in the global scope:
ARG NAME="joe"

FROM alpine:3.22
# The following instruction doesn't have access to the $NAME build argument
RUN echo "hello ${NAME}!"
```

The whole plain output of that build:

```console runnable
$ docker build --no-cache .
#0 building with "default" instance using docker driver

#1 [internal] load build definition from Dockerfile
#1 transferring dockerfile: 268B done
#1 DONE 0.0s

#2 resolve image config for docker-image://docker.io/docker/dockerfile:1
#2 DONE 1.0s

#3 docker-image://docker.io/docker/dockerfile:1@sha256:ecfaec9ed6d810b56388c508f4121597bfbba70d41a6dfeee4d8cad5f295fc32
#3 resolve docker.io/docker/dockerfile:1@sha256:ecfaec9ed6d810b56388c508f4121597bfbba70d41a6dfeee4d8cad5f295fc32 done
#3 sha256:48ca54f0226d3b90064659efd4391d107ad948df73aed877309530e6f3ef19df 13.01MB / 13.01MB 0.1s done
#3 DONE 0.1s

#3 docker-image://docker.io/docker/dockerfile:1@sha256:ecfaec9ed6d810b56388c508f4121597bfbba70d41a6dfeee4d8cad5f295fc32
#3 extracting sha256:48ca54f0226d3b90064659efd4391d107ad948df73aed877309530e6f3ef19df 0.1s done
#3 DONE 0.2s

#4 [internal] load metadata for docker.io/library/alpine:3.22
#4 DONE 0.4s

#5 [internal] load .dockerignore
#5 transferring context: 2B done
#5 DONE 0.0s

#6 [1/2] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#6 resolve docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 done
#6 sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306 4.12MB / 4.12MB 0.0s done
#6 extracting sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306 0.1s done
#6 DONE 0.1s

#7 [2/2] RUN echo "hello ${NAME}!"
#7 0.117 hello !
#7 DONE 0.1s

#8 exporting to image
#8 exporting layers 0.0s done
#8 exporting manifest sha256:381b86a7f952877252e881d986338a0ac5e8ffe6b6aafc6e53e32ae3c8f4a9d3 done
#8 exporting config sha256:c58f252b575d450e903991ce663d1afae74de376e68c4877d9c7b9edcfb9400e done
#8 exporting attestation manifest sha256:dbb1844e74461950e7e7b3ce48b50a2d468f02f4182c8142e262ac9bd3acfe9d done
#8 exporting manifest list sha256:9fdd388e35fceef56cca7f5a43eef520ac729bdd1a0782720a73a0bb1659f953 done
#8 naming to moby-dangling@sha256:9fdd388e35fceef56cca7f5a43eef520ac729bdd1a0782720a73a0bb1659f953 done
#8 unpacking to moby-dangling@sha256:9fdd388e35fceef56cca7f5a43eef520ac729bdd1a0782720a73a0bb1659f953 done
#8 DONE 0.1s
```

Step by step:

- `#0` names the builder: `default`, which uses the `docker` driver, BuildKit inside the Engine (the first lesson of this module).
- `#1` sends the Dockerfile, 268 bytes, to BuildKit.
- `#2` and `#3` come from the `# syntax=docker/dockerfile:1` line. BuildKit looks up that image, pulls it (13.01 MB) and runs the Dockerfile frontend from it instead of the one built in.
- `#4` looks up the configuration of `alpine:3.22`, and `#5` sends the `.dockerignore` file. There is none, so 2 bytes go.
- `#6` is the `FROM` step. It pulls the one layer `16fc4f52163f…` and extracts it.
- `#7` is the `RUN` step. Its **title shows the command as written**, with `${NAME}` still in it, and the command prints `hello !`. The shell expanded `${NAME}` to nothing, because the stage never declared `NAME`.
- `#8` exports the result. With no `-t`, the image has no name, so BuildKit stores it as `moby-dangling@sha256:…`, which `docker image ls` shows as `<none>`. The `attestation manifest` holds the build's provenance ([[supply-chain-security]]).

To use a global argument inside a stage, **consume** it: declare it again, without a value.

```dockerfile
ARG NAME="joe"
FROM alpine:3.22
ARG NAME
RUN echo "hello ${NAME}!"
```

```console runnable
$ docker build --no-cache .
…
#5 [2/2] RUN echo "hello joe!"
#5 0.096 hello joe!
…
$ docker build --no-cache --build-arg NAME=sam .
…
#5 [2/2] RUN echo "hello sam!"
#5 0.102 hello sam!
```

Now the **step title shows the value**: when an argument is in scope, BuildKit expands it in the title, `RUN echo "hello joe!"`. A title that still shows `${NAME}` is the quickest sign the argument is out of scope.

```quiz
id: global-arg
question: "`ARG TAG=3.22` is the first line, followed by `FROM alpine:${TAG}` and `RUN echo $TAG`. What does the RUN step print?"
options:
  - "`3.22`"
  - text: An empty line
    correct: true
  - "`${TAG}`"
  - The build fails
explain: A global ARG is visible to FROM lines only. The shell expands `$TAG` to nothing. Add `ARG TAG` inside the stage to use it there.
```

```quiz
id: step-title
question: "A build prints `#7 [2/2] RUN echo \"release ${VERSION}\"` with `${VERSION}` still in the title. What does that tell you?"
options:
  - The build failed
  - text: "`VERSION` is not in scope in this stage, so BuildKit left it for the shell, which will expand it to nothing"
    correct: true
  - "`VERSION` was passed with `--build-arg` but has no default"
  - The step came from the cache
explain: BuildKit expands arguments that are in scope in the step title. An unexpanded name means no `ARG VERSION` is in this stage.
```

### Child stages inherit, other stages start clean

"Once a build argument is declared or consumed in a stage, it's automatically inherited by child stages" (from the docs). A child stage is one that starts `FROM` another stage:

```dockerfile
FROM alpine:3.22 AS base
ARG NAME="joe"

FROM base AS build
RUN echo "hello $NAME!"

FROM alpine:3.22 AS other
RUN echo "other: [$NAME]"
```

```console runnable
$ docker build --no-cache --target build .
…
#5 [build 1/1] RUN echo "hello joe!"
#5 0.092 hello joe!
…
$ docker build --no-cache --target other .
…
#5 [other 2/2] RUN echo "other: [$NAME]"
#5 0.079 other: []
```

- `[build 1/1]`: in a Dockerfile with several stages, the title starts with the stage's name. `build` has one step of its own, because its `FROM base` is not a step.
- `build` inherits `NAME` from `base`. In BuildKit's source, a stage built `FROM` another stage copies that stage's list of arguments: `ds.buildArgs = append(ds.buildArgs, ds.base.buildArgs...)` (from the source).
- `other` starts `FROM alpine:3.22`, not from `base`, so it has no `NAME`.

`ENV` follows the same path: a child stage keeps its parent's environment, and a stage from another image does not.

```dockerfile
FROM alpine:3.22 AS base
ARG TOOL=make
ENV MODE=release

FROM base AS build
RUN echo "TOOL=[$TOOL] MODE=[$MODE]"

FROM alpine:3.22 AS fresh
COPY --from=build /etc/hostname /x
RUN echo "TOOL=[$TOOL] MODE=[$MODE]"
```

```console runnable
$ docker build --no-cache --target build .
…
#5 [build 1/1] RUN echo "TOOL=[make] MODE=[release]"
#5 0.083 TOOL=[make] MODE=[release]
…
$ docker build --no-cache --target fresh .
…
#7 [fresh 3/3] RUN echo "TOOL=[$TOOL] MODE=[$MODE]"
#7 0.122 TOOL=[] MODE=[]
```

`COPY --from=build` copies files from `build`. It brings no variables along.

```diagram build-variables
```

## Giving an argument its value

An argument gets its value from, in order of precedence:

1. `--build-arg NAME=value` on the command line
2. `--build-arg NAME` **without** `=value`, which takes the value of `NAME` from the environment of the `docker build` command
3. the default in the `ARG` line
4. nothing: an argument with no default and no value is empty

```dockerfile
FROM alpine:3.22
ARG NAME
RUN echo "hello [$NAME]"
```

```console runnable
$ NAME=fromenv docker build --no-cache --build-arg NAME .
…
#5 [2/2] RUN echo "hello [fromenv]"
#5 0.104 hello [fromenv]
…
$ env -u NAME docker build --no-cache --build-arg NAME .
…
#5 [2/2] RUN echo "hello [$NAME]"
#5 0.094 hello []
```

- `NAME=fromenv docker build …` sets `NAME` in the environment of that one command, and `--build-arg NAME` forwards it.
- `env -u NAME` runs the command with `NAME` removed from its environment. With nothing to forward, `--build-arg NAME` sets nothing, and the argument is empty. The title shows `$NAME` unexpanded: it is declared, but has no value to put there.

This form is how CI passes values it already holds in variables without writing them into the command line.

One `ARG` line can declare several arguments, and a default can use arguments declared before it:

```dockerfile
FROM alpine:3.22
ARG MAJOR=1 MINOR=4
ARG VERSION=${MAJOR}.${MINOR}.0
RUN echo "version $VERSION"
```

```console runnable
$ docker build --no-cache .
…
#5 [2/2] RUN echo "version 1.4.0"
#5 0.079 version 1.4.0
…
$ docker build --no-cache --build-arg MINOR=5 .
…
#5 [2/2] RUN echo "version 1.5.0"
#5 0.090 version 1.5.0
…
$ docker build --no-cache --build-arg MINOR=5 --build-arg VERSION=9.9.9 .
…
#5 [2/2] RUN echo "version 9.9.9"
#5 0.083 version 9.9.9
```

The default `${MAJOR}.${MINOR}.0` is expanded with the values in effect, so `MINOR=5` changes `VERSION` too. A `--build-arg` for `VERSION` itself replaces the default, and the other two no longer matter.

```quiz
id: arg-from-env
question: "What does `docker build --build-arg TOKEN_NAME .` do, with no `=` after the name?"
options:
  - It sets `TOKEN_NAME` to an empty string
  - The build fails with a usage error
  - text: It takes the value of `TOKEN_NAME` from the environment of the `docker build` command, and sets nothing if that variable is not set
    correct: true
  - It uses the default from the `ARG` line and ignores the flag
explain: "In the capture, `NAME=fromenv docker build --build-arg NAME .` printed `hello [fromenv]`, and the same build with `NAME` unset printed `hello []`."
```

### A misspelled --build-arg is silently ignored

```dockerfile
FROM alpine:3.22
ARG APP_VERSION=dev
RUN echo "version $APP_VERSION"
```

```console runnable
$ docker build --no-cache --build-arg APP_VERISON=1.2.3 .
…
#5 0.093 version dev
#5 DONE 0.1s
…
$ docker build --build-arg APP_VERISON=1.2.3 --check .
…
Check complete, no warnings found.
```

`APP_VERISON` is misspelled, so no `ARG` declares it. The build prints the default, `version dev`, prints no warning, and `--check` finds nothing either: from the Dockerfile's side, nothing is wrong. Check the output of a release build for the value you passed.

A misspelled variable **inside** the Dockerfile is a different case, and the `UndefinedVar` check catches it, with one exception:

```dockerfile
FROM alpine:3.22
ARG APP_VERSION=dev
ENV VERSION=$APP_VERSON
RUN echo "[$APP_VERSON]"
```

```console runnable
$ docker build --check .
…
Check complete, 1 warning has been found!

WARNING: UndefinedVar - https://docs.docker.com/go/dockerfile/rule/undefined-var/
Usage of undefined variable '$APP_VERSON' (did you mean $APP_VERSION?)
Dockerfile:3
--------------------
   1 |     FROM alpine:3.22
   2 |     ARG APP_VERSION=dev
   3 | >>> ENV VERSION=$APP_VERSON
   4 |     RUN echo "[$APP_VERSON]"
   5 |     
--------------------
```

- Line 3 is flagged: in `ENV`, BuildKit expands the variable itself, and knows no such name.
- Line 4 has the same typo and is **not** flagged. A shell-form `RUN` hands its variables to the shell, which may define them itself, so the check leaves shell-form `RUN`, `CMD` and `ENTRYPOINT` alone.

### Which instructions expand an argument

BuildKit expands variables in `FROM`, `WORKDIR`, `COPY`, `ADD`, `ENV`, `LABEL`, `EXPOSE`, `USER`, `VOLUME`, `STOPSIGNAL`, `ONBUILD` and `ARG` (the reference calls this "Environment replacement"). It does not expand them in the exec form of `CMD`, `ENTRYPOINT` or `RUN`, because no shell runs there:

```dockerfile
FROM alpine:3.22
ARG FILE=one.txt DIR=/srv/app
WORKDIR $DIR
COPY $FILE ./
CMD ["echo", "$DIR"]
```

```console runnable
$ docker image inspect va:instr --format '{{.Config.WorkingDir}} {{json .Config.Cmd}}'
/srv/app ["echo","$DIR"]
$ docker run --rm va:instr
$DIR
$ docker run --rm va:instr ls
one.txt
```

`WORKDIR` and `COPY` used the values. The exec-form `CMD` stored `$DIR` as literal text, and `echo` printed it as is. `DIR` would not exist in the container anyway: it is an `ARG`.

## From build argument to runtime: ARG into ENV

To let `--build-arg` set a variable the container sees, copy the argument into an `ENV`. This Dockerfile follows the docs' `NODE_ENV` example:

```dockerfile
FROM alpine:3.22
ARG APP_VERSION=1.0
ARG NODE_ENV=production
ENV NODE_ENV=$NODE_ENV
RUN echo "during the build: APP_VERSION=$APP_VERSION NODE_ENV=$NODE_ENV"
```

Built with `docker build --build-arg NODE_ENV=development -t va:env .`, then inspected:

```console runnable
$ docker image inspect va:env --format '{{json .Config.Env}}'
["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin","NODE_ENV=development"]
$ docker run --rm va:env sh -c 'echo "in the container: APP_VERSION=[$APP_VERSION] NODE_ENV=[$NODE_ENV]"'
in the container: APP_VERSION=[] NODE_ENV=[development]
$ docker run --rm -e NODE_ENV=test va:env sh -c 'echo "NODE_ENV=$NODE_ENV"'
NODE_ENV=test
```

- `.Config.Env` is the environment every container starts with. It holds `PATH` from the `alpine` image and `NODE_ENV=development` from the `ENV` line. `APP_VERSION` is not there: it was only an `ARG`.
- In the container, `APP_VERSION` is empty and `NODE_ENV` is `development`.
- `docker run -e NODE_ENV=test` overrides the image's value for that one container.

The docs warn about the other side of this: because `ENV` values persist in containers, "using them can lead to unintended side-effects for the application's runtime" (from the docs). A `NODE_ENV=development` baked in for a test build ships with the image.

### What docker history records

```console runnable
$ docker history --no-trunc --format '{{.CreatedBy}}' va:env | head -4
RUN |2 APP_VERSION=1.0 NODE_ENV=development /bin/sh -c echo "during the build: APP_VERSION=$APP_VERSION NODE_ENV=$NODE_ENV" # buildkit
ENV NODE_ENV=development
ARG NODE_ENV=development
ARG APP_VERSION=1.0
```

Read from the bottom, the newest step is on top:

- `ARG APP_VERSION=1.0` and `ARG NODE_ENV=development` record each `ARG` line with the value it had, **the one you passed**, not the default.
- `ENV NODE_ENV=development` records the expanded `ENV`.
- `RUN |2 APP_VERSION=1.0 NODE_ENV=development /bin/sh -c …` records the `RUN`. The `|2` counts the build arguments in scope for this step, and the two `NAME=value` pairs after it are those arguments. BuildKit writes them because it runs the step with them in its environment. In the source, `runCommandString` builds this prefix with `fmt.Sprintf("|%d", len(tmpBuildEnv))` (from the source).
- `/bin/sh -c` shows the shell form. `# buildkit` marks a history entry that BuildKit wrote.

An argument with no value is recorded too, with nothing after the `=`:

```console runnable
$ docker history --no-trunc --format '{{.CreatedBy}}' va:nodef | head -2
RUN |1 NAME= /bin/sh -c echo "hello [$NAME]" # buildkit
ARG NAME
```

Anyone who can pull the image can read these lines. That is why the docs say build arguments "may persist in the image metadata, as provenance attestations and in the image history, which is why they're not suitable for holding secrets" (from the docs).

### What provenance records

The provenance attestation ([[supply-chain-security]]) is the other place. The same build pushed twice to a local registry, with `--build-arg APP_VERSION=1.2.3`, once with `--provenance=mode=min` and once with `mode=max`, then its `externalParameters.request` read back:

```console runnable
$ docker buildx imagetools inspect localhost:5000/va/prov:max --format '{{json .Provenance.SLSA}}' | jq -c '.buildDefinition.externalParameters.request | {frontend, args}'
{"frontend":"dockerfile.v0","args":{"build-arg:APP_VERSION":"1.2.3"}}
```

- `frontend` is `dockerfile.v0`, the Dockerfile frontend.
- `args` holds every build argument, as `build-arg:NAME`. In `max` mode the value is there in plain text.
- The `min` record has `frontend` but no `args`: `min` leaves the arguments out.

The attestation `docker build` adds by default is `min`, so the arguments reach provenance only when someone asks for `max`. The history lines above are there either way.

```quiz
id: history-prefix
question: "`docker history --no-trunc` shows `RUN |2 APP_VERSION=1.0 NODE_ENV=development /bin/sh -c …`. What is `|2`?"
options:
  - The step's number in the build
  - The number of layers the step created
  - text: The number of build arguments in scope for that `RUN`, whose name and value follow it
    correct: true
  - The number of times the step ran
explain: "BuildKit runs each `RUN` with the stage's build arguments in its environment, and records them in the history as `|n` followed by the `NAME=value` pairs."
```

### ENV wins over ARG

If an `ENV` sets the same name as an `ARG`, the `ENV` wins for every step after it:

```dockerfile
FROM alpine:3.22
ARG CONT_IMG_VER
ENV CONT_IMG_VER=hello
RUN echo $CONT_IMG_VER
```

```console runnable
$ docker build --no-cache --build-arg CONT_IMG_VER=v2.0.1 .
…
#5 [2/2] RUN echo hello
#5 0.076 hello
```

The `--build-arg` value `v2.0.1` loses: the title already shows `hello`.

## Arguments and the build cache

"`ARG` variables are not persisted into the built image as `ENV` variables are. However, `ARG` variables do impact the build cache in similar ways. If a Dockerfile defines an `ARG` variable whose value is different from a previous build, then a "cache miss" occurs upon its first usage, not its definition" (from the reference). And every `RUN` after the `ARG` counts as a usage, because the argument is in its environment.

```dockerfile
FROM alpine:3.22
ARG CONT_IMG_VER
COPY a.txt /a.txt
RUN echo hello
RUN echo "version $CONT_IMG_VER"
```

Built with `--build-arg CONT_IMG_VER=1`, then again with the same value, then with `2`:

```console runnable
$ docker build --build-arg CONT_IMG_VER=1 .
…
#4 [1/4] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#6 [2/4] COPY a.txt /a.txt
#6 CACHED
#7 [3/4] RUN echo hello
#7 CACHED
#8 [4/4] RUN echo "version 1"
#8 CACHED
…
$ docker build --build-arg CONT_IMG_VER=2 .
…
#4 [1/4] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#6 [2/4] COPY a.txt /a.txt
#6 CACHED
#7 [3/4] RUN echo hello
#7 0.092 hello
#8 [4/4] RUN echo "version 2"
#8 0.099 version 2
```

- With the same value, all three steps are `CACHED`.
- With `2`, the `ARG` line itself misses nothing, and `COPY` stays `CACHED`: a `COPY` does not use the argument.
- `RUN echo hello` runs again although it never mentions `CONT_IMG_VER`. It is the first `RUN` after the `ARG`, it runs with `CONT_IMG_VER=2` in its environment, and a different environment is a different step. The history shows it:

```console runnable
$ docker history --no-trunc --format '{{.CreatedBy}}' va:cache | head -3
RUN |1 CONT_IMG_VER=2 /bin/sh -c echo "version $CONT_IMG_VER" # buildkit
RUN |1 CONT_IMG_VER=2 /bin/sh -c echo hello # buildkit
COPY a.txt /a.txt # buildkit
```

So **declare an `ARG` just before the step that needs it**. Declared at the top of a stage, a value that changes on every build, such as a commit SHA or a build number, reruns every `RUN` in the stage.

```quiz
id: arg-cache
question: "A stage declares `ARG BUILD_NUMBER` right after `FROM`, then has `RUN apk add curl`, `COPY . .` and `RUN make`. CI passes a new `BUILD_NUMBER` each time. Which steps miss the cache on every build?"
options:
  - Only steps that mention `$BUILD_NUMBER`
  - text: "Both `RUN` steps: each runs with `BUILD_NUMBER` in its environment. `COPY` stays cached if the files did not change"
    correct: true
  - Every step, including `COPY`
  - None, because build arguments are not part of the cache key
explain: "The miss happens at the first usage, and every `RUN` after an `ARG` uses it. Move `ARG BUILD_NUMBER` down to just before the step that needs it."
```

## Predefined arguments

Some arguments exist without an `ARG` line. BuildKit fills in two groups: the proxy arguments and the platform arguments.

### Proxy arguments

These are predefined, in both cases: `HTTP_PROXY`, `HTTPS_PROXY`, `FTP_PROXY`, `NO_PROXY` and `ALL_PROXY`, and their lowercase forms. "You don't need to declare or reference these arguments in the Dockerfile. Specifying a proxy with `--build-arg` is enough to make your build use the proxy" (from the docs).

```dockerfile
FROM alpine:3.22
RUN env | grep -i proxy | sort; echo "HTTP_PROXY=$HTTP_PROXY"
```

```console runnable
$ docker build --build-arg HTTP_PROXY=http://user:pass@proxy.lon.example.com -t va:proxy1 .
…
#5 [2/2] RUN env | grep -i proxy | sort; echo "HTTP_PROXY=$HTTP_PROXY"
#5 0.083 HTTP_PROXY=http://user:pass@proxy.lon.example.com
#5 0.083 http_proxy=http://user:pass@proxy.lon.example.com
#5 0.083 HTTP_PROXY=http://user:pass@proxy.lon.example.com
$ docker history --no-trunc --format '{{.CreatedBy}}' va:proxy1 | head -1
RUN /bin/sh -c env | grep -i proxy | sort; echo "HTTP_PROXY=$HTTP_PROXY" # buildkit
```

- The `RUN` sees the proxy in **both** cases, `HTTP_PROXY` and `http_proxy`, though only one was passed. Tools differ in which one they read, so BuildKit sets both.
- The title shows `$HTTP_PROXY` unexpanded: no `ARG` declares it.
- The history line has no `|1 HTTP_PROXY=…`. The docs give the reason: excluding these arguments "reduces the risk of accidentally leaking sensitive authentication information in an `HTTP_PROXY` variable" (from the reference). Here the proxy URL holds a user and password.

They are also left out of the cache key. The same build from another office, through another proxy:

```console runnable
$ docker build --build-arg HTTP_PROXY=http://user:pass@proxy.sfo.example.com -t va:proxy2 .
…
#5 [2/2] RUN env | grep -i proxy | sort; echo "HTTP_PROXY=$HTTP_PROXY"
#5 CACHED
```

A lowercase argument sets the uppercase one too:

```console runnable
$ docker build --no-cache --build-arg http_proxy=http://proxy.lon.example.com:3128 --build-arg no_proxy=localhost,.internal .
…
#5 0.095 HTTP_PROXY=http://proxy.lon.example.com:3128
#5 0.095 NO_PROXY=localhost,.internal
#5 0.095 http_proxy=http://proxy.lon.example.com:3128
#5 0.095 no_proxy=localhost,.internal
#5 0.095 HTTP_PROXY=http://proxy.lon.example.com:3128
```

**Declaring** one with `ARG` turns it into an ordinary argument, and both protections go:

```dockerfile
FROM alpine:3.22
ARG HTTP_PROXY
RUN env | grep -i proxy | sort; echo "HTTP_PROXY=$HTTP_PROXY"
```

```console runnable
$ docker build --build-arg HTTP_PROXY=http://user:pass@proxy.lon.example.com -t va:proxy3 .
…
#5 [2/2] RUN env | grep -i proxy | sort; echo "HTTP_PROXY=http://user:pass@proxy.lon.example.com"
$ docker history --no-trunc --format '{{.CreatedBy}}' va:proxy3 | head -1
RUN |1 HTTP_PROXY=http://user:pass@proxy.lon.example.com /bin/sh -c env | grep -i proxy | sort; echo "HTTP_PROXY=$HTTP_PROXY" # buildkit
$ docker build --build-arg HTTP_PROXY=http://user:pass@proxy.sfo.example.com -t va:proxy4 .
…
#4 CACHED
#5 [2/2] RUN env | grep -i proxy | sort; echo "HTTP_PROXY=http://user:pass@proxy.sfo.example.com"
```

The title and the history now hold the password, and the San Francisco proxy runs the step again (`#4 CACHED` is the `FROM` step; `#5` is not cached). "All predefined `ARG` variables are exempt from caching unless there is a matching `ARG` statement in the Dockerfile" (from the reference).

```quiz
id: proxy-arg
question: "A Dockerfile has no `ARG` for proxies. You build with `--build-arg HTTPS_PROXY=http://user:pass@proxy.example.com`. Which is true?"
options:
  - The build ignores the value, because nothing declares it
  - "The value is in `docker history`, after `RUN |1`"
  - text: "`RUN` steps see both `HTTPS_PROXY` and `https_proxy`, the value is left out of the history and the cache key, and changing the proxy keeps the cache"
    correct: true
  - Every `RUN` step misses the cache on each build
explain: "Proxy arguments are predefined. Only an `ARG HTTPS_PROXY` line would put the value in the history and the cache key."
```

### Platform arguments

BuildKit sets eight arguments that describe two platforms (from the reference):

- `TARGETPLATFORM`: the platform of the build result, for example `linux/amd64` or `linux/arm/v7`. `TARGETOS`, `TARGETARCH` and `TARGETVARIANT` are its parts.
- `BUILDPLATFORM`: the platform of the node performing the build. `BUILDOS`, `BUILDARCH` and `BUILDVARIANT` are its parts.

They are in the global scope, so a stage must declare them. This Dockerfile writes all eight into a file and exports it:

```dockerfile
FROM --platform=$BUILDPLATFORM alpine:3.22 AS info
ARG TARGETPLATFORM TARGETOS TARGETARCH TARGETVARIANT BUILDPLATFORM BUILDOS BUILDARCH BUILDVARIANT
RUN printf 'TARGETPLATFORM=%s TARGETOS=%s TARGETARCH=%s TARGETVARIANT=%s\nBUILDPLATFORM=%s BUILDOS=%s BUILDARCH=%s BUILDVARIANT=%s\n' \
      "$TARGETPLATFORM" "$TARGETOS" "$TARGETARCH" "$TARGETVARIANT" "$BUILDPLATFORM" "$BUILDOS" "$BUILDARCH" "$BUILDVARIANT" > /platform.txt

FROM scratch
COPY --from=info /platform.txt /
```

```console runnable
$ docker buildx build -q -o out-default .

$ cat out-default/platform.txt
TARGETPLATFORM=linux/arm64 TARGETOS=linux TARGETARCH=arm64 TARGETVARIANT=
BUILDPLATFORM=linux/arm64 BUILDOS=linux BUILDARCH=arm64 BUILDVARIANT=
$ docker buildx build -q --platform linux/arm/v7,linux/arm64,linux/amd64 -o out .

$ for d in out/*; do echo "$d:"; cat $d/platform.txt; done
out/linux_amd64:
TARGETPLATFORM=linux/amd64 TARGETOS=linux TARGETARCH=amd64 TARGETVARIANT=
BUILDPLATFORM=linux/arm64 BUILDOS=linux BUILDARCH=arm64 BUILDVARIANT=
out/linux_arm64:
TARGETPLATFORM=linux/arm64 TARGETOS=linux TARGETARCH=arm64 TARGETVARIANT=
BUILDPLATFORM=linux/arm64 BUILDOS=linux BUILDARCH=arm64 BUILDVARIANT=
out/linux_arm_v7:
TARGETPLATFORM=linux/arm/v7 TARGETOS=linux TARGETARCH=arm TARGETVARIANT=v7
BUILDPLATFORM=linux/arm64 BUILDOS=linux BUILDARCH=arm64 BUILDVARIANT=
```

- With `-q` and a local output there is no image ID to print, so the build prints an empty line.
- Without `--platform`, the target is the builder's own platform, `linux/arm64`, and both lines match.
- With three platforms, `-o out` (the local exporter, from the Build outputs and exporters lesson) writes one folder per platform. `TARGET*` changes in each; `BUILD*` stays `linux/arm64`, the machine doing the work.
- Only `linux/arm/v7` has a variant: `TARGETARCH=arm`, `TARGETVARIANT=v7`. For `amd64` and `arm64` the variant is empty.
- `FROM --platform=$BUILDPLATFORM` ran the `info` stage natively for all three targets, so no emulation was needed. `FROM scratch` has no `RUN`.

Used without being declared, a platform argument is empty, like any global argument:

```console runnable
$ docker build --no-cache -f Dockerfile.nodecl .
…
#5 [2/2] RUN echo "TARGETARCH=[$TARGETARCH]"
#5 0.107 TARGETARCH=[]
```

Their real use is cross-compiling: run the compiler **natively** and ask it for the target architecture, instead of emulating every `RUN` step for other CPUs:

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

`FROM --platform=$BUILDPLATFORM` keeps the build stage on the fast native platform; only the small final stage is per target, and it only copies files. [[multi-platform-and-cache]] builds this for real.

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

```quiz
id: platform-values
question: "On an arm64 builder, `docker buildx build --platform linux/arm/v7 …` runs a stage that declares the platform arguments. What are `TARGETARCH`, `TARGETVARIANT` and `BUILDARCH`?"
options:
  - "`arm/v7`, empty, `arm64`"
  - text: "`arm`, `v7`, `arm64`"
    correct: true
  - "`arm`, `v7`, `arm`"
  - "`armv7`, empty, `aarch64`"
explain: "The captured `out/linux_arm_v7` file says `TARGETARCH=arm TARGETVARIANT=v7` and `BUILDARCH=arm64`: BUILD describes the machine doing the work."
```

## BuildKit's built-in arguments

The reference lists nine more arguments that configure BuildKit itself. Pass them with `--build-arg`. Like the proxy arguments, they need no `ARG` line:

| Argument | Type | What it does (from the reference) |
| --- | --- | --- |
| `BUILDKIT_BUILD_NAME` | String | "Override the build name shown in `buildx history` command and Docker Desktop Builds view." |
| `BUILDKIT_CACHE_MOUNT_NS` | String | "Set optional cache ID namespace." |
| `BUILDKIT_CONTEXT_KEEP_GIT_DIR` | Bool | "Trigger Git context to keep the `.git` directory." |
| `BUILDKIT_GIT_ADVICE` | Bool | "Show Git advice messages from BuildKit-managed Git operations. Defaults to `false`." |
| `BUILDKIT_INLINE_CACHE` | Bool | "Inline cache metadata to image config or not." |
| `BUILDKIT_MULTI_PLATFORM` | Bool | "Opt into deterministic output regardless of multi-platform output or not." |
| `BUILDKIT_SANDBOX_HOSTNAME` | String | "Set the hostname (default `buildkitsandbox`)" |
| `BUILDKIT_SYNTAX` | String | "Set frontend image. Set to `dockerfile.v0` to ignore the Dockerfile `# syntax=` directive and use the built-in frontend instead." |
| `SOURCE_DATE_EPOCH` | Int | "Set the Unix timestamp for created image and layers." |

Each one, tried:

### BUILDKIT_BUILD_NAME

Every build leaves a record that `docker buildx history ls` lists (the Inspecting and debugging builds lesson). Its name is the context folder's name by default, with the target in parentheses when you pass `--target`, such as `f7 (fresh)`. Two builds in folders `g10` and `g11`, then one in `g11` with a name:

```console runnable
$ docker build --no-cache --build-arg BUILDKIT_BUILD_NAME=nightly-release .
$ docker buildx history ls
BUILD ID                    NAME                   STATUS      CREATED AT               DURATION   
xq4i9m4dcphafelxeodchjp0h   nightly-release        Completed   Less than a second ago   0.6s       
sn6cidj9yumcgrvmmdro8redf   g11                    Completed   1 second ago             0.6s       
r9uvxnnx2d12mebqt96kz25q9   g10                    Completed   2 seconds ago            0.7s       
```

In CI, where every build runs in a folder called `src` or `workspace`, a name such as the branch or the release makes the list readable.

### BUILDKIT_SANDBOX_HOSTNAME

Every `RUN` step runs in a sandbox whose hostname is `buildkitsandbox`:

```dockerfile
FROM alpine:3.22
RUN hostname; cat /etc/hosts | grep -v "^#"
```

```console runnable
$ docker build --no-cache .
…
#5 [2/2] RUN hostname; cat /etc/hosts | grep -v "^#"
#5 0.082 buildkitsandbox
#5 0.082 127.0.0.1	localhost buildkitsandbox
#5 0.082 ::1	localhost ip6-localhost ip6-loopback
$ docker build --no-cache --build-arg BUILDKIT_SANDBOX_HOSTNAME=builder1.example.internal .
…
#5 [2/2] RUN hostname; cat /etc/hosts | grep -v "^#"
#5 0.074 builder1.example.internal
#5 0.074 127.0.0.1	localhost builder1.example.internal
#5 0.074 ::1	localhost ip6-localhost ip6-loopback
```

BuildKit writes the name into both the hostname and the `127.0.0.1` line of `/etc/hosts`. Test suites or license checks that look at the hostname during the build are the usual reason to set it.

### BUILDKIT_CACHE_MOUNT_NS

A cache mount (the next lesson) keeps its contents between builds. This argument puts a namespace in front of every cache mount's ID, so builds with different namespaces get different caches:

```dockerfile
FROM alpine:3.22
ARG RUN_ID
RUN --mount=type=cache,target=/cache echo "$RUN_ID" >> /cache/runs && cat /cache/runs
```

```console runnable
$ docker build --build-arg RUN_ID=first .
…
#5 [stage-0 2/2] RUN --mount=type=cache,target=/cache echo "first" >> /cache/runs && cat /cache/runs
#5 0.132 first
$ docker build --build-arg RUN_ID=second .
…
#5 [stage-0 2/2] RUN --mount=type=cache,target=/cache echo "second" >> /cache/runs && cat /cache/runs
#5 0.106 first
#5 0.106 second
$ docker build --build-arg RUN_ID=third --build-arg BUILDKIT_CACHE_MOUNT_NS=team-b .
…
#5 [stage-0 2/2] RUN --mount=type=cache,target=/cache echo "third" >> /cache/runs && cat /cache/runs
#5 0.093 third
```

- The second build finds the first one's line: same cache.
- With the namespace `team-b`, the build gets an empty cache of its own and prints only `third`.
- `stage-0` is the automatic name of an unnamed stage. BuildKit drops it from the title when the Dockerfile has one stage, but a `RUN --mount` counts its mount source as a second one, so the name stays (from the source).

Two projects sharing one builder use this to keep their caches apart.

### BUILDKIT_CONTEXT_KEEP_GIT_DIR

A build from a Git URL ([[writing-dockerfiles]]) checks the repository out without its `.git` folder. The repository here is served from a local web server, and its Dockerfile is:

```dockerfile
FROM alpine:3.22
RUN apk add -q --no-cache git
WORKDIR /src
RUN --mount=target=. ls -A; git rev-parse --short HEAD || echo "no .git"
```

```console runnable
$ docker build --no-cache http://127.0.0.1:8088/app.git#main
…
#6 [stage-0 4/4] RUN --mount=target=. ls -A; git rev-parse --short HEAD || echo "no .git"
#6 0.149 Dockerfile
#6 0.149 app.txt
#6 0.151 fatal: not a git repository (or any parent up to mount point /)
#6 0.151 Stopping at filesystem boundary (GIT_DISCOVERY_ACROSS_FILESYSTEM not set).
#6 0.151 no .git
$ docker build --no-cache --build-arg BUILDKIT_CONTEXT_KEEP_GIT_DIR=1 http://127.0.0.1:8088/app.git#main
…
#7 [stage-0 4/4] RUN --mount=target=. ls -A; git rev-parse --short HEAD || echo "no .git"
#7 0.175 .git
#7 0.175 Dockerfile
#7 0.175 app.txt
#7 0.177 1df6d6b
```

- `RUN --mount=target=.` bind-mounts the context over the working directory `/src` for this one step.
- Without the argument, the context has two files and `git` finds no repository.
- With `=1`, `.git` is there, and `git rev-parse --short HEAD` prints the commit, `1df6d6b`. A build can now stamp its own revision into the program, as the docs' example does with `make REVISION=$(git rev-parse HEAD) build`.

### BUILDKIT_GIT_ADVICE

Git prints "advice", lines that start with `hint:`, for example after checking out a commit that no branch points to. BuildKit turns it off by default. In BuildKit's source, the `false` setting runs git with `-c advice.detachedHead=false` and the environment variable `GIT_ADVICE=0`, and `true` sets `GIT_ADVICE=1` (from the source).

Builds from a tag (`#v1.0`) and from a full commit SHA, run once with the default and once with `--build-arg BUILDKIT_GIT_ADVICE=1`, printed the same lines. The commit build, with advice on:

```console runnable
$ docker build --no-cache --build-arg BUILDKIT_GIT_ADVICE=1 "http://127.0.0.1:8088/app.git#251ac75d8fa7a2f30788aed505658a56a2d0bae5"
#1 [internal] load git source http://127.0.0.1:8088/app.git#251ac75d8fa7a2f30788aed505658a56a2d0bae5
#1 0.024 Initialized empty Git repository in /var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/494/fs/
#1 0.031 fatal: Not a valid object name 251ac75d8fa7a2f30788aed505658a56a2d0bae5^{commit}
#1 0.043 From http://127.0.0.1:8088/app
#1 0.043  * branch            251ac75d8fa7a2f30788aed505658a56a2d0bae5 -> FETCH_HEAD
#1 0.043  * [new tag]         v1.0       -> v1.0
#1 0.048 251ac75d8fa7a2f30788aed505658a56a2d0bae5
#1 DONE 0.1s
```

- `Initialized empty Git repository` is BuildKit creating a fresh repository to fetch into.
- `fatal: Not a valid object name …^{commit}` is not an error in the build. BuildKit first asks whether it already has the commit; it does not, so it fetches it.
- `* branch … -> FETCH_HEAD` is the fetch of that one commit, and the tag comes along.

BuildKit's operations here produced no `hint:` lines in either mode, so the switch changed nothing. It matters when a Git operation does print advice, and you want to see it while debugging a Git context.

### BUILDKIT_INLINE_CACHE

`BUILDKIT_INLINE_CACHE=1` writes cache metadata into the image's configuration, so that a later build can use the pushed image as a cache source with `--cache-from` ([[multi-platform-and-cache]] covers it). The same two-line Dockerfile, pushed to a local registry once with it and once without, then the keys of each image's config blob:

```dockerfile
FROM alpine:3.22
RUN echo inline > /inline.txt
```

```console runnable
$ docker buildx build -q --build-arg BUILDKIT_INLINE_CACHE=1 -t localhost:5000/va/inline:1 --push .
sha256:4c915e27f5bc2972455c2a6cca0bbdf4e74b0e86bb571c367204c9301cdb13a1
$ crane config --insecure --platform linux/arm64 localhost:5000/va/inline:1 | jq -c keys
["architecture","config","created","history","moby.buildkit.cache.v0","os","rootfs"]
$ crane config --insecure --platform linux/arm64 localhost:5000/va/inline:2 | jq -c keys
["architecture","config","created","history","os","rootfs"]
$ crane config --insecure --platform linux/arm64 localhost:5000/va/inline:1 | jq -r '."moby.buildkit.cache.v0"' | base64 -d | jq -c .
[{"digest":"sha256:3df97fd9e67c5720080be6193235a22b8a60b38871826d559a264e007b9db009"},{"layers":[{"layer":1,"createdAt":"2026-09-29T15:49:45.299610883Z"}],"digest":"sha256:3edba2c689d2ced34ef132b90e5b501a7d575de74dc6527f519c8afae9af063c","inputs":[[{"selector":"sha256:8a5edab282632443219e051e4ade2d1d5bbc671c781051bf1437897cbdfea0f1","link":0}]]},{"digest":"sha256:e2dad98846f702c7084f0cd57014bd2a663000242b8376b76baf10cd71e56a1f"}]
```

- `crane config` fetches an image's config blob from the registry. `--insecure` allows plain HTTP to `localhost:5000`, and `--platform linux/arm64` picks the image from the index the push made.
- `inline:1` has one extra key, `moby.buildkit.cache.v0`. `inline:2`, pushed without the argument, has the six keys every image config has.
- The value is base64. Decoded, it is BuildKit's cache graph: a list of cache records, each with a `digest` (the cache key of a step), the `layers` it produced with their creation time, and `inputs` that link a record to the one before it. A later build with `--cache-from localhost:5000/va/inline:1` reads this list to decide which steps it can skip.
- `docker image inspect --format '{{json .Config.Labels}}'` printed `null` for the image built this way: the metadata is not a label, it sits beside `config` in the blob.

The same result comes from `--cache-to type=inline`. The argument is the older way.

### BUILDKIT_MULTI_PLATFORM

A build for one platform normally produces a plain image manifest. `BUILDKIT_MULTI_PLATFORM=1` makes it produce an image index, the format a multi-platform build uses, even for one platform. Two pushes of a `FROM alpine:3.22` image to a local registry, with `--provenance=false` so that no attestation adds an index of its own, then `crane manifest` for each:

```console runnable
$ docker buildx build -q --provenance=false -t localhost:5000/lab/mp:single --push .
sha256:e8040afd0baadf6f20375eb5456b66741c5cd9bc10a4fa67e1210e8d0dd7c3ef
$ docker buildx build -q --provenance=false --build-arg BUILDKIT_MULTI_PLATFORM=1 -t localhost:5000/lab/mp:forced --push .
sha256:5f6abd59ae1db271e1329d21a31a5513a1120aad018fef176f034ada8da7165e
$ crane manifest --insecure localhost:5000/lab/mp:single | jq -c '{mediaType, manifests: (.manifests // [] | map(.platform))}'
{"mediaType":"application/vnd.oci.image.manifest.v1+json","manifests":[]}
$ crane manifest --insecure localhost:5000/lab/mp:forced | jq -c '{mediaType, manifests: (.manifests // [] | map(.platform))}'
{"mediaType":"application/vnd.oci.image.index.v1+json","manifests":[{"architecture":"arm64","os":"linux"}]}
```

`jq` prints the manifest's `mediaType` and the platform of each entry in `manifests`, or an empty list when there is none.

- `single` is an OCI image manifest: one image, no list of platforms.
- `forced` is an OCI image index that lists one manifest, for `linux/arm64`.

A pipeline that builds some images for one platform and some for several can set this so that every image has the same shape. That is what "deterministic output regardless of multi-platform output or not" means.

### BUILDKIT_SYNTAX

The first line of a Dockerfile can pick the frontend, the program that turns the Dockerfile into build steps: `# syntax=docker/dockerfile:1`. `BUILDKIT_SYNTAX` overrides that line from the command line. A Dockerfile whose syntax line names a version that does not exist:

```console runnable
$ docker build --no-cache .
--------------------
   1 | >>> # syntax=docker/dockerfile:1.99
   2 |     FROM alpine:3.22
   3 |     RUN echo parsed
--------------------
ERROR: failed to build: failed to solve: failed to resolve source metadata for docker.io/docker/dockerfile:1.99: docker.io/docker/dockerfile:1.99: not found
$ docker build --no-cache --build-arg BUILDKIT_SYNTAX=docker/dockerfile:1 .
#1 resolve image config for docker-image://docker.io/docker/dockerfile:1
…
#7 [2/2] RUN echo parsed
#7 0.091 parsed
```

The argument wins over the broken line, and the build uses `docker/dockerfile:1`.

The reference says `dockerfile.v0` selects "the built-in frontend instead". With BuildKit v0.33.0 in the Engine, and whatever `moby/buildkit:buildx-stable-1` currently holds in a `docker-container` builder, it does **not**:

```console runnable
$ docker build --no-cache --build-arg BUILDKIT_SYNTAX=dockerfile.v0 .
#0 building with "default" instance using docker driver

#1 resolve image config for docker-image://docker.io/library/dockerfile.v0:latest
#1 ERROR: docker.io/library/dockerfile.v0:latest: not found
------
 > resolve image config for docker-image://docker.io/library/dockerfile.v0:latest:
------
ERROR: failed to build: failed to solve: failed to resolve source metadata for docker.io/library/dockerfile.v0:latest: docker.io/library/dockerfile.v0:latest: not found
```

On the `docker-container` builder the last line reads `pull access denied, repository does not exist or may require authorization` instead. BuildKit's source explains it: when `BUILDKIT_SYNTAX` is set, the built-in frontend passes its value to `forwardGateway`, which asks the gateway frontend to run it as an **image** reference (`opts["source"] = ref`, `Frontend: "gateway.v0"`, from the source). `dockerfile.v0` becomes `docker.io/library/dockerfile.v0:latest`, which does not exist. To get past a bad syntax line today, point the argument at a real frontend image, as above, or delete the line.

### SOURCE_DATE_EPOCH

`SOURCE_DATE_EPOCH` sets the timestamps BuildKit writes into the image. It is the start of reproducible builds, where two builds of the same source give the same digest. The Reproducible builds lesson of this module covers it with the exporter options it needs.

```quiz
id: builtin-args
question: "Which `--build-arg` makes a build's `RUN` steps see the hostname `ci-runner-7` instead of `buildkitsandbox`?"
options:
  - "`BUILDKIT_BUILD_NAME=ci-runner-7`"
  - text: "`BUILDKIT_SANDBOX_HOSTNAME=ci-runner-7`"
    correct: true
  - "`HOSTNAME=ci-runner-7`"
  - "`BUILDKIT_HOST=ci-runner-7`"
explain: "`BUILDKIT_BUILD_NAME` names the build record. `BUILDKIT_HOST` is an environment variable for Buildx that points it at a BuildKit daemon."
```

```quiz
id: syntax-v0
question: "In the captures, what did `--build-arg BUILDKIT_SYNTAX=dockerfile.v0` do on BuildKit v0.33.0?"
options:
  - It ignored the `# syntax=` line and used the built-in frontend, as the reference says
  - It had no effect
  - text: "It failed: BuildKit treated `dockerfile.v0` as an image, `docker.io/library/dockerfile.v0:latest`, which was not found"
    correct: true
  - It printed a deprecation warning
explain: "The built-in frontend forwards any `BUILDKIT_SYNTAX` value to the gateway frontend as an image reference. `BUILDKIT_SYNTAX=docker/dockerfile:1` does work."
```

```command
id: arg-cmd
question: Build the current folder as `app:edge`, setting the build argument `ALPINE_VERSION` to `3.24`.
accept:
  - docker build --build-arg ALPINE_VERSION=3.24 -t app:edge .
  - docker build -t app:edge --build-arg ALPINE_VERSION=3.24 .
  - docker buildx build --build-arg ALPINE_VERSION=3.24 -t app:edge .
pattern: '^docker (buildx )?build (--build-arg[ =]ALPINE_VERSION=3\.24 (-t|--tag)[ =]app:edge|(-t|--tag)[ =]app:edge --build-arg[ =]ALPINE_VERSION=3\.24) \.$'
```

```command
id: keep-git-cmd
question: "Build `https://github.com/acme-corp/report.git#main` with its `.git` folder kept in the context."
accept:
  - docker build --build-arg BUILDKIT_CONTEXT_KEEP_GIT_DIR=1 https://github.com/acme-corp/report.git#main
  - docker buildx build --build-arg BUILDKIT_CONTEXT_KEEP_GIT_DIR=1 https://github.com/acme-corp/report.git#main
pattern: '^docker (buildx )?build --build-arg[ =]BUILDKIT_CONTEXT_KEEP_GIT_DIR=(1|true) https://github\.com/acme-corp/report\.git#main$'
```

```mistakes
- **Using a global ARG inside a stage without redeclaring it.** It is silently empty, and the step title still shows `${NAME}`.
- **Expecting an ARG from one stage in an unrelated stage.** Only stages built `FROM` it inherit it. `COPY --from` brings files, not variables.
- **Forgetting `ARG TARGETARCH`** before using it in a `RUN` step.
- **Misspelling the name in `--build-arg`.** Nothing warns; the default is used. Check the value in the output.
- **Declaring a changing ARG at the top of a stage.** Every `RUN` after it misses the cache when the value changes.
- **Declaring `ARG HTTP_PROXY`.** It puts the proxy, credentials and all, into the history and the cache key.
- **Passing secrets as build arguments.** The history keeps them after `RUN |n`, and `max` provenance lists them.
- **Trusting `BUILDKIT_SYNTAX=dockerfile.v0`.** On BuildKit v0.33.0 it fails; name a real frontend image.
```

## Practice

```task
id: args-demo
title: Parameterize the base image and the version
goal: |
  In `~/lab/m05/args`, write a Dockerfile that:

  - takes `ALPINE_VERSION` (default `3.22`) before `FROM` and uses it for `alpine:${ALPINE_VERSION}`
  - takes `APP_VERSION` (default `dev`) and exposes it to containers as the environment variable `APP_VERSION`
  - writes the target architecture into `/arch` at build time

  Build it with `APP_VERSION=1.2.3` and `ALPINE_VERSION=3.21` as `args-demo:1.2.3`.
hints:
  - "`ARG TARGETARCH` inside the stage, then `RUN echo \"$TARGETARCH\" > /arch`."
  - "`ARG APP_VERSION=dev` then `ENV APP_VERSION=$APP_VERSION`."
checks:
  - name: Version, Alpine release and architecture are right
    run: docker run --rm args-demo:1.2.3 sh -c 'echo $APP_VERSION; cut -d. -f1,2 /etc/alpine-release; cat /arch'
    match: '1\.2\.3\n3\.21\n(amd64|arm64|arm|386|ppc64le|s390x|riscv64)'
solution: |
  mkdir -p /home/learner/lab/m05/args && cd /home/learner/lab/m05/args
  cat > Dockerfile <<'EOF'
  ARG ALPINE_VERSION=3.22
  FROM alpine:${ALPINE_VERSION}
  ARG APP_VERSION=dev
  ENV APP_VERSION=$APP_VERSION
  ARG TARGETARCH
  RUN echo "$TARGETARCH" > /arch
  EOF
  docker build --build-arg APP_VERSION=1.2.3 --build-arg ALPINE_VERSION=3.21 -t args-demo:1.2.3 .
  cd ~
```

```task
id: named-sandbox
title: A named build on a named host
goal: |
  `~/lab/m05/named` holds a Dockerfile that records the hostname its `RUN` step sees in `/built-on`. Do not change it.

  Build it as `named:1` so that:

  - the `RUN` step sees the hostname `ci-runner-7`
  - the build is listed in `docker buildx history ls` under the name `release-candidate`
hints:
  - "Both are BuildKit built-in arguments, passed with `--build-arg`."
  - "`BUILDKIT_SANDBOX_HOSTNAME` sets the hostname; `BUILDKIT_BUILD_NAME` names the record."
setup: |
  rm -rf /home/learner/lab/m05/named && mkdir -p /home/learner/lab/m05/named
  printf 'FROM alpine:3.22\nRUN hostname > /built-on\n' > /home/learner/lab/m05/named/Dockerfile
  docker image rm -f named:1 >/dev/null 2>&1 || true
checks:
  - name: The RUN step saw the hostname ci-runner-7
    run: docker run --rm named:1 cat /built-on
    expect: ci-runner-7
  - name: The Dockerfile is unchanged
    run: cat /home/learner/lab/m05/named/Dockerfile
    expect: "FROM alpine:3.22\nRUN hostname > /built-on"
  - name: A completed build is named release-candidate
    run: docker buildx history ls --filter status=completed --format '{{.Name}}' | grep -x release-candidate | head -1
    expect: release-candidate
solution: |
  cd /home/learner/lab/m05/named
  docker build --build-arg BUILDKIT_SANDBOX_HOSTNAME=ci-runner-7 --build-arg BUILDKIT_BUILD_NAME=release-candidate -t named:1 .
  cd ~
```

```exercise
id: scope-fix
title: Fix the empty version
prompt: |
  This Dockerfile should print `version: 1.0` by default and `version: 2.0` when built with `--build-arg APP_VERSION=2.0`, but it prints `version: ` with nothing after it. Fix it, keeping `ARG APP_VERSION=1.0` as the first line.
file: /home/learner/lab/m05/scope/Dockerfile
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
    run: cd /home/learner/lab/m05/scope && docker build -q -t scope-check:default . >/dev/null && docker run --rm scope-check:default
    expect: "version: 1.0"
  - name: --build-arg APP_VERSION=2.0 prints version 2.0
    run: cd /home/learner/lab/m05/scope && docker build -q --build-arg APP_VERSION=2.0 -t scope-check:2 . >/dev/null && docker run --rm scope-check:2
    expect: "version: 2.0"
solution: |
  ARG APP_VERSION=1.0
  FROM alpine:3.22
  ARG APP_VERSION
  RUN echo "version: $APP_VERSION" > /version.txt
  CMD ["cat", "/version.txt"]
```

```exercise
id: cache-friendly-arg
title: Stop the build number from rerunning everything
prompt: |
  CI builds this Dockerfile with a new `--build-arg BUILD_NUMBER=…` every time, and the slow `apk add` step reruns on every build, though it does not use the number. Move one line so that a new build number reruns only the step that writes `/build-number`. Keep every instruction.
file: /home/learner/lab/m05/buildno/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22
  ARG BUILD_NUMBER=0
  RUN apk add --no-cache jq && echo installed > /deps
  RUN echo "$BUILD_NUMBER" > /build-number
lint:
  - name: Still declares BUILD_NUMBER
    match: '^ARG BUILD_NUMBER=0$'
  - name: Still installs jq
    match: 'apk add --no-cache jq'
before: |
  cd /home/learner/lab/m05/buildno
  # Both checks below build this Dockerfile, and its `apk add` fetches from the Alpine CDN. A
  # check gets 30 seconds, and a cold fetch has run past that and timed out both of them. Warm
  # the layer here instead, where the budget is five minutes: BuildKit keys a RUN by its command
  # and its parent, not by the file it came from, so this separate Dockerfile fills the same
  # cache record and every later build of that step is a hit.
  printf 'FROM alpine:3.22\nRUN apk add --no-cache jq && echo installed > /deps\n' > Dockerfile.warm
  docker build -q -f Dockerfile.warm -t buildno:warm . >/dev/null 2>&1
  docker image rm -f buildno:warm buildno:a buildno:b buildno:2 >/dev/null 2>&1
  rm -f Dockerfile.warm
  true
checks:
  - name: A new build number reuses the apk step
    run: cd /home/learner/lab/m05/buildno && n=$(od -An -N4 -tu4 /dev/urandom | tr -d ' ') && docker build -q --build-arg BUILD_NUMBER=$n -t buildno:a . >/dev/null && BUILDKIT_PROGRESS=plain docker build --build-arg BUILD_NUMBER=$((n+1)) -t buildno:b . 2>&1 | grep -A1 'apk add' | grep -c CACHED
    expect: "1"
  - name: The image records the build number
    run: cd /home/learner/lab/m05/buildno && docker build -q --build-arg BUILD_NUMBER=2 -t buildno:2 . >/dev/null && docker run --rm buildno:2 cat /build-number
    expect: "2"
solution: |
  FROM alpine:3.22
  RUN apk add --no-cache jq && echo installed > /deps
  ARG BUILD_NUMBER=0
  RUN echo "$BUILD_NUMBER" > /build-number
```
