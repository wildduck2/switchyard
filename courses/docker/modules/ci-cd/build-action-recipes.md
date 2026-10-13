---
id: build-action-recipes
title: Load, hand over, pin and check in a workflow
summary: "Four short pages of Docker's GitHub Actions docs each solve one problem around build-push-action: getting the image into the runner's Docker for a later step, carrying it to another job without a registry, replacing a base image with a named context, and failing a workflow on build check warnings. This lesson runs every one of them with act and reads what the actions ran: the builder that setup-buildx-action creates and removes, the tarball that `load` sends to the Engine, the docker exporter's two formats and its refusal of several platforms, why a docker-container builder cannot see the image store while the docker driver can, the `network=host` builder that reaches a registry on `localhost`, and the different errors of `call: check` in build-push-action and bake-action."
minutes: 30
objectives:
  - Load an image built in a workflow into the runner's Docker, and know what `load` does with each driver
  - Hand an image from one job to another as a tarball, and know why that works for one platform only
  - Replace an image a Dockerfile uses with `build-contexts`, from a registry, the image store or a local registry
  - Fail a workflow on build check warnings with build-push-action and with bake-action
sources:
  - title: "GitHub Actions: export to Docker"
    url: https://docs.docker.com/build/ci/github-actions/export-docker/
  - title: "GitHub Actions: share built image between jobs"
    url: https://docs.docker.com/build/ci/github-actions/share-image-jobs/
  - title: "GitHub Actions: named contexts"
    url: https://docs.docker.com/build/ci/github-actions/named-contexts/
  - title: "GitHub Actions: build checks"
    url: https://docs.docker.com/build/ci/github-actions/checks/
resources:
  - title: "docker/build-push-action"
    url: https://github.com/docker/build-push-action
    kind: tool
    note: "The `load`, `outputs`, `build-contexts` and `call` inputs, and the `metadata` output."
  - title: "docker/bake-action"
    url: https://github.com/docker/bake-action
    kind: tool
    note: "The `source`, `targets` and `call` inputs."
  - title: "Storing workflow data as artifacts"
    url: https://docs.github.com/en/actions/tutorials/store-and-share-data
    kind: guide
    note: "upload-artifact and download-artifact, which carry files between jobs on GitHub."
---

## Four recipes

The earlier lessons built and pushed. Docker's docs have four more pages about build-push-action, one problem each:

| Page | Problem | Input |
| --- | --- | --- |
| Export to Docker | a later step needs the image in `docker images` | `load: true` |
| Share image between jobs | another job needs the image, and nothing should be pushed | `outputs: type=docker,dest=…` |
| Named contexts | the Dockerfile's base image must be replaced by another one | `build-contexts` |
| Build checks | the workflow must fail on Dockerfile warnings | `call: check` |

Everything below runs with act in `~/lab/ci/rec`, a Git repository on node1. As in the earlier lessons, each workflow starts with `actions/checkout` and builds `context: .`: the docs' examples leave out both, so build-push-action builds the **Git context**, the commit fetched from GitHub, which act cannot reach.

## Into the image store: `load`

```console runnable
$ cat Dockerfile .github/workflows/load.yml
FROM alpine:3.22
RUN echo "built in CI" > /msg
CMD ["cat", "/msg"]
name: load

on:
  push:

jobs:
  docker:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7

      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@v4

      - name: Build
        uses: docker/build-push-action@v7
        with:
          context: .
          load: true
          tags: lab/myimage:latest

      - name: Inspect
        run: |
          docker image inspect lab/myimage:latest --format '{{.Id}} {{.Config.Cmd}}'
          docker run --rm lab/myimage:latest
```

The last step needs the image in the runner's Docker. Run it and read what the actions did:

```console runnable
$ act push -W .github/workflows/load.yml > load.log 2>&1; echo "exit $?"
exit 0
$ grep -E "Run Main|Success - Main|Job " load.log
[load/docker] ⭐ Run Main actions/checkout@v7
[load/docker]   ✅  Success - Main actions/checkout@v7 [1.819375ms]
[load/docker] ⭐ Run Main Set up Docker Buildx
[load/docker]   ✅  Success - Main Set up Docker Buildx [4.169223086s]
[load/docker] ⭐ Run Main Build
[load/docker]   ✅  Success - Main Build [4.427567252s]
[load/docker] ⭐ Run Main Inspect
[load/docker]   ✅  Success - Main Inspect [189.172791ms]
[load/docker] 🏁  Job succeeded
$ grep -o "docker buildx create --name [^ ]* --driver [^ ]*" load.log
docker buildx create --name builder-0deb8a5a-9e8b-42ea-8451-dd9089ede560 --driver docker-container
$ grep -o "docker buildx build .*" load.log
docker buildx build --iidfile /home/learner/.cache/act/caca7fa6dd446f50/tmp/docker-actions-toolkit-lHjdKA/build-iidfile-9c5c15b364.txt --tag lab/myimage:latest --load --metadata-file /home/learner/.cache/act/caca7fa6dd446f50/tmp/docker-actions-toolkit-lHjdKA/build-metadata-620ed03bcc.json .
```

- `setup-buildx-action` created a builder of its own, `builder-<uuid>`, with the **docker-container** driver: BuildKit runs in a container of the runner's Docker (the command line goes on with flags that allow the `security.insecure` and `network.host` entitlements).
- `build-push-action` turned `load: true` into `--load`, and `tags` into `--tag`. It added `--iidfile` and `--metadata-file` to read the image ID and the metadata back into its outputs.

The build's own output shows what `--load` means with that driver:

