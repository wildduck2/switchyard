---
id: provenance-and-scanning
title: Image provenance and scanning basics
summary: "Every image you run is someone else's code. Know where it comes from (Docker Hub's trusted content), pin exactly what you use (tags move, digests don't, and the digest wins when they disagree), read the SBOM and SLSA provenance that BuildKit attaches to a build, locally and in a registry, and write a vulnerability scan by hand from Alpine's security database, to see what every scanner does and what none of them can see."
minutes: 40
objectives:
  - Tell Docker Official Images, Docker Hardened Images, Verified Publisher and Sponsored Open Source images from the rest
  - Pin base images by digest, predict what a reference with a tag and a digest uses, and explain what a pin costs
  - Generate SBOM and provenance attestations, read their packages, purls, dependencies and parameters, and compare `mode=min` with `mode=max`
  - Find attestations in a registry's image index, and know when Docker adds provenance by default
  - Explain how a scanner matches SBOM packages to advisories, and list what a clean scan doesn't prove
sources:
  - title: Trusted content
    url: https://docs.docker.com/docker-hub/image-library/trusted-content/
  - title: Build attestations
    url: https://docs.docker.com/build/metadata/attestations/
  - title: SBOM attestations
    url: https://docs.docker.com/build/metadata/attestations/sbom/
  - title: Provenance attestations
    url: https://docs.docker.com/build/metadata/attestations/slsa-provenance/
resources:
  - title: "Alpine secdb"
    url: https://secdb.alpinelinux.org/
    kind: reference
    note: "Alpine's security fixes per release and repository, as JSON: the data the hand-made scanner reads."
  - title: "SLSA provenance v1"
    url: https://slsa.dev/spec/v1.0/provenance
    kind: spec
    note: "buildDefinition, resolvedDependencies and runDetails, field by field."
  - title: "Package URL (purl) specification"
    url: https://github.com/package-url/purl-spec
    kind: spec
    note: "The pkg:type/namespace/name@version?qualifiers format scanners match on."
  - title: "in-toto attestation framework"
    url: https://github.com/in-toto/attestation
    kind: spec
    note: "The statement format (_type, subject, predicateType, predicate) that wraps both attestations."
  - title: "Syft"
    url: https://github.com/anchore/syft
    kind: tool
    note: "The SBOM generator in BuildKit's default scanner image. Also works on images directly."
  - title: "Trivy"
    url: https://github.com/aquasecurity/trivy
    kind: tool
    note: "Vulnerability, misconfiguration and secret scanning for images and Dockerfiles."
---

Every image you run is someone else's code: a distribution's packages, a language runtime, libraries pulled in by a build. Before any of the walls in this module matter, three questions do: **where does this image come from**, **what exactly is in it**, and **is any of it known to be vulnerable**? This lesson answers each with real data: Docker Hub's trusted content, tags and digests, the SBOM and provenance that BuildKit attaches to a build, and a vulnerability scan written by hand from Alpine's own security database, so that what a scanner does is no longer a mystery. [[supply-chain-security]] then goes further with each piece.

## Where an image comes from

"Docker Hub's trusted content provides a curated selection of high-quality, secure images designed to give developers confidence in the reliability and security of the resources they use... Docker Hub's trusted content includes Docker Official Images, Docker Hardened Images and charts, Verified Publisher images, and Docker-Sponsored Open Source Software images" (from the docs):

- **Docker Official Images**: "a curated set of Docker repositories hosted on Docker Hub", such as `alpine`, `python` and `nginx`. "Typically, Docker Official images have few or no packages containing CVEs" (from the docs).
- **Docker Hardened Images**: "minimal, secure, and production-ready container base and application images maintained by Docker... Docker maintains near-zero CVEs in DHI images, and DHI images and charts include signed security metadata such as SBOMs and provenance attestations" (from the docs). *Docker Hardened Images* in [[supply-chain-security]].
- **Verified Publisher** images: "high-quality images from commercial publishers verified by Docker" (from the docs).
- **Docker-Sponsored Open Source** images: "published and maintained by open-source projects sponsored by Docker" (from the docs).

Everything else is someone's own account: read its Dockerfile, or build from an official base yourself. *Docker Hub in depth* in [[registries-and-distribution]] shows how to search for each kind.

```console runnable
$ docker pull alpine:3.22
3.22: Pulling from library/alpine
Digest: sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
Status: Image is up to date for alpine:3.22
docker.io/library/alpine:3.22
```

A name with no registry and no namespace is a Docker Official Image: `alpine:3.22` is `docker.io/library/alpine:3.22`, and `library` is the Official Images' namespace. `Digest:` is what the tag points to right now.

## What's in an image

```console runnable
$ docker run --rm alpine:3.22 apk list --installed 2>/dev/null
alpine-baselayout-3.7.0-r0 aarch64 {alpine-baselayout} (GPL-2.0-only) [installed]
alpine-baselayout-data-3.7.0-r0 aarch64 {alpine-baselayout} (GPL-2.0-only) [installed]
alpine-keys-2.5-r0 aarch64 {alpine-keys} (MIT) [installed]
alpine-release-3.22.6-r0 aarch64 {alpine-base} (MIT) [installed]
apk-tools-2.14.12-r0 aarch64 {apk-tools} (GPL-2.0-only) [installed]
busybox-1.37.0-r20 aarch64 {busybox} (GPL-2.0-only) [installed]
busybox-binsh-1.37.0-r20 aarch64 {busybox} (GPL-2.0-only) [installed]
ca-certificates-bundle-20260909-r0 aarch64 {ca-certificates} (MPL-2.0 AND MIT) [installed]
libapk2-2.14.12-r0 aarch64 {apk-tools} (GPL-2.0-only) [installed]
libcrypto3-3.5.8-r0 aarch64 {openssl} (Apache-2.0) [installed]
libssl3-3.5.8-r0 aarch64 {openssl} (Apache-2.0) [installed]
musl-1.2.5-r12 aarch64 {musl} (MIT) [installed]
musl-utils-1.2.5-r12 aarch64 {musl} (MIT AND BSD-2-Clause AND GPL-2.0-or-later) [installed]
scanelf-1.3.8-r1 aarch64 {pax-utils} (GPL-2.0-only) [installed]
ssl_client-1.37.0-r20 aarch64 {busybox} (GPL-2.0-only) [installed]
zlib-1.3.2-r0 aarch64 {zlib} (Zlib) [installed]
```

