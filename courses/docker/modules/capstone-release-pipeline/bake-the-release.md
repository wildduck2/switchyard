---
id: bake-the-release
title: Bake the release
summary: "Write the Dockerfile that cross-compiles status for amd64 and arm64 into a scratch image with a health check and a non-root user, and the Bake file that builds it with an SBOM and max provenance and pushes it to the swarm's registry. Then read everything the build pushed: the metadata file, the index with its attestation manifests, the image config, the SBOM and the provenance."
minutes: 22
objectives:
  - Cross-compile a Go service for two platforms from the builder's own platform
  - Write a Bake file with variables, a default group, attestations and a target that inherits another
  - Read the digest a build pushed from its metadata file
  - Read the index, image config, SBOM and provenance of a release in a registry
sources:
  - title: "Bake file reference"
    url: https://docs.docker.com/build/bake/reference/
  - title: "Multi-platform builds: cross-compilation"
    url: https://docs.docker.com/build/building/multi-platform/#cross-compilation
  - title: "Build attestations"
    url: https://docs.docker.com/build/metadata/attestations/
  - title: "Provenance attestations"
    url: https://docs.docker.com/build/metadata/attestations/slsa-provenance/
resources:
  - title: "Go: compile and install packages (build flags)"
    url: https://pkg.go.dev/cmd/go#hdr-Compile_packages_and_dependencies
    kind: reference
    note: "-trimpath, -ldflags and -o, and the GOOS and GOARCH variables."
  - title: "Buildx environment variables"
    url: https://docs.docker.com/build/building/variables/#buildx_metadata_provenance
    kind: reference
    note: "BUILDX_METADATA_PROVENANCE and what the metadata file records."
  - title: "SPDX 2.3 specification"
    url: https://spdx.github.io/spdx-spec/v2.3/
    kind: spec
    note: "The format of the SBOM that BuildKit attaches."
---

## The Dockerfile

The build has two stages: one that compiles, and one that is shipped.

```dockerfile title="app/Dockerfile"
FROM --platform=$BUILDPLATFORM golang:1.27-alpine AS build
ARG TARGETOS TARGETARCH VERSION=dev HEALTHY=true
WORKDIR /src
COPY go.mod main.go ./
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath -ldflags "-s -w -X main.version=$VERSION -X main.healthy=$HEALTHY" -o /status .

FROM scratch
COPY --from=build /status /status
USER 65532:65532
EXPOSE 8080
HEALTHCHECK --interval=5s --timeout=2s --start-period=5s --retries=2 CMD ["/status", "-check"]
ENTRYPOINT ["/status"]
```

### The build stage

**`FROM --platform=$BUILDPLATFORM golang:1.27-alpine AS build`**

- `$BUILDPLATFORM` is one of the platform arguments BuildKit sets on its own ([[multi-platform-and-cache]]): the platform of the builder that runs the build, here `linux/arm64`. `--platform=$BUILDPLATFORM` makes this stage use the builder's own variant of `golang`, so it runs natively, without emulation, even while it builds for `linux/amd64`.
- A build for two platforms runs this stage twice, once for each target platform, and both runs use the same `golang` image for the builder's platform. What differs between them is `TARGETARCH`.
- `golang:1.27-alpine` is a tag, not a digest, and that is a decision. [[supply-chain-security]] pinned every image to a digest and let Renovate move the pin; this stage is different in two ways. Nothing from it is shipped except the binary, so the image's own packages never reach the release. And the binary carries the Go standard library, which the gate of Lesson 4 scans: `golang:1.27-alpine` always has the newest Go 1.27 patch, so each release is compiled with the security fixes Go has published. Pinned with no bot to move the pin, the release would keep an old standard library, and the gate would start refusing it at the next Go security release. The build is still traceable: the provenance records the digest of the `golang` image each build used.
- `AS build` names the stage, so the final stage can copy from it by name.

**`ARG TARGETOS TARGETARCH VERSION=dev HEALTHY=true`**

- One `ARG` instruction can declare several arguments.
- `TARGETOS` and `TARGETARCH` are set by BuildKit to the platform the stage is built for: `linux` and `amd64` in one run, `linux` and `arm64` in the other. The automatic platform arguments exist in the global scope, but a stage sees them only after it declares them with `ARG`, without a value.
- `VERSION` and `HEALTHY` are ordinary build arguments with defaults. The Bake file sets `VERSION`; only the `broken` target sets `HEALTHY`.

**`WORKDIR /src`** creates `/src` and makes it the working directory of the following instructions.

**`COPY go.mod main.go ./`** copies the only two files the compiler needs. `status` imports nothing outside the standard library, so there is no `go.sum` and no `go mod download` step.

**`RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build …`**

- `CGO_ENABLED=0` builds a static binary that does not use the C library. The final image is `scratch`, which has no C library and no dynamic loader: a binary linked against `libc` would fail to start there with `exec /status: no such file or directory`, the loader being the file that is missing.
- `GOOS=$TARGETOS GOARCH=$TARGETARCH` makes Go's compiler produce a binary for the target platform. Go cross-compiles on its own, so an arm64 builder writes an amd64 binary natively, in the same time it takes to write an arm64 one.
- `-trimpath` removes the `/src` paths and the builder's module cache paths from the binary, so the same source and toolchain give the same binary on any machine.
- `-ldflags` passes flags to the linker: `-s` drops the symbol table and `-w` the DWARF debugging information, which makes the binary smaller; `-X main.version=$VERSION` and `-X main.healthy=$HEALTHY` set the two string variables from the brief.
- `-o /status` writes the binary to `/status`, and `.` builds the package in the working directory.

