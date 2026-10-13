---
id: sbom-attestations
title: SBOM attestations
summary: "A software bill of materials lists every package in an image, with its version and licence. BuildKit writes one while it builds, with Syft, and stores it in the image index next to the image it describes, so the list travels with the image to every registry. Attach one, read it back with imagetools, include build stages and the build context in it, and know what it cannot see."
minutes: 26
objectives:
  - Attach an SBOM attestation to an image at build time, and find it in the image index
  - Read the packages, versions and licences it lists
  - Include earlier build stages and the build context in it, and know what it misses
  - "Tell a package database entry from a recognized binary, and say which of the two an advisory can match"
sources:
  - title: SBOM attestations
    url: https://docs.docker.com/build/metadata/attestations/sbom/
  - title: Build attestations
    url: https://docs.docker.com/build/metadata/attestations/
  - title: "Attestation storage"
    url: https://docs.docker.com/build/metadata/attestations/attestation-storage/
resources:
  - title: Syft
    url: https://github.com/anchore/syft
    kind: tool
    note: "The scanner behind BuildKit's SBOMs, which also writes SBOMs for images that have none."
  - title: SPDX specification
    url: https://spdx.github.io/spdx-spec/v2.3/
    kind: docs
    note: "The SBOM format BuildKit writes, with the fields that name packages, versions and licences."
---

## What an SBOM is for

[[security]] attached an SBOM to an image and listed the names in it. A **software bill of materials** is an inventory of an image: for each package, its name, version and licence, and an identifier that tools can match against advisories. It answers questions without pulling or running anything:

- **Are we affected?** When an advisory names `libcrypto3` before a fixed version, the SBOMs in a registry say which images carry it, and which version.
- **May we ship it?** Every package declares a licence, for a legal review to read.
- **Is it what was built?** Together with provenance and a signature, the next lessons, it is evidence that a customer or an auditor can check.

The EU's Cyber Resilience Act makes an SBOM part of the technical documentation of software sold in the EU from December 2027, and US federal agencies ask their suppliers for one.

BuildKit writes the SBOM during the build rather than after it. It can scan build stages and the build context that the final image leaves behind, and it stores the result next to the image, so that anyone who pulls the image by digest can read the list that belongs to it.

## Attaching one

```sh runnable
docker buildx build --sbom=true -t localhost:5000/app:1 --push .
```

`--sbom=true` is short for `--attest type=sbom`. When the build finishes, BuildKit runs a scanner image over the final filesystem: `docker/buildkit-syft-scanner:stable-1`, a wrapper around Anchore's Syft. `--attest type=sbom,generator=IMAGE` runs another scanner that speaks the same protocol. Where the SBOM ends up depends on the output:

| Output | SBOM |
| --- | --- |
| `--push` | in the image index, in the registry |
| `--load`, with the containerd image store | in the local image store, and sent along by a later `docker push` |
| `-o type=local,dest=out` | `out/sbom.spdx.json`, next to the files |
| `--load`, with the classic image store | nowhere: the classic store cannot hold attestations |

Engine 29 uses the containerd image store by default, and the sandbox does. On a host with the classic store, build with a `docker-container` builder and `--push`.

A push without `--sbom` gets no SBOM. It still gets an attestation manifest, and that manifest holds provenance only — which is visible as one layer against two:

```console runnable
$ docker buildx imagetools inspect --raw localhost:5000/sb/nosbom:1 | jq -r '.manifests[] | "\(.platform.os)/\(.platform.architecture) \(.annotations["vnd.docker.reference.type"] // "-")"'
linux/arm64 -
unknown/unknown attestation-manifest
$ docker buildx imagetools inspect localhost:5000/sb/nosbom:1 --format '{{json .SBOM}}'
{}
```

The attestation manifest is there, and `.SBOM` is an empty object rather than an error. Asking the registry what that manifest carries says what is missing:

```console runnable
$ D=$(docker buildx imagetools inspect --raw localhost:5000/sb/nosbom:1 | jq -r '.manifests[] | select(.annotations["vnd.docker.reference.type"]=="attestation-manifest") | .digest')
$ echo "$D"
sha256:e7816c14a14135c552c968cbca7b516318eee39cadf66b138c6c10c78db0f1e8
$ curl -s "http://localhost:5000/v2/sb/nosbom/manifests/$D" | jq -r '.layers[] | "\(.annotations["in-toto.io/predicate-type"]) \(.size)"'
https://slsa.dev/provenance/v1 1104
$ # and the same two commands against the image built with --sbom=true:
$ curl -s "http://localhost:5000/v2/sb/keep/manifests/$D2" | jq -r '.layers[] | "\(.annotations["in-toto.io/predicate-type"]) \(.size)"'
https://spdx.dev/Document 118838
https://slsa.dev/provenance/v1 1272
```

