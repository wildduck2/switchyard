---
id: first-dockerfile
title: Your first Dockerfile
summary: "A Dockerfile is the recipe for an image, and `docker build` follows it. Write one with four instructions, read every step of the build and the image it leaves, rebuild from the cache, use names, -f, standard input and the context the right way, learn the file's format, and build the docs' own Flask example."
minutes: 30
objectives:
  - Write a Dockerfile with `FROM`, `WORKDIR`, `COPY` and `CMD`, and read every step of BuildKit's plain output, from the builder to the export
  - Read the image a build leaves with `docker image ls`, `inspect` and `history`, and know why a cached rebuild gets a new ID
  - Name builds with `-t`, use `-f`, `-f -` and `-` as the context, and fix the common build errors
  - Explain what the build context is, why `../` and absolute paths stay inside it, and which files BuildKit sends
  - Know the Dockerfile's format, with its case, comments, continuation lines, whitespace and FROM first
sources:
  - title: Writing a Dockerfile
    url: https://docs.docker.com/get-started/docker-concepts/building-images/writing-a-dockerfile/
  - title: Dockerfile overview
    url: https://docs.docker.com/build/concepts/dockerfile/
  - title: Dockerfile reference
    url: https://docs.docker.com/reference/dockerfile/
  - title: docker buildx build
    url: https://docs.docker.com/reference/cli/docker/buildx/build/
resources:
  - title: "Building best practices"
    url: https://docs.docker.com/build/building/best-practices/
    kind: docs
    note: "Docker's own advice on base images, ordering, small images and more. Worth rereading after each lesson in this module."
  - title: "Docker Build overview"
    url: https://docs.docker.com/build/
    kind: docs
    note: "How the pieces fit together: the docker build client, Buildx, BuildKit and builders."
  - title: "Awesome Compose"
    url: https://github.com/docker/awesome-compose
    kind: guide
    note: "Real Dockerfiles for many languages and frameworks, next to the Compose files that run them."
  - title: "hadolint"
    url: https://github.com/hadolint/hadolint
    kind: tool
    note: "A popular Dockerfile linter that also checks the shell inside RUN lines."
---
## From commit to recipe

In [[images-and-registries]] you made an image by hand: run a container, change it, commit it. A **Dockerfile** writes the steps down instead. "Docker builds images by reading the instructions from a Dockerfile. A Dockerfile is a text file containing instructions for building your source code" (from the docs). Anyone can rebuild the image from it, the same way, at any time.

The command that reads it is `docker build`:

```console runnable
$ docker version -f 'client {{.Client.Version}}, engine {{.Server.Version}}'; docker buildx version; docker build --help | sed -n 1,6p
client 29.8.1, engine 29.8.1
github.com/docker/buildx v0.37.1 0b265a9f62db554fa9aba6dd19e1bd5704bc7d8a
Usage:  docker buildx build [OPTIONS] PATH | URL | -

Start a build

Aliases:
  docker build, docker builder build, docker image build, docker buildx b
```

- **`client 29.8.1, engine 29.8.1`**: the Docker used for every output in this module.
- **`buildx v0.37.1`**: the client that does the work. **`Aliases: docker build, docker builder build, docker image build, docker buildx b`**: `docker build` is `docker buildx build` under another name.
- **`PATH | URL | -`**: one argument, the **build context**: a folder, a Git or tarball URL, or `-` for standard input.

## Four instructions

A project folder with a script and a Dockerfile:

```console runnable
$ cat Dockerfile; ls; wc -c Dockerfile app.sh
FROM alpine:3.22
WORKDIR /app
COPY app.sh .
CMD ["sh", "app.sh"]
Dockerfile
app.sh
65 Dockerfile
27 app.sh
92 total
```

| Instruction | What it does |
| --- | --- |
| `FROM alpine:3.22` | "Defines a base for your image" (from the docs). Every build starts from an image's files and settings. |
| `WORKDIR /app` | Creates `/app` if needed and makes it the current directory for the instructions after it, and for the container. |
| `COPY app.sh .` | Copies `app.sh` from the build context into the image, at `.`, which is now `/app`. |
| `CMD ["sh", "app.sh"]` | "Lets you define the default program that is run once you start the container based on this image" (from the docs). |

`wc -c` gives the sizes: 65 bytes of Dockerfile, a 27-byte script.

## Build it

