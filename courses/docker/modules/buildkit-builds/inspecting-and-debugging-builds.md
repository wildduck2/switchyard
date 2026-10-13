---
id: inspecting-and-debugging-builds
title: Inspecting and debugging builds
summary: "A build that fails in CI leaves a red line and a scrolled-away log. BuildKit can tell you much more: what a Dockerfile offers before you build it, every step's output while it runs, a record of each build afterwards with its logs, error, materials and trace, and a shell or an editor inside the step that failed. This lesson runs each tool against real builds and reads every line they print."
minutes: 48
objectives:
  - Describe a Dockerfile without building it, with `--call=targets`, `outline` and `check`, as a table or as JSON
  - Choose a progress mode, read plain, tty and rawjson output, and rerun the steps the cache hides
  - List, filter, inspect, read, export and remove build records with `docker buildx history`, and know where it differs from its reference
  - Use `history export --finalize` so that an export taken straight after a build still contains the build's trace
  - Record a build's result with `--metadata-file`, and read the provenance and warnings in it
  - Debug a failing step with `buildx debug` and its monitor, or from an editor with `buildx dap`, and send build traces to Jaeger
sources:
  - title: "docker buildx build: --call"
    url: https://docs.docker.com/reference/cli/docker/buildx/build/#call
  - title: "docker buildx build: --progress"
    url: https://docs.docker.com/reference/cli/docker/buildx/build/#progress
  - title: "docker buildx build: --metadata-file"
    url: https://docs.docker.com/reference/cli/docker/buildx/build/#metadata-file
  - title: docker buildx history
    url: https://docs.docker.com/reference/cli/docker/buildx/history/
  - title: docker buildx history ls
    url: https://docs.docker.com/reference/cli/docker/buildx/history/ls/
  - title: docker buildx history inspect
    url: https://docs.docker.com/reference/cli/docker/buildx/history/inspect/
  - title: docker buildx history inspect attachment
    url: https://docs.docker.com/reference/cli/docker/buildx/history/inspect/attachment/
  - title: docker buildx history logs
    url: https://docs.docker.com/reference/cli/docker/buildx/history/logs/
  - title: docker buildx history export
    url: https://docs.docker.com/reference/cli/docker/buildx/history/export/
  - title: docker buildx history trace
    url: https://docs.docker.com/reference/cli/docker/buildx/history/trace/
  - title: docker buildx history rm
    url: https://docs.docker.com/reference/cli/docker/buildx/history/rm/
  - title: docker buildx debug
    url: https://docs.docker.com/reference/cli/docker/buildx/debug/
  - title: docker buildx dap build
    url: https://docs.docker.com/reference/cli/docker/buildx/dap/build/
  - title: OpenTelemetry support
    url: https://docs.docker.com/build/debug/opentelemetry/
resources:
  - title: Builds view in Docker Desktop
    url: https://docs.docker.com/desktop/use-desktop/builds/
    kind: docs
    note: "The same build records as buildx history, with timings, cache use and dependencies drawn out; history export and import move records to and from it."
  - title: buildx history source
    url: https://github.com/docker/buildx/tree/master/commands/history
    kind: tool
    note: "ls.go, utils.go and trace.go: the table columns, the filter parser and the Jaeger server quoted in this lesson."
  - title: buildx debug monitor source
    url: https://github.com/docker/buildx/tree/master/monitor
    kind: tool
    note: "The monitor loop and its commands: exec, ps, attach, rollback, reload."
  - title: BuildKit tracing detection
    url: https://github.com/moby/buildkit/tree/master/util/tracing/detect
    kind: tool
    note: "How BuildKit picks an exporter from JAEGER_TRACE and the OTEL_* variables."
  - title: Debug Adapter Protocol specification
    url: https://microsoft.github.io/debug-adapter-protocol/specification
    kind: spec
    note: "The requests and events buildx dap speaks: initialize, launch, stopped, stackTrace, scopes, variables."
  - title: Jaeger getting started
    url: https://www.jaegertracing.io/docs/latest/getting-started/
    kind: docs
    note: "The ports each Jaeger image listens on, which decide which BuildKit exporter setting reaches it."
---

## A tool for each moment

Each moment of a build has its own tool. This lesson takes them in order: before the build, while it runs, after it, and when a step fails. Everything below was run on Docker Engine 29 with Buildx 0.37, and every output is the real one, shortened only where a `…` says so.

```diagram build-inspection
Before, during, at a failure, and after: each moment of a build has its own tool.
```

## Before the build: --call

`--call` asks the Dockerfile frontend a question instead of building. Take a Dockerfile with three stages:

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

`--call=targets` lists the stages you can pass to `--target`:

```console runnable
$ docker build --call=targets . 2>/dev/null
TARGET            DESCRIPTION
base              
build             compiles the app
release (default) is the final image
```

- **TARGET** is each stage's name. `(default)` marks the one a plain `docker build` builds: the last stage.
- **DESCRIPTION** comes from a comment right above the `FROM` that starts with the stage's name. `# build compiles the app` gives `build` the description `compiles the app`. `base` has no such comment, so its description is empty.

`--call=outline` describes one target: its build arguments and the secrets it asks for.

```console runnable
$ docker build --call=outline . 2>/dev/null
TARGET:      release
DESCRIPTION: is the final image

BUILD ARG     VALUE   DESCRIPTION
ALPINE        3.22    
APP_VERSION   1.0     is the version stamped into the image

SECRET   REQUIRED
npmrc    
```

- **TARGET** and **DESCRIPTION** are the stage the outline describes, the default one here; `--target build` outlines `build` instead.
- **BUILD ARG** lists every argument the target can see, with its default in **VALUE**. `ALPINE` is a global argument used in `FROM`; `APP_VERSION` is declared in `base`, which `release` builds on. The comment above `ARG APP_VERSION` that starts with its name describes it.
- **SECRET** lists the secret ids its `RUN --mount=type=secret` lines use. **REQUIRED** is empty because the mount says `required=false`.

The progress lines of the build go to standard error, hence `2>/dev/null`. `--call=check` runs the build checks of the lesson on build checks (`--check` is its shorthand) and prints `Check complete, no warnings found.` for this file. Add `,format=json` to any of the three for scripts:

```console runnable
$ docker build --call=targets,format=json . 2>/dev/null | jq -r '.targets[] | "\(.name) \(.default // false)"'
base false
build false
release true
$ docker build --call=outline,format=json . 2>/dev/null | jq -c '{name, args: [.args[] | {name, value, description}], secrets}'
{"name":"release","args":[{"name":"ALPINE","value":"3.22","description":null},{"name":"APP_VERSION","value":"1.0","description":"is the version stamped into the image"}],"secrets":[{"name":"npmrc","location":{"ranges":[{"start":{"line":8},"end":{"line":8}}]}}]}
```

The JSON gives more than the table: `location` is the line of the Dockerfile that uses the secret, line 8 here. `--call` builds nothing, so it leaves no image and no build record.

## While it runs: progress

`--progress` chooses how a build reports. The help lists the values (from the help):

```console runnable
$ docker build --help | grep -A1 -- "--progress"
      --progress string               Set type of progress output
                                      ("auto", "none",  "plain", "quiet",
```

| Value | Output |
| --- | --- |
| `auto` | the default: `tty` when standard error is a terminal, `plain` otherwise |
| `tty` | a live view that redraws itself and keeps only the last lines of a running step |
| `plain` | every line of every step, numbered and timed |
| `quiet` | only the image ID, like `-q` |
| `none` | nothing at all |
| `rawjson` | BuildKit's status messages, one JSON object per line |

`BUILDKIT_PROGRESS` in the environment sets the default for every build. The Dockerfile used from here on is three lines:

```dockerfile
FROM alpine:3.22
RUN echo "step one says hi"
RUN for i in 1 2 3; do echo "line $i"; done
```

### tty

In a terminal, the view redraws in place. This is its last screen, with the terminal's control codes removed:

```console runnable
$ docker build --no-cache --progress=tty -t dbg .
[+] Building 0.9s (7/7) FINISHED                                 docker:default
 => [internal] load build definition from Dockerfile                       0.0s
 => => transferring dockerfile: 126B                                       0.0s
 => [internal] load metadata for docker.io/library/alpine:3.22             0.1s
 => [internal] load .dockerignore                                          0.0s
 => => transferring context: 2B                                            0.0s
 => CACHED [1/3] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73c  0.0s
 => => resolve docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85  0.0s
 => [2/3] RUN echo "step one says hi"                                      0.2s
 => [3/3] RUN for i in 1 2 3; do echo "line $i"; done                      0.2s
 => exporting to image                                                     0.3s
 => => exporting layers                                                    0.1s
 => => exporting manifest sha256:a3957cee374913726af1670135f9c561e9beb79d  0.0s
 => => exporting config sha256:9ec1273b6348a39c04a68ac22618df8876dbb64d22  0.0s
 => => exporting attestation manifest sha256:8428288e31de1c53b21248276588  0.0s
 => => exporting manifest list sha256:9c3629373c2a03eea0123b013641ba24c36  0.0s
 => => naming to docker.io/library/dbg:latest                              0.0s
 => => unpacking to docker.io/library/dbg:latest                           0.0s
```

- **`[+] Building 0.9s (7/7) FINISHED`**: the time so far, then finished steps out of all steps, then the state. **`docker:default`** is the builder: its driver, then its name.
- **` => `** starts a step, which BuildKit calls a vertex. The internal ones load the Dockerfile, the base image's metadata and `.dockerignore`. `[2/3]` is the second of the three instructions of the stage.
- **` => => `** is a sub-task of the step above it, such as sending the 126-byte Dockerfile or resolving the image's digest.
- The right column is each one's duration. Long names are cut to the terminal's width, 80 columns here.
- **`CACHED`** in front of a step means it was reused, not run.

What the `RUN` steps printed is gone. The view shows the last few lines of a step only while it runs, then drops them.

### plain

`plain` prints everything and never redraws, which is what logs and CI need:

```console runnable
$ docker build --no-cache --progress=plain -t dbg .
#0 building with "default" instance using docker driver

#1 [internal] load build definition from Dockerfile
#1 transferring dockerfile: 126B done
#1 DONE 0.0s

#2 [internal] load metadata for docker.io/library/alpine:3.22
#2 DONE 0.0s

#3 [internal] load .dockerignore
#3 transferring context: 2B done
#3 DONE 0.0s

#4 [1/3] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#4 resolve docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 0.0s done
#4 CACHED

#5 [2/3] RUN echo "step one says hi"
#5 0.146 step one says hi
#5 DONE 0.2s

#6 [3/3] RUN for i in 1 2 3; do echo "line $i"; done
#6 0.153 line 1
#6 0.153 line 2
#6 0.153 line 3
#6 DONE 0.2s

#7 exporting to image
#7 exporting layers 0.0s done
#7 exporting manifest sha256:f8e2cb5240f7fdf0822d19151a59cd5903c682e77c99810fa2d6913c18092e07 done
#7 exporting config sha256:37ea3adfaba86f8a8842f08514623b7416995777cc0e6b03470ef75483a0c709 done
#7 exporting attestation manifest sha256:d6cbc29f9fbba581a4f824d4ba33f6893405d7aec9fc97dbeb080ffba6b36006 done
#7 exporting manifest list sha256:6ab3cee417d32582e294a40c5ca6ba63b28782131b21bd683cdbc1564da25aaf done
#7 naming to docker.io/library/dbg:latest done
#7 unpacking to docker.io/library/dbg:latest done
#7 DONE 0.1s
```

- **`#0`** names the builder and its driver.
- **`#N`** numbers each step in the order it started. Every line of a step carries its number, so steps that run at the same time can interleave and still be told apart.
- **`#5 0.146 step one says hi`** is a line the command printed, after the seconds since the step started.
- **`DONE 0.2s`** ends a step with its duration; **`CACHED`** ends a step that was reused; a failed step ends with `ERROR:` and the reason.
- Sub-tasks print on their own line with `done` at the end, such as `exporting layers 0.0s done`.

