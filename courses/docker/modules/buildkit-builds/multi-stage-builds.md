---
id: multi-stage-builds
title: Multi-stage builds
summary: "Build tools, compilers and source code make images huge, and none of them are needed at run time. A multi-stage Dockerfile uses a full toolchain in one stage and ships only the result from another. Every rule here is shown with a real build: the docs' Go example at 369 MB against 3.57 MB, stage numbers and names and the lint rules for them, the three things `COPY --from` reads and the one the docs name that fails, `--target`, the stages BuildKit skips and the legacy builder does not, stages that run at the same time, the cache per stage, stages exported as plain files, and `--call targets`."
minutes: 40
objectives:
  - Write a Dockerfile with several `FROM` stages, read the stage names and step counters in the build output, and predict the image it produces
  - Name stages within the parser's rules, and read the lint warnings for casing, duplicate names and the reserved name `scratch`
  - Copy from a stage, a stage number, an image or a named context with `COPY --from`, and resolve the source path correctly
  - Build one stage with `--target`, predict which stages BuildKit runs, skips or runs at the same time, and compare it with the legacy builder
  - Export a stage's files with `--target` and `-o`, list a Dockerfile's stages with `--call targets`, and build an image `FROM scratch`
sources:
  - title: Multi-stage builds
    url: https://docs.docker.com/build/building/multi-stage/
  - title: Multi-stage builds (concepts)
    url: https://docs.docker.com/get-started/docker-concepts/building-images/multi-stage-builds/
  - title: "Dockerfile reference: FROM"
    url: https://docs.docker.com/reference/dockerfile/#from
  - title: "Dockerfile reference: COPY --from"
    url: https://docs.docker.com/reference/dockerfile/#copy---from
  - title: "docker buildx build: --target and --call"
    url: https://docs.docker.com/reference/cli/docker/buildx/build/#call
  - title: "Build checks: StageNameCasing"
    url: https://docs.docker.com/reference/build-checks/stage-name-casing/
  - title: "Build checks: FromAsCasing"
    url: https://docs.docker.com/reference/build-checks/from-as-casing/
  - title: "Build checks: DuplicateStageName"
    url: https://docs.docker.com/reference/build-checks/duplicate-stage-name/
  - title: "Build checks: ReservedStageName"
    url: https://docs.docker.com/reference/build-checks/reserved-stage-name/
  - title: "Build checks: InvalidDefinitionDescription"
    url: https://docs.docker.com/reference/build-checks/invalid-definition-description/
resources:
  - title: "Export binaries"
    url: https://docs.docker.com/build/building/export/
    kind: docs
    note: "The docs page for building a stage and writing its files to the client with --output, the pattern used in this lesson's export stage."
  - title: "BuildKit's Dockerfile parser (instructions/parse.go)"
    url: https://github.com/moby/buildkit/blob/master/frontend/dockerfile/instructions/parse.go
    kind: tool
    note: "parseBuildStageName holds the stage name rule and its error; getDocComment is where --call targets gets a stage's description."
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

## One Dockerfile, several stages

Building software needs much more than running it: a compiler or bundler, development headers, a package manager's cache, the source code itself. Put all of that in one image and you ship hundreds of megabytes of tools, plus their security vulnerabilities, to every server.

"With multi-stage builds, you use multiple `FROM` statements in your Dockerfile. Each `FROM` instruction can use a different base, and each of them begins a new stage of the build. You can selectively copy artifacts from one stage to another, leaving behind everything you don't want in the final image." (from the docs)

The Dockerfile reference adds the rule that makes this work: "Each `FROM` instruction clears any state created by previous instructions." (from the reference). A new stage starts from its own base image with none of the files, environment, working directory or user of the stage above it, unless it starts `FROM` that stage.

```diagram multi-stage
```

### The docs' example, built

This is the docs' first example, with the Go version this sandbox uses. The first stage compiles a program with the Go toolchain, the second copies only the compiled binary into an empty image:

```dockerfile
# syntax=docker/dockerfile:1
FROM golang:1.25-alpine
WORKDIR /src
COPY <<EOT ./main.go
package main

import "fmt"

func main() {
	fmt.Println("hello, world")
}
EOT
RUN go build -o /bin/hello ./main.go

FROM scratch
COPY --from=0 /bin/hello /bin/hello
CMD ["/bin/hello"]
```

Line by line:

- `FROM golang:1.25-alpine` starts the first stage from the Go image, which has the compiler.
- `WORKDIR /src` makes `/src` the working directory of this stage.
- `COPY <<EOT ./main.go` writes the source file from a here-document, so the example needs no files in the context. The `# syntax` line on top selects the Dockerfile frontend that understands here-documents.
- `RUN go build -o /bin/hello ./main.go` compiles it to `/bin/hello`.
- `FROM scratch` starts the second stage from `scratch`, the empty image with no files at all.
- `COPY --from=0 /bin/hello /bin/hello` copies the binary out of stage number 0, the first `FROM`.
- `CMD ["/bin/hello"]` sets the command. The last stage is the image the build produces.

"You only need the single Dockerfile. No need for a separate build script. Just run `docker build`." (from the docs). The plain progress, filtered to the step lines (the `internal` steps and exporter details are cut):

```console runnable
$ docker build --progress=plain -t hello .
…
#7 [stage-0 1/4] FROM docker.io/library/golang:1.25-alpine@sha256:1ae0735f00da…
#7 DONE 28.4s
#8 [stage-0 2/4] WORKDIR /src
#8 DONE 0.2s
#9 [stage-0 3/4] COPY <<EOT ./main.go
#9 DONE 0.0s
#10 [stage-0 4/4] RUN go build -o /bin/hello ./main.go
#10 DONE 6.4s
#11 [stage-1 1/1] COPY --from=0 /bin/hello /bin/hello
#11 DONE 0.0s
#12 exporting to image
…
#12 naming to docker.io/library/hello:latest done
#12 DONE 0.4s
```

How to read a step line:

- `#7`, `#8` … number the steps of this build in the order BuildKit reports them. They are not the order of the Dockerfile.
- `stage-0` and `stage-1` are the stage names. These stages have no name, so BuildKit calls them `stage-` plus their number, counting from 0. The names are only for display; a Dockerfile cannot refer to `stage-1` (see below).
- `1/4` means step 1 of the 4 steps of that stage. `FROM golang` is a step because it pulls an image. `FROM scratch` is not, since there is nothing to pull, so `stage-1` has one step: the `COPY`. `CMD` only changes the image's configuration and is never a step.
- `DONE 28.4s` on the `FROM` is the pull of the Go image. The compile took 6.4 seconds.

The result runs, and it is small:

```console runnable
$ docker run --rm hello
hello, world
$ docker image ls --format '{{.Repository}}:{{.Tag}} {{.Size}}' hello
hello:latest 3.57MB
$ docker history --format '{{.CreatedBy}}\t{{.Size}}' hello
CMD ["/bin/hello"]	0B
COPY /bin/hello /bin/hello # buildkit	2.3MB
$ docker image inspect -f '{{len .RootFS.Layers}} {{.Config.Cmd}}' hello
1 [/bin/hello]
```

- The image has **one layer**, the `COPY`, with a single 2.3 MB file in it. The history has nothing from the Go image: no compiler, no Alpine, no source file.
- `3.57MB` is more than the 2.3 MB file. With the containerd image store that Docker Engine 29 uses, the size counts the compressed layer the store keeps (1,268,898 bytes here, read from the image manifest), the unpacked file (2,291,871 bytes), and a few kilobytes of manifests and configuration.

To see what was left behind, build the first stage on its own. `--target` needs a stage name, so give the stage one with `AS build` and copy `--from=build` (the next section explains names):