One predicate without `--sbom`, two with it. The SPDX document is 118 KB against provenance's 1 KB, which is the usual proportion: an inventory of every package is simply bigger than a record of one build.

## Where it goes

```diagram attestation-index
```

The tag no longer points to an image manifest but to an **image index**, the same kind of list a multi-platform image has:

```console runnable
$ docker buildx imagetools inspect localhost:5000/app:1
Name:      localhost:5000/app:1
MediaType: application/vnd.oci.image.index.v1+json
Digest:    sha256:453f3f86b615dc69fb6f1c3795c89ed1eb789b427dcff310e463ba7acbc67dcd

Manifests:
  Name:        localhost:5000/app:1@sha256:35531e74752e719f6b7daadd3e3f2603e5292d86eb99593020368431aa7c78bc
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    linux/arm64

  Name:        localhost:5000/app:1@sha256:3219067cbee5705b26015f3df574a1c88585e4bc58e910fcfbfc0bf9d516c3ba
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    unknown/unknown
  Annotations:
    vnd.docker.reference.digest: sha256:35531e74752e719f6b7daadd3e3f2603e5292d86eb99593020368431aa7c78bc
    vnd.docker.reference.type:   attestation-manifest
```

The second manifest is the **attestation manifest**:

- Its platform is `unknown/unknown`, so `docker run` never picks it. Engine 29's `docker pull` downloads it along with the image for its own platform, and keeps it.
- Its annotations name the image manifest it describes.
- Its config is empty (`application/vnd.oci.empty.v1+json`), and each layer is an **in-toto statement** (`application/vnd.in-toto+json`), annotated with `in-toto.io/predicate-type`: `https://spdx.dev/Document` for the SBOM, `https://slsa.dev/provenance/v1` for provenance.

An in-toto statement is a JSON envelope with a `subject`, what it is about, a `predicateType`, and the `predicate` itself, here an SPDX 2.3 document.

Because the attestation is part of the index, it travels with the image: `docker buildx imagetools create`, `crane copy` and `docker push` copy it, and the index digest covers it. It is not a referrer, so `oras discover` from [[registries-and-distribution]] does not list it.

```quiz
id: attestation-platform
question: "`localhost:5000/app:1` has an SBOM attestation. What does `docker run localhost:5000/app:1` do with the manifest whose platform is `unknown/unknown`?"
options:
  - "Runs it as a second container, next to the image"
  - text: "Nothing: it picks the image manifest for its own platform, and an attestation manifest matches no platform"
    correct: true
  - "Refuses to run, because the index has a manifest for another platform"
  - "Checks the image against the SBOM before starting it"
explain: "The attestation manifest's annotations name the image it describes; nothing in `docker run` reads it. Engine 29's pull does download it and keeps it next to the image."
```

## Reading it

`docker buildx imagetools inspect` has the SBOM in its `.SBOM` field. Save the SPDX document once and read it with jq:

```sh runnable
docker buildx imagetools inspect localhost:5000/app:1 --format '{{json .SBOM.SPDX}}' > sbom.json
```

```console runnable
$ jq -r '.packages[] | "\(.name) \(.versionInfo)"' sbom.json
alpine-baselayout 3.7.0-r0
alpine-baselayout-data 3.7.0-r0
alpine-keys 2.5-r0
...
curl 8.14.1-r3
...
zlib 1.3.2-r0
zstd-libs 1.5.7-r0
sbom null
```

Twenty-five packages: Alpine's sixteen and the nine that `apk add curl` brought. The last entry, `sbom`, is the root of the document, the filesystem the scanner looked at; leave it out with `select(.name != "sbom")`. Each package has more than a name:

