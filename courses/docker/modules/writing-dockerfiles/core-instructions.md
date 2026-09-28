---
id: core-instructions
title: RUN, ENV, ARG, LABEL, EXPOSE
summary: Beyond copying files, a Dockerfile runs commands, sets configuration and documents the image. Learn the instructions you will use in almost every Dockerfile, and which of them survive into the running container and which exist only while the image builds.
minutes: 16
objectives:
  - Run build commands with `RUN`, in shell form and exec form
  - Tell `ENV` (kept in the image) from `ARG` (build time only), and pass `--build-arg`
  - Label images with `LABEL` and the standard OCI keys, and document ports with `EXPOSE`
  - Choose `COPY` over `ADD` unless you need what only `ADD` does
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

## RUN: execute a command at build time

`RUN` runs a command inside the image being built and keeps whatever it changed as a new layer. It is how software gets installed:

```dockerfile
FROM alpine:3.22
RUN apk add --no-cache curl
RUN mkdir -p /srv && echo "served by python" > /srv/index.html
```

It comes in two forms:

- **Shell form**, `RUN mkdir -p /srv && echo hi > /srv/f`, runs through `/bin/sh -c`, so `&&`, pipes, redirects and `$VARIABLES` work.
- **Exec form**, `RUN ["mkdir", "-p", "/srv"]`, runs the program directly with no shell: no expansion, no pipes. It is written as a JSON array with double quotes.

For `RUN`, shell form is usual. The difference matters much more for `CMD` and `ENTRYPOINT`, in the next lesson.

Each `RUN` makes a layer, and a file deleted in a later layer still takes space in the earlier one. Clean up **in the same `RUN`** that created the mess:

```dockerfile
RUN apk add --no-cache build-base && make && apk del build-base
```

```tip Heredocs for long RUN steps
Long `RUN` lines with `&& \` continuations are hard to read. Lesson 6 shows `RUN <<EOF` heredocs, which let you write a script inside the Dockerfile.
```

## ENV and ARG

Both set variables, but they live for different amounts of time:

| | `ENV KEY=value` | `ARG KEY=default` |
| --- | --- | --- |
| Available to later build steps | yes | yes |
| Stored in the image, visible in containers | **yes** | no |
| Can be set on the command line | at run time, with `-e` | at build time, with `--build-arg` |

```dockerfile
FROM alpine:3.22
ARG APP_VERSION=1.0
ENV APP_VERSION=${APP_VERSION}
RUN echo "built $APP_VERSION" > /build-info.txt
CMD ["cat", "/build-info.txt"]
```

```console
$ docker build --build-arg APP_VERSION=2.5 -t argdemo .
$ docker run --rm argdemo
built 2.5
$ docker run --rm argdemo printenv APP_VERSION
2.5
```

`ARG` gives a build a parameter with a default. Copying it into `ENV`, as above, is the usual way to make a build-time value visible at run time.

```warning ARG is not secret either
Every `RUN` after an `ARG` records the argument's value in the image history, whether the command uses it or not: `docker image history --no-trunc` shows `RUN |1 APP_VERSION=2.5 /bin/sh -c …`. Never pass passwords or tokens with `--build-arg`. [[buildkit-builds]] covers build secrets.
```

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

## LABEL and EXPOSE

`LABEL` attaches metadata to the image, exactly like `--label` did for containers in [[configuring-containers]]. Use the standard **OCI keys** so tools understand them:

```dockerfile
LABEL org.opencontainers.image.title="py-web" \
      org.opencontainers.image.version="1.0" \
      org.opencontainers.image.source="https://github.com/example/py-web"
```

`EXPOSE 8000` records that the app listens on port 8000. As [[configuring-containers]] showed, it publishes nothing by itself; it documents the port and lets `-P` find it. Both end up in the image config, here for an image built with the three labels above and `EXPOSE 8000`:

```console
$ docker image inspect -f '{{json .Config.Labels}} {{json .Config.ExposedPorts}}' py-web
{"org.opencontainers.image.source":"https://github.com/example/py-web","org.opencontainers.image.title":"py-web","org.opencontainers.image.version":"1.0"} {"8000/tcp":{}}
```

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

Both copy files into the image. `ADD` can also download a URL, check out a Git repository, and unpack a local `.tar` archive into the destination. Those extra features are exactly why the docs recommend `COPY` for ordinary files: it does one predictable thing. Reach for `ADD` only when you want the extraction or the remote source, for example `ADD --checksum=sha256:… https://example.com/tool.tar.gz /opt/`.

`COPY` has useful options of its own:

- `COPY --chown=1000:1000 app/ /srv/app/` sets the owner of the copied files.
- `COPY --chmod=755 run.sh /usr/local/bin/` sets their mode.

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

```mistakes
- **Cleaning up in a separate `RUN`.** The files are still in the earlier layer. Clean up in the same step.
- **Expecting `ARG` values inside containers.** Copy them into `ENV` if the app needs them.
- **Passing secrets with `ARG` or `ENV`.** Both leak through `docker image history` or `docker inspect`.
- **Using `ADD` for local files.** Use `COPY`, unless you need extraction or a remote source.
- **Single quotes in exec form.** `RUN ['echo', 'hi']` is not valid JSON, so Docker treats it as shell form.
```

## Practice

```task
id: py-web
title: A small web image
goal: |
  In `/root/lab/m04/pyweb`, write a Dockerfile and build it as `py-web:1.0`:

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
  mkdir -p /root/lab/m04/pyweb && cd /root/lab/m04/pyweb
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
  cd /root
```

```exercise
id: version-arg
title: A version you set at build time
prompt: |
  Write a Dockerfile, based on `alpine:3.22`, with a build argument `APP_VERSION` that defaults to `1.0`. The value must be available **in the running container** as the environment variable `APP_VERSION`, and the image's default command must print `version <value>`.

  The checker builds it twice: once without build arguments, once with `--build-arg APP_VERSION=2.5`.
file: /root/lab/m04/version/Dockerfile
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
    run: cd /root/lab/m04/version && docker build -q -t version-check:default . >/dev/null && docker run --rm version-check:default
    expect: version 1.0
  - name: --build-arg APP_VERSION=2.5 prints version 2.5
    run: cd /root/lab/m04/version && docker build -q --build-arg APP_VERSION=2.5 -t version-check:2.5 . >/dev/null && docker run --rm version-check:2.5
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