```console runnable
$ docker build --progress=plain -t hello-img:1.0 .
#0 building with "default" instance using docker driver

#1 [internal] load build definition from Dockerfile
#1 transferring dockerfile: 102B done
#1 DONE 0.0s

#2 [internal] load metadata for docker.io/library/alpine:3.22
#2 DONE 0.0s

#3 [internal] load .dockerignore
#3 transferring context: 2B done
#3 DONE 0.0s

#4 [internal] load build context
#4 transferring context: 60B done
#4 DONE 0.0s

#5 [1/3] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#5 resolve docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 done
#5 DONE 0.0s

#6 [2/3] WORKDIR /app
#6 DONE 0.0s

#7 [3/3] COPY app.sh .
#7 DONE 0.0s

#8 exporting to image
#8 exporting layers 0.0s done
#8 exporting manifest sha256:73e42a04e1ded29759473ece4fa66c85eff7ddef2c3bd8df7faf821c3cbc781f done
#8 exporting config sha256:87cf79a8e8b0fcf6c1d925a61c182d61fc4072ab3865fc693bf91ce3bef93561 done
#8 exporting attestation manifest sha256:0ac311f3ef2acc5a386e87fb80429655f7cbc0f665fe7c6edffed9c9baffac44 done
#8 exporting manifest list sha256:6b5da94a4c719309ac97aab3a5974300f52e1880ca16b23ea002dbfc1ddd3e02 done
#8 naming to docker.io/library/hello-img:1.0 done
#8 unpacking to docker.io/library/hello-img:1.0 done
#8 DONE 0.0s
```

`-t hello-img:1.0` names the result; `.` is the context, the current folder. `--progress=plain` prints every step as text, as a log would; in a terminal, the default is a live display that redraws itself. Each `#N` is one step of work, in the order it started:

- **`#0 building with "default" instance using docker driver`**: the builder. `docker buildx ls` lists it: the `default` builder, whose `docker` driver is the BuildKit built into the daemon, v0.33.0 here. *Buildx, BuildKit, and builders*, in [[buildkit-builds]], has the others.
- **`#1 load build definition from Dockerfile`**: the Dockerfile goes to BuildKit first: **`102B`**: the 65-byte file and its metadata.
- **`#2 load metadata for docker.io/library/alpine:3.22`**: `alpine:3.22` is a short name for `docker.io/library/alpine:3.22`; BuildKit looks up the image it names.
- **`#3 load .dockerignore`**: **`2B`**: there is no `.dockerignore` here. *Build context and .dockerignore* is about it.
- **`#4 load build context`**: **`60B`**: BuildKit asks only for the files the Dockerfile uses, here `app.sh`. With a 3 MB file next to it, the transfer stays this small; `COPY . .` would send the 3 MB.
- **`#5 [1/3] FROM docker.io/library/alpine:3.22@sha256:5291449c…`**: the base, pinned to the digest the name resolved to.
- **`#6 [2/3] WORKDIR /app`** and **`#7 [3/3] COPY app.sh .`**: `[2/3]` is the second of three steps. `FROM`, `WORKDIR` and `COPY` are steps; `CMD` only sets a field of the image, and is not.
- **`#8 exporting to image`**: the result written to the image store: the **layers**, a **manifest** listing them, a **config** with the settings such as `CMD`, an **attestation manifest** describing the build, and a **manifest list**, the index that holds the manifest and the attestation. **`naming to docker.io/library/hello-img:1.0`**: the full name. **`unpacking to`**: the layers unpacked into snapshots, ready to run.

```diagram build-flow
```

```console runnable
$ docker run --rm hello-img:1.0
hello from my image
```

```console runnable
$ docker image ls hello-img; docker image inspect hello-img:1.0 -f '{{json .Config.Cmd}} {{.Config.WorkingDir}} {{len .RootFS.Layers}} {{.Os}}/{{.Architecture}}'
IMAGE           ID             DISK USAGE   CONTENT SIZE   EXTRA
hello-img:1.0   6b5da94a4c71       13.4MB         4.13MB
["sh","app.sh"] /app 3 linux/arm64
```

- **`6b5da94a4c71`**: the image ID, the start of the manifest list's digest from `exporting manifest list sha256:6b5da94a…`.
- **`13.4MB`** on disk, **`4.13MB`** of compressed content: almost all of it `alpine:3.22`'s.
- **`["sh","app.sh"]`**, **`/app`**: `CMD` and `WORKDIR`, kept in the config.
- **`3`** layers, and **`linux/arm64`**: the platform of the machine that built it. *Platforms and image indexes* in [[multi-platform-and-cache]] builds for others.