`apk list --installed` reads Alpine's package database, `/lib/apk/db/installed`: sixteen packages, each with its version and release (`-r0`), architecture, origin in braces (the source package it was built from: `libcrypto3` and `libssl3` both come from `{openssl}`), and license. This list is what everything below is about: an SBOM is this list in a standard format, and a scanner looks each line up.

## Tags move, digests don't

```console runnable
$ docker images --digests --format '{{.Repository}}:{{.Tag}} {{.Digest}}' alpine:3.22; docker image inspect -f '{{json .RepoDigests}} {{.Id}}' alpine:3.22
alpine:3.22 sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
["alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8"] sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
```

A **tag** is a name that a publisher can point at different content at any time. A **digest** names content: the SHA-256 of the image index, so it can't change. `docker images --digests` shows the digest the tag pointed to when it was pulled; with the containerd image store, the image's ID is that same digest, and `RepoDigests` records it as `alpine@sha256:...`.

```console runnable
$ docker pull -q alpine:3.22.0; docker images --digests --format '{{.Repository}}:{{.Tag}} {{.Digest}}' alpine | sort; for t in 3.22 3.22.0; do docker run --rm alpine:$t cat /etc/alpine-release; done
docker.io/library/alpine:3.22.0
alpine:3.22 sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
alpine:3.22.0 sha256:8a1f59ffb675680d47db6337b49d22281a139e9d709335b492be023728e11715
3.22.6
3.22.0
```

`alpine:3.22` and `alpine:3.22.0` were once the same image. Since then `3.22` has moved through every patch release: today it's `3.22.6`, a different digest. `3.22.0` stays where it was.

```console runnable
$ docker run --rm alpine:3.22.0 apk list --installed 2>/dev/null | grep -E '^(libcrypto3|libssl3|musl|busybox)-[0-9]'
busybox-1.37.0-r18 aarch64 {busybox} (GPL-2.0-only) [installed]
libcrypto3-3.5.0-r0 aarch64 {openssl} (Apache-2.0) [installed]
libssl3-3.5.0-r0 aarch64 {openssl} (Apache-2.0) [installed]
musl-1.2.5-r10 aarch64 {musl} (MIT) [installed]
```

And so do its packages: `busybox` `-r18` instead of `-r20`, `libcrypto3` and `libssl3` `3.5.0` instead of `3.5.8`, `musl` `-r10` instead of `-r12`. Whether those differences matter is what *Scanning by hand*, below, finds out.

### Pinning a digest

```console runnable
$ cd /home/learner/lab/pv/pin && cat Dockerfile && docker build -q -t pinned . >/dev/null && docker run --rm pinned
FROM alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
CMD ["cat", "/etc/alpine-release"]
3.22.6
```

`FROM alpine:3.22@sha256:...` uses exactly that content, on every build and every machine, until someone edits the line.

```console runnable
$ cd /home/learner/lab/pv/pin && cat Dockerfile.wrongtag && docker build -q -f Dockerfile.wrongtag -t wrongtag . >/dev/null && docker run --rm wrongtag
FROM alpine:3.21@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
CMD ["cat", "/etc/alpine-release"]
3.22.6
```

When the reference has both, **the digest wins**: the tag says `3.21`, the digest is `3.22.6`'s, and the build used `3.22.6` without a warning. Keep the tag only as a note for humans, and keep it honest.

```console runnable
$ cd /home/learner/lab/pv/pin && docker build --progress plain --no-cache . 2>&1 | grep -E 'load metadata|FROM docker'
#2 [internal] load metadata for docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#4 [1/1] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
```

The build log shows the pinned reference used as it is.

```console runnable
$ cd /home/learner/lab/pv/pin && printf 'FROM alpine:3.22\n' > Dockerfile.tag && docker build --progress plain --no-cache -f Dockerfile.tag . 2>&1 | grep -E 'load metadata|FROM docker'
#2 [internal] load metadata for docker.io/library/alpine:3.22
#4 [1/1] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
```

With a tag only, BuildKit resolves it first (`load metadata for docker.io/library/alpine:3.22`), then the `FROM` step records the digest it got. Without a pin, that digest is whatever the tag points to at build time. `docker build --pull` makes the build "always attempt to pull all referenced images" (from `docker build --help`) instead of using a copy already on the machine.

The price of a pin: **a pinned image gets no fixes.** The `3.22.0` above is exactly what a Dockerfile pinned to it on its release day still builds today. Pin, and let a bot propose new digests (*Keeping base images current* in [[supply-chain-security]]).

## SBOM and provenance attestations

"Build attestations describe how an image was built, and what it contains. The attestations are created at build-time by BuildKit, and become attached to the final image as metadata" (from the docs). There are two kinds:

- "Software Bill of Material (SBOM): list of software artifacts that an image contains, or that were used to build the image."
- "Provenance: how an image was built." (from the docs)

"Provenance attestations with the `mode=min` level are added to images by default... You can customize attestation behavior using the `--provenance` and `--sbom` flags" (from the docs).

### Written next to a local export

```console runnable
$ cd /home/learner/lab/pv/inv && cat Dockerfile && docker build -q --sbom=true --provenance=mode=max --build-arg GREETING=hi --output type=local,dest=out . && ls out | grep -v -x -E 'bin|dev|etc|home|lib|media|mnt|opt|proc|root|run|sbin|srv|sys|tmp|usr|var'
FROM alpine:3.22.0
ARG GREETING=hello
RUN apk add --no-cache jq
COPY --from=busybox:latest /bin/busybox /usr/local/bin/tool
COPY --from=registry:3 /bin/registry /usr/local/bin/registry

provenance.json
sbom.spdx.json
```

A Dockerfile with three kinds of content: Alpine packages (the base and `jq`), a Go program copied from `registry:3`, and BusyBox copied from the `busybox` image under another name, `tool`. `--sbom=true` asks for an SBOM, `--provenance=mode=max` for full provenance, and `--output type=local,dest=out` writes the result as files. "The `local` and `tar` can't save the attestations to an image manifest... Instead, these exporters write the attestations to one or more JSON files in the root directory of the export" (from the docs): `provenance.json` and `sbom.spdx.json`, next to the image's own folders.