`auto` is `plain` whenever standard error is not a terminal, which includes a pipe:

```console runnable
$ docker build --no-cache --progress=auto -t dbg . 2>&1 | head -5
#0 building with "default" instance using docker driver

#1 [internal] load build definition from Dockerfile
#1 transferring dockerfile: 126B done
#1 DONE 0.0s
```

### quiet and none

```console runnable
$ docker build --no-cache --progress=quiet -t dbg . 2>&1
sha256:e0c22eab2bead80f9db4d6442cef42a2156396ba128c973b8dfd7bef96389719
$ docker build --no-cache --progress=none -t dbg . 2>&1; echo "exit $?"
exit 0
```

`quiet` prints only the image ID, as `-q` does. `none` prints nothing; only the exit status tells you it worked.

### rawjson

`rawjson` prints BuildKit's own status messages, one JSON object per line. Each object has up to three arrays: **`vertexes`** (steps starting or finishing, with their names and times), **`statuses`** (sub-tasks and their progress), and **`logs`** (what the commands printed):

```console runnable
$ docker build --no-cache --progress=rawjson -t dbg . 2>&1 | head -c 1500; echo
{"vertexes":[{"digest":"sha256:fa6ac8c1f035cfe568b962e67e7bf93afc57ea2c29ec3bcb231025db30690b3e","name":"[internal] load build definition from Dockerfile"}]}
{"vertexes":[{"digest":"sha256:fa6ac8c1f035cfe568b962e67e7bf93afc57ea2c29ec3bcb231025db30690b3e","name":"[internal] load build definition from Dockerfile","started":"2026-09-29T20:17:35.335916668Z","completed":"2026-09-29T20:17:35.335942543Z"},{"digest":"sha256:fa6ac8c1f035cfe568b962e67e7bf93afc57ea2c29ec3bcb231025db30690b3e","name":"[internal] load build definition from Dockerfile","started":"2026-09-29T20:17:35.336008793Z"}]}
{"statuses":[{"id":"transferring dockerfile:","vertex":"sha256:fa6ac8c1f035cfe568b962e67e7bf93afc57ea2c29ec3bcb231025db30690b3e","name":"transferring","current":0,"timestamp":"2026-09-29T20:17:35.339645959Z","started":"2026-09-29T20:17:35.339644876Z"}]}
{"statuses":[{"id":"transferring dockerfile:","vertex":"sha256:fa6ac8c1f035cfe568b962e67e7bf93afc57ea2c29ec3bcb231025db30690b3e","name":"transferring","current":29,"timestamp":"2026-09-29T20:17:35.341003959Z","started":"2026-09-29T20:17:35.339644876Z"}]}
…
$ docker build --no-cache --progress=rawjson -t dbg . 2>&1 | jq -c "keys" | sort | uniq -c
      2 ["logs"]
      2 ["statuses","vertexes"]
     16 ["statuses"]
     18 ["vertexes"]
```

A vertex is identified by its `digest`; a status or a log points at its vertex with `vertex`. `current` counts the bytes sent so far: 0, then 29, then all 126 of the Dockerfile. In a log, `data` is base64, which jq's `@base64d` decodes:

```console runnable
$ docker build --no-cache --progress=rawjson -t dbg . 2>&1 | jq -c "select(.logs) | .logs[] | {vertex: .vertex[7:19], data: (.data | @base64d)}"
{"vertex":"0938259dac38","data":"step one says hi\n"}
{"vertex":"77357001819b","data":"line 1\nline 2\nline 3\n"}
```

This is what tools such as editors and dashboards read. The environment variable does the same as the flag: `BUILDKIT_PROGRESS=rawjson docker build …` prints the same JSON lines.

### Output the cache hides

In any mode, a cached step prints `CACHED` and none of its output, since it did not run. To see a step's output again, rebuild without the cache: `--no-cache` for every step, or `--no-cache-filter` with stage names. Back on the three-stage Dockerfile from the `--call` section:

```console runnable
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

In a multi-stage build, the bracket names the stage: `[build 1/1]` is the first and only instruction of `build`. Only `build`'s step ran again. The `COPY` after it was still cached, because the file it copies came out the same.

```quiz
id: cached-output
question: "`docker build --progress=plain .` no longer prints what `RUN ./configure` writes, which you need to read. Why, and what do you do?"
options:
  - text: "The step is CACHED, so it did not run; rebuild with --no-cache-filter for its stage, or --no-cache"
    correct: true
  - text: "Plain progress hides RUN output; use --progress=tty"
    why: "Plain progress shows every line; tty drops a step's lines once it finishes."
  - text: "Output goes to the image's logs; read them with docker logs"
    why: "Build output is not in the image; docker logs reads containers."
  - text: "Add -q to see it"
    why: "-q prints only the image ID."
explain: "A cached step is reused, not run again, so it has no new output."
```

## Afterwards: build records

BuildKit keeps a record of each build, finished, failed or still running, and `docker buildx history` reads them. Four builds make a history: a good one, the failing Dockerfile below, a build of a target that does not exist, and a good one with a build argument.

```dockerfile
FROM alpine:3.22
RUN echo step one
RUN echo about to fail && ls /nope
```

### history ls

```console runnable
$ docker build -q -t dbg . >/dev/null 2>&1; docker build -q -f Dockerfile.fail . >/dev/null 2>&1; docker build -q --target nosuch . >/dev/null 2>&1; docker build -q -t dbg:2 --build-arg X=1 . >/dev/null 2>&1; echo built
built
$ docker buildx history ls
BUILD ID                    NAME                  STATUS      CREATED AT               DURATION   
wmm2lnez5xuwrmjh64k7p7u0d   dbg                   Completed   Less than a second ago   0.2s       
u50nqmbj1pmxle8t874lgyrzq   dbg (nosuch)          Error       Less than a second ago   0.0s       
3oetsekqja3vsyu9vryy44fpq   dbg/Dockerfile.fail   Error       1 second ago             0.6s       
o002csmpffycv5tmb6vc7kaiy   dbg                   Completed   1 second ago             0.3s       
```

- **BUILD ID** is the record's reference, the name every other subcommand takes.
- **NAME** is the context directory's name, here `dbg`. A `--target` adds it in parentheses, `dbg (nosuch)`, and a Dockerfile not called `Dockerfile` adds its name after a slash, `dbg/Dockerfile.fail`.
- **STATUS** is `Completed`, `Error` or `Running`.
- **CREATED AT** is how long ago the build started.
- **DURATION** is its length, in tenths of a second under a minute and as `1m 5s` above (from the source). A running build shows the time so far with a `+`.
- A sixth column has no header. In a terminal, it holds an `Open` link to the build in Docker Desktop; anywhere else, such as this capture, it is empty.

The newest build comes first, and running builds come before all others (from the source). Buildx asks each builder for at most 50 records (`recordsLimit = 50`, from the source).

Names longer than 36 characters are cut from the front, and `--no-trunc` shows them whole:

```console runnable
$ docker buildx history ls --format "table {{.Name}}\t{{.Status}}" | head -2
NAME                                   STATUS
..r-this-build/Dockerfile.production   Completed
$ docker buildx history ls --no-trunc --format "table {{.Name}}\t{{.Status}}" | head -2
NAME                                                              STATUS
a-very-long-directory-name-for-this-build/Dockerfile.production   Completed
```

`--format json` prints one JSON object per line, not the array the reference shows:

```console runnable
$ docker buildx history ls --format json | head -9
{"cached_steps":2,"completed_at":"2026-09-29T20:18:03.487234959Z","completed_steps":7,"created_at":"2026-09-29T20:18:03.267265917Z","name":"dbg","ref":"default/default/wmm2lnez5xuwrmjh64k7p7u0d","status":"Completed","total_steps":7}
{"cached_steps":0,"completed_at":"2026-09-29T20:18:03.086429875Z","completed_steps":1,"created_at":"2026-09-29T20:18:03.073336459Z","name":"dbg (nosuch)","ref":"default/default/u50nqmbj1pmxle8t874lgyrzq","status":"Error","total_steps":1}
{"cached_steps":1,"completed_at":"2026-09-29T20:18:02.8569075Z","completed_steps":6,"created_at":"2026-09-29T20:18:02.259481958Z","name":"dbg/Dockerfile.fail","ref":"default/default/3oetsekqja3vsyu9vryy44fpq","status":"Error","total_steps":6}
{"cached_steps":2,"completed_at":"2026-09-29T20:18:01.969873125Z","completed_steps":7,"created_at":"2026-09-29T20:18:01.71184425Z","name":"dbg","ref":"default/default/o002csmpffycv5tmb6vc7kaiy","status":"Completed","total_steps":7}
```

The reference's example shows `[ { "ID": …, "Name": …, "Status": …, "CreatedAt": …, "Duration": … } ]` (from the reference). The real keys are lower case, `ref` is the full reference `builder/node/ID`, and the step counts that the table leaves out are there: `total_steps`, `completed_steps` and `cached_steps`. There is no duration; subtract `created_at` from `completed_at`. Read the lines with `jq -s` if you need an array. A running build has no `completed_at`, and its step counts stay 0 until it ends:

```console runnable
$ docker buildx history ls --format json | head -1
{"cached_steps":0,"completed_steps":0,"created_at":"2026-09-29T20:54:55.568519719Z","name":"dbg/Dockerfile.slow","ref":"default/default/j0vu69i6wabd377v8t56i85e5","status":"Running","total_steps":0}
$ docker buildx history ls --format json | head -1 | jq -c "{name, status, completed_at}"
{"name":"dbg/Dockerfile.slow","status":"Completed","completed_at":"2026-09-29T20:55:02.035665055Z"}
```

The second command ran after the build's six seconds were over.

A Go template can use `.Ref`, `.FullRef`, `.Name`, `.Status`, `.CreatedAt`, `.Duration` and `.Link`, and nothing else:

```console runnable
$ docker buildx history ls --format '{{.FullRef}}' | head -2
default/default/wmm2lnez5xuwrmjh64k7p7u0d
default/default/u50nqmbj1pmxle8t874lgyrzq
$ docker buildx history ls --format '{{.Link}}' | head -1
docker-desktop://dashboard/build/default/default/wmm2lnez5xuwrmjh64k7p7u0d
$ docker buildx history ls --format '{{.Ref}} {{.Name}} {{.Status}} {{.Duration}} {{.NumCompletedSteps}}/{{.NumTotalSteps}}'
ERROR: template parsing error: template: :1:47: executing "" at <.NumCompletedSteps>: can't evaluate field NumCompletedSteps in type *history.lsContext
```

`.Link` is the Docker Desktop URL outside a table. On a `docker-container` builder, `FullRef` names that builder and its node, as in `jotlp/jotlp0/2ygk020hly1r7pa17s22khofj`. The step counts exist only in the JSON.

### Running and canceled builds

A build shows up while it runs. This one sleeps for six seconds, and `ls` ran 2.5 seconds in:

```console runnable
$ docker buildx history ls --format 'table {{.Name}}\t{{.Status}}\t{{.Duration}}' | head -2
NAME                  STATUS      DURATION
dbg/Dockerfile.slow   Running     2.5s+
$ docker buildx history ls --filter status=running --format '{{.Name}}'
dbg/Dockerfile.slow
```

Stopping a second run with Ctrl-C (SIGINT) leaves a record whose table status is `Error`, although a filter and `inspect` know better:

```console runnable
$ docker buildx history ls --format 'table {{.Name}}\t{{.Status}}\t{{.Duration}}' | head -2
NAME                  STATUS      DURATION
dbg/Dockerfile.slow   Error       2.4s
$ docker buildx history ls --filter status=canceled --format '{{.Name}} {{.Status}}'
dbg/Dockerfile.slow Error
$ docker buildx history inspect | sed -n '1,/Build Steps/p'
Name:		dbg/Dockerfile.slow
Ref:		wiykc4xvh4pw2vkumaw7otwvu
Context:	.
Dockerfile:	Dockerfile.slow