```console runnable
$ docker image history hello-img:1.0
IMAGE          CREATED                  CREATED BY                                      SIZE      COMMENT
6b5da94a4c71   Less than a second ago   CMD ["sh" "app.sh"]                             0B        buildkit.dockerfile.v0
<missing>      Less than a second ago   COPY app.sh . # buildkit                        12.3kB    buildkit.dockerfile.v0
<missing>      Less than a second ago   WORKDIR /app                                    8.19kB    buildkit.dockerfile.v0
<missing>      2 weeks ago              CMD ["/bin/sh"]                                 0B        buildkit.dockerfile.v0
<missing>      2 weeks ago              ADD alpine-minirootfs-3.22.6-aarch64.tar.gz …   9.2MB     buildkit.dockerfile.v0
```

One row per instruction, newest first:

- **`CMD ["sh" "app.sh"]`**, **`0B`**: a setting, no files.
- **`COPY app.sh . # buildkit`**, **`12.3kB`**, and **`WORKDIR /app`**, **`8.19kB`**: the two new layers. The sizes are in 4096-byte blocks on the containerd image store, as *Image layers and history* in [[images-and-registries]] showed: a directory and a 27-byte file take whole blocks.
- **`2 weeks ago`**: `alpine:3.22`'s own rows: its `ADD` of a root filesystem, `9.2MB`, and its `CMD`.
- **`<missing>`**: the rows below the top aren't images of their own, so they have no ID.
- **`buildkit.dockerfile.v0`**: the builder that wrote the row.

```quiz
id: build-dot
question: "In `docker build -t hello-img:1.0 .`, what is the final `.`?"
options:
  - The name of the Dockerfile
  - The image's working directory
  - text: The build context, the folder whose files the build can use
    correct: true
  - A shortcut for `latest`
explain: Docker sends the context to the builder. `COPY` can only copy files that are in it.
```

## Building again

The same build, unchanged:

```console runnable
$ docker image ls hello-img --format '{{.Tag}} {{.ID}}'; docker build --progress=plain -t hello-img:1.0 . 2>&1 | grep -E '^#[0-9]+ (\[|CACHED|DONE|exporting)'; docker image ls hello-img --format '{{.Tag}} {{.ID}}'
1.0 6b5da94a4c71
#1 [internal] load build definition from Dockerfile
#1 DONE 0.0s
#2 [internal] load metadata for docker.io/library/alpine:3.22
#2 DONE 0.0s
#3 [internal] load .dockerignore
#3 DONE 0.0s
#4 [internal] load build context
#4 DONE 0.0s
#5 [1/3] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#5 DONE 0.0s
#6 [2/3] WORKDIR /app
#6 CACHED
#7 [3/3] COPY app.sh .
#7 CACHED
#8 exporting to image
#8 exporting layers done
#8 exporting manifest sha256:73e42a04e1ded29759473ece4fa66c85eff7ddef2c3bd8df7faf821c3cbc781f done
#8 exporting config sha256:87cf79a8e8b0fcf6c1d925a61c182d61fc4072ab3865fc693bf91ce3bef93561 done
#8 exporting attestation manifest sha256:be51466b994b748f15d9544b77227cdc5d60fb5dd6f2a776a2de4f63ff6968ba done
#8 exporting manifest list sha256:5f3d4b160ad9b90f39a3bef7120d68d7978b9e3d5553a10f9dede7fb3b77a4b1 done
#8 DONE 0.0s
1.0 5f3d4b160ad9
```

- **`CACHED`**: `WORKDIR` and `COPY` didn't run again; BuildKit reused their layers.
- **`exporting manifest sha256:73e42a04…`** and **`exporting config sha256:87cf79a8…`**: the same as the first build's: the image itself is the same.
- **`exporting attestation manifest`**, **`exporting manifest list`**: new digests, because the attestation describes this build, a new one. The ID follows the manifest list: **`5f3d4b160ad9`** now, where it was `6b5da94a4c71`.

Without the attestation:

```console runnable
$ docker build -q --provenance=false -t hello-img:np .; docker build -q --provenance=false -t hello-img:np .
sha256:73e42a04e1ded29759473ece4fa66c85eff7ddef2c3bd8df7faf821c3cbc781f
sha256:73e42a04e1ded29759473ece4fa66c85eff7ddef2c3bd8df7faf821c3cbc781f
```

**`sha256:73e42a04…`** twice: with `--provenance=false`, the build writes only the manifest, which is the same both times, and is the ID. `-q` prints only that ID. What the attestation holds, and why you want it, is in *Image provenance and scanning basics* in [[security]].

Change `app.sh`, and build `hello-img:1.1`:

```console runnable
$ docker build --progress=plain -t hello-img:1.1 . 2>&1 | grep -E '^#[0-9]+ (\[|CACHED|DONE)'; docker run --rm hello-img:1.1
#1 [internal] load build definition from Dockerfile
#1 DONE 0.0s
#2 [internal] load metadata for docker.io/library/alpine:3.22
#2 DONE 0.0s
#3 [internal] load .dockerignore
#3 DONE 0.0s
#4 [internal] load build context
#4 DONE 0.0s
#5 [1/3] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#5 DONE 0.0s
#6 [2/3] WORKDIR /app
#6 CACHED
#7 [3/3] COPY app.sh .
#7 DONE 0.0s
#8 DONE 0.0s
hello again
```