### The SBOM

```console runnable
$ cd /home/learner/lab/pv/inv && jq -r '._type, .predicateType, .subject[0].name, .predicate.creationInfo.creators[]' out/sbom.spdx.json
https://in-toto.io/Statement/v1
https://spdx.dev/Document
bin/busybox
Organization: Anchore, Inc
Tool: syft-v1.51.0
```

The file is an **in-toto statement**: `_type` names the format, `predicateType` what kind of claim it holds (an SPDX document, the SBOM standard), `subject` what the claim is about. A local export has no image to name, so the subject is a file of the result. `creators` says who made the SBOM: Syft v1.51.0, by Anchore. BuildKit runs it from the scanner image `docker/buildkit-syft-scanner` over the finished file system.

```console runnable
$ cd /home/learner/lab/pv/inv && jq -r '.predicate.packages[] | .sourceInfo // "(none)"' out/sbom.spdx.json | sed 's/: .*//' | sort | uniq -c
      1 (none)
     18 acquired package info from APK DB
    104 acquired package info from go module information
```

123 packages, from two sources: 18 from the APK database, and 104 from "go module information": Syft reads the module list that the Go compiler embeds in every binary, here `/usr/local/bin/registry`. One entry has no source: a package named `sbom`, with the ID `SPDXRef-DocumentRoot-Directory-sbom`, which the document says it `DESCRIBES`: the scanned folder itself.

```console runnable
$ cd /home/learner/lab/pv/inv && jq -r '.predicate.packages[] | select(.sourceInfo // "" | test("APK")) | "\(.name) \(.versionInfo) \(.licenseDeclared)"' out/sbom.spdx.json
alpine-baselayout 3.7.0-r0 GPL-2.0-only
alpine-baselayout-data 3.7.0-r0 GPL-2.0-only
alpine-keys 2.5-r0 MIT
alpine-release 3.22.0-r0 MIT
apk-tools 2.14.9-r2 GPL-2.0-only
busybox 1.37.0-r18 GPL-2.0-only
busybox-binsh 1.37.0-r18 GPL-2.0-only
ca-certificates-bundle 20241121-r2 (MPL-2.0 AND MIT)
jq 1.8.2-r0 MIT
libapk2 2.14.9-r2 GPL-2.0-only
libcrypto3 3.5.0-r0 Apache-2.0
libssl3 3.5.0-r0 Apache-2.0
musl 1.2.5-r10 MIT
musl-utils 1.2.5-r10 (MIT AND BSD-2-Clause AND GPL-2.0-or-later)
oniguruma 6.9.10-r0 BSD-2-Clause
scanelf 1.3.8-r1 GPL-2.0-only
ssl_client 1.37.0-r18 GPL-2.0-only
zlib 1.3.1-r2 Zlib
```

The 18 Alpine packages with their versions and licenses: the base's sixteen, plus `jq` and its library `oniguruma`.

```console runnable
$ cd /home/learner/lab/pv/inv && jq '.predicate.packages[] | select(.name == "libcrypto3") | {name, versionInfo, sourceInfo, purl: (.externalRefs[] | select(.referenceType == "purl") | .referenceLocator)}' out/sbom.spdx.json
{
  "name": "libcrypto3",
  "versionInfo": "3.5.0-r0",
  "sourceInfo": "acquired package info from APK DB: /lib/apk/db/installed",
  "purl": "pkg:apk/alpine/libcrypto3@3.5.0-r0?arch=aarch64&distro=alpine-3.22.0&upstream=openssl"
}
```

One package in full. The **purl** (package URL) is what scanners match on: type `apk`, namespace `alpine`, name, version, and qualifiers: architecture, distribution `alpine-3.22.0`, and `upstream=openssl`, the source package. Alpine publishes its security fixes per source package, so `upstream` is the key to them.

```console runnable
$ cd /home/learner/lab/pv/inv && jq -r '.predicate.packages[] | select(.sourceInfo // "" | test("go module")) | .name' out/sbom.spdx.json | head -3; jq -r '.predicate.files[]? | .fileName' out/sbom.spdx.json | grep -c -x -E '/usr/local/bin/(tool|registry)'; jq -r '.predicate.packages[] | .name' out/sbom.spdx.json | grep -c -i -x -E 'tool|busybox'
cel.dev/expr
cloud.google.com/go
cloud.google.com/go/auth
0
1
```

The Go modules are named by their import paths, `cel.dev/expr` and so on. The SBOM has no list of files (`files` gives 0 for both paths), and of `tool` and `busybox`, only one name appears as a package: the APK `busybox` from the base.

```console runnable
$ cd /home/learner/lab/pv/inv && docker build -q --sbom=true --output type=local,dest=out . >/dev/null 2>&1; for f in /usr/local/bin/tool /usr/local/bin/registry; do echo "$f $(grep -c $f out/sbom.spdx.json)"; done
/usr/local/bin/tool 0
/usr/local/bin/registry 104
```

And what the SBOM doesn't see: `/usr/local/bin/tool` is mentioned **0** times, `/usr/local/bin/registry` 104 times, once per module. BusyBox copied by hand carries no package database and no embedded module list, so for the SBOM, and for every scanner that reads it, it doesn't exist. Anything added with `COPY`, `ADD` or `curl` outside a package manager is invisible this way, unless the binary describes itself the way Go binaries do.

### The provenance

```console runnable
$ cd /home/learner/lab/pv/inv && jq -r '.predicateType' out/provenance.json; jq -r '.predicate.buildDefinition.resolvedDependencies[] | "\(.uri) sha256:\(.digest.sha256[0:12])"' out/provenance.json
https://slsa.dev/provenance/v1
pkg:docker/docker/buildkit-syft-scanner@stable-1?platform=linux%2Farm64 sha256:ae4f3b554449
pkg:docker/alpine@3.22.0?platform=linux%2Farm64 sha256:8a1f59ffb675
pkg:docker/busybox@latest?platform=linux%2Farm64 sha256:fd7dc98638c8
pkg:docker/registry@3?platform=linux%2Farm64 sha256:ddf754342cfc
```