| Field | For `curl` | Means |
| --- | --- | --- |
| `versionInfo` | `8.14.1-r3` | Alpine's package version, with its release |
| `licenseDeclared` | `curl` | the licence the package states, as an SPDX expression |
| `licenseConcluded` | `NOASSERTION` | what a reviewer concluded; nobody has |
| `externalRefs`, type `purl` | `pkg:apk/alpine/curl@8.14.1-r3?arch=aarch64&distro=alpine-3.22.6` | the **package URL** scanners match advisories against |
| `externalRefs`, type `cpe23Type` | `cpe:2.3:a:…` | names in the NVD's scheme, several guesses per package |

`files` lists the files the packages installed, each with its SHA-256 and the layer it came from, and `relationships` links each package to its files. A file no package owns, like the `hello` script this image copies in, is in neither.

The licences in one list:

```console runnable
$ jq -r '[.packages[] | select(.name != "sbom") | .licenseDeclared] | group_by(.) | map("\(length) \(.[0])") | .[]' sbom.json
1 (BSD-3-Clause OR GPL-2.0-or-later)
2 (GPL-2.0-or-later OR LGPL-3.0-or-later)
1 (MIT AND BSD-2-Clause AND GPL-2.0-or-later)
1 (MPL-2.0 AND MIT)
2 Apache-2.0
8 GPL-2.0-only
7 MIT
1 Zlib
2 curl
```

A multi-platform image has one SBOM per platform, and `.SBOM` is keyed by platform, so the path that worked a moment ago silently stops working:

```console runnable
$ docker buildx imagetools inspect localhost:5000/sb/multi:1 --format '{{json .SBOM.SPDX}}'
null
$ docker buildx imagetools inspect localhost:5000/sb/multi:1 --format '{{json .SBOM}}' | jq -r 'keys | join(",")'
linux/amd64,linux/arm64
$ docker buildx imagetools inspect localhost:5000/sb/multi:1 --format '{{json (index .SBOM "linux/amd64").SPDX}}' | jq -r '.packages | length'
26
```

`null`, not an error and not an empty list — a template reaching for a key that is not there. A script that checks "does this image list OpenSSL" and reads `.SBOM.SPDX` will answer "no" for every multi-platform image it is ever given. Name the platform.

## Build stages and the build context

The scanner sees the final stage. This Dockerfile installs jq in a `tools` stage and copies out the binary and the two libraries it loads: its own, libjq, and oniguruma, a regular expression library that comes as a package of its own:

```dockerfile
FROM alpine:3.22 AS tools
RUN apk add --no-cache jq

FROM alpine:3.22
COPY --from=tools /usr/bin/jq /usr/bin/jq
COPY --from=tools /usr/lib/libjq.so.1 /usr/lib/libonig.so.5 /usr/lib/
```

The final image's SBOM finds the binary and misses the library beside it:

```console runnable
$ docker buildx imagetools inspect localhost:5000/sb/ms:1 --format '{{json .SBOM.SPDX}}' | jq -r '.packages[] | select(.name | test("jq|onig")) | "\(.name) \(.versionInfo) \((.externalRefs // [] | map(select(.referenceType=="purl")) | .[0].referenceLocator) // "-")"'
jq 1.8.2 pkg:generic/jq@1.8.2
```

One line. `pkg:generic/` is the giveaway: an apk package would be `pkg:apk/alpine/jq@1.8.2-r0`, so this came from reading the binary, not from any package database — which is why the version is `1.8.2` and not Alpine's `1.8.2-r0`. Oniguruma is not in the list at all, and it is certainly in the image:

```console runnable
$ docker run --rm localhost:5000/sb/ms:1 sh -c 'ls -1 /usr/lib/libonig.so.5 && jq --version'
/usr/lib/libonig.so.5
jq-1.8.2
```

The whole document is 17 packages — the base image's apk list, plus `jq` recognized from its binary, and nothing for the two libraries copied beside it. `ARG BUILDKIT_SBOM_SCAN_STAGE=true` inside a stage asks for that stage to be scanned too:

```dockerfile
FROM alpine:3.22 AS tools
ARG BUILDKIT_SBOM_SCAN_STAGE=true
RUN apk add --no-cache jq
```

Each scanned stage gets a document of its own, named `sbom-` and the stage's name, in `.SBOM.AdditionalSPDXs`:

```console runnable
$ docker buildx imagetools inspect localhost:5000/ms:2 --format '{{json .SBOM}}' | jq -r '.AdditionalSPDXs[] | .name, (.packages[] | select(.name | test("jq|onig")) | "  \(.name) \(.versionInfo)")'
sbom-tools
  jq 1.8.2-r0
  oniguruma 6.9.10-r0
```