```console runnable
$ sed -n "/Run Main Build/,/Success - Main Build/p" load.log | grep -E "\| #[0-9]"
[load/docker]   | #0 building with "builder-0deb8a5a-9e8b-42ea-8451-dd9089ede560" instance using docker-container driver
[load/docker]   | #1 [internal] load build definition from Dockerfile
[load/docker]   | #1 transferring dockerfile: 104B done
[load/docker]   | #1 DONE 0.0s
[load/docker]   | #2 [internal] load metadata for docker.io/library/alpine:3.22
[load/docker]   | #2 DONE 1.9s
[load/docker]   | #3 [internal] load .dockerignore
[load/docker]   | #3 transferring context: 2B done
[load/docker]   | #3 DONE 0.0s
[load/docker]   | #4 [1/2] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
[load/docker]   | #4 resolve docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 done
…
[load/docker]   | #4 extracting sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306 0.1s done
[load/docker]   | #4 DONE 1.9s
[load/docker]   | #5 [2/2] RUN echo "built in CI" > /msg
[load/docker]   | #5 DONE 0.1s
[load/docker]   | #6 importing to docker
[load/docker]   | #6 DONE 0.0s
[load/docker]   | #7 exporting to oci image format
[load/docker]   | #7 exporting layers 0.0s done
[load/docker]   | #7 exporting manifest sha256:97716f8d561861e3c4dc3edee6de136b77f4a122d53f2c8c78b9ac1ca2f67096 done
[load/docker]   | #7 exporting config sha256:cd00bc1bef88c4d9548efc65f8de0c91392cc3faadb269c432a68d455c19500a done
[load/docker]   | #7 sending tarball 0.1s done
[load/docker]   | #7 DONE 0.1s
[load/docker]   | #8 resolving provenance for metadata file
[load/docker]   | #8 DONE 0.0s
```

- The builder runs in its own container with its own storage, so the result has to be sent back: `exporting to oci image format` packs it as a tarball, `sending tarball` streams it to buildx, and `importing to docker` hands it to the Engine, which loads it as `docker load` would.
- `#8 resolving provenance for metadata file` fills the provenance part of the metadata file; nothing is attached to the image.

```console runnable
$ grep -A3 "Run Main Inspect" load.log
[load/docker] ⭐ Run Main Inspect
[load/docker]   | sha256:97716f8d561861e3c4dc3edee6de136b77f4a122d53f2c8c78b9ac1ca2f67096 [cat /msg]
[load/docker]   | built in CI
[load/docker]   ✅  Success - Main Inspect [189.172791ms]
$ grep -o "docker buildx rm .*" load.log
docker buildx rm builder-0deb8a5a-9e8b-42ea-8451-dd9089ede560
$ docker image ls lab/myimage --format "{{.Repository}}:{{.Tag}} {{.ID}}"
lab/myimage:latest 97716f8d5618
```

- The image is in the Engine: its ID is the manifest digest from `exporting manifest`, since the containerd image store names images by their manifest.
- The post step of `setup-buildx-action` removed the builder at the end of the job, so a runner does not keep builders from old runs.

Without `load` (or `push`, or `outputs`), a docker-container builder keeps the result in its cache only:

```console runnable
$ docker buildx create --name nooutput >/dev/null && docker buildx build --builder nooutput -t lab/nothing . 2>&1 | grep -A1 WARNING; docker image ls -q lab/nothing | wc -l; docker buildx rm nooutput
WARNING: No output specified with docker-container driver. Build result will only remain in the build cache. To push result image into registry use --push or to load image into docker use --load
0
nooutput removed
```

- The build succeeded, with that warning, and the Engine has no `lab/nothing`. With the **docker** driver the result would be in the image store anyway, since that builder is the Engine's own.

```diagram build-result-paths
caption: "A docker-container builder sends its result somewhere only when told to, and never reads the Engine's images; the docker driver's builder is part of the Engine."
```

## To another job: a tarball

(from the docs) "As each job is isolated in its own runner, you can't use your built image between jobs, except if you're using self-hosted runners or Docker Build Cloud." The docs' answer is to write the image to a file and pass the file on with GitHub's artifact actions:

```yaml
      - name: Build and export
        uses: docker/build-push-action@v7
        with:
          tags: myimage:latest
          outputs: type=docker,dest=${{ runner.temp }}/myimage.tar

      - name: Upload artifact
        uses: actions/upload-artifact@v4
        with:
          name: myimage
          path: ${{ runner.temp }}/myimage.tar

  use:
    runs-on: ubuntu-latest
    needs: build
    steps:
      - name: Download artifact
        uses: actions/download-artifact@v4
        with:
          name: myimage
          path: ${{ runner.temp }}

      - name: Load image
        run: |
          docker load --input ${{ runner.temp }}/myimage.tar
          docker image ls -a
```

The artifact actions need GitHub's artifact service, and the sandbox does not carry them. Both of act's jobs run on node1, so the lab hands the file over through a folder instead; the Docker side is the same:

```console runnable
$ cat .github/workflows/share.yml
name: share

on:
  push:

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7

      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@v4

      - name: Build and export
        uses: docker/build-push-action@v7
        with:
          context: .
          tags: lab/shared:latest
          outputs: type=docker,dest=${{ runner.temp }}/myimage.tar

      - name: Hand over
        run: |
          echo "runner.temp is ${{ runner.temp }}"
          ls -l ${{ runner.temp }}/myimage.tar
          docker image ls -q lab/shared | wc -l
          mkdir -p /home/learner/lab/ci/artifacts && cp ${{ runner.temp }}/myimage.tar /home/learner/lab/ci/artifacts/

  use:
    runs-on: ubuntu-latest
    needs: build
    steps:
      - name: Load image
        run: |
          echo "runner.temp is ${{ runner.temp }}"
          docker load --input /home/learner/lab/ci/artifacts/myimage.tar
          docker image ls lab/shared
```