`https://slsa.dev/provenance/v1`: SLSA, "Supply-chain Levels for Software Artifacts", version 1. (The docs' examples still show `v0.2`, with `materials` and `invocation`; BuildKit v0.33.0 writes v1, with `buildDefinition` and `runDetails`.) `resolvedDependencies` lists every image the build used, with the digest it resolved: the SBOM scanner, `alpine@3.22.0`, `busybox@latest`, `registry@3`. The digest of `alpine@3.22.0`, `8a1f59ffb675`, is the one `docker images --digests` showed above: provenance records exactly which base was used, even when the Dockerfile only names a tag.

```console runnable
$ cd /home/learner/lab/pv/inv && jq '.predicate.buildDefinition.externalParameters' out/provenance.json
{
  "configSource": {
    "path": "Dockerfile"
  },
  "request": {
    "frontend": "dockerfile.v0",
    "args": {
      "build-arg:GREETING": "hi"
    },
    "locals": [
      {
        "name": "context"
      },
      {
        "name": "dockerfile"
      }
    ],
    "root": {
      "configSource": {
        "path": "Dockerfile"
      },
      "request": {
        "args": {
          "build-arg:GREETING": "hi"
        }
      }
    },
    "compatibilityVersion": 30
  }
}
```

`externalParameters` is what the build was asked to do: the Dockerfile's path, the frontend (`dockerfile.v0`, the Dockerfile frontend built into BuildKit), the build argument `GREETING=hi`, and the two local inputs, `context` and `dockerfile`.

```console runnable
$ cd /home/learner/lab/pv/inv && jq -r '.predicate.runDetails.metadata | .invocationId, .startedOn, .finishedOn, (.buildkit_completeness | tostring)' out/provenance.json; jq -r '.predicate.runDetails.builder.id // "(no builder id)"' out/provenance.json
qa4w0qr650qciv1wuoq315nwp
2026-10-05T01:51:12.640816843Z
2026-10-05T01:51:14.630447469Z
{"request":true,"resolvedDependencies":false}
```

`runDetails.metadata`: an ID for this build, when it started and finished, and `buildkit_completeness`, BuildKit's own claim about whether the lists are complete. `request: true`, all parameters are recorded; `resolvedDependencies: false`, the dependency list may miss something (anything downloaded during a `RUN`, such as the `apk add`, isn't in it). `builder.id` is empty: nothing identifies the machine that built it.

```console runnable
$ cd /home/learner/lab/pv/inv && jq -r '.predicate.buildDefinition.internalParameters.buildConfig.llbDefinition | length' out/provenance.json; jq -r '.predicate.runDetails.metadata.buildkit_metadata.source.infos[0] | .filename, .language, (.data | @base64d | split("\n")[0])' out/provenance.json
7
Dockerfile
Dockerfile
FROM alpine:3.22.0
```

`mode=max` adds more: the build's whole LLB definition (7 steps here) and the Dockerfile itself, embedded in the metadata, its first line `FROM alpine:3.22.0`.

```console runnable
$ cd /home/learner/lab/pv/inv && rm -rf min && docker build -q --provenance=mode=min --build-arg GREETING=hi --output type=local,dest=min . >/dev/null 2>&1; ls min | grep json; jq -c '.predicate.buildDefinition.externalParameters.request.args, (.predicate.buildDefinition.internalParameters // {} | keys), (.predicate.runDetails.metadata | keys)' min/provenance.json; wc -c < out/provenance.json; wc -c < min/provenance.json
provenance.json
null
["builderPlatform","dockerfileVersion"]
["buildkit_completeness","buildkit_metadata","finishedOn","invocationId","startedOn"]
30694
17931
```

`mode=min`: no build argument values (`args` is `null`), only the builder's platform and the Dockerfile version in `internalParameters`, and about 18 KB instead of 31 KB. "Values of build arguments, the identities of secrets, and rich layer metadata are not included in `mode=min`. The `min`-level provenance is safe to use for all builds, as it doesn't leak information from any part of the build environment" (from the docs). `mode=max` is for builds whose arguments and Dockerfile you're happy to publish with the image.

### Attached to an image in a registry

"Attestations attach to images as a manifest in the image index. The data records of the attestations are stored as JSON blobs. Because attestations attach to images as a manifest, it means that you can inspect the attestations for any image in a registry without having to pull the whole image" (from the docs).

```console runnable
$ cd /home/learner/lab/pv/inv && docker build -q --sbom=true --provenance=mode=max -t localhost:5000/learn/inv:1 --push . 2>&1 | tail -1
sha256:0a8128fbe56f984002d8fe1338e1a8d2406d582465f4e1400f3f8e639dfa341b
```

The same build pushed to a `registry:3` on the node. The digest printed is the index's.

```console runnable
$ curl -s -H 'Accept: application/vnd.oci.image.index.v1+json' localhost:5000/v2/learn/inv/manifests/1 | jq '.manifests[] | {digest: .digest[0:19], platform: "\(.platform.os)/\(.platform.architecture)", annotations}'
{
  "digest": "sha256:203b7d7ad8f7",
  "platform": "linux/arm64",
  "annotations": null
}
{
  "digest": "sha256:64b9a72b2ad8",
  "platform": "unknown/unknown",
  "annotations": {
    "vnd.docker.reference.digest": "sha256:203b7d7ad8f7118f7aef99ed3cac91ecdd8abd49d57675cdfec905eb17dd9812",
    "vnd.docker.reference.type": "attestation-manifest"
  }
}
```

The index holds two manifests: the image for `linux/arm64`, and one with the platform `unknown/unknown` and two annotations: `vnd.docker.reference.type: attestation-manifest`, and `vnd.docker.reference.digest`, the digest of the image it describes. `unknown/unknown` is a platform no machine has, so it isn't an image anyone would run.