```console runnable
$ diff Dockerfile Dockerfile.named
--- Dockerfile
+++ Dockerfile.named
@@ -1,5 +1,5 @@
 # syntax=docker/dockerfile:1
-FROM golang:1.25-alpine
+FROM golang:1.25-alpine AS build
 WORKDIR /src
 COPY <<EOT ./main.go
 package main
@@ -13,5 +13,5 @@
 RUN go build -o /bin/hello ./main.go
 
 FROM scratch
-COPY --from=0 /bin/hello /bin/hello
+COPY --from=build /bin/hello /bin/hello
 CMD ["/bin/hello"]
$ docker build -q -f Dockerfile.named --target build -t hello:build . >/dev/null; docker run --rm hello:build go version
go version go1.25.14 linux/arm64
$ docker image ls --format '{{.Repository}}:{{.Tag}} {{.Size}}' hello
hello:latest 3.57MB
hello:build 369MB
$ docker run --rm hello:build ls -l /bin/hello
-rwxr-xr-x    1 root     root       2291871 Sep 29 19:55 /bin/hello
```

The build stage is **369 MB**, with the whole Go toolchain. The shipped image is **3.57 MB**, the same 2,291,871-byte binary and nothing else.

```quiz
id: last-stage
question: A Dockerfile has three stages, `deps`, `build` and `runtime`, in that order. Which one does `docker build -t app .` turn into the image?
options:
  - "`deps`"
  - "`build`"
  - text: "`runtime`, the last stage"
    correct: true
  - All three, as three images
explain: The last stage is the default target. `--target NAME` picks another. A build produces one image, whatever the number of stages.
```

## Naming stages

"By default, the stages aren't named, and you refer to them by their integer number, starting with 0 for the first `FROM` instruction. However, you can name your stages, by adding an `AS <NAME>` to the `FROM` instruction." (from the docs). A name "means that even if the instructions in your Dockerfile are re-ordered later, the `COPY` doesn't break" (from the docs). The reference lists where a name can be used: "in subsequent `FROM <name>`, `COPY --from=<name>`, and `RUN --mount=type=bind,from=<name>` instructions" (from the reference). The bind-mount form is taught in the cache and bind mounts lesson of this module.

With names, the progress shows them instead of `stage-N`, for example `[build 4/4] RUN go build …`.

### What a name may contain

BuildKit's parser lowercases the name and then checks it against one pattern (from the source):

```go
var validStageName = regexp.MustCompile("^[a-z][a-z0-9-_.]*$")
```

So a name starts with a letter, and then has only letters, digits, `-`, `_` and `.`. Real builds:

```console runnable
$ head -1 Dockerfile; docker build -q . 2>&1 | tail -1
FROM alpine:3.22 AS my-stage_1.x
sha256:6406e79adcf87e00261b756bca458af3d1b351bc054aebd5f984b00541800795
$ head -1 Dockerfile; docker build -q . 2>&1 | tail -1
FROM alpine:3.22 AS 1st
ERROR: failed to build: failed to solve: dockerfile parse error on line 1: invalid name for build stage: "1st", name can't start with a number or contain symbols
$ head -1 Dockerfile; docker build -q . 2>&1 | tail -1 | cut -c1-150
FROM alpine:3.22 AS a/b
ERROR: failed to build: failed to solve: dockerfile parse error on line 1: invalid name for build stage: "a/b", name can't start with a number or cont
$ head -1 Dockerfile; docker build -q . 2>&1 | tail -1 | cut -c1-150
FROM alpine:3.22 AS
ERROR: failed to build: failed to solve: dockerfile parse error on line 1: FROM requires either one or three arguments
```

`a:b` and `a@b` fail with the same "invalid name" error as `a/b`. `FROM` takes one argument (the image) or three (the image, `AS`, the name), so `AS` without a name is a parse error.

### Names are not case-sensitive, and the linter wants lowercase

Because the parser lowercases every name, `--from=BUILD` finds a stage called `build`:

```dockerfile
FROM alpine:3.22 AS build
RUN echo hi > /x
FROM alpine:3.22
COPY --from=BUILD /x /x
COPY --from=0 /x /y
RUN cat /x /y
```

```console runnable
$ docker build -q . 2>&1 | tail -2
sha256:188e41e2c1126cd08dfd005e9e62889ab00357bdd9a80073f236efdcf330d5a0
```

The build succeeds: `BUILD` and `0` both name the first stage. Build checks warn about mixed casing, though. Here `as` is lowercase next to an uppercase `FROM`, and the name has a capital letter:

```dockerfile
FROM alpine:3.22 as Build
RUN echo hi > /x
FROM scratch AS final
COPY --from=Build /x /x
```

```console runnable
$ docker build --check .
…
Check complete, 2 warnings have been found!

WARNING: StageNameCasing - https://docs.docker.com/go/dockerfile/rule/stage-name-casing/
Stage name 'Build' should be lowercase
Dockerfile:1
--------------------
   1 | >>> FROM alpine:3.22 as Build
   2 |     RUN echo hi > /x
   3 |     FROM scratch AS final
--------------------

WARNING: FromAsCasing - https://docs.docker.com/go/dockerfile/rule/from-as-casing/
'as' and 'FROM' keywords' casing do not match
Dockerfile:1
--------------------
   1 | >>> FROM alpine:3.22 as Build
   2 |     RUN echo hi > /x
   3 |     FROM scratch AS final
--------------------
```

- **StageNameCasing** fires for any name that is not all lowercase.
- **FromAsCasing** fires when `FROM` is all uppercase and `as` is not, or `from` is all lowercase and `AS` is not. The source skips the check when `FROM` itself has mixed casing, since another rule already covers that.

The build checks lesson in the Dockerfile module explains `--check`, how to read these blocks and how to turn rules off.

### Two stages with the same name: the last one wins

```dockerfile
FROM alpine:3.22 AS build
RUN echo first > /x

FROM alpine:3.22 AS build
RUN echo second > /x

FROM alpine:3.22
COPY --from=build /x /x
RUN cat /x
```

```console runnable
$ docker build --progress=plain --no-cache . 2>&1 | grep -E "^#[0-9]+ \[|^#[0-9]+ [0-9.]+ "
#1 [internal] load build definition from Dockerfile
#2 [internal] load metadata for docker.io/library/alpine:3.22
#3 [internal] load .dockerignore
#4 [build 1/2] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#5 [build 2/2] RUN echo second > /x
#6 [stage-2 2/3] COPY --from=build /x /x
#7 [stage-2 3/3] RUN cat /x
#7 0.136 second
```

`--from=build` found the **second** stage called `build`, and the first one never ran (there is no `RUN echo first` step). `--target build` also builds the second one. The build does not fail; only the linter says something:

```console runnable
$ docker build --check .
…
WARNING: DuplicateStageName - https://docs.docker.com/go/dockerfile/rule/duplicate-stage-name/
Duplicate stage name "build", stage names should be unique
Dockerfile:2
…
```

The final stage is `stage-2`: unnamed stages keep their number, counting every `FROM` above them.

### The name scratch is taken

`scratch` is the name of the empty image. A stage may still be called `scratch`, and then `FROM scratch` below it means **that stage**, not the empty image:

```dockerfile
FROM alpine:3.22 AS scratch
RUN echo hi > /x

FROM scratch
COPY --from=scratch /x /x
```

```console runnable
$ docker build --progress=plain --no-cache -t sc . 2>&1 | grep -E "^#[0-9]+ \[|ERROR" | grep -v internal
#4 [scratch 1/2] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#5 [scratch 2/2] RUN echo hi > /x
#6 [stage-1 1/1] COPY --from=scratch /x /x
$ docker image inspect -f '{{len .RootFS.Layers}}' sc
3
```