### The final stage

**`FROM scratch`** starts from an empty image: no shell, no package manager, no files. It has no `--platform`, so each run uses the target platform, and the manifest for `linux/amd64` really says `linux/amd64`.

**`COPY --from=build /status /status`** takes the binary from the `build` stage of the same run, compiled for the same target platform. Nothing else from the `golang` image reaches the release.

**`USER 65532:65532`** runs the service as user and group 65532. `scratch` has no `/etc/passwd`, so the user must be numeric: a name would fail when a container starts, with `unable to find user`. 65532 is the `nonroot` user of distroless and Docker Hardened Images, a number no system account uses. The service listens on 8080, above 1024, so it needs no privilege.

**`EXPOSE 8080`** documents the port. It publishes nothing: the stack file does that in Lesson 5.

**`HEALTHCHECK --interval=5s --timeout=2s --start-period=5s --retries=2 CMD ["/status", "-check"]`**

- `CMD ["/status", "-check"]` is in exec form, so it runs the binary directly, with no shell; the shell form would need `/bin/sh`, which `scratch` does not have.
- `--interval=5s`: the Engine runs the check 5 seconds after the container starts, then 5 seconds after each check ends.
- `--timeout=2s`: a check that takes longer counts as failed. `-check` gives up after 2 seconds too, so they agree.
- `--start-period=5s`: failures in the first 5 seconds do not count, while the service starts. A success in that time makes the container healthy at once.
- `--retries=2`: two failures in a row make the container `unhealthy`. So a release that fails its health check is `unhealthy` 10 to 15 seconds after it starts: the check at 5 seconds falls at the end of the start period and may or may not count, and the ones at 10 and 15 seconds do. Lesson 6 relies on it.

**`ENTRYPOINT ["/status"]`** in exec form makes the binary PID 1 of the container, so it receives the SIGTERM that a stop sends, and its handler shuts the server down.

| Stage | Runs on | Runs how many times | In the release |
| --- | --- | --- | --- |
| `build` | the builder's platform, `$BUILDPLATFORM` | once per target platform | no |
| final | the target platform | once per target platform | yes: one layer holding `/status` |

```quiz
id: buildplatform
question: "What would change if the build stage were `FROM golang:1.27-alpine@sha256:… AS build`, without `--platform=$BUILDPLATFORM`?"
options:
  - "Nothing: Go cross-compiles either way"
  - text: "Each run would use the golang image of its target platform, so the amd64 run on an arm64 builder would run under emulation, much slower, or fail with an exec format error if no emulator is registered"
    correct: true
  - "The final image would be built for the builder's platform only"
  - "BuildKit would refuse to build two platforms"
explain: "Without `--platform`, a stage uses the target platform. `--platform=$BUILDPLATFORM` is what lets the compiler run natively and cross-compile."
```

```quiz
id: numeric-user
question: "Why is the user `65532:65532` and not a name such as `nonroot`?"
options:
  - "Names are not allowed in USER"
  - text: "The image is FROM scratch and has no /etc/passwd to look a name up in, so the container would fail to start"
    correct: true
  - "Swarm only accepts numeric users"
  - "A number runs faster"
explain: "A numeric user needs no lookup. It still is not root, which is what matters."
```

```quiz
id: golang-tag
question: "The build stage uses `golang:1.27-alpine` without a digest. What does the release gain from that here?"
options:
  - "A smaller image"
  - text: "Each release is compiled with the newest Go 1.27 patch, so the standard library in the binary has the fixes Go has published"
    correct: true
  - "The build no longer needs a registry"
  - "The provenance no longer records the golang image"
explain: "With a bot such as Renovate moving a digest pin, a pinned stage gets the same fixes and a reviewable change for each. The provenance records the digest either way."
```

## The Bake file

```hcl title="docker-bake.hcl"
variable "REGISTRY" {
  default = "127.0.0.1:5000"
}

variable "VERSION" {
  default = "1"
}

group "default" {
  targets = ["status"]
}

target "status" {
  context   = "app"
  platforms = ["linux/amd64", "linux/arm64"]
  args      = { VERSION = VERSION }
  tags      = ["${REGISTRY}/status:${VERSION}"]
  labels = {
    "org.opencontainers.image.title"   = "status"
    "org.opencontainers.image.version" = VERSION
  }
  attest = ["type=sbom", "type=provenance,mode=max"]
  output = ["type=registry"]
}

# the same image, built to fail its health check: a release that must not stay
target "broken" {
  inherits = ["status"]
  args     = { HEALTHY = "false" }
}
```

It lives in `~/lab/release`, outside `app/`, and Bake reads `docker-bake.hcl` from the current directory on its own ([[bake]]).

**`variable "REGISTRY"` and `variable "VERSION"`** declare variables with defaults. An environment variable of the same name overrides a default: `VERSION=2 docker buildx bake` builds release 2 with no change to the file. The registry is a variable too, so the same file can push elsewhere.