Put the `ARG` in the stage itself. With BuildKit 0.33, neither `--build-arg BUILDKIT_SBOM_SCAN_STAGE=true` nor `ARG BUILDKIT_SBOM_SCAN_STAGE=tools` in the final stage scanned anything more. Only stages the build needs are built, and so scanned. A stage's document lists everything in the stage, apk-tools and all, so it says what the build used, not what shipped.

`ARG BUILDKIT_SBOM_SCAN_CONTEXT=true` in the final stage adds the build context, as `sbom-context`. The scanner looks for installed packages there too, not declared ones. With a `package.json` naming `express` as a dependency and a `requirements.txt` naming `flask` and `requests`:

```console runnable
$ docker buildx imagetools inspect localhost:5000/sb/ctx:1 --format '{{json .SBOM}}' | jq -r '.AdditionalSPDXs[].name'
sbom-context
$ docker buildx imagetools inspect localhost:5000/sb/ctx:1 --format '{{json .SBOM}}' | jq -r '.AdditionalSPDXs[] | select(.name == "sbom-context") | .packages[] | "\(.name) \(.versionInfo)"'
lab-frontend 2.1.0
sbom-context null
$ docker buildx imagetools inspect localhost:5000/sb/ctx:1 --format '{{json .SBOM.SPDX}}' | jq -r '[.packages[] | select(.name | test("express|flask|requests"))] | length'
0
```

One real package, and it is the project itself: `lab-frontend 2.1.0`, which is what `package.json`'s own `name` and `version` say. Not `express`, which the same file declares, and nothing at all from `requirements.txt`. A declaration is a plan; Syft inventories what is installed. The `sbom-context null` entry is the document's own self-describing package, the same thing the `select(.name != "sbom")` filter drops elsewhere in this lesson.

So a context scan is worth having for an image that ships a `node_modules` or a populated virtualenv, and tells you almost nothing about one that installs its dependencies during the build.

```quiz
id: scan-stage-where
question: "A Dockerfile builds a Go binary in a stage named `build` and copies it into `scratch`. Where does `ARG BUILDKIT_SBOM_SCAN_STAGE=true` go so that the SBOM also lists the `build` stage's packages?"
options:
  - text: "Inside the `build` stage, after its `FROM`"
    correct: true
  - "In the final stage, as `ARG BUILDKIT_SBOM_SCAN_STAGE=build`"
  - "Before the first `FROM`, to cover every stage"
  - "Nowhere: pass `--build-arg BUILDKIT_SBOM_SCAN_STAGE=true`"
explain: "The stage that should be scanned declares the argument. Its document appears in `.SBOM.AdditionalSPDXs` as `sbom-build`."
```

## What it misses

Syft reads package databases, such as apk's `/lib/apk/db/installed`, and recognizes some binaries. The SBOM is only as good as what the image says about itself:

- **Deleted package databases.** `RUN apk add --no-cache curl && rm -rf /lib/apk/db` installs the same files and loses the list of them.
- **Files that are not packages.** A script you copy in, or a binary you download with `curl`, is in the image and not in the SBOM, unless Syft recognizes it. Go binaries are the exception, below.
- **Vulnerabilities.** An SBOM is a list, not a verdict. Scanning and triage, later in this module, compares it with advisories.

The first point costs two builds, identical but for the `rm`:

```console runnable
$ for t in keep hide; do printf '%-6s packages: %s\n' "$t" "$(docker buildx imagetools inspect localhost:5000/sb/$t:1 --format '{{json .SBOM.SPDX}}' | jq '[.packages[] | select(.name != "sbom")] | length')"; done
keep   packages: 25
hide   packages: 2
$ docker buildx imagetools inspect localhost:5000/sb/hide:1 --format '{{json .SBOM.SPDX}}' | jq -r '.packages[] | select(.name != "sbom") | "\(.name) \(.versionInfo)"'
busybox 1.37.0
curl 8.14.1
```

Twenty-five packages down to two, and both survivors are binaries Syft recognized by sight rather than database entries. The twenty-three that disappeared did not leave the image:

```console runnable
$ docker run --rm localhost:5000/sb/hide:1 sh -c 'ls -1 /usr/lib/libcurl.so.4 /usr/lib/libcrypto.so.3 /usr/lib/libz.so.1'
/usr/lib/libcrypto.so.3
/usr/lib/libcurl.so.4
/usr/lib/libz.so.1
```

