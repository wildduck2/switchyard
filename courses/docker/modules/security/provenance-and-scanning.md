---
id: provenance-and-scanning
title: Image provenance and scanning basics
summary: Every image you run contains someone else's code. Learn to choose base images you can trust, pin them so they cannot change under you, and attach a software bill of materials and build provenance to your own images, so that you and your scanners know exactly what is inside and where it came from.
minutes: 16
objectives:
  - Tell Docker Official Images, Verified Publishers and Docker Hardened Images from the rest
  - Pin base images by digest, and refresh them deliberately with `--pull`
  - Generate an SBOM and provenance attestation during a build, and read them
  - Explain what vulnerability scanning with an SBOM does, and its limits
sources:
  - title: Trusted content
    url: https://docs.docker.com/docker-hub/image-library/trusted-content/
  - title: SBOM attestations
    url: https://docs.docker.com/build/metadata/attestations/sbom/
  - title: Docker Scout image analysis
    url: https://docs.docker.com/scout/explore/analysis/
resources:
  - title: "Provenance attestations"
    url: https://docs.docker.com/build/metadata/attestations/slsa-provenance/
    kind: docs
    note: "What the provenance records, min and max modes, and how to read it."
  - title: "Docker Hardened Images"
    url: https://docs.docker.com/dhi/
    kind: docs
    note: "Minimal, continuously patched base images with SBOMs and signatures."
  - title: "SLSA"
    url: https://slsa.dev/
    kind: spec
    note: "The supply-chain framework that build provenance follows."
  - title: "Syft"
    url: https://github.com/anchore/syft
    kind: tool
    note: "The SBOM generator BuildKit's default scanner is built on. Also works on images directly."
  - title: "Grype"
    url: https://github.com/anchore/grype
    kind: tool
    note: "Scan an image or an SBOM for known vulnerabilities, without an account."
  - title: "Trivy"
    url: https://github.com/aquasecurity/trivy
    kind: tool
    note: "Vulnerability, misconfiguration and secret scanning for images and Dockerfiles."
---

## Choosing a base image

On Docker Hub, four kinds of trusted content mean someone accountable stands behind an image:

- **Docker Official Images**, such as `alpine`, `nginx` and `postgres`: curated, documented, rebuilt for security fixes.
- **Verified Publisher** images, published by the vendor of the software.
- **Docker Hardened Images**: minimal images with a reduced attack surface, published with SBOMs and signatures.
- **Docker-Sponsored Open Source** images, published by open-source projects that Docker sponsors.

Anything else is someone's personal account. Read its Dockerfile, or build your own from an official base.

## Pinning

A tag can move: `alpine:3.22` today is not `alpine:3.22` after the next patch release. For builds that must be reproducible, pin the **digest**:

```console
$ docker images --digests --format '{{.Repository}}@{{.Digest}}' alpine:3.22
alpine@sha256:62ae2a965de8f04298b060f77bed0534501f2290000e2861bb091b2b056956a8
```

```dockerfile
FROM alpine:3.22@sha256:62ae2a965de8f04298b060f77bed0534501f2290000e2861bb091b2b056956a8
```

The tag stays for humans; the digest decides what is used. The price: security fixes arrive only when you update the digest, so automate that (Dependabot and Renovate both understand Dockerfiles). The opposite tool is `docker build --pull`, which checks the registry for a newer base on every build instead of reusing the local copy.

```quiz
id: digest-why
question: Why pin `FROM alpine:3.22@sha256:...` instead of `FROM alpine:3.22`?
options:
  - Digests download faster
  - text: The digest names exact content, so every build uses the same base until you change it
    correct: true
  - Tags are deprecated
  - Digests skip vulnerability scanning
explain: Pair pinning with automated updates so fixes still arrive.
```

## SBOM and provenance

A **software bill of materials** (SBOM) lists every package in an image, with versions and licenses. **Provenance** records how the image was built: the source, the Dockerfile, the build arguments, the base images. BuildKit can produce both during the build and attach them to the image as **attestations**:

```sh
docker build --sbom=true --provenance=mode=max -t localhost:5000/learn/sbomdemo:1 --push .
docker buildx imagetools inspect localhost:5000/learn/sbomdemo:1 --format '{{ range .SBOM.SPDX.packages }}{{ .name }} {{ end }}'
```

```console
alpine-baselayout alpine-baselayout-data alpine-keys alpine-release apk-tools busybox busybox-binsh ca-certificates-bundle libapk2 libcrypto3 libssl3 musl musl-utils scanelf ssl_client zlib
```

- The SBOM is made by a **scanner image** (by default `docker/buildkit-syft-scanner`) that BuildKit runs over the finished filesystem. It is in SPDX format.
- Attestations are stored in the registry next to the image, as an extra manifest in its index. They need a registry push, a `docker-container` builder, or the containerd image store, which Engine 29 uses by default.
- With the local exporter, they are written as files next to the result: `sbom.spdx.json` and `provenance.json`.

```sh
docker build --sbom=true --provenance=mode=max --output type=local,dest=out .
jq -r '.predicate.packages[].name' out/sbom.spdx.json
```

