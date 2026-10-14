---
id: core-instructions
title: RUN, ENV, ARG, LABEL, EXPOSE
summary: "Beyond copying files, a Dockerfile runs commands, sets variables and documents the image. Run steps in shell and exec form and see what they see, fail and cache, keep layers small, set ENV with every form and modifier, keep build-only values in ARG knowing what the history records, label images, and expose ports, each with real output."
minutes: 30
objectives:
  - Run build commands with `RUN` in shell and exec form, and predict what a step sees, when it fails, and when the cache skips it
  - Keep files out of layers by cleaning up in the same `RUN`, and measure the difference
  - Set variables with `ENV` in every form, use the substitution modifiers, and know what an image inherits and a container can override
  - Tell `ENV` from `ARG`, pass `--build-arg`, and know what the history and build checks reveal
  - Label images with `LABEL`, expose ports with `EXPOSE`, and choose `COPY` over `ADD` unless you need what only `ADD` does
sources:
  - title: Dockerfile reference
    url: https://docs.docker.com/reference/dockerfile/
  - title: "Best practices: Dockerfile instructions"
    url: https://docs.docker.com/build/building/best-practices/#dockerfile-instructions
  - title: Build variables
    url: https://docs.docker.com/build/building/variables/
resources:
  - title: "OCI image annotations"
    url: https://github.com/opencontainers/image-spec/blob/main/annotations.md
    kind: spec
    note: "The standard org.opencontainers.image.* label keys: title, version, source, licenses, created and more."
  - title: "The Twelve-Factor App: Config"
    url: https://12factor.net/config
    kind: article
    note: "Why runtime configuration belongs in the environment, not baked into the image."
  - title: "SecretsUsedInArgOrEnv"
    url: https://docs.docker.com/reference/build-checks/secrets-used-in-arg-or-env/
    kind: reference
    note: "The build check that warns when a variable name looks like a secret, and why ARG and ENV leak."
  - title: "hadolint"
    url: https://github.com/hadolint/hadolint
    kind: tool
    note: "Lints the shell inside RUN lines, a good companion to Docker's built-in checks."
---
## RUN: a command at build time

"The `RUN` instruction will execute any commands to create a new layer on top of the current image. The added layer is used in the next step in the Dockerfile" (from the docs). It is how software gets into an image.

### Shell form and exec form

`RUN`, `CMD` and `ENTRYPOINT` each have two forms (from the docs):