```console runnable
$ act push -W .github/workflows/share.yml > share.log 2>&1; echo "exit $?"
exit 0
$ grep -E "Run Main|Success - Main|Job |runner.temp is|-rw-|\| 0|Loaded image|\| .*lab/shared:latest" share.log | grep -v image.name
[share/build] ⭐ Run Main actions/checkout@v7
[share/build]   ✅  Success - Main actions/checkout@v7 [2.196167ms]
[share/build] ⭐ Run Main Set up Docker Buildx
[share/build]   ✅  Success - Main Set up Docker Buildx [4.110891585s]
[share/build] ⭐ Run Main Build and export
[share/build]   | [command]/usr/bin/docker buildx build --iidfile /home/learner/.cache/act/b5bd8f60cac03f5a/tmp/docker-actions-toolkit-JdNiMP/build-iidfile-9edc8a3152.txt --output type=docker,dest=/home/learner/.cache/act/b5bd8f60cac03f5a/tmp/myimage.tar --tag lab/shared:latest --metadata-file /home/learner/.cache/act/b5bd8f60cac03f5a/tmp/docker-actions-toolkit-JdNiMP/build-metadata-4be0219e8b.json .
[share/build]   ✅  Success - Main Build and export [4.34406896s]
[share/build] ⭐ Run Main Hand over
[share/build]   | runner.temp is /home/learner/.cache/act/b5bd8f60cac03f5a/tmp
[share/build]   | -rw-r--r-- 1 learner learner 4132864 Sep 30 06:57 /home/learner/.cache/act/b5bd8f60cac03f5a/tmp/myimage.tar
[share/build]   | 0
[share/build]   ✅  Success - Main Hand over [9.53825ms]
[share/build] 🏁  Job succeeded
[share/use  ] ⭐ Run Main Load image
[share/use  ]   | runner.temp is /home/learner/.cache/act/5cc805b543d86b15/tmp
[share/use  ]   | Loaded image: lab/shared:latest
[share/use  ]   | lab/shared:latest
[share/use  ]   ✅  Success - Main Load image [51.242625ms]
[share/use  ] 🏁  Job succeeded
```

- `outputs` became `--output type=docker,dest=…`, and the build wrote a 4 MB file. The Engine has no `lab/shared` after the build job (`0`): `dest` sends the result to a file, not to the image store.
- `runner.temp` is a different folder in each job, even on the same machine: never count on one job's files being there for the next. That is why the docs use artifacts.
- `use` ran after `build` because of `needs: build`, and `docker load` read the tarball back with its tag.

The file holds the image twice over:

```console runnable
$ tar -tf /home/learner/lab/ci/artifacts/myimage.tar | sort
blobs/
blobs/sha256/
blobs/sha256/16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
blobs/sha256/1b8689f202db54d3c23b72f4fb7cf3807ef87854cb7c47caa5b2167e0edcfb01
blobs/sha256/26e37e384c3bf8996f75cca4cdfa275dc1ce7ef975c333d48959b372a89a0467
blobs/sha256/74686cca54c03d1db934d7beb5905e060ab17c02e1c820938d75a213f805cc44
index.json
manifest.json
oci-layout
$ tar -xOf /home/learner/lab/ci/artifacts/myimage.tar manifest.json | jq .
[
  {
    "Config": "blobs/sha256/1b8689f202db54d3c23b72f4fb7cf3807ef87854cb7c47caa5b2167e0edcfb01",
    "RepoTags": [
      "lab/shared:latest"
    ],
    "Layers": [
      "blobs/sha256/16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306",
      "blobs/sha256/26e37e384c3bf8996f75cca4cdfa275dc1ce7ef975c333d48959b372a89a0467"
    ]
  }
]
```

- `oci-layout`, `index.json` and `blobs/` make an OCI image layout; `manifest.json` is the index `docker load` has always read, with `RepoTags` for the name and the blob paths of the config and the two layers (alpine's and the `RUN`'s).

(from the docs) "This workflow supports only single-platform images because the Docker exporter doesn't support manifest lists." Asking it for two platforms:

```console runnable
$ docker buildx create --name twoplat --driver docker-container >/dev/null && docker buildx build --builder twoplat --platform linux/amd64,linux/arm64 -o type=docker,dest=/home/learner/lab/ci/two.tar -f- . <<< "FROM alpine:3.22"; echo "exit $?"
#0 building with "twoplat" instance using docker-container driver

#1 [internal] booting buildkit
#1 pulling image moby/buildkit:buildx-stable-1
#1 pulling image moby/buildkit:buildx-stable-1 1.7s done
#1 creating container buildx_buildkit_twoplat0
#1 creating container buildx_buildkit_twoplat0 0.3s done
#1 DONE 2.0s
ERROR: failed to build: docker exporter does not support exporting manifest lists, use the oci exporter instead
exit 1
$ docker buildx build --builder twoplat --platform linux/amd64,linux/arm64 -o type=oci,dest=/home/learner/lab/ci/two-oci.tar -f- . <<< "FROM alpine:3.22" 2>&1 | tail -3; echo "exit $?"
#7 resolve docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 done
#7 sha256:53f8f5e03afd86ade91b7aa57a749f5a3d1419c113be5d8c10e7ee61bb5ab887 3.79MB / 3.79MB 2.4s done
#7 DONE 2.4s
exit 0
$ docker load --input /home/learner/lab/ci/two-oci.tar; echo "exit $?"
Loaded image ID: sha256:383adc699d2b7b57f4303aa5f4aac6010f9b0a23eb4f0cf982903d2e5a1bdebd
exit 0
```

- The docker exporter refuses at once, and names the alternative. (The Dockerfile has no `RUN`, so building for `linux/amd64` on this arm64 node needs no emulation.)
- The **oci** exporter wrote both platforms, and the containerd image store loaded the tarball. No tag was given to the build, so `docker load` reports only an ID. For a multi-platform image the docs push to a registry instead, which also keeps each platform addressable by digest.

```quiz
id: runner-temp-handover
question: "Job `build` writes `${{ runner.temp }}/app.tar`, and job `use` has `needs: build` and runs `docker load --input ${{ runner.temp }}/app.tar`. On GitHub-hosted runners, what happens?"
options:
  - text: "`docker load` fails: `use` runs on another runner, and its `runner.temp` is empty"
    correct: true
  - "It works, because `needs` copies `runner.temp` to the next job"
  - "It works, because `runner.temp` is shared by all jobs of a workflow"
  - "It works only with `load: true` in the build job"
explain: "Each job gets a fresh runner, and even on one machine each job has its own `runner.temp`. Upload the file as an artifact and download it in the next job."
```

```quiz
id: docker-exporter-platforms
question: "A build-push-action step has `platforms: linux/amd64,linux/arm64` and `outputs: type=docker,dest=/tmp/app.tar`. What happens?"
options:
  - text: "The build fails: the docker exporter does not support manifest lists"
    correct: true
  - "The tarball holds the runner's platform only"
  - "The tarball holds both platforms, and `docker load` picks one"
  - "The build is pushed instead"
explain: "Use `type=oci,dest=…` for a multi-platform tarball, or push to a registry."
```

