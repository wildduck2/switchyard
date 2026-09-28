---
id: inspecting-and-debugging-builds
title: Inspecting and debugging builds
summary: "A build that fails in CI leaves a red line and a scrolled-away log. BuildKit can tell you much more: what a Dockerfile offers before you build it, every step's output while it runs, a shell inside the step that failed, and a record of each build afterwards, with its logs, error and materials. Learn the tool for each moment."
minutes: 18
objectives:
  - Describe a Dockerfile without building it, with `--call=targets`, `outline` and `check`
  - Read plain progress output, and rerun steps that the cache hides
  - Find, inspect and read the logs of past builds with `docker buildx history`
  - Record a build's result with `--metadata-file`, and open a shell in a failed step with `buildx debug`
sources:
  - title: "docker buildx build: --call"
    url: https://docs.docker.com/reference/cli/docker/buildx/build/#call
  - title: "docker buildx build: --progress"
    url: https://docs.docker.com/reference/cli/docker/buildx/build/#progress
  - title: "docker buildx build: --metadata-file"
    url: https://docs.docker.com/reference/cli/docker/buildx/build/#metadata-file
  - title: docker buildx history
    url: https://docs.docker.com/reference/cli/docker/buildx/history/
  - title: docker buildx debug
    url: https://docs.docker.com/reference/cli/docker/buildx/debug/
resources:
  - title: Builds view in Docker Desktop
    url: https://docs.docker.com/desktop/use-desktop/builds/
    kind: docs
    note: "The same build records as buildx history, with timings, cache use and dependencies drawn out."
  - title: OpenTelemetry support
    url: https://docs.docker.com/build/debug/opentelemetry/
    kind: docs
    note: "Sending buildx and BuildKit traces to Jaeger, the traces buildx history trace shows."
---

## A tool for each moment

Each moment of a build has its own tool, and this lesson takes them in order, except the debugger, which comes last because it is still experimental.

```diagram build-inspection
Before, during, at a failure, and after: each moment of a build has its own tool.
```

## Before the build: --call

`--call` asks the Dockerfile frontend a question instead of building. Take a Dockerfile with a few stages:

```dockerfile
ARG ALPINE=3.22
FROM alpine:${ALPINE} AS base
# APP_VERSION is the version stamped into the image
ARG APP_VERSION=1.0

# build compiles the app
FROM base AS build
RUN --mount=type=secret,id=npmrc,required=false echo building $APP_VERSION > /out.txt

# release is the final image
FROM base AS release
COPY --from=build /out.txt /out.txt
```

`--call=targets` lists the stages you can pass to `--target`, and `--call=outline` the build arguments and secrets one of them uses:

```console
$ docker build --call=targets . 2>/dev/null
TARGET            DESCRIPTION
base              
build             compiles the app
release (default) is the final image
$ docker build --call=outline . 2>/dev/null
TARGET:      release
DESCRIPTION: is the final image

BUILD ARG     VALUE   DESCRIPTION
ALPINE        3.22    
APP_VERSION   1.0     is the version stamped into the image

SECRET   REQUIRED
npmrc    
```

The descriptions come from comments: a comment right above a `FROM` or an `ARG` that starts with the stage's or the argument's name describes it. The progress lines go to standard error, hence `2>/dev/null`. `--call=check` is the `--check` of the lesson on build checks, and `,format=json` gives any of the three as JSON for scripts:

```console
$ docker build --call=targets,format=json . 2>/dev/null | jq -r '.targets[] | "\(.name) \(.default // false)"'
base false
build false
release true
```

## While it runs: progress

`--progress` chooses how a build reports:

| Value | Output |
| --- | --- |
| `auto` | `tty` in a terminal, `plain` otherwise; the default |
| `tty` | a live view that keeps only the last lines of each step |
| `plain` | every line of every step, numbered and timed |
| `quiet` | only the image ID, like `-q` |
| `rawjson` | BuildKit's status messages, one JSON object per line |

`BUILDKIT_PROGRESS=plain` in the environment sets it for every build. In `plain`, each step has a number, and each line of its output the seconds since it started:

```console
$ docker build --progress=plain --no-cache-filter build . 2>&1 | grep -E '^#[0-9]+ (\[|CACHED)'
#1 [internal] load build definition from Dockerfile
#2 [internal] load metadata for docker.io/library/alpine:3.22
#3 [internal] load .dockerignore
#4 [base 1/1] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#4 CACHED
#5 [build 1/1] RUN --mount=type=secret,id=npmrc,required=false echo building 1.0 > /out.txt
#6 [release 1/1] COPY --from=build /out.txt /out.txt
#6 CACHED
```

