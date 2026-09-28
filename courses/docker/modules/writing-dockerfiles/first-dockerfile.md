---
id: first-dockerfile
title: Your first Dockerfile
summary: A Dockerfile is the recipe for an image, and `docker build` follows it. Write one with four instructions, build it into a tagged image, run it, and learn what the build context is and how to read the build output.
minutes: 15
objectives:
  - Write a Dockerfile with `FROM`, `WORKDIR`, `COPY` and `CMD`
  - Build and tag an image with `docker build -t NAME:TAG .`, and use `-f` for another file name
  - Explain the build context, and read BuildKit's build output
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

In [[images-and-registries]] you made an image by hand: run a container, change it, commit it. A **Dockerfile** writes those steps down instead, so anyone can rebuild the image, the same way, at any time. It is a plain text file of instructions, run top to bottom:

```dockerfile
FROM alpine:3.22
WORKDIR /app
COPY app.sh .
CMD ["sh", "app.sh"]
```

| Instruction | What it does |
| --- | --- |
| `FROM alpine:3.22` | Start from this base image. Every Dockerfile begins with `FROM`. |
| `WORKDIR /app` | Create `/app` if needed and make it the current directory for the following instructions and for the container. |
| `COPY app.sh .` | Copy `app.sh` from your project into the image, here into `/app`. |
| `CMD ["sh", "app.sh"]` | The default command, like `-c 'CMD …'` in a commit. |

Instructions are written in capitals by convention. Lines starting with `#` are comments.

## Build it

Create a project folder with an app and the Dockerfile:

```sh
mkdir -p /root/lab/m04/hello && cd /root/lab/m04/hello
echo 'echo "hello from my image"' > app.sh
printf 'FROM alpine:3.22\nWORKDIR /app\nCOPY app.sh .\nCMD ["sh", "app.sh"]\n' > Dockerfile
docker build -t hello-img:1.0 .
docker run --rm hello-img:1.0
```

`docker build -t hello-img:1.0 .` means: build using the Dockerfile in the current folder, send the current folder (`.`) as the **build context**, and name the result `hello-img:1.0`.

```diagram build-flow
```

The output shows each step. In a terminal it is an animated summary; in logs, or with `--progress=plain`, it looks like this:

```console
$ docker build --progress=plain -t hello-img:1.0 .
#0 building with "default" instance using docker driver
#1 [internal] load build definition from Dockerfile
#2 [internal] load metadata for docker.io/library/alpine:3.22
#3 [internal] load .dockerignore
#4 [1/3] FROM docker.io/library/alpine:3.22@sha256:4bcff639…
#5 [internal] load build context
#5 transferring context: 60B done
#6 [2/3] WORKDIR /app
#7 [3/3] COPY app.sh .
#8 exporting to image
#8 naming to docker.io/library/hello-img:1.0 done
$ docker run --rm hello-img:1.0
hello from my image
```

Each numbered step is a unit of work. `[2/3]` is the second of three build steps: `FROM` counts, and instructions that only set configuration, such as `CMD`, do not. `transferring context` shows how much of your folder was sent to the builder, which matters when a folder holds gigabytes you did not mean to include (Lesson 4).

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

## The context and -f

`COPY` sources are always paths **inside the build context**, never absolute paths on your machine. `COPY ../secret.txt .` fails: files outside the context are simply not there. That is a feature, since the builder may even run on another machine.

The Dockerfile is `./Dockerfile` by default. `-f` names another one, and it does not have to be inside the context:

```sh
docker build -f Dockerfile.dev -t hello-img:dev .
```

You can also give a Git URL or a tarball as the context, but a local folder is by far the most common.

```tip Rebuild, do not reinstall
Changed `app.sh`? Run the same `docker build` again. Docker rebuilds only what changed and reuses the rest from its cache, so the second build takes a fraction of a second. Lesson 5 shows how to keep it that way.
```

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

```mistakes
- **Forgetting the context argument.** `docker build -t app` fails with `requires 1 argument`. Add `.`.
- **Copying from outside the context.** Move the file into the project, or build from a higher folder with `-f`.
- **Building from your home folder.** The whole folder is the context. Build from the project folder.
- **Editing files inside a running container instead of the Dockerfile.** The next build throws those edits away.
```

## Practice

```task
id: hello-img
title: Build your first image
goal: |
  In `/root/lab/m04/hello`, create `app.sh` that prints `hello from my image`, and a Dockerfile that starts from `alpine:3.22`, works in `/app`, copies `app.sh` there and runs it with `sh` by default. Build it as `hello-img:1.0`.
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
  - name: It was built from a Dockerfile in /root/lab/m04/hello
    run: grep -ci '^FROM alpine:3.22' /root/lab/m04/hello/Dockerfile
    expect: "1"
solution: |
  mkdir -p /root/lab/m04/hello && cd /root/lab/m04/hello
  echo 'echo "hello from my image"' > app.sh
  printf 'FROM alpine:3.22\nWORKDIR /app\nCOPY app.sh .\nCMD ["sh", "app.sh"]\n' > Dockerfile
  docker build -t hello-img:1.0 .
  cd /root
```

```exercise
id: site-dockerfile
title: Package a static site
prompt: |
  `/root/lab/m04/site` contains `index.html`. Write a Dockerfile that builds an image serving it with `httpd:alpine`, whose web root is `/usr/local/apache2/htdocs/`.

  The checker builds your file as `site:1`, runs it on port 8086 and fetches the page.
file: /root/lab/m04/site/Dockerfile
lang: dockerfile
starter: |
  # serve index.html with Apache
lint:
  - name: Starts from httpd:alpine
    match: '^FROM httpd:alpine'
  - name: Copies the page
    match: '^COPY '
before: |
  mkdir -p /root/lab/m04/site
  printf '<h1>Built by a Dockerfile</h1>\n' > /root/lab/m04/site/index.html
  docker rm -f site-check >/dev/null 2>&1
  cd /root/lab/m04/site && docker build -q -t site:1 . >/dev/null 2>&1 && docker run -d --name site-check -p 8086:80 site:1 >/dev/null 2>&1; sleep 1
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