## Named contexts

A **named context** is an extra build context with a name. A `FROM` or `COPY --from` that uses the name gets the context instead: (from the docs) "When Dockerfile defines a stage with the same name it's overwritten." `build-contexts` takes one `name=source` per line, and the source can be `docker-image://`, a folder, a Git URL or an HTTP URL.

### Pinning an image

```console runnable
$ cat pin/Dockerfile .github/workflows/pin.yml
# syntax=docker/dockerfile:1
FROM alpine
RUN cat /etc/alpine-release
CMD ["cat", "/etc/alpine-release"]
name: pin

on:
  push:

jobs:
  docker:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7

      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@v4

      - name: Build
        uses: docker/build-push-action@v7
        with:
          context: pin
          build-contexts: |
            alpine=docker-image://alpine:3.21
          load: true
          tags: lab/pinned:latest

      - name: Run
        run: docker run --rm lab/pinned:latest
```

```console runnable
$ act push -W .github/workflows/pin.yml > pin.log 2>&1; echo "exit $?"
exit 0
$ grep -o "docker buildx build .*" pin.log
docker buildx build --build-context alpine=docker-image://alpine:3.21 --iidfile /home/learner/.cache/act/0b50d8063fe3fa54/tmp/docker-actions-toolkit-gceEIf/build-iidfile-049e1d20b4.txt --tag lab/pinned:latest --load --metadata-file /home/learner/.cache/act/0b50d8063fe3fa54/tmp/docker-actions-toolkit-gceEIf/build-metadata-39d18d293f.json pin
$ grep -E "#4 |#6 \[|#6 resolve|#7 " pin.log
[pin/docker]   | #4 [context alpine] load metadata for alpine:3.21
[pin/docker]   | #4 DONE 1.1s
[pin/docker]   | #6 [context alpine] alpine:3.21
[pin/docker]   | #6 resolve docker.io/library/alpine:3.21
[pin/docker]   | #6 resolve docker.io/library/alpine:3.21 0.2s done
[pin/docker]   | #7 [1/2] RUN cat /etc/alpine-release
[pin/docker]   | #7 0.031 3.21.8
[pin/docker]   | #7 DONE 0.1s
$ grep -A1 "Run Main Run" pin.log
[pin/docker] ⭐ Run Main Run
[pin/docker]   | 3.21.8
```

- `build-contexts` became `--build-context alpine=docker-image://alpine:3.21`.
- The steps labelled `[context alpine]` resolved `alpine:3.21`, and the `RUN` printed `3.21.8`: the Dockerfile's `FROM alpine`, which alone would mean `alpine:latest`, was replaced without editing it.

### An image built in an earlier step

The docs' second recipe builds a base image and uses it in the next step. The base image's source is `{{defaultContext}}:base` in the docs, the `base` folder of the Git context; here it is `context: base`:

```console runnable
$ cat base/Dockerfile Dockerfile.app .github/workflows/base.yml
FROM alpine:3.22
RUN echo "from my base" > /base
# syntax=docker/dockerfile:1
FROM alpine
CMD ["cat", "/base"]
name: base

on:
  push:

jobs:
  docker:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7

      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@v4
        with:
          driver: docker

      - name: Build base image
        uses: docker/build-push-action@v7
        with:
          context: base
          load: true
          tags: lab/my-base-image:latest

      - name: Build
        uses: docker/build-push-action@v7
        with:
          context: .
          file: Dockerfile.app
          build-contexts: |
            alpine=docker-image://lab/my-base-image:latest
          load: true
          tags: lab/myapp:latest

      - name: Run
        run: docker run --rm lab/myapp:latest
```

```console runnable
$ act push -W .github/workflows/base.yml > base.log 2>&1; echo "exit $?"
exit 0
$ grep -E "Run Main|Success - Main|Job |building with" base.log
[base/docker] ⭐ Run Main actions/checkout@v7
[base/docker]   ✅  Success - Main actions/checkout@v7 [3.175167ms]
[base/docker] ⭐ Run Main Set up Docker Buildx
[base/docker]   ✅  Success - Main Set up Docker Buildx [307.213916ms]
[base/docker] ⭐ Run Main Build base image
[base/docker]   | #0 building with "default" instance using docker driver
[base/docker]   ✅  Success - Main Build base image [917.391168ms]
[base/docker] ⭐ Run Main Build
[base/docker]   | #0 building with "default" instance using docker driver
[base/docker]   ✅  Success - Main Build [5.163597419s]
[base/docker] ⭐ Run Main Run
[base/docker]   ✅  Success - Main Run [168.319666ms]
[base/docker] 🏁  Job succeeded
$ grep -E "#4 \[context|#6 \[context|#6 resolve docker.io/lab" base.log
[base/docker]   | #4 [context alpine] load metadata for lab/my-base-image:latest
[base/docker]   | #6 [context alpine] lab/my-base-image:latest
[base/docker]   | #6 resolve docker.io/lab/my-base-image:latest
[base/docker]   | #6 resolve docker.io/lab/my-base-image:latest 1.8s done
$ grep -A1 "Run Main Run" base.log
[base/docker] ⭐ Run Main Run
[base/docker]   | from my base
```

- With `driver: docker`, setup-buildx-action created no builder (it took 0.3 s): both builds ran on the `default` builder, which is BuildKit inside the Engine.
- That builder finds `lab/my-base-image:latest` in the Engine's image store, loaded by the step before. The app printed the base's file.

The docs explain why they switched the driver: (from the docs) "this driver can't load an image from the Docker store as it's isolated." Only the driver line changes:

```console runnable
$ diff .github/workflows/base.yml .github/workflows/base-container.yml
--- .github/workflows/base.yml
+++ .github/workflows/base-container.yml
@@ -1,4 +1,4 @@
-name: base
+name: base-container
 
 on:
   push:
@@ -12,7 +12,7 @@
       - name: Set up Docker Buildx
         uses: docker/setup-buildx-action@v4
         with:
-          driver: docker
+          driver: docker-container
 
       - name: Build base image
         uses: docker/build-push-action@v7
$ act push -W .github/workflows/base-container.yml > basec.log 2>&1; echo "exit $?"
exit 1
$ grep -E "Run Main|Success - Main|Failure - Main|Job |#4 \[context|#4 ERROR" basec.log
[base-container/docker] ⭐ Run Main actions/checkout@v7
[base-container/docker]   ✅  Success - Main actions/checkout@v7 [2.986ms]
[base-container/docker] ⭐ Run Main Set up Docker Buildx
[base-container/docker]   ✅  Success - Main Set up Docker Buildx [4.365503252s]
[base-container/docker] ⭐ Run Main Build base image
[base-container/docker]   ✅  Success - Main Build base image [3.71735971s]
[base-container/docker] ⭐ Run Main Build
[base-container/docker]   | #4 [context alpine] load metadata for lab/my-base-image:latest
[base-container/docker]   | #4 ERROR: pull access denied, repository does not exist or may require authorization: server message: insufficient_scope: authorization failed
[base-container/docker]   ❌  Failure - Main Build [6.494810295s]
[base-container/docker] 🏁  Job failed
Error: Job 'docker' failed
```

- The base image was built and loaded into the Engine, as before.
- The docker-container builder looked for `lab/my-base-image:latest` where any image name without a registry points, Docker Hub, which has no such repository: `pull access denied`.

### Through a local registry

A docker-container builder can reach a registry. The docs' third recipe runs one next to the job as a **service container**, pushes the base image there, and names it in `build-contexts`:

```console runnable
$ cat .github/workflows/localreg.yml
name: localreg

on:
  push:

jobs:
  docker:
    runs-on: ubuntu-latest
    services:
      registry:
        image: registry:3
        ports:
          - 5000:5000
    steps:
      - uses: actions/checkout@v7

      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@v4
        with:
          # network=host driver-opt needed to push to local registry
          driver-opts: network=host

      - name: Build base image
        uses: docker/build-push-action@v7
        with:
          context: base
          tags: localhost:5000/my-base-image:latest
          push: true

      - name: Build
        uses: docker/build-push-action@v7
        with:
          context: .
          file: Dockerfile.app
          build-contexts: |
            alpine=docker-image://localhost:5000/my-base-image:latest
          load: true
          tags: lab/myapp2:latest

      - name: Run
        run: docker run --rm lab/myapp2:latest
```

- `driver-opts: network=host` runs the BuildKit container in the host's network, so that `localhost:5000` in the builder is the runner's port 5000, where the service listens. In its own network namespace, the builder's `localhost` would be itself.

```console runnable
$ act push -W .github/workflows/localreg.yml > localreg.log 2>&1; echo "exit $?"
exit 1
$ grep -E "Run Main|Success - Main|Failure - Main|Job " localreg.log
[localreg/docker] ⭐ Run Main actions/checkout@v7
[localreg/docker]   ✅  Success - Main actions/checkout@v7 [3.887167ms]
[localreg/docker] ⭐ Run Main Set up Docker Buildx
[localreg/docker]   ✅  Success - Main Set up Docker Buildx [4.371169168s]
[localreg/docker] ⭐ Run Main Build base image
[localreg/docker]   ❌  Failure - Main Build base image [4.134604461s]
[localreg/docker] 🏁  Job failed
Error: Job 'docker' failed
$ grep -o "dial tcp.*" localreg.log | head -1
dial tcp [::1]:5000: connect: connection refused
```

The push found nothing on port 5000. act runs these jobs on node1 itself (the `-self-hosted` platform in `~/.actrc`), and it started no service container for this job. On GitHub the `services:` block starts `registry:3` before the steps; here, start it by hand and run again:

```console runnable
$ docker run -d --name registry -p 5000:5000 registry:3 >/dev/null; sleep 1; curl -s localhost:5000/v2/_catalog
…
{"repositories":[]}
```

(The pull of `registry:3` is left out.)

```console runnable
$ act push -W .github/workflows/localreg.yml > localreg2.log 2>&1; echo "exit $?"
exit 0
$ grep -o "docker buildx create .*" localreg2.log
docker buildx create --name builder-46ee0a69-393b-4c22-8fd7-61dae5fa1918 --driver docker-container --driver-opt network=host --buildkitd-flags --allow-insecure-entitlement security.insecure --allow-insecure-entitlement network.host --use
$ grep -o "docker buildx build .*" localreg2.log
docker buildx build --iidfile /home/learner/.cache/act/26ad717298cbcdd7/tmp/docker-actions-toolkit-boaDne/build-iidfile-4fae8660a8.txt --attest type=provenance,mode=max,builder-id=https://github.com/nektos/act/actions/runs/1/attempts/1 --tag localhost:5000/my-base-image:latest --metadata-file /home/learner/.cache/act/26ad717298cbcdd7/tmp/docker-actions-toolkit-boaDne/build-metadata-b5c2169ed8.json --push base
docker buildx build --build-context alpine=docker-image://localhost:5000/my-base-image:latest --file Dockerfile.app --iidfile /home/learner/.cache/act/26ad717298cbcdd7/tmp/docker-actions-toolkit-PGgNfe/build-iidfile-68ffcf19aa.txt --tag lab/myapp2:latest --load --metadata-file /home/learner/.cache/act/26ad717298cbcdd7/tmp/docker-actions-toolkit-PGgNfe/build-metadata-fcedb9bf82.json .
$ grep -E "Run Main|Success - Main|Job |#6 pushing manifest|\[context alpine\]|from my base" localreg2.log
[localreg/docker] ⭐ Run Main actions/checkout@v7
[localreg/docker]   ✅  Success - Main actions/checkout@v7 [3.534458ms]
[localreg/docker] ⭐ Run Main Set up Docker Buildx
[localreg/docker]   ✅  Success - Main Set up Docker Buildx [4.067373418s]
[localreg/docker] ⭐ Run Main Build base image
[localreg/docker]   | #5 [2/2] RUN echo "from my base" > /base
[localreg/docker]   | #6 pushing manifest for localhost:5000/my-base-image:latest@sha256:80326ddd4c5fbd1af7905254ef4bcfb7c47cc5f420e7c4e05566b2fb1ce7f4a0 done
[localreg/docker]   ✅  Success - Main Build base image [3.970904334s]
[localreg/docker] ⭐ Run Main Build
[localreg/docker]   | #4 [context alpine] load metadata for localhost:5000/my-base-image:latest
[localreg/docker]   | #6 [context alpine] localhost:5000/my-base-image:latest
[localreg/docker]   ✅  Success - Main Build [5.870954836s]
[localreg/docker] ⭐ Run Main Run
[localreg/docker]   | from my base
[localreg/docker]   ✅  Success - Main Run [156.0885ms]
[localreg/docker] 🏁  Job succeeded
$ curl -s localhost:5000/v2/_catalog
{"repositories":["my-base-image"]}
```