```console runnable
$ docker buildx imagetools inspect localhost:5000/learn/inv:1
Name:      localhost:5000/learn/inv:1
MediaType: application/vnd.oci.image.index.v1+json
Digest:    sha256:0a8128fbe56f984002d8fe1338e1a8d2406d582465f4e1400f3f8e639dfa341b

Manifests:
  Name:        localhost:5000/learn/inv:1@sha256:203b7d7ad8f7118f7aef99ed3cac91ecdd8abd49d57675cdfec905eb17dd9812
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    linux/arm64

  Name:        localhost:5000/learn/inv:1@sha256:64b9a72b2ad889e82e13be925e05ac07fd1f3729cbad68bedeb19629576de954
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    unknown/unknown
  Annotations:
    vnd.docker.reference.digest: sha256:203b7d7ad8f7118f7aef99ed3cac91ecdd8abd49d57675cdfec905eb17dd9812
    vnd.docker.reference.type:   attestation-manifest
```

`docker buildx imagetools inspect` shows the same index, without pulling anything.

```console runnable
$ docker buildx imagetools inspect localhost:5000/learn/inv:1 --format '{{json .SBOM.SPDX.packages}}' | jq length; docker buildx imagetools inspect localhost:5000/learn/inv:1 --format '{{json .Provenance.SLSA.buildDefinition.resolvedDependencies}}' | jq -r '.[].uri'
123
pkg:docker/docker/buildkit-syft-scanner@stable-1?platform=linux%2Farm64
pkg:docker/alpine@3.22.0?platform=linux%2Farm64
pkg:docker/busybox@latest?platform=linux%2Farm64
pkg:docker/registry@3?platform=linux%2Farm64
```

With `--format`, it decodes the attestations: `.SBOM.SPDX` is the SPDX document (123 packages, as in the local file), `.Provenance.SLSA` the provenance.

```console runnable
$ A=$(curl -s -H 'Accept: application/vnd.oci.image.index.v1+json' localhost:5000/v2/learn/inv/manifests/1 | jq -r '.manifests[1].digest'); curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/learn/inv/manifests/$A | jq '{config: .config.mediaType, layers: [.layers[] | {mediaType, size, predicate: .annotations["in-toto.io/predicate-type"]}]}'
{
  "config": "application/vnd.oci.empty.v1+json",
  "layers": [
    {
      "mediaType": "application/vnd.in-toto+json",
      "size": 250555,
      "predicate": "https://spdx.dev/Document"
    },
    {
      "mediaType": "application/vnd.in-toto+json",
      "size": 8005,
      "predicate": "https://slsa.dev/provenance/v1"
    }
  ]
}
```

Inside the attestation manifest: an empty config, and one layer per attestation, each `application/vnd.in-toto+json` with the annotation `in-toto.io/predicate-type`: the SBOM, 250,555 bytes, and the provenance, 8,005.

### Default provenance

```console runnable
$ cd /home/learner/lab/pv/inv && printf 'FROM alpine:3.22\n' > Dockerfile.plain && docker build -q -f Dockerfile.plain -t localhost:5000/learn/plain:1 --push . >/dev/null 2>&1; docker build -q -f Dockerfile.plain --provenance=false -t localhost:5000/learn/plain:2 --push . >/dev/null 2>&1; for t in 1 2; do echo "plain:$t $(curl -s -H 'Accept: application/vnd.oci.image.index.v1+json,application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/learn/plain/manifests/$t | jq -r '.mediaType, ([.manifests[]?.annotations["vnd.docker.reference.type"] // empty] | join(","))' | paste -sd ' ')"; done
plain:1 application/vnd.oci.image.index.v1+json attestation-manifest
plain:2 application/vnd.oci.image.manifest.v1+json
```

A plain `docker build --push` with no flags pushed an **index with an attestation manifest**: the default `mode=min` provenance. With `--provenance=false`, the registry got a single image manifest, no index. The attestations need an index: "The classic image store doesn't support image indices, so it can't hold an image with attestations" (from the docs); the containerd image store that Docker Engine 29 uses can.

```console runnable
$ docker buildx imagetools inspect localhost:5000/learn/plain:1 --format '{{json .Provenance.SLSA.buildDefinition.externalParameters.request}}' | jq -c '{frontend, args}'
{"frontend":"dockerfile.v0","args":null}
```

The default provenance records the frontend, but no arguments.

## Scanning by hand

A vulnerability scanner does one thing: for each package in an image, look up the known vulnerabilities and report those that apply to the installed version. Doing it by hand, with Alpine's own data, shows every step and every limit.

### The advisory data

Alpine publishes, for each release and repository, which package versions fixed which vulnerabilities: the security database, `secdb`.

```console runnable
$ cd /home/learner/lab/pv/scan && curl -s -o main.json https://secdb.alpinelinux.org/v3.22/main.json && ls -l main.json | awk '{print $5, $9}' && jq -c 'del(.packages), (.packages | length)' main.json
90032 main.json
{"apkurl":"{{urlprefix}}/{{distroversion}}/{{reponame}}/{{arch}}/{{pkg.name}}-{{pkg.ver}}.apk","archs":["aarch64","armhf","armv7","loongarch64","ppc64le","riscv64","s390x","x86","x86_64"],"reponame":"main","urlprefix":"https://dl-cdn.alpinelinux.org/alpine","distroversion":"v3.22"}
275
```

`v3.22/main.json`: 90 KB for the `main` repository of Alpine 3.22, covering 275 source packages. The header fields describe where packages are downloaded (`apkurl`, `urlprefix`); `packages` holds the data.

```console runnable
$ cd /home/learner/lab/pv/scan && jq '.packages[] | select(.pkg.name == "musl")' main.json
{
  "pkg": {
    "name": "musl",
    "secfixes": {
      "1.1.15-r4": [
        "CVE-2016-8859"
      ],
      "1.1.23-r2": [
        "CVE-2019-14697"
      ],
      "1.2.2_pre2-r0": [
        "CVE-2020-28928"
      ],
      "1.2.5-r10": [
        "CVE-2025-26519"
      ],
      "1.2.5-r11": [
        "CVE-2026-6042"
      ],
      "1.2.5-r12": [
        "CVE-2026-40200"
      ]
    }
  }
}
```

One entry: `musl`, and under `secfixes`, the version that fixed each vulnerability. `1.2.5-r10` fixed CVE-2025-26519, `-r11` fixed CVE-2026-6042, `-r12` fixed CVE-2026-40200. So `musl` `1.2.5-r10`, the version in `alpine:3.22.0`, has the first fix but not the other two.