An image built `FROM` the empty image with one `COPY` would have 1 layer. This one has 3: Alpine's layer, the `RUN` and the `COPY`, because the second stage started from the `scratch` stage. The linter flags the name:

```console runnable
$ docker build --check .
…
WARNING: ReservedStageName - https://docs.docker.com/go/dockerfile/rule/reserved-stage-name/
Stage name should not use the same name as reserved stage "scratch"
…
```

### stage-N is a display name only

```dockerfile
FROM alpine:3.22 AS base
RUN echo base
FROM base
RUN echo "unnamed child"
FROM stage-1 AS next
RUN echo next
```

```console runnable
$ docker build --progress=plain --no-cache .
…
ERROR: failed to build: failed to solve: stage-1: failed to resolve source metadata for docker.io/library/stage-1:latest: docker.io/library/stage-1:latest: not found
```

`stage-1` is not a stage name, so `FROM stage-1` is read as an image on Docker Hub, which does not exist. To refer to an unnamed stage, use its number in `COPY --from=1`. `FROM` does not take numbers either:

```console runnable
$ cat Dockerfile; docker build -q . 2>&1 | tail -1
FROM alpine:3.22
RUN echo zero > /z
FROM 0
RUN cat /z
ERROR: failed to build: failed to solve: 0: failed to resolve source metadata for docker.io/library/0:latest: docker.io/library/0:latest: not found
```

`0` is an image name to `FROM`. A stage that later stages start from needs a name.

## COPY --from

"By default, the `COPY` instruction copies files from the build context. The `COPY --from` flag lets you copy files from an image, a build stage, or a named context instead." (from the reference):

```dockerfile
COPY [--from=<image|stage|context>] <src> ... <dest>
```

BuildKit decides what `--from` means in this order:

1. A name given with **`--build-context NAME=…`** on the command line is that context. It wins even over a stage of the same name.
2. A **number** is a stage index. It must point at a stage above this one.
3. A **name** of a stage defined **above** this one is that stage (the last one, if two have the name).
4. Anything else is an **image reference**, pulled like a `FROM` line.

### Numbers

```console runnable
$ cat Dockerfile
FROM alpine:3.22
COPY --from=5 /x /x
$ docker build -q . 2>&1 | tail -2
ERROR: failed to build: failed to solve: invalid stage index 5
```

Numbers count every `FROM` in the file. Adding or removing a stage above shifts them, which is why the docs recommend names.

### A stage must be defined before it is used

```dockerfile
FROM alpine:3.22 AS first
COPY --from=later /x /x
FROM alpine:3.22 AS later
RUN echo hi > /x
```

```console runnable
$ docker build -q --target first . 2>&1 | tail -2
--------------------
ERROR: failed to build: failed to solve: cannot copy from stage "later", it needs to be defined before current stage "first"
```

For `COPY --from`, BuildKit knows the name and says so. For `FROM`, a name that is not defined yet is simply an image name. So two stages that start from each other are not a loop, just an image that does not exist:

```dockerfile
FROM b AS a
FROM a AS b
```

```console runnable
$ docker build -q --target a . 2>&1 | tail -2
--------------------
ERROR: failed to build: failed to solve: b: failed to resolve source metadata for docker.io/library/b:latest: docker.io/library/b:latest: not found
```

The Dockerfile reference's own example for sharing a base has the same kind of mistake. Its `prod` stage copies `--from=build`, and no stage in the example is called `build`:

```dockerfile
FROM ubuntu AS base
RUN apt-get update && apt-get install -y shared-tooling

FROM base AS dev
RUN apt-get install -y dev-tooling

FROM base AS prod
COPY --from=build /app /app
```

Rebuilt with Alpine and `echo` in place of the packages, it fails the way the rules predict:

```console runnable
$ docker build -q . 2>&1 | tail -1
ERROR: failed to build: failed to solve: build: failed to resolve source metadata for docker.io/library/build:latest: docker.io/library/build:latest: not found
```

A typo in a stage name gives the same "not found" error. When you see `docker.io/library/<your stage name>` in an error, check the spelling and the order of the stages.

### Images, from a registry or the local store

"You can also copy files directly from named contexts (specified with `--build-context <name>=<source>`) or images." (from the reference). The reference's example is `COPY --from=nginx:latest /etc/nginx/nginx.conf /nginx.conf`. Here it is with `nginx:alpine`, next to `hello`, an image that exists only in this machine's image store (built above):

```dockerfile
FROM alpine:3.22
COPY --from=nginx:alpine /etc/nginx/nginx.conf /nginx.conf
COPY --from=hello /bin/hello /hello
RUN head -3 /nginx.conf && ls -l /hello
```

```console runnable
$ docker build --no-cache --progress=plain . 2>&1 | grep -E "^#[0-9]+ \[|^#[0-9]+ [0-9.]+ |ERROR"
#1 [internal] load build definition from Dockerfile
#2 [internal] load metadata for docker.io/library/alpine:3.22
#3 [internal] load metadata for docker.io/library/nginx:alpine
#4 [internal] load metadata for docker.io/library/hello:latest
#3 [internal] load metadata for docker.io/library/nginx:alpine
#5 [internal] load .dockerignore
#6 [stage-0 1/4] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#9 [stage-0 2/4] COPY --from=nginx:alpine /etc/nginx/nginx.conf /nginx.conf
#10 [stage-0 3/4] COPY --from=hello /bin/hello /hello
#11 [stage-0 4/4] RUN head -3 /nginx.conf && ls -l /hello
#11 0.226 
#11 0.226 user  nginx;
#11 0.226 worker_processes  auto;
#11 0.232 -rwxr-xr-x    1 root     root       2291871 Sep 29 19:55 /hello
```

- Each image gets a `load metadata` step, exactly like a `FROM` line. `hello` expands to `docker.io/library/hello:latest`, the same way `docker pull hello` would.
- `hello` exists only in this machine's image store, and the build finds it there. The default builder uses the **docker driver**, which reads the Engine's own image store. A `docker-container` builder has its own store and would look for `hello` on Docker Hub. The Buildx and builders lesson explains the drivers.
- The source path is taken from the root of the image: `/etc/nginx/nginx.conf`.

### Not an image ID

The docs page says `COPY --from` can use "the local image name, a tag available locally or on a Docker registry, or a tag ID" (from the docs). An image ID does not work with BuildKit, with or without the `sha256:` prefix:

```console runnable
$ cat Dockerfile.id
FROM alpine:3.22
COPY --from=sha256:16bfb3a67b6fca311f8e8c6ae7812714be742d056b0054a54a71d3bcddaca902 /bin/hello /hello
$ docker build -q -f Dockerfile.id . 2>&1 | tail -1
ERROR: failed to build: failed to solve: sha256:16bfb3a67b6fca311f8e8c6ae7812714be742d056b0054a54a71d3bcddaca902: failed to resolve source metadata for docker.io/library/sha256:16bfb3a67b6fca311f8e8c6ae7812714be742d056b0054a54a71d3bcddaca902: docker.io/library/sha256:16bfb3a67b6fca311f8e8c6ae7812714be742d056b0054a54a71d3bcddaca902: not found
$ cat Dockerfile.id2
FROM alpine:3.22
COPY --from=16bfb3a67b6fca311f8e8c6ae7812714be742d056b0054a54a71d3bcddaca902 /bin/hello /hello
$ docker build -q -f Dockerfile.id2 . 2>&1 | tail -1
ERROR: failed to build: failed to solve: failed to parse stage name "16bfb3a67b6fca311f8e8c6ae7812714be742d056b0054a54a71d3bcddaca902": invalid repository name (16bfb3a67b6fca311f8e8c6ae7812714be742d056b0054a54a71d3bcddaca902), cannot specify 64-byte hexadecimal strings
```

