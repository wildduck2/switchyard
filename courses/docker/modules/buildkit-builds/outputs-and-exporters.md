---
id: outputs-and-exporters
title: Build outputs and exporters
summary: A build does not have to end as an image in your image store. BuildKit can push the result straight to a registry, write its files into a folder, or pack them into a tar file. Learn the exporters, the `--output` flag, and the `FROM scratch` export stage that turns Docker into a portable build tool.
minutes: 14
objectives:
  - Name the exporters and what each produces
  - Push while building with `--push`, and know what `--load` does
  - Write build results to a folder or tar file with `--output`
  - Combine `--target` and a `FROM scratch` stage to export only the files you want
sources:
  - title: Exporters overview
    url: https://docs.docker.com/build/exporters/
  - title: Local and tar exporters
    url: https://docs.docker.com/build/exporters/local-tar/
  - title: Image and registry exporters
    url: https://docs.docker.com/build/exporters/image-registry/
resources:
  - title: "docker buildx build: --output"
    url: https://docs.docker.com/reference/cli/docker/buildx/build/#output
    kind: reference
    note: "Every exporter option in one place: dest, name, push, compression, platform-split and more."
  - title: "OCI and Docker exporters"
    url: https://docs.docker.com/build/exporters/oci-docker/
    kind: docs
    note: "Write an image as an OCI layout or a docker load tarball without touching the image store."
  - title: "OCI image layout specification"
    url: https://github.com/opencontainers/image-spec/blob/main/image-layout.md
    kind: spec
    note: "What the oci exporter writes: the folder format that tools like skopeo and crane read."
  - title: "Bake"
    url: https://docs.docker.com/build/bake/
    kind: docs
    note: "Describe several targets and their outputs in one file, and build them together."
---

## Where a build result can go

Every build ends with an **exporter**, which decides what happens to the result. So far you used one without naming it: with the default `docker` driver, the image lands in the image store. There are more:

| Exporter | Produces | Shorthand |
| --- | --- | --- |
| `image` | an image, optionally pushed with `push=true` | |
| `registry` | an image pushed to a registry: `image` with `push=true` | `--push` |
| `docker` | an image loaded into the image store | `--load` |
| `local` | the result's files, in a folder | `-o out` |
| `tar` | the result's files, in a tar archive | |
| `oci` | an OCI image layout, as a tar file or folder | |
| `cacheonly` | nothing; only fills the build cache | |

```diagram exporters
```

## Push while building

`--push` builds and pushes in one step. The tag must include the registry:

```sh
docker build -t localhost:5000/learn/site:2.0 --push .
```

Under the hood that is `--output type=registry,name=localhost:5000/learn/site:2.0`, the `image` exporter with `push=true`. With the default builder on the containerd image store, the image also stays in your image store. With a `docker-container` builder it only goes to the registry, unless you add `--load` too.

Pushing from the build is how CI publishes multi-platform images: the classic image store cannot hold one, and even the containerd store would only have to push it again.

```quiz
id: push-shorthand
question: What does `--push` need to know that `-t app:1` does not tell it?
options:
  - Which Dockerfile to use
  - text: Which registry to push to, so the tag must start with a registry host, like `localhost:5000/app:1`
    correct: true
  - The platform
  - Nothing, it pushes to the last registry used
explain: Without a host, the name means Docker Hub (`docker.io/library/app` or `docker.io/<you>/app`).
```

## Files instead of images

The `local` and `tar` exporters skip the image entirely and write the result's **files**:

```sh
docker build --output type=local,dest=out .       # a folder
docker build -o out .                             # the same, shorter
docker build --output type=tar,dest=out.tar .     # a tar archive
docker build -o - . > out.tar                     # tar to standard output
```

Exported naively, the result is the whole filesystem of the final stage: `bin`, `etc`, `usr` and everything else from the base image. To export only what you built, add a stage that contains nothing else:

```dockerfile
FROM alpine:3.22 AS gen
RUN echo "report generated in build" > /report.txt

FROM scratch AS export
COPY --from=gen /report.txt /
```

```console
$ docker build --target export --output type=local,dest=out .
$ ls out
report.txt
```

This pattern turns Docker into a reproducible build tool: compile a binary, generate docs, run a code generator, all with pinned toolchains in containers, and get plain files on your machine. For a multi-platform build, the local exporter writes one subfolder per platform, such as `out/linux_amd64` and `out/linux_arm64`.

`--output` can also be given **several times** to send one build to several places at once, for example `-o out -o type=tar,dest=out.tar`.

```quiz
id: export-whole-fs
question: A Dockerfile's final stage is `FROM alpine:3.22` plus one `COPY app /usr/local/bin/`. What does `docker build -o out .` write?
options:
  - Only `app`
  - text: Alpine's whole filesystem, with `app` in `out/usr/local/bin/`
    correct: true
  - A tar file
  - Nothing without `--target`
explain: The local exporter writes everything in the result. Use a `FROM scratch` stage to export only your files.
```