**`group "default"`** lists the targets that `docker buildx bake` builds when it is given no target: only `status`. `broken` is built only by name.

**`target "status"`**:

- `context = "app"` sends only `app/` to the builder. The Dockerfile is found in the context, as `app/Dockerfile`, because `dockerfile` defaults to `Dockerfile` relative to the context.
- `platforms` builds both platforms in one build, and pushes one index that lists them.
- `args = { VERSION = VERSION }` sets the build argument `VERSION` to the value of the variable `VERSION`. The left side is the argument's name; the right side is an HCL expression, here a variable.
- `tags = ["${REGISTRY}/status:${VERSION}"]` puts both variables into a string with `${…}`: `127.0.0.1:5000/status:1`.
- `labels` sets two OCI labels in each image config, the title and the version.
- `attest` asks for two attestations: `type=sbom` runs the Syft scanner on the final stage, and `type=provenance,mode=max` records how the image was built, including the Dockerfile itself, which `mode=min` leaves out.
- `output = ["type=registry"]` pushes the result. It is the same as `--push`, written in the file so that nobody forgets it.

**`target "broken"`** takes everything from `status` with `inherits`, and adds one build argument. A target's `args` merge with the inherited ones: `broken` has `VERSION` and `HEALTHY`.

### What Bake will build

`--print` shows the result of reading the file, variables and inheritance included, and builds nothing:

```console runnable
$ cd /home/learner/lab/release
$ docker buildx bake --print
#1 [internal] load local bake definitions
#1 reading docker-bake.hcl 664B / 664B done
#1 DONE 0.0s
{
  "group": {
    "default": {
      "targets": [
        "status"
      ]
    }
  },
  "target": {
    "status": {
      "attest": [
        {
          "type": "sbom"
        },
        {
          "mode": "max",
          "type": "provenance"
        }
      ],
      "context": "app",
      "dockerfile": "Dockerfile",
      "args": {
        "VERSION": "1"
      },
      "labels": {
        "org.opencontainers.image.title": "status",
        "org.opencontainers.image.version": "1"
      },
      "tags": [
        "127.0.0.1:5000/status:1"
      ],
      "platforms": [
        "linux/amd64",
        "linux/arm64"
      ],
      "output": [
        {
          "type": "registry"
        }
      ]
    }
  }
}
```

- The first three lines go to standard error; the JSON goes to standard output, so `2>/dev/null` and `jq` read it cleanly.
- `attest` and `output` are shown as objects: `type=provenance,mode=max` became `{"mode": "max", "type": "provenance"}`.
- `dockerfile` shows its default.

With `VERSION=2` in the environment, the tag, the argument and the label follow:

```console runnable
$ VERSION=2 docker buildx bake --print 2>/dev/null | jq -c '.target.status | {tags, args, labels}'
{"tags":["127.0.0.1:5000/status:2"],"args":{"VERSION":"2"},"labels":{"org.opencontainers.image.title":"status","org.opencontainers.image.version":"2"}}
```

And `broken` has both arguments:

```console runnable
$ docker buildx bake --print broken 2>/dev/null | jq -c '.target.broken | {context, platforms, args}'
{"context":"app","platforms":["linux/amd64","linux/arm64"],"args":{"HEALTHY":"false","VERSION":"1"}}
```

```command
id: bake-broken-3
question: "Build and push the `broken` target as release 3, writing what it pushed to `meta.json`."
accept:
  - VERSION=3 docker buildx bake --metadata-file meta.json broken
  - VERSION=3 docker buildx bake broken --metadata-file meta.json
  - VERSION=3 docker buildx bake --metadata-file=meta.json broken
pattern: '^VERSION=3 docker buildx bake (--metadata-file[= ]meta\.json broken|broken --metadata-file[= ]meta\.json)$'
explain: "The variable comes from the environment, and the target name picks `broken` instead of the default group. Lesson 6 does exactly this."
```

## The build

The sandbox's default builder uses the `docker` driver with the containerd image store, which builds several platforms and attaches attestations with no extra builder:

```console runnable
$ docker buildx ls
NAME/NODE     DRIVER/ENDPOINT   STATUS    BUILDKIT   PLATFORMS
default*      docker
 \_ default    \_ default       running   v0.33.0    linux/amd64 (+2), linux/arm64, linux/ppc64le, linux/s390x, (2 more)
```

`PLATFORMS` lists what the builder can run, natively or with an emulator. Thanks to the cross-compiling build stage, this build needs no emulator at all.