```console runnable
$ cd /home/learner/lab/pv/scan && jq -c '.packages[] | select(.pkg.name == "openssl") | .pkg.secfixes | to_entries[-3:][] | {(.key): .value}' main.json
{"3.5.6-r0":["CVE-2026-2673","CVE-2026-28387","CVE-2026-28388","CVE-2026-28389","CVE-2026-28390","CVE-2026-31789","CVE-2026-31790"]}
{"3.5.7-r0":["CVE-2026-34180","CVE-2026-34181","CVE-2026-34182","CVE-2026-34183","CVE-2026-42764","CVE-2026-42766","CVE-2026-42767","CVE-2026-42768","CVE-2026-42769","CVE-2026-42770","CVE-2026-45445","CVE-2026-45446","CVE-2026-45447","CVE-2026-7383","CVE-2026-9076"]}
{"3.5.8-r0":["CVE-2026-14456","CVE-2026-14457","CVE-2026-18798","CVE-2026-54874","CVE-2026-63072","CVE-2026-63073","CVE-2026-63074","CVE-2026-63075","CVE-2026-63076","CVE-2026-75803"]}
```

`openssl` has a long list; the last three fix versions alone fix 32 CVEs. The entries are per **source** package: `openssl` covers `libcrypto3` and `libssl3`, which is why the SBOM's `upstream=openssl` matters.

### Comparing versions

```console runnable
$ docker run --rm alpine:3.22 sh -c 'apk version -t 1.2.5-r10 1.2.5-r11; apk version -t 3.5.8-r0 3.5.8-r0; apk version -t 1.37.0-r18 0; apk version -t 1.2.2_pre2-r0 1.2.2-r0'
<
=
>
<
```

Versions can't be compared as text: `1.2.2_pre2-r0` is older than `1.2.2-r0`, because `_pre` marks a pre-release. `apk version -t A B` compares two versions with Alpine's rules and prints `<`, `=` or `>`. A fix version of `0` is older than every real version, so entries under `0` (BusyBox has some) never match an installed package.

### The scanner

```console runnable
$ cd /home/learner/lab/pv/scan && for v in 3.22.0 3.22; do docker build -q --sbom=true --provenance=false --output type=local,dest=sbom-$v img-$v >/dev/null 2>&1; done; ls sbom-3.22.0/*.json sbom-3.22/*.json
sbom-3.22.0/sbom.spdx.json
sbom-3.22/sbom.spdx.json
```

Two SBOMs, one for `alpine:3.22.0` and one for the current `alpine:3.22`, each from a one-line Dockerfile, `--provenance=false` because only the SBOM is wanted.

```console runnable
$ cd /home/learner/lab/pv/scan && cat scan.sh
#!/bin/sh
# usage: scan.sh SBOM SECDB
jq -r '.predicate.packages[] | .externalRefs[]? | select(.referenceType == "purl")
  | .referenceLocator | select(startswith("pkg:apk/"))' "$1" |
while read -r purl; do
  name=${purl#pkg:apk/alpine/}; name=${name%%@*}
  ver=${purl#*@}; ver=${ver%%\?*}
  origin=$(echo "$purl" | sed -n 's/.*upstream=\([^&]*\).*/\1/p')
  jq -r --arg o "${origin:-$name}" '.packages[] | select(.pkg.name == $o)
    | .pkg.secfixes | to_entries[] | "\(.key) \(.value | join(" "))"' "$2" |
  while read -r fixed ids; do
    [ "$(apk version -t "$ver" "$fixed")" = "<" ] && echo "$name $ver < $fixed: $ids"
  done
```

`scan.sh SBOM SECDB`:

1. The first `jq` prints the purl of every package, keeping only `pkg:apk/` ones: the scanner knows Alpine's data, nothing else.
2. For each purl, shell parameter expansion cuts out the name (between `pkg:apk/alpine/` and `@`) and the version (between `@` and `?`), and `sed` the `upstream` qualifier; without one, the package is its own source.
3. The second `jq` prints each fix version of that source package, with its vulnerability IDs.
4. `apk version -t` compares the installed version with each fix version. Installed **older** than the fix (`<`) means the vulnerability is there.

```console runnable
$ cd /home/learner/lab/pv/scan && docker run --rm -v /home/learner/lab/pv/scan:/s -w /s alpine:3.22 sh -c 'apk add -q --no-cache jq && sh scan.sh sbom-3.22.0/sbom.spdx.json main.json' > report-3.22.0.txt; wc -l < report-3.22.0.txt; cut -d' ' -f1-4 report-3.22.0.txt | sort -u
20
busybox 1.37.0-r18 < 1.37.0-r20:
busybox-binsh 1.37.0-r18 < 1.37.0-r20:
libcrypto3 3.5.0-r0 < 3.5.1-r0:
libcrypto3 3.5.0-r0 < 3.5.4-r0:
libcrypto3 3.5.0-r0 < 3.5.5-r0:
libcrypto3 3.5.0-r0 < 3.5.6-r0:
libcrypto3 3.5.0-r0 < 3.5.7-r0:
libcrypto3 3.5.0-r0 < 3.5.8-r0:
libssl3 3.5.0-r0 < 3.5.1-r0:
libssl3 3.5.0-r0 < 3.5.4-r0:
libssl3 3.5.0-r0 < 3.5.5-r0:
libssl3 3.5.0-r0 < 3.5.6-r0:
libssl3 3.5.0-r0 < 3.5.7-r0:
libssl3 3.5.0-r0 < 3.5.8-r0:
musl 1.2.5-r10 < 1.2.5-r11:
musl 1.2.5-r10 < 1.2.5-r12:
musl-utils 1.2.5-r10 < 1.2.5-r11:
musl-utils 1.2.5-r10 < 1.2.5-r12:
ssl_client 1.37.0-r18 < 1.37.0-r20:
zlib 1.3.1-r2 < 1.3.2-r0:
```

