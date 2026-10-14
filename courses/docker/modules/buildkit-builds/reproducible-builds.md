---
id: reproducible-builds
title: Reproducible builds
summary: "Two builds of the same commit normally give two different digests, because the time of the build is written into the image. This lesson finds each place the time goes, then removes it: `SOURCE_DATE_EPOCH` for the config, the history and exported files, `rewrite-timestamp=true` for the files in the layers, and a source policy for base images and downloads that move. Every step is a real build compared byte for byte in a local registry, including where the docs and the tools disagree."
minutes: 42
objectives:
  - Find which parts of an image change between two builds of the same source, with `crane` and `jq`
  - Pin the image's times with `SOURCE_DATE_EPOCH` from a number, a Git commit, a Dockerfile default or the build context
  - Rewrite the file times in new layers with `rewrite-timestamp=true`, and work around its conflict with `unpack` on the `docker` driver
  - Compare the right digest when a provenance attestation is attached
  - Pin base images and downloads, and block sources, with a BuildKit source policy
  - Set `SOURCE_DATE_EPOCH` in GitHub Actions without the empty-value trap
sources:
  - title: "Dockerfile reference: BuildKit built-in build args"
    url: https://docs.docker.com/reference/dockerfile/#buildkit-built-in-build-args
  - title: Image and registry exporters
    url: https://docs.docker.com/build/exporters/image-registry/
  - title: OCI and Docker exporters
    url: https://docs.docker.com/build/exporters/oci-docker/
  - title: "Build variables: EXPERIMENTAL_BUILDKIT_SOURCE_POLICY"
    url: https://docs.docker.com/build/building/variables/#experimental_buildkit_source_policy
  - title: Reproducible builds with GitHub Actions
    url: https://docs.docker.com/build/ci/github-actions/reproducible-builds/
resources:
  - title: "BuildKit: docs/build-repro.md"
    url: https://github.com/moby/buildkit/blob/v0.33.0/docs/build-repro.md
    kind: reference
    note: "What `SOURCE_DATE_EPOCH` sets, the `context` value, `rewrite-timestamp`, source policies and `compatibility-version`."
  - title: "SOURCE_DATE_EPOCH specification"
    url: https://reproducible-builds.org/docs/source-date-epoch/
    kind: spec
    note: "The convention every tool here follows: one Unix time in seconds for everything the build dates."
  - title: "BuildKit: sourcepolicy/pb/policy.proto"
    url: https://github.com/moby/buildkit/blob/v0.33.0/sourcepolicy/pb/policy.proto
    kind: reference
    note: "The actions and match types a source policy rule can use."
  - title: "BuildKit: SLSA provenance, inline-only"
    url: https://github.com/moby/buildkit/blob/v0.33.0/docs/attestations/slsa-provenance.md#inline-only
    kind: reference
    note: "Why Buildx's default provenance is left out of `oci` and `docker` archives."
  - title: "Buildx: commands/build.go"
    url: https://github.com/docker/buildx/blob/v0.37.1/commands/build.go
    kind: reference
    note: "Where the `SOURCE_DATE_EPOCH` environment variable becomes a build argument, and what `-q` prints."
  - title: "docker/build-push-action: Git context"
    url: https://github.com/docker/build-push-action#git-context
    kind: guide
    note: "Why the action builds without `actions/checkout`, and why a `run:` step next to it cannot read Git."
---

A build is reproducible when two runs of it on the same source give the same bytes, and so the same digest. That lets anyone rebuild a published image from its source and check that the digests match, which proves nothing was added along the way. It also means a rebuild that changed nothing does not create a new image to scan, sign and pull.

BuildKit does not do this by default. This lesson finds each thing that changes between two builds, then removes it:

```diagram reproducible-builds
Each row is one thing that changes between two builds of the same source, and what makes it equal.
```

## The lab

Every build in this lesson uses the same small Dockerfile, in `~/lab/rb/app`:

```console runnable
$ cat Dockerfile
FROM alpine:3.22
RUN echo "built" > /built.txt
COPY app.txt /app.txt
```

`app.txt` holds the word `hello`. The three instructions give an image with three layers: alpine's, one made by the `RUN` step and one made by `COPY`.

To compare images byte for byte, they are pushed to a local registry, started with `docker run -d --name registry -p 5000:5000 registry:3`. `crane`, a registry client, reads them back. `--insecure` lets it talk plain HTTP to `localhost:5000`:

- `crane digest` prints the digest the tag points to
- `crane manifest` prints the manifest
- `crane config` prints the image config
- `crane blob` downloads one blob, such as a layer, by its digest

## Two builds, two digests

The same Dockerfile is built twice and pushed as two tags:

```console runnable
$ docker buildx build -q --no-cache --provenance=false -t localhost:5000/lab/rb:a --push .
sha256:7697ad435f975d8149b3190a66081588643bb2154e1423720285cd7cfccc6850
$ docker buildx build -q --no-cache --provenance=false -t localhost:5000/lab/rb:b --push .
sha256:214305541817ae3b9501961668a353d61a44043ac04378386379f2785b36a30d
$ crane digest --insecure localhost:5000/lab/rb:a; crane digest --insecure localhost:5000/lab/rb:b
sha256:7697ad435f975d8149b3190a66081588643bb2154e1423720285cd7cfccc6850
sha256:214305541817ae3b9501961668a353d61a44043ac04378386379f2785b36a30d
```

- **`-q`** prints only an ID when the build ends. Buildx prints the config digest if the exporter reports one, and the image digest if it does not (from the source):

  ```go
  func getImageID(resp map[string]string) string {
  	dgst := resp[exptypes.ExporterImageDigestKey]
  	if v, ok := resp[exptypes.ExporterImageConfigDigestKey]; ok {
  		dgst = v
  	}
  	return dgst
  }
  ```

  With the default `docker` driver and `--push`, the Engine's exporter reported the image ID, which in the containerd image store is the manifest digest. That is why `crane digest` prints the same values. Other exporters and builders in this lesson print the config digest instead.
- **`--no-cache`** runs every step again, as a CI runner with an empty cache would. With the cache, the second build would reuse the first build's layers and look reproducible when it is not.
- **`--provenance=false`** leaves out the provenance attestation for now. It has its own section below.

The digests differ. The config shows the first reason:

```console runnable
$ for t in a b; do crane config --insecure localhost:5000/lab/rb:$t | jq -c '{created, history: [.history[].created]}'; done
{"created":"2026-09-29T16:18:10.403830672Z","history":["2026-09-17T20:37:30.780047516Z","2026-09-17T20:37:30.780047516Z","2026-09-29T16:18:10.382749755Z","2026-09-29T16:18:10.403830672Z"]}
{"created":"2026-09-29T16:18:11.541551589Z","history":["2026-09-17T20:37:30.780047516Z","2026-09-17T20:37:30.780047516Z","2026-09-29T16:18:11.522468589Z","2026-09-29T16:18:11.541551589Z"]}
```

`created` is when the image was made. `history` has one entry per instruction, each with its own `created` time. The first two entries come from alpine's own build on 2026-09-17, and they match. The last two are this build's `RUN` and `COPY`, and they hold the time each build ran.

The manifest shows the second reason. `.digest[7:19]` skips the 7 characters of `sha256:` and keeps the next 12, the short form `docker image ls` uses:

```console runnable
$ for t in a b; do crane manifest --insecure localhost:5000/lab/rb:$t | jq -r '[.layers[].digest[7:19]] | join(" ")'; done
16fc4f52163f d656a36690b0 a883e881bd70
16fc4f52163f 725ec37e7551 a883e881bd70
```

- `16fc4f52163f` is alpine's layer, pulled and reused as it is.
- The middle layer, from `RUN`, differs. The step wrote `/built.txt` at the time it ran, and a layer is a tar file that stores each file's modification time.
- The `COPY` layer, `a883e881bd70`, is the same. `COPY` keeps the modification time `app.txt` has in the build context, and it did not change between the two builds. On a CI runner that clones the repository fresh each time, it would change too.

So three things hold the time of the build: the config's `created`, the history's `created` times and the file times inside new layers.

## SOURCE_DATE_EPOCH

`SOURCE_DATE_EPOCH` is a build argument BuildKit reads itself: "Set the Unix timestamp for created image and layers. … Supported since Dockerfile 1.5, BuildKit 0.11" (from the reference). The name and meaning come from a convention many build tools share: a number of seconds since 1970-01-01 00:00:00 UTC, used instead of the current time.

You don't need `--build-arg`. "The `buildctl` CLI (>= v0.13) and Docker Buildx (>= 0.10) automatically propagate the `$SOURCE_DATE_EPOCH` environment value from the client host to the `SOURCE_DATE_EPOCH` build arg" (from the BuildKit docs). The two builds again, with the variable set to 0 and two seconds between them:

```console runnable
$ SOURCE_DATE_EPOCH=0 docker buildx build -q --no-cache --provenance=false -t localhost:5000/lab/rb:c --push .
sha256:cd234900766e8617581a6597514ec9b413c14da85980b5402601948967272669
$ sleep 2
$ SOURCE_DATE_EPOCH=0 docker buildx build -q --no-cache --provenance=false -t localhost:5000/lab/rb:d --push .
sha256:23567850e6c98762f582b81c8eb5f49616f357aee793a74c18f8fc5679ea6f21
$ crane digest --insecure localhost:5000/lab/rb:c; crane digest --insecure localhost:5000/lab/rb:d
sha256:cd234900766e8617581a6597514ec9b413c14da85980b5402601948967272669
sha256:23567850e6c98762f582b81c8eb5f49616f357aee793a74c18f8fc5679ea6f21
$ for t in c d; do crane config --insecure localhost:5000/lab/rb:$t | jq -c '{created, history: [.history[].created]}'; done
{"created":"1970-01-01T00:00:00Z","history":["2026-09-17T20:37:30.780047516Z","2026-09-17T20:37:30.780047516Z","1970-01-01T00:00:00Z","1970-01-01T00:00:00Z"]}
{"created":"1970-01-01T00:00:00Z","history":["2026-09-17T20:37:30.780047516Z","2026-09-17T20:37:30.780047516Z","1970-01-01T00:00:00Z","1970-01-01T00:00:00Z"]}
```