```console runnable
$ docker buildx bake --metadata-file meta.json
…
#12 [linux/arm64->amd64 build 4/4] RUN CGO_ENABLED=0 GOOS=linux GOARCH=amd64     go build -trimpath -ldflags "-s -w -X main.version=1 -X main.healthy=true" -o /status .
#12 DONE 12.7s

#11 [linux/arm64 build 4/4] RUN CGO_ENABLED=0 GOOS=linux GOARCH=arm64     go build -trimpath -ldflags "-s -w -X main.version=1 -X main.healthy=true" -o /status .
#11 DONE 12.7s

#13 [linux/amd64 stage-1 1/1] COPY --from=build /status /status
#13 DONE 0.0s

#14 [linux/arm64 stage-1 1/1] COPY --from=build /status /status
#14 DONE 0.0s

#15 [linux/amd64] generating sbom using docker.io/docker/buildkit-syft-scanner:stable-1
#15 0.116 time="2026-09-28T19:14:35Z" level=info msg="starting syft scanner for buildkit v1.12.0"
#15 DONE 0.7s

#16 [linux/arm64] generating sbom using docker.io/docker/buildkit-syft-scanner:stable-1
#16 0.118 time="2026-09-28T19:14:35Z" level=info msg="starting syft scanner for buildkit v1.12.0"
#16 DONE 0.7s

#17 exporting to image
#17 exporting layers
#17 exporting layers 0.2s done
#17 exporting manifest sha256:e42c5ba4cc31b550b7ef59d71b8ca04aa2e1d0b970cbad03dc50e2d7a1a151cc done
#17 exporting config sha256:216120d981e31b6f76aeb1350c7d0f4733c4d4a47e51300398d11eca6b6cfef6 done
#17 exporting attestation manifest sha256:497fadf9f56cef7bc939af61ab751d337fdf941670665e22a9e04beecaf8b48d done
#17 exporting manifest sha256:b27682e838163ccc2b1b88de07b9e7f282bc081d841c82d1473ffdb90529df91 done
#17 exporting config sha256:0c0691c1542a9c481a04041c50476ddaa5ce4cbaf35f03b7e8fed474a19739ab done
#17 exporting attestation manifest sha256:c770717646d76aa32e901c9c6bcb28bdff6dde0f8321046cbcf2bba2d38838a3 done
#17 exporting manifest list sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550 done
#17 naming to 127.0.0.1:5000/status:1 done
#17 pushing layers 0.1s done
#17 pushing manifest for 127.0.0.1:5000/status:1@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550
#17 pushing manifest for 127.0.0.1:5000/status:1@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550 0.0s done
#17 DONE 0.4s

#18 resolving provenance for metadata file
#18 DONE 0.0s
```

The whole build took 17 seconds, and you can read each part of it:

- **`[linux/arm64->amd64 build 4/4]`** is step 4 of the `build` stage, running on `linux/arm64` for the target `linux/amd64`: the cross-compilation. On an amd64 machine the arrow reads `linux/amd64->arm64`. The run for arm64 has no arrow, because there the two platforms are the same. The build argument values are already substituted: `GOARCH=amd64`, `main.version=1`.
- The two compilations ran **at the same time**, 12.7 seconds each: BuildKit runs independent steps in parallel.
- **`stage-1`** is the final stage, which has no name.
- **`generating sbom using docker.io/docker/buildkit-syft-scanner:stable-1`** is the SBOM, made by running the Syft scanner image on each platform's final stage.
- **`exporting`**: for each platform, a manifest, its config and an **attestation manifest**; then the **manifest list**, the index that ties them together, whose digest `sha256:f6bab195…` is the digest of the release.
- **`pushing manifest for 127.0.0.1:5000/status:1@sha256:f6bab195…`** pushed the index under the tag `1`.
- **`resolving provenance for metadata file`** writes a provenance summary into `meta.json`.

## What it pushed

### The metadata file

`--metadata-file meta.json` writes what the build produced, with one key per target:

```console runnable
$ jq -c '.status | keys' meta.json
["buildx.build.provenance/linux/amd64","buildx.build.provenance/linux/arm64","buildx.build.ref","containerimage.descriptor","containerimage.digest","image.name"]
$ jq '.status | {"containerimage.digest", "image.name", "containerimage.descriptor"}' meta.json
{
  "containerimage.digest": "sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550",
  "image.name": "127.0.0.1:5000/status:1",
  "containerimage.descriptor": {
    "mediaType": "application/vnd.oci.image.index.v1+json",
    "digest": "sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550",
    "size": 1609
  }
}
```

- **`containerimage.digest`** is the digest of the index that was pushed. It is what the next steps sign, gate and deploy, instead of the tag `1`, which anyone could push again.
- **`containerimage.descriptor`** is the same digest with the media type and size: an OCI index of 1,609 bytes.
- **`image.name`** is the tag it was pushed under.
- **`buildx.build.ref`** names the build in the builder's history: `docker buildx history inspect` reads it back.
- **`buildx.build.provenance/linux/amd64`** and **`/linux/arm64`** are a provenance summary for each platform, in the older SLSA 0.2 shape (`buildType`, `materials`, `invocation`). The environment variable `BUILDX_METADATA_PROVENANCE` sets how much of it the file gets: `min`, the default, `max`, or `disabled`. The provenance that travels with the image is the attestation in the registry, below.

A script reads the digest with `jq -r '.status["containerimage.digest"]' meta.json`: the key contains a dot, so it needs brackets and quotes.

### The index