`WORKDIR` is **`CACHED`**; `COPY` runs, because a file it copies changed. The new image prints **`hello again`**. *Layers and the build cache* is about this rule.

## Tags and mistakes

```console runnable
$ docker build -t hello-img:1.0; echo "exit $?"
ERROR: docker: 'docker buildx build' requires 1 argument

Usage:  docker buildx build [OPTIONS] PATH | URL | -

Run 'docker buildx build --help' for more information
exit 1
```

**`requires 1 argument`**, **`exit 1`**: the context is not optional. With nothing after `-t hello-img:1.0`, there is nothing to build from.

```console runnable
$ docker build -q -t hello-img:1.2 -t hello-img:latest .; docker image ls hello-img --format '{{.Tag}} {{.ID}}'
sha256:350b97f69a52c8d297740ba60555c1e2f054ace2d164842ae89aaa8a9ca58b0d
np 73e42a04e1de
1.2 350b97f69a52
latest 350b97f69a52
1.1 b6a958ccdb4b
1.0 5f3d4b160ad9
```

- **`-t` twice**: two names for one build, **`1.2`** and **`latest`**, with one ID.
- **`np 73e42a04e1de`**: the build without an attestation; its ID is the manifest's digest.
- **`1.0 5f3d4b160ad9`** and **`1.1 b6a958ccdb4b`**: the other builds, each under its own tag.

```console runnable
$ docker build -q .; docker image ls --filter dangling=true --format '{{.Repository}}:{{.Tag}} {{.ID}}'
sha256:8c0b32de234e6e778af03e3bbfef7683a92d5e461a4c0372060004e4e51d0047
<none>:<none> 8c0b32de234e
```

Without `-t`, the image gets no name: **`<none>:<none>`**, a dangling image, found only by its ID, until `docker image prune` removes it.

```console runnable
$ docker build -t Hello-img .; echo "exit $?"
ERROR: failed to build: invalid tag "Hello-img": repository name must be lowercase
exit 1
```

**`repository name must be lowercase`**: a name's path is lowercase only. The rules are in *Names, tags, and digests*, in [[images-and-registries]].

## The build context

The context is the set of files the build can read. "A build context is the set of files that you can access in Dockerfile instructions such as `COPY` and `ADD`" (from the docs). Nothing else on the machine is in reach: the builder can even be on another one.

A project folder, with a file next to it:

```bash runnable
mkdir -p /home/learner/lab/m04/ctx/project && cd /home/learner/lab/m04/ctx
echo secret > secret.txt && echo hi > project/hi.txt
printf 'FROM alpine:3.22\nCOPY ../secret.txt /\n' > project/Dockerfile
```

```console runnable
$ cd project && docker build -q -t ctx:1 . 2>&1 | tail -4
   2 | >>> COPY ../secret.txt /
   3 |
--------------------
ERROR: failed to build: failed to solve: failed to compute cache key: failed to calculate checksum of ref lkbcaf8myp7a0fbygjixvz7oq::0a2l7pkto2k8tzkimpjquoq7i: "/secret.txt": not found
```

**`"/secret.txt": not found`**: BuildKit read `../secret.txt` inside the context, where `..` can't climb above the top, so it looked for `/secret.txt` at the context's root. The `>>>` marks line 2 of the Dockerfile, where the build failed.

An absolute path is in the context too:

```console runnable
$ cd project && docker build -q -t ctx:1 . 2>&1 | tail -3
   4 |
--------------------
ERROR: failed to build: failed to solve: failed to compute cache key: failed to calculate checksum of ref lkbcaf8myp7a0fbygjixvz7oq::jv8qkv70bjy32hsj1ad5qqwfn: "/etc/hosts": not found
```

**`"/etc/hosts": not found`**: `COPY /etc/hosts` doesn't mean the host's `/etc/hosts`, or the base image's. With an `etc/hosts` in the project:

```console runnable
$ cd project && docker build -q -t ctx:1 . >/dev/null && docker run --rm ctx:1
not the host file
```

**`not the host file`**: the `etc/hosts` from the context.

```quiz
id: copy-outside
question: Your Dockerfile has `COPY /etc/hosts .` and you build with context `.`. What happens?
options:
  - Docker copies the host's `/etc/hosts`
  - text: Docker looks for `etc/hosts` inside the build context and fails if it is not there
    correct: true
  - Docker copies the base image's `/etc/hosts`
  - The instruction is skipped
explain: COPY sources are resolved inside the context, even when they start with `/`.
```