Those three files are what `keep:1` reports as four packages with versions an advisory can be matched against:

```console runnable
$ docker buildx imagetools inspect localhost:5000/sb/keep:1 --format '{{json .SBOM.SPDX}}' | jq -r '[.packages[] | select(.name | test("^(libcurl|libcrypto3|libssl3|zlib)$")) | "\(.name) \(.versionInfo)"] | .[]'
libcrypto3 3.5.8-r0
libcurl 8.14.1-r3
libssl3 3.5.8-r0
zlib 1.3.2-r0
```

`hide:1` has the same OpenSSL on disk and reports nothing about it. An advisory against `libcrypto3 3.5.8-r0` will never match this image, and the next scanner to look at it will call it clean. Saving a few hundred kilobytes bought a permanent blind spot.

The exception is a Go binary, which carries its own inventory. This image is `FROM scratch` with one file copied in:

```console runnable
$ docker buildx imagetools inspect localhost:5000/sb/go:1 --format '{{json .SBOM.SPDX}}' | jq -r '.packages[] | select(.name != "sbom") | "\(.name) \(.versionInfo)"'
example.com/labapp UNKNOWN
github.com/google/uuid v1.6.0
stdlib go1.24.13
$ docker buildx imagetools inspect localhost:5000/sb/go:1 --format '{{json .SBOM.SPDX}}' | jq -r '[.files[]?.fileName] | length'
1
```

An image with no package manager, no shell and one file, and the SBOM still names the dependency and the toolchain version — because the Go linker writes that table into the binary and Syft reads it. The module's own version is `UNKNOWN`, since a `go build` of local source has no version to report; `-ldflags` or a VCS-stamped build is what fills that in.

```quiz
id: deleted-db
question: "A Dockerfile ends with `RUN apk add --no-cache curl && rm -rf /lib/apk/db` to save space. What happens to the image's SBOM?"
options:
  - "Nothing: BuildKit scans each layer before the next one runs"
  - "The build fails, because the scanner needs the database"
  - text: "It lists only what Syft recognizes from binaries, busybox and curl, and leaves out libcurl, OpenSSL and the rest, which are still in the image"
    correct: true
  - "It lists every file in the image instead of packages"
explain: "The scanner reads the final filesystem. Without apk's database it cannot tell which packages are installed, and neither can a vulnerability scanner."
```

## Without a registry

**The local exporter** writes the file in among the image's own filesystem:

```console runnable
$ ls -1 out | tail -8
run
sbin
sbom.spdx.json
srv
sys
tmp
usr
var
$ ls -l out/sbom.spdx.json
-rw------- 1 learner learner 168586 Oct 13 12:41 out/sbom.spdx.json
```

Mode 600 and yours, since the client writes every file as the user who ran the build, sitting beside `usr` and `var` as though it were part of the root filesystem. Nothing writes `provenance.json` next to it — the local exporter takes the attestation you asked for and no more.

It is the whole in-toto statement, not the SPDX document, which is the thing that trips up a first read:

```console runnable
$ jq -c '{_type, predicateType, predicate_keys: (.predicate | keys | length)}' out/sbom.spdx.json
{"_type":"https://in-toto.io/Statement/v1","predicateType":"https://spdx.dev/Document","predicate_keys":9}
$ jq -r '.predicate.name, .predicate.spdxVersion' out/sbom.spdx.json
sbom
SPDX-2.3
$ jq -r '[.predicate.packages[].name] | length' out/sbom.spdx.json
26
$ jq -r '.packages[].name' out/sbom.spdx.json
jq: error (at out/sbom.spdx.json:4620): Cannot iterate over null (null)
```

The last one is the mistake worth making once here rather than in a pipeline: the path every example uses on a registry SBOM, `.packages[]`, is one level too shallow for this file. Everything is under `.predicate`.

**`--load`** keeps the attestation in the containerd image store, where the ordinary listing does not mention it:

```console runnable
$ docker image ls --tree sb/local:1
IMAGE                ID             DISK USAGE   CONTENT SIZE   EXTRA
sb/local:1           7edb556ff952       21.3MB         6.66MB
└─ linux/arm64       5ca6584e51de       21.2MB         6.54MB
```