```console runnable
$ docker buildx imagetools inspect 127.0.0.1:5000/status:1
Name:      127.0.0.1:5000/status:1
MediaType: application/vnd.oci.image.index.v1+json
Digest:    sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550

Manifests:
  Name:        127.0.0.1:5000/status:1@sha256:e42c5ba4cc31b550b7ef59d71b8ca04aa2e1d0b970cbad03dc50e2d7a1a151cc
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    linux/amd64

  Name:        127.0.0.1:5000/status:1@sha256:b27682e838163ccc2b1b88de07b9e7f282bc081d841c82d1473ffdb90529df91
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    linux/arm64

  Name:        127.0.0.1:5000/status:1@sha256:497fadf9f56cef7bc939af61ab751d337fdf941670665e22a9e04beecaf8b48d
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    unknown/unknown
  Annotations:
    vnd.docker.reference.digest: sha256:e42c5ba4cc31b550b7ef59d71b8ca04aa2e1d0b970cbad03dc50e2d7a1a151cc
    vnd.docker.reference.type:   attestation-manifest

  Name:        127.0.0.1:5000/status:1@sha256:c770717646d76aa32e901c9c6bcb28bdff6dde0f8321046cbcf2bba2d38838a3
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    unknown/unknown
  Annotations:
    vnd.docker.reference.digest: sha256:b27682e838163ccc2b1b88de07b9e7f282bc081d841c82d1473ffdb90529df91
    vnd.docker.reference.type:   attestation-manifest
```

- **The index** `sha256:f6bab195…` is the same digest as in `meta.json`.
- **Two image manifests**, one per platform. An Engine pulling on arm64 picks `b27682e8…`, one on amd64 picks `e42c5ba4…`.
- **Two attestation manifests**, with the platform `unknown/unknown` so that no Engine ever picks them to run. The annotation `vnd.docker.reference.digest` says which image manifest each one describes, and `vnd.docker.reference.type: attestation-manifest` says what it is. Each holds that platform's SBOM and provenance as layers.

imagetools reads all of this from the registry without pulling anything.

### The image

`crane` reads one platform's manifest and config from the registry:

```console runnable
$ crane manifest 127.0.0.1:5000/status:1 --platform linux/amd64 | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "config": {
    "mediaType": "application/vnd.oci.image.config.v1+json",
    "digest": "sha256:216120d981e31b6f76aeb1350c7d0f4733c4d4a47e51300398d11eca6b6cfef6",
    "size": 1357
  },
  "layers": [
    {
      "mediaType": "application/vnd.oci.image.layer.v1.tar+gzip",
      "digest": "sha256:aafbf43278fac9cfe34ef8a1272d543ea5681118576fb0bed58d7be909acb60c",
      "size": 2753987
    }
  ]
}
```

One layer of 2.7 MB compressed: the binary and nothing else. `FROM scratch` adds no layer, and `USER`, `EXPOSE`, `HEALTHCHECK` and `ENTRYPOINT` only change the config.

```console runnable
$ crane config 127.0.0.1:5000/status:1 --platform linux/amd64 | jq .config
{
  "User": "65532:65532",
  "ExposedPorts": {
    "8080/tcp": {}
  },
  "Env": [
    "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
  ],
  "Entrypoint": [
    "/status"
  ],
  "WorkingDir": "/",
  "Labels": {
    "org.opencontainers.image.title": "status",
    "org.opencontainers.image.version": "1"
  },
  "Healthcheck": {
    "Test": [
      "CMD",
      "/status",
      "-check"
    ],
    "Interval": 5000000000,
    "Timeout": 2000000000,
    "StartPeriod": 5000000000,
    "Retries": 2
  }
}
```

- **`Healthcheck`** stores the durations in nanoseconds: 5,000,000,000 is 5 seconds. `Test` begins with `CMD`, the exec form; the shell form would begin with `CMD-SHELL`.
- **`Env`** has the default `PATH` that BuildKit gives every image, even one from `scratch`.
- **`WorkingDir`** is `/`: the `WORKDIR /src` belonged to the `build` stage.

`docker buildx imagetools inspect --format '{{json .Image}}'` shows the same config without `Healthcheck`: it decodes the config with the OCI image types, and the health check is a Docker addition that the OCI specification does not define. `crane config`, and `docker image inspect` after a pull, show it.

### The SBOM

```console runnable
$ docker buildx imagetools inspect 127.0.0.1:5000/status:1 --format '{{json .SBOM}}' | jq -c '."linux/arm64".SPDX | {spdxVersion, name, creators: .creationInfo.creators, files: (.files | length)}'
{"spdxVersion":"SPDX-2.3","name":"sbom","creators":["Organization: Anchore, Inc","Tool: syft-v1.51.0","Tool: buildkit-v0.33.0"],"files":1}
$ docker buildx imagetools inspect 127.0.0.1:5000/status:1 --format '{{json .SBOM}}' | jq -r '."linux/arm64".SPDX.packages[] | [.name, (.versionInfo // ""), .SPDXID] | @tsv'
status	UNKNOWN	SPDXRef-Package-go-module-status-976caa6d55767fbe
stdlib	go1.27.1	SPDXRef-Package-go-module-stdlib-2c2aec4b4c636a2f
sbom		SPDXRef-DocumentRoot-Directory-sbom
```