A cached step prints `CACHED` and none of its output, since it did not run. To see a step's output again, rebuild without the cache: `--no-cache` for everything, or `--no-cache-filter` with stage names, as here. The `COPY` after it was still cached, because the file it copies came out the same.

```quiz
id: cached-output
question: "`docker build --progress=plain .` no longer prints what `RUN ./configure` writes, which you need to read. Why, and what do you do?"
options:
  - text: "The step is CACHED, so it did not run; rebuild with --no-cache-filter for its stage, or --no-cache"
    correct: true
  - text: "Plain progress hides RUN output; use --progress=tty"
    why: "Plain progress shows every line; tty shows fewer."
  - text: "Output goes to the image's logs; read them with docker logs"
    why: "Build output is not in the image; docker logs reads containers."
  - text: "Add -q to see it"
    why: "-q prints only the image ID."
explain: "A cached step is reused, not run again, so it has no new output."
```

## Afterwards: build records

BuildKit keeps a record of each build, finished or failed, which `docker buildx history` reads:

```console
$ docker buildx history ls
BUILD ID                    NAME                  STATUS      CREATED AT               DURATION
p398iddej92c6r5myo23cjhs8   dbg/Dockerfile.fail   Error       Less than a second ago   0.5s
f8wcisxmrvwid5n2zekl9dc3s   dbg                   Completed   Less than a second ago   0.4s
ukf9qhvd7ebnh6weihvhwxrng   dbg                   Completed   1 second ago             0.5s
tfq3zwh3ex7q0a0hv22b7r7k4   dbg                   Completed   2 seconds ago            0.5s
$ docker buildx history ls --filter status=error --format '{{.Ref}}'
p398iddej92c6r5myo23cjhs8
```

The name is the context's directory, and the Dockerfile's name when it is not `Dockerfile`; `--call` runs leave no record. `inspect` summarizes one record, the latest without an ID. For a failed build, that is the error, the line of the Dockerfile and the last lines of the step:

```console
$ docker buildx history inspect p398iddej92c6r5myo23cjhs8
Name:		dbg/Dockerfile.fail
Context:	.
Dockerfile:	Dockerfile.fail

Started:	2026-09-28 06:37:36
Duration:	0.5s
Error:		Unknown process "/bin/sh -c echo about to fail && ls /nope" did not complete successfully: exit code: 1
Build Steps:	6/6 (17% cached)

Image Resolve Mode:	local

Dockerfile.fail:3
--------------------
   1 |     FROM alpine:3.22
   2 |     RUN echo step one
   3 | >>> RUN echo about to fail && ls /nope
   4 |
--------------------

Logs:
> => [3/3] RUN echo about to fail && ls /nope:
> about to fail
> ls: /nope: No such file or directory
…
```

For a finished build, it lists the **materials**, the base images by digest, and the **attachments**: the image's index and manifest, and its provenance. `logs` prints the whole log in plain form, however the build displayed it at the time, which is how you recover the output of a build that ran in someone else's terminal on this builder. Like a build's progress, it goes to standard error, so redirect that to save or filter it:

```console
$ docker buildx history logs p398iddej92c6r5myo23cjhs8 2>&1 | grep '^#6'
#6 [3/3] RUN echo about to fail && ls /nope
#6 0.069 about to fail
#6 0.070 ls: /nope: No such file or directory
#6 ERROR: process "/bin/sh -c echo about to fail && ls /nope" did not complete successfully: exit code: 1
```

The records live in the builder, not in your terminal, and `docker builder prune` leaves them; `docker buildx history rm` removes them. Three more subcommands serve other tools: `trace` serves the build's OpenTelemetry trace in a Jaeger UI, on `--addr`, and `export` and `import` move records to and from Docker Desktop, whose Builds view draws them.

```command
id: history-errors
question: List the build IDs of the failed builds on the current builder, one per line.
accept:
  - docker buildx history ls --filter status=error --format '{{.Ref}}'
  - docker buildx history ls --filter=status=error --format '{{.Ref}}'
  - docker buildx history ls --format '{{.Ref}}' --filter status=error
pattern: '^docker buildx history ls (?=.*--filter[ =]"?status=error"?)(?=.*--format[ =][''"]\{\{ ?\.Ref ?\}\}[''"]).*$'
placeholder: docker buildx history ls …
```

## The metadata file