The config now says 1970-01-01 for the image and for this build's two history entries. Alpine's entries keep their own dates, because they belong to the base image. The digests still differ, though:

```console runnable
$ for t in c d; do crane manifest --insecure localhost:5000/lab/rb:$t | jq -r '[.layers[].digest[7:19]] | join(" ")'; done
16fc4f52163f 8ca3a67ba25e a883e881bd70
16fc4f52163f 880de32df333 a883e881bd70
$ for t in c d; do crane blob --insecure localhost:5000/lab/rb@$(crane manifest --insecure localhost:5000/lab/rb:$t | jq -r '.layers[1].digest') | tar -tvzf -; done
-rw-r--r-- 0/0         6 2026-09-29 16:18:12 built.txt
-rw-r--r-- 0/0         6 2026-09-29 16:18:15 built.txt
```

The second command gets the `RUN` layer's digest from the manifest (`.layers[1]`, counting from 0), downloads that blob and lists it. In `tar -tvzf -`, `-t` lists instead of extracting, `-v` shows the long form with owner, size and time, `-z` unzips the gzip layer and `-f -` reads from standard input. `built.txt` still carries the time each build ran: `SOURCE_DATE_EPOCH` alone does not touch the files inside layers.

The BuildKit docs list exactly what the value is used for:

- "the `created` timestamp in the OCI Image Config"
- "the `created` timestamp in the `history` objects in the OCI Image Config"
- "the `org.opencontainers.image.created` annotation in the OCI Image Index"
- "the timestamp of the files exported with the `local` exporter"
- "the timestamp of the files exported with the `tar` exporter"

The files inside an image's layers are not on that list. They need an exporter option.

### How the value reaches the build

Buildx copies the environment variable into the build arguments only when no `--build-arg SOURCE_DATE_EPOCH` is given and the value is not empty (from the source):

```go
if _, ok := opts.BuildArgs[epoch.SourceDateEpochEnv]; !ok {
	if v := os.Getenv(epoch.SourceDateEpochEnv); v != "" {
		opts.BuildArgs[epoch.SourceDateEpochEnv] = v
	}
}
```

So `--build-arg SOURCE_DATE_EPOCH=…` wins over the environment, and an empty variable is the same as none. The values it accepts, tried:

```console runnable
$ SOURCE_DATE_EPOCH= docker buildx build -q --no-cache --provenance=false -t lab/rb:empty . ; echo "exit=$?"
sha256:765a669eb70bb1bcf3ff16dda9caabaa45364a3d95d69a5fb11e25c20b860e50
exit=0
$ docker image inspect lab/rb:empty --format "{{.Created}}" 2>&1
2026-09-29T16:27:20.017407051Z
$ SOURCE_DATE_EPOCH=yesterday docker buildx build -q --no-cache --provenance=false -t lab/rb:bad . 2>&1 | tail -1
ERROR: failed to build: failed to solve: invalid SOURCE_DATE_EPOCH: yesterday
$ SOURCE_DATE_EPOCH=1788264000000 docker buildx build -q --no-cache --provenance=false -t lab/rb:ms . 2>&1 | tail -1
ERROR: failed to build: failed to solve: failed to marshal image config: json: error calling MarshalJSON for type *time.Time: Time.MarshalJSON: year outside of range [0,9999]
```

- **Empty** is silently ignored. The build succeeds and the image gets the current time. This is the most dangerous case, because nothing tells you the build is no longer reproducible.
- **Not a number** fails the build.
- **Milliseconds** fail too. `1788264000000` is a time in milliseconds, as JavaScript's `Date.now()` gives. Read as seconds, it is about 56,000 years from now, which JSON cannot write as a date. The value must be in seconds.

Buildx does the same for `docker buildx bake`. `--print` shows the variable turned into a build argument of the target:

```console runnable
$ cat docker-bake.hcl
target "default" {
  output = ["type=oci,dest=bake.tar,rewrite-timestamp=true"]
}
$ SOURCE_DATE_EPOCH=0 docker buildx bake --print | jq -c .target.default
#1 [internal] load local bake definitions
#1 reading docker-bake.hcl 82B / 82B done
#1 DONE 0.0s
{"context":".","dockerfile":"Dockerfile","args":{"SOURCE_DATE_EPOCH":"0"},"output":[{"dest":"bake.tar","rewrite-timestamp":"true","type":"oci"}]}
```

Building the target writes the archive. The image inside is the same `0ffb58410ef5…` that every reproducible build below makes, dated 1970:

```console runnable
$ SOURCE_DATE_EPOCH=0 docker buildx bake --progress=quiet
$ m=$(tar -xOf bake.tar index.json | jq -r '.manifests[0].digest[7:]'); tar -xOf bake.tar index.json | jq -r '.manifests[0].digest'; c=$(tar -xOf bake.tar blobs/sha256/$m | jq -r '.config.digest[7:]'); tar -xOf bake.tar blobs/sha256/$c | jq -r .created
sha256:0ffb58410ef5a0e16f915cb36cd2b771844a39d77e7540506d39d17e79a2f084
1970-01-01T00:00:00Z
```

The second command reads `index.json` for the manifest's digest, opens that manifest under `blobs/sha256/` to find the config's digest, and prints the config's `created`. The Provenance section below explains the archive's layout.

## rewrite-timestamp

`rewrite-timestamp` is an option of the `image`, `registry`, `oci` and `docker` exporters: "Rewrite the file timestamps to the `SOURCE_DATE_EPOCH` value" (from the docs). Its default is `false`. "The `rewrite-timestamp` option is available since BuildKit v0.13" (from the BuildKit docs).

`-t … --push` is short for the `image` exporter with `push=true`. To add an option, write the exporter out in full with `--output`:

```console runnable
$ SOURCE_DATE_EPOCH=0 docker buildx build --no-cache --provenance=false --output type=image,name=localhost:5000/lab/rb:e,push=true,rewrite-timestamp=true . 2>&1 | tail -1
ERROR: failed to build: failed to solve: exporter option "rewrite-timestamp" conflicts with "unpack"
```

On the default `docker` driver it fails. The Engine's `image` exporter stores the image in the containerd image store and, by default, unpacks it there. `unpack` is another option of the `image` exporter: "Unpack image after creation (for use with containerd)" (from the docs). Unpacking extracts the layers into snapshots that containers start from, and BuildKit refuses to rewrite layers and unpack them in the same export. Turning unpacking off works:

```console runnable
$ SOURCE_DATE_EPOCH=0 docker buildx build -q --no-cache --provenance=false --output type=image,name=localhost:5000/lab/rb:e,push=true,rewrite-timestamp=true,unpack=false .
sha256:0ffb58410ef5a0e16f915cb36cd2b771844a39d77e7540506d39d17e79a2f084
$ crane digest --insecure localhost:5000/lab/rb:e
sha256:0ffb58410ef5a0e16f915cb36cd2b771844a39d77e7540506d39d17e79a2f084
```

An image stored with `unpack=false` still runs:

```console runnable
$ SOURCE_DATE_EPOCH=0 docker buildx build -q --no-cache --provenance=false --output type=image,name=lab/rb:store,rewrite-timestamp=true,unpack=false .
sha256:0ffb58410ef5a0e16f915cb36cd2b771844a39d77e7540506d39d17e79a2f084
$ docker image ls lab/rb --format "{{.Repository}}:{{.Tag}} {{.ID}}"
lab/rb:store 0ffb58410ef5
$ docker run --rm lab/rb:store cat /app.txt /built.txt
hello
built
$ docker image inspect lab/rb:store --format "{{.Created}}"
1970-01-01T00:00:00Z
```

`docker image ls` shows the ID `0ffb58410ef5`, the same digest as the pushed image, and the container reads both files.

### A failed build that still tags an image

The failing command again, with a new name, then the short form `-t … --load`, each with its exit code:

```console runnable
$ SOURCE_DATE_EPOCH=0 docker buildx build --no-cache --provenance=false --output type=image,name=lab/rb:half,rewrite-timestamp=true . > half.log 2>&1; echo "exit=$?"; tail -1 half.log
exit=1
ERROR: failed to build: failed to solve: exporter option "rewrite-timestamp" conflicts with "unpack"
$ SOURCE_DATE_EPOCH=0 docker buildx build --no-cache --provenance=false -t lab/rb:plain --load --output type=image,rewrite-timestamp=true . > plain.log 2>&1; echo "exit=$?"; tail -1 plain.log
exit=1
ERROR: failed to build: failed to solve: exporter option "rewrite-timestamp" conflicts with "unpack"
$ docker image ls lab/rb --format "{{.Repository}}:{{.Tag}} {{.ID}}"
lab/rb:half 0ffb58410ef5
lab/rb:plain 0ffb58410ef5
lab/rb:store 0ffb58410ef5
$ docker run --rm lab/rb:half cat /app.txt
hello
$ docker image inspect lab/rb:half --format "{{.Created}}"
1970-01-01T00:00:00Z
$ docker image rm lab/rb:store lab/rb:half lab/rb:plain
Untagged: lab/rb:store
Untagged: lab/rb:half
Untagged: lab/rb:plain
```

Both builds exited with 1, yet `lab/rb:half` and `lab/rb:plain` exist, with the rewritten digest `0ffb58410ef5`, and they run. The image was stored before the unpack step refused. A script that checks only whether the tag exists would think the build worked; one that checks the exit code is right to stop. After a failed export, remove the tag.

### On a docker-container builder

A `docker-container` builder runs BuildKit in a container with its own image store and does not unpack, so the plain option works. `--driver-opt network=host` shares the machine's network, so the builder reaches `localhost:5000`:

```console runnable
$ docker buildx create --name repro --driver docker-container --driver-opt network=host
repro
$ SOURCE_DATE_EPOCH=0 docker buildx build --builder repro -q --no-cache --provenance=false --output type=image,name=localhost:5000/lab/rb:f,push=true,rewrite-timestamp=true . 2>&1 | tail -1
sha256:698118226f3164f978d9eff7a1a229dc68604e9ac721f3cba3758e0cccd63a37
$ sleep 2
$ SOURCE_DATE_EPOCH=0 docker buildx build --builder repro -q --no-cache --provenance=false --output type=image,name=localhost:5000/lab/rb:g,push=true,rewrite-timestamp=true .
sha256:698118226f3164f978d9eff7a1a229dc68604e9ac721f3cba3758e0cccd63a37
$ crane digest --insecure localhost:5000/lab/rb:f; crane digest --insecure localhost:5000/lab/rb:g
sha256:0ffb58410ef5a0e16f915cb36cd2b771844a39d77e7540506d39d17e79a2f084
sha256:0ffb58410ef5a0e16f915cb36cd2b771844a39d77e7540506d39d17e79a2f084
```