With `sha256:` the value is read as a repository called `sha256` on Docker Hub. Without it, 64 hex characters are refused as a repository name. Use a name and tag, or pin an exact image with a digest: `COPY --from=alpine:3.22@sha256:5291449c…`.

### A named context replaces a stage

`--build-context NAME=SOURCE` gives the build an extra context called `NAME`. When a stage has the same name, the context wins and the stage is not built at all:

```dockerfile
FROM alpine:3.22 AS build
RUN echo "built in the stage" > /out.txt

FROM alpine:3.22
COPY --from=build /out.txt /out.txt
RUN cat /out.txt
```

```console runnable
$ cat override/out.txt
came from --build-context
$ docker build --no-cache --progress=plain . 2>&1 | grep -E "^#[0-9]+ \[|^#[0-9]+ [0-9.]+ "
…
#4 [build 1/2] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#5 [build 2/2] RUN echo "built in the stage" > /out.txt
#6 [stage-1 2/3] COPY --from=build /out.txt /out.txt
#7 [stage-1 3/3] RUN cat /out.txt
#7 0.117 built in the stage
$ docker build --no-cache --progress=plain --build-context build=./override . 2>&1 | grep -E "^#[0-9]+ \[|^#[0-9]+ [0-9.]+ "
#1 [internal] load build definition from Dockerfile
#2 [internal] load metadata for docker.io/library/alpine:3.22
#3 [context build] load .dockerignore
#4 [internal] load .dockerignore
#5 [stage-1 1/3] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#6 [context build] load from client
#7 [stage-1 2/3] COPY --from=build /out.txt /out.txt
#8 [stage-1 3/3] RUN cat /out.txt
#8 0.228 came from --build-context
```

The second build has no `[build …]` steps. It uploads the `override` folder (`[context build] load from client`) and `COPY --from=build` reads `out.txt` from it. This lets CI inject a prebuilt artifact, or a local checkout, in place of a stage without editing the Dockerfile. The multi-platform and cache module teaches named contexts in full.

### The source path starts at the root

"The source path of `COPY --from` is always resolved from filesystem root of the image or stage that you specify." (from the reference). A `WORKDIR` in the source stage does not change that:

```dockerfile
FROM alpine:3.22 AS build
WORKDIR /src
RUN echo "package main" > main.go

FROM alpine:3.22
WORKDIR /app
COPY --from=build main.go .
```

```console runnable
$ docker build -q . 2>&1 | tail -1
ERROR: failed to build: failed to solve: failed to compute cache key: failed to calculate checksum of ref tfak5mrpxenc39csveli0mrzl::qlhcsehh4hg88r5nmwro8c0zo: "/main.go": not found
```

The error names `/main.go`: the relative source was read from `/`. The destination is different: `.` is relative to the **current** stage's `WORKDIR`, `/app`. Fixed with the full source path, `src/main.go` (or `/src/main.go`):

```console runnable
$ tail -2 Dockerfile
COPY --from=build src/main.go .
RUN ls -l /app
$ docker build --progress=plain --no-cache . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ "
#9 0.185 total 4
#9 0.185 -rw-r--r--    1 root     root            13 Sep 29 20:06 main.go
```

### No variables in --from

A build argument cannot choose the source:

```dockerfile
ARG FLAVOR=slim
FROM alpine:3.22 AS slim
RUN echo "the slim build" > /which
FROM alpine:3.22 AS full
RUN echo "the full build" > /which
FROM alpine:3.22
ARG FLAVOR
COPY --from=${FLAVOR} /which /which
RUN cat /which
```

```console runnable
$ docker build --progress=plain --no-cache . 2>&1 | tail -1
ERROR: failed to build: failed to solve: variable expansion is not supported for --from, define a new stage with FROM using ARG from global scope as a workaround
```

The error names the fix. `FROM` lines do expand global arguments (those declared before the first `FROM`), so a stage with no instructions, started `FROM ${FLAVOR}`, becomes an alias for whichever stage the argument names:

```dockerfile
ARG FLAVOR=slim
FROM alpine:3.22 AS slim
RUN echo "the slim build" > /which

FROM alpine:3.22 AS full
RUN echo "the full build" > /which

FROM ${FLAVOR} AS chosen

FROM alpine:3.22
COPY --from=chosen /which /which
RUN cat /which
```

```console runnable
$ docker build --progress=plain --no-cache . 2>&1 | grep -E "^#[0-9]+ \[|^#[0-9]+ [0-9.]+ " | grep -v internal | sed -E "s/@sha256:[0-9a-f]+//"
#4 [slim 1/2] FROM docker.io/library/alpine:3.22
#5 [slim 2/2] RUN echo "the slim build" > /which
#6 [stage-3 2/3] COPY --from=chosen /which /which
#7 [stage-3 3/3] RUN cat /which
#7 0.152 the slim build
$ docker build --progress=plain --no-cache --build-arg FLAVOR=full . 2>&1 | grep -E "^#[0-9]+ \[|^#[0-9]+ [0-9.]+ " | grep -v internal | sed -E "s/@sha256:[0-9a-f]+//"
#4 [full 1/2] FROM docker.io/library/alpine:3.22
#4 [full 1/2] FROM docker.io/library/alpine:3.22
#5 [full 2/2] RUN echo "the full build" > /which
#6 [stage-3 2/3] COPY --from=chosen /which /which
#7 [stage-3 3/3] RUN cat /which
#7 0.199 the full build
```

Only the chosen stage runs: the first build has no `full` steps, the second no `slim` steps. `chosen` has no instructions, so it shows no steps of its own. The build arguments lesson of this module covers global arguments.

```quiz
id: source-root
question: "Stage `build` has `WORKDIR /src` and creates `/src/app.js`. The final stage has `WORKDIR /app`. Which instruction puts the file at `/app/app.js`?"
options:
  - "`COPY --from=build app.js .`"
  - text: "`COPY --from=build /src/app.js .`"
    correct: true
  - "`COPY --from=build app.js /src/`"
  - "`COPY --from=build ./app.js ./app.js`"
explain: "The source of `COPY --from` is read from the root of the source stage, whatever its `WORKDIR`, so it must be `/src/app.js` (or `src/app.js`). The destination `.` is relative to the current stage's `WORKDIR`, `/app`."
```

## A stage built FROM another stage

"You can pick up where a previous stage left off by referring to it when using the `FROM` directive." (from the docs). A child stage starts with everything its parent stage has: files, and also the configuration.

```dockerfile
FROM alpine:3.22 AS base
ARG VERSION=1.0
ENV APP_HOME=/app
WORKDIR /app
USER nobody
RUN echo "base sees VERSION=$VERSION"

FROM base AS child
RUN echo "child sees VERSION=[$VERSION] APP_HOME=$APP_HOME pwd=$(pwd) user=$(id -un)"

FROM alpine:3.22 AS other
RUN echo "other sees APP_HOME=[$APP_HOME] pwd=$(pwd) user=$(id -un)"
```

```console runnable
$ docker build --no-cache --progress=plain --target child . 2>&1 | grep -E "sees"
#6 [base 3/3] RUN echo "base sees VERSION=1.0"
#6 0.108 base sees VERSION=1.0
#7 [child 1/1] RUN echo "child sees VERSION=[1.0] APP_HOME=/app pwd=$(pwd) user=$(id -un)"
#7 0.123 child sees VERSION=[1.0] APP_HOME=/app pwd=/app user=nobody
$ docker build --no-cache --progress=plain --target other . 2>&1 | grep -E "sees"
#5 [other 2/2] RUN echo "other sees APP_HOME=[$APP_HOME] pwd=$(pwd) user=$(id -un)"
#5 0.093 other sees APP_HOME=[] pwd=/ user=root
```