## Another Dockerfile: `-f`

"The default filename to use for a Dockerfile is `Dockerfile`, without a file extension" (from the docs). The project's Dockerfile, renamed `dev.Dockerfile` and moved to the parent folder:

```console runnable
$ cd project && ls; docker build -q -t ctx:1 . 2>&1 | tail -1
etc
hi.txt
ERROR: failed to build: failed to solve: failed to read dockerfile: open Dockerfile: no such file or directory
```

**`open Dockerfile: no such file or directory`**: no `Dockerfile` in the context, and no `-f`.

```console runnable
$ cd project && docker build -q -f ../dev.Dockerfile -t ctx:2 . >/dev/null && docker run --rm ctx:2
not the host file
```

`-f ../dev.Dockerfile` names the file, outside the context, which stays `.`. "Some projects may need distinct Dockerfiles for specific purposes. A common convention is to name these `<something>.Dockerfile`" (from the docs).

```console runnable
$ cd project && docker build -q -f nope.Dockerfile . 2>&1 | tail -2
ERROR: failed to build: failed to solve: failed to read dockerfile: open nope.Dockerfile: no such file or directory
```

A name that doesn't exist: **`open nope.Dockerfile: no such file or directory`**.

`-` reads the Dockerfile from standard input. As the context, it means there is no context at all:

```console runnable
$ printf 'FROM alpine:3.22\nCMD ["cat", "/etc/alpine-release"]\n' | docker build -q -t stdin:1 - && docker run --rm stdin:1
sha256:ba60d034bb16480b77278901597309c74f31f18840dd151c89d32420b6b71333
3.22.6
```

**`3.22.6`**: built from a Dockerfile in a pipe, and run. Without a context, nothing can be copied:

```console runnable
$ printf 'FROM alpine:3.22\nCOPY hi.txt /\n' | docker build -q -t stdin:2 - 2>&1 | tail -2
--------------------
ERROR: failed to build: failed to solve: failed to compute cache key: failed to calculate checksum of ref lkbcaf8myp7a0fbygjixvz7oq::p613fxlx21m659zs1mznc8q36: "/hi.txt": not found
```

**`"/hi.txt": not found`**. `-f -` takes the Dockerfile from standard input and keeps a context folder:

```console runnable
$ cd project && printf 'FROM alpine:3.22\nCOPY hi.txt /\nCMD ["cat", "/hi.txt"]\n' | docker build -q -t stdin:3 -f - . >/dev/null && docker run --rm stdin:3
hi
```

**`hi`**, from `project/hi.txt`.

```console runnable
$ ls; docker build -q -t lower:1 . >/dev/null && docker run --rm lower:1
dockerfile
lowercase file
```

A file named `dockerfile`, in lowercase, is found too. The docs recommend "using the default (`Dockerfile`) for your project's primary Dockerfile".

```command
id: build-f
question: Build an image named `web:dev` from the file `Dockerfile.dev`, using the current folder as the context.
accept:
  - docker build -f Dockerfile.dev -t web:dev .
  - docker build -t web:dev -f Dockerfile.dev .
  - docker buildx build -f Dockerfile.dev -t web:dev .
  - docker build --file Dockerfile.dev --tag web:dev .
  - docker build -f ./Dockerfile.dev -t web:dev .
pattern: '^docker (buildx )?build ((-f|--file)[ =](\./)?Dockerfile\.dev (-t|--tag)[ =]web:dev|(-t|--tag)[ =]web:dev (-f|--file)[ =](\./)?Dockerfile\.dev) \.$'
```

## The format

What the reference says about the file itself:

- "The instruction is not case-sensitive. However, convention is for them to be UPPERCASE to distinguish them from arguments more easily."
- "A Dockerfile **must begin with a `FROM` instruction**. This may be after parser directives, comments, and globally scoped ARGs."
- "BuildKit treats lines that begin with `#` as a comment, unless the line is a valid parser directive. A `#` marker anywhere else in a line is treated as an argument."
- "Comment lines are removed before the Dockerfile instructions are executed."
- "For backward compatibility, leading whitespace before comments (`#`) and instructions (such as `RUN`) are ignored, but discouraged."
- "Whitespace in instruction arguments, however, isn't ignored."

All of them in one file:

```console runnable
$ cat Dockerfile
# a comment, removed before the build
from alpine:3.22
    # leading spaces before a comment are ignored
run echo 'a # here is not a comment' > /a.txt
RUN echo hello \
# a comment between continued lines is dropped
world > /b.txt
RUN echo "\
     hello\
     world" > /c.txt
CMD cat /a.txt /b.txt /c.txt
```