One platform, no second row. The Engine API is where it shows up:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock 'http://x/images/sb/local:1/json?manifests=1' | jq -r '.Manifests[] | "\(.Kind) \(.Descriptor.mediaType) \(.Descriptor.size)"'
image application/vnd.oci.image.manifest.v1+json 672
attestation application/vnd.oci.image.manifest.v1+json 1109
```

`Kind` `attestation`, in the store, ready for a later `docker push` to send along. `--tree` not showing it is a display decision, not a sign it was dropped.

**An image built without one**, such as a base image, gets an SBOM from Trivy, which the sandbox has:

```console runnable
spdx-json      2.6s exit=0
cyclonedx      1.4s exit=0
$ jq -r '.spdxVersion, (.packages | length | tostring)' t.spdx.json
SPDX-2.3
18
$ jq -r '.bomFormat, .specVersion, (.components | length | tostring)' t.cdx.json
CycloneDX
1.7
17
```

A second or two each, with no vulnerability database involved — this is inventory, not scanning. Same SPDX version BuildKit produced, and CycloneDX 1.7 as the alternative. The counts differ by one because the formats disagree about whether the document's own subject is a component.

```command
id: push-with-sbom
question: "Build the current folder with an SBOM attestation and push it as `localhost:5000/app:2`."
accept:
  - docker build --sbom=true -t localhost:5000/app:2 --push .
  - docker buildx build --sbom=true -t localhost:5000/app:2 --push .
  - docker build -t localhost:5000/app:2 --sbom=true --push .
  - docker build --attest type=sbom -t localhost:5000/app:2 --push .
pattern: '^docker (buildx )?build(?=.* (--sbom(=| )true|--attest(=| )type=sbom)( |$))(?=.* (-t|--tag)(=| )localhost:5000/app:2( |$))(?=.* --push( |$))( (--sbom(=| )true|--attest(=| )type=sbom|(-t|--tag)(=| )localhost:5000/app:2|--push))+ \.$'
```

## Why a referrer query finds nothing

BuildKit's attestations are **in** the index, as extra manifests beside the platforms. That is a
different mechanism from the referrers of [[registries-and-distribution]], where an artifact points
at a subject, and the tooling for one does not see the other:

```console runnable
$ oras discover localhost:5000/sb/keep:1 --plain-http
localhost:5000/sb/keep@sha256:ce095d0da31110c377964c71939aad960dc9799f03693487329739f7798a3bfb
$ docker buildx imagetools inspect --raw localhost:5000/sb/keep:1 | jq -r '.manifests[] | "\(.annotations["vnd.docker.reference.type"] // "image") \(.mediaType)"'
image application/vnd.oci.image.manifest.v1+json
attestation-manifest application/vnd.oci.image.manifest.v1+json
```

`oras discover` prints the digest it was asked about and lists nothing under it, while the index
one line below shows the attestation plainly, marked by the `vnd.docker.reference.type` annotation.
So a tool reporting "no attestations" may simply be asking the wrong question: ask the index, with
`imagetools inspect --raw`, before concluding a build produced none.

```mistakes
- **Expecting an SBOM from a plain push.** It gets provenance only; add `--sbom=true`.
- **Reading `.SBOM.SPDX` of a multi-platform image.** It is `null`; use `(index .SBOM "linux/amd64").SPDX`.
- **Deleting the package database to save space.** The packages stay, and the SBOM and every scanner stop seeing them.
- **Setting `BUILDKIT_SBOM_SCAN_STAGE` anywhere but in the stage.** A build argument or a stage name in the final stage scans nothing.
- **Reading an SBOM as a scan.** It lists packages; it says nothing about which are vulnerable.
- **Looking for BuildKit's attestations with `oras discover`.** They are entries in the image index, not referrers, so a referrer query finds nothing.
```

## Practice

```task
id: sbom-inventory
title: An inventory from the registry
goal: |
  The button below writes `~/lab/app`, an image with curl and a script, and starts `registry:3` on port 5000.

  - build it with an SBOM attestation and push it as `localhost:5000/app:1`
  - from the SBOM in the registry, write `~/lab/app/packages.txt`: one line per package, its name and version separated by a space, without the document's root entry `sbom`