Started:	2026-09-29 20:19:26
Duration:	2.4s
Status:		Canceled
Build Steps:	5/5 (20% cached)
```

The filter calls a failed build `canceled` when its error message contains `context canceled`, and `error` otherwise (from the source). A debugger session that you end without letting the build finish counts as canceled too.

### Filters

`--filter` takes a key, a comparison and a value, and repeating it keeps only records that match all of them (from the reference):

| Key | Comparisons | Value |
| --- | --- | --- |
| `status` | `=`, `!=` | exactly one of `running`, `completed`, `error`, `canceled` |
| `ref` | `=` (contains), `!=` | part of a build ID |
| `repository` | `=` (contains), `!=` | part of the Git remote the build came from |
| `startedAt`, `completedAt` | `<`, `>` | a duration back from now, such as `1h`, or an RFC 3339 time |
| `duration` | `<`, `>` | a duration, such as `30s` |

```console runnable
$ docker buildx history ls --filter status=error --format '{{.Ref}} {{.Name}}'
u50nqmbj1pmxle8t874lgyrzq dbg (nosuch)
3oetsekqja3vsyu9vryy44fpq dbg/Dockerfile.fail
$ docker buildx history ls --filter status!=completed --format '{{.Ref}} {{.Status}}'
u50nqmbj1pmxle8t874lgyrzq Error
3oetsekqja3vsyu9vryy44fpq Error
$ docker buildx history ls --filter 'duration>0.3s' --format '{{.Name}} {{.Duration}}'
dbg/Dockerfile.fail 0.6s
$ docker buildx history ls --filter ref=o002 --format '{{.Ref}} {{.Name}}'
o002csmpffycv5tmb6vc7kaiy dbg
$ docker buildx history ls --filter 'startedAt>1h' --format '{{.Name}}' | wc -l
4
$ docker buildx history ls --filter 'startedAt<1h' --format '{{.Name}}' | wc -l
0
```

`startedAt>1h` means "started later than one hour ago": `1h` becomes the time an hour back, and the start time is compared with it. All four builds are newer than that, and none is older. The `'…'` quotes keep the shell from reading `>` and `<` as redirections.

The value is compared as written, so case matters, and the reference's own example compares with a status that does not exist:

```console runnable
$ docker buildx history ls --filter status=Error --format '{{.Ref}}' | wc -l
0
$ docker buildx history ls --filter 'status!=success' --format '{{.Status}}' | sort | uniq -c
     27 Completed
     14 Error
```

`status=Error`, spelled as the table spells it, matches nothing. `--filter status!=success` (from the reference) is true for every record, since no build is ever `success`, and lists them all; `status!=completed` is the filter that example means.

The other mistakes are errors:

```console runnable
$ docker buildx history ls --filter 'status>error' 2>&1 | tail -1
ERROR: invalid separator for "status>error", expected = or !=
$ docker buildx history ls --filter 'duration=1s' 2>&1 | tail -1
ERROR: invalid separator for "duration=1s", expected <=, <, >= or >
$ docker buildx history ls --filter 'duration>=0.1s' 2>&1 | tail -1
ERROR: unsupported filter "duration>=0.1s"
$ docker buildx history ls --filter bogus=1 2>&1 | tail -1
ERROR: unsupported filter "bogus=1"
$ docker buildx history ls --filter 'duration>abc' 2>&1 | tail -1
ERROR: invalid duration abc
```

The second error offers `<=` and `>=`, and neither works. The parser tries the separators in the order `!=`, `=`, `<=`, `<`, `>=`, `>` and stops at the first one the filter contains (from the source):

```go
key, value, sep, found := cutAny(f, "!=", "=", "<=", "<", ">=", ">")
```

`duration>=0.1s` contains `=`, so it splits into the key `duration>` and the value `0.1s`, and `duration>` is not a key.

`--local` keeps the builds of the Git repository you are in. BuildKit records the repository of every build whose context is a Git working tree, and `inspect` shows it, taken from the remote and the commit:

```console runnable
$ git remote get-url origin; git rev-parse HEAD
https://github.com/acme-corp/app.git
7df101a16e5ca2e16c61308d17e9de538b53202a
$ docker build -q -t gitapp . 2>&1 | tail -1
sha256:eef1e5f3827905d29047c7c1598c9cbace709bfce2117ce023c7f23fe107bd59
$ docker buildx history inspect | sed -n '1,/Build Steps/p'
Name:		gitapp
Ref:		xy0x2rh5jdixrgstff9epv2e2
Context:	.
Dockerfile:	Dockerfile
VCS Repository:	https://github.com/acme-corp/app.git
VCS Revision:	7df101a16e5ca2e16c61308d17e9de538b53202a

Started:	2026-09-29 20:19:46
Duration:	0.7s
Build Steps:	6/6 (17% cached)
$ docker buildx history ls --local --format '{{.Name}}'
gitapp
$ docker buildx history ls --filter repository=acme-corp --format '{{.Name}}'
gitapp
```

`--local` reads the `origin` remote (or `upstream`) and adds `repository=<that URL>` to the filters. Outside a repository with a remote, it fails:

```console runnable
$ docker buildx history ls --local 2>&1 | tail -1
ERROR: could not get remote URL for local filter: no remote URL found for either origin or upstream
```

The revision is the commit, even when the files are not: after an edit that was not committed, the next build recorded the same `VCS Revision`.

### Build references

Every subcommand but `ls` takes a build: its ID, or an offset. `^0`, or no reference at all, is the latest build, `^1` the one before it, and so on (from the reference). `inspect` accepts both:

```console runnable
$ docker buildx history inspect ^1
Name:		dbg (nosuch)
Context:	.
Dockerfile:	Dockerfile
Target:		nosuch

Started:	2026-09-29 20:18:03
Duration:	0.0s
Error:		Unknown target stage "nosuch" could not be found
Build Steps:	1/1 (0% cached)

Image Resolve Mode:	local

Enable --debug to see stack traces for error
Print build logs: docker buildx history logs u50nqmbj1pmxle8t874lgyrzq
View build in Docker Desktop: docker-desktop://dashboard/build/default/default/u50nqmbj1pmxle8t874lgyrzq
$ docker buildx history inspect ^9 2>&1 | tail -1
ERROR: no completed build found with offset 5
```

With four records, `^9` fails, and the number in the message is how many steps back were still missing: the code counts the offset down once per record and reports what is left (from the source). The reference lists `rm` among the commands that take offsets; it does not, as the section on removing records shows.

### history inspect

`inspect` summarizes one record. For the latest, successful build:

```console runnable
$ docker buildx history inspect
Name:		dbg
Ref:		wmm2lnez5xuwrmjh64k7p7u0d
Context:	.
Dockerfile:	Dockerfile

Started:	2026-09-29 20:18:03
Duration:	0.2s
Build Steps:	7/7 (29% cached)

Image Resolve Mode:	local

BUILD ARG	VALUE
X		1

Materials:
URI						DIGEST
pkg:docker/alpine@3.22?platform=linux%2Farm64	sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8

Attachments:
DIGEST									PLATFORM	TYPE
sha256:7c681bbf69e83bbafab89bcd592185f37cbb4693db5f8d8cfd66c05868eb4271			application/vnd.oci.image.index.v1+json
sha256:d48a065b45681a6fbdc8a00bf766ac99839a453a71e9d163e7ada5b72efe0496			https://slsa.dev/provenance/v1
sha256:68f0630a82804da6c0c6defc383515ebce81b58fc784d42d139ec16cd20550db	linux/arm64	application/vnd.oci.image.manifest.v1+json

Print build logs: docker buildx history logs wmm2lnez5xuwrmjh64k7p7u0d
View build in Docker Desktop: docker-desktop://dashboard/build/default/default/wmm2lnez5xuwrmjh64k7p7u0d
```

- **Name**, **Context** and **Dockerfile** say what was built. **Ref** appears only when you gave no reference, so that you learn which build "the latest" was.
- **Started** and **Duration** are when and how long; **Build Steps** counts finished steps out of all, and the share that came from the cache.
- **Image Resolve Mode** `local` means base images were looked up in the builder before a registry. A build with `--pull` shows `Image Resolve Mode:	pull`.
- **BUILD ARG** lists the `--build-arg` values given, here `X=1`.
- **Materials** are the inputs fetched by digest: the base image, as a package URL with its platform.
- **Attachments** are what the build produced and the builder still holds: the image's index, the provenance attestation, and the manifest for `linux/arm64`. The index's digest is the image's ID.
- The last two lines are ready-made commands for the logs and for Docker Desktop.

For a failed build, the record also keeps the error, the line of the Dockerfile that failed, and the last lines the step printed. Here `Dockerfile.fail` is built once more and the latest record inspected:

```console runnable
$ docker build -q -f Dockerfile.fail . 2>/dev/null; docker buildx history inspect
Name:		dbg/Dockerfile.fail
Ref:		6jwm4w9t8fhhs1xit1geowl1o
Context:	.
Dockerfile:	Dockerfile.fail

Started:	2026-09-29 20:52:30
Duration:	0.9s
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

Enable --debug to see stack traces for error
Print build logs: docker buildx history logs 6jwm4w9t8fhhs1xit1geowl1o
View build in Docker Desktop: docker-desktop://dashboard/build/default/default/6jwm4w9t8fhhs1xit1geowl1o
```

- **Error** starts with the error's gRPC code, `Unknown` here; the missing target's `Unknown target stage …` is the same code in front of that message.
- **`Dockerfile.fail:3`** is the file and line of the failed instruction, printed with the lines around it and `>>>` pointing at it.
- **Logs** holds the last lines the failed step printed, after the step's name. `history logs` has all of them.
- **Enable --debug** refers to the global flag: `docker buildx --debug history inspect` adds the stack traces of the error.

Every option of a build shows up in its record. This build uses most of them:

```console runnable
$ cat Dockerfile
FROM alpine:3.22 AS base
ARG MODE
RUN echo "mode $MODE"
FROM base AS final
COPY --from=extra x.txt /x.txt
$ docker build -q --no-cache --target final --network none --add-host db:10.0.0.5 --label team=web --build-context extra=./extra --shm-size 128m --ulimit nofile=1024:2048 --build-arg MODE=prod --platform linux/arm64 -t cfg . 2>&1 | tail -1
sha256:b8e4497445c200de5af7144d19e09fd59b2c24bee55994cbb2275d3372d3a374
$ docker buildx history inspect
Name:		cfg (final)
Ref:		yjsm0hb21cy2shxe2kd5sa0pl
Context:	.
Dockerfile:	Dockerfile
Target:		final
Platforms:	linux/arm64

NAMED CONTEXT	VALUE
extra		local:extra

Started:	2026-09-29 20:19:48
Duration:	0.9s
Build Steps:	9/9 (11% cached)

Network:			none
Extra Hosts:			db=10.0.0.5
Image Resolve Mode:		local
No Cache:			true
Shm Size:			134217728
Resource Limits:		nofile=1024:2048
sharedkey:localdir:extra:	extra:7fd5c3eaae689409

BUILD ARG	VALUE
MODE		prod

LABEL	VALUE
team	web

Materials:
URI						DIGEST
pkg:docker/alpine@3.22?platform=linux%2Farm64	sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8

Attachments:
DIGEST									PLATFORM	TYPE
sha256:b8e4497445c200de5af7144d19e09fd59b2c24bee55994cbb2275d3372d3a374			application/vnd.oci.image.index.v1+json
sha256:89e1aa6d9e9389bc77be4576b9d72c4881814c9dda1bc1757b3f7bee45a29a03			https://slsa.dev/provenance/v1
sha256:4eee9339cf92435895b2777742abe064ce6cf9fb8c41bb3cacd222b3c6fb7459	linux/arm64	application/vnd.oci.image.manifest.v1+json