```console runnable
$ docker build -q -t fmt:1 . >/dev/null && docker run --rm fmt:1 | cat -e
a # here is not a comment$
hello world$
     hello     world$
```

`cat -e` marks each line's end with `$`:

- **`a # here is not a comment`**: lowercase `from` and `run` worked, and the `#` inside the line is part of the command.
- **`hello world`**: a `\` at the end of a line continues the instruction on the next; the comment between the two halves was removed first.
- **`     hello     world`**: inside the quotes, the spaces at the start of the continued lines are kept.

```console runnable
$ docker build -q -t fmt:2 . 2>&1 | tail -3
   3 |
--------------------
ERROR: failed to build: failed to solve: no build stage in current context
```

A `WORKDIR` before any `FROM`: **`no build stage in current context`**.

```console runnable
$ docker build -q -t fmt:3 . 2>&1 | tail -4
   2 | >>> COPPY a b
   3 |
--------------------
ERROR: failed to build: failed to solve: dockerfile parse error on line 2: unknown instruction: COPPY (did you mean COPY?)
```

**`unknown instruction: COPPY (did you mean COPY?)`**, with the line number. The parser checks the whole file before anything runs.

## The docs' example

The Dockerfile overview builds a small Flask app, `hello.py`:

```python
from flask import Flask
app = Flask(__name__)

@app.route("/")
def hello():
    return "Hello World!"
```

and this Dockerfile, as written in the docs:

```console runnable
$ cat Dockerfile
# syntax=docker/dockerfile:1
FROM ubuntu:22.04

# install app dependencies
RUN apt-get update && apt-get install -y python3 python3-pip
RUN pip install flask==3.0.*

# install app
COPY hello.py /

# final configuration
ENV FLASK_APP=hello
EXPOSE 8000
CMD ["flask", "run", "--host", "0.0.0.0", "--port", "8000"]
```

- **`# syntax=docker/dockerfile:1`**: a parser directive, not a comment: it "instructs the Docker builder what syntax to use when parsing the Dockerfile" (from the docs). `docker/dockerfile:1` "always points to the latest release of the version 1 syntax". *The rest of the Dockerfile* has the directives.
- **`FROM ubuntu:22.04`**: the base, Ubuntu's 22.04 release.
- **`RUN apt-get update && apt-get install -y python3 python3-pip`**: runs a shell in the image being built, and keeps what it changed as a layer.
- **`RUN pip install flask==3.0.*`**: needs the `pip` the step before installed.
- **`COPY hello.py /`**: the app, from the context.
- **`ENV FLASK_APP=hello`**: an environment variable, for the build's later steps and for the container; `flask run` reads it to find the app.
- **`EXPOSE 8000`**: "marks that our final image has a service listening on port `8000`"; it publishes nothing.
- **`CMD [...]`**: the command, in exec form.

The build, its step lines only:

```console runnable
$ grep -E '^#[0-9]+ (\[|resolve|docker-image|DONE|CACHED|ERROR|exporting|naming|unpacking)|^exit' /home/learner/lab/flask-build.log | grep -v ' sha256:[0-9a-f]* [0-9.]*[kMG]*B / '
#1 [internal] load build definition from Dockerfile
#1 DONE 0.0s
#2 resolve image config for docker-image://docker.io/docker/dockerfile:1
#2 DONE 0.9s
#3 docker-image://docker.io/docker/dockerfile:1@sha256:4edf897a3ffa55b89f906fc8cc78afdb3f1834cc9c7083565e611a8a7d5fe99e
#3 resolve docker.io/docker/dockerfile:1@sha256:4edf897a3ffa55b89f906fc8cc78afdb3f1834cc9c7083565e611a8a7d5fe99e done
#3 DONE 0.1s
#4 [internal] load metadata for docker.io/library/ubuntu:22.04
#4 DONE 1.5s
#5 [internal] load .dockerignore
#5 DONE 0.0s
#6 [internal] load build context
#6 DONE 0.0s
#7 [1/4] FROM docker.io/library/ubuntu:22.04@sha256:5ec03bb3441e8b0bf3b4f9cd4629a1ae763010dc3035bb8da3ae6cf026486401
#7 resolve docker.io/library/ubuntu:22.04@sha256:5ec03bb3441e8b0bf3b4f9cd4629a1ae763010dc3035bb8da3ae6cf026486401 done
#7 DONE 8.4s
#8 [2/4] RUN apt-get update && apt-get install -y python3 python3-pip
#8 DONE 54.0s
#9 [3/4] RUN pip install flask==3.0.*
#9 DONE 3.0s
#10 [4/4] COPY hello.py /
#10 DONE 0.0s
#11 exporting to image
#11 exporting layers
#11 exporting layers 7.6s done
#11 exporting manifest sha256:b7fe30e453384cde4576da998b2927c4d66d9fca9ad94bb063625c415348f0a4 done
#11 exporting config sha256:bd36afcd5a8490fcea54ae9c783e0ecb56134d644c1964f8cd7185774038775c done
#11 exporting attestation manifest sha256:969b42c4777a0161eeb6f6fe6dd4e88464a17e7122e0df5af54fadaf63d98faa done
#11 exporting manifest list sha256:6c33358a15b8a6dec885ce0ca452c93a1be29b58fa977a980620b97b3cd5716a done
#11 naming to docker.io/library/test:latest done
#11 unpacking to docker.io/library/test:latest
#11 unpacking to docker.io/library/test:latest 1.7s done
#11 DONE 9.4s
exit 0
```