- **Exec form**, `INSTRUCTION ["executable","param1","param2"]`: "parsed as a JSON array, which means that you must use double-quotes (") around words, not single-quotes (')". No shell runs.
- **Shell form**, `INSTRUCTION command param1 param2`: "automatically uses a command shell", `/bin/sh -c` on Linux.

All three ways in one file:

```console runnable
$ cat Dockerfile
FROM alpine:3.22
RUN echo "shell form: HOME=$HOME" && echo "second command"
RUN ["echo", "exec form: HOME=$HOME"]
RUN ["sh", "-c", "echo exec form through sh: HOME=$HOME"]
```

```console runnable
$ docker build --progress=plain -t run:forms . 2>&1 | grep -E '^#[5-8] '
#5 [2/4] RUN echo "shell form: HOME=$HOME" && echo "second command"
#5 0.092 shell form: HOME=/root
#5 0.092 second command
#5 DONE 0.1s
#6 [3/4] RUN ["echo", "exec form: HOME=$HOME"]
#6 0.114 exec form: HOME=$HOME
#6 DONE 0.1s
#7 [4/4] RUN ["sh", "-c", "echo exec form through sh: HOME=$HOME"]
#7 0.104 exec form through sh: HOME=/root
#7 DONE 0.1s
#8 exporting to image
#8 exporting layers 0.0s done
#8 exporting manifest sha256:7e13cd1739ca7cad209c84501ac9715052089454d24ef9df3ff10a0c4d4af474 done
#8 exporting config sha256:366f343d2ad08a0b3047d350186ff15cf41fefa6a5b605530de9452eeecd45e5 done
#8 exporting attestation manifest sha256:2d272ca20eeb2b5a5d83c5818a13518d4d040aea3fe07dce57ade2af8ed97a17 done
#8 exporting manifest list sha256:f7f39e03740f2fb0e831971e0b5ee8f47fd75fa64074ce30aa39c5174b7b6705 done
#8 naming to docker.io/library/run:forms done
#8 unpacking to docker.io/library/run:forms done
#8 DONE 0.1s
```

- **`#5 0.092 shell form: HOME=/root`** and **`second command`**: a step's output, each line with the seconds since the step started. The shell expanded `$HOME` and ran both commands joined by `&&`.
- **`exec form: HOME=$HOME`**: `echo` got the text as written. "Using the exec form doesn't automatically invoke a command shell. This means that normal shell processing, such as variable substitution, doesn't happen" (from the docs).
- **`exec form through sh: HOME=/root`**: an exec form that runs `sh -c` itself; "it's the shell that's doing the environment variable substitution, not the builder".
- **`[2/4]`** … **`[4/4]`**: every `RUN` is a step, and makes a layer.

Single quotes are not JSON:

```console runnable
$ cat Dockerfile; docker build -q -t run:quotes . 2>&1 | tail -2
FROM alpine:3.22
RUN ['echo', 'single quotes']
--------------------
ERROR: failed to build: failed to solve: process "/bin/sh -c ['echo', 'single quotes']" did not complete successfully: exit code: 127
```

**`/bin/sh -c ['echo', 'single quotes']`**: not valid JSON, so the line was taken as shell form, and the shell found no command named `[echo,`: **`exit code: 127`**, command not found.

### What a RUN step sees

```console runnable
$ docker build --progress=plain -t run:env . 2>&1 | grep -E '^#6 [0-9]'
#6 0.061 uid=0(root) gid=0(root) groups=0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video)
#6 0.061 /srv
#6 0.062 buildkitsandbox
#6 0.062 HOME=/root
#6 0.062 PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
#6 0.062 PWD=/srv
#6 0.062 SHLVL=1
```

- **`uid=0(root)`**: steps run as root, until a `USER` instruction says otherwise.
- **`/srv`**: the `WORKDIR` set before it.
- **`buildkitsandbox`**: the hostname of every build step.
- **`HOME`**, **`PATH`**, **`PWD`**, **`SHLVL`**: the whole environment: `PATH` from `alpine:3.22`'s config, the others from the shell and BuildKit. Variables set with `ENV` and `ARG` join them.

### A failing step

```console runnable
$ docker build --progress=plain -t run:fail . > build.log 2>&1; echo "exit $?"; grep -E '^#5|^ERROR' build.log; docker image ls run -q | wc -l
exit 1
#5 [2/2] RUN echo before && false && echo after
#5 0.065 before
#5 ERROR: process "/bin/sh -c echo before && false && echo after" did not complete successfully: exit code: 1
ERROR: failed to build: failed to solve: process "/bin/sh -c echo before && false && echo after" did not complete successfully: exit code: 1
0
```

- **`before`**: the step's output, up to the failure.
- **`did not complete successfully: exit code: 1`**: `false` returned 1, `&&` stopped there, and the shell's status ended the step. Any non-zero exit fails the build.
- **`exit 1`**, and **`0`** images named `run`: nothing was exported.

### Each RUN is a layer

The same 20 MB file, created and deleted in two steps, then in one:

```dockerfile
FROM alpine:3.22
RUN head -c 20000000 /dev/urandom > /big
RUN rm /big
```

```console runnable
$ docker build -q -t run:two-steps . >/dev/null; printf 'FROM alpine:3.22\nRUN head -c 20000000 /dev/urandom > /big && rm /big\n' | docker build -q -t run:one-step - >/dev/null; docker image ls run --format '{{.Tag}} {{.Size}} {{.ID}}' | grep step
one-step 13.3MB 2b08d549ce8e
two-steps 53.3MB 6eedcf11077b
```

- **`two-steps 53.3MB`**: the file is gone from the container's view, and still in the layer that created it. Random data doesn't compress, so it is there twice: 20 MB as the compressed blob, 20 MB unpacked.
- **`one-step 13.3MB`**: `alpine:3.22` and almost nothing else.

```console runnable
$ docker image history run:two-steps --format '{{.CreatedBy}}  {{.Size}}' | head -3; docker image history run:one-step --format '{{.CreatedBy}}  {{.Size}}' | head -1
RUN /bin/sh -c rm /big # buildkit  4.1kB
RUN /bin/sh -c head -c 20000000 /dev/urandom…  20MB
CMD ["/bin/sh"]  0B
RUN /bin/sh -c head -c 20000000 /dev/urandom…  4.1kB
```

- **`RUN /bin/sh -c head … 20MB`**: the first step's layer, with the file.
- **`RUN /bin/sh -c rm /big # buildkit 4.1kB`**: the deletion, a small layer that hides it.
- **`4.1kB`**: in one step, the file never reached a layer.

Create and clean up in the same `RUN`. *Image layers and history* in [[images-and-registries]] shows the whiteout a deletion leaves.

### RUN and the cache

> The cache for `RUN` instructions isn't invalidated automatically during the next build.

(from the docs). A step that writes the time:

```console runnable
$ cat Dockerfile; docker build -q -t run:date . >/dev/null; docker run --rm run:date
FROM alpine:3.22
RUN date +%T > /built
CMD ["cat", "/built"]
15:09:41
```

```console runnable
$ sleep 2; docker build --progress=plain -t run:date . 2>&1 | grep -E '^#5 (\[|CACHED)'; docker run --rm run:date
#5 [2/2] RUN date +%T > /built
#5 CACHED
15:09:41
```

**`CACHED`**, and the same **`15:09:41`** two seconds later: the command didn't run again. BuildKit compares the instruction's text and what came before it, not what the command would do; a `RUN apt-get upgrade -y` is reused the same way.

```console runnable
$ docker build --no-cache --progress=plain -t run:date . 2>&1 | grep -E '^#5 (\[|CACHED|DONE)'; docker run --rm run:date
#5 [2/2] RUN date +%T > /built
#5 DONE 0.1s
15:09:44
```

`--no-cache` runs every step: **`15:09:44`**. *Layers and the build cache* is about when a step's cache is used.

`RUN` also takes options: `--mount`, `--network`, `--security` and `--device`. *RUN cache, bind and tmpfs mounts* and *Build secrets* in [[buildkit-builds]] use `--mount`.

## ENV: variables for the build and the container

"The `ENV` instruction sets the environment variable `<key>` to the value `<value>`. This value will be in the environment for all subsequent instructions in the build stage" (from the docs), and it stays in the image for every container. The docs' examples, and two more:

```console runnable
$ cat Dockerfile
FROM alpine:3.22
ENV MY_NAME="John Doe"
ENV MY_DOG=Rex\ The\ Dog
ENV MY_CAT=fluffy
ENV ONE TWO= THREE=world
ENV GREETING="hello $MY_NAME" LITERAL=\$MY_CAT
ENV abc=hello
ENV abc=bye def=$abc
ENV ghi=$abc
RUN echo "in RUN: $GREETING, $MY_DOG" > /from-build
CMD ["cat", "/from-build"]
```

```console runnable
$ docker build -q -t env:1 . >/dev/null && docker image inspect env:1 -f '{{range .Config.Env}}{{println .}}{{end}}'
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
MY_NAME=John Doe
MY_DOG=Rex The Dog
MY_CAT=fluffy
ONE=TWO= THREE=world
GREETING=hello John Doe
LITERAL=$MY_CAT
abc=bye
def=hello
ghi=bye
```

- **`MY_NAME=John Doe`**, **`MY_DOG=Rex The Dog`**: quotes and backslashes keep the spaces, and are removed. "The value will be interpreted for other environment variables, so quote characters will be removed if they are not escaped."
- **`ONE=TWO= THREE=world`**: the old form, `ENV <key> <value>`, without `=`, sets one variable to the rest of the line, as the docs warn: "This syntax does not allow for multiple environment-variables to be set in a single `ENV` instruction, and can be confusing."
- **`GREETING=hello John Doe`**: `$MY_NAME` was replaced when the image was built. **`LITERAL=$MY_CAT`**: `\$` keeps a dollar sign.
- **`abc=bye`**, **`def=hello`**, **`ghi=bye`**: "Environment variable substitution use the same value for each variable throughout the entire instruction" (from the docs). In `ENV abc=bye def=$abc`, `$abc` was still `hello`; the next instruction sees `bye`.
- **`PATH=…`**: first, from `alpine:3.22`.

```console runnable
$ docker run --rm env:1; docker run --rm env:1 printenv ONE; docker run --rm -e MY_CAT=tom env:1 sh -c 'echo $MY_CAT $LITERAL'
in RUN: hello John Doe, Rex The Dog
TWO= THREE=world
tom $MY_CAT
```

- **`in RUN: hello John Doe, Rex The Dog`**: the `RUN` step had the variables.
- **`TWO= THREE=world`**: `ONE`, in a container.
- **`tom $MY_CAT`**: `-e` replaces an image's value. `LITERAL` still holds the text `$MY_CAT`: the shell expanded `$LITERAL` once, and doesn't expand the result again.

### Substitution and its modifiers

The builder replaces variables in `ADD`, `COPY`, `ENV`, `EXPOSE`, `FROM`, `LABEL`, `STOPSIGNAL`, `USER`, `VOLUME`, `WORKDIR` and `ONBUILD`; in `RUN`, `CMD` and `ENTRYPOINT`, a shell does it, when one runs. The `${variable}` form takes the modifiers of `bash`:

```console runnable
$ cat Dockerfile
FROM alpine:3.22
ENV SET=yes EMPTY=
RUN echo "1 [${SET:-word}] [${EMPTY:-word}] [${UNSET:-word}]"
RUN echo "2 [${SET-word}] [${EMPTY-word}] [${UNSET-word}]"
RUN echo "3 [${SET:+word}] [${EMPTY:+word}] [${UNSET:+word}]"
RUN echo "4 [${SET+word}] [${EMPTY+word}] [${UNSET+word}]"
ENV A=${SET:-x}/${EMPTY:-x}/${UNSET:-x} B=${SET:+on}${EMPTY:+on}
ENV str=foobarbaz
ENV C=${str#f*b} D=${str%%b*} E=${str//ba/fo}
```

```console runnable
$ docker build --progress=plain -t env:2 . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ [1-4] '; docker image inspect env:2 -f '{{range .Config.Env}}{{println .}}{{end}}' | grep -E '^[A-E]='
#5 0.075 1 [yes] [word] [word]
#6 0.077 2 [yes] [] [word]
#7 0.137 3 [word] [] []
#8 0.115 4 [word] [word] []
A=yes/x/x
B=on
C=arbaz
D=foo
E=fooforfoz
```

The `RUN` lines show the shell's results; `A` and `B`, in `ENV`, the builder's, the same:

| | set (`yes`) | set, empty | unset |
| --- | --- | --- | --- |
| `${v:-word}` | the value | `word` | `word` |
| `${v-word}` | the value | empty | `word` |
| `${v:+word}` | `word` | empty | empty |
| `${v+word}` | `word` | `word` | empty |

- **`C=arbaz`**, **`D=foo`**, **`E=fooforfoz`**: `${str#f*b}` removes the shortest match from the start, `${str%%b*}` the longest from the end, and `${str//ba/fo}` replaces every match. The reference says these "are supported in a pre-release version of Dockerfile syntax" with `docker/dockerfile-upstream:master`; here, the builder in Engine 29.8.1 handled them with no `# syntax` line.

### Inherited from the base

```console runnable
$ docker image inspect nginx:alpine -f '{{range .Config.Env}}{{println .}}{{end}}'
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
NGINX_VERSION=1.31.6
PKG_RELEASE=1
DYNPKG_RELEASE=1
NJS_VERSION=1.0.1
NJS_RELEASE=1
ACME_VERSION=0.4.1
```

`nginx:alpine` sets its versions with `ENV`. An image built on it, with `ENV NGINX_VERSION=mine APP=web`:

```console runnable
$ docker build -q -t env:3 . >/dev/null && docker image inspect env:3 -f '{{range .Config.Env}}{{println .}}{{end}}'
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
NGINX_VERSION=mine
PKG_RELEASE=1
DYNPKG_RELEASE=1
NJS_VERSION=1.0.1
NJS_RELEASE=1
ACME_VERSION=0.4.1
APP=web
```

**`NGINX_VERSION=mine`**, in its old place, and **`APP=web`** at the end: "A stage inherits any environment variables that were set using `ENV` by its parent stage or any ancestor" (from the docs), and a new value replaces the old.

"Environment variable persistence can cause unexpected side effects. For example, setting `ENV DEBIAN_FRONTEND=noninteractive` changes the behavior of `apt-get`, and may confuse users of your image" (from the docs). For a value only the build needs, set it on the command, `RUN DEBIAN_FRONTEND=noninteractive apt-get …`, or use `ARG`.

## ARG: variables for the build only

```console runnable
$ cat Dockerfile
FROM alpine:3.22
ARG APP_VERSION=1.0
ARG DEBIAN_FRONTEND=noninteractive
ENV APP_VERSION=${APP_VERSION}
RUN echo "built $APP_VERSION, frontend $DEBIAN_FRONTEND" > /build-info.txt
CMD ["cat", "/build-info.txt"]
```

```console runnable
$ docker build -q -t argdemo . >/dev/null && docker run --rm argdemo; docker build -q --build-arg APP_VERSION=2.5 -t argdemo . >/dev/null && docker run --rm argdemo
built 1.0, frontend noninteractive
built 2.5, frontend noninteractive
```

- **`built 1.0`**: the `ARG`'s default. **`built 2.5`**: `--build-arg APP_VERSION=2.5` replaced it.
- **`frontend noninteractive`**: the `RUN` step had `DEBIAN_FRONTEND`.

```console runnable
$ docker run --rm argdemo printenv APP_VERSION; docker run --rm argdemo printenv DEBIAN_FRONTEND; echo "exit $?"
2.5
exit 1
```

- **`2.5`**: `APP_VERSION` reached the container through `ENV APP_VERSION=${APP_VERSION}`.
- **`exit 1`**: `printenv` found no `DEBIAN_FRONTEND`. An `ARG` isn't kept in the image's config.

```console runnable
$ docker image history argdemo --no-trunc --format '{{.CreatedBy}}' | head -3
CMD ["cat" "/build-info.txt"]
RUN |2 APP_VERSION=2.5 DEBIAN_FRONTEND=noninteractive /bin/sh -c echo "built $APP_VERSION, frontend $DEBIAN_FRONTEND" > /build-info.txt # buildkit
ENV APP_VERSION=2.5
```

**`RUN |2 APP_VERSION=2.5 DEBIAN_FRONTEND=noninteractive /bin/sh -c …`**: the history records each `RUN` with the build arguments in effect, `|2` for two of them, and **`ENV APP_VERSION=2.5`** with the value it set.

So an `ARG` is no place for a secret:

```console runnable
$ cat Dockerfile; docker build --progress=plain --build-arg TOKEN=abc -t argtoken . 2>&1 | grep -iE 'warn|SecretsUsed|characters$'
FROM alpine:3.22
ARG TOKEN
RUN echo "using a token of ${#TOKEN} characters"
#1 WARN: SecretsUsedInArgOrEnv: Do not use ARG or ENV instructions for sensitive data (ARG "TOKEN") (line 2)
#5 0.079 using a token of 3 characters
 1 warning found (use docker --debug to expand):
 - SecretsUsedInArgOrEnv: Do not use ARG or ENV instructions for sensitive data (ARG "TOKEN") (line 2)
```

- **`WARN: SecretsUsedInArgOrEnv`**: a build check, from the argument's name, and repeated at the end of the build. *Build checks and heredocs* has the checks.
- **`using a token of 3 characters`**: the step used it.

```console runnable
$ docker image history argtoken --no-trunc --format '{{.CreatedBy}}' | head -1; docker run --rm argtoken printenv TOKEN; echo "exit $?"
RUN |1 TOKEN=abc /bin/sh -c echo "using a token of ${#TOKEN} characters" # buildkit
exit 1
```

**`RUN |1 TOKEN=abc …`**: the value is in the image for anyone who pulls it, though no container has it. *Build secrets* in [[buildkit-builds]] passes secrets the right way; *Build arguments and scope* there has the rest of `ARG`: its scope, `ARG` before `FROM`, and the predefined ones.

```quiz
id: arg-vs-env
question: A Dockerfile has `ARG TOKEN` and uses it in a `RUN` step. The image is built with `--build-arg TOKEN=abc`. What is true?
options:
  - text: "`TOKEN` is not set in containers, but `abc` can still be read from the image history"
    correct: true
  - "`TOKEN=abc` is set in every container"
  - Nothing about `TOKEN` is stored anywhere
  - The build fails because ARG cannot be used in RUN
explain: ARG values do not reach the container's environment, but every RUN after the ARG is recorded with its value.
```

```command
id: build-arg-cmd
question: Build the current folder as `api:2.0`, setting the build argument `APP_VERSION` to `2.0`.
accept:
  - docker build --build-arg APP_VERSION=2.0 -t api:2.0 .
  - docker build -t api:2.0 --build-arg APP_VERSION=2.0 .
  - docker buildx build --build-arg APP_VERSION=2.0 -t api:2.0 .
  - docker build --build-arg=APP_VERSION=2.0 -t api:2.0 .
pattern: '^docker (buildx )?build (--build-arg[ =]APP_VERSION=2\.0 (-t|--tag)[ =]api:2\.0|(-t|--tag)[ =]api:2\.0 --build-arg[ =]APP_VERSION=2\.0) \.$'
```

## LABEL: metadata

"The `LABEL` instruction adds metadata to an image. A `LABEL` is a key-value pair" (from the docs). The docs' examples, on `nginx:alpine`, with two more:

```dockerfile
FROM nginx:alpine
LABEL "com.example.vendor"="ACME Incorporated"
LABEL com.example.label-with-value="foo"
LABEL version="1.0"
LABEL description="This text illustrates \
that label-values can span multiple lines."
LABEL multi.label1="value1" multi.label2="value2" other="value3"
ENV TIER=web
LABEL tier="$TIER" literal='$TIER'
LABEL maintainer="the lab"
```

The base's labels:

```console runnable
$ docker image inspect nginx:alpine --format='{{json .Config.Labels}}'
{"maintainer":"NGINX Docker Maintainers <docker-maint@nginx.com>"}
```

And the new image's, one per line:

```console runnable
$ docker build -q -t labels:1 . >/dev/null && docker image inspect labels:1 --format='{{json .Config.Labels}}' | tr ',' '\n'
{"com.example.label-with-value":"foo"
"com.example.vendor":"ACME Incorporated"
"description":"This text illustrates that label-values can span multiple lines."
"literal":"$TIER"
"maintainer":"the lab"
"multi.label1":"value1"
"multi.label2":"value2"
"other":"value3"
"tier":"web"
"version":"1.0"}
```

- **`description`**: the continued line, joined.
- **`tier":"web"`** and **`literal":"$TIER"`**: "Be sure to use double quotes and not single quotes. Particularly when you are using string interpolation (e.g. `LABEL example="foo-$ENV_VAR"`), single quotes will take the string as is without unpacking the variable's value" (from the docs).
- **`maintainer":"the lab"`**: inherited from `nginx:alpine`, and replaced: "If a label already exists but with a different value, the most-recently-applied value overrides any previously-set value."
- In alphabetical order: the config keeps labels as a map, not in the Dockerfile's order.

```console runnable
$ docker image ls --filter label=version=1.0 --format '{{.Repository}}:{{.Tag}}'; docker image history labels:1 --format '{{.CreatedBy}} {{.Size}}' | head -2
labels:1
LABEL maintainer=the lab 0B
LABEL tier=web literal=$TIER 0B
```

- **`labels:1`**: `--filter label=version=1.0` finds images by label.
- **`0B`**: a label is a setting, with no layer. "Prior to Docker 1.10, this decreased the size of the final image, but this is no longer the case" (from the docs), so one label per line costs nothing.

For shared keys, the OCI image spec defines `org.opencontainers.image.title`, `.version`, `.source`, `.licenses`, `.created` and others. `MAINTAINER` is deprecated in favour of `LABEL org.opencontainers.image.authors=…`.

## EXPOSE: ports, documented

"The `EXPOSE` instruction informs Docker that the container listens on the specified network ports at runtime. You can specify whether the port listens on TCP or UDP, and the default is TCP if you don't specify a protocol" (from the docs).

```dockerfile
FROM nginx:alpine
ARG ADMIN_PORT=9000
EXPOSE 80/tcp
EXPOSE 80/udp
EXPOSE 8000-8002 ${ADMIN_PORT}
```

```console runnable
$ docker build -q -t expose:1 . >/dev/null && docker image inspect expose:1 -f '{{json .Config.ExposedPorts}}'
{"80/tcp":{},"80/udp":{},"8000/tcp":{},"8001/tcp":{},"8002/tcp":{},"9000/tcp":{}}
```

Every port, by protocol: the range as three ports, and **`9000/tcp`** from the argument.

```console runnable
$ docker run -d --name ex -P expose:1 >/dev/null; docker port ex | sort
80/tcp -> 0.0.0.0:32768
80/tcp -> [::]:32768
80/udp -> 0.0.0.0:32768
80/udp -> [::]:32768
8000/tcp -> 0.0.0.0:32769
8000/tcp -> [::]:32769
8001/tcp -> 0.0.0.0:32770
8001/tcp -> [::]:32770
8002/tcp -> 0.0.0.0:32771
8002/tcp -> [::]:32771
9000/tcp -> 0.0.0.0:32772
9000/tcp -> [::]:32772
```

`-P` publishes each exposed port on a random host port. **`80/tcp`** and **`80/udp`** both got **`32768`**: the docs say that with `-P` "TCP and UDP doesn't use the same port", and on Engine 29.8.1 they did, since a TCP port and a UDP port with the same number don't conflict.

```console runnable
$ docker rm -f ex >/dev/null; docker run -d --name ex expose:1 >/dev/null; docker port ex; docker ps --format '{{.Names}} {{.Ports}}'
ex 80/tcp, 8000-8002/tcp, 9000/tcp, 80/udp
```

Without `-P`, **`docker port`** prints nothing: "The `EXPOSE` instruction doesn't actually publish the port" (from the docs). `docker ps` lists the exposed ports, ranges joined, with no `->`.

```console runnable
$ docker build -q -t expose:2 . 2>&1 | tail -1
ERROR: failed to build: failed to solve: invalid port: "80/http": invalid proto: http
```

**`invalid proto: http`**: the protocols are `tcp`, `udp` and `sctp`.

```quiz
id: expose-effect
question: What does `EXPOSE 8000` in a Dockerfile change when you run `docker run -d myimage`?
options:
  - Port 8000 is published on the host
  - text: Nothing is published; the port is recorded in the image's metadata
    correct: true
  - The app is forced to listen on 8000
  - Other ports are blocked
explain: EXPOSE is documentation that `-P` can use. Only `-p` or `-P` publishes.
```

## COPY or ADD?

Both copy files from the context. `ADD` also downloads URLs, checks out Git repositories and unpacks local archives:

```console runnable
$ cat Dockerfile; docker build -q -t add:1 . >/dev/null && docker run --rm add:1 sh -c 'ls -R /copied /added'
FROM alpine:3.22
COPY app.tar.gz /copied/
ADD app.tar.gz /added/
/added:
app

/added/app:
index.js

/copied:
app.tar.gz
```

`COPY` kept **`app.tar.gz`**; `ADD` unpacked it into **`/added/app/index.js`**. The docs recommend `COPY` for ordinary files, because it does only that; use `ADD` when you want the unpacking or a remote source. *The rest of the Dockerfile* has `ADD`'s sources, `--checksum`, and `COPY`'s options such as `--chown` and `--chmod`.

## Practice

```task
id: py-web
title: A small web image
goal: |
  In `~/lab/m04/pyweb`, write a Dockerfile and build it as `py-web:1.0`:

  - start from `python:3.12-alpine`, working directory `/srv`
  - at build time, create `index.html` containing `served by python`
  - set `APP_ENV=prod` for the running container
  - document port 8000, and set the label `org.opencontainers.image.title` to `py-web`
  - start `python -m http.server 8000` by default

  Then run it in the background as `py-web`, published on host port **8084**.
hints:
  - "`RUN echo \"served by python\" > index.html` runs in `/srv` because of `WORKDIR`."
  - "`CMD [\"python\", \"-m\", \"http.server\", \"8000\"]`"
checks:
  - name: The image documents port 8000 and carries the title label
    run: docker image inspect -f '{{json .Config.ExposedPorts}} {{index .Config.Labels "org.opencontainers.image.title"}}' py-web:1.0
    expect: '{"8000/tcp":{}} py-web'
  - name: APP_ENV is prod in the running container
    run: docker exec py-web printenv APP_ENV
    expect: prod
  - name: The page is served on port 8084
    run: wget -qO- localhost:8084/
    expect: served by python
    within: 20
solution: |
  mkdir -p /home/learner/lab/m04/pyweb && cd /home/learner/lab/m04/pyweb
  cat > Dockerfile <<'EOF'
  FROM python:3.12-alpine
  WORKDIR /srv
  RUN echo "served by python" > index.html
  ENV APP_ENV=prod
  EXPOSE 8000
  LABEL org.opencontainers.image.title="py-web"
  CMD ["python", "-m", "http.server", "8000"]
  EOF
  docker build -t py-web:1.0 .
  docker run -d --name py-web -p 8084:8000 py-web:1.0
  cd ~
```

```exercise
id: version-arg
title: A version you set at build time
prompt: |
  Write a Dockerfile, based on `alpine:3.22`, with a build argument `APP_VERSION` that defaults to `1.0`. The value must be available **in the running container** as the environment variable `APP_VERSION`, and the image's default command must print `version <value>`.

  The checker builds it twice: once without build arguments, once with `--build-arg APP_VERSION=2.5`.
file: /home/learner/lab/m04/version/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22
lint:
  - name: Declares ARG APP_VERSION with a default
    match: '^ARG APP_VERSION=1\.0'
  - name: Copies it into ENV
    match: '^ENV APP_VERSION'
checks:
  - name: Default build prints version 1.0
    run: cd /home/learner/lab/m04/version && docker build -q -t version-check:default . >/dev/null && docker run --rm version-check:default
    expect: version 1.0
  - name: --build-arg APP_VERSION=2.5 prints version 2.5
    run: cd /home/learner/lab/m04/version && docker build -q --build-arg APP_VERSION=2.5 -t version-check:2.5 . >/dev/null && docker run --rm version-check:2.5
    expect: version 2.5
  - name: APP_VERSION is in the container's environment
    run: docker run --rm version-check:2.5 printenv APP_VERSION
    expect: "2.5"
solution: |
  FROM alpine:3.22
  ARG APP_VERSION=1.0
  ENV APP_VERSION=${APP_VERSION}
  CMD ["sh", "-c", "echo version $APP_VERSION"]
```

```task
id: build-only-variable
title: A variable for the build only
goal: |
  `~/lab/m04/frontend/Dockerfile` sets `DEBIAN_FRONTEND=noninteractive` with `ENV`, so every container of the image has it. Change it so that the `RUN` step still sees the value and containers don't, and build it as **frontend:1**.
hints:
  - "`ARG` values exist only while the image builds."
setup: |
  mkdir -p /home/learner/lab/m04/frontend && cd /home/learner/lab/m04/frontend
  printf 'FROM alpine:3.22\nENV DEBIAN_FRONTEND=noninteractive\nRUN echo "frontend=$DEBIAN_FRONTEND" > /seen\nCMD ["cat", "/seen"]\n' > Dockerfile
  docker image rm frontend:1 >/dev/null 2>&1; true
checks:
  - name: The build step saw the value
    run: docker run --rm frontend:1
    expect: frontend=noninteractive
  - name: Containers don't have DEBIAN_FRONTEND
    run: docker run --rm frontend:1 sh -c 'echo "[${DEBIAN_FRONTEND-unset}]"'
    expect: "[unset]"
solution: |
  cd /home/learner/lab/m04/frontend
  printf 'FROM alpine:3.22\nARG DEBIAN_FRONTEND=noninteractive\nRUN echo "frontend=$DEBIAN_FRONTEND" > /seen\nCMD ["cat", "/seen"]\n' > Dockerfile
  docker build -t frontend:1 .
```

```mistakes Common mistakes
- **Cleaning up in a separate `RUN`.** The files stay in the earlier layer. Clean up in the same step.
- **Single quotes in exec form.** `RUN ['echo', 'hi']` is not valid JSON, so it runs as shell form and fails.
- **Expecting a variable in exec form.** `RUN ["echo", "$HOME"]` prints `$HOME`; use the shell form or `sh -c`.
- **Expecting `RUN` to rerun by itself.** A cached step is reused until something before it changes, or `--no-cache`.
- **Expecting `ARG` values inside containers.** Copy them into `ENV` if the app needs them.
- **Passing secrets with `ARG` or `ENV`.** `ENV` is in the config, and every `RUN` after an `ARG` records its value in the history.
- **`ENV` for a build-only setting.** `DEBIAN_FRONTEND` and the like stay in every container; use `ARG` or set it on the command.
- **Single quotes in a `LABEL` with a variable.** They keep `$VAR` as text.
- **Expecting `EXPOSE` to publish.** Only `-p` and `-P` publish.
- **Using `ADD` for local files.** Use `COPY`, unless you want an archive unpacked or a remote source.
```