```command
id: export-cmd
question: Build the stage named `export` in the current folder and write its files into the folder `out`.
accept:
  - docker build --target export --output type=local,dest=out .
  - docker build --target export -o out .
  - docker build --target export --output out .
  - docker build -o out --target export .
  - docker buildx build --target export -o out .
pattern: '^docker (buildx )?build (--target[ =]export (-o|--output)[ =](type=local,dest=)?out|(-o|--output)[ =](type=local,dest=)?out --target[ =]export) \.$'
```

```mistakes
- **Exporting without `--target` and a scratch stage**, then wondering why `out` holds an entire Linux filesystem.
- **Exporting into the build context without ignoring it.** The next build sends `out` as context. Add it to `.dockerignore`.
- **`--push` with a tag that has no registry host**, which means Docker Hub.
- **Expecting `--output type=local` to also tag an image.** It does not. Add another `--output`, or `--load`, if you need both.
```

## Practice

```task
id: export-report
title: Export a file from a build
goal: |
  In `/root/lab/m05/export`, write a Dockerfile with a stage `gen` based on `alpine:3.22` that writes `/report.txt` containing `report generated in build`, and a stage `export` that is `FROM scratch` and copies only that file. Export it into `/root/lab/m05/export/out` with the local exporter.
hints:
  - "`docker build --target export --output type=local,dest=out .`"
checks:
  - name: out/report.txt has the report
    run: cat /root/lab/m05/export/out/report.txt
    expect: report generated in build
  - name: out holds only report.txt
    run: ls -A /root/lab/m05/export/out
    expect: report.txt
solution: |
  mkdir -p /root/lab/m05/export && cd /root/lab/m05/export
  cat > Dockerfile <<'EOF'
  FROM alpine:3.22 AS gen
  RUN echo "report generated in build" > /report.txt
  FROM scratch AS export
  COPY --from=gen /report.txt /
  EOF
  docker build --target export --output type=local,dest=out .
  cd /root
```

```task
id: push-site
title: Build and push in one step
goal: |
  The button below makes sure `/root/lab/m05/site` has the two-stage site Dockerfile from Lesson 2 and that `registry:3` runs as `registry` on port 5000. Build that Dockerfile and push the result straight to the registry as `localhost:5000/learn/site:2.0`, in **one** `docker build` command.
hints:
  - "`docker build -t localhost:5000/learn/site:2.0 --push .`"
setup: |
  mkdir -p /root/lab/m05/site && cd /root/lab/m05/site
  [ -f Dockerfile ] || cat > Dockerfile <<'EOF'
  FROM node:22-alpine AS build
  RUN mkdir /out && node -e "require('fs').writeFileSync('/out/index.html', '<h1>built by node ' + process.version + '</h1>\n')"
  FROM nginx:alpine
  COPY --from=build /out/index.html /usr/share/nginx/html/
  EOF
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null; sleep 1
checks:
  - name: The registry lists the tag 2.0
    run: curl -s localhost:5000/v2/learn/site/tags/list | jq -r '.tags | index("2.0") != null'
    expect: "true"
  - name: Pulled back from the registry, it serves the node-built page
    run: docker run --rm --pull always localhost:5000/learn/site:2.0 cat /usr/share/nginx/html/index.html
    match: '<h1>built by node v22\.\d+\.\d+</h1>'
solution: |
  cd /root/lab/m05/site
  docker build -t localhost:5000/learn/site:2.0 --push .
  cd /root
```

```exercise
id: artifacts-stage
title: Add an artifacts stage
prompt: |
  This Dockerfile builds a small release into `/out` and serves it with nginx. Add a stage named `artifacts` so that

  - `docker build --target artifacts -o dist .` writes **only** `index.html` and `version.txt` into `dist`, at its top level
  - a plain `docker build .` still produces the nginx image

  The checker runs both builds.
file: /root/lab/m05/artifacts/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22 AS build
  RUN mkdir /out && echo '<h1>release</h1>' > /out/index.html && echo 1.4.0 > /out/version.txt

  FROM nginx:alpine
  COPY --from=build /out/ /usr/share/nginx/html/
lint:
  - name: Has a scratch stage named artifacts
    match: '^FROM scratch AS artifacts'
checks:
  - name: The artifacts export holds exactly index.html and version.txt
    run: cd /root/lab/m05/artifacts && rm -rf dist && docker build -q --target artifacts -o dist . >/dev/null 2>&1; ls -A dist 2>/dev/null | tr '\n' ' '
    expect: index.html version.txt
  - name: The exported version is 1.4.0
    run: cat /root/lab/m05/artifacts/dist/version.txt
    expect: 1.4.0
  - name: A plain build is still the nginx image
    run: cd /root/lab/m05/artifacts && docker build -q -t artifacts-check . >/dev/null && docker run --rm artifacts-check sh -c 'command -v nginx >/dev/null && cat /usr/share/nginx/html/version.txt'
    expect: 1.4.0
solution: |
  FROM alpine:3.22 AS build
  RUN mkdir /out && echo '<h1>release</h1>' > /out/index.html && echo 1.4.0 > /out/version.txt

  FROM scratch AS artifacts
  COPY --from=build /out/ /

  FROM nginx:alpine
  COPY --from=build /out/ /usr/share/nginx/html/
```