Two builds, two seconds apart, one digest: `0ffb58410ef5…`. It is also the digest the `docker` driver made with `unpack=false`, so the bytes do not depend on the driver. `-q` printed `698118226f31…` here, which is not the manifest digest. This exporter reports the config digest, and the manifest confirms it:

```console runnable
$ crane manifest --insecure localhost:5000/lab/rb:f | jq -r '.config.digest'
sha256:698118226f3164f978d9eff7a1a229dc68604e9ac721f3cba3758e0cccd63a37
```

The layers now carry the epoch:

```console runnable
$ for i in 1 2; do crane blob --insecure localhost:5000/lab/rb@$(crane manifest --insecure localhost:5000/lab/rb:f | jq -r ".layers[$i].digest") | tar -tvzf -; done
-rw-r--r-- 0/0         6 1970-01-01 00:00:00 built.txt
-rw-r--r-- 0/0         6 1970-01-01 00:00:00 app.txt
$ crane manifest --insecure localhost:5000/lab/rb:f | jq -r '[.layers[].digest[7:19]] | join(" ")'
16fc4f52163f 83f492feeff5 e0255a9d3fe1
$ crane manifest --platform linux/arm64 alpine:3.22 | jq -r '[.layers[].digest[7:19]] | join(" ")'
16fc4f52163f
$ crane blob --insecure localhost:5000/lab/rb@$(crane manifest --insecure localhost:5000/lab/rb:f | jq -r '.layers[0].digest') | tar -tvzf - | head -2
drwxr-xr-x 0/0         0 2026-09-17 17:35:01 bin/
lrwxrwxrwx 0/0         0 2026-09-17 17:35:00 bin/arch -> /bin/busybox
```

- The `RUN` and `COPY` layers both say 1970-01-01. The `COPY` layer's digest changed too (`e0255a9d3fe1`, before `a883e881bd70`), because `app.txt`'s time was rewritten.
- The first layer is still `16fc4f52163f`, alpine's own layer for arm64, and its files keep alpine's dates. Base layers are reused as they are, so the image still shares them with every other image built on alpine.

The whole config, with the times and the `diff_ids`, the digests of the uncompressed layers:

```console runnable
$ crane config --insecure localhost:5000/lab/rb:f | jq .
{
  "architecture": "arm64",
  "config": {
    "Env": [
      "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
    ],
    "Cmd": [
      "/bin/sh"
    ],
    "WorkingDir": "/"
  },
  "created": "1970-01-01T00:00:00Z",
  "history": [
    {
      "created": "2026-09-17T20:37:30.780047516Z",
      "created_by": "ADD alpine-minirootfs-3.22.6-aarch64.tar.gz / # buildkit",
      "comment": "buildkit.dockerfile.v0"
    },
    {
      "created": "2026-09-17T20:37:30.780047516Z",
      "created_by": "CMD [\"/bin/sh\"]",
      "comment": "buildkit.dockerfile.v0",
      "empty_layer": true
    },
    {
      "created": "1970-01-01T00:00:00Z",
      "created_by": "RUN /bin/sh -c echo \"built\" > /built.txt # buildkit",
      "comment": "buildkit.dockerfile.v0"
    },
    {
      "created": "1970-01-01T00:00:00Z",
      "created_by": "COPY app.txt /app.txt # buildkit",
      "comment": "buildkit.dockerfile.v0"
    }
  ],
  "os": "linux",
  "rootfs": {
    "type": "layers",
    "diff_ids": [
      "sha256:9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500",
      "sha256:5b6403555132a3048c6d1907662a322e83b2b3fa7421c6e6b712d5b43a6007f0",
      "sha256:98ed3e274d327b57f3e836141cdabbb1bcd4c3fd963eae6d0c8c5049a4da3199"
    ]
  }
}
```

The `created_by` of the first entry names the release inside the base image: `alpine-minirootfs-3.22.6`. When alpine publishes 3.22.7, the same `FROM alpine:3.22` pulls a new base layer and every digest changes. The Source policies section below pins that.

### It clamps, it does not set

The docs say the option rewrites file times "to the `SOURCE_DATE_EPOCH` value". The test: set `app.txt` to 2020, which is older than the epoch used next, 2026-09-01 12:00:00 UTC (`1788264000`):

```console runnable
$ touch -d '2020-01-01 00:00:00' app.txt && stat -c '%y %n' app.txt
2020-01-01 00:00:00.000000000 +0000 app.txt
$ SOURCE_DATE_EPOCH=1788264000 docker buildx build --builder repro -q --no-cache --provenance=false --output type=image,name=localhost:5000/lab/rb:clamp,push=true,rewrite-timestamp=true .
sha256:f9a01a3cb31a9c7f8903345f03c17e4742cc1bd59ee0b6a038c90a813615c471
$ for i in 1 2; do crane blob --insecure localhost:5000/lab/rb@$(crane manifest --insecure localhost:5000/lab/rb:clamp | jq -r ".layers[$i].digest") | tar -tvzf -; done
-rw-r--r-- 0/0         6 2026-09-01 12:00:00 built.txt
-rw-r--r-- 0/0         6 2020-01-01 00:00:00 app.txt
$ crane config --insecure localhost:5000/lab/rb:clamp | jq -c '{created}'
{"created":"2026-09-01T12:00:00Z"}
```

`built.txt`, written during the build, was newer than the epoch and was moved back to it. `app.txt`, older than the epoch, kept its 2020 time. So the option is a clamp: times later than `SOURCE_DATE_EPOCH` become `SOURCE_DATE_EPOCH`, and earlier times stay. That is what makes a commit time work well: a fresh `git clone` sets every file to the time of the clone, which is later than the commit, so every file is clamped to the commit time.

### Without the cache, and as a build argument

The builder's cache is emptied with `docker buildx prune` (`-a` removes everything, not only unused dangling records, and `-f` skips the prompt). Then the image is built once more without `--no-cache`, and once with a build argument instead of the environment:

```console runnable
$ docker buildx prune --builder repro -af >/dev/null
$ SOURCE_DATE_EPOCH=0 docker buildx build --builder repro -q --provenance=false --output type=image,name=localhost:5000/lab/rb:h,push=true,rewrite-timestamp=true .
sha256:698118226f3164f978d9eff7a1a229dc68604e9ac721f3cba3758e0cccd63a37
$ docker buildx build --builder repro -q --no-cache --provenance=false --build-arg SOURCE_DATE_EPOCH=0 --output type=image,name=localhost:5000/lab/rb:i,push=true,rewrite-timestamp=true .
sha256:698118226f3164f978d9eff7a1a229dc68604e9ac721f3cba3758e0cccd63a37
$ crane digest --insecure localhost:5000/lab/rb:h; crane digest --insecure localhost:5000/lab/rb:i
sha256:0ffb58410ef5a0e16f915cb36cd2b771844a39d77e7540506d39d17e79a2f084
sha256:0ffb58410ef5a0e16f915cb36cd2b771844a39d77e7540506d39d17e79a2f084
```

Still `0ffb58410ef5…`, even though `app.txt` is now dated 2020. With an epoch of 0, every time in a new layer is later than the epoch, so every file, 2020 or not, is clamped to 1970-01-01. The cache made no difference either: the bytes come from the inputs and the epoch, not from what the builder remembers.

```quiz
id: epoch-only
question: "Two `--no-cache` builds of the same Dockerfile both set `SOURCE_DATE_EPOCH=0`, and neither uses `rewrite-timestamp`. The Dockerfile has a `RUN` step that writes a file. Do the digests match?"
options:
  - Yes, the epoch fixes every time in the image
  - text: "No: the config and history times match, but the file the `RUN` step wrote keeps the time of each build inside its layer"
    correct: true
  - No, because the base image is pulled twice
  - Yes, if the builds run in the same second
explain: "`SOURCE_DATE_EPOCH` sets the config's `created`, the history's times, the index annotation and the files of the `local` and `tar` exporters. Files inside an image's layers need `rewrite-timestamp=true`."
```

```quiz
id: clamp
question: "`app.txt` is dated 2020-01-01. A build runs with `SOURCE_DATE_EPOCH` set to 2026-09-01 and `rewrite-timestamp=true`. What time does `app.txt` have in the image's `COPY` layer?"
options:
  - "2026-09-01, the epoch"
  - text: "2020-01-01: the option only moves times that are later than the epoch"
    correct: true
  - "1970-01-01"
  - The time of the build
explain: "In the test, `built.txt` (written during the build) became 2026-09-01 12:00:00 and `app.txt` kept 2020-01-01 00:00:00. It is a clamp, not a set."
```

```quiz
id: unpack-conflict
question: "On the default `docker` driver, `--output type=image,name=app:1,rewrite-timestamp=true` fails with `exporter option \"rewrite-timestamp\" conflicts with \"unpack\"`. Which change keeps the image in the Engine's store and makes the build pass?"
options:
  - Add `--load`
  - text: "Add `unpack=false` to the same `--output`"
    correct: true
  - Use `-t app:1` instead of `name=app:1`
  - Drop `SOURCE_DATE_EPOCH`
explain: "The Engine's exporter unpacks by default. With `unpack=false` the image was stored, listed by `docker image ls` and still ran. A `docker-container` builder, or `type=oci` to a file, avoids the conflict too."
```

```quiz
id: failed-export
question: "A build fails with the `rewrite-timestamp` and `unpack` conflict and exits with 1. What is in `docker image ls` afterwards?"
options:
  - Nothing, the failed build left nothing
  - A dangling image with no tag
  - text: "The image, with its tag and the rewritten digest, and it runs"
    correct: true
  - The previous image with that tag, unchanged