- `child` inherits the `ENV`, the `WORKDIR`, the `USER` and even the build argument `VERSION` from `base`.
- `other` starts from the plain Alpine image: no `APP_HOME`, the working directory `/`, the user `root`. Its step title still shows `$APP_HOME` unexpanded, the sign that nothing by that name is in scope.
- `COPY --from` brings files only. To share configuration, start the stage `FROM` the other one. The build arguments lesson shows the rule for arguments in detail.

### The docs' C++ example

The docs show this pattern with a shared toolchain stage:

```dockerfile
# syntax=docker/dockerfile:1

FROM alpine:latest AS builder
RUN apk --no-cache add build-base

FROM builder AS build1
COPY source1.cpp source.cpp
RUN g++ -o /binary source.cpp

FROM builder AS build2
COPY source2.cpp source.cpp
RUN g++ -o /binary source.cpp
```

With two small programs that print `one` and `two`:

```console runnable
$ cat source1.cpp
#include <iostream>
int main() { std::cout << "one\n"; }
$ docker build --progress=plain -t cpp . 2>&1 | grep -E "^#[0-9]+ (\[|DONE)" | grep -v internal | sed -E "s/@sha256:[0-9a-f]+//"
…
#6 [builder 1/2] FROM docker.io/library/alpine:latest
#6 DONE 0.0s
#7 DONE 0.0s
#8 [builder 2/2] RUN apk --no-cache add build-base
#8 DONE 77.3s
#9 [build2 1/2] COPY source2.cpp source.cpp
#9 DONE 0.1s
#10 [build2 2/2] RUN g++ -o /binary source.cpp
#10 DONE 0.6s
#11 DONE 12.1s
$ docker run --rm cpp /binary
two
```

- The default target is the last stage, `build2`. `build1` is not in the output at all: nothing `build2` needs comes from it.
- Installing the compiler took 77.3 seconds. The `#11 DONE 12.1s` line is the export of the image, with the whole compiler in it.

Building the other program now reuses the `builder` stage from the cache:

```console runnable
$ docker build --progress=plain --target build1 -t cpp:1 . 2>&1 | grep -E "^#[0-9]+ (\[|DONE|CACHED)" | grep -v internal | sed -E "s/@sha256:[0-9a-f]+//"
…
#6 [builder 1/2] FROM docker.io/library/alpine:latest
#6 DONE 0.0s
#7 [builder 2/2] RUN apk --no-cache add build-base
#7 CACHED
#8 DONE 0.0s
#9 [build1 1/2] COPY source1.cpp source.cpp
#9 DONE 0.0s
#10 [build1 2/2] RUN g++ -o /binary source.cpp
#10 DONE 0.4s
#11 DONE 0.5s
$ docker run --rm cpp:1 /binary
one
$ docker image ls --format '{{.Repository}}:{{.Tag}} {{.Size}}' cpp
cpp:1 358MB
cpp:latest 358MB
```

Both images are 358 MB, because each is a child of `builder` and carries the compiler. The example shows reuse of a stage, not a small image. A real Dockerfile would end with a small stage that copies `/binary` from `build1` or `build2`.

## --target, and the stages that run

`--target NAME` stops the build at that stage and makes it the result. "A few scenarios where this might be useful are: Debugging a specific build stage; Using a `debug` stage with all debugging symbols or tools enabled, and a lean `production` stage; Using a `testing` stage in which your app gets populated with test data, but building for production using a different stage which uses real data" (from the docs).

A target must be a stage name. Numbers and unknown names fail the same way:

```console runnable
$ docker build -q --target nosuch . 2>&1 | tail -2
ERROR: failed to build: failed to solve: target stage "nosuch" could not be found
$ docker build -q --target 0 . 2>&1 | tail -1
ERROR: failed to build: failed to solve: target stage "0" could not be found
```

### BuildKit runs only what the target needs

"BuildKit only builds the stages that the target stage depends on." (from the docs). A stage is needed if the target starts `FROM` it, copies `--from` it, or bind-mounts it, directly or through another stage. Everything else is skipped, even a stage that would fail:

```dockerfile
FROM alpine:3.22 AS broken
RUN echo "this stage fails" && exit 1

FROM alpine:3.22 AS good
RUN echo ok > /ok

FROM scratch
COPY --from=good /ok /ok
```

```console runnable
$ docker build --progress=plain -t broken-ok . 2>&1 | grep -E "^#[0-9]+ \[|ERROR|naming"
#1 [internal] load build definition from Dockerfile
#2 [internal] load metadata for docker.io/library/alpine:3.22
#3 [internal] load .dockerignore
#4 [good 1/2] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#4 [good 1/2] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#5 [good 2/2] RUN echo ok > /ok
#6 [stage-2 1/1] COPY --from=good /ok /ok
#7 naming to docker.io/library/broken-ok:latest
#7 naming to docker.io/library/broken-ok:latest done
$ docker build -q --target broken . 2>&1 | tail -2
--------------------
ERROR: failed to build: failed to solve: process "/bin/sh -c echo \"this stage fails\" && exit 1" did not complete successfully: exit code: 1
```

The default build succeeds without a single `broken` step. Only `--target broken` runs it and fails. This is efficient, and a trap: a `test` stage that nothing depends on never runs on a plain `docker build`.

```diagram stage-graph
```

### The legacy builder runs every stage up to the target

"The legacy Docker Engine builder processes all stages of a Dockerfile leading up to the selected `--target`. It will build a stage even if the selected target doesn't depend on that stage." (from the docs). The docs' example:

```dockerfile
# syntax=docker/dockerfile:1
FROM ubuntu AS base
RUN echo "base"

FROM base AS stage1
RUN echo "stage1"

FROM base AS stage2
RUN echo "stage2"
```

With BuildKit, `--target stage2` runs `base` and `stage2`:

```console runnable
$ docker build --no-cache --progress=plain --target stage2 . 2>&1 | grep -E "^#[0-9]+ \[|^#[0-9]+ [0-9.]+ (base|stage)"
#1 [internal] load build definition from Dockerfile
#4 [internal] load metadata for docker.io/library/ubuntu:latest
#5 [internal] load .dockerignore
#6 [base 1/2] FROM docker.io/library/ubuntu:latest@sha256:da6fc2be547864451aa253836dd926da33623312df4a9a243e35dc877c378a78
#7 [base 2/2] RUN echo "base"
#7 0.119 base
#8 [stage2 1/1] RUN echo "stage2"
#8 0.123 stage2
```

`DOCKER_BUILDKIT=0` switches the `docker build` command to the legacy builder, which is deprecated and prints a notice first:

```console runnable
$ DOCKER_BUILDKIT=0 docker build --no-cache --target stage2 . 2>&1
DEPRECATED: The legacy builder is deprecated and will be removed in a future release.
            BuildKit is currently disabled; enable it by removing the DOCKER_BUILDKIT=0
            environment-variable.

Sending build context to Docker daemon  2.048kB
Step 1/6 : FROM ubuntu AS base
 ---> da6fc2be5478
Step 2/6 : RUN echo "base"
 ---> Running in 655b81395b21
base
 ---> Removed intermediate container 655b81395b21
 ---> 3ae0e3cf0f84
Step 3/6 : FROM base AS stage1
 ---> 3ae0e3cf0f84
Step 4/6 : RUN echo "stage1"
 ---> Running in d55d1707a6db
stage1
 ---> Removed intermediate container d55d1707a6db
 ---> ca90d84e0f4e
Step 5/6 : FROM base AS stage2
 ---> 3ae0e3cf0f84
Step 6/6 : RUN echo "stage2"
 ---> Running in 631cab586fdd
stage2
 ---> Removed intermediate container 631cab586fdd
 ---> f85a88faba70
Successfully built f85a88faba70
```