Print build logs: docker buildx history logs yjsm0hb21cy2shxe2kd5sa0pl
View build in Docker Desktop: docker-desktop://dashboard/build/default/default/yjsm0hb21cy2shxe2kd5sa0pl
```

Each flag has its line: `--target` is **Target**, `--platform` is **Platforms**, `--build-context` fills **NAMED CONTEXT** with `local:extra` for a local folder, `--network` is **Network**, `--add-host` is **Extra Hosts**, `--no-cache` is **No Cache**, `--shm-size 128m` is **Shm Size** in bytes (128 × 1,048,576), `--ulimit` is **Resource Limits**, and `--label` fills **LABEL**. `sharedkey:localdir:extra` is an internal option the client sent for the named context, which `inspect` prints as it is. The index's digest equals the `sha256:b8e4…` that `-q` printed: the image ID.

`--format json` gives the same record with its own keys, and a template can pick fields:

```console runnable
$ docker buildx history inspect --format json | jq -c 'keys'
["Attachments","BuildArgs","CompletedAt","Config","Context","Dockerfile","Duration","Materials","Name","NumCachedSteps","NumCompletedSteps","NumTotalSteps","Ref","StartedAt","Status"]
$ docker buildx history inspect --format json | jq '{Status, NumCompletedSteps, NumTotalSteps, NumCachedSteps, Duration}'
{
  "Status": "completed",
  "NumCompletedSteps": 7,
  "NumTotalSteps": 7,
  "NumCachedSteps": 2,
  "Duration": 219969042
}
$ docker buildx history inspect --format '{{.Name}} {{.Status}} {{.NumCachedSteps}}'
dbg completed 2
```

`Status` is lower case here, and `Duration` is in nanoseconds: 219,969,042 ns is the 0.2s of the table. Keys appear only when they have a value; the `cfg` build's JSON also has `Target`, `Platform`, `NamedContexts`, `Labels`, and a `Config` object holding `Network`, `ExtraHosts`, `NoCache`, `ShmSize`, `Ulimit` and the internal options in `RestRaw`.

### Attachments

`history inspect attachment` prints one attachment's content, chosen by `--type`, `--platform` or its digest. On the `cfg` record:

```console runnable
$ docker buildx history inspect attachment --type index | jq -c '.manifests[] | {digest: .digest[7:19], platform, type: .annotations["vnd.docker.reference.type"]}'
{"digest":"4eee9339cf92","platform":{"architecture":"arm64","os":"linux"},"type":null}
{"digest":"46e958024179","platform":{"architecture":"unknown","os":"unknown"},"type":"attestation-manifest"}
$ docker buildx history inspect attachment --type manifest | jq -c '{config: .config.digest[7:19], layers: [.layers[] | {digest: .digest[7:19], size}]}'
{"config":"f3c3d4b8c3d5","layers":[{"digest":"16fc4f52163f","size":4123084},{"digest":"4f4fb700ef54","size":32},{"digest":"11516d25ff93","size":102}]}
$ docker buildx history inspect attachment --platform linux/arm64 | jq -r .mediaType
application/vnd.oci.image.manifest.v1+json
```

The index holds the image's manifest and an attestation manifest whose platform is `unknown/unknown`. The manifest has three layers: Alpine's 4,123,084 bytes, a 32-byte empty layer from the `RUN` that changed no file, and the 102 bytes of `x.txt`.

The provenance is the SLSA document of the lesson on attestations, with every option of the request:

```console runnable
$ docker buildx history inspect attachment --type provenance | jq -c 'keys'
["buildDefinition","runDetails"]
$ docker buildx history inspect attachment --type provenance | jq '.buildDefinition.externalParameters.request.args'
{
  "add-hosts": "db=10.0.0.5",
  "build-arg:MODE": "prod",
  "context:extra": "local:extra",
  "force-network-mode": "none",
  "frontend.caps": "moby.buildkit.frontend.contexts+forward",
  "label:team": "web",
  "no-cache": "",
  "sharedkey:localdir:extra": "extra:7fd5c3eaae689409",
  "shm-size": "134217728",
  "target": "final",
  "ulimit": "nofile=1024:2048"
}
$ docker buildx history inspect attachment --type provenance | jq -c '.buildDefinition.resolvedDependencies[] | {uri, digest: .digest.sha256[0:12]}'
{"uri":"pkg:docker/alpine@3.22?platform=linux%2Farm64","digest":"5291449c3df7"}
```

`buildDefinition` and `runDetails` are the keys of SLSA provenance v1. The reference's example shows the older v0.2 shape, with `"buildType": "https://mobyproject.org/buildkit@v1"` (from the reference); a build today records v1 unless asked otherwise.

The reference lists the types `index`, `manifest`, `image`, `provenance` and `sbom` (from the reference). Two of them found nothing here, and so do a platform the build did not make, and a type that is not a name:

```console runnable
$ docker buildx history inspect attachment --type image | jq -c '{architecture, os, cmd: .config.Cmd, labels: .config.Labels, history: [.history[].created_by]}'
ERROR: no matching attachment found for ref ""
$ docker buildx history inspect attachment --type sbom 2>&1 | tail -1
ERROR: no matching attachment found for ref ""
$ docker buildx history inspect attachment --platform linux/amd64 2>&1 | tail -1
ERROR: no matching attachment found for ref ""
$ docker buildx history inspect attachment --type bogus 2>&1 | tail -1
ERROR: no matching attachment found for ref ""
```

There is no SBOM because the build did not ask for one. `image` means the image's config, and the record keeps no config among its attachments, only the three you saw. A `--type` that is not one of the five names is taken as a media type, so a typo fails the same way. `ref ""` is the reference given, none, so the latest build.

A digest must be whole:

```console runnable
$ docker buildx history inspect attachment 2>&1 | tail -1
ERROR: at least one of --type, --platform or DIGEST must be specified
$ docker buildx history inspect attachment ^0 sha256:89e1aa6d9e93… 2>&1 | head -1
ERROR: invalid digest "sha256:89e1aa6d9e93…": invalid checksum digest length
$ docker buildx history inspect attachment ^0 sha256:89e1aa6d9e9389bc77be4576b9d72c4881814c9dda1bc1757b3f7bee45a29a03 | jq -r .buildDefinition.buildType
https://github.com/moby/buildkit/blob/master/docs/attestations/slsa-definitions.md
```

### history logs

`logs` prints a record's whole log, as plain progress, however the build displayed it at the time. It is how you read a build that ran in someone else's terminal on this builder:

```console runnable
$ docker buildx history logs 3oetsekqja3vsyu9vryy44fpq 2>&1 | head -20
#1 [internal] load build definition from Dockerfile.fail
#1 transferring dockerfile: 112B done
#1 DONE 0.0s

#2 [internal] load metadata for docker.io/library/alpine:3.22
#2 DONE 0.0s

#3 [internal] load .dockerignore
#3 transferring context: 2B done
#3 DONE 0.0s

#4 [1/3] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#4 resolve docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 0.0s done
#4 CACHED

#5 [2/3] RUN echo step one
#5 0.205 step one
#5 DONE 0.2s