explain: "The image was stored before the unpack step refused. Check the exit code, not whether the tag exists, and remove the tag after a failed export."
```

## Provenance breaks the match

A provenance attestation records how the image was built, including when. The same two builds with `--provenance=mode=max`:

```console runnable
$ SOURCE_DATE_EPOCH=0 docker buildx build --builder repro -q --no-cache --provenance=mode=max --output type=image,name=localhost:5000/lab/rb:p1,push=true,rewrite-timestamp=true .
sha256:05959515f5863045437879f88d60425c29efaf88cb7ace7933c5262143acd990
$ sleep 2
$ SOURCE_DATE_EPOCH=0 docker buildx build --builder repro -q --no-cache --provenance=mode=max --output type=image,name=localhost:5000/lab/rb:p2,push=true,rewrite-timestamp=true .
sha256:255d831e9090b009865b45ca942e8ce512a58e1daaeae153b3f0b810566a9b57
$ crane digest --insecure localhost:5000/lab/rb:p1; crane digest --insecure localhost:5000/lab/rb:p2
sha256:05959515f5863045437879f88d60425c29efaf88cb7ace7933c5262143acd990
sha256:255d831e9090b009865b45ca942e8ce512a58e1daaeae153b3f0b810566a9b57
```

With an attestation, the tag points to an index, and `-q` printed the index digest. The two indexes differ. Their entries show why:

```console runnable
$ for t in p1 p2; do crane manifest --insecure localhost:5000/lab/rb:$t | jq -c '[.manifests[] | {digest: .digest[7:19], platform: (.platform.os + "/" + .platform.architecture)}]'; done
[{"digest":"0ffb58410ef5","platform":"linux/arm64"},{"digest":"d09940bf7ce5","platform":"unknown/unknown"}]
[{"digest":"0ffb58410ef5","platform":"linux/arm64"},{"digest":"8cb35c1f9c2e","platform":"unknown/unknown"}]
```

The `linux/arm64` image is `0ffb58410ef5` in both: the image itself is reproducible. Only the attestation manifest, with the platform `unknown/unknown`, differs. To see which fields, a short script prints every JSON path whose value is not the same in two files:

```console runnable
$ cat provdiff.sh
# print each JSON path whose value differs between two files
jq -c 'paths(scalars)' "$1" | while read -r p; do
  a=$(jq -c "getpath($p)" "$1"); b=$(jq -c "getpath($p)" "$2")
  [ "$a" != "$b" ] && echo "$p: $a -> $b"
done
```

`paths(scalars)` lists the path to every string, number, Boolean and null in the first file, such as `["predicate","runDetails","metadata","startedOn"]`. `getpath($p)` reads the value at that path from each file, and the script prints the paths where they differ. The provenance is the one layer of each attestation manifest:

```console runnable
$ for t in p1 p2; do a=$(crane manifest --insecure localhost:5000/lab/rb:$t | jq -r '.manifests[1].digest'); l=$(crane manifest --insecure localhost:5000/lab/rb@$a | jq -r '.layers[0].digest'); crane blob --insecure localhost:5000/lab/rb@$l > prov-$t.json; done
$ sh provdiff.sh prov-p1.json prov-p2.json | cut -c1-160
["subject",0,"name"]: "pkg:docker/localhost%3A5000/lab/rb@p1?platform=linux%2Farm64" -> "pkg:docker/localhost%3A5000/lab/rb@p2?platform=linux%2Farm64"
["predicate","buildDefinition","internalParameters","buildConfig","digestMapping","sha256:526f1117a5ffb6984bd0ae45a7ccc9e214c86d88d57436f37ded1f9a790675c6"]: "s
["predicate","buildDefinition","internalParameters","buildConfig","digestMapping","sha256:a90653997aec2fc810307fe8a3e4e1c8cab2be59b4cc730f2d903ce9972872eb"]: "s
["predicate","buildDefinition","internalParameters","buildConfig","digestMapping","sha256:f86036f25ad0faacd93f399f3d70823f14b71105d02a5d4df0569a9250aebf05"]: "s
["predicate","runDetails","metadata","invocationId"]: "8a1y1u16iaumvyx0xov9ph4v3" -> "08qo5exii5qc93650tpk1b0ih"
["predicate","runDetails","metadata","startedOn"]: "2026-09-29T16:18:47.594510509Z" -> "2026-09-29T16:18:50.11522251Z"
["predicate","runDetails","metadata","finishedOn"]: "2026-09-29T16:18:47.926036717Z" -> "2026-09-29T16:18:50.461823718Z"
["predicate","runDetails","metadata","buildkit_metadata","source","infos",0,"digestMapping","sha256:0cb3199bf964a58c01a1d6664de529ba42e4ea1a5f2008f63c018c8aec93
["predicate","runDetails","metadata","buildkit_metadata","source","infos",0,"digestMapping","sha256:8c5dff2312d4ac57a9f9a04185237506cf54293ee24c0d382fe4b7cf8cd3
["predicate","runDetails","metadata","buildkit_metadata","layers","step1:0",0,1,"digest"]: "sha256:0ac8f2e806c05c76a9d5531d5b6d1b215d87d7da994bb7de42b122c38992a
["predicate","runDetails","metadata","buildkit_metadata","layers","step3:0",0,1,"digest"]: "sha256:0ac8f2e806c05c76a9d5531d5b6d1b215d87d7da994bb7de42b122c38992a
```

`cut -c1-160` shortens each line to 160 characters. The differences:

- **`subject[0].name`** holds the tag, `p1` or `p2`. Pushing both builds under the same tag would make it equal.
- **`invocationId`** is a random ID for each build, and **`startedOn`** and **`finishedOn`** are the real times the build ran. `SOURCE_DATE_EPOCH` does not change them, because they describe the build, not the image.
- **`digestMapping`** (max mode only) maps BuildKit's internal step digests, which change from run to run.
- **`buildkit_metadata.layers`** (max mode only) records the layer each step made before the timestamps were rewritten. Those layers still hold the time of the build, so their digests change.

`min` mode records less:

```console runnable
$ SOURCE_DATE_EPOCH=0 docker buildx build --builder repro -q --no-cache --provenance=mode=min --output type=image,name=localhost:5000/lab/rb:m1,push=true,rewrite-timestamp=true .
sha256:9c1df662b21bab377b6e8ebdab33ea3c0392d1e7a669c449f78ac57b0e04e0b1
$ sleep 2
$ SOURCE_DATE_EPOCH=0 docker buildx build --builder repro -q --no-cache --provenance=mode=min --output type=image,name=localhost:5000/lab/rb:m2,push=true,rewrite-timestamp=true .
sha256:6200898b708f2ca761b85b48d9e9fe60c463cbe2721c2e6731889fbe0cc9eb96
$ for t in m1 m2; do a=$(crane manifest --insecure localhost:5000/lab/rb:$t | jq -r '.manifests[1].digest'); l=$(crane manifest --insecure localhost:5000/lab/rb@$a | jq -r '.layers[0].digest'); crane blob --insecure localhost:5000/lab/rb@$l > prov-$t.json; done
$ sh provdiff.sh prov-m1.json prov-m2.json | cut -c1-160
["subject",0,"name"]: "pkg:docker/localhost%3A5000/lab/rb@m1?platform=linux%2Farm64" -> "pkg:docker/localhost%3A5000/lab/rb@m2?platform=linux%2Farm64"
["predicate","runDetails","metadata","invocationId"]: "ns91laubt6vlywq46s935f6nd" -> "1rjimrlsztvmm4598zx78x3ug"
["predicate","runDetails","metadata","startedOn"]: "2026-09-29T16:18:51.33887301Z" -> "2026-09-29T16:18:53.834075595Z"
["predicate","runDetails","metadata","finishedOn"]: "2026-09-29T16:18:51.706487969Z" -> "2026-09-29T16:18:54.179029887Z"
```

Even the smallest provenance holds an ID and two real times, so an index with an attestation is never reproducible. Compare the digest of the platform's image manifest inside the index instead: that is what `docker pull --platform` resolves to and what a container runs. Or build without the attestation, with `--provenance=false`, when all you need is the comparison.

### Default provenance and archives

By default Buildx asks for a `min` provenance, but with an extra setting (from the source):

```go
if !noProv {
	so.FrontendAttrs["attest:provenance"] = "mode=min,inline-only=true"
}
```

`inline-only`: "Only embed provenance into exporters that support inline content, specifically only exporters that produce container images" (from the BuildKit docs). In BuildKit v0.33.0, only the `image` exporter sets `ForceInlineAttestations: true`. The `oci` exporter, which also writes `docker` archives, does not. So a pushed image gets the default attestation, as the pushes in the Configuring Buildx with environment variables lesson of this module showed, and an `oci` or `docker` archive does not. The same build to an OCI archive, without and with an explicit `--provenance`:

```console runnable
$ SOURCE_DATE_EPOCH=0 docker buildx build -q --no-cache -o type=oci,dest=three.tar,rewrite-timestamp=true .
sha256:698118226f3164f978d9eff7a1a229dc68604e9ac721f3cba3758e0cccd63a37
$ tar -xOf three.tar index.json | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.index.v1+json",
  "manifests": [
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:0ffb58410ef5a0e16f915cb36cd2b771844a39d77e7540506d39d17e79a2f084",
      "size": 1008,
      "annotations": {
        "org.opencontainers.image.created": "1970-01-01T00:00:00Z"
      },
      "platform": {
        "architecture": "arm64",
        "os": "linux"
      }
    }
  ]
}
$ SOURCE_DATE_EPOCH=0 docker buildx build -q --no-cache --provenance=mode=min -o type=oci,dest=four.tar,rewrite-timestamp=true .
sha256:f5a7a7a5d13dacf5f8c654a43630fd733a929f39f4fb171cb437344998adba57
$ tar -xOf four.tar index.json | jq -c ".manifests[] | {mediaType, digest: .digest[7:19]}"
{"mediaType":"application/vnd.oci.image.index.v1+json","digest":"f5a7a7a5d13d"}
$ tar -xOf four.tar blobs/sha256/$(tar -xOf four.tar index.json | jq -r '.manifests[0].digest[7:]') | jq -c '[.manifests[] | {digest: .digest[7:19], platform: (.platform.os + "/" + .platform.architecture)}]'
[{"digest":"0ffb58410ef5","platform":"linux/arm64"},{"digest":"5ea513ae9e40","platform":"unknown/unknown"}]
```

An OCI archive is a tar of an OCI image layout: `index.json` at the top lists what it holds, and every manifest, config and layer is a file under `blobs/sha256/` named by its digest. `tar -xOf` extracts one file to standard output (`-O`).

- **`three.tar`**, with no `--provenance` flag, lists the image manifest `0ffb58410ef5…` directly. The default attestation was dropped. This ran on the default `docker` driver, and `oci` exports have no unpack step, so no `unpack=false` was needed.
- **`four.tar`**, with `--provenance=mode=min` (no `inline-only`), lists an index, and that index holds the image and an attestation, as a registry push does.

The same image, `0ffb58410ef5…`, came out of every reproducible build in this lesson so far: pushed from two drivers, stored in the Engine and written to an archive.

```quiz
id: compare-digest
question: "A release job pushes with the default provenance and `SOURCE_DATE_EPOCH` plus `rewrite-timestamp=true`. A rebuild gets a different `crane digest`. How do you check whether the image is really the same?"
options:
  - It isn't; one of the settings is not working
  - text: "Compare the digest of the platform's image manifest inside the index; the attestation holds an ID and real start and finish times, so the index always changes"
    correct: true
  - Compare the `-q` output of both builds
  - Push both under the same tag and compare again