`--metadata-file` writes what the build produced to a JSON file, for the next step of a pipeline:

```console
$ docker build -q -t dbg:1 --metadata-file md.json .
$ jq -r '."image.name", ."containerimage.digest", ."buildx.build.ref"' md.json
docker.io/library/dbg:1
sha256:ce1d0e974d146038b067fbca6763dbf0326477ca23983cc5939c74e8dc69e0e7
default/default/tfq3zwh3ex7q0a0hv22b7r7k4
$ docker image inspect -f '{{.Id}}' dbg:1
sha256:ce1d0e974d146038b067fbca6763dbf0326477ca23983cc5939c74e8dc69e0e7
```

The digest is the image's, what you deploy or sign instead of a tag that can move. The ref ends with the build ID that `docker buildx history` knows. The file also holds a summary of the provenance under `buildx.build.provenance`: the base images by digest, the secrets the build asked for, the Dockerfile frontend's version. `BUILDX_METADATA_PROVENANCE=disabled` leaves it out.

## When a step fails: buildx debug

A failed `RUN` leaves no container to look into. `docker buildx debug`, still experimental, runs the build and, when a step fails, opens a shell in that step's filesystem, as the failed command left it. This step wrote a file, then failed:

```console
$ export BUILDX_EXPERIMENTAL=1
$ docker buildx debug --on=error build -f Dockerfile.partial .
…
ERROR: process "/bin/sh -c echo partial > /partial && false" did not complete successfully: exit code: 1
Launching interactive container. Press Ctrl-a-c to switch to monitor console
Interactive container was restarted with process "91bapkdczeosuuqeqyy6li6os". Press Ctrl-a-c to switch to the new container
/ # cat /partial
partial
/ # exit
```

It needs a terminal, so it is for you rather than for CI. `--on=always` opens the shell at the end of a successful build too, and `--invoke` runs another command than the shell. `Ctrl-a` then `c` switches to buildx's monitor, where `exec` starts a second process, `rollback` restarts the shell and drops what you changed in it, `reload` builds again after you edit the Dockerfile, and `exit` ends it. Editors attach through `docker buildx dap`, the same debugger speaking the Debug Adapter Protocol.

Without it, the older way still works: build the stage before the failing step with `--target`, then `docker run -it` that image and run the command by hand.

```quiz
id: debug-when
question: "A `RUN make` step fails in a way you cannot reproduce by reading the log. How do you get a shell exactly where it failed?"
options:
  - text: "BUILDX_EXPERIMENTAL=1 docker buildx debug --on=error build ."
    correct: true
  - text: "docker exec into the build container"
    why: "Build steps do not run as containers you can reach with docker exec."
  - text: "docker buildx history logs"
    why: "Logs show what happened; they do not give you a shell."
  - text: "docker build --progress=plain"
    why: "Plain progress shows the output, not a shell."
explain: "The shell sees the files as the failed step left them."
```

## Practice

```task
id: failed-build-log
title: The build that failed
goal: |
  A build in `/root/lab/m05/debug` failed earlier, and others have run since. Without running it again, save:

  - its build ID to `/root/lab/m05/debug/failed.ref`, alone on one line
  - its complete log to `/root/lab/m05/debug/failed.log`
hints:
  - "`docker buildx history ls --filter status=error`"
  - "`docker buildx history logs <build ID>` prints to standard error: `2>&1`, or `2> failed.log`."
setup: |
  mkdir -p /root/lab/m05/debug && cd /root/lab/m05/debug && rm -f failed.ref failed.log
  docker buildx history rm --all >/dev/null 2>&1
  printf 'FROM alpine:3.22\nRUN echo "reading config version 7"\nRUN test -f /etc/app.conf\n' > Dockerfile
  printf 'FROM alpine:3.22\nRUN echo fine\n' > Dockerfile.ok
  docker build --no-cache -q . >/dev/null 2>&1
  docker build -q -f Dockerfile.ok . >/dev/null 2>&1
  true
checks:
  - name: failed.ref holds the failed build's ID
    run: test "$(cat /root/lab/m05/debug/failed.ref)" = "$(docker buildx history ls --filter status=error --format '{{.Ref}}' | head -1)" && echo match
    expect: match
  - name: failed.log has the step's output
    run: grep -o 'reading config version 7' /root/lab/m05/debug/failed.log | head -1
    expect: reading config version 7
  - name: failed.log has the error
    run: |-
      grep -c 'ERROR: process "/bin/sh -c test -f /etc/app.conf"' /root/lab/m05/debug/failed.log
    match: '[1-9]\d*'
solution: |
  cd /root/lab/m05/debug
  ref=$(docker buildx history ls --filter status=error --format '{{.Ref}}' | head -1)
  echo "$ref" > failed.ref
  docker buildx history logs "$ref" > failed.log 2>&1
  cd /root
```