How to read it:

- `Sending build context to Docker daemon 2.048kB`: the legacy builder uploads the whole context before it starts, where BuildKit asks only for the files it needs.
- `Step 1/6` counts **every instruction** in the file, stages included, and runs them top to bottom. Steps 3 and 4 are `stage1`, which `stage2` does not need. It ran anyway and printed `stage1`.
- Each `RUN` runs in a container (`Running in 655b81395b21`), which is then removed, and commits an image (`---> 3ae0e3cf0f84`). `FROM base` reuses the ID of `base`'s last image.
- The build was not tagged, so the result is only an ID. Untagged images are left behind as dangling images:

```console runnable
$ docker image ls --filter dangling=true --format "{{.ID}} {{.Size}}" | head
f85a88faba70 176MB
ca90d84e0f4e 176MB
204d59e5a8a8 176MB
…
$ docker image prune -f >/dev/null
```

`f85a88faba70` is the legacy build's result and `ca90d84e0f4e` is `stage1`'s image, which nothing needed. `204d59e5a8a8` is the untagged result of the BuildKit build before it. `base`'s image `3ae0e3cf0f84` is not listed: the filter hides images that other images are built on. `docker image prune -f` removes them all.

### Independent stages run at the same time

BuildKit solves the graph, so two stages that do not depend on each other run in parallel. Each stage below sleeps for 3 seconds:

```dockerfile
FROM alpine:3.22 AS a
RUN sleep 3 && echo a > /a

FROM alpine:3.22 AS b
RUN sleep 3 && echo b > /b

FROM scratch
COPY --from=a /a /a
COPY --from=b /b /b
```

```console runnable
$ s=$EPOCHREALTIME; docker build --no-cache --progress=plain -t par . 2>&1 | grep -E "^#[0-9]+ (\[|DONE)"; e=$EPOCHREALTIME; echo "took $(echo "$e - $s" | bc) s"
#1 [internal] load build definition from Dockerfile
#1 DONE 0.1s
#2 [internal] load metadata for docker.io/library/alpine:3.22
#2 DONE 0.5s
#3 [internal] load .dockerignore
#3 DONE 0.0s
#4 [b 1/2] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#5 [b 2/2] RUN sleep 3 && echo b > /b
#5 DONE 3.2s
#6 [a 2/2] RUN sleep 3 && echo a > /a
#6 DONE 3.2s
#7 [stage-2 1/2] COPY --from=a /a /a
#7 DONE 0.0s
#8 [stage-2 2/2] COPY --from=b /b /b
#8 DONE 0.0s
#9 DONE 0.1s
took 4.129577 s
$ s=$EPOCHREALTIME; DOCKER_BUILDKIT=0 docker build -q --no-cache . 2>&1 | tail -1; e=$EPOCHREALTIME; echo "took $(echo "$e - $s" | bc) s"
sha256:dffc39a84b8b7a4b357d08a30610f4dac6e54bd98b9d2fa950b7ad5a70ad1e87
took 8.814550 s
```

- Both `RUN` steps took 3.2 seconds, and the whole build 4.1: they ran at the same time. The legacy builder ran them one after the other and took 8.8.
- There is only one `FROM` step, `#4`, shown under the name `b`. Stages `a` and `b` start from the same image, so BuildKit sees one identical step and runs it once. It is shown with one of the stage names, which is why `[a 1/2]` never appears.
- `$EPOCHREALTIME` is a Bash variable with the current time in seconds and microseconds; `bc` subtracts the two.

```quiz
id: skipped-stage
question: "A Dockerfile has `base`, then `test` (`FROM base`, runs the tests), then `prod` (`FROM base`, copies nothing from `test`). Which stages run on `docker build .`, with BuildKit?"
options:
  - "All three, in order"
  - text: "`base` and `prod`; `test` is skipped"
    correct: true
  - "Only `prod`"
  - "`base`, `test` and `prod`, with `test` and `prod` at the same time"
explain: BuildKit builds the target's dependencies and nothing else. `prod` needs `base`, not `test`. Build `--target test` in CI, or make `prod` copy a file from `test` so the tests become a dependency.
```

```quiz
id: legacy-target
question: "With the legacy builder (`DOCKER_BUILDKIT=0`), what does `--target stage2` run for the docs' `base`, `stage1`, `stage2` Dockerfile?"
options:
  - "`base` and `stage2`"
  - "Only `stage2`"
  - text: "`base`, `stage1` and `stage2`, one after another"
    correct: true
  - It fails, the legacy builder has no `--target`
explain: "The legacy builder runs every instruction up to the target, `Step 1/6` to `Step 6/6`, even `stage1`, which `stage2` does not need. BuildKit skips it."
```

## The cache, stage by stage

Each stage has its own steps in the build cache, and a change only reruns the steps after it, in the stages that depend on it:

```dockerfile
FROM alpine:3.22 AS deps
COPY deps.txt /
RUN sleep 2 && echo "installed $(cat /deps.txt)" > /deps.log

FROM deps AS build
COPY app.txt /
RUN cat /deps.log /app.txt > /app.out

FROM alpine:3.22 AS docs
COPY docs.txt /
RUN cp /docs.txt /docs.out

FROM alpine:3.22
COPY --from=build /app.out /app.out
COPY --from=docs /docs.out /docs.out
CMD ["cat", "/app.out", "/docs.out"]
```

A first build, then a change to `app.txt` only:

```console runnable
$ docker build -q -t cachedemo . >/dev/null 2>&1; docker run --rm cachedemo
installed libfoo 1.0
app v1
docs v1
$ echo "app v2" > app.txt
$ docker build --progress=plain -t cachedemo . 2>&1 | grep -E "^#[0-9]+ (\[|CACHED$)" | grep -v internal | sed -E "s/@sha256:[0-9a-f]+//"
#5 [docs 1/3] FROM docker.io/library/alpine:3.22
#6 [deps 2/3] COPY deps.txt /
#6 CACHED
#7 [deps 3/3] RUN sleep 2 && echo "installed $(cat /deps.txt)" > /deps.log
#7 CACHED
#8 [build 1/2] COPY app.txt /
#9 [build 2/2] RUN cat /deps.log /app.txt > /app.out
#10 [docs 2/3] COPY docs.txt /
#10 CACHED
#11 [docs 3/3] RUN cp /docs.txt /docs.out
#11 CACHED
#5 [docs 1/3] FROM docker.io/library/alpine:3.22
#5 CACHED
#12 [stage-3 2/3] COPY --from=build /app.out /app.out
#13 [stage-3 3/3] COPY --from=docs /docs.out /docs.out
```

- A step with a `CACHED` line under it was reused. A step without one ran.
- `deps` is `CACHED`: the slow `sleep 2` step did not run.
- `build` ran from `COPY app.txt` on, and so did the final stage's two copies.
- `docs` does not depend on `app.txt` at all, and is `CACHED`.
- `[docs 1/3] FROM` stands for all three `FROM alpine:3.22` lines (`deps`, `docs` and the final stage), which are one identical step.

Now change `deps.txt`, and keep the `DONE` lines this time to see the timings:

```console runnable
$ echo "libfoo 1.1" > deps.txt
$ docker build --progress=plain -t cachedemo . 2>&1 | grep -E "^#[0-9]+ (\[|CACHED$|DONE [0-9.]+s$)" | grep -v internal | sed -E "s/@sha256:[0-9a-f]+//"
#1 DONE 0.0s
#2 DONE 0.0s
#3 DONE 0.0s
#4 DONE 0.0s
#5 [docs 1/3] FROM docker.io/library/alpine:3.22
#5 CACHED
#4 DONE 0.0s
#6 [deps 2/3] COPY deps.txt /
#6 DONE 0.1s
#7 [deps 3/3] RUN sleep 2 && echo "installed $(cat /deps.txt)" > /deps.log
#7 DONE 2.3s
#8 [build 1/2] COPY app.txt /
#8 DONE 0.1s
#9 [build 2/2] RUN cat /deps.log /app.txt > /app.out
#9 DONE 0.2s
#10 [docs 2/3] COPY docs.txt /
#10 CACHED
#11 [docs 3/3] RUN cp /docs.txt /docs.out
#11 CACHED
#12 [stage-3 2/3] COPY --from=build /app.out /app.out
#12 DONE 0.1s
#13 [stage-3 3/3] COPY --from=docs /docs.out /docs.out
#13 DONE 0.1s
#14 DONE 0.6s
$ docker run --rm cachedemo
installed libfoo 1.1
app v2
docs v1
```

- `#1` to `#4` are the `internal` steps (their titles were filtered out, their `DONE` lines were not); `#14` is the export.
- `deps` ran again, and `RUN sleep 2` took 2.3 seconds.
- `build` ran again too, although `app.txt` did not change, because `build` starts `FROM deps`: a stage is rebuilt when its parent is.
- `docs` stayed `CACHED`.

Splitting slow, rarely changing work (dependencies) into its own stage, above the code that changes often, is the multi-stage version of the layer-ordering rule from the Dockerfile module's cache lesson.

## Export a stage as files

The result of a stage does not have to be an image. A stage `FROM scratch` that holds only the build output, exported with `-o` (`--output`), writes those files to a folder on the client:

```dockerfile
# syntax=docker/dockerfile:1
FROM golang:1.25-alpine AS build
WORKDIR /src
COPY <<EOT ./main.go
package main

import "fmt"

func main() {
	fmt.Println("hello, world")
}
EOT
RUN go build -o /bin/hello ./main.go

FROM scratch AS export
COPY --from=build /bin/hello /

FROM scratch
COPY --from=build /bin/hello /bin/hello
CMD ["/bin/hello"]
```

```console runnable
$ docker build --target export -o out . 2>&1 | tail -4

#12 exporting to client directory
#12 copying files 2.29MB 0.0s done
#12 DONE 0.0s
$ ls -l out; ./out/hello
total 2240
-rwxr-xr-x    1 root     root       2291871 Sep 29 20:00 hello
hello, world
$ docker build --target export -o type=tar,dest=hello.tar . >/dev/null 2>&1; tar -tvf hello.tar
-rwxr-xr-x 0/0   2291871 2026-09-29 20:00:55 hello
```

- `-o out` is short for `--output type=local,dest=out`: every file of the target stage is written under `out/`. The stage is `FROM scratch` so that `out` gets the binary alone, not a whole Alpine or Go file system.
- `./out/hello` runs here because the sandbox is Linux on the same CPU as the builder, and the binary is static. On macOS or Windows a Linux binary does not run; the Go build would need `GOOS` and `GOARCH` set for that system, as the cross-compilation lesson of the multi-platform and cache module shows. With that, a Dockerfile becomes a portable build script for tools that are not meant to run in containers.
- `type=tar` writes the same files as one tar archive.
- No image is created: the exporter is `local`, not `image`. A plain `docker build .` still builds the last stage as an image.

The exporters lesson of this module covers `--output` and every exporter.

## List the stages: --call targets

`--call targets` asks the Dockerfile frontend for its stages instead of building. "It also indicates the default target, which is the target that will be built when you don't specify a target." (from the reference). Descriptions come from comments: "A comment on the line before a `FROM` instruction becomes the description of a build target … The comment must lead with the name of the stage" (from the reference).

```dockerfile
# syntax=docker/dockerfile:1

# base has the shared tools
FROM alpine:3.22 AS base

# test runs the test suite
FROM base AS test
RUN echo testing

FROM base AS debug

# release is the image we ship
FROM base AS release
CMD ["echo", "release"]
```

```console runnable
$ docker build --call targets .
…
TARGET            DESCRIPTION
base              has the shared tools
test              runs the test suite
debug             
release (default) is the image we ship
$ docker build --call targets,format=json . 2>/dev/null | jq -c ".targets[]"
{"name":"base","description":"has the shared tools","base":"alpine:3.22","location":{"ranges":[{"start":{"line":4},"end":{"line":4}}]}}
{"name":"test","description":"runs the test suite","base":"base","location":{"ranges":[{"start":{"line":7},"end":{"line":7}}]}}
{"name":"debug","base":"base","location":{"ranges":[{"start":{"line":10},"end":{"line":10}}]}}
{"name":"release","default":true,"description":"is the image we ship","base":"base","location":{"ranges":[{"start":{"line":13},"end":{"line":13}}]}}
```

- The stage name is cut from the front of the comment: `# base has the shared tools` becomes `has the shared tools`. `debug` has no comment and no description.
- `(default)` and `"default":true` mark the last stage.
- The JSON adds each stage's `base` (an image or another stage) and its line in the Dockerfile. The format goes after a comma, `targets,format=json`, and the progress lines go to stderr, so `2>/dev/null` leaves clean JSON.

The name must be the first word, exactly as the parser stores it: lowercase. BuildKit's `getDocComment` looks for a comment line that starts with the name and a space (from the source):

```go
for _, line := range comments {
	if after, ok := strings.CutPrefix(line, name+" "); ok {
		return after
	}
}
```

So these comments give no description:

```dockerfile
# runs the test suite
FROM alpine:3.22 AS test

# Release is the image we ship
FROM alpine:3.22 AS release
```

```console runnable
$ docker build --call targets . 2>/dev/null
TARGET        DESCRIPTION
test          
release       
gap (default) 
```

The experimental rule **InvalidDefinitionDescription** reports these comments. Enable it with a `check` directive under the `syntax` line:

```console runnable
$ head -3 Dockerfile
# syntax=docker/dockerfile:1
# check=experimental=InvalidDefinitionDescription

$ docker build --check . 2>&1 | sed -n "/Check complete/,\$p"
Check complete, 3 warnings have been found!

WARNING: InvalidDefinitionDescription - https://docs.docker.com/go/dockerfile/rule/invalid-definition-description/
Comment for FROM should follow the format: `# test <description>`
Dockerfile:5
--------------------
   3 |     
   4 |     # runs the test suite
   5 | >>> FROM alpine:3.22 AS test
   6 |     
   7 |     # Release is the image we ship
--------------------
…
```

`--call outline` shows one target's description and its build arguments:

```console runnable
$ docker build --call outline --target test . 2>/dev/null
TARGET:      test
DESCRIPTION: runs the test suite