explain: "In the test, `p1` and `p2` were different indexes, and both listed the `linux/arm64` image `0ffb58410ef5`. `invocationId`, `startedOn` and `finishedOn` changed even in `min` mode."
```

```quiz
id: inline-only
question: "`SOURCE_DATE_EPOCH=0 docker buildx build -o type=oci,dest=app.tar,rewrite-timestamp=true .` runs with no `--provenance` flag. What does `index.json` in `app.tar` list?"
options:
  - An index with the image and a `min` provenance attestation
  - text: "The image manifest itself, with no attestation"
    correct: true
  - An index with the image and a `max` provenance attestation
  - Nothing; the `oci` exporter needs `--provenance=false`
explain: "Buildx's default is `mode=min,inline-only=true`, and only the `image` exporter forces inline attestations. An explicit `--provenance=mode=min` does add the attestation to the archive."
```

## Where the time comes from

`0` works for comparing, but "built on 1970-01-01" says nothing. The time should mean something, and should still be the same on every rebuild.

### A default in the Dockerfile

"When the caller does not pass `SOURCE_DATE_EPOCH`, the Dockerfile may define a default in the global scope" (from the BuildKit docs), with an `ARG` before the first `FROM`:

```console runnable
$ cat Dockerfile.default
ARG SOURCE_DATE_EPOCH=1704067200
FROM alpine:3.22
RUN echo "built" > /built.txt
COPY app.txt /app.txt
$ docker buildx build -q --no-cache --provenance=false -f Dockerfile.default -t localhost:5000/lab/rb:j --push .
sha256:bfd801978599caca5ebbf1c2e700d29359c340649cee63c8cfaf4163f31416b1
$ crane config --insecure localhost:5000/lab/rb:j | jq -c '{created}'
{"created":"2024-01-01T00:00:00Z"}
$ SOURCE_DATE_EPOCH=0 docker buildx build -q --no-cache --provenance=false -f Dockerfile.default -t localhost:5000/lab/rb:k --push .
sha256:bfda4dac6053a9aa48d30d15bcc45f3548dbd06364e56c03fafce8276a163e65
$ crane config --insecure localhost:5000/lab/rb:k | jq -c '{created}'
{"created":"1970-01-01T00:00:00Z"}
```

`1704067200` is 2024-01-01 00:00:00 UTC. The default applies when nothing is passed, and a value from the caller, here the environment, replaces it, as with any `ARG`. The file times inside layers still need `rewrite-timestamp=true` from the caller: a Dockerfile cannot set exporter options.

### The last commit

The usual choice is the time of the commit being built. A commit is made here with a fixed time, so the numbers are easy to check:

```console runnable
$ git add Dockerfile app.txt && GIT_COMMITTER_DATE='2026-09-01T12:00:00Z' GIT_AUTHOR_DATE='2026-09-01T12:00:00Z' git commit -qm first
$ git log -1 --pretty=%ct
1788264000
$ date -u -d @1788264000
Tue Sep  1 12:00:00 UTC 2026
$ SOURCE_DATE_EPOCH=$(git log -1 --pretty=%ct) docker buildx build -q --no-cache --provenance=false -t localhost:5000/lab/rb:l --push .
sha256:f31ef574531cc9f73de781cd5de12044aaf5a154e3395b1e874504b9bcf0e755
$ crane config --insecure localhost:5000/lab/rb:l | jq -c '{created}'
{"created":"2026-09-01T12:00:00Z"}
```

- **`GIT_COMMITTER_DATE` and `GIT_AUTHOR_DATE`** make Git use those times for the commit instead of now.
- **`git log -1 --pretty=%ct`** prints the last commit's committer date (`%c`) as a Unix time (`t`). `-1` limits the output to one commit.
- **`date -u -d @1788264000`** turns the number back into a date, in UTC (`-u`), to check it.

The image says when its source was last changed, and every rebuild of that commit says the same.

### The special value context

"The Dockerfile frontend also supports the special value `SOURCE_DATE_EPOCH=context`. This resolves the main build context to a numeric Unix timestamp before the build" (from the BuildKit docs):

- "git context: commit time"
- "HTTP context: `Last-Modified`, or the newest archive entry mtime when building from an archive without `Last-Modified`"
- "local context: ignored, leaving `SOURCE_DATE_EPOCH` unset"

To try all three, the repository was cloned as a bare repository into `~/lab/rb/srv/app.git` and prepared for plain HTTP with `git update-server-info`. The two files were packed into `~/lab/rb/srv/ctx.tar.gz`, dated 2025-06-01 with `touch -d`. An `nginx:alpine` container serves the folder on `127.0.0.1:8088`:

```console runnable
$ docker buildx build -q --no-cache --provenance=false --build-arg SOURCE_DATE_EPOCH=context -t localhost:5000/lab/rb:ctx-git --push http://127.0.0.1:8088/app.git#main
sha256:16adcce1931cf8141cef7412ccdcd1ca1eaca60af1322743692dc88697d3907e
$ crane config --insecure localhost:5000/lab/rb:ctx-git | jq -c '{created}'
{"created":"2026-09-01T12:00:00Z"}
$ curl -sI http://127.0.0.1:8088/ctx.tar.gz | grep -i last-modified
Last-Modified: Sun, 01 Jun 2025 00:00:00 GMT
$ docker buildx build -q --no-cache --provenance=false --build-arg SOURCE_DATE_EPOCH=context -t localhost:5000/lab/rb:ctx-http --push http://127.0.0.1:8088/ctx.tar.gz
sha256:1283c39b95a830c18fcd0df2ee70ecaee80d0582e76068bef16f7e001dc7656e
$ crane config --insecure localhost:5000/lab/rb:ctx-http | jq -c '{created}'
{"created":"2025-06-01T00:00:00Z"}
$ docker buildx build -q --no-cache --provenance=false --build-arg SOURCE_DATE_EPOCH=context -t localhost:5000/lab/rb:ctx-local --push .
sha256:adcf85517eccced91cf0f18b5b08055678ab1717c101b99fe5cb9cfa9f05c30e
$ crane config --insecure localhost:5000/lab/rb:ctx-local | jq -c '{created}'
{"created":"2026-09-29T16:19:02.86415171Z"}
$ SOURCE_DATE_EPOCH=context docker buildx build -q --no-cache --provenance=false -t localhost:5000/lab/rb:ctx-env --push http://127.0.0.1:8088/app.git#main
sha256:b6e15834b88d7fd330b18c7e817bd0cbbcb4a303ab1a082548964d2686f66430
$ crane config --insecure localhost:5000/lab/rb:ctx-env | jq -c '{created}'
{"created":"2026-09-01T12:00:00Z"}
```

- **The Git URL** (`…/app.git#main`, where `#main` names the branch) gave the commit time, 2026-09-01 12:00:00, with no `git log` on the client.
- **The tarball URL** gave the `Last-Modified` header the server sent, 2025-06-01. `curl -sI` sends a HEAD request and prints only the headers.
- **The local folder** gave the time of the build: the value was ignored, with no warning.
- **The environment variable** works as well as `--build-arg`, since Buildx copies it.

```quiz
id: context-local
question: "A CI job builds with `SOURCE_DATE_EPOCH=context docker buildx build -t app .` from a checked-out folder. What `created` time does the image get?"
options:
  - The time of the last commit in the folder
  - text: "The time of the build: for a local context the value is ignored, with no warning"
    correct: true
  - 1970-01-01, because `context` is not a number
  - The build fails with `invalid SOURCE_DATE_EPOCH`
explain: "Only a Git context (the commit time) and an HTTP context (`Last-Modified`) resolve. Pass `$(git log -1 --pretty=%ct)` for a local folder."
```

```quiz
id: dockerfile-default
question: "The Dockerfile starts with `ARG SOURCE_DATE_EPOCH=1704067200`, and the build runs with `SOURCE_DATE_EPOCH=0` in the environment. What is the image's `created`?"
options:
  - "2024-01-01T00:00:00Z, the Dockerfile's value"
  - text: "1970-01-01T00:00:00Z: Buildx passes the environment as a build argument, which replaces the default"
    correct: true
  - The time of the build
  - The build fails because the value is set twice
explain: "The default applies only when the caller passes nothing. The two builds in the test gave 2024-01-01 and 1970-01-01."
```

## Exported files

The `local` and `tar` exporters write the build's files to the client instead of making an image. A Dockerfile that makes one file:

```console runnable
$ cat Dockerfile.export
FROM alpine:3.22 AS gen
RUN echo report > /report.txt
FROM scratch
COPY --from=gen /report.txt /
$ docker buildx build -q -f Dockerfile.export -o out1 .

$ stat -c '%y %n' out1/report.txt
2026-09-29 16:19:04.916499003 +0000 out1/report.txt
$ SOURCE_DATE_EPOCH=0 docker buildx build -q -f Dockerfile.export -o out2 .

$ stat -c '%y %n' out2/report.txt
1970-01-01 00:00:00.000000000 +0000 out2/report.txt
$ SOURCE_DATE_EPOCH=0 docker buildx build -q -f Dockerfile.export -o type=tar,dest=out.tar .

$ tar -tvf out.tar
-rw-r--r-- 0/0         7 1970-01-01 00:00:00 report.txt
$ SOURCE_DATE_EPOCH=0 docker buildx build --builder repro -q -f Dockerfile.export -o type=oci,dest=out.oci.tar .
sha256:fb77b475ea5378677c40986e7125dd5444bab46348b0dd122ed272a20aa0e977
$ tar -xOf out.oci.tar index.json | jq -c '.manifests[0].annotations'
{"org.opencontainers.image.created":"1970-01-01T00:00:00Z"}
```