## Scanning

A vulnerability scanner compares the packages in an SBOM (or an image) with databases of known vulnerabilities. **Docker Scout** is built into Docker Desktop and the Docker CLI plugin (`docker scout quickview`, `docker scout cves`) and needs a Docker account. Open source alternatives such as Grype and Trivy run anywhere. Your sandbox has none of them installed, and Scout would need your account, so this lesson stops at producing the SBOM.

Scanners find **known** issues in **packages they recognize**. They cannot see a vulnerability that has no advisory yet, a binary you copied in by hand, or a bad configuration. Use them as a gate in CI, not as proof of safety.

```quiz
id: sbom-what
question: What does an SBOM attestation attached to an image contain?
options:
  - The image's layers
  - text: A list of the packages in the image, with versions
    correct: true
  - The list of known vulnerabilities
  - The image's signature
explain: A scanner turns the SBOM into a vulnerability report, against a database that changes daily.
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

```mistakes
- **Unofficial base images from unknown accounts.**
- **Pinning digests and never updating them.** Automate the updates.
- **Treating a clean scan as proof of security.**
- **Copying binaries in with `ADD` or `curl`**, invisible to package-based SBOMs and scanners.
```

## Practice

```task
id: sbom-local
title: An SBOM next to the build result
goal: |
  In `/root/lab/m10/sbom`, write a Dockerfile `FROM alpine:3.22`. Build it with an SBOM and maximum provenance, exporting the result with the local exporter into `/root/lab/m10/sbom/out`.
checks:
  - name: The SBOM lists musl, Alpine's C library
    run: jq -r '.predicate.packages[].name' /root/lab/m10/sbom/out/sbom.spdx.json | grep -x -m1 musl
    expect: musl
  - name: The provenance attestation is there
    run: jq -r .predicateType /root/lab/m10/sbom/out/provenance.json
    match: 'https://slsa\.dev/provenance/v\d.*'
solution: |
  mkdir -p /root/lab/m10/sbom && cd /root/lab/m10/sbom
  echo 'FROM alpine:3.22' > Dockerfile
  docker build --sbom=true --provenance=mode=max --output type=local,dest=out .
  cd /root
```

```task
id: sbom-push
title: Attestations in the registry
goal: |
  The button below starts `registry:3` as `registry` on port 5000 and creates `/root/lab/m10/sbom/Dockerfile` if needed. Build it with an SBOM, push it as `localhost:5000/learn/sbomdemo:1`, and list the package names from the registry with `docker buildx imagetools inspect`.
setup: |
  mkdir -p /root/lab/m10/sbom && cd /root/lab/m10/sbom && [ -f Dockerfile ] || echo 'FROM alpine:3.22' > Dockerfile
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
  cd /root/lab/m10/sbom
  docker build --sbom=true -t localhost:5000/learn/sbomdemo:1 --push .
  docker buildx imagetools inspect localhost:5000/learn/sbomdemo:1 --format '{{ range .SBOM.SPDX.packages }}{{ .name }} {{ end }}'
  cd /root
```

```task
id: pin-base
title: Pin the base image
goal: |
  The button below writes `/root/lab/m10/pinned/Dockerfile` with `FROM alpine:3.22`. Pin its base image to the **digest** of the `alpine:3.22` image in your sandbox, keeping the tag in the reference for readability, then build it.

  The checker compares your digest with `docker images --digests --format '{{.Digest}}' alpine:3.22`.
setup: |
  docker pull -q alpine:3.22 >/dev/null
  mkdir -p /root/lab/m10/pinned && cd /root/lab/m10/pinned
  [ -f Dockerfile ] || printf 'FROM alpine:3.22\nRUN echo pinned > /pinned.txt\nCMD ["cat", "/pinned.txt"]\n' > Dockerfile
checks:
  - name: FROM names the tag and a digest
    run: grep -Eo '^FROM alpine:3\.22@sha256:[0-9a-f]{64}' /root/lab/m10/pinned/Dockerfile | cut -c1-24
    expect: 'FROM alpine:3.22@sha256:'
  - name: The digest is alpine:3.22's
    run: '[ "$(sed -n "s/^FROM alpine:3.22@//p" /root/lab/m10/pinned/Dockerfile)" = "$(docker images --digests --format "{{.Digest}}" alpine:3.22)" ] && echo pinned'
    expect: pinned
  - name: It builds and runs
    run: cd /root/lab/m10/pinned && docker build -q -t pinned:check . >/dev/null && docker run --rm pinned:check
    expect: pinned
hints:
  - "`docker images --digests --format '{{.Digest}}' alpine:3.22` prints just the digest."
  - "`sed -i` can rewrite the `FROM` line in place."
solution: |
  cd /root/lab/m10/pinned
  digest=$(docker images --digests --format '{{.Digest}}' alpine:3.22)
  sed -i "s|^FROM alpine:3.22.*|FROM alpine:3.22@$digest|" Dockerfile
  cat Dockerfile
  docker build -t pinned .
  cd /root
```