```

## FROM scratch

`scratch` is not a real image: `FROM scratch` means "start with no files". With a single static binary on top you get an image of a few megabytes:

```dockerfile
FROM scratch
COPY --from=busybox:musl /bin/busybox /busybox
ENTRYPOINT ["/busybox", "echo", "from scratch"]
```

```console runnable
$ docker build -q -t tiny:1.0 . 2>&1 | tail -1
sha256:ef1d63c11652d6ce9cd4ab88805b0f5b87fa9ba02b1407d423e4a5c76f02890d
$ docker run --rm tiny:1.0; docker run --rm tiny:1.0 hi there
from scratch
from scratch hi there
$ docker image inspect -f '{{.Size}} bytes, {{len .RootFS.Layers}} layer' tiny:1.0
2198128 bytes, 1 layer
$ docker image ls --format '{{.Repository}}:{{.Tag}} {{.Size}}' tiny
tiny:1.0 2.2MB
$ docker run --rm --entrypoint /busybox tiny:1.0 ls /
busybox
dev
etc
proc
sys
$ docker run --rm --entrypoint sh tiny:1.0 2>&1 | head -1
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "sh": executable file not found in $PATH
```

- `busybox:musl` is BusyBox linked statically against musl, so the one file runs with no libraries next to it.
- Arguments after the image name are added to the `ENTRYPOINT`: `hi there` became `from scratch hi there`.
- The image holds only `/busybox`. `dev`, `etc`, `proc` and `sys` are created by the runtime in every container. There is no `sh`, so a shell entrypoint fails.
- A scratch image has no shell, no `ls`, no CA certificates and no users. Only statically linked programs run in it, and debugging needs other tools ([[debugging]]).

A stage `FROM scratch` with no files at all is valid too, and builds an image with **no layers**:

```console runnable
$ cat Dockerfile
FROM scratch
CMD ["/bin/hello"]
$ docker build -q -t empty . 2>&1 | tail -1
sha256:4f9b632d60eea4deb8a0b25ed26252bd27ef08bb620bb7a32d8d22409aecfbbd
$ docker image inspect -f '{{len .RootFS.Layers}} {{.Size}}' empty
0 631
$ docker run --rm empty
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "/bin/hello": stat /bin/hello: no such file or directory

Run 'docker run --help' for more information
```

The 631 bytes are the manifest and configuration. The container is created, but the program it names does not exist.

## A web page built by node, served by nginx

The same pattern works for any toolchain. Here node writes a page, and nginx serves it without node:

```dockerfile
# stage 1: build with node
FROM node:22-alpine AS build
RUN mkdir /out && node -e "require('fs').writeFileSync('/out/index.html', '<h1>built by node ' + process.version + '</h1>\n')"

# stage 2: serve with nginx, no node inside
FROM nginx:alpine
COPY --from=build /out/index.html /usr/share/nginx/html/
```

```console runnable
$ docker build -t site:1.0 . 2>&1 | tail -1
#9 DONE 0.1s
$ docker run --rm site:1.0 sh -c 'cat /usr/share/nginx/html/index.html; command -v node || echo no-node'
<h1>built by node v22.23.3</h1>
no-node
$ docker build --target build -t site:build . 2>&1 | tail -1
#6 DONE 0.1s
$ docker image ls --format '{{.Repository}}:{{.Tag}} {{.Size}}' site
site:build 234MB
site:1.0 93MB
$ docker history --format '{{.CreatedBy}}\t{{.Size}}' site:1.0 | head -3 | cut -c1-90
COPY /out/index.html /usr/share/nginx/html/ …	24.6kB
RUN /bin/sh -c set -x     && apkArch="$(cat …	51.4MB
ENV ACME_VERSION=0.4.1	0B
```

The final image is nginx plus one file: the top of its history is the `COPY` and then nginx's own steps. Everything node needed stayed in the `build` stage, which you can still build on its own, as `site:build`, when you want to look inside it.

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

```command
id: export-cmd
question: Build the stage named `export` of the Dockerfile in the current folder and write its files into the folder `out`, without creating an image.
accept:
  - docker build --target export -o out .
  - docker build -o out --target export .
  - docker build --target export --output out .
  - docker build --target export --output type=local,dest=out .
  - docker buildx build --target export -o out .
pattern: '^docker (buildx )?build (--target[ =]export (-o|--output)[ =](type=local,dest=)?out|(-o|--output)[ =](type=local,dest=)?out --target[ =]export) \.$'
```

```quiz
id: dup-scratch
question: "A Dockerfile starts with `FROM alpine:3.22 AS scratch`, and a later stage says `FROM scratch`. What does the later stage start from?"
options:
  - The empty image, since `scratch` is reserved
  - text: The `scratch` stage, which is Alpine plus its steps
    correct: true
  - The build fails with a parse error
  - Alpine, without the stage's steps
explain: "A stage name shadows the image name. The build succeeds, the result has Alpine's layer in it, and only the `ReservedStageName` check warns."
```

```quiz
id: from-variable
question: "How do you pick the stage to copy from with a build argument?"
options:
  - "`COPY --from=${FLAVOR} /out /out`"
  - "`COPY --from=$FLAVOR /out /out` with `ARG FLAVOR` in the stage"
  - text: "A global `ARG FLAVOR`, a stage `FROM ${FLAVOR} AS chosen`, and `COPY --from=chosen`"
    correct: true
  - "`docker build --target $FLAVOR`"
explain: "`--from` does not expand variables (\"variable expansion is not supported for --from\"). `FROM` does expand global arguments, so an empty stage started from `${FLAVOR}` becomes an alias for the chosen stage, and only that stage runs."
```

```mistakes
- **Copying the whole build stage into the final one.** Copy only the artifacts: the binary, the bundle, the static files.
- **Expecting a test stage to run on every build.** BuildKit skips stages the target does not need. Build `--target test`, or make the final stage copy from it.
- **Using stage numbers** in `COPY --from=0`. Adding a stage above shifts every number. Name the stages.
- **Referring to a stage before it is defined, or misspelling its name.** `COPY --from` reports the first; `FROM` and a typo in `COPY --from` both turn the name into a Docker Hub image that is "not found".
- **Two stages with one name.** The last one wins silently; `--check` reports `DuplicateStageName`.
- **Naming a stage `scratch`.** Every later `FROM scratch` starts from that stage instead of the empty image.
- **A relative source path in `COPY --from`.** It is read from the source stage's root, not its `WORKDIR`.
- **A variable in `--from`.** It is not expanded; use a stage `FROM ${ARG}` as an alias.
- **An image ID in `COPY --from`.** BuildKit reads it as a repository name; use a tag or a digest.
- **Expecting `COPY --from` to bring `ENV`, `WORKDIR` or `USER`.** It copies files. Start the stage `FROM` the other one to inherit configuration.
- **Running dynamically linked programs `FROM scratch`.** They need libraries that are not there. Use a static build, or a small base such as Alpine or distroless.
- **A stage description that does not start with the stage name,** in lowercase. `--call targets` shows it empty.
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

```task
id: export-report
title: Export a stage's files instead of an image
goal: |
  In `/root/lab/m05/report`, write a Dockerfile with two stages:

  1. `build`, from `alpine:3.22`, that writes `/out/report.txt` containing `alpine ` followed by the content of `/etc/alpine-release` (for example `alpine 3.22.2`)
  2. `export`, from `scratch`, that contains only `report.txt`, at its root

  Then build the `export` stage so that its files land in `/root/lab/m05/report/out`, with no image created.
hints:
  - "`RUN mkdir /out && echo \"alpine $(cat /etc/alpine-release)\" > /out/report.txt`"
  - "`FROM scratch AS export` and `COPY --from=build /out/report.txt /`"
  - "`docker build --target export -o out .`"
checks:
  - name: out/report.txt names the Alpine release
    run: cat /root/lab/m05/report/out/report.txt
    match: '^alpine 3\.22\.\d+$'
  - name: out holds only report.txt
    run: ls -A /root/lab/m05/report/out
    expect: report.txt
  - name: The Dockerfile has the stages build and export
    run: docker build --call targets,format=json /root/lab/m05/report 2>/dev/null | jq -r '.targets[].name' | grep -cxE 'build|export'
    expect: "2"
solution: |
  mkdir -p /root/lab/m05/report && cd /root/lab/m05/report
  cat > Dockerfile <<'EOF'
  FROM alpine:3.22 AS build
  RUN mkdir /out && echo "alpine $(cat /etc/alpine-release)" > /out/report.txt

  FROM scratch AS export
  COPY --from=build /out/report.txt /
  EOF
  docker build --target export -o out .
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