The scan runs in an `alpine:3.22` container, where `apk` is available and `jq` is added. Against `alpine:3.22.0`: 20 findings, one line per package and fix version. `busybox`, `busybox-binsh` and `ssl_client` all come from BusyBox's source and share its fix; `libcrypto3` and `libssl3` share `openssl`'s six; `musl` and `musl-utils` the two `musl` fixes found above; and `zlib` one.

```console runnable
$ cd /home/learner/lab/pv/scan && grep -E '^(musl|busybox) ' report-3.22.0.txt; grep -o 'CVE-[0-9-]*' report-3.22.0.txt | sort -u | wc -l
busybox 1.37.0-r18 < 1.37.0-r20: CVE-2025-46394 CVE-2024-58251
musl 1.2.5-r10 < 1.2.5-r11: CVE-2026-6042
musl 1.2.5-r10 < 1.2.5-r12: CVE-2026-40200
54
```

The full lines for `musl` and `busybox`, with their IDs, and 54 distinct CVEs in all. Each line also says what to do: the version that fixes it.

```console runnable
$ cd /home/learner/lab/pv/scan && docker run --rm -v /home/learner/lab/pv/scan:/s -w /s alpine:3.22 sh -c 'apk add -q --no-cache jq && sh scan.sh sbom-3.22/sbom.spdx.json main.json' | wc -l
0
```

The current `alpine:3.22`: **0** findings. Every fix in the database is in it. The only difference between the two images is the tag's movement since `3.22.0`: that's the cost of a digest pin that nobody updates.

### What a scan doesn't see

This scanner is small, but its limits are every scanner's:

- **Only what's in the SBOM.** `/usr/local/bin/tool`, the BusyBox copied by hand, was never listed, so it can't be scanned, whatever its age.
- **Only the data it has.** This one reads Alpine's database, so the 104 Go modules in `registry` go unchecked. Real scanners combine several sources: the distributions' databases, GitHub's advisory database for language packages, the NVD. *Scanning and triage* in [[supply-chain-security]] does this with Trivy.
- **Only fixed, published vulnerabilities.** `secdb` records fixes; a vulnerability without a fix, or without an advisory yet, isn't in it.
- **Only the snapshot.** The database grows as new fixes are released. An image that scanned clean last month can have findings today, without a single byte changing. Scan again, on a schedule, not only at build time.
- **Not whether it matters.** A finding in a library that the program never loads is still a finding. Deciding that is triage.

A clean report means "no known, fixed vulnerability in the packages this scanner recognised". Use scans as a gate in CI and as a reason to rebuild, not as proof that an image is safe.

```quiz
id: digest-why
question: Why pin `FROM alpine:3.22@sha256:...` instead of `FROM alpine:3.22`?
options:
  - Digests download faster
  - text: The digest names exact content, so every build uses the same base until someone changes it
    correct: true
  - Tags are deprecated
  - Digests skip vulnerability scanning
explain: Pair pinning with automated updates, or the pinned base stops getting fixes.
```

```quiz
id: tag-and-digest
question: A Dockerfile says `FROM alpine:3.21@sha256:<digest of alpine 3.22.6>`. What does the build use?
options:
  - alpine 3.21, because the tag comes first
  - text: alpine 3.22.6, because the digest decides
    correct: true
  - The build fails because they disagree
  - Whichever is already on the machine
explain: The tag is ignored when a digest is given, without a warning.
```

```quiz
id: sbom-what
question: What does an SBOM attestation attached to an image contain?
options:
  - The image's layers
  - text: A list of the packages in the image, with versions, licenses and package URLs
    correct: true
  - The list of known vulnerabilities
  - The image's signature
explain: A scanner turns the SBOM into a vulnerability report, against a database that keeps changing.
```

```quiz
id: copied-binary
question: A Dockerfile copies a C program into `/usr/local/bin` with `COPY`. What does the SBOM say about it?
options:
  - It lists it under its file name
  - It lists it as an unknown package
  - text: Nothing; with no package database or embedded metadata, the scanner doesn't see it
    correct: true
  - The build fails without a package manager
explain: "Go binaries are different: Syft reads the module list the compiler embeds in them."
```

```quiz
id: min-max
question: Why is `mode=min` the default for provenance?
options:
  - It's faster to generate
  - text: It leaves out build argument values, secret IDs and rich layer metadata, so it can't leak anything from the build
    correct: true
  - Registries reject large attestations
  - mode=max needs a paid account
explain: mode=max embeds the arguments and even the Dockerfile; publish it only when that's fine.
```

```quiz
id: clean-scan
question: An image scanned clean a month ago and hasn't changed. What can a scan today show?
options:
  - Nothing, the image is the same
  - text: New findings, because the advisory databases have grown since
    correct: true
  - Fewer findings
  - An error, because scans expire
explain: Scan on a schedule, not only at build time.
```

```command
id: sbom-cmd
question: Build the current folder and write the result, with an SBOM attestation, into the folder `out`.
accept:
  - docker build --sbom=true --output type=local,dest=out .
  - docker build --sbom=true -o out .
  - docker buildx build --sbom=true --output type=local,dest=out .
  - docker build -o out --sbom=true .
  - docker build --sbom=true --output out .
pattern: '^docker (buildx )?build (--sbom=true (-o|--output)[ =](type=local,dest=)?out|(-o|--output)[ =](type=local,dest=)?out --sbom=true) \.$'
```

```command
id: no-prov-cmd
question: Build the current folder as `localhost:5000/app:1` and push it, without any provenance attestation.
accept:
  - docker build --provenance=false -t localhost:5000/app:1 --push .
  - docker build -t localhost:5000/app:1 --provenance=false --push .
  - docker buildx build --provenance=false -t localhost:5000/app:1 --push .
pattern: '^docker (buildx )?build (?=.*--provenance=false )(?=.*(-t|--tag)[ =]localhost:5000/app:1 )(?=.*--push )(--provenance=false |(-t|--tag)[ =]localhost:5000/app:1 |--push ){3}\.$'
```

```mistakes
- **Base images from unknown accounts.** Use trusted content, or build from it.
- **Pinning digests and never updating them.** The pin freezes the vulnerabilities too.
- **A tag and a digest that disagree** in one reference. The digest wins silently.
- **Copying binaries in by hand.** Package-based SBOMs and scanners can't see them.
- **`mode=max` provenance on builds with secret-looking build arguments.** Their values are published.
- **Treating a clean scan as proof of safety**, or scanning only once.
```