- `driver-opts` became `--driver-opt network=host` on `docker buildx create`.
- The push build got an extra `--attest type=provenance,mode=max,builder-id=…`, and the `load` builds above had none. (from the source) build-push-action adds a provenance attestation when the workflow sets no `provenance` input, `BUILDX_NO_DEFAULT_ATTESTATIONS` is not set, BuildKit is 0.11 or newer, and the result does not go through the docker exporter (`load` or `type=docker`); it is `mode=max` for a public repository and `mode=min,inline-only=true` for a private one. act's event names no repository, so it counts as public. `builder-id` is the URL of the workflow run.
- The second build resolved the base image from `localhost:5000`, and the app printed its file.

```quiz
id: named-context-driver
question: "Step 1 builds `lab/base:1` with `load: true`. Step 2 builds with `build-contexts: alpine=docker-image://lab/base:1`. The builder uses the docker-container driver. What happens in step 2?"
options:
  - text: "It fails: the builder cannot see the Engine's images, and looks for `lab/base:1` on Docker Hub"
    correct: true
  - "It works, because `load: true` put the image where the builder can read it"
  - "It builds from `alpine:latest`, because the context is ignored"
  - "It asks the Engine to push the image to the builder"
explain: "Use the docker driver, whose builder is the Engine's own, or push the base image to a registry the builder can reach."
```

```quiz
id: network-host-builder
question: "Why do the docs create the builder with `driver-opts: network=host` before pushing to `localhost:5000`?"
options:
  - text: "The BuildKit container has its own network namespace, where `localhost` is the container itself"
    correct: true
  - "The registry service only accepts pushes from the host's IP"
  - "BuildKit refuses plain HTTP registries without it"
  - "network=host makes the push faster"
explain: "With the host's network, the builder's `localhost:5000` is the runner's port 5000, where the service container is published."
```

## Build checks in a workflow

Build checks read the Dockerfile and report problems without building, as `--call check`:

```console runnable
$ cat Dockerfile
FROM alpine:3.22 as base
ENV MODE prod
CMD echo $MODE
$ docker buildx build --call check . ; echo "exit $?"
#0 building with "default" instance using docker driver

#1 [internal] load build definition from Dockerfile
#1 transferring dockerfile: 91B done
#1 DONE 0.0s

#2 [internal] load metadata for docker.io/library/alpine:3.22
#2 DONE 0.5s

#3 [internal] load .dockerignore
#3 transferring context: 2B done
#3 DONE 0.0s
Check complete, 3 warnings have been found!

WARNING: FromAsCasing - https://docs.docker.com/go/dockerfile/rule/from-as-casing/
'as' and 'FROM' keywords' casing do not match
Dockerfile:1
--------------------
   1 | >>> FROM alpine:3.22 as base
   2 |     ENV MODE prod
   3 |     CMD echo $MODE
--------------------

WARNING: LegacyKeyValueFormat - https://docs.docker.com/go/dockerfile/rule/legacy-key-value-format/
"ENV key=value" should be used instead of legacy "ENV key value" format
Dockerfile:2
--------------------
   1 |     FROM alpine:3.22 as base
   2 | >>> ENV MODE prod
   3 |     CMD echo $MODE
   4 |     
--------------------

WARNING: JSONArgsRecommended - https://docs.docker.com/go/dockerfile/rule/json-args-recommended/
JSON arguments recommended for CMD to prevent unintended behavior related to OS signals
Dockerfile:3
--------------------
   1 |     FROM alpine:3.22 as base
   2 |     ENV MODE prod
   3 | >>> CMD echo $MODE
   4 |     
--------------------
exit 1
```

- Three rules fired, each with a link to its page and the lines it points at, and the command **exited 1** because of warnings. That exit code is what fails a workflow.

### With build-push-action

`call: check` makes build-push-action run the check instead of the build:

```console runnable
$ cat .github/workflows/check.yml
name: check

on:
  push:

jobs:
  docker:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7

      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@v4

      - name: Validate build configuration
        uses: docker/build-push-action@v7
        with:
          context: .
          call: check

      - name: Build
        uses: docker/build-push-action@v7
        with:
          context: .
          load: true
          tags: lab/checked:latest