#6 [3/3] RUN echo about to fail && ls /nope
```

Like a build's progress, all of it goes to standard error:

```console runnable
$ docker buildx history logs 3oetsekqja3vsyu9vryy44fpq > out.log 2>err.log; wc -l < out.log; wc -l < err.log
0
28
```

So `> file` saves nothing; use `2> file`, or `> file 2>&1`. `--progress` changes the form: `rawjson` gives the JSON lines, with each step's `inputs`, the steps it depended on; `quiet` prints nothing at all (`docker buildx history logs --progress quiet 2>&1 | wc -l` counts `0`); `tty` needs a terminal:

```console runnable
$ docker buildx history logs 3oetsekqja3vsyu9vryy44fpq --progress rawjson 2>&1 | head -c 400; echo
{"vertexes":[{"digest":"sha256:c86def77d960ab094bbfaad3c6710e846964762084beed407d416995508eba74","inputs":["sha256:fffcea1d336817146740253bd5024ca74441703b7f30c4483dd711dcab43bc2a"],"name":"[2/3] RUN echo step one"},{"digest":"sha256:1252a6…
$ docker buildx history logs 3oetsekqja3vsyu9vryy44fpq --progress rawjson 2>&1 | jq -c 'select(.logs) | .logs[] | (.data | @base64d)'
"step one\n"
"about to fail\n"
"ls: /nope: No such file or directory\n"
$ docker buildx history logs --progress tty 2>&1 | tail -1
ERROR: failed to get console: provided file is not a console
$ docker buildx history logs nosuchref 2>&1 | tail -1
ERROR: no record found for ref "nosuchref"
```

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

```command
id: logs-to-file
question: Save the complete log of the build before the latest one to build.log.
accept:
  - docker buildx history logs ^1 2> build.log
  - docker buildx history logs ^1 2>build.log
  - docker buildx history logs ^1 > build.log 2>&1
  - docker buildx history logs ^1 &> build.log
pattern: '^docker buildx history logs \^1 (2> ?build\.log|> ?build\.log 2>&1|&> ?build\.log)$'
placeholder: docker buildx history logs …
```

### Where the records live, and removing them

The records live in the builder, not in your terminal, and cleaning the build cache leaves them:

```console runnable
$ docker buildx history ls --format '{{.Ref}}' | wc -l
9
$ docker builder prune -af >/dev/null; docker buildx history ls --format '{{.Ref}}' | wc -l
9
```

`docker buildx history rm` removes them, by ID, several IDs, or `--all`. Offsets, which the reference shows as `docker buildx history rm ^1 ^2` (from the reference), fail:

```console runnable
$ docker buildx history rm 3oetsekqja3vsyu9vryy44fpq; docker buildx history ls --format '{{.Ref}}' | grep -c 3oetsekqja3vsyu9vryy44fpq
0
$ docker buildx history rm ^0 ^1; docker buildx history ls --format '{{.Ref}}' | wc -l
ERROR: lease "ref_^0": not found
lease "ref_^1": not found
8
$ docker buildx history rm nosuchref; echo "exit $?"
exit 0
```

`rm` passes `^0` to BuildKit as if it were an ID, and BuildKit finds no record called that. An ID that does not exist, or no longer does, is removed without a word and exit status 0, so a typo goes unnoticed; check with `ls` afterwards. To remove all failed builds, give `rm` the IDs that `ls` finds:

```sh runnable
docker buildx history rm $(docker buildx history ls --filter status=error --format '{{.Ref}}')
```

### Exporting, importing and opening records

`export` writes records to a `.dockerbuild` file, which Docker Desktop's Builds view can import:

```console runnable
$ docker buildx history export 3oetsekqja3vsyu9vryy44fpq -o fail.dockerbuild; ls -l fail.dockerbuild | awk '{print $5, $9}'
7957 fail.dockerbuild
$ od -A d -t x1 fail.dockerbuild | head -1
0000000 1f 8b 08 00 00 00 00 00 00 ff ec 7d 7d 88 1c 5b
$ tar -tvf fail.dockerbuild 2>&1 | head -12
drwxr-xr-x 0/0         0 1970-01-01 00:00:00 blobs/
drwxr-xr-x 0/0         0 1970-01-01 00:00:00 blobs/sha256/
-r--r--r-- 0/0      3386 1970-01-01 00:00:00 blobs/sha256/2e6775c7d6ea9e4842adfec7518f8946367455a10011a0de676e3b77040867d5
-r--r--r-- 0/0     84016 1970-01-01 00:00:00 blobs/sha256/46183ac951d0e11506e983c0e76ffa4b6f357dae64e3edd31629e9686fdd8fc6
-r--r--r-- 0/0       849 1970-01-01 00:00:00 blobs/sha256/7a03c9c3ae467c857dec719d977116f2c1b0aaa634527439b5edf3a36070d81b
-r--r--r-- 0/0      1579 1970-01-01 00:00:00 blobs/sha256/9af8f065dbbf4902d6f9ce9c99c44f4eef7288552ffed376103e7960e83428bd
-r--r--r-- 0/0      3589 1970-01-01 00:00:00 blobs/sha256/cf6d7c2abc82082e34b7145697f508bf99afba713ee82ba129ec20cfb477051c
-rw-r--r-- 0/0       240 1970-01-01 00:00:00 index.json
-r--r--r-- 0/0        30 1970-01-01 00:00:00 oci-layout
```

`1f 8b` are the first bytes of every gzip file, and inside is an OCI layout, the same format as an image exported with `type=oci`. Its one manifest describes a history record, not an image:

```console runnable
$ mkdir -p x && tar -xf fail.dockerbuild -C x && cat x/oci-layout; echo; jq -c '.manifests[] | {mediaType, size, annotations}' x/index.json
{"imageLayoutVersion":"1.0.0"}
{"mediaType":"application/vnd.oci.image.manifest.v1+json","size":849,"annotations":null}
$ jq -c '{mediaType, artifactType, config: .config.mediaType, layers: [.layers[] | {mediaType, size}]}' x/blobs/sha256/7a03c9c3ae467c857dec719d977116f2c1b0aaa634527439b5edf3a36070d81b
{"mediaType":"application/vnd.oci.image.manifest.v1+json","artifactType":null,"config":"application/vnd.buildkit.historyrecord.v0","layers":[{"mediaType":"application/vnd.buildkit.otlp.json.v0","size":84016},{"mediaType":"application/vnd.buildkit.status.v0","size":3386},{"mediaType":"application/vnd…
```

The config is the record itself (`historyrecord`), and the layers are the build's OpenTelemetry trace (`otlp.json`, the largest at 84,016 bytes), its progress log (`status`), and, for a failed build, its error as a Google RPC status. Several IDs, or `--all`, go into one file; the index then points at a nested index with one manifest per record, each annotated with its build ID in `vnd.buildkit.history.reference`:

```console runnable
$ docker buildx history export --all -o all.dockerbuild; ls -l all.dockerbuild | awk '{print $5, $9}'
72353 all.dockerbuild
```

#### The trace that is not there yet

That `otlp.json.v0` layer is not always in the file. A record is still being written as the build
finishes, and an export taken in the same breath leaves the trace out of it. `--finalize` - "Ensure
build records are finalized before exporting" - is what waits for it. Both of these ran
immediately after the same build, with nothing in between:

```console runnable
$ docker buildx history export ^0 -o plain.dockerbuild; stat -c %s plain.dockerbuild
5633
$ docker buildx history export --finalize ^0 -o fin.dockerbuild; stat -c %s fin.dockerbuild
9938
```

Unpacking each and listing its manifest's layers says where the difference is:

```console
plain:    [{"t":"status.v0","size":4315},{"t":"application/vnd.in-toto+json","size":17174},{"t":"application/json","size":855}]
finalize: [{"t":"otlp.json.v0","size":86474},{"t":"status.v0","size":4315},{"t":"application/vnd.in-toto+json","size":17174},{"t":"application/json","size":855}]
```

The progress log, the provenance attestation and the config are in both, at identical sizes. The
86,474-byte OpenTelemetry trace is in the finalized one only - 4,305 bytes of the gzipped file,
since that much repetitive JSON compresses hard. It is also the layer every timing in *history
trace* below is read out of, so the unfinalized export is the one that opens fine and has no
timings in it.

Finalizing changes the **record**, not the export, and it sticks. A third export of the same
record, passing no flag at all, now matches the finalized file byte for byte:

```console runnable
$ docker buildx history export ^0 -o after.dockerbuild; stat -c %s after.dockerbuild
9938
$ cmp -s fin.dockerbuild after.dockerbuild && echo identical
identical
$ cmp -s plain.dockerbuild after.dockerbuild && echo identical || echo different
different
```

On a record that is already finalized the flag is a no-op - `history inspect` reads identically
before and after - and it combines with `--all` (212,824 bytes here). An unknown reference fails
the way every other `history` command does:

```console runnable
$ docker buildx history export --finalize nosuchref -o /dev/null
ERROR: no record found for ref "nosuchref"
```

The export at the top of this section carried its `otlp.json.v0` layer with no flag at all, so a
record does arrive at that state by itself. `--finalize` is for not racing it: pass it whenever the
export runs in the same script as the build, which in practice means CI.

Without `-o`, `export` writes to standard output, but not to a terminal:

```console runnable
$ docker buildx history export ^0
ERROR: refusing to write to console, use --output to specify a file
$ docker buildx history export ^0 > last.dockerbuild; ls -l last.dockerbuild | awk '{print $5}'
11671
```

`import` and `open` are for Docker Desktop, and fail without it, as on this Linux machine:

```console runnable
$ docker buildx history import --file fail.dockerbuild 2>&1 | tail -1
ERROR: failed to send request, check if Docker Desktop is running: Post "http://docker-desktop/upload": dial unix /home/learner/.docker/desktop/docker-desktop-build.sock: connect: no such file or directory
$ docker buildx history open 3oetsekqja3vsyu9vryy44fpq 2>&1 | tail -2
ERROR: exec: "xdg-open,x-www-browser,www-browser": executable file not found in $PATH
```

`import` uploads the file to Desktop through its build socket. `open` opens the `docker-desktop://` link that `inspect` prints, which needs a browser or the Desktop app to handle it.

## Traces

Each record also holds the build's trace: timed spans for every step and every call between buildx and BuildKit. `history trace` shows it.

### history trace

When standard output is not a terminal, `trace` prints the trace as JSON, in the format Jaeger's API uses:

```console runnable
$ docker buildx history trace | jq -c '.data[0] | {traceID, spans: (.spans | length), services: ([.processes[].serviceName] | unique)}'
{"traceID":"3cd0e2bf523b40665d3a06f41d0799cb","spans":48,"services":["buildx","dockerd"]}
$ docker buildx history trace | jq -r '.data[0].spans | sort_by(-.duration) | .[0:12][] | "\(.duration)us \(.operationName)"'
1224114us build .
1093250us build
1091486us moby.buildkit.v1.Control/Solve
1090873us moby.buildkit.v1.Control/Solve
999301us moby.buildkit.v1.Control/Status
998553us moby.buildkit.v1.Control/Status
325054us [2/3] RUN echo "step one says hi"
216474us [3/3] RUN for i in 1 2 3; do echo "line $i"; done
205778us exporting to image
162334us moby.buildkit.v1.frontend.LLBBridge/Solve
161865us moby.buildkit.v1.frontend.LLBBridge/Solve
89985us create history record
```

48 spans came from two services: `buildx`, the client, and `dockerd`, where the default builder's BuildKit runs. Durations are in microseconds: the whole `build .` took 1.22 seconds, the first `RUN` 0.33 of them. Each gRPC call appears twice, once as the client's span and once as the server's, which is why `Control/Solve` has two lines.

In a terminal, `trace` serves a Jaeger UI instead, on `--addr` (by default `127.0.0.1:0`, a free port), and tries to open a browser:

```console runnable
$ docker buildx history trace --addr 127.0.0.1:16686
Trace available at http://127.0.0.1:16686/trace/3cd0e2bf523b40665d3a06f41d0799cb
```

The server answers like Jaeger: its page's title is `Jaeger UI`, and `/api/traces/3cd0e2bf523b40665d3a06f41d0799cb` returns the same 48 spans. It runs until Ctrl-C. `--compare` loads a second record and opens Jaeger's comparison view, with the other build first:

```console runnable
$ docker buildx history trace --addr 127.0.0.1:16687 --compare ^1
Trace available at http://127.0.0.1:16687/trace/79af5793a7b8993049fd05cd941c28a6...3cd0e2bf523b40665d3a06f41d0799cb
```

`--compare` always serves the UI, even when standard output is not a terminal (from the source). Only completed builds have traces; a running one fails with `build … is not completed, only completed builds can be traced` (from the source).

### Sending traces to Jaeger

A builder can also send its traces, as they happen, to a tracing server. The OpenTelemetry page of the docs uses Jaeger (from the docs):

```console
$ docker run -d --name jaeger -p "6831:6831/udp" -p "16686:16686" --restart unless-stopped jaegertracing/all-in-one
```

```console runnable
$ docker buildx create --use \
  --name mybuilder \
  --driver docker-container \
  --driver-opt "network=host" \
  --driver-opt "env.JAEGER_TRACE=localhost:6831"
```

`env.JAEGER_TRACE` sets that variable in the BuildKit container, and `network=host` lets it reach Jaeger's published port on `localhost`. Run as written today, it collects nothing. After `docker buildx inspect --bootstrap` and a build on `mybuilder`, Jaeger knows only itself:

```console runnable
$ curl -s localhost:16686/api/services | jq -c .
{"data":["jaeger-all-in-one"],"total":1,"limit":0,"offset":0,"errors":null}
$ docker exec buildx_buildkit_mybuilder0 env | grep -i -e jaeger -e otel
JAEGER_TRACE=localhost:6831
$ docker exec jaeger /go/bin/all-in-one-linux version 2>&1 | tail -1
{"gitCommit":"63b27e1810a710ac54dc4522da0538e540bdc545","gitVersion":"v1.76.0","buildDate":"2025-12-03T16:07:08Z"}
$ docker image inspect jaegertracing/all-in-one --format "{{.Config.ExposedPorts}}"
map[14250/tcp:{} 14268/tcp:{} 16686/tcp:{} 4317/tcp:{} 4318/tcp:{} 9411/tcp:{}]
```

BuildKit reads `JAEGER_TRACE` in one of two ways (from the source):

```go
// JAEGER_TRACE is not env defined by opentelemetry spec but buildkit backward compatibility
if v := os.Getenv("JAEGER_TRACE"); v != "" {
    if strings.HasPrefix(v, "http://") || strings.HasPrefix(v, "https://") {
        isEndpoint = true
        endpoint = v
    } else {
        h, p, err := net.SplitHostPort(v)
```

A `host:port` sends spans over UDP to a Jaeger agent on that port; a URL sends them over HTTP to a Jaeger collector. The current `all-in-one` image, Jaeger 1.76, has no agent: 6831/udp is not among its ports, so the UDP packets reach no one, and no error says so. Its own log says why the old ports are going (from the log): `You are currently running a v1 version of Jaeger, which is deprecated and will reach end-of-life on December 31st, 2025.`

Two settings work with it. The collector's HTTP endpoint on port 14268, or BuildKit's standard OpenTelemetry exporter, OTLP, on port 4317:

```console runnable
$ docker run -d --name jaeger -p "6831:6831/udp" -p "16686:16686" -p "14268:14268" -p "4317:4317" jaegertracing/all-in-one >/dev/null
$ docker buildx create --name jhttp --driver docker-container --driver-opt network=host --driver-opt "env.JAEGER_TRACE=http://localhost:14268/api/traces" --bootstrap 2>&1 | tail -1
jhttp
$ docker buildx create --name jotlp --driver docker-container --driver-opt network=host --driver-opt "env.OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317" --bootstrap 2>&1 | tail -1
jotlp
$ docker buildx build --builder jhttp --no-cache . 2>&1 | grep -c DONE
6
$ docker buildx build --builder jotlp --no-cache . 2>&1 | grep -c DONE
6
$ curl -s localhost:16686/api/services | jq -c .data
["buildctl","buildkitd","buildx"]
$ curl -s 'localhost:16686/api/traces?service=buildx&limit=20' | jq -c '.data[] | {traceID, spans: (.spans|length), services: ([.processes[].serviceName]|unique)}'
{"traceID":"5102c66971d02ab77939d0155d0fa293","spans":79,"services":["buildkitd","buildx"]}
{"traceID":"63ec66547d1608becba536050a5bfdb0","spans":79,"services":["buildkitd","buildx"]}
```

- **`buildkitd`** is BuildKit in the builder container.
- **`buildx`** is the client. It had no tracing settings of its own here; its spans went to BuildKit with the build, and BuildKit exported them with its own, so each build is one trace of 79 spans from both.
- **`buildctl`** is BuildKit's own client inside the container. Buildx runs `buildctl debug workers` there to check that the builder is up, and reaches BuildKit through `buildctl dial-stdio` (from the source).

`OTEL_EXPORTER_OTLP_ENDPOINT` is the standard OpenTelemetry variable; BuildKit also reads `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT`, `OTEL_TRACES_EXPORTER` and the protocol variables, and with no protocol set it uses gRPC (from the source). The longest spans of one of those traces:

```console runnable
$ curl -s 'localhost:16686/api/traces?service=buildx&limit=1' | jq -r '.data[0] as $t | $t.spans | sort_by(-.duration) | .[:8][] | "\(.duration)us \($t.processes[.processID].serviceName) \(.operationName)"' | cut -c1-110
3700257us buildx build .
3599071us buildx build
3597758us buildx moby.buildkit.v1.Control/Session
3596379us buildkitd moby.buildkit.v1.Control/Session
3595068us buildx moby.buildkit.v1.Control/Solve
3593899us buildkitd moby.buildkit.v1.Control/Solve
3533481us buildx moby.buildkit.v1.Control/Status
3532039us buildkitd moby.buildkit.v1.Control/Status
```

The docs' Jaeger container restarts with Docker unless stopped. When you are done, remove it and the builders: `docker rm -f jaeger` and `docker buildx rm jhttp jotlp`.

```quiz
id: jaeger-udp
question: "You follow the docs: Jaeger `all-in-one` with `-p 6831:6831/udp`, and a builder with `env.JAEGER_TRACE=localhost:6831`. Builds work, but Jaeger lists no `buildkitd` service. Why, and what fixes it?"
options:
  - text: "Current all-in-one images have no UDP agent on 6831; point JAEGER_TRACE at http://localhost:14268/api/traces, or set OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 and publish that port"
    correct: true
  - text: "Traces are only sent with --progress=rawjson"
    why: "The progress mode changes what the client prints, not what BuildKit exports."
  - text: "JAEGER_TRACE must be set on the client, not with --driver-opt"
    why: "BuildKit reads it inside its container, which env.JAEGER_TRACE sets."
  - text: "The docker driver is needed for traces"
    why: "The docs use a docker-container builder precisely so its environment can be set."
explain: "A host:port value sends UDP to an agent, and Jaeger 1.76's image listens on 14268, 4317 and 4318 instead. Nothing reports the lost packets."
```

## The metadata file

`--metadata-file` writes what the build produced to a JSON file, for the next step of a pipeline:

```console runnable
$ docker build -q -t dbg:md --metadata-file md.json . >/dev/null 2>&1; jq -c keys md.json
["buildx.build.provenance","buildx.build.ref","containerimage.descriptor","containerimage.digest","image.name"]
$ jq 'del(."buildx.build.provenance")' md.json
{
  "buildx.build.ref": "default/default/sa6xxleco75utn3jsffmxd8ga",
  "containerimage.descriptor": {
    "mediaType": "application/vnd.oci.image.index.v1+json",
    "digest": "sha256:43b157c95ba108db145bec3bac4ae58fc452516d34e0d0dc5e023526c105ea3c",
    "size": 855
  },
  "containerimage.digest": "sha256:43b157c95ba108db145bec3bac4ae58fc452516d34e0d0dc5e023526c105ea3c",
  "image.name": "docker.io/library/dbg:md"
}
```

- **`buildx.build.ref`** is the build's full reference, `builder/node/ID`; the last part is the ID that `docker buildx history` knows.
- **`containerimage.digest`** is the image's digest, what you deploy or sign instead of a tag that can move. Here it is an index's, which is also the image ID in the containerd image store.
- **`containerimage.descriptor`** describes that same object: its media type, digest and size in bytes.
- **`image.name`** is the full name of each tag. With `-t dbg:a -t dbg:b` it is one string, `docker.io/library/dbg:a,docker.io/library/dbg:b`.

Other outputs write other keys. With `-o type=local,dest=outdir`, there is no image, and the file holds only `buildx.build.provenance` and `buildx.build.ref`. A failed build writes no file at all:

```console runnable
$ rm -f fail.json; docker build -q -f Dockerfile.fail --metadata-file fail.json . >/dev/null 2>&1; echo "exit $?"; ls fail.json 2>&1
exit 1
ls: fail.json: No such file or directory
```

A `--call` writes its answer instead of an image's:

```console runnable
$ docker build -q --metadata-file outline.json --call=outline . >/dev/null 2>&1; jq -r ".version, .\"result.txt\"" outline.json; jq -c ".\"result.json\" | fromjson? // . | keys" outline.json
1.0.0

["sources"]
```

The keys are `version`, `result.txt` and `result.json`. For the three-line Dockerfile, which has no arguments and no secrets, `result.txt` is empty and `result.json` holds only `sources`: a list with the Dockerfile's text in base64, `RlJPTSBhbHBpbmU6My4yMgpS…`, which decodes to `FROM alpine:3.22` and the rest.

### The provenance summary

`buildx.build.provenance` is a summary of the build's provenance:

```console runnable
$ jq '."buildx.build.provenance"' md.json | head -60
{
  "builder": {
    "id": ""
  },
  "buildType": "https://mobyproject.org/buildkit@v1",
  "materials": [
    {
      "uri": "pkg:docker/alpine@3.22?platform=linux%2Farm64",
      "digest": {
        "sha256": "5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8"
      }
    }
  ],
  "invocation": {
    "configSource": {
      "entryPoint": "Dockerfile"
    },
    "parameters": {
      "frontend": "dockerfile.v0",
      "locals": [
        {
          "name": "context"
        },
        {
          "name": "dockerfile"
        }
      ],
      "compatibilityVersion": 30
    },
    "environment": {
      "dockerfileVersion": "1.27.0",
      "platform": "linux/arm64"
    }
  }
}
```

Unlike the attestation, the summary uses the SLSA v0.2 shape: `materials` are the base images by digest, `invocation.configSource.entryPoint` the Dockerfile, `parameters` the frontend and the local folders it read, and `environment` the Dockerfile frontend's version and the platform. `BUILDX_METADATA_PROVENANCE` changes it:

```console runnable
$ BUILDX_METADATA_PROVENANCE=max docker build -q -t dbg:md --metadata-file max.json . >/dev/null 2>&1; jq -c ".\"buildx.build.provenance\" | keys" max.json
["buildConfig","buildType","builder","invocation","materials","metadata"]
$ wc -c md.json max.json
     1216 md.json
    10976 max.json
    12192 total
$ BUILDX_METADATA_PROVENANCE=disabled docker build -q -t dbg:md --metadata-file off.json . >/dev/null 2>&1; jq -c keys off.json
["buildx.build.ref","containerimage.descriptor","containerimage.digest","image.name"]
```

`max` adds `buildConfig`, the build's whole low-level definition (`llbDefinition`, with `digestMapping`), and `metadata`: `buildInvocationID`, `buildStartedOn` and `buildFinishedOn`, `completeness` (`{"parameters":true,"environment":true,"materials":false}` here), `reproducible` (`false`), and the line of the Dockerfile behind each step. It is nine times larger. `disabled` leaves the key out.

### Warnings

`BUILDX_METADATA_WARNINGS=1` adds the build's check warnings. This Dockerfile has two:

```dockerfile
FROM alpine:3.22 as base
ENV key=val
RUN echo hi
```

```console runnable
$ BUILDX_METADATA_WARNINGS=1 docker build -q -f Dockerfile.warn --metadata-file warn.json . >/dev/null 2>&1; jq -c keys warn.json
["buildx.build.provenance","buildx.build.ref","buildx.build.warnings","containerimage.descriptor","containerimage.digest","image.name"]
$ jq ".\"buildx.build.warnings\"[0]" warn.json
{
  "vertex": "sha256:0ded82c344d06f4f05ea889555b716a265113d1f04f32cfa818ab744af7d9772",
  "level": 1,
  "short": "RnJvbUFzQ2FzaW5nOiAnYXMnIGFuZCAnRlJPTScga2V5d29yZHMnIGNhc2luZyBkbyBub3QgbWF0Y2ggKGxpbmUgMSk=",
  "detail": [
    "VGhlICdhcycga2V5d29yZCBzaG91bGQgbWF0Y2ggdGhlIGNhc2Ugb2YgdGhlICdmcm9tJyBrZXl3b3Jk"
  ],
  "url": "https://docs.docker.com/go/dockerfile/rule/from-as-casing/",
  "sourceInfo": {
    "filename": "Dockerfile.warn",
    "data": "RlJPTSBhbHBpbmU6My4yMiBhcyBiYXNlCkVOViBrZXk9dmFsClJVTiBlY2hvIGhpCg==",
    "language": "Dockerfile"
  },
  "range": [
    {
      "start": {
        "line": 1
      },
      "end": {
        "line": 1
      }
    }
  ]
}
$ jq -r '."buildx.build.warnings"[] | (.short | @base64d)' warn.json
FromAsCasing: 'as' and 'FROM' keywords' casing do not match (line 1)
SecretsUsedInArgOrEnv: Do not use ARG or ENV instructions for sensitive data (ENV "key") (line 2)
```

`short`, `detail` and the Dockerfile in `sourceInfo.data` are base64; `url` is the rule's page and `range` its lines. Without the variable, the same build writes no `buildx.build.warnings` key.

```quiz
id: metadata-failed
question: "A CI step runs `docker build --metadata-file build.json .` and the next step reads the digest from `build.json`. The build fails. What does the next step find?"
options:
  - text: "No build.json at all, or the one a previous run left behind"
    correct: true
  - text: "A build.json with an error key"
    why: "Buildx writes the file only after a build succeeds."
  - text: "A build.json whose digest is empty"
    why: "No file is written, not an empty one."
  - text: "The digest of the last cached step"
    why: "There is no result to describe."
explain: "Delete the file before the build, or stop the pipeline when the build fails, so a stale file is never read as this run's result."
```

## When a step fails: buildx debug

A failed `RUN` leaves no container to look into. `docker buildx debug` runs the build and, when a step fails, opens a shell in that step's filesystem, as the failed command left it. It is experimental and hidden until `BUILDX_EXPERIMENTAL=1` is set:

```console runnable
$ docker buildx --help | grep -e debug -e dap
  -D, --debug            Enable debug logging
  dap         Start debug adapter protocol compatible debugger
$ BUILDX_EXPERIMENTAL=1 docker buildx --help | grep -e debug -e dap
  -D, --debug            Enable debug logging
  dap         Start debug adapter protocol compatible debugger
  debug       Start debugger (EXPERIMENTAL)
$ docker buildx debug build -f Dockerfile.partial .
unknown shorthand flag: 'f' in -f

Usage:  docker buildx

Run 'docker buildx --help' for more information
```

Without the variable, `debug` is not a command, so `-f` lands on `docker buildx` itself. `-D, --debug` is a different thing: the global flag for debug logging. `dap`, the editor's way in, needs no variable.

### A session

This Dockerfile's last step writes a file, then fails:

```dockerfile
FROM alpine:3.22
RUN echo base > /base
RUN echo partial > /partial && false
```

`debug` takes its own options first, then `build` and the usual build options. The shell opens after the error:

```console runnable
$ export BUILDX_EXPERIMENTAL=1
$ docker buildx debug --on=error build --progress=plain -f Dockerfile.partial .
#0 building with "default" instance using docker driver
…
#5 [2/3] RUN echo base > /base
#5 DONE 0.2s

#6 [3/3] RUN echo partial > /partial && false
#6 ERROR: process "/bin/sh -c echo partial > /partial && false" did not complete successfully: exit code: 1
------
 > [3/3] RUN echo partial > /partial && false:
------
Dockerfile.partial:3
--------------------
   1 |     FROM alpine:3.22
   2 |     RUN echo base > /base
   3 | >>> RUN echo partial > /partial && false
   4 |     
--------------------
ERROR: process "/bin/sh -c echo partial > /partial && false" did not complete successfully: exit code: 1
Launching interactive container. Press Ctrl-a-c to switch to monitor console
Interactive container was restarted with process "v24q70ny5nbvyan8cucxroxlg". Press Ctrl-a-c to switch to the new container
/ # cat /partial /base
partial
base
/ # touch /mine && ls /mine
/mine
```

`/partial` is there: the shell sees the files as the failed command left them, including what it wrote before it failed. `--on=error` is the default, so it can be left out.

### The monitor

**Ctrl-a**, then **c**, switches between the shell and buildx's monitor, whose prompt is `(buildx)`. `help` lists its commands:

```console
/ # Switched IO
(buildx) help
Available commands are:
  attach	attach to a process in the container
  exec		execute a process in the interactive container
  exit		exits monitor
  help		shows this message. Optionally pass a command name as an argument to print the detailed usage.
  ps		list processes invoked by "exec". Use "attach" to attach IO to that process
  reload	reloads the context and build it
  rollback	re-runs the interactive container with the step's rootfs contents
(buildx) help rollback
re-runs the interactive container with the step's rootfs contents

Usage:
  rollback [FLAGS] [COMMAND] [ARG...]

Flags:
  --init Run the container with the initial rootfs of that step.

COMMAND and ARG... will be executed in the container.
```

A second session shows each one. `exec` starts another process next to the shell; its output appears, and the monitor comes back when it exits:

```console
(buildx) exec cat /partial
Process "zk5o4aa383pbb241tkqvk6kjp" started. Press Ctrl-a-c to switch to that process.
(buildx) Switched IO
partial
Switched IO
(buildx) ps
PID				CURRENT_SESSION	COMMAND
m3vi9k1yhvmz1qk21hhd76o17	false		[sh]
```

`ps` lists the processes still running: the first shell, `[sh]`, which is not the one your keys go to now (`CURRENT_SESSION false`). `attach` with its PID switches to it. `exec` with nothing to run fails with `exec: command must be passed`.

`rollback` throws the shell away and starts a new one on the files the failed command left, so your own changes go:

```console
(buildx) rollback
Interactive container was restarted with process "9e7bj4peiaci5leut9p5gss3h". Press Ctrl-a-c to switch to the new container
Switched IO
/ # ls /mine /partial
ls: /mine: No such file or directory
/partial
```

`rollback --init` goes further back, to the files the step started from, before its command ran:

```console
/ # Switched IO
(buildx) rollback --init
Interactive container was restarted with process "s0z2y2p0kwvrgft38rh6omoqx". Press Ctrl-a-c to switch to the new container
(buildx) Switched IO
/ # ls /partial /base
ls: /partial: No such file or directory
/base
```

That is where you run the step's command by hand, one piece at a time, to see which piece fails. `rollback` also takes a command to run instead of the shell:

```console
(buildx) rollback cat /etc/alpine-release
Interactive container was restarted with process "h6e5jldgnihy4k1a2ka9vcnsi". Press Ctrl-a-c to switch to the new container
(buildx) Switched IO
3.22.6
Switched IO
(buildx) ps
PID	CURRENT_SESSION	COMMAND
(buildx) exit
Dockerfile.partial:3
…
ERROR: failed to build: failed to solve: process "/bin/sh -c echo partial > /partial && false" did not complete successfully: exit code: 1
```

Each rollback replaced the process before it, so `ps` is empty. `exit` in the monitor ends the session, and the build ends with its original error. Typing `exit` in the shell instead ends only the shell and leaves you in the monitor.

```diagram debug-rollback
The shell starts on the files the failed command left. rollback returns to them, rollback --init to the files before the command.
```

`reload` builds again, after you fix the Dockerfile in another terminal. Here the fix removed `&& false`, and the build succeeded, so the session ended with the image ID of `--progress=quiet`:

```console
(buildx) reload
sha256:38dc974030babfd084faf31114a05db5583addf1913a8d06a2d37896b2392bad
```

### --on and --invoke

`--on=always` opens the shell at the end of a successful build too, on the final image. For this Dockerfile:

```dockerfile
FROM alpine:3.22
ENV GREETING=hello
WORKDIR /srv
RUN echo done > /done
```

```console runnable
$ docker buildx debug --on=always build --progress=quiet -f Dockerfile.ok .
Launching interactive container. Press Ctrl-a-c to switch to monitor console
Interactive container was restarted with process "cdhjbn9aql5i7o3g5cbxwp822". Press Ctrl-a-c to switch to the new container
/ # pwd; echo $GREETING; cat /done
/
hello
done
/ # exit
Switched IO
(buildx) Process isn't attached (previous "exec" exited?). Use "attach" for attaching or "rollback" or "exec" for running new one.
(buildx) exit
sha256:1b78de717abf9656d2b5de4e4befbe2e9437a68ccf27bdabd229f08f6a8a881b
```

The image's `ENV` is set, but the shell starts in `/`, not in the `WORKDIR /srv`. After the shell exits, the monitor has nothing to switch to, and `exit` there ends the session with the image ID.

`--invoke` runs something other than a shell. A single word is the command:

```console runnable
$ docker buildx debug --on=always --invoke env build --progress=quiet -f Dockerfile.ok .
Launching interactive container. Press Ctrl-a-c to switch to monitor console
Interactive container was restarted with process "fpj6crv8h8nk8ynjmg7pncvno". Press Ctrl-a-c to switch to the new container
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
GREETING=hello
TERM=xterm
HOME=/root
Switched IO
…
```

Anything longer is a comma-separated list of `key=value` fields (from the source): `entrypoint`, `args`, `env`, `user`, `cwd` and `tty`. `args`, `entrypoint` and `env` can repeat, or take a JSON array:

```console runnable
$ docker buildx debug --on=always --invoke 'entrypoint=cat,args=/etc/alpine-release' build --progress=quiet -f Dockerfile.ok .
…
3.22.6
…
$ docker buildx debug --on=always --invoke 'entrypoint=sh,args=-c,args=pwd' build --progress=quiet -f Dockerfile.ok .
…
/srv
…
$ docker buildx debug --on=always --invoke 'entrypoint=sh,"args=[""-c"",""id -un; pwd""]",user=nobody,cwd=/tmp' build --progress=quiet -f Dockerfile.ok .
…
nobody
/tmp
…
$ docker buildx debug --invoke bogus=1 build -f Dockerfile.ok .
ERROR: unknown key "bogus"
```

- A command with spaces is not split: `--invoke "cat /partial"` looks for a program called `cat /partial`, and the container fails to start with `runc run failed: unable to start container process: error during container init: exec: "cat /partial": stat cat /partial: no such file or directory`, then `ERROR: invoke: exit code: 1`.
- The `key=value` form starts in the image's `WORKDIR`, `/srv`, unless `cwd=` says otherwise, unlike the default shell.
- A JSON array has commas, so the whole field goes in double quotes, with the quotes inside doubled, as in CSV.

`--on` decides when any of this happens, and has two traps (from the source):

- `--invoke` alone keeps the default `--on=error`: `docker buildx debug --invoke env build .` on a build that succeeds opens nothing and just prints the image ID.
- A value that is neither `always` nor `error` is not an error. `--on=bogus` acts as `error` without `--invoke`, and as `always` with it.

### It needs a terminal

The monitor reads your keys from a terminal. Without one, as in CI, a failing build crashes it:

```console runnable
$ docker buildx debug build --progress=quiet -f Dockerfile.partial . < /dev/null > panic.out 2>&1; echo "exit $?"
exit 2
$ grep -v '^\s' panic.out | head -12
Dockerfile.partial:3
--------------------
--------------------
ERROR: process "/bin/sh -c echo partial > /partial && false" did not complete successfully: exit code: 1
panic: provided file is not a console

goroutine 139 [running]:
github.com/containerd/console.Current()
github.com/docker/buildx/monitor.(*Monitor).Run(0x1a87337914c0, {0x244c540, 0x1a8733b475f0}, 0x1a8733aec0c0)
…
```

`grep -v '^\s'` drops the indented lines: the Dockerfile's lines between the dashes and the file paths of the stack trace. Exit status 2 is Go's for a panic, not the build's 1.

So `buildx debug` is for you at a terminal, and CI keeps `docker build` with `history logs`. Without it, the older way still works too: build the stage up to the step before the failing one with `--target`, then `docker run -it` that image and run the command by hand.

```quiz
id: rollback-init
question: "In a `buildx debug` session, you want to run the failed step's command again by hand, on the files the step started from. What do you type in the monitor?"
options:
  - text: "rollback --init"
    correct: true
  - text: "rollback"
    why: "rollback restarts on the files the failed command left, with its partial output."
  - text: "reload"
    why: "reload builds the whole Dockerfile again."
  - text: "exec sh"
    why: "exec starts another process in the same, already changed container."
explain: "--init starts the shell on the step's initial filesystem, before its command ran."
```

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

## From an editor: buildx dap

Editors talk to debuggers through the Debug Adapter Protocol (DAP), JSON messages over standard input and output, each after a `Content-Length` header. `docker buildx dap build` is the same debugger speaking it, for an editor extension to start. The reference lists what the editor's launch request can set (from the reference):

| Launch argument | Default | Meaning |
| --- | --- | --- |
| `dockerfile` | `Dockerfile` | the Dockerfile to build |
| `contextPath` | `.` | the build context |
| `target` | | the stage to build |
| `stopOnEntry` | `false` | stop before the first instruction |

A small client sent the requests below to `docker buildx dap build` in the folder of `Dockerfile.partial`, and printed each reply. `>>>` is a request, `<<<` a response or an event, and the build's `output` events are left out:

```console
>>> initialize {"clientID": "lab", "adapterID": "dockerfile", "linesStartAt1": true, "columnsStartAt1": true}
<<< response initialize success=True {"supportsConfigurationDoneRequest": true}
>>> launch {"dockerfile": "Dockerfile.partial", "contextPath": ".", "stopOnEntry": false}
<<< event initialized {}
<<< response launch success=True {}
>>> configurationDone {}
<<< response configurationDone success=True {}
<<< event thread {"reason": "started", "threadId": 1}
<<< event loadedSource {"reason": "new", "source": {"name": "Dockerfile.partial", "path": "/home/learner/lab/dbg/Dockerfile.partial"}}
<<< event stopped {"reason": "exception", "description": "Encountered an error during result evaluation", "threadId": 1}
>>> threads {}
<<< response threads success=True {"threads": [{"id": 1, "name": "default"}]}
>>> stackTrace {"threadId": 1}
<<< response stackTrace success=True {"stackFrames": [{"id": 1, "name": "[3/3] RUN echo partial > /partial && false", "source": {"name": "Dockerfile.partial", "path": "/home/learner/lab/dbg/Dockerfile.partial"}, "line": 3, "column": 0, "endLine": 3}]}
>>> scopes {"frameId": 1}
<<< response scopes success=True {"scopes": [{"name": "Arguments", "presentationHint": "arguments", "variablesReference": 16777217, "expensive": false}, {"name": "File Explorer", "presentationHint": "locals", "variablesReference": 16777218, "expensive": true}]}
```

- **initialize** tells the adapter about the client; the adapter answers that it supports `configurationDone`.
- **launch** passes the launch arguments; the build starts, and the adapter sends `initialized` when it is ready for breakpoints. **configurationDone** says the client has sent them.
- Each line of the build's progress arrives as an **`output` event**, the lines of plain progress: `{"category": "stdout", "output": "#6 [3/3] RUN echo partial > /partial && false\n"}`.
- **stopped** with the reason `exception` is the failure. An editor now highlights the failed line.
- **stackTrace** says where: the frame is the failed step, `[3/3] RUN …`, at line 3 of `Dockerfile.partial`.
- **scopes** offers two sets of variables: the step's **Arguments** and a **File Explorer** of its filesystem.

The variables are the step's settings and its files, as the failed command left them:

```console
>>> variables {"variablesReference": 16777217}
<<< response variables success=True {"variables": [{"name": "platform", "value": "linux/arm64", "variablesReference": 16777219}, {"name": "exec", "value": "/bin/sh -c echo partial > /partial && false", "variablesReference": 16777220}]}
>>> variables {"variablesReference": 16777218}
<<< response variables success=True {"variables": [{"name": "/", "value": "", "variablesReference": 16777221}]}
>>> variables {"variablesReference": 16777221}
<<< response variables success=True names=["base", "bin/", "dev/", "etc/", "home/", "lib/", "media/", "mnt/", "opt/", "partial", "proc/", "root/", "run/", "sbin/", "srv/", "sys/", "tmp/", "usr/", "var/"]
    {"name": "partial", "value": "-rw-r--r-- 0:0 Sep 29 20:35:36 2026", "variablesReference": 16777231}
>>> variables {"variablesReference": 16777231}
<<< response variables success=True {"variables": [{"name": "data", "value": "partial\n", "variablesReference": 0}, {"name": "mode", "value": "-rw-r--r--", "variablesReference": 0}, {"name": "uid", "value": "0", "variablesReference": 0}, {"name": "gid", "value": "0", "variablesReference": 0}, {"name": "mtime", "value": "Sep 29 20:35:36 2026", "variablesReference": 0}]}
```

A folder's children are its entries, directories with a trailing `/`; a file's children are its `data`, `mode`, owner and time. `partial` holds `partial\n`, as in the shell.

A shell comes from the debug console, an `evaluate` request in the `repl` context with the expression `exec`. It needs a client that can open a terminal for it:

```console
>>> evaluate {"expression": "exec", "context": "repl"}
<<< response evaluate success=False {} message=cannot exec without runInTerminal client capability
>>> evaluate {"expression": "ls /", "context": "watch"}
<<< response evaluate success=False {} message=unsupported evaluate context: watch
>>> disconnect {"terminateDebuggee": true}
<<< response disconnect success=True {}
```

An editor that announces `supportsRunInTerminalRequest` in `initialize` gets a terminal attached to the step instead of the error. `disconnect` ends the session; the build then ends as canceled, with `ERROR: failed to build: failed to run Build function: context canceled` on standard error.

With `"stopOnEntry": true`, the build stops before its first instruction, and `next` moves one step at a time:

```console
<<< event stopped {"reason": "step", "threadId": 1}
>>> stackTrace {"threadId": 1}
<<< response stackTrace success=True {"stackFrames": [{"id": 3, "name": "[1/3] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8", "source": {"name": "Dockerfile.partial", "path": "/home/learner/lab/dbg/Dockerfile.partial"}, "line": 1, "column": 0, "endLine": 1}]}
>>> next {"threadId": 1}
<<< response next success=True {}
<<< event stopped {"reason": "step", "threadId": 1}
>>> continue {"threadId": 1}
<<< response continue success=True {"allThreadsContinued": false}
…
<<< event stopped {"reason": "exception", "description": "Encountered an error during result evaluation", "threadId": 1}
```

`continue` runs on until the failure. An editor extension also passes command-line options: its launch configuration's `builder` becomes `--builder` right after `docker buildx`, and its `args` are appended to the end, so `"args": ["--build-arg", "FOO=AAA"]` and `"builder": ["mybuilder"]` run `docker buildx --builder mybuilder dap build --build-arg FOO=AAA` (from the reference). The reference's JSON for that example lacks the comma between its two keys; a real `launch.json` needs it. Launch arguments win over the same option on the command line.

## Practice

```task
id: failed-build-log
title: The build that failed
goal: |
  A build in `~/lab/m05/debug` failed earlier, and others have run since. Without running it again, save:

  - its build ID to `~/lab/m05/debug/failed.ref`, alone on one line
  - its complete log to `~/lab/m05/debug/failed.log`
hints:
  - "`docker buildx history ls --filter status=error`"
  - "`docker buildx history logs <build ID>` prints to standard error: `2>&1`, or `2> failed.log`."
setup: |
  mkdir -p /home/learner/lab/m05/debug && cd /home/learner/lab/m05/debug && rm -f failed.ref failed.log
  docker buildx history rm --all >/dev/null 2>&1
  printf 'FROM alpine:3.22\nRUN echo "reading config version 7"\nRUN test -f /etc/app.conf\n' > Dockerfile
  printf 'FROM alpine:3.22\nRUN echo fine\n' > Dockerfile.ok
  docker build --no-cache -q . >/dev/null 2>&1
  docker build -q -f Dockerfile.ok . >/dev/null 2>&1
  true
checks:
  - name: failed.ref holds the failed build's ID
    run: test "$(cat /home/learner/lab/m05/debug/failed.ref)" = "$(docker buildx history ls --filter status=error --format '{{.Ref}}' | head -1)" && echo match
    expect: match
  - name: failed.log has the step's output
    run: grep -o 'reading config version 7' /home/learner/lab/m05/debug/failed.log | head -1
    expect: reading config version 7
  - name: failed.log has the error
    run: |-
      grep -c 'ERROR: process "/bin/sh -c test -f /etc/app.conf"' /home/learner/lab/m05/debug/failed.log
    match: '[1-9]\d*'
solution: |
  cd /home/learner/lab/m05/debug
  ref=$(docker buildx history ls --filter status=error --format '{{.Ref}}' | head -1)
  echo "$ref" > failed.ref
  docker buildx history logs "$ref" > failed.log 2>&1
  cd ~
```

```task
id: keep-failed-records
title: Archive the failures
goal: |
  The builder's history holds two failed builds and two good ones. Save the records of **both failed builds** to one file, `~/lab/m05/records/failed.dockerbuild`, then remove those two records from the builder. Keep the records of the good builds.
hints:
  - "`docker buildx history ls --filter status=error --format '{{.Ref}}'` prints their IDs."
  - "`docker buildx history export` and `docker buildx history rm` both take several IDs; `rm` does not take `^1`."
setup: |
  mkdir -p /home/learner/lab/m05/records && cd /home/learner/lab/m05/records && rm -f failed.dockerbuild
  docker buildx history rm --all >/dev/null 2>&1
  printf 'FROM alpine:3.22\nRUN echo ok\n' > Dockerfile
  printf 'FROM alpine:3.22\nRUN exit 3\n' > Dockerfile.bad
  printf 'FROM alpine:3.22\nRUN ls /missing\n' > Dockerfile.worse
  docker build -q . >/dev/null 2>&1
  docker build -q -f Dockerfile.bad . >/dev/null 2>&1
  docker build -q --no-cache . >/dev/null 2>&1
  docker build -q -f Dockerfile.worse . >/dev/null 2>&1
  true
checks:
  - name: failed.dockerbuild holds two build records
    run: |-
      cd /home/learner/lab/m05/records && d=$(tar -xzOf failed.dockerbuild index.json | jq -r '.manifests[0].digest' | cut -d: -f2) && tar -xzOf failed.dockerbuild "blobs/sha256/$d" | jq '[.manifests[].annotations["vnd.buildkit.history.reference"]] | length'
    expect: "2"
  - name: No failed build is left in the history
    run: docker buildx history ls --filter status=error --format '{{.Ref}}' | wc -l
    expect: "0"
  - name: The two good builds are still there
    run: docker buildx history ls --filter status=completed --format '{{.Ref}}' | wc -l
    expect: "2"
solution: |
  cd /home/learner/lab/m05/records
  refs=$(docker buildx history ls --filter status=error --format '{{.Ref}}')
  docker buildx history export $refs -o failed.dockerbuild
  docker buildx history rm $refs
  cd ~
```

```exercise
id: documented-stages
title: A Dockerfile that explains itself
prompt: |
  Add comments to this Dockerfile, without changing its instructions, so that:

  - `docker build --call=targets .` describes **deps** as `installs the dependencies`, **test** as `runs the tests` and **release** as `is the image we ship`
  - `docker build --call=outline .` describes the build argument **APP_VERSION** as `is stamped into the image`
file: /home/learner/lab/m05/outline/Dockerfile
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
      cd /home/learner/lab/m05/outline && docker build --call=targets,format=json . 2>/dev/null | jq -r '.targets[] | "\(.name): \(.description // "")"'
    expect: |-
      deps: installs the dependencies
      test: runs the tests
      release: is the image we ship
  - name: --call=outline describes APP_VERSION
    run: |-
      cd /home/learner/lab/m05/outline && docker build --call=outline,format=json . 2>/dev/null | jq -r '.args[] | select(.name == "APP_VERSION") | .description'
    expect: is stamped into the image
  - name: The image still builds and runs
    run: cd /home/learner/lab/m05/outline && docker build -q -t outline-check . >/dev/null && docker run --rm outline-check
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
  Build `~/lab/m05/meta` as **api:2**, writing the build's metadata to `~/lab/m05/meta/build.json`. Then write the image's digest, taken from that file, to `~/lab/m05/meta/digest.txt`, alone on one line.
hints:
  - "`docker build --metadata-file build.json -t api:2 .`"
  - "`jq -r '.\"containerimage.digest\"' build.json`"
setup: |
  mkdir -p /home/learner/lab/m05/meta && cd /home/learner/lab/m05/meta && rm -f build.json digest.txt
  printf 'FROM alpine:3.22\nRUN echo api 2 > /version\nCMD ["cat", "/version"]\n' > Dockerfile
checks:
  - name: build.json names api:2
    run: jq -r '."image.name"' /home/learner/lab/m05/meta/build.json
    expect: docker.io/library/api:2
  - name: digest.txt holds api:2's digest
    run: test "$(cat /home/learner/lab/m05/meta/digest.txt)" = "$(docker image inspect -f '{{.Id}}' api:2)" && echo match
    expect: match
  - name: build.json's ref is a build in the history
    run: docker buildx history inspect "$(jq -r '."buildx.build.ref"' /home/learner/lab/m05/meta/build.json | cut -d/ -f3)" | head -1
    expect: "Name:\t\tmeta"
solution: |
  cd /home/learner/lab/m05/meta
  docker build -q -t api:2 --metadata-file build.json .
  jq -r '."containerimage.digest"' build.json > digest.txt
  cd ~
```

```mistakes Common mistakes
- **Reading a cached step for its output.** It did not run; use `--no-cache-filter` with its stage.
- **Rerunning a failed build to see its log.** `docker buildx history logs` has it, and the rerun may fail differently.
- **`docker buildx history logs … > file`.** The log goes to standard error; use `2> file` or add `2>&1`.
- **`--filter status=Error` or `status!=success`.** Status values are lower case, and `success` is not one: use `error`, `completed`, `running` or `canceled`.
- **`--filter 'duration>=30s'`.** Only `<` and `>` work; `>=` and `<=` are rejected.
- **Parsing `history ls --format json` as an array.** It prints one object per line; use `jq -s` to collect them.
- **`docker buildx history rm ^1`.** `rm` takes IDs only, and an unknown ID is removed without an error.
- **Expecting `docker builder prune` to clear build records.** Use `docker buildx history rm`.
- **Deploying the tag a pipeline built.** Take the digest from `--metadata-file`, and remember a failed build writes no file.
- **Trusting `JAEGER_TRACE=localhost:6831` with a current Jaeger image.** Nothing listens on UDP 6831 any more; use the collector URL or `OTEL_EXPORTER_OTLP_ENDPOINT`.
- **Running `buildx debug` in CI.** It needs a terminal, and panics without one.
- **Expecting `--invoke` alone to open a shell after a good build.** Add `--on=always`.
- **Comments that do not start with the stage's name.** `--call=targets` shows no description for them.
```