- `--format '{{json .SBOM}}'` gives one entry per platform, each with its SPDX document under `SPDX`.
- The document is **SPDX 2.3**, written by Syft 1.51.0 inside BuildKit 0.33.0, and it lists **one file**, `/status`.
- **`status`** is the Go module the binary was built from. Go records the main module's version as `(devel)` for a build from a plain directory, and Syft reports it as `UNKNOWN`.
- **`stdlib go1.27.1`** is the Go standard library compiled into the binary, with the exact toolchain version. This is the line that matters to a scanner: vulnerabilities in Go's standard library are matched against it.
- **`sbom`** is the root of the document, the directory that was scanned.
- The `golang` image and Alpine's packages are **not** listed: BuildKit scans only the final stage by default, and none of them are in it. `ARG BUILDKIT_SBOM_SCAN_STAGE=true` in a stage adds that stage to the scan.

### The provenance

```console runnable
$ docker buildx imagetools inspect 127.0.0.1:5000/status:1 --format '{{json .Provenance}}' | jq '."linux/amd64".SLSA | {buildType: .buildDefinition.buildType, dependencies: [.buildDefinition.resolvedDependencies[] | {uri, sha256: .digest.sha256}], args: .buildDefinition.externalParameters.request.args, metadata: (.runDetails.metadata | del(.buildkit_metadata))}'
{
  "buildType": "https://github.com/moby/buildkit/blob/master/docs/attestations/slsa-definitions.md",
  "dependencies": [
    {
      "uri": "pkg:docker/docker/buildkit-syft-scanner@stable-1?platform=linux%2Farm64",
      "sha256": "ae4f3b554449e7e25548e7d8ccc029d17357348e30c6e3df01b92bc93654d6a9"
    },
    {
      "uri": "pkg:docker/golang@1.27-alpine?platform=linux%2Farm64",
      "sha256": "8a5910f31396cd4d89662f56c68b3ae31d374308270a1c3bd96672ee5ed43414"
    }
  ],
  "args": {
    "build-arg:VERSION": "1",
    "label:org.opencontainers.image.title": "status",
    "label:org.opencontainers.image.version": "1"
  },
  "metadata": {
    "buildkit_completeness": {
      "request": true,
      "resolvedDependencies": false
    },
    "finishedOn": "2026-09-28T19:14:36.132851466Z",
    "invocationId": "xq9298n6mmkdc8s5y66a2rc6p",
    "startedOn": "2026-09-28T19:14:19.458758555Z"
  }
}
```

- `--format '{{json .Provenance}}'` gives one entry per platform, with the SLSA 1 predicate under `SLSA`.
- **`resolvedDependencies`** are the images the build used, each as a package URL with the tag it was asked for, and the digest it resolved to: the `golang` image and the Syft scanner. A `FROM` pinned by digest would add `digest=sha256:…` to the URL as well. Both say `platform=linux/arm64` in the provenance **of the amd64 image**: the proof that it was cross-compiled on arm64, not emulated.
- **`externalParameters.request.args`** are the build arguments and labels the build was given. `HEALTHY` is absent because `status` does not set it; in a `broken` release, `build-arg:HEALTHY: false` appears here. Provenance records argument values, which is why a secret must never be a build argument ([[supply-chain-security]]).
- **`startedOn` and `finishedOn`** time the build: 17 seconds.
- **`buildkit_completeness`** says the request is recorded completely, and the list of dependencies is not guaranteed to be complete: a `RUN` step could have downloaded something BuildKit did not see.

`mode=max` adds `buildkit_metadata`, the part removed above:

```console runnable
$ docker buildx imagetools inspect 127.0.0.1:5000/status:1 --format '{{json .Provenance}}' | jq -c '."linux/amd64".SLSA.runDetails.metadata.buildkit_metadata | {source: (.source.infos[0] | {filename, language}), layers: (.layers | keys)}'
{"source":{"filename":"Dockerfile","language":"Dockerfile"},"layers":["step0:0","step5:0"]}
```

- **`source`** holds the Dockerfile itself, with a map from each build step to its lines, so the release says exactly what built it.
- **`layers`** maps build steps to the layers they made.

With `mode=min`, neither is there. With neither attestation, the index has no attestation manifests, and the gate of Lesson 4 refuses the image for having no SBOM.

```quiz
id: unknown-platform
question: "Why do the attestation manifests have the platform `unknown/unknown`?"
options:
  - "BuildKit could not detect their platform"
  - text: "So that an Engine choosing a manifest for its platform never picks one of them to run"
    correct: true
  - "They are only valid on Windows"
  - "The registry rewrites their platform"
explain: "Each attestation manifest points to its image manifest with the annotation `vnd.docker.reference.digest`."
```

```quiz
id: sbom-golang
question: "The build stage used golang:1.27-alpine, with Alpine's packages. Why are they not in the SBOM?"
options:
  - "Syft cannot read Alpine packages"
  - text: "BuildKit scans only the final stage by default, and the final stage holds only /status"
    correct: true
  - "The SBOM lists only packages with vulnerabilities"
  - "They are in the provenance instead"
explain: "`ARG BUILDKIT_SBOM_SCAN_STAGE=true` in the build stage would add it. The golang image does appear in the provenance, as a dependency."
```

## Run it once

Before anything signs or deploys it, the release should start, be healthy and answer:

```console runnable
$ docker run -d --rm --pull always --name status-check -p 127.0.0.1:18090:8080 127.0.0.1:5000/status:1
1: Pulling from status
aafbf43278fa: Pulling fs layer
Digest: sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550
Status: Image is up to date for 127.0.0.1:5000/status:1
37bf579b46ee45da77a8d359a2acb9700009f9b9c5c58f7948c1fe654f16e45b
$ docker ps --filter name=status-check --format '{{.Status}}'
Up Less than a second (health: starting)
$ docker ps --filter name=status-check --format '{{.Status}}'
Up 5 seconds (healthy)
$ curl -s 127.0.0.1:18090/
release 1 from 37bf579b46ee
$ curl -si 127.0.0.1:18090/health
HTTP/1.1 200 OK
Date: Mon, 28 Sep 2026 19:27:56 GMT
Content-Length: 3
Content-Type: text/plain; charset=utf-8

ok
$ docker inspect status-check --format '{{json .State.Health}}' | jq -c '{Status, FailingStreak, Log: [.Log[] | {ExitCode, Output}]}'
{"Status":"healthy","FailingStreak":0,"Log":[{"ExitCode":0,"Output":""}]}
```

- **`--pull always`** fetches the tag from the registry even if the Engine has an image of that name. Without it, a node that pulled an earlier `status:1` would run that one.
- **`-p 127.0.0.1:18090:8080`** publishes the port on the loopback address only, for this test.
- **`health: starting`** becomes **`healthy`** at the first check, 5 seconds in. `Log` keeps the last checks: exit code `0` and no output, since `-check` prints nothing.
- **`release 1 from 37bf579b46ee`**: the version from `-X main.version=1`, and the host name, which is the short container ID.

A stop sends SIGTERM, and the handler shuts the server down at once, without waiting for the 10-second timeout of `docker stop`:

```console runnable
$ docker stop status-check
status-check
```

Run without `--rm`, `docker logs` would show the two lines that the service prints, `release 1 listening on :8080` and `stopped`, and the exit code `0`.

```mistakes
- **A build stage without `--platform=$BUILDPLATFORM`.** Every foreign platform is compiled under emulation, many times slower, or fails where no emulator is registered.
- **`CGO_ENABLED=1` with a `scratch` image.** The binary needs a loader that is not there, and the container fails with `no such file or directory` for a file that exists.
- **A user name in `FROM scratch`.** There is no `/etc/passwd`, so the container cannot start.
- **A shell-form `HEALTHCHECK` in an image with no shell.** Every check fails, and the release never becomes healthy.
- **Deploying the tag the build pushed.** The next push to `status:1` changes what it means; the digest in `meta.json` does not change.
- **Testing a tag with a plain `docker run`.** A local image of the same name wins over the registry; use `--pull always` or the digest.
```

## Practice