- **`#2 resolve image config for docker-image://docker.io/docker/dockerfile:1`** and **`#3 docker-image://docker.io/docker/dockerfile:1@sha256:4edf897a…`**: the syntax directive at work: BuildKit fetched the `docker/dockerfile:1` image and parsed the file with the frontend inside it, before anything else.
- **`#7 [1/4] FROM … ubuntu:22.04@sha256:5ec03bb3…`**, **`8.4s`**: Ubuntu wasn't on this machine, so it was pulled.
- **`#8 [2/4] RUN apt-get …`**, **`54.0s`**, and **`#9 [3/4] RUN pip install …`**, **`3.0s`**: the slow steps.
- **`[4/4] COPY hello.py /`**: four steps; `ENV`, `EXPOSE` and `CMD` are settings.
- **`exporting layers 7.6s`** and **`unpacking … 1.7s`**: compressing the new layers, then unpacking them.

pip warned about running as root:

```console runnable
$ grep -E 'WARNING|Running pip as' /home/learner/lab/flask-build.log | head -3
#9 2.924 WARNING: Running pip as the 'root' user can result in broken permissions and conflicting behaviour with the system package manager. It is recommended to use a virtual environment instead: https://pip.pypa.io/warnings/venv
```

```console runnable
$ docker image ls; docker image inspect test:latest -f '{{json .Config.Env}} {{json .Config.ExposedPorts}} {{json .Config.Cmd}}'
IMAGE            ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22      5291449c3df7       13.4MB         4.21MB
busybox:latest   fd7dc98638c8       6.22MB         1.92MB
nginx:alpine     df221db836e1       93.9MB         27.1MB
test:latest      6c33358a15b8        732MB          206MB
["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin","FLASK_APP=hello"] {"8000/tcp":{}} ["flask","run","--host","0.0.0.0","--port","8000"]
```

- **`732MB`** on disk, **`206MB`** compressed: Ubuntu, Python and Flask, for a 6-line app.
- **`FLASK_APP=hello`** in `Env`, after the base's `PATH`; **`{"8000/tcp":{}}`** in `ExposedPorts`; the `CMD`.

```console runnable
$ docker image history test:latest --format 'table {{.CreatedBy}}\t{{.Size}}' | cut -c1-90
CREATED BY                                      SIZE
CMD ["flask" "run" "--host" "0.0.0.0" "--por…   0B
EXPOSE [8000/tcp]                               0B
ENV FLASK_APP=hello                             0B
COPY hello.py / # buildkit                      8.19kB
RUN /bin/sh -c pip install flask==3.0.* # bu…   6.28MB
RUN /bin/sh -c apt-get update && apt-get ins…   440MB
/bin/sh -c #(nop)  CMD ["/bin/bash"]            0B
/bin/sh -c #(nop) ADD file:58bfc1b17a1e2fc6a…   79.5MB
/bin/sh -c #(nop)  LABEL org.opencontainers.…   0B
/bin/sh -c #(nop)  ARG LAUNCHPAD_BUILD_ARCH     0B
/bin/sh -c #(nop)  ARG RELEASE                  0B
```

- **`440MB`**: the `apt-get` layer, the package lists included; **`6.28MB`**: Flask; **`8.19kB`**: `hello.py`.
- **`RUN /bin/sh -c …`**: a shell-form `RUN` runs through `/bin/sh -c`.
- **`/bin/sh -c #(nop) …`**: Ubuntu's own rows, written by the builder its maintainers used: `#(nop)` marks a step that ran no command, even the `ADD` of its 79.5MB root filesystem.