$ act push -W .github/workflows/check.yml > check.log 2>&1; echo "exit $?"
exit 1
$ grep -E "Run Main|Success - Main|Failure - Main|Job |Check complete|WARNING:|::error" check.log | grep -v "result.txt"
[check/docker] ⭐ Run Main actions/checkout@v7
[check/docker]   ✅  Success - Main actions/checkout@v7 [1.649375ms]
[check/docker] ⭐ Run Main Set up Docker Buildx
[check/docker]   ✅  Success - Main Set up Docker Buildx [4.399526543s]
[check/docker] ⭐ Run Main Validate build configuration
[check/docker]   | Check complete, 3 warnings have been found!
[check/docker]   | WARNING: FromAsCasing - https://docs.docker.com/go/dockerfile/rule/from-as-casing/
[check/docker]   | WARNING: LegacyKeyValueFormat - https://docs.docker.com/go/dockerfile/rule/legacy-key-value-format/
[check/docker]   | WARNING: JSONArgsRecommended - https://docs.docker.com/go/dockerfile/rule/json-args-recommended/
[check/docker]   ❗  ::error::Check complete, 3 warnings have been found!
[check/docker]   ❌  Failure - Main Validate build configuration [2.61488s]
[check/docker] 🏁  Job failed
Error: Job 'docker' failed
$ grep -o "docker buildx build .*" check.log
docker buildx build --call check --iidfile /home/learner/.cache/act/ef29ad769f744514/tmp/docker-actions-toolkit-gIAoCK/build-iidfile-3c5366a104.txt --attest type=provenance,mode=max,builder-id=https://github.com/nektos/act/actions/runs/1/attempts/1 --metadata-file /home/learner/.cache/act/ef29ad769f744514/tmp/docker-actions-toolkit-gIAoCK/build-metadata-5b90b074de.json .
$ grep -E "\"result\.(statuscode|txt)\"" check.log | head -2 | cut -c1-120
[check/docker]   |   "result.statuscode": "1",
[check/docker]   |   "result.txt": "\nWARNING: FromAsCasing - https://docs.docker.com/go/dockerfile/rule/from-as-casing/
```

- `call: check` became `--call check`, with the default provenance `--attest` of the last section, since nothing is loaded. The step failed with an `::error::` annotation that repeats the summary line, so the **Build** step never ran and the job failed.
- The `metadata` output holds the check's result: `result.statuscode` `1` and the full report in `result.txt`.

After fixing the three lines (the repository has one more commit since, for the Bake example below, so the fixed file is at `HEAD~1`):

```console runnable
$ git show HEAD~1:Dockerfile
FROM alpine:3.22 AS base
ENV MODE=prod
CMD ["sh", "-c", "echo $MODE"]
$ act push -W .github/workflows/check.yml > check2.log 2>&1; echo "exit $?"
exit 0
$ grep -E "Run Main|Success - Main|Failure - Main|Job |Check complete" check2.log
[check/docker] ⭐ Run Main actions/checkout@v7
[check/docker]   ✅  Success - Main actions/checkout@v7 [1.628166ms]
[check/docker] ⭐ Run Main Set up Docker Buildx
[check/docker]   ✅  Success - Main Set up Docker Buildx [4.019224461s]
[check/docker] ⭐ Run Main Validate build configuration
[check/docker]   | Check complete, no warnings found.
[check/docker]   ✅  Success - Main Validate build configuration [3.044660751s]
[check/docker] ⭐ Run Main Build
[check/docker]   ✅  Success - Main Build [2.108851835s]
[check/docker] 🏁  Job succeeded
```

### With bake-action

With Bake, the docs put the check in the Bake file, as a target that inherits the build and sets `call = "check"`:

```console runnable
$ cat Dockerfile docker-bake.hcl .github/workflows/bake-check.yml
FROM alpine:3.22 as base
ARG FOO
RUN echo "$FOO" > /foo
target "build" {
  dockerfile = "Dockerfile"
  args = {
    FOO = "bar"
  }
}
target "validate-build" {
  inherits = ["build"]
  call = "check"
}
name: bake-check

on:
  push:

jobs:
  docker:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7

      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@v4

      - name: Validate build configuration
        uses: docker/bake-action@v7
        with:
          source: .
          targets: validate-build

      - name: Build
        uses: docker/bake-action@v7
        with:
          source: .
          targets: build
$ docker buildx bake --print validate-build 2>/dev/null | jq -c ".target"
{"validate-build":{"context":".","dockerfile":"Dockerfile","args":{"FOO":"bar"},"call":"check"}}
$ act push -W .github/workflows/bake-check.yml > bake-check.log 2>&1; echo "exit $?"
exit 1
$ grep -E "Run Main|Success - Main|Failure - Main|Job |Check complete|::error" bake-check.log
[bake-check/docker] ⭐ Run Main actions/checkout@v7
[bake-check/docker]   ✅  Success - Main actions/checkout@v7 [3.770041ms]
[bake-check/docker] ⭐ Run Main Set up Docker Buildx
[bake-check/docker]   ✅  Success - Main Set up Docker Buildx [4.468953585s]
[bake-check/docker] ⭐ Run Main Validate build configuration
[bake-check/docker]   | Check complete, 1 warning has been found!
[bake-check/docker]   ❗  ::error::buildx bake failed with: #4 DONE 0.0s
[bake-check/docker]   ❌  Failure - Main Validate build configuration [2.345162251s]
[bake-check/docker] 🏁  Job failed
Error: Job 'docker' failed
$ grep -o "docker buildx bake .*" bake-check.log
docker buildx bake --print validate-build
docker buildx bake --allow fs=* --metadata-file /home/learner/.cache/act/d86515902d12621c/tmp/docker-actions-toolkit-MFLCDh/bake-metadata-21eaa55411.json --set validate-build.attest=type=provenance,mode=max,builder-id=https://github.com/nektos/act/actions/runs/1/attempts/1 validate-build --print
docker buildx bake --allow fs=* --metadata-file /home/learner/.cache/act/d86515902d12621c/tmp/docker-actions-toolkit-MFLCDh/bake-metadata-21eaa55411.json --set validate-build.attest=type=provenance,mode=max,builder-id=https://github.com/nektos/act/actions/runs/1/attempts/1 validate-build
```

- `source: .` is needed here for the same reason as `context: .`: bake-action also reads the Git context by default.
- bake-action first printed the definition (`--print`), then ran the same command without it. It added `--allow fs=*`, so Bake may read any file, and a `--set` for provenance.
- The check failed the step, but the annotation is `buildx bake failed with: #4 DONE 0.0s`, the last line of Bake's output, because the action was not told that this is a check.

The docs' other form passes `call` to the action, which is `--call` on the command line, and needs no extra target:

```console runnable
$ sed -n "/name: Validate/,\$p" .github/workflows/bake-call.yml
      - name: Validate build configuration
        uses: docker/bake-action@v7
        with:
          source: .
          targets: build
          call: check
$ act push -W .github/workflows/bake-call.yml > bake-call.log 2>&1; echo "exit $?"
exit 1
$ grep -E "Run Main|Success - Main|Failure - Main|Job |Check complete|::error" bake-call.log
[bake-call/docker] ⭐ Run Main actions/checkout@v7
[bake-call/docker]   ✅  Success - Main actions/checkout@v7 [2.321125ms]
[bake-call/docker] ⭐ Run Main Set up Docker Buildx
[bake-call/docker]   ✅  Success - Main Set up Docker Buildx [4.077464585s]
[bake-call/docker] ⭐ Run Main Validate build configuration
[bake-call/docker]   | Check complete, 1 warning has been found!
[bake-call/docker]   ❗  ::error::Check complete, 1 warning has been found!
[bake-call/docker]   ❌  Failure - Main Validate build configuration [2.376393543s]
[bake-call/docker] 🏁  Job failed
Error: Job 'docker' failed
$ grep -o "docker buildx bake .*" bake-call.log
docker buildx bake --print build
docker buildx bake --allow fs=* --call check --metadata-file /home/learner/.cache/act/3c5287f3d9c0de92/tmp/docker-actions-toolkit-CnNLjb/bake-metadata-d58d578c01.json --set build.attest=type=provenance,mode=max,builder-id=https://github.com/nektos/act/actions/runs/1/attempts/1 build --print
docker buildx bake --allow fs=* --call check --metadata-file /home/learner/.cache/act/3c5287f3d9c0de92/tmp/docker-actions-toolkit-CnNLjb/bake-metadata-d58d578c01.json --set build.attest=type=provenance,mode=max,builder-id=https://github.com/nektos/act/actions/runs/1/attempts/1 build
```

- Now the command has `--call check`, and the annotation is the check's own summary, `Check complete, 1 warning has been found!`.

```quiz
id: bake-check-annotation
question: "A workflow's bake-action step runs a target with `call = \"check\"` in the Bake file, and the Dockerfile has one warning. What does the step's error annotation say?"
options:
  - text: "The last line of Bake's output, such as `buildx bake failed with: #4 DONE 0.0s`"
    correct: true
  - "Check complete, 1 warning has been found!"
  - "Nothing: the step passes with a warning"
  - "The name of the rule that fired"
explain: "The check fails the step either way. Only with the action's `call: check` input does the annotation carry the check's summary."
```

```command
id: call-check
question: Run the build checks for the Dockerfile in the current folder, without building.
accept:
  - docker buildx build --call check .
  - docker buildx build --call=check .
  - docker build --call check .
  - docker build --call=check .
  - docker build --check .
  - docker buildx build --check .
pattern: '^docker (buildx )?build (--call[ =]check|--check) \.$'
```

```mistakes Common mistakes
- **Copying the docs' examples without a checkout.** They build the Git context, the pushed commit. Changes made by earlier steps are not in it; check out and use `context: .`.
- **Expecting the image in `docker images` after a docker-container build.** Add `load: true`; without it the result stays in the builder's cache.
- **Passing files between jobs through `runner.temp`.** Each job has its own; use upload-artifact and download-artifact.
- **Asking the docker exporter for several platforms.** It refuses; use `type=oci` or a registry.
- **Naming a loaded image in `build-contexts` with a docker-container builder.** The builder cannot see the image store; use the docker driver or a registry.
- **Pushing to a service registry on `localhost` from a builder in its own network.** Create the builder with `network=host`.
- **Leaving checks as a separate report.** `call: check` fails the job on warnings, before anything is built or pushed.
```

## Practice

```exercise
id: recipes-workflow
title: Check, build a base, and build on it
prompt: |
  `~/lab/ci/recipes` is a Git repository with a `Dockerfile` that starts `FROM alpine` and prints `/base`, and a base image's Dockerfile in `base/`, which writes that file.

  Write `.github/workflows/ci.yml` with one job, `docker`, on `ubuntu-latest` for pushes, that:

  - checks out the repository, and sets up Buildx with a builder that can use images from the Engine's image store
  - runs the build checks for the Dockerfile in the folder, failing on warnings
  - builds `base` and loads it as `lab/base:ci`
  - builds the folder with `alpine` replaced by `lab/base:ci`, and loads it as `lab/app:ci`

  The checker runs `actionlint`, then `act push` in the folder, which leaves its output in `/tmp/act-recipes.log`.
file: /home/learner/lab/ci/recipes/.github/workflows/ci.yml
lang: yaml
starter: |
  name: ci

  on:
    push:

  jobs:
    docker:
      runs-on: ubuntu-latest
      steps:
        - uses: actions/checkout@v7

        - name: Set up Docker Buildx
          uses: docker/setup-buildx-action@v4
lint:
  - name: It runs the build checks
    match: 'call: check'
  - name: It replaces alpine with a named context
    match: 'build-contexts'
setup: |
  @include shared/recipes.sh
before: |
  docker rmi -f lab/base:ci lab/app:ci >/dev/null 2>&1
  @include shared/recipes.sh
  act push > /tmp/act-recipes.log 2>&1; echo $? > /tmp/act-recipes.exit
checks:
  - name: actionlint finds nothing
    run: cd /home/learner/lab/ci/recipes && actionlint && echo clean
    expect: clean
  - name: act push succeeds
    run: |
      c=$(cat /tmp/act-recipes.exit); echo "$c"
      [ "$c" = 0 ] || grep -aE 'Job failed|::error|❌|Error: ' /tmp/act-recipes.log | tail -4
    expect: "0"
  - name: The workflow ran the build checks
    run: grep -q "docker buildx build --call check" /tmp/act-recipes.log && echo checked
    expect: checked
  - name: The app was built on lab/base:ci through a named context
    run: grep -q "\[context alpine\] lab/base:ci" /tmp/act-recipes.log && echo named
    expect: named
  - name: lab/app:ci prints the base's file
    run: docker run --rm lab/app:ci
    expect: from the base
solution: |
  name: ci

  on:
    push:

  jobs:
    docker:
      runs-on: ubuntu-latest
      steps:
        - uses: actions/checkout@v7

        - name: Set up Docker Buildx
          uses: docker/setup-buildx-action@v4
          with:
            driver: docker

        - name: Validate build configuration
          uses: docker/build-push-action@v7
          with:
            context: .
            call: check

        - name: Build base image
          uses: docker/build-push-action@v7
          with:
            context: base
            load: true
            tags: lab/base:ci

        - name: Build
          uses: docker/build-push-action@v7
          with:
            context: .
            build-contexts: |
              alpine=docker-image://lab/base:ci
            load: true
            tags: lab/app:ci
```