```task
id: bake-release
title: Build release 1
goal: |
  The button below brings back the swarm, the registry and the keys from the brief, and removes `app/Dockerfile`, `docker-bake.hcl` and `meta.json` from `~/lab/release`. Write them again, then build:

  - `app/Dockerfile` with a **build** stage from `golang:1.27-alpine` that runs on the **builder's platform** and compiles a static `/status` for the **target platform**, setting `main.version` from the build argument **VERSION** (default `dev`) and `main.healthy` from **HEALTHY** (default `true`); and a final stage from **scratch** with `/status` only, the user **65532:65532**, port **8080**, a health check running `/status -check` every **5s** with a **2s** timeout, a **5s** start period and **2** retries, and the entrypoint `/status`
  - `docker-bake.hcl` with the variables **REGISTRY** (default `127.0.0.1:5000`) and **VERSION** (default `1`), a default group with **status**, a target **status** building `app/` for `linux/amd64` and `linux/arm64`, tagged `${REGISTRY}/status:${VERSION}`, with an SBOM, provenance in **max** mode and a registry output; and a target **broken** that inherits it and sets **HEALTHY** to `false`
  - release 1, built and pushed with its metadata written to **meta.json**
hints:
  - "The Dockerfile and the Bake file are in full in this lesson."
  - "`docker buildx bake --print` shows what Bake read, without building."
  - "`docker buildx bake --metadata-file meta.json` builds the default group and pushes it."
setup: |
  @include shared/swarm.sh
  @include shared/app.sh
  @include shared/registry.sh
  cd /home/learner/lab/release && rm -f app/Dockerfile docker-bake.hcl meta.json
  # also drop the release itself, so the checks that read the registry start from nothing
  crane delete 127.0.0.1:5000/status:1 >/dev/null 2>&1; true
checks:
  - name: "The target status builds app/ for both platforms, as 127.0.0.1:5000/status:1, with an SBOM and max provenance, to the registry"
    run: cd /home/learner/lab/release && docker buildx bake --print status 2>/dev/null | jq -c '.target.status | [.context, .platforms, .tags, ([.attest[] | .type + (if .mode then "," + .mode else "" end)] | sort), .output, .args.VERSION]'
    expect: '["app",["linux/amd64","linux/arm64"],["127.0.0.1:5000/status:1"],["provenance,max","sbom"],[{"type":"registry"}],"1"]'
  - name: VERSION from the environment sets the tag, the build argument and the version label
    run: cd /home/learner/lab/release && VERSION=7 docker buildx bake --print status 2>/dev/null | jq -c '.target.status | [.tags, .args.VERSION, .labels["org.opencontainers.image.version"]]'
    expect: '[["127.0.0.1:5000/status:7"],"7","7"]'
  - name: The target broken inherits status and sets HEALTHY to false
    run: cd /home/learner/lab/release && docker buildx bake --print broken 2>/dev/null | jq -c '.target.broken | [.context, .platforms, .tags, .args.HEALTHY]'
    expect: '["app",["linux/amd64","linux/arm64"],["127.0.0.1:5000/status:1"],"false"]'
  - name: 127.0.0.1:5000/status:1 is an index of two platforms and their attestation manifests
    run: docker buildx imagetools inspect 127.0.0.1:5000/status:1 --format '{{json .Manifest}}' | jq -c '[.manifests[] | .platform.os + "/" + .platform.architecture] | sort'
    expect: '["linux/amd64","linux/arm64","unknown/unknown","unknown/unknown"]'
  - name: meta.json has the digest the registry holds for status:1
    run: cd /home/learner/lab/release && m=$(jq -r '.status["containerimage.digest"]' meta.json 2>/dev/null); r=$(docker buildx imagetools inspect 127.0.0.1:5000/status:1 --format '{{json .Manifest}}' 2>/dev/null | jq -r .digest); case "$m" in sha256:*) [ "$m" = "$r" ] && echo same;; esac
    expect: same
  - name: Both platforms have an SBOM, and provenance that holds the Dockerfile
    run: |-
      docker buildx imagetools inspect 127.0.0.1:5000/status:1 --format '{{json .SBOM}}' | jq -c '[to_entries[] | select(.value.SPDX.packages | length > 0) | .key]'
      docker buildx imagetools inspect 127.0.0.1:5000/status:1 --format '{{json .Provenance}}' | jq -c '[.[] | .SLSA.runDetails.metadata.buildkit_metadata.source.infos[0].filename]'
    expect: |-
      ["linux/amd64","linux/arm64"]
      ["Dockerfile","Dockerfile"]
  - name: Both platforms were compiled on the builder's platform, from one golang image
    run: docker buildx imagetools inspect 127.0.0.1:5000/status:1 --format '{{json .Provenance}}' | jq -c '[.[] | .SLSA.buildDefinition.resolvedDependencies[] | select(.uri | startswith("pkg:docker/golang@")) | .uri | capture("platform=(?<p>[^&]+)").p] | [length, (unique | length)]'
    expect: '[2,1]'
  - name: The image is one layer, runs as 65532:65532 on 8080, with the health check and entrypoint
    run: |-
      crane manifest 127.0.0.1:5000/status:1 --platform linux/arm64 | jq '.layers | length'
      crane config 127.0.0.1:5000/status:1 --platform linux/arm64 | jq -c '.config | [.User, (.ExposedPorts | keys), .Entrypoint, .Healthcheck.Test, .Healthcheck.Interval, .Healthcheck.Timeout, .Healthcheck.StartPeriod, .Healthcheck.Retries]'
    expect: |-
      1
      ["65532:65532",["8080/tcp"],["/status"],["CMD","/status","-check"],5000000000,2000000000,5000000000,2]
  - name: Release 1 becomes healthy and answers release 1
    run: docker rm -f -v status-check >/dev/null 2>&1; docker run -d --rm --pull always --name status-check -p 127.0.0.1:18090:8080 127.0.0.1:5000/status:1 >/dev/null 2>&1; for i in $(seq 1 20); do [ "$(docker inspect -f '{{.State.Health.Status}}' status-check 2>/dev/null)" = healthy ] && break; sleep 1; done; echo "$(docker inspect -f '{{.State.Health.Status}}' status-check 2>/dev/null) $(curl -s --max-time 2 127.0.0.1:18090/ | cut -d' ' -f1-2)"; docker rm -f -v status-check >/dev/null 2>&1
    expect: healthy release 1
solution: |
  cd /home/learner/lab/release
  cat > app/Dockerfile <<'EOF'
  FROM --platform=$BUILDPLATFORM golang:1.27-alpine AS build
  ARG TARGETOS TARGETARCH VERSION=dev HEALTHY=true
  WORKDIR /src
  COPY go.mod main.go ./
  RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
      go build -trimpath -ldflags "-s -w -X main.version=$VERSION -X main.healthy=$HEALTHY" -o /status .

  FROM scratch
  COPY --from=build /status /status
  USER 65532:65532
  EXPOSE 8080
  HEALTHCHECK --interval=5s --timeout=2s --start-period=5s --retries=2 CMD ["/status", "-check"]
  ENTRYPOINT ["/status"]
  EOF
  cat > docker-bake.hcl <<'EOF'
  variable "REGISTRY" {
    default = "127.0.0.1:5000"
  }

  variable "VERSION" {
    default = "1"
  }

  group "default" {
    targets = ["status"]
  }

  target "status" {
    context   = "app"
    platforms = ["linux/amd64", "linux/arm64"]
    args      = { VERSION = VERSION }
    tags      = ["${REGISTRY}/status:${VERSION}"]
    labels = {
      "org.opencontainers.image.title"   = "status"
      "org.opencontainers.image.version" = VERSION
    }
    attest = ["type=sbom", "type=provenance,mode=max"]
    output = ["type=registry"]
  }

  target "broken" {
    inherits = ["status"]
    args     = { HEALTHY = "false" }
  }
  EOF
  docker buildx bake --metadata-file meta.json
  cd /home/learner
```