```console runnable
$ docker run -d --name hello -p 127.0.0.1:8000:8000 test:latest; for i in 1 2 3 4 5 6 7 8 9 10; do curl -s localhost:8000 && break; sleep 0.5; done; echo; docker logs hello 2>&1 | head -8
370f9e0d7b56c1cdb6a11165354e3377f7398933dafeaab6e139bb7cf2ed8a1b
Hello World!
 * Serving Flask app 'hello'
 * Debug mode: off
WARNING: This is a development server. Do not use it in a production deployment. Use a production WSGI server instead.
 * Running on all addresses (0.0.0.0)
 * Running on http://127.0.0.1:8000
 * Running on http://172.17.0.2:8000
Press CTRL+C to quit
172.17.0.1 - - [05/Oct/2026 15:05:27] "GET / HTTP/1.1" 200 -
```

- **`-p 127.0.0.1:8000:8000`**: the docs' publish, on the loopback address only.
- **`Hello World!`**: the app.
- **`Running on all addresses (0.0.0.0)`**: the `--host 0.0.0.0` from `CMD`; a server inside a container must listen on all addresses to be reached through a published port.
- **`172.17.0.1`**: the request came through the bridge's gateway.

The docs call it "a typical workflow", and say the guide's version "isn't production-ready yet": the rest of this module makes it smaller, faster to rebuild and safer.

## Practice

```task
id: hello-img
title: Build your first image
goal: |
  In `~/lab/m04/hello`, create `app.sh` that prints `hello from my image`, and a Dockerfile that starts from `alpine:3.22`, works in `/app`, copies `app.sh` there and runs it with `sh` by default. Build it as `hello-img:1.0`.
hints:
  - The four instructions are `FROM`, `WORKDIR`, `COPY` and `CMD`.
  - "`CMD [\"sh\", \"app.sh\"]` works because `WORKDIR` made `/app` the current directory."
checks:
  - name: The image works in /app
    run: docker image inspect -f '{{.Config.WorkingDir}}' hello-img:1.0
    expect: /app
  - name: Running it prints the message
    run: docker run --rm hello-img:1.0
    expect: hello from my image
  - name: It was built from a Dockerfile in ~/lab/m04/hello
    run: grep -ci '^FROM alpine:3.22' /home/learner/lab/m04/hello/Dockerfile
    expect: "1"
solution: |
  mkdir -p /home/learner/lab/m04/hello && cd /home/learner/lab/m04/hello
  echo 'echo "hello from my image"' > app.sh
  printf 'FROM alpine:3.22\nWORKDIR /app\nCOPY app.sh .\nCMD ["sh", "app.sh"]\n' > Dockerfile
  docker build -t hello-img:1.0 .
  cd ~
```

```exercise
id: site-dockerfile
title: Package a static site
prompt: |
  `~/lab/m04/site` contains `index.html`. Write a Dockerfile that builds an image serving it with `httpd:alpine`, whose web root is `/usr/local/apache2/htdocs/`.

  The checker builds your file as `site:1`, runs it on port 8086 and fetches the page.
file: /home/learner/lab/m04/site/Dockerfile
lang: dockerfile
starter: |
  # serve index.html with Apache
lint:
  - name: Starts from httpd:alpine
    match: '^FROM httpd:alpine'
  - name: Copies the page
    match: '^COPY '
before: |
  mkdir -p /home/learner/lab/m04/site
  printf '<h1>Built by a Dockerfile</h1>\n' > /home/learner/lab/m04/site/index.html
  docker rm -f site-check >/dev/null 2>&1
  cd /home/learner/lab/m04/site && docker build -q -t site:1 . >/dev/null 2>&1 && docker run -d --name site-check -p 8086:80 site:1 >/dev/null 2>&1; sleep 1
checks:
  - name: The image builds and runs
    run: docker inspect -f '{{.State.Running}}' site-check
    expect: "true"
  - name: It serves index.html
    run: wget -qO- localhost:8086
    expect: <h1>Built by a Dockerfile</h1>
solution: |
  # serve index.html with Apache
  FROM httpd:alpine
  COPY index.html /usr/local/apache2/htdocs/
```

```mistakes Common mistakes
- **Forgetting the context argument.** `docker build -t app` fails with `requires 1 argument`. Add `.`.
- **Copying from outside the context.** `../file` and `/etc/file` are both read inside the context. Move the file into the project, or build from a higher folder with `-f`.
- **Building from your home folder.** BuildKit sends only what the Dockerfile uses, but `COPY . .` then copies all of it. Build from the project folder.
- **An uppercase image name.** `repository name must be lowercase`.
- **Expecting a cached rebuild to keep the image ID.** The attestation is new each build, and the ID is the index's digest.
- **Comments at the end of a line.** A `#` after an instruction is part of its arguments.
- **Editing files inside a running container instead of the Dockerfile.** The next build throws those edits away.
```