hints:
  - "`docker buildx imagetools inspect localhost:5000/app:1 --format '{{json .SBOM.SPDX}}'` prints the SPDX document."
  - "`jq -r '.packages[] | select(.name != \"sbom\") | \"\\(.name) \\(.versionInfo)\"'` prints the lines."
setup: |
  mkdir -p /home/learner/lab/app && cd /home/learner/lab/app
  [ -f Dockerfile ] || printf 'FROM alpine:3.22\nRUN apk add --no-cache curl\nCOPY hello.sh /usr/local/bin/hello\nCMD ["hello"]\n' > Dockerfile
  [ -f hello.sh ] || { printf '#!/bin/sh\necho hello\n' > hello.sh && chmod +x hello.sh; }
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
checks:
  - name: app:1 has an attestation manifest with an SPDX SBOM
    run: att=$(crane manifest --insecure localhost:5000/app:1 | jq -r '.manifests[] | select(.annotations["vnd.docker.reference.type"] == "attestation-manifest") | .digest'); [ -n "$att" ] && crane manifest --insecure localhost:5000/app@$att | jq -r '.layers[].annotations["in-toto.io/predicate-type"]' | grep -x 'https://spdx.dev/Document'
    expect: https://spdx.dev/Document
  - name: The SBOM lists curl and libcurl
    run: docker buildx imagetools inspect localhost:5000/app:1 --format '{{json .SBOM.SPDX}}' | jq -r '.packages[] | select(.name == "curl" or .name == "libcurl") | .name' | sort
    expect: |-
      curl
      libcurl
  - name: packages.txt has every package in the SBOM, and nothing else
    run: docker buildx imagetools inspect localhost:5000/app:1 --format '{{json .SBOM.SPDX}}' | jq -r '.packages[] | select(.name != "sbom") | "\(.name) \(.versionInfo)"' | sort > /tmp/.packages; [ -s /tmp/.packages ] && sort /home/learner/lab/app/packages.txt | cmp -s /tmp/.packages - && echo same
    expect: same
solution: |
  cd /home/learner/lab/app
  docker build --sbom=true -t localhost:5000/app:1 --push .
  docker buildx imagetools inspect localhost:5000/app:1 --format '{{json .SBOM.SPDX}}' |
    jq -r '.packages[] | select(.name != "sbom") | "\(.name) \(.versionInfo)"' > packages.txt
  cd /home/learner
```

```exercise
id: scan-tools-stage
title: The stage behind a binary
prompt: |
  This Dockerfile copies jq and the libraries it loads out of a `tools` stage, among them oniguruma, a regular expression library that Alpine packages on its own. The SBOM of the image lists jq, recognized from its binary, and nothing about oniguruma.

  Change it so that the SBOM also describes the `tools` stage, with oniguruma in it. The final image stays as it is, and jq still runs in it. The checker builds the file's folder with `--sbom=true` and pushes it as `localhost:5000/ms:1`.
file: /home/learner/lab/ms/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22 AS tools
  RUN apk add --no-cache jq

  FROM alpine:3.22
  COPY --from=tools /usr/bin/jq /usr/bin/jq
  COPY --from=tools /usr/lib/libjq.so.1 /usr/lib/libonig.so.5 /usr/lib/
lint:
  - name: A stage asks to be scanned
    match: 'ARG\s+BUILDKIT_SBOM_SCAN_STAGE=true'
before: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
checks:
  - name: It builds and pushes with an SBOM
    run: cd /home/learner/lab/ms && docker buildx build -q --sbom=true -t localhost:5000/ms:1 --push . >/dev/null 2>&1 && echo pushed
    expect: pushed
  - name: The SBOM has a document for the tools stage, listing oniguruma
    run: docker buildx imagetools inspect localhost:5000/ms:1 --format '{{json .SBOM}}' | jq -r '.AdditionalSPDXs[]? | select(.name == "sbom-tools") | .packages[] | select(.name == "oniguruma") | .name'
    expect: oniguruma
  - name: jq runs in the image
    run: docker run --rm localhost:5000/ms:1 jq -rn '"ok"'
    expect: ok
solution: |
  FROM alpine:3.22 AS tools
  ARG BUILDKIT_SBOM_SCAN_STAGE=true
  RUN apk add --no-cache jq

  FROM alpine:3.22
  COPY --from=tools /usr/bin/jq /usr/bin/jq
  COPY --from=tools /usr/lib/libjq.so.1 /usr/lib/libonig.so.5 /usr/lib/
```