```exercise
id: documented-stages
title: A Dockerfile that explains itself
prompt: |
  Add comments to this Dockerfile, without changing its instructions, so that:

  - `docker build --call=targets .` describes **deps** as `installs the dependencies`, **test** as `runs the tests` and **release** as `is the image we ship`
  - `docker build --call=outline .` describes the build argument **APP_VERSION** as `is stamped into the image`
file: /root/lab/m05/outline/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22 AS deps
  ARG APP_VERSION=1.0
  RUN echo "deps for $APP_VERSION" > /deps.txt

  FROM deps AS test
  RUN echo "tests pass" > /test.txt

  FROM deps AS release
  COPY --from=test /test.txt /test.txt
  CMD ["cat", "/deps.txt"]
lint:
  - name: Keeps the three stages
    match: 'AS release'
checks:
  - name: --call=targets describes each stage
    run: |-
      cd /root/lab/m05/outline && docker build --call=targets,format=json . 2>/dev/null | jq -r '.targets[] | "\(.name): \(.description // "")"'
    expect: |-
      deps: installs the dependencies
      test: runs the tests
      release: is the image we ship
  - name: --call=outline describes APP_VERSION
    run: |-
      cd /root/lab/m05/outline && docker build --call=outline,format=json . 2>/dev/null | jq -r '.args[] | select(.name == "APP_VERSION") | .description'
    expect: is stamped into the image
  - name: The image still builds and runs
    run: cd /root/lab/m05/outline && docker build -q -t outline-check . >/dev/null && docker run --rm outline-check
    expect: deps for 1.0
solution: |
  # deps installs the dependencies
  FROM alpine:3.22 AS deps
  # APP_VERSION is stamped into the image
  ARG APP_VERSION=1.0
  RUN echo "deps for $APP_VERSION" > /deps.txt

  # test runs the tests
  FROM deps AS test
  RUN echo "tests pass" > /test.txt

  # release is the image we ship
  FROM deps AS release
  COPY --from=test /test.txt /test.txt
  CMD ["cat", "/deps.txt"]
```

```task
id: record-the-digest
title: What CI built
goal: |
  Build `/root/lab/m05/meta` as **api:2**, writing the build's metadata to `/root/lab/m05/meta/build.json`. Then write the image's digest, taken from that file, to `/root/lab/m05/meta/digest.txt`, alone on one line.
hints:
  - "`docker build --metadata-file build.json -t api:2 .`"
  - "`jq -r '.\"containerimage.digest\"' build.json`"
setup: |
  mkdir -p /root/lab/m05/meta && cd /root/lab/m05/meta && rm -f build.json digest.txt
  printf 'FROM alpine:3.22\nRUN echo api 2 > /version\nCMD ["cat", "/version"]\n' > Dockerfile
checks:
  - name: build.json names api:2
    run: jq -r '."image.name"' /root/lab/m05/meta/build.json
    expect: docker.io/library/api:2
  - name: digest.txt holds api:2's digest
    run: test "$(cat /root/lab/m05/meta/digest.txt)" = "$(docker image inspect -f '{{.Id}}' api:2)" && echo match
    expect: match
  - name: build.json's ref is a build in the history
    run: docker buildx history inspect "$(jq -r '."buildx.build.ref"' /root/lab/m05/meta/build.json | cut -d/ -f3)" | head -1
    expect: "Name:\t\tmeta"
solution: |
  cd /root/lab/m05/meta
  docker build -q -t api:2 --metadata-file build.json .
  jq -r '."containerimage.digest"' build.json > digest.txt
  cd /root
```

```mistakes Common mistakes
- **Reading a cached step for its output.** It did not run; use `--no-cache-filter` with its stage.
- **Rerunning a failed build to see its log.** `docker buildx history logs` has it, and the rerun may fail differently.
- **`docker buildx history logs … > file`.** The log goes to standard error; add `2>&1`.
- **Expecting `docker builder prune` to clear build records.** Use `docker buildx history rm`.
- **Deploying the tag a pipeline built.** Take the digest from `--metadata-file`; a tag can move.
- **Comments that do not start with the stage's name.** `--call=targets` shows no description for them.
```