- **`-o out1`** is short for `type=local,dest=out1`. Without the epoch, `report.txt` has the time of the build. `stat -c '%y %n'` prints the modification time and the name.
- **With the epoch**, the `local` and `tar` outputs date their files 1970-01-01 without any extra option, as the docs list says.
- **`-q`** printed an empty line for them, because they make no image, so there is no ID.
- **The `oci` archive** put the `org.opencontainers.image.created` annotation on the image's entry in `index.json`. That is where the docs' "annotation in the OCI Image Index" goes. The index pushed to the registry as `p1` has no annotations at all:

  ```console runnable
  $ crane manifest --insecure localhost:5000/lab/rb:p1 | jq -c '.annotations'
  null
  ```

## Media types

A manifest names the format of itself, its config and its layers with media types, and they are part of the bytes that are hashed. The image from the `docker-container` builder uses OCI media types. The `oci-mediatypes` exporter option switches to Docker's:

```console runnable
$ crane manifest --insecure localhost:5000/lab/rb:f | jq -c '{mediaType, config: .config.mediaType, layer: .layers[0].mediaType}'
{"mediaType":"application/vnd.oci.image.manifest.v1+json","config":"application/vnd.oci.image.config.v1+json","layer":"application/vnd.oci.image.layer.v1.tar+gzip"}
$ SOURCE_DATE_EPOCH=0 docker buildx build --builder repro -q --no-cache --provenance=false --output type=image,name=localhost:5000/lab/rb:dmt,push=true,rewrite-timestamp=true,oci-mediatypes=false .
sha256:698118226f3164f978d9eff7a1a229dc68604e9ac721f3cba3758e0cccd63a37
$ crane manifest --insecure localhost:5000/lab/rb:dmt | jq -c '{mediaType, config: .config.mediaType, layer: .layers[0].mediaType}'
{"mediaType":"application/vnd.docker.distribution.manifest.v2+json","config":"application/vnd.docker.container.image.v1+json","layer":"application/vnd.docker.image.rootfs.diff.tar.gzip"}
$ crane digest --insecure localhost:5000/lab/rb:dmt
sha256:f991dbebca084e39594e35a1c81882b7b2a315ce87e3c18ba9ce5174a0ccc449
```

The config is byte for byte the same (`-q` printed the same config digest, `698118226f31…`), but the manifest is not, so its digest is `f991dbeb…` instead of `0ffb58410ef5…`. The two are the same image in different wrappers, and a digest check treats them as different.

The docs' tables are out of date on the default. The image exporter's table gives `oci-mediatypes` a default of `false`, and the OCI and Docker exporters' table says it "Defaults to `true` for `type=oci`, and `false` for `type=docker`" (from the docs). The builds here, with no `oci-mediatypes` set, got OCI types from the `image` exporter. A `type=docker` export from the `docker-container` builder, loaded into the Engine, got the same ID as the OCI image:

```console runnable
$ SOURCE_DATE_EPOCH=0 docker buildx build --builder repro -q --no-cache --provenance=false --output type=docker,name=lab/rb:dc,rewrite-timestamp=true .
sha256:0ffb58410ef5a0e16f915cb36cd2b771844a39d77e7540506d39d17e79a2f084
$ docker image ls lab/rb --format "{{.Repository}}:{{.Tag}} {{.ID}}"
lab/rb:dc 0ffb58410ef5
$ docker run --rm lab/rb:dc cat /app.txt
hello
```

The `docker` exporter sends a Docker-format archive to the Engine, which loads it. Its ID is `0ffb58410ef5`, the OCI image's digest, so it used OCI media types too; with Docker media types it would have been `f991dbeb…`. The BuildKit docs explain the change: the current compatibility version, `30`, is the one where "when `oci-mediatypes` is not set, image exports default to OCI media types". Older BuildKit releases defaulted to Docker media types. So a digest made by one BuildKit release may not match a rebuild with another. Set `oci-mediatypes=true` yourself when digests must match across builders.

## compatibility-version

The BuildKit docs for v0.32 and v0.33 describe a way to pin that behavior: "`compatibility-version` pins digest-affecting image assembly behavior for the `image` and `oci` exporters" (from the BuildKit docs). The values:

- "`10` for the `v0.13.0` and `v0.14.0` historical path". It stores non-executable files from a Git source with mode `0666` instead of `0644`, and "BuildKit currently rejects `compression=zstd` with `compatibility-version=10`".
- "`20` for the `v0.15.0` through `v0.31.x` path". "Image exports without attestations default to Docker media types. Image exports with attestations use OCI media types because attestations require them."
- "`30` for the current path", with OCI media types by default.

In the tools you have today, you can't set it. The Buildx docs don't mention it, `docker buildx build` has no flag for it, and as an exporter option it is accepted and ignored. Even an invalid value passes:

```console runnable
$ docker buildx build --help | grep -c -i compat
0
$ docker buildx build --builder repro -q --no-cache --provenance=false --output type=image,name=localhost:5000/lab/cv:bad,push=true,compatibility-version=25 .
sha256:7bf29fe3d085608fe8ecf61a7d8cfb0378955ff501714ba291330b93da4b0c99
```

`buildctl`, BuildKit's own client, inside the builder container has no flag for it either:

```console runnable
$ docker exec buildx_buildkit_repro0 buildctl --version
buildctl github.com/moby/buildkit v0.32.2 991535e0973488b6a429096d21fa13f81f2d89d8
$ docker exec buildx_buildkit_repro0 buildctl build --frontend dockerfile.v0 --local context=/tmp/app --local dockerfile=/tmp/app --compatibility-version 20 --output type=image,name=localhost:5000/lab/cv:20,push=true 2>&1 | tail -1
error: flag provided but not defined: -compatibility-version
```

In BuildKit's source it is a field of the Go client's solve options, `SolveOpt.CompatibilityVersion`, so only programs that use the Go client can set it for now. What you can see is the version a build used, in the provenance of the metadata file:

```console runnable
$ docker buildx build -q --metadata-file meta.json -t lab/rb:meta . >/dev/null
$ jq '."buildx.build.provenance".invocation.parameters.compatibilityVersion' meta.json
30
```

Until the CLI can set it, the practical fix for media types is the one above: set `oci-mediatypes` explicitly.

```quiz
id: compat-version
question: "How do you pin `compatibility-version=20` for a build with `docker buildx build`, using Buildx v0.37.1 and BuildKit v0.32?"
options:
  - "`--compatibility-version 20`"
  - "`--output type=image,…,compatibility-version=20`"
  - text: "You can't: the flag doesn't exist, the exporter option is silently ignored and `buildctl` has no flag either"
    correct: true
  - "`--build-arg BUILDKIT_COMPATIBILITY_VERSION=20`"
explain: "Only the Go client's `SolveOpt.CompatibilityVersion` sets it. The metadata file's provenance shows the version used: `30`. Set `oci-mediatypes` yourself to pin the media types."
```

## Source policies

The config above showed `alpine-minirootfs-3.22.6`. A tag such as `alpine:3.22` is moved to each new patch release, so the same Dockerfile gives a new base layer, and a new digest, weeks later. Writing `FROM alpine:3.22@sha256:…` pins it, but only by editing the Dockerfile. A source policy pins it from outside.

`EXPERIMENTAL_BUILDKIT_SOURCE_POLICY` "Lets you specify a BuildKit source policy file for creating reproducible builds with pinned dependencies" (from the docs). Buildx reads the file named by the variable and sends it with the build (from the source):

```go
func ReadSourcePolicy() (*spb.Policy, error) {
	p := os.Getenv("EXPERIMENTAL_BUILDKIT_SOURCE_POLICY")
	if p == "" {
		return nil, nil
	}

	data, err := os.ReadFile(p)
	if err != nil {
		return nil, errors.Wrap(err, "failed to read policy file")
	}
	var pol spb.Policy
	if err := json.Unmarshal(data, &pol); err != nil {
		// maybe it's in protobuf format?
		e2 := proto.Unmarshal(data, &pol)
		if e2 != nil {
			return nil, errors.Wrap(err, "failed to parse source policy")
		}
	}

	return &pol, nil
}
```

A policy is a list of `rules`. Each rule has a `selector` that matches a source, and an `action`. The actions are (from the source):

```proto
enum PolicyAction {
	ALLOW = 0;
	DENY = 1;
	CONVERT = 2;
}
```

A source is named by an identifier with its type as a prefix: `docker-image://` for an image, followed by the full name. `alpine:3.22` in a Dockerfile is `docker-image://docker.io/library/alpine:3.22`, with the registry and the `library/` namespace written out.

### CONVERT a tag to a digest

A new Dockerfile that prints the Alpine release. `crane digest` looks up the digest the `alpine:3.21` tag points to now, and the policy swaps `alpine:3.22` for that exact image:

```console runnable
$ cat Dockerfile
FROM alpine:3.22
RUN cat /etc/alpine-release
$ crane digest alpine:3.21
sha256:ce64758a109eb420d874a118f87920e625e12d3634e03b4a5573fd9f6e5d3507
$ cat policy.json
{
  "rules": [
    {
      "action": "CONVERT",
      "selector": { "identifier": "docker-image://docker.io/library/alpine:3.22" },
      "updates": { "identifier": "docker-image://docker.io/library/alpine:3.21@sha256:ce64758a109eb420d874a118f87920e625e12d3634e03b4a5573fd9f6e5d3507" }
    }
  ]
}
```