## Practice

```task
id: sbom-local
title: An SBOM next to the build result
goal: |
  In `~/lab/m10/sbom`, write a Dockerfile `FROM alpine:3.22`. Build it with an SBOM and maximum provenance, exporting the result with the local exporter into `~/lab/m10/sbom/out`.
checks:
  - name: The SBOM lists musl, Alpine's C library
    run: jq -r '.predicate.packages[].name' /home/learner/lab/m10/sbom/out/sbom.spdx.json | grep -x -m1 musl
    expect: musl
  - name: The provenance attestation is there, in max mode
    run: jq -r '.predicateType, (.predicate.buildDefinition.internalParameters.buildConfig != null)' /home/learner/lab/m10/sbom/out/provenance.json
    expect: |-
      https://slsa.dev/provenance/v1
      true
solution: |
  mkdir -p /home/learner/lab/m10/sbom && cd /home/learner/lab/m10/sbom
  echo 'FROM alpine:3.22' > Dockerfile
  docker build --sbom=true --provenance=mode=max --output type=local,dest=out .
  cd /home/learner
```

```task
id: base-from-provenance
title: Which base was used?
goal: |
  The button below builds `~/lab/m10/prov` with provenance into `~/lab/m10/prov/out`. From `out/provenance.json`, find the digest of the `alpine` image the build used, and write it as `sha256:...` into `~/lab/m10/prov/base.txt`.
hints:
  - "`resolvedDependencies` lists each image with a `uri` and `digest.sha256`."
setup: |
  docker pull -q alpine:3.22 >/dev/null
  mkdir -p /home/learner/lab/m10/prov && cd /home/learner/lab/m10/prov
  rm -f base.txt
  printf 'FROM alpine:3.22\nRUN echo built > /built.txt\n' > Dockerfile
  docker build -q --provenance=mode=min --output type=local,dest=out . >/dev/null 2>&1
checks:
  - name: base.txt holds alpine:3.22's digest
    run: 'D=$(docker images --digests --format "{{.Digest}}" alpine:3.22); [ -n "$D" ] && [ "$(cat /home/learner/lab/m10/prov/base.txt)" = "$D" ] && echo match'
    expect: match
solution: |
  cd /home/learner/lab/m10/prov
  jq -r '.predicate.buildDefinition.resolvedDependencies[] | select(.uri | startswith("pkg:docker/alpine@")) | "sha256:" + .digest.sha256' out/provenance.json > base.txt
  cat base.txt
  cd /home/learner
```

```task
id: sbom-push
title: Attestations in the registry
goal: |
  The button below starts `registry:3` as `registry` on port 5000 and creates `~/lab/m10/sbom/Dockerfile` if needed. Build it with an SBOM, push it as `localhost:5000/learn/sbomdemo:1`, and list the package names from the registry with `docker buildx imagetools inspect`.
setup: |
  mkdir -p /home/learner/lab/m10/sbom && cd /home/learner/lab/m10/sbom && [ -f Dockerfile ] || echo 'FROM alpine:3.22' > Dockerfile
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null; sleep 1
checks:
  - name: The registry has an SBOM listing busybox
    run: docker buildx imagetools inspect localhost:5000/learn/sbomdemo:1 --format '{{ range .SBOM.SPDX.packages }}{{ .name }} {{ end }}' | tr ' ' '\n' | grep -x -m1 busybox
    expect: busybox
  - name: The index holds an attestation manifest
    run: 'curl -s -H ''Accept: application/vnd.oci.image.index.v1+json'' localhost:5000/v2/learn/sbomdemo/manifests/1 | jq -r ''.manifests[].annotations["vnd.docker.reference.type"] // empty'''
    expect: attestation-manifest
solution: |
  cd /home/learner/lab/m10/sbom
  docker build --sbom=true -t localhost:5000/learn/sbomdemo:1 --push .
  docker buildx imagetools inspect localhost:5000/learn/sbomdemo:1 --format '{{ range .SBOM.SPDX.packages }}{{ .name }} {{ end }}'
  cd /home/learner
```

```task
id: pin-base
title: Pin the base image
goal: |
  The button below writes `~/lab/m10/pinned/Dockerfile` with `FROM alpine:3.22`. Pin its base image to the **digest** of the `alpine:3.22` image in your sandbox, keeping the tag in the reference for readability, then build it.

  The checker compares your digest with `docker images --digests --format '{{.Digest}}' alpine:3.22`.
setup: |
  docker pull -q alpine:3.22 >/dev/null
  mkdir -p /home/learner/lab/m10/pinned && cd /home/learner/lab/m10/pinned
  [ -f Dockerfile ] || printf 'FROM alpine:3.22\nRUN echo pinned > /pinned.txt\nCMD ["cat", "/pinned.txt"]\n' > Dockerfile
checks:
  - name: FROM names the tag and a digest
    run: grep -Eo '^FROM alpine:3\.22@sha256:[0-9a-f]{64}' /home/learner/lab/m10/pinned/Dockerfile | cut -c1-24
    expect: 'FROM alpine:3.22@sha256:'
  - name: The digest is alpine:3.22's
    run: '[ "$(sed -n "s/^FROM alpine:3.22@//p" /home/learner/lab/m10/pinned/Dockerfile)" = "$(docker images --digests --format "{{.Digest}}" alpine:3.22)" ] && echo pinned'
    expect: pinned
  - name: It builds and runs
    run: cd /home/learner/lab/m10/pinned && docker build -q -t pinned:check . >/dev/null && docker run --rm pinned:check
    expect: pinned
hints:
  - "`docker images --digests --format '{{.Digest}}' alpine:3.22` prints just the digest."
  - "`sed -i` can rewrite the `FROM` line in place."
solution: |
  cd /home/learner/lab/m10/pinned
  digest=$(docker images --digests --format '{{.Digest}}' alpine:3.22)
  sed -i "s|^FROM alpine:3.22.*|FROM alpine:3.22@$digest|" Dockerfile
  cat Dockerfile
  docker build -t pinned .
  cd /home/learner
```