`updates.identifier` is what the matched source becomes. Changing the release as well as pinning it makes the effect easy to see. Without and with the policy (`grep` keeps the `FROM` and `RUN` step lines and the step's output):

```console runnable
$ docker buildx build --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ (\[1/2\]|\[2/2\]|[0-9.]+ [0-9])'
#4 [1/2] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#5 [2/2] RUN cat /etc/alpine-release
#5 0.118 3.22.6
$ EXPERIMENTAL_BUILDKIT_SOURCE_POLICY=./policy.json docker buildx build --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ (\[internal\] load metadata|\[1/2\]|\[2/2\]|[0-9.]+ [0-9])'
#2 [internal] load metadata for docker.io/library/alpine:3.22
#4 [1/2] FROM docker.io/library/alpine:3.21@sha256:ce64758a109eb420d874a118f87920e625e12d3634e03b4a5573fd9f6e5d3507
#4 [1/2] FROM docker.io/library/alpine:3.21@sha256:ce64758a109eb420d874a118f87920e625e12d3634e03b4a5573fd9f6e5d3507
#5 [2/2] RUN cat /etc/alpine-release
#5 0.185 3.21.8
```

- **Without the policy**, the tag resolved to `alpine:3.22@sha256:5291449c…`, release 3.22.6.
- **With it**, the progress still says `load metadata for docker.io/library/alpine:3.22`: the frontend read the Dockerfile as written. The `FROM` step then used `alpine:3.21@sha256:ce64758a…`, and the step printed 3.21.8. The Dockerfile was not changed.

The same policy on the `docker-container` builder gave the same result:

```console runnable
$ EXPERIMENTAL_BUILDKIT_SOURCE_POLICY=./policy.json docker buildx build --builder repro --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ [0-9]'
#5 0.046 3.21.8
```

That was the last use of the `repro` builder. Removing it stops and deletes its container and its cache:

```console runnable
$ docker buildx rm repro
repro removed
```

### How selectors match

A selector that does not match does nothing, with no warning. Here the rule names `alpine:latest` while the Dockerfile uses `alpine:3.22`:

```console runnable
$ sed 's/alpine:3.22"/alpine:latest"/' policy.json > policy-miss.json && grep -c latest policy-miss.json
1
$ EXPERIMENTAL_BUILDKIT_SOURCE_POLICY=./policy-miss.json docker buildx build --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ [0-9]'
#5 0.122 3.22.6
```

The build used alpine 3.22.6, as if there were no policy. The match type decides how the identifier is compared (from the source):

```proto
enum MatchType {
	// WILDCARD is the default matching type.
	// It may first attempt to due an exact match but will follow up with a wildcard match
	// For something more powerful, use REGEX
	WILDCARD = 0;
	// EXACT treats the source identifier as a litteral string match
	EXACT = 1;
	// REGEX treats the source identifier as a regular expression
	// With regex matching you can also use match groups to replace values in the destination identifier
	REGEX = 2;
}
```

The default is `WILDCARD`, so `*` in a selector matches any text. A copy of the policy with `alpine:*` catches the Dockerfile's tag:

```console runnable
$ grep identifier policy-wild.json | head -1
      "selector": { "identifier": "docker-image://docker.io/library/alpine:*" },
$ EXPERIMENTAL_BUILDKIT_SOURCE_POLICY=./policy-wild.json docker buildx build --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ [0-9]'
#5 0.191 3.21.8
```

### DENY a source

A `DENY` rule stops any build that uses a matching source. This one blocks every `golang` image:

```console runnable
$ cat policy-deny.json Dockerfile.go
{
  "rules": [
    {
      "action": "DENY",
      "selector": { "identifier": "docker-image://docker.io/library/golang*" }
    }
  ]
}
FROM golang:1.25-alpine
RUN go version
$ EXPERIMENTAL_BUILDKIT_SOURCE_POLICY=./policy-deny.json docker buildx build --progress=plain -f Dockerfile.go . 2>&1 | tail -1
ERROR: failed to build: failed to solve: golang:1.25-alpine: failed to resolve source metadata for docker.io/library/golang:1.25-alpine: could not resolve image due to policy: source "docker-image://docker.io/library/golang:1.25-alpine" denied by policy: source denied by policy
```

The build stops before anything is pulled, and the error names the full identifier.

### Pin a download with a checksum

`ADD` with a URL downloads a file each build, and the server can change it. A `CONVERT` rule can add a checksum instead of a new identifier. Here the policy fixes the SHA-256 of a README from BuildKit's v0.10.1 tag, the example the docs use:

```console runnable
$ cat Dockerfile.http policy-http.json
FROM alpine:3.22
ADD https://raw.githubusercontent.com/moby/buildkit/v0.10.1/README.md /README.md
RUN sha256sum /README.md
{
  "rules": [
    {
      "action": "CONVERT",
      "selector": { "identifier": "https://raw.githubusercontent.com/moby/buildkit/v0.10.1/README.md" },
      "updates": { "attrs": { "http.checksum": "sha256:6e4b94fc270e708e1068be28bd3551dc6917a4fc5a61293d51bb36e6b75c4b53" } }
    }
  ]
}
$ EXPERIMENTAL_BUILDKIT_SOURCE_POLICY=./policy-http.json docker buildx build --progress=plain --no-cache -f Dockerfile.http . 2>&1 | grep -E 'README|ERROR' | tail -3
#6 [2/3] ADD https://raw.githubusercontent.com/moby/buildkit/v0.10.1/README.md /README.md
#7 [3/3] RUN sha256sum /README.md
#7 0.101 6e4b94fc270e708e1068be28bd3551dc6917a4fc5a61293d51bb36e6b75c4b53  /README.md
```

The file matched. With a checksum of all zeros, which no file has:

```console runnable
$ sed 's/6e4b94fc270e708e1068be28bd3551dc6917a4fc5a61293d51bb36e6b75c4b53/0000000000000000000000000000000000000000000000000000000000000000/' policy-http.json > policy-bad.json
$ EXPERIMENTAL_BUILDKIT_SOURCE_POLICY=./policy-bad.json docker buildx build --progress=plain --no-cache -f Dockerfile.http . 2>&1 | tail -1
ERROR: failed to build: failed to solve: digest mismatch sha256:6e4b94fc270e708e1068be28bd3551dc6917a4fc5a61293d51bb36e6b75c4b53: sha256:0000000000000000000000000000000000000000000000000000000000000000
```

The error gives the digest of what was downloaded, then the one the policy expected. If the file on the server ever changes, the build stops here instead of building something else.

### Errors in the file

Buildx reads the file before it contacts the builder, so a bad policy fails fast:

```console runnable
$ EXPERIMENTAL_BUILDKIT_SOURCE_POLICY=./nope.json docker buildx build --no-cache . 2>&1 | tail -1
ERROR: failed to read policy file: open ./nope.json: no such file or directory
$ echo '{"rules": [' > broken.json; EXPERIMENTAL_BUILDKIT_SOURCE_POLICY=./broken.json docker buildx build --no-cache . 2>&1 | tail -1
ERROR: failed to parse source policy: unexpected end of JSON input
```

The path is relative to the folder you run the command in, not to the build context.

```quiz
id: policy-miss
question: "A policy converts `docker-image://docker.io/library/alpine:latest` to a digest. The Dockerfile says `FROM alpine:3.22`. What happens?"
options:
  - The build fails because the policy does not match
  - text: "The build uses `alpine:3.22` as if there were no policy, with no warning"
    correct: true
  - The build uses the digest from the rule
  - Buildx prints a warning and uses the tag
explain: "A selector that matches nothing does nothing. Use the exact identifier or a wildcard such as `alpine:*`, and check the `FROM` line in the progress output."
```

```quiz
id: policy-deny
question: "A policy has a `DENY` rule for `docker-image://docker.io/library/golang*`. A Dockerfile uses `FROM golang:1.25-alpine`. When does the build stop?"
options:
  - After pulling the image, when it is scanned
  - text: "While resolving the image's metadata, before anything is pulled, with `source denied by policy`"
    correct: true
  - It doesn't; `DENY` only warns
  - When the first `RUN` step starts
explain: "The error was `failed to resolve source metadata for docker.io/library/golang:1.25-alpine: could not resolve image due to policy`."
```

## In GitHub Actions

"To set the environment variable in GitHub Actions, use the built-in `env` property on the build step" (from the docs). The docs' first example, with the action versions this course uses:

```yaml
name: ci

on:
  push:

jobs:
  docker:
    runs-on: ubuntu-latest
    steps:
      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@v4

      - name: Build
        uses: docker/build-push-action@v7
        with:
          tags: user/app:latest
        env:
          SOURCE_DATE_EPOCH: 0
```

`setup-buildx-action` creates a builder with the `docker-container` driver by default (from its README), so `rewrite-timestamp=true` works there without `unpack=false`. The example sets only the variable, so the files inside the layers keep their build times. Add the option through the action's `outputs` input, for example `outputs: type=image,name=user/app:latest,push=true,rewrite-timestamp=true`.

The docs' commit-time example adds a step that reads the time with Git and stores it in `$GITHUB_ENV`, the file whose `NAME=value` lines become environment variables for the later steps:

```yaml
      - name: Get Git commit timestamps
        run: echo "TIMESTAMP=$(git log -1 --pretty=%ct)" >> $GITHUB_ENV

      - name: Build
        uses: docker/build-push-action@v7
        with:
          tags: user/app:latest
        env:
          SOURCE_DATE_EPOCH: ${{ env.TIMESTAMP }}
```

There is no `actions/checkout` step before it. build-push-action doesn't need one: "By default, this action uses the Git context, so you don't need to use the `actions/checkout` action to check out the repository as this will be done directly by BuildKit" (from its README). A `run:` step does need one. Without it, the job's folder is not a Git repository, and `git log` fails the way it fails here in a folder with no repository:

```console runnable
$ cd /tmp && git log -1 --pretty=%ct; echo "exit=$?"; cd /home/learner/lab/rb/app
fatal: not a git repository (or any parent up to mount point /)
Stopping at filesystem boundary (GIT_DISCOVERY_ACROSS_FILESYSTEM not set).
exit=128
```

The `echo` still succeeds, so the step passes and writes `TIMESTAMP=` with an empty value. The Build step then gets an empty `SOURCE_DATE_EPOCH`, which Buildx ignores, as shown above: the build works and the image has the time of the build. Two fixes:

```yaml
    steps:
      - name: Checkout
        uses: actions/checkout@v7

      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@v4

      - name: Get Git commit timestamps
        run: echo "TIMESTAMP=$(git log -1 --pretty=%ct)" >> $GITHUB_ENV

      - name: Build
        uses: docker/build-push-action@v7
        with:
          tags: user/app:latest
        env:
          SOURCE_DATE_EPOCH: ${{ env.TIMESTAMP }}
```

- **Check out first.** With `actions/checkout@v7`, `git log` has a repository to read. Its default shallow clone of one commit is enough for `-1`.
- **Or use `SOURCE_DATE_EPOCH: context`.** The action builds from the Git context by default, and for a Git context `context` resolves to the commit time, as the `ctx-env` build above did with a Git URL. This needs no checkout and no extra step.

`docker/bake-action` takes the same `env:`. "Since `v6` this action uses the Git context to build from a remote bake definition by default" (from its README), and Bake passes the variable on to every target, as `--print` showed above.

```command
id: epoch-oci-cmd
question: "Build the current folder into the OCI archive `app.tar`, with every time, including the files in the layers, set to the Unix epoch."
accept:
  - SOURCE_DATE_EPOCH=0 docker buildx build -o type=oci,dest=app.tar,rewrite-timestamp=true .
  - SOURCE_DATE_EPOCH=0 docker buildx build --output type=oci,dest=app.tar,rewrite-timestamp=true .
pattern: '^SOURCE_DATE_EPOCH=0 docker (buildx )?build (-o|--output)[ =]type=oci,(dest=app\.tar,rewrite-timestamp=true|rewrite-timestamp=true,dest=app\.tar) \.$'
```

```command
id: commit-epoch-cmd
question: "Build the current folder as `app:1`, dating the image with the time of the last Git commit."
accept:
  - SOURCE_DATE_EPOCH=$(git log -1 --pretty=%ct) docker buildx build -t app:1 .
  - SOURCE_DATE_EPOCH=$(git log -1 --pretty=%ct) docker build -t app:1 .
pattern: '^SOURCE_DATE_EPOCH=\$\(git log -1 --pretty=%ct\) docker (buildx )?build (-t|--tag)[ =]app:1 \.$'
```

```command
id: policy-cmd
question: "Build the current folder as `app:1` with the source policy in `policy.json` in the current folder."
accept:
  - EXPERIMENTAL_BUILDKIT_SOURCE_POLICY=./policy.json docker buildx build -t app:1 .
  - EXPERIMENTAL_BUILDKIT_SOURCE_POLICY=policy.json docker build -t app:1 .
pattern: '^EXPERIMENTAL_BUILDKIT_SOURCE_POLICY=(\./)?policy\.json docker (buildx )?build (-t|--tag)[ =]app:1 \.$'
```

```mistakes
- **Testing reproducibility with the cache on.** The second build reuses the first build's layers. Build with `--no-cache`, or after `docker buildx prune -af`.
- **Setting `SOURCE_DATE_EPOCH` without `rewrite-timestamp=true`.** The config matches, but files written by `RUN` keep the time of the build.
- **An empty `SOURCE_DATE_EPOCH`.** Buildx ignores it without a warning, as happens when `git log` runs without a checkout.
- **Milliseconds.** The value is in seconds; `1788264000000` fails with `year outside of range`.
- **`SOURCE_DATE_EPOCH=context` on a local folder.** It is ignored; pass the commit time.
- **`rewrite-timestamp=true` with `-t` or `--load` on the `docker` driver.** It conflicts with `unpack`; add `unpack=false`, export `type=oci` or use a `docker-container` builder.
- **Trusting a tag after a failed export.** The conflict leaves the rewritten image tagged. Check the exit code.
- **Comparing index digests when provenance is attached.** The attestation holds an ID and real times. Compare the platform's image manifest digest.
- **Relying on the default media types.** They changed between BuildKit releases. Set `oci-mediatypes` yourself.
- **A source policy selector that doesn't match.** It does nothing and says nothing. Check the `FROM` line in `--progress=plain` output.
```

## Practice

```task
id: pin-base
title: Pin a base image without editing the Dockerfile
goal: |
  `~/lab/m05/pin/Dockerfile` starts `FROM alpine:3.22`. The team has to ship on Alpine 3.21 today, pinned by digest, and must not change the Dockerfile.

  Write `~/lab/m05/pin/policy.json` with one `CONVERT` rule that turns `alpine:3.22` into `alpine:3.21` at the digest the `alpine:3.21` tag points to now. Then build the folder as `pinned:1` with that policy, given through the environment.
hints:
  - "`crane digest alpine:3.21` prints the digest. `docker buildx imagetools inspect alpine:3.21` shows it too, on the `Digest:` line."
  - "The identifiers are `docker-image://docker.io/library/alpine:3.22` and `docker-image://docker.io/library/alpine:3.21@sha256:…`."
  - "`EXPERIMENTAL_BUILDKIT_SOURCE_POLICY=./policy.json docker buildx build -t pinned:1 .`"
setup: |
  rm -rf /home/learner/lab/m05/pin && mkdir -p /home/learner/lab/m05/pin && cd /home/learner/lab/m05/pin
  printf 'FROM alpine:3.22\nRUN cat /etc/alpine-release > /release\nCMD ["cat", "/release"]\n' > Dockerfile
  docker image rm -f pinned:1 >/dev/null 2>&1 || true
checks:
  - name: The image runs Alpine 3.21
    run: docker run --rm pinned:1
    match: '3\.21\.[0-9]+'
  - name: The rule converts alpine:3.22 to a pinned alpine:3.21
    run: jq -r '.rules[0].action + " " + .rules[0].selector.identifier + " " + .rules[0].updates.identifier' /home/learner/lab/m05/pin/policy.json
    match: 'CONVERT docker-image://docker\.io/library/alpine:3\.22 docker-image://docker\.io/library/alpine:3\.21@sha256:[0-9a-f]{64}'
  - name: The digest is the one alpine:3.21 points to
    run: '[ "$(jq -r .rules[0].updates.identifier /home/learner/lab/m05/pin/policy.json | cut -d @ -f 2)" = "$(crane digest alpine:3.21)" ] && echo match || echo "no match"'
    expect: match
  - name: The Dockerfile is unchanged
    run: head -1 /home/learner/lab/m05/pin/Dockerfile
    expect: FROM alpine:3.22
solution: |
  cd /home/learner/lab/m05/pin
  d=$(crane digest alpine:3.21)
  printf '{"rules":[{"action":"CONVERT","selector":{"identifier":"docker-image://docker.io/library/alpine:3.22"},"updates":{"identifier":"docker-image://docker.io/library/alpine:3.21@%s"}}]}\n' "$d" > policy.json
  EXPERIMENTAL_BUILDKIT_SOURCE_POLICY=./policy.json docker buildx build -t pinned:1 .
  cd ~
```

```exercise
id: repro-archive
title: The same archive twice
prompt: |
  `sh ~/lab/m05/repro.sh <file>` builds the Git repository `~/lab/m05/repro` into an OCI archive. Two runs give two different image digests.

  Make every run of the same commit give the same image, dated with the time of the last commit, including the files inside the layers. Change only the script, keep the `oci` output and keep `--no-cache`.
file: /home/learner/lab/m05/repro.sh
lang: shell
before: |
  rm -rf /home/learner/lab/m05/repro /home/learner/lab/m05/one.tar /home/learner/lab/m05/two.tar && mkdir -p /home/learner/lab/m05/repro && cd /home/learner/lab/m05/repro
  git init -q -b main && git config user.email lab@example.com && git config user.name lab
  printf 'FROM alpine:3.22\nRUN echo built > /built.txt\nCOPY app.txt /app.txt\n' > Dockerfile
  echo hello > app.txt
  git add Dockerfile app.txt && GIT_COMMITTER_DATE='2026-09-01T12:00:00Z' GIT_AUTHOR_DATE='2026-09-01T12:00:00Z' git commit -qm first
starter: |
  #!/bin/sh
  # Builds /home/learner/lab/m05/repro into the OCI archive named by $1.
  set -e
  cd /home/learner/lab/m05/repro
  docker buildx build --no-cache -o type=oci,dest="$1" .
lint:
  - name: Sets SOURCE_DATE_EPOCH from the last commit
    match: 'SOURCE_DATE_EPOCH=.*git log -1 --pretty=%ct'
  - name: Rewrites the file times
    match: 'rewrite-timestamp=true'
  - name: Keeps the OCI output
    match: 'type=oci'
checks:
  - name: Two runs give the same image
    run: sh /home/learner/lab/m05/repro.sh /home/learner/lab/m05/one.tar >/dev/null 2>&1; sleep 1; sh /home/learner/lab/m05/repro.sh /home/learner/lab/m05/two.tar >/dev/null 2>&1; a=$(tar -xOf /home/learner/lab/m05/one.tar index.json | jq -r '.manifests[0].digest'); b=$(tar -xOf /home/learner/lab/m05/two.tar index.json | jq -r '.manifests[0].digest'); [ -n "$a" ] && [ "$a" = "$b" ] && echo same || echo different
    expect: same
  - name: The image is dated with the commit
    run: m=$(tar -xOf /home/learner/lab/m05/one.tar index.json | jq -r '.manifests[0].digest[7:]'); c=$(tar -xOf /home/learner/lab/m05/one.tar blobs/sha256/$m | jq -r '.config.digest[7:]'); tar -xOf /home/learner/lab/m05/one.tar blobs/sha256/$c | jq -r .created
    expect: "2026-09-01T12:00:00Z"
  - name: The file the RUN step wrote has the commit time
    run: m=$(tar -xOf /home/learner/lab/m05/one.tar index.json | jq -r '.manifests[0].digest[7:]'); l=$(tar -xOf /home/learner/lab/m05/one.tar blobs/sha256/$m | jq -r '.layers[1].digest[7:]'); tar -xOf /home/learner/lab/m05/one.tar blobs/sha256/$l | tar -tvzf - | awk '{print $4, $5, $6}'
    expect: "2026-09-01 12:00:00 built.txt"
solution: |
  #!/bin/sh
  # Builds /home/learner/lab/m05/repro into the OCI archive named by $1.
  set -e
  cd /home/learner/lab/m05/repro
  export SOURCE_DATE_EPOCH=$(git log -1 --pretty=%ct)
  docker buildx build --no-cache -o type=oci,dest="$1",rewrite-timestamp=true .
```
