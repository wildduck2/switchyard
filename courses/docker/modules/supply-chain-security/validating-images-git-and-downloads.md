---
id: validating-images-git-and-downloads
title: "Build policies: validating images, Git and downloads"
summary: "The docs' guides to image and Git validation, run field by field against a local registry and a Git server on your node: what host, repo, tag, checksum and platform really hold, image configuration, provenance and its materials, signatures, replacing an image with pin_image, every kind of Git reference, commit and tag objects, verifying PGP and SSH signatures, and checking downloads by checksum and by a PGP signature. Along the way, a dozen places where the docs and the real input differ."
minutes: 60
objectives:
  - Say what each `input.image` field holds, including where `platform`, `checksum` and `hasProvenance` come from, and write rules on names, versions, digests, configuration and provenance
  - Replace an image with `pin_image` and keep the pinned image allowed on the check that follows
  - Say what `input.git` holds for tags, annotated tags, branches, commits and subfolders, and check commit and tag objects
  - Verify Git tags and commits with `verify_git_signature`, with PGP and SSH keys, and apply stricter rules to one build target
  - Check a download by its checksum or by a detached PGP signature with `verify_http_pgp_signature`
sources:
  - title: Validating image inputs
    url: https://docs.docker.com/build/policies/validate-images/
  - title: Validating Git repositories
    url: https://docs.docker.com/build/policies/validate-git/
  - title: "Build policies: input reference"
    url: https://docs.docker.com/build/policies/inputs/
  - title: "Build policies: built-in functions"
    url: https://docs.docker.com/build/policies/built-ins/
  - title: "Build policies: example policies"
    url: https://docs.docker.com/build/policies/examples/
resources:
  - title: "Buildx v0.37.1: policy/validate.go"
    url: https://github.com/docker/buildx/blob/v0.37.1/policy/validate.go
    kind: reference
    note: "sourceToInput builds input.image, input.git and input.http from what BuildKit resolved; this lesson quotes it for platform, checksum and hasProvenance."
  - title: "Buildx v0.37.1: policy/types.go"
    url: https://github.com/docker/buildx/blob/v0.37.1/policy/types.go
    kind: reference
    note: "Every input field with its JSON name, including the ones the docs leave out: variant, createdTime, user, volumes, isSHA256, fullURL, commit.tree and parents."
  - title: "Buildx v0.37.1: policy/funcs.go"
    url: https://github.com/docker/buildx/blob/v0.37.1/policy/funcs.go
    kind: reference
    note: "pin_image, verify_git_signature and verify_http_pgp_signature, and the file reader they share with load_json."
  - title: "BuildKit v0.33.0: source/containerimage/source.go"
    url: https://github.com/moby/buildkit/blob/v0.33.0/source/containerimage/source.go
    kind: reference
    note: "ResolveImageMetadata, where reading attestations of an image that is not an OCI index crashes BuildKit 0.33."
  - title: "Open Policy Agent: semver built-ins"
    url: https://www.openpolicyagent.org/docs/policy-reference/#semver
    kind: docs
    note: "semver.is_valid and semver.compare, used by the docs' version rules."
---

The lesson *Build policies* in this module wrote a first `Dockerfile.rego`, and *Build policies: loading, debugging and testing* followed a policy through the debug log. This lesson goes through the three kinds of remote input one field at a time: images, Git repositories and downloads. Everything below ran on the sandbox's node, with Buildx v0.37.1 and BuildKit v0.33.0, the builder built into Docker Engine 29.8.1, and the policy file next to each Dockerfile.

## The lab

Three servers run on the node, so that no example depends on the internet:

- **A registry**, `registry:3` on `localhost:5000`, with images pushed under `lab/`.
- **A Git server**, `git daemon` on port 9418, serving `lib.git` and a SHA-256 repository `sha.git`.
- **A web server**, `python3 -m http.server` on port 8000, serving a file `app.txt` and two signatures of it.

The images are built from one Dockerfile, with a label, an environment variable, a working folder, a user and a volume, so that every configuration field has a value:

```console runnable
$ cat Dockerfile
FROM alpine:3.22
ARG VERSION=dev
LABEL org.opencontainers.image.vendor="Lab Corp" org.opencontainers.image.version="$VERSION"
ENV APP_MODE=prod
WORKDIR /srv
RUN echo "$VERSION" > /srv/version
USER 1000
VOLUME /data
$ crane ls localhost:5000/lab/base
1.0
min
plain
sbom-only
```

| Image | Built with | What it is |
|---|---|---|
| `lab/base:1.0` | `--provenance=mode=max --sbom=true --build-arg VERSION=1.0` | an index: the image, and an attestation manifest with provenance and an SBOM |
| `lab/base:min` | `--build-arg VERSION=1.0` | an index with the default provenance, `mode=min` |
| `lab/base:plain` | `--provenance=false` | a single manifest, no attestations |
| `lab/base:sbom-only` | `--provenance=false --sbom=true` | an index whose attestation manifest holds only an SBOM |
| `lab/app:1.0`, `lab/app:1.1` | `--provenance=false`, `VERSION=1.0` and `1.1` | two single manifests |
| `lab/tool:1.20.0`, `1.21.3`, `1.21`, `2.0.0-rc1` | copies of `app:1.0` with `crane copy` | four tags for version rules |
| `lab/multi:1.0` | `FROM scratch`, `--platform linux/amd64,linux/arm64 --provenance=false` | an index with two platforms and no attestations |
| `lab/amd64only:1.0` | the same, `--platform linux/amd64` | a single amd64 manifest |

`docker buildx imagetools inspect` shows the difference between an index and a single manifest:

```console runnable
$ docker buildx imagetools inspect localhost:5000/lab/base:1.0
Name:      localhost:5000/lab/base:1.0
MediaType: application/vnd.oci.image.index.v1+json
Digest:    sha256:3f16782a62b5f7d8fd4e31c469a5f04751dbf2481fe161d3bd75758e468e0375

Manifests:
  Name:        localhost:5000/lab/base:1.0@sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    linux/arm64

  Name:        localhost:5000/lab/base:1.0@sha256:56094d5a6080557e4c0dc09bbfef7b48aab2151422ea7114e4a4d68545314462
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    unknown/unknown
  Annotations:
    vnd.docker.reference.digest: sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902
    vnd.docker.reference.type:   attestation-manifest
$ docker buildx imagetools inspect localhost:5000/lab/base:plain
Name:      localhost:5000/lab/base:plain
MediaType: application/vnd.oci.image.manifest.v1+json
Digest:    sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902
```

- **`base:1.0`** is an OCI index (`application/vnd.oci.image.index.v1+json`) with digest `3f16782a…`. It lists the arm64 image, `135df347…`, and an attestation manifest, `56094d5a…`, marked `unknown/unknown` and pointing back at the image with `vnd.docker.reference.digest`.
- **`base:plain`** is just the image manifest, and it is the same `135df347…`: the same Dockerfile and build argument gave the same image, and only the wrapping differs. `app:1.0` and the four `tool` tags are that manifest too.

## Image inputs, field by field

`docker buildx policy eval --print` shows the input a policy gets for one source, and `--fields` makes Buildx fetch the fields a reference alone cannot tell (the previous lesson covered both commands):

```console runnable
$ docker buildx policy eval --print docker-image://localhost:5000/lab/base:1.0
INFO: unresolved fields: image.checksum, image.env, image.hasProvenance, image.labels, image.provenance, image.signatures, image.user, image.volumes, image.workingDir
{
  "image": {
    "ref": "localhost:5000/lab/base:1.0",
    "host": "localhost:5000",
    "repo": "localhost:5000/lab/base",
    "fullRepo": "localhost:5000/lab/base",
    "tag": "1.0",
    "platform": "linux/arm64",
    "os": "linux",
    "arch": "arm64"
  }
}
$ docker buildx policy eval --print --fields image.checksum,image.labels,image.env,image.user,image.volumes,image.workingDir docker-image://localhost:5000/lab/base:1.0
{
  "image": {
    "ref": "localhost:5000/lab/base:1.0",
    "host": "localhost:5000",
    "repo": "localhost:5000/lab/base",
    "fullRepo": "localhost:5000/lab/base",
    "tag": "1.0",
    "platform": "linux/arm64",
    "os": "linux",
    "arch": "arm64",
    "checksum": "sha256:3f16782a62b5f7d8fd4e31c469a5f04751dbf2481fe161d3bd75758e468e0375",
    "createdTime": "2026-09-30T15:11:53Z",
    "env": [
      "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
      "APP_MODE=prod"
    ],
    "labels": {
      "org.opencontainers.image.vendor": "Lab Corp",
      "org.opencontainers.image.version": "1.0"
    },
    "user": "1000",
    "volumes": [
      "/data"
    ],
    "workingDir": "/srv"
  }
}
```

The first eight fields come from the reference and the build, without contacting the registry. The rest come from the registry, and `sourceToInput` in `policy/validate.go` fills them in this order (from the source):

- **`checksum`** is the digest the reference resolved to: here `3f16782a…`, the index, not the arm64 image inside it.
- **`createdTime`, `env`, `labels`, `user`, `volumes` and `workingDir`** are copied from the image's configuration: the `ENV`, `LABEL`, `USER`, `VOLUME` and `WORKDIR` of the Dockerfile above, with the `PATH` that alpine set. `createdTime`, `user` and `volumes` are not in the docs' input reference. `volumes` is a list of paths, although the image configuration stores them as an object.
- **`hasProvenance`, `provenance` and `signatures`** come from the attestations, covered below.

A field without a value is left out rather than set to `false`, `""` or `[]`: `types.go` marks every field `omitempty` (from the source). `base:1.0` has no `isCanonical`, because the reference has no digest, and later sections show where that matters.

### Names: `host`, `repo` and `fullRepo`

The docs' registry rule allows alpine from Docker Hub and anything from one other registry. Here, the other registry is the lab's:

```console runnable
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local

allow if {
	input.image.host == "docker.io"
	input.image.repo == "alpine"
}

allow if input.image.host == "localhost:5000"

decision := {"allow": allow}
$ docker buildx policy eval docker-image://alpine:3.22; echo "exit=$?"
exit=0
$ docker buildx policy eval docker-image://docker.io/library/alpine:3.22; echo "exit=$?"
exit=0
$ docker buildx policy eval docker-image://index.docker.io/library/alpine:3.22; echo "exit=$?"
exit=0
$ docker buildx policy eval docker-image://registry-1.docker.io/library/alpine:3.22; echo "exit=$?"
ERROR: policy denied
exit=1
$ docker buildx policy eval docker-image://ghcr.io/lab/alpine:3.22; echo "exit=$?"
ERROR: policy denied
exit=1
$ docker buildx policy eval docker-image://localhost:5000/lab/base:1.0; echo "exit=$?"
exit=0
$ docker buildx policy eval docker-image://localhost/lab/base:1.0; echo "exit=$?"
ERROR: policy denied
exit=1
```

Nothing is fetched: the rule reads only fields the reference gives. The three `--print` outputs show why each answer came out as it did:

```console runnable
$ docker buildx policy eval --print docker-image://index.docker.io/library/alpine:3.22 2>/dev/null | grep -E '"(ref|host|repo|fullRepo)"'
    "ref": "docker.io/library/alpine:3.22",
    "host": "docker.io",
    "repo": "alpine",
    "fullRepo": "docker.io/library/alpine",
$ docker buildx policy eval --print docker-image://registry-1.docker.io/library/alpine:3.22 2>/dev/null | grep -E '"(ref|host|repo|fullRepo)"'
    "ref": "registry-1.docker.io/library/alpine:3.22",
    "host": "registry-1.docker.io",
    "repo": "registry-1.docker.io/library/alpine",
    "fullRepo": "registry-1.docker.io/library/alpine",
$ docker buildx policy eval --print docker-image://ghcr.io/lab/alpine:3.22 2>/dev/null | grep -E '"(ref|host|repo|fullRepo)"'
    "ref": "ghcr.io/lab/alpine:3.22",
    "host": "ghcr.io",
    "repo": "ghcr.io/lab/alpine",
    "fullRepo": "ghcr.io/lab/alpine",
```

- **`index.docker.io` becomes `docker.io`.** Buildx normalizes the reference the way the Docker CLI does, so all three spellings of Docker Hub's alpine are the same input.
- **`registry-1.docker.io` stays as written.** It is the address Docker Hub's registry answers on, but to the policy it is another registry. An allowlist refuses it, which is safe. A *denylist* such as `deny if input.image.host == "docker.io"` would let it through.
- **`host` keeps the port.** `localhost:5000` matched, and `localhost/lab/base` did not.
- **`repo` is the short name.** `alpine` for Docker Hub's official images, `myorg/app` for other Docker Hub images, and the whole name with the host for any other registry (`ghcr.io/lab/alpine`): it is the reference's familiar name, the short form the Docker CLI prints (`reference.FamiliarName`, from the source). `fullRepo` always has the host.

The docs' input reference gives `input.image.repo == "library/alpine"` as its example. That value never occurs:

```console runnable
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local

allow if input.image.repo == "library/alpine"

decision := {"allow": allow}
$ docker buildx policy eval docker-image://alpine:3.22; echo "exit=$?"
ERROR: policy denied
exit=1
```

Use `repo == "alpine"` as the image validation guide does, or better, `fullRepo == "docker.io/library/alpine"`, which cannot be confused with an image of the same short name.

### Versions with `semver`

The docs' version rule allows an image only if its tag is a valid semantic version, at least `1.21.0`. The lab's `tool` repository has four tags, and a Dockerfile takes the tag as a build argument:

```console runnable
$ cat Dockerfile Dockerfile.rego
ARG TAG
FROM localhost:5000/lab/tool:${TAG}
package docker

default allow := false

allow if input.local

allow if {
	input.image.repo == "localhost:5000/lab/tool"
	print("tag", input.image.tag, "valid", semver.is_valid(input.image.tag))
	semver.is_valid(input.image.tag)
	semver.compare(input.image.tag, "1.21.0") >= 0
}

decision := {"allow": allow}
$ crane ls localhost:5000/lab/tool
1.20.0
1.21
1.21.3
2.0.0-rc1
$ docker buildx build --progress=plain --build-arg TAG=1.20.0 . 2>&1 | grep -E 'Dockerfile.rego:|decision for source docker|^ERROR'
#1 0.009 Dockerfile.rego:9: tag 1.20.0 valid true
#1 0.010 Dockerfile.rego:9: tag 1.20.0 valid true
#1 0.010 policy decision for source docker-image://localhost:5000/lab/tool:1.20.0 (linux/arm64): DENY
 > loading policies Dockerfile.rego:
0.009 Dockerfile.rego:9: tag 1.20.0 valid true
0.010 Dockerfile.rego:9: tag 1.20.0 valid true
0.010 policy decision for source docker-image://localhost:5000/lab/tool:1.20.0 (linux/arm64): DENY
ERROR: failed to build: failed to solve: localhost:5000/lab/tool:1.20.0: failed to resolve source metadata for localhost:5000/lab/tool:1.20.0: could not resolve image due to policy: source "docker-image://localhost:5000/lab/tool:1.20.0" not allowed by policy: action DENY
$ docker buildx build --progress=plain --build-arg TAG=1.21.3 . 2>&1 | grep -E 'Dockerfile.rego:|decision for source docker|^ERROR'
#1 0.004 Dockerfile.rego:9: tag 1.21.3 valid true
#1 0.004 Dockerfile.rego:9: tag 1.21.3 valid true
#1 0.004 policy decision for source docker-image://localhost:5000/lab/tool:1.21.3 (linux/arm64): ALLOW
#1 0.016 Dockerfile.rego:9: tag 1.21.3 valid true
#1 0.017 Dockerfile.rego:9: tag 1.21.3 valid true
#1 0.017 policy decision for source docker-image://localhost:5000/lab/tool:1.21.3@sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902 (linux/arm64): ALLOW
$ docker buildx build --progress=plain --build-arg TAG=1.21 . 2>&1 | grep -E 'Dockerfile.rego:|decision for source docker|^ERROR'
#1 0.005 Dockerfile.rego:9: tag 1.21 valid false
#1 0.005 Dockerfile.rego:9: tag 1.21 valid false
#1 0.005 policy decision for source docker-image://localhost:5000/lab/tool:1.21 (linux/arm64): DENY
 > loading policies Dockerfile.rego:
0.005 Dockerfile.rego:9: tag 1.21 valid false
0.005 Dockerfile.rego:9: tag 1.21 valid false
0.005 policy decision for source docker-image://localhost:5000/lab/tool:1.21 (linux/arm64): DENY
ERROR: failed to build: failed to solve: localhost:5000/lab/tool:1.21: failed to resolve source metadata for localhost:5000/lab/tool:1.21: could not resolve image due to policy: source "docker-image://localhost:5000/lab/tool:1.21" not allowed by policy: action DENY
$ docker buildx build --progress=plain --build-arg TAG=2.0.0-rc1 . 2>&1 | grep -E 'Dockerfile.rego:|decision for source docker|^ERROR'
#1 0.005 Dockerfile.rego:9: tag 2.0.0-rc1 valid true
#1 0.005 Dockerfile.rego:9: tag 2.0.0-rc1 valid true
#1 0.005 policy decision for source docker-image://localhost:5000/lab/tool:2.0.0-rc1 (linux/arm64): ALLOW
#1 0.012 Dockerfile.rego:9: tag 2.0.0-rc1 valid true
#1 0.013 Dockerfile.rego:9: tag 2.0.0-rc1 valid true
#1 0.013 policy decision for source docker-image://localhost:5000/lab/tool:2.0.0-rc1@sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902 (linux/arm64): ALLOW
```

- **`1.20.0`** is valid and too old: DENY.
- **`1.21.3`** passes. It is checked twice: by tag, then by the digest it resolved to (`@sha256:135df347…`), as every allowed image is. The `print` line appears twice for each check because the image still has unknown fields (its configuration), and Buildx evaluates a policy twice while fields are unknown (the previous lesson showed why).
- **`1.21`** is refused even though it is newer: a semantic version needs three numbers, so `semver.is_valid` is false. Images tagged `1.21` or `3.22` never pass this rule. Match them with a regular expression instead, or give such images their own rule.
- **`2.0.0-rc1`** passes. A pre-release is a valid semantic version, and `2.0.0-rc1` is greater than `1.21.0`. To keep pre-releases out, add `not contains(input.image.tag, "-")`, or use the regular expression from the Git section below.

### Digests: `isCanonical` and `checksum`

The docs describe two ways to pin images: require a digest in the Dockerfile (`isCanonical`), or check the digest a reference resolves to (`checksum`). This policy has both rules, with a `print` in each, and the Dockerfile takes the whole reference as an argument:

```console runnable
$ cat Dockerfile Dockerfile.rego
ARG REF
FROM ${REF}
package docker

default allow := false

allow if input.local

allow if {
	input.image.isCanonical
	print("canonical:", input.image.ref)
}

allow if {
	input.image.checksum == "sha256:3f16782a62b5f7d8fd4e31c469a5f04751dbf2481fe161d3bd75758e468e0375"
	print("checksum matches:", input.image.ref)
}

decision := {"allow": allow}
$ docker buildx build --progress=plain --build-arg REF=localhost:5000/lab/base:1.0 . 2>&1 | grep -E 'Dockerfile.rego:|decision for source docker|^ERROR'
#1 0.007 Dockerfile.rego:14: checksum matches: localhost:5000/lab/base:1.0
#1 0.007 policy decision for source docker-image://localhost:5000/lab/base:1.0 (linux/arm64): resolve missing fields [image.checksum]
#1 0.012 Dockerfile.rego:14: checksum matches: localhost:5000/lab/base:1.0
#1 0.013 Dockerfile.rego:14: checksum matches: localhost:5000/lab/base:1.0
#1 0.013 policy decision for source docker-image://localhost:5000/lab/base:1.0 (linux/arm64): ALLOW
#1 0.021 Dockerfile.rego:9: canonical: localhost:5000/lab/base:1.0@sha256:3f16782a62b5f7d8fd4e31c469a5f04751dbf2481fe161d3bd75758e468e0375
#1 0.021 Dockerfile.rego:14: checksum matches: localhost:5000/lab/base:1.0@sha256:3f16782a62b5f7d8fd4e31c469a5f04751dbf2481fe161d3bd75758e468e0375
#1 0.022 Dockerfile.rego:9: canonical: localhost:5000/lab/base:1.0@sha256:3f16782a62b5f7d8fd4e31c469a5f04751dbf2481fe161d3bd75758e468e0375
#1 0.022 policy decision for source docker-image://localhost:5000/lab/base:1.0@sha256:3f16782a62b5f7d8fd4e31c469a5f04751dbf2481fe161d3bd75758e468e0375 (linux/arm64): ALLOW
```

`base:1.0` has no digest, so `checksum` is unknown. Buildx fetched it (`resolve missing fields [image.checksum]`), found `3f16782a…`, and allowed the tag. The check that follows, on `base:1.0@sha256:3f16782a…`, passed both rules. The first line is a trap: `checksum matches` was printed **before** the checksum was known. While a field is unknown, Buildx evaluates the policy with it left open, and a `print` in that pass runs whatever the unknown turns out to be. `base:min` shows it clearly:

```console runnable
$ docker buildx build --progress=plain --build-arg REF=localhost:5000/lab/base:min . 2>&1 | grep -E 'Dockerfile.rego:|decision for source docker|^ERROR'
#1 0.004 Dockerfile.rego:14: checksum matches: localhost:5000/lab/base:min
#1 0.004 policy decision for source docker-image://localhost:5000/lab/base:min (linux/arm64): resolve missing fields [image.checksum]
#1 0.010 policy decision for source docker-image://localhost:5000/lab/base:min (linux/arm64): DENY
 > loading policies Dockerfile.rego:
0.004 Dockerfile.rego:14: checksum matches: localhost:5000/lab/base:min
0.004 policy decision for source docker-image://localhost:5000/lab/base:min (linux/arm64): resolve missing fields [image.checksum]
0.010 policy decision for source docker-image://localhost:5000/lab/base:min (linux/arm64): DENY
ERROR: failed to build: failed to solve: localhost:5000/lab/base:min: failed to resolve source metadata for localhost:5000/lab/base:min: could not resolve image due to policy: source "docker-image://localhost:5000/lab/base:min" not allowed by policy: action DENY
```

The policy printed `checksum matches` and then refused the image, because `base:min` resolved to `2198033b…`. Trust a `print` only in lines after the last `resolve missing fields`.

`checksum` is the digest at the top of what the reference names. A reference by the arm64 image's own digest, `135df347…`, names the very image that `base:1.0` gives an arm64 build, but its `checksum` is that digest, not the index's:

```console runnable
$ docker buildx build --progress=plain --build-arg REF=localhost:5000/lab/base@sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902 . 2>&1 | grep -E 'Dockerfile.rego:|decision for source docker|^ERROR'
#1 0.004 Dockerfile.rego:9: canonical: localhost:5000/lab/base@sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902
#1 0.004 Dockerfile.rego:9: canonical: localhost:5000/lab/base@sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902
#1 0.004 policy decision for source docker-image://localhost:5000/lab/base@sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902 (linux/arm64): ALLOW
#1 0.012 Dockerfile.rego:9: canonical: localhost:5000/lab/base@sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902
#1 0.012 Dockerfile.rego:9: canonical: localhost:5000/lab/base@sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902
#1 0.012 policy decision for source docker-image://localhost:5000/lab/base@sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902 (linux/arm64): ALLOW
```

Only the `isCanonical` rule passed: `checksum` was `135df347…`, not the index digest the second rule expects. To pin by `checksum`, take the digest that `docker buildx imagetools inspect` prints on its `Digest:` line for the tag. When a reference has both a tag and a digest, the policy sees both:

```console runnable
$ docker buildx policy eval --print docker-image://localhost:5000/lab/base:1.0@sha256:3f16782a62b5f7d8fd4e31c469a5f04751dbf2481fe161d3bd75758e468e0375
INFO: unresolved fields: image.env, image.hasProvenance, image.labels, image.provenance, image.signatures, image.user, image.volumes, image.workingDir
{
  "image": {
    "ref": "localhost:5000/lab/base:1.0@sha256:3f16782a62b5f7d8fd4e31c469a5f04751dbf2481fe161d3bd75758e468e0375",
    "host": "localhost:5000",
    "repo": "localhost:5000/lab/base",
    "fullRepo": "localhost:5000/lab/base",
    "tag": "1.0",
    "platform": "linux/arm64",
    "os": "linux",
    "arch": "arm64",
    "isCanonical": true,
    "checksum": "sha256:3f16782a62b5f7d8fd4e31c469a5f04751dbf2481fe161d3bd75758e468e0375"
  }
}
```

`isCanonical` is true and `checksum` comes from the reference, so it is not in `unresolved fields`. The tag is only a label then: the registry is asked for the digest, and the tag is not checked against it. Here is `app:1.1` written with the digest of `app:1.0`:

```console runnable
$ crane digest localhost:5000/lab/app:1.0; crane digest localhost:5000/lab/app:1.1
sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902
sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3
$ docker buildx policy eval --print --fields image.labels docker-image://localhost:5000/lab/app:1.1@sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902 2>/dev/null | grep -E '"(ref|tag|checksum|org.opencontainers.image.version)"'
    "ref": "localhost:5000/lab/app:1.1@sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902",
    "tag": "1.1",
    "checksum": "sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902",
      "org.opencontainers.image.version": "1.0"
```

The input says `tag` `1.1`, while the image's own label says it is version `1.0`. A rule such as `isCanonical` plus `tag == "1.1"` would accept it. With a digest in the reference, check the digest, or the labels, never the tag.

### Platform: what the build asks for

The image validation guide says "the `os` and `arch` fields come from the image manifest, reflecting the actual image platform", and that "policies validate what Buildx resolves, not what you specify" (from the docs). The input reference says they come "from the image configuration" (from the docs). Neither is what happens: `sourceToInput` copies them from the platform the build asked for (from the source):

```go
// policy/validate.go in Buildx v0.37.1 (from the source)
inp.Image.Platform = platforms.Format(*platform)
inp.Image.OS = platform.OS
inp.Image.Architecture = platform.Architecture
inp.Image.Variant = platform.Variant
```

The lab's `amd64only:1.0` makes it visible. `imagetools inspect` shows a single amd64 manifest, and the policy input says arm64, the node's platform:

```console runnable
$ docker buildx imagetools inspect localhost:5000/lab/amd64only:1.0 | head -n 3
Name:      localhost:5000/lab/amd64only:1.0
MediaType: application/vnd.oci.image.manifest.v1+json
Digest:    sha256:09c4097c5b13aa734c755bad99d0638fd0372e5af40a1e170e6cd73c1a3227ae
$ docker buildx policy eval --print --fields image.checksum,image.labels docker-image://localhost:5000/lab/amd64only:1.0
{
  "image": {
    "ref": "localhost:5000/lab/amd64only:1.0",
    "host": "localhost:5000",
    "repo": "localhost:5000/lab/amd64only",
    "fullRepo": "localhost:5000/lab/amd64only",
    "tag": "1.0",
    "platform": "linux/arm64",
    "os": "linux",
    "arch": "arm64",
    "checksum": "sha256:09c4097c5b13aa734c755bad99d0638fd0372e5af40a1e170e6cd73c1a3227ae",
    "createdTime": "2026-09-30T15:11:55Z",
    "env": [
      "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
    ],
    "workingDir": "/"
  }
}
```

(`labels` is missing because that image has none: it is `FROM scratch`.) With the docs' platform rule, narrowed to amd64:

```console runnable
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local

allow if {
	input.image.os == "linux"
	input.image.arch in ["amd64"]
	print("platform", input.image.platform)
}

decision := {"allow": allow}
$ docker buildx build --progress=plain --build-arg REF=localhost:5000/lab/amd64only:1.0 . 2>&1 | grep -E 'Dockerfile.rego:|decision for source docker|^ERROR'
#1 0.006 policy decision for source docker-image://localhost:5000/lab/amd64only:1.0 (linux/arm64): DENY
 > loading policies Dockerfile.rego:
0.006 policy decision for source docker-image://localhost:5000/lab/amd64only:1.0 (linux/arm64): DENY
ERROR: failed to build: failed to solve: localhost:5000/lab/amd64only:1.0: failed to resolve source metadata for localhost:5000/lab/amd64only:1.0: could not resolve image due to policy: source "docker-image://localhost:5000/lab/amd64only:1.0" not allowed by policy: action DENY
$ docker buildx build --progress=plain --platform linux/amd64 --build-arg REF=localhost:5000/lab/amd64only:1.0 . 2>&1 | grep -E 'Dockerfile.rego:|decision for source docker|^ERROR'
#1 0.004 Dockerfile.rego:10: platform linux/amd64
#1 0.005 Dockerfile.rego:10: platform linux/amd64
#1 0.005 policy decision for source docker-image://localhost:5000/lab/amd64only:1.0 (linux/amd64): ALLOW
#1 0.012 Dockerfile.rego:10: platform linux/amd64
#1 0.013 Dockerfile.rego:10: platform linux/amd64
#1 0.013 policy decision for source docker-image://localhost:5000/lab/amd64only:1.0@sha256:09c4097c5b13aa734c755bad99d0638fd0372e5af40a1e170e6cd73c1a3227ae (linux/amd64): ALLOW
$ docker buildx build --progress=plain --platform linux/amd64 --build-arg REF=localhost:5000/lab/base:1.0 . 2>&1 | grep -E 'Dockerfile.rego:|decision for source docker|^ERROR'
#1 0.004 Dockerfile.rego:10: platform linux/amd64
#1 0.005 Dockerfile.rego:10: platform linux/amd64
#1 0.005 policy decision for source docker-image://localhost:5000/lab/base:1.0 (linux/amd64): ALLOW
ERROR: failed to build: failed to solve: localhost:5000/lab/base:1.0: failed to resolve source metadata for localhost:5000/lab/base:1.0: no match for platform in manifest: not found
```

- **An amd64-only image was refused** on an arm64 build: the input said arm64.
- **With `--platform linux/amd64`** the same image passed.
- **The arm64-only `base:1.0` passed the amd64 rule** with `--platform linux/amd64`, and then the build failed on its own: `no match for platform in manifest`.

So the platform fields tell you which platform is being built, not what the image contains. That is still useful: a rule can refuse builds for platforms you do not ship. `--platform linux/arm/v7` fills in the `variant` field, which the docs do not list:

```console runnable
$ docker buildx policy eval --print --platform linux/arm/v7 docker-image://alpine:3.22 2>/dev/null | grep -E '"(platform|os|arch|variant)"'
    "platform": "linux/arm/v7",
    "os": "linux",
    "arch": "arm",
    "variant": "v7"
```

For a multi-platform index, `checksum` stays the index digest whatever the platform, and a platform the index does not have fails before the policy decides:

```console runnable
$ docker buildx policy eval --print --fields image.checksum --platform linux/amd64 docker-image://localhost:5000/lab/multi:1.0 2>/dev/null | grep -E 'platform|arch|checksum'
    "platform": "linux/amd64",
    "arch": "amd64",
    "checksum": "sha256:575ff3bc4da21aa6371a910ec3385673517778dcca0c95a6a5ec8e3e5c85394b",
$ docker buildx policy eval --print --fields image.checksum --platform linux/arm64 docker-image://localhost:5000/lab/multi:1.0 2>/dev/null | grep -E 'platform|arch|checksum'
    "platform": "linux/arm64",
    "arch": "arm64",
    "checksum": "sha256:575ff3bc4da21aa6371a910ec3385673517778dcca0c95a6a5ec8e3e5c85394b",
$ docker buildx policy eval --print --fields image.checksum --platform linux/s390x docker-image://localhost:5000/lab/multi:1.0
ERROR: no match for platform in manifest: not found
$ docker buildx policy eval --print --fields image.checksum docker-image://localhost:5000/lab/missing:1.0
ERROR: localhost:5000/lab/missing:1.0: not found
```

A missing image is an error too, not a refusal: the fields cannot be resolved.

### Configuration: labels, environment, user, volumes

The docs check the official Go image by its working folder and environment, and images by their labels. This rule does the same for the lab's images, adds the user and the volume, and gives a message when it refuses:

```console runnable
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local

allow if {
	input.image.labels["org.opencontainers.image.vendor"] == "Lab Corp"
	input.image.labels["org.opencontainers.image.version"] != ""
	"APP_MODE=prod" in input.image.env
	input.image.workingDir == "/srv"
	input.image.user != ""
	not input.image.user in {"0", "root"}
	"/data" in input.image.volumes
}

deny_msg contains msg if {
	input.image
	not allow
	msg := sprintf("%s: not a Lab Corp image that runs as a user", [input.image.ref])
}

decision := {"allow": allow, "deny_msg": deny_msg}
$ docker buildx policy eval docker-image://localhost:5000/lab/base:1.0; echo "exit=$?"
exit=0
$ docker buildx policy eval docker-image://localhost:5000/lab/app:1.1; echo "exit=$?"
exit=0
$ docker buildx policy eval docker-image://alpine:3.22; echo "exit=$?"
ERROR: policy denied: docker.io/library/alpine:3.22: not a Lab Corp image that runs as a user
exit=1
$ docker buildx policy eval docker-image://localhost:5000/lab/multi:1.0; echo "exit=$?"
ERROR: policy denied: localhost:5000/lab/multi:1.0: not a Lab Corp image that runs as a user
exit=1
```

- **`labels["…"]`** reads one label. A missing key is undefined, so the rule simply does not match; no error.
- **`"APP_MODE=prod" in input.image.env`** looks for one exact `KEY=VALUE` string. For a key with any value, use `some e in input.image.env; startswith(e, "GOLANG_VERSION=")`, as the docs do.
- **`user`** is the image's `USER` as written, `1000` here. An image without `USER` has no `user` field and runs as root, so the rule first requires `user != ""` (undefined for alpine), then refuses `0` and `root`. A `USER 0:0` or `USER root:root` would get past this rule; a stricter one would split on `:`.
- **`volumes`** lists the image's `VOLUME` paths.

### Provenance: `hasProvenance`

The docs say `hasProvenance` is "true when the image has provenance or SBOM attestations"; the input reference says provenance attestations only. The lab's images settle it:

```console runnable
$ docker buildx policy eval --print --fields image.hasProvenance docker-image://localhost:5000/lab/base:1.0 2>&1 | grep -E 'hasProvenance|INFO'
    "hasProvenance": true
$ docker buildx policy eval --print --fields image.hasProvenance docker-image://localhost:5000/lab/base:min 2>&1 | grep -E 'hasProvenance|INFO'
    "hasProvenance": true
$ docker buildx policy eval --print --fields image.hasProvenance docker-image://localhost:5000/lab/base:sbom-only 2>&1 | grep -E 'hasProvenance|INFO'
    "hasProvenance": true
$ docker buildx policy eval --print --fields image.hasProvenance docker-image://localhost:5000/lab/multi:1.0 2>&1 | grep -E 'hasProvenance|INFO'
```

`sbom-only` has no provenance at all and still has `hasProvenance: true`. The source explains it: `hasProvenance` is true when the index has an attestation manifest, whatever is in it, or when a provenance was found (`ac.AttestationManifest != "" || inp.Image.Provenance != nil`, from the source). `multi:1.0` has none, and its line is missing rather than `false`. With the docs' rule:

```console runnable
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local

allow if input.image.hasProvenance

decision := {"allow": allow}
$ docker buildx policy eval docker-image://localhost:5000/lab/base:1.0; echo "exit=$?"
exit=0
$ docker buildx policy eval docker-image://localhost:5000/lab/base:min; echo "exit=$?"
exit=0
$ docker buildx policy eval docker-image://localhost:5000/lab/base:sbom-only; echo "exit=$?"
exit=0
$ docker buildx policy eval docker-image://localhost:5000/lab/multi:1.0; echo "exit=$?"
ERROR: policy denied
exit=1
$ docker buildx policy eval docker-image://alpine:3.22; echo "exit=$?"
exit=0
```

Docker Official Images such as alpine carry attestations, so they pass. So does `sbom-only`: to require an actual provenance, check `input.image.provenance`, below.

> [!WARNING]
> Reading `hasProvenance`, `provenance` or `signatures` for an image that is not an OCI index crashes BuildKit 0.33, and with the builder built into Docker Engine, the whole daemon. The lesson *Build policies* in this module warned about it for images pushed with `--provenance=false`. Here is what the build prints, for the single-manifest `app:1.0` and a policy that reads `hasProvenance`:

```console runnable
$ docker buildx imagetools inspect localhost:5000/lab/app:1.0 | head -n 3
Name:      localhost:5000/lab/app:1.0
MediaType: application/vnd.oci.image.manifest.v1+json
Digest:    sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902
$ docker buildx build --progress=plain . 2>&1 | tail -n 4
#2 DONE 0.0s

#3 resolve image config for docker-image://localhost:5000/lab/app:1.0
ERROR: failed to build: failed to receive status: rpc error: code = Unavailable desc = error reading from server: EOF
$ docker version --format '{{.Server.Version}}'
29.8.1
$ grep -A2 '^panic' /var/log/dockerd.log | tail -n 3
panic: runtime error: invalid memory address or nil pointer dereference
[signal SIGSEGV: segmentation violation code=0x1 addr=0x0 pc=0x213e6b8]
$ grep -E 'source.go:[0-9]+' /var/log/dockerd.log | tail -n 1
	/usr/src/moby/vendor/github.com/moby/buildkit/source/containerimage/source.go:294 +0x608
$ docker ps --format '{{.Names}} {{.Status}}'
reg Up 6 seconds
```

The client lost its connection (`error reading from server: EOF`) while resolving the image, the node's supervisor started a new daemon, and the log holds a `nil pointer dereference` at `source.go:294`. The registry container came back only because it had been given `--restart always`; any container without a restart policy stops with the daemon. The code shows the cause:

```go
// source/containerimage/source.go in BuildKit v0.33.0 (from the source)
if desc.MediaType != ocispecs.MediaTypeImageIndex {
	return nil, nil
}
// … and after the lookup:
ret.AttestationChain = res
if ret.Digest == "" {
	ret.Digest = res.Root
} else if ret.Digest != res.Root { // line 294: res is nil for anything but an OCI index
```

Anything that is not an OCI index returns nothing, and line 294 reads a field of that nothing. That includes a single manifest and, by the same test, a Docker manifest list (`application/vnd.docker.distribution.manifest.list.v2+json`), which older images on Docker Hub still use. Until BuildKit is fixed, such an image must never make Buildx fetch these fields. Buildx fetches only the fields that are still needed after a partial evaluation of the policy (`r.Partial` and `collectUnknowns(pq.Support, …)` in `validate.go`, from the source), so a condition on a known field, placed in the same rule body, keeps the fetch away. Here the attestation rule is limited to Docker Hub, and `app:1.0` is allowed by its digest:

```console runnable
$ cat Dockerfile Dockerfile.rego
FROM localhost:5000/lab/app:1.0
package docker

default allow := false

allow if input.local

# attestation rules only for Docker Hub images
allow if {
	input.image.host == "docker.io"
	input.image.hasProvenance
}

allow if {
	input.image.fullRepo == "localhost:5000/lab/app"
	input.image.checksum == "sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902"
}

decision := {"allow": allow}
$ grep -c '^panic' /var/log/dockerd.log
2
$ docker buildx build --progress=plain --policy log-level=debug . 2>&1 | grep -E 'collected unknowns|missing fields|decision for source docker|^ERROR'
#1 0.025 collected unknowns: [image.checksum]
#1 0.025 policy decision for source docker-image://localhost:5000/lab/app:1.0 (linux/arm64): resolve missing fields [image.checksum]
#1 0.044 policy decision for source docker-image://localhost:5000/lab/app:1.0 (linux/arm64): ALLOW
#1 0.064 policy decision for source docker-image://localhost:5000/lab/app:1.0@sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902 (linux/arm64): ALLOW
$ grep -c '^panic' /var/log/dockerd.log
2
```

Buildx collected only `image.checksum`: the body with `hasProvenance` was already false on `host`. A separate rule that allows the image does not help:

```console runnable
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local

allow if input.image.fullRepo == "localhost:5000/lab/app"

allow if input.image.hasProvenance

decision := {"allow": allow}
$ docker buildx build --progress=plain --policy log-level=debug . 2>&1 | grep -E 'collected unknowns|missing fields|decision for source docker|^ERROR'
#1 0.013 collected unknowns: [image.hasProvenance]
#1 0.013 policy decision for source docker-image://localhost:5000/lab/app:1.0 (linux/arm64): resolve missing fields [image.hasProvenance]
ERROR: failed to build: failed to receive status: rpc error: code = Unavailable desc = error reading from server: EOF
$ grep -c '^panic' /var/log/dockerd.log
3
$ docker ps --format '{{.Names}} {{.Status}}'
reg Up 6 seconds
```

The first `allow` rule is true for `lab/app` on its known fields, and Buildx still collected `image.hasProvenance` for the other rule, asked BuildKit for it, and the daemon crashed a third time. Put the guard inside every rule that reads `hasProvenance`, `provenance` or `signatures`, or make sure every image the build uses is an index with attestations (the default when you push with Buildx).

### Provenance: the `provenance` object

`provenance` is a summary of the SLSA provenance the attestation manifest holds (the lesson *Provenance attestations* in this module covers the document itself). `base:min` has the default, `mode=min`:

```console runnable
$ docker buildx policy eval --print --fields image.provenance docker-image://localhost:5000/lab/base:min
{
  "image": {
    "ref": "localhost:5000/lab/base:min",
    "host": "localhost:5000",
    "repo": "localhost:5000/lab/base",
    "fullRepo": "localhost:5000/lab/base",
    "tag": "min",
    "platform": "linux/arm64",
    "os": "linux",
    "arch": "arm64",
    "checksum": "sha256:2198033befb625c5e9349587145b01af8f28fa6f479301ed5cee4d223e841fba",
    "hasProvenance": true,
    "provenance": {
      "predicateType": "https://slsa.dev/provenance/v1",
      "buildType": "https://github.com/moby/buildkit/blob/master/docs/attestations/slsa-definitions.md",
      "invocationID": "z8wy1lo3w42awy21ydxju4vgd",
      "startedOn": "2026-09-30T15:11:54Z",
      "finishedOn": "2026-09-30T15:11:54Z",
      "configSource": {
        "path": "Dockerfile"
      },
      "frontend": "dockerfile.v0",
      "reproducible": false,
      "hermetic": false,
      "completeness": {
        "parameters": false,
        "materials": false
      },
      "materials": [
        {
          "image": {
            "ref": "docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8",
            "host": "docker.io",
            "repo": "alpine",
            "fullRepo": "docker.io/library/alpine",
            "tag": "3.22",
            "platform": "linux/arm64",
            "os": "linux",
            "arch": "arm64",
            "isCanonical": true,
            "checksum": "sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8"
          }
        }
      ]
    }
  }
}
```

- **`predicateType`** is SLSA v1; Buildx also reads SLSA v0.2 provenance (from the source).
- **`buildType`, `frontend` and `configSource.path`** say it was a Dockerfile build of the file `Dockerfile`. A build from a Git context adds `configSource.uri` and `digest`.
- **`invocationID`, `startedOn` and `finishedOn`** identify the build run.
- **`reproducible` and `hermetic`** are BuildKit's own claims, `false` for an ordinary build.
- **`completeness.parameters` is `false`**: `mode=min` leaves the build arguments out.
- **`materials`** are the images the build used. Each one is an input of its own, in the same shape as `input.image`: alpine, by the digest that was pulled.

`base:1.0` was built with `mode=max` and an SBOM:

```console runnable
$ docker buildx policy eval --print --fields image.provenance docker-image://localhost:5000/lab/base:1.0
{
  "image": {
    "ref": "localhost:5000/lab/base:1.0",
    "host": "localhost:5000",
    "repo": "localhost:5000/lab/base",
    "fullRepo": "localhost:5000/lab/base",
    "tag": "1.0",
    "platform": "linux/arm64",
    "os": "linux",
    "arch": "arm64",
    "checksum": "sha256:3f16782a62b5f7d8fd4e31c469a5f04751dbf2481fe161d3bd75758e468e0375",
    "hasProvenance": true,
    "provenance": {
      "predicateType": "https://slsa.dev/provenance/v1",
      "buildType": "https://github.com/moby/buildkit/blob/master/docs/attestations/slsa-definitions.md",
      "invocationID": "sr8qw5081cs5sjuq67zitecqo",
      "startedOn": "2026-09-30T15:11:52Z",
      "finishedOn": "2026-09-30T15:11:54Z",
      "configSource": {
        "path": "Dockerfile"
      },
      "frontend": "dockerfile.v0",
      "buildArgs": {
        "VERSION": "1.0"
      },
      "rawArgs": {
        "build-arg:VERSION": "1.0"
      },
      "reproducible": false,
      "hermetic": false,
      "completeness": {
        "parameters": true,
        "materials": false
      },
      "materials": [
        {
          "image": {
            "ref": "docker.io/docker/buildkit-syft-scanner:stable-1@sha256:ae4f3b554449e7e25548e7d8ccc029d17357348e30c6e3df01b92bc93654d6a9",
            "host": "docker.io",
            "repo": "docker/buildkit-syft-scanner",
            "fullRepo": "docker.io/docker/buildkit-syft-scanner",
            "tag": "stable-1",
            "platform": "linux/arm64",
            "os": "linux",
            "arch": "arm64",
            "isCanonical": true,
            "checksum": "sha256:ae4f3b554449e7e25548e7d8ccc029d17357348e30c6e3df01b92bc93654d6a9"
          }
        },
        {
          "image": {
            "ref": "docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8",
            "host": "docker.io",
            "repo": "alpine",
            "fullRepo": "docker.io/library/alpine",
            "tag": "3.22",
            "platform": "linux/arm64",
            "os": "linux",
            "arch": "arm64",
            "isCanonical": true,
            "checksum": "sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8"
          }
        }
      ]
    }
  }
}
```

`buildArgs` has `VERSION` (`rawArgs` has the same with the `build-arg:` prefix BuildKit uses), `completeness.parameters` is `true`, and there is a second material: `docker/buildkit-syft-scanner`, the image BuildKit ran to make the SBOM. An image with only an SBOM has no `provenance`:

```console runnable
$ docker buildx policy eval --print --fields image.provenance docker-image://localhost:5000/lab/base:sbom-only 2>&1 | tail -n 3
    "hasProvenance": true
  }
}
```

A rule can now require that the build argument matches the version label, and that every material was pulled by digest:

```console runnable
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local

allow if {
	p := input.image.provenance
	p.buildArgs.VERSION == input.image.labels["org.opencontainers.image.version"]
	every m in p.materials {
		m.image.isCanonical
	}
}

decision := {"allow": allow}
$ docker buildx policy eval docker-image://localhost:5000/lab/base:1.0; echo "exit=$?"
exit=0
$ docker buildx policy eval docker-image://localhost:5000/lab/base:min; echo "exit=$?"
ERROR: policy denied
exit=1
$ docker buildx policy eval docker-image://localhost:5000/lab/base:sbom-only; echo "exit=$?"
ERROR: policy denied
exit=1
```

`every m in p.materials { … }` holds when the body holds for each material. `base:min` fails the first line, since `mode=min` records no `buildArgs`, and `sbom-only` has no `provenance`. A rule on build arguments therefore needs images built with `mode=max`.

### The materials' own fields

Each material is an image input, but only the fields in the provenance are filled in. `--fields` can resolve one material's fields, with its index, and not a whole list:

```console runnable
$ docker buildx policy eval --print --fields image.provenance.materials docker-image://localhost:5000/lab/base:1.0 2>&1 | head -n 3
WARNING: invalid fields: image.provenance.materials
INFO: unresolved fields: image.provenance
{
$ docker buildx policy eval --print --fields 'image.provenance.materials[1].image.hasProvenance' docker-image://localhost:5000/lab/base:1.0 2>&1 | grep -E '"(ref|hasProvenance)"'
    "ref": "localhost:5000/lab/base:1.0",
    "hasProvenance": true,
            "ref": "docker.io/docker/buildkit-syft-scanner:stable-1@sha256:ae4f3b554449e7e25548e7d8ccc029d17357348e30c6e3df01b92bc93654d6a9",
            "ref": "docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8",
            "hasProvenance": true
```

Material 1, alpine, now has `hasProvenance`. In a build it depends on how the rule is written. Buildx finds the fields a policy needs by walking the references to `input` in its source (`collectUnknowns` in `validate.go`, from the source). Through a variable, `some m in …materials; m.image.hasProvenance`, it sees `input.image.provenance` but not the material's field:

```console runnable
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local

# the image and the image it was built from both carry provenance
allow if {
	input.image.hasProvenance
	some m in input.image.provenance.materials
	m.image.fullRepo == "docker.io/library/alpine"
	m.image.hasProvenance
}

decision := {"allow": allow}
$ docker buildx build --progress=plain --policy log-level=debug . 2>&1 | grep -E 'collected unknowns|missing fields|decision for source docker'
#1 0.009 collected unknowns: [image.hasProvenance image.provenance]
#1 0.009 policy decision for source docker-image://localhost:5000/lab/base:1.0 (linux/arm64): resolve missing fields [image.hasProvenance image.provenance]
#1 0.015 policy decision for source docker-image://localhost:5000/lab/base:1.0 (linux/arm64): DENY
0.015 policy decision for source docker-image://localhost:5000/lab/base:1.0 (linux/arm64): DENY
```

The material's `hasProvenance` was never fetched, so `m.image.hasProvenance` stayed undefined and the build was refused, although alpine has provenance. Written with a fixed index, the same check works:

```console runnable
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local

allow if {
	input.image.provenance.materials[1].image.fullRepo == "docker.io/library/alpine"
	input.image.provenance.materials[1].image.hasProvenance
}

decision := {"allow": allow}
$ docker buildx build --progress=plain --policy log-level=debug . 2>&1 | grep -E 'collected unknowns|missing fields|decision for source docker'
#1 0.011 collected unknowns: [image.provenance]
#1 0.011 policy decision for source docker-image://localhost:5000/lab/base:1.0 (linux/arm64): resolve missing fields [image.provenance]
#1 0.018 collected unknowns: [image.hasProvenance]
#1 0.025 policy decision for source docker-image://localhost:5000/lab/base:1.0 (linux/arm64): ALLOW
#1 0.039 collected unknowns: [image.provenance]
#1 0.039 policy decision for source docker-image://localhost:5000/lab/base:1.0@sha256:3f16782a62b5f7d8fd4e31c469a5f04751dbf2481fe161d3bd75758e468e0375 (linux/arm64): resolve missing fields [image.provenance]
#1 0.047 collected unknowns: [image.hasProvenance]
#1 0.053 policy decision for source docker-image://localhost:5000/lab/base:1.0@sha256:3f16782a62b5f7d8fd4e31c469a5f04751dbf2481fe161d3bd75758e468e0375 (linux/arm64): ALLOW
```

After fetching `image.provenance`, Buildx collected `image.hasProvenance` for the material and allowed both checks. A fixed index depends on the order in the provenance, which is the order BuildKit recorded; use it only for images you build yourself, and check `fullRepo` at the same index, as this rule does.

### Signatures

`signatures` is empty for every image in this lab, and the output has no such field:

```console runnable
$ docker buildx policy eval --print --fields image.signatures docker-image://localhost:5000/lab/base:1.0 2>&1 | tail -n 4
    "checksum": "sha256:3f16782a62b5f7d8fd4e31c469a5f04751dbf2481fe161d3bd75758e468e0375",
    "hasProvenance": true
  }
}
```

`parseSignatures` in `policy/signatures.go` explains what it takes (from the source):

- **An OCI index with an attestation manifest**, and a **signature manifest** that refers to that attestation manifest through the registry's referrers. Images signed the older cosign way, with a `sha256-….sig` tag, have none.
- **Verification** with Docker's policy helpers against Sigstore's public trust root, which Buildx downloads into `~/.docker/buildx/policy/tuf` the first time an image has a signature manifest.
- **One signature at most**: the list has a single entry for the verified signature.

Each entry has the fields the docs list (`kind`, `type`, `timestamps`, `dockerReference`, `isDHI`, `signer`). The source adds what they leave out:

- **`kind`** is one of `docker-github-builder` (built and signed by Docker's GitHub Actions builder), `docker-hardened-image`, `self-signed-github-repo`, `self-signed` and `untrusted`.
- **`type`** is `bundle-v0.3` (a Sigstore bundle) or `simplesigning-v1`.
- **`signer`** has three more fields than the docs: `sourceRepositoryOwnerIdentifier`, `buildConfigDigest` and `sourceRepositoryVisibilityAtSigning`.

Buildx also ships Rego helpers for the common case, which the docs do not mention. They are compiled into every policy (from the source, `policy/builtins.rego`):

```rego
docker_github_builder(image, repo) if {
	image.hasProvenance
	some sig in image.signatures
	docker_github_builder_signature(sig, repo)
}

docker_github_builder_tag(image, repo, tag) if {
	docker_github_builder(image, repo)
	some sig in image.signatures
	sig.signer.sourceRepositoryRef == sprintf("refs/tags/%s", [tag])
}

docker_github_builder_signature(sig, repo) if {
	sig.kind == "docker-github-builder"
	sig.type == "bundle-v0.3"
	sig.signer.certificateIssuer == "CN=sigstore-intermediate,O=sigstore.dev"
	sig.signer.issuer == "https://token.actions.githubusercontent.com"
	sig.signer.sourceRepositoryURI == sprintf("https://github.com/%s", [repo])
	sig.signer.runnerEnvironment == "github-hosted"
	count(sig.timestamps) > 0
}
```

`allow if docker_github_builder(input.image, "myorg/app")` does what the docs' *Verify GitHub Actions signatures* example writes by hand, and adds the `kind`, `type` and timestamp checks. Buildx's own default policy, from the previous lesson, uses `docker_github_builder_tag` for Docker's images.

## Replacing an image: `pin_image`

`pin_image(input.image, digest)` does not check anything: it tells BuildKit to use a different digest of the same repository. Here, a Dockerfile that asks for `app:1.0` gets `app:1.1`:

```console runnable
$ cat Dockerfile Dockerfile.rego
FROM localhost:5000/lab/app:1.0
RUN cat /srv/version
package docker

default allow := false

allow if input.local

app_1_1 := "sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3"

allow if {
	input.image.fullRepo == "localhost:5000/lab/app"
	input.image.tag == "1.0"
	pin_image(input.image, app_1_1)
}

decision := {"allow": allow}
$ docker buildx build --progress=plain -t pinned:test . 2>&1 | grep -E 'policy decision for source docker|^#[0-9]+ \[|^#[0-9]+ [0-9.]+ 1\.[0-9]$|^ERROR'
#2 [internal] load build definition from Dockerfile
#3 [internal] load metadata for localhost:5000/lab/app:1.0
#4 [internal] load .dockerignore
#5 [1/2] FROM localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3
#1 0.013 policy decision for source docker-image://localhost:5000/lab/app:1.0 (linux/arm64): convert to docker-image://localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3
#1 0.014 policy decision for source docker-image://localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3 (linux/arm64): ALLOW
#1 0.036 policy decision for source docker-image://localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3 (linux/arm64): ALLOW
#6 [2/2] RUN cat /srv/version
#6 0.094 1.1
$ docker run --rm pinned:test cat /srv/version
1.1
```

- **`convert to`** is a third kind of decision, besides ALLOW and DENY. When the rule allows and `pin_image` was called with another digest, Buildx answers with the same reference plus `@sha256:32bd63e4…` (from the source: `addPinToImage` keeps the name and the tag and replaces the digest).
- **The new reference is checked again.** `tag` is still `1.0` and `checksum` now equals the pin, so `pin_image` returns true without pinning, and the rule allows it.
- **The build log itself** shows `FROM localhost:5000/lab/app:1.0@sha256:32bd63e4…`, and the `RUN` step printed `1.1`.

`docker buildx policy eval` does not show the replacement: it exits 0, and `--print` shows the input before any pin:

```console runnable
$ docker buildx policy eval docker-image://localhost:5000/lab/app:1.0; echo "exit=$?"
exit=0
$ docker buildx policy eval --print docker-image://localhost:5000/lab/app:1.0 2>&1 | grep -E 'ref|checksum|INFO'
INFO: unresolved fields: image.checksum, image.env, image.hasProvenance, image.labels, image.provenance, image.signatures, image.user, image.volumes, image.workingDir
    "ref": "localhost:5000/lab/app:1.0",
```

A pin also replaces a digest the Dockerfile wrote itself:

```console runnable
$ cat Dockerfile
FROM localhost:5000/lab/app:1.0@sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902
RUN cat /srv/version
$ docker buildx build --progress=plain . 2>&1 | grep -E 'policy decision for source docker|^#[0-9]+ \[|^#[0-9]+ [0-9.]+ 1\.[0-9]$|^ERROR'
#1 0.005 policy decision for source docker-image://localhost:5000/lab/app:1.0@sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902 (linux/arm64): convert to docker-image://localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3
#1 0.006 policy decision for source docker-image://localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3 (linux/arm64): ALLOW
#1 0.013 policy decision for source docker-image://localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3 (linux/arm64): ALLOW
#2 [internal] load build definition from Dockerfile
#3 [internal] load metadata for localhost:5000/lab/app:1.0@sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902
#4 [internal] load .dockerignore
#5 [1/2] FROM localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3
#6 [2/2] RUN cat /srv/version
```

The Dockerfile pinned `135df347…` (version 1.0), and the build used `32bd63e4…`: `load metadata` names the Dockerfile's reference, `FROM` the policy's. The `RUN` step printed nothing this time because it came from the cache of the previous build, which ran it on the same image. A policy with `pin_image` has the last word over the Dockerfile, so keep such rules narrow.

### The docs' replacement map

The docs' second `pin_image` example, on the built-in functions page, upgrades old digests to patched ones with a map (`replace_map`, from old version to new) and a table of digests. The same rule, with the lab's two versions:

```console runnable
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local

replace_map := {"1.0": "1.1"}

app_digests := {
	"1.0": "sha256:135df347659282c64e6549c0a01d880a58ef2bc9615079651aaffe2bd6b5a902",
	"1.1": "sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3",
}

allow if {
	input.image.fullRepo == "localhost:5000/lab/app"
	some old_version, new_version in replace_map
	input.image.checksum == app_digests[old_version]
	print("Replacing", old_version, "with", new_version)
	pin_image(input.image, app_digests[new_version])
}

decision := {"allow": allow}
$ docker buildx build --progress=plain . 2>&1 | grep -E 'Dockerfile.rego:|policy decision for source docker|^#[0-9]+ \[|^#[0-9]+ [0-9.]+ 1\.[0-9]$|^ERROR'
#1 0.004 Dockerfile.rego:18: Replacing 1.0 with 1.1
#1 0.004 policy decision for source docker-image://localhost:5000/lab/app:1.0 (linux/arm64): resolve missing fields [image.checksum]
#1 0.009 Dockerfile.rego:18: Replacing 1.0 with 1.1
#1 0.010 Dockerfile.rego:18: Replacing 1.0 with 1.1
#1 0.011 policy decision for source docker-image://localhost:5000/lab/app:1.0 (linux/arm64): convert to docker-image://localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3
#1 0.012 policy decision for source docker-image://localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3 (linux/arm64): DENY
#2 [internal] load build definition from Dockerfile
 > loading policies Dockerfile.rego:
0.004 Dockerfile.rego:18: Replacing 1.0 with 1.1
0.004 policy decision for source docker-image://localhost:5000/lab/app:1.0 (linux/arm64): resolve missing fields [image.checksum]
0.009 Dockerfile.rego:18: Replacing 1.0 with 1.1
0.010 Dockerfile.rego:18: Replacing 1.0 with 1.1
0.011 policy decision for source docker-image://localhost:5000/lab/app:1.0 (linux/arm64): convert to docker-image://localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3
0.012 policy decision for source docker-image://localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3 (linux/arm64): DENY
ERROR: failed to build: failed to solve: localhost:5000/lab/app:1.0: failed to resolve source metadata for localhost:5000/lab/app:1.0: could not resolve image due to policy: source "docker-image://localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3" not allowed by policy: action DENY
```

The pin worked, `convert to …@sha256:32bd63e4…`, and the check of the new reference was refused. The only rule requires `checksum` to be an *old* digest, and the new one is not. The docs' example has the same gap, so as written it fails every build it upgrades. Allow the patched digests as well:

```console runnable
$ tail -n 5 Dockerfile.rego
# the patched digest itself
allow if {
	input.image.fullRepo == "localhost:5000/lab/app"
	input.image.checksum in {d | some v, d in app_digests; not v in object.keys(replace_map)}
}
$ docker buildx build --progress=plain . 2>&1 | grep -E 'Dockerfile.rego:|policy decision for source docker|^#[0-9]+ \[|^#[0-9]+ [0-9.]+ 1\.[0-9]$|^ERROR'
#1 0.018 Dockerfile.rego:18: Replacing 1.0 with 1.1
#1 0.018 policy decision for source docker-image://localhost:5000/lab/app:1.0 (linux/arm64): resolve missing fields [image.checksum]
#1 0.022 Dockerfile.rego:18: Replacing 1.0 with 1.1
#1 0.023 Dockerfile.rego:18: Replacing 1.0 with 1.1
#1 0.023 policy decision for source docker-image://localhost:5000/lab/app:1.0 (linux/arm64): convert to docker-image://localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3
#1 0.025 policy decision for source docker-image://localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3 (linux/arm64): ALLOW
#1 0.032 policy decision for source docker-image://localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3 (linux/arm64): ALLOW
#2 [internal] load build definition from Dockerfile
#3 [internal] load metadata for localhost:5000/lab/app:1.0
#4 [internal] load .dockerignore
#5 [1/2] FROM localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3
#6 [2/2] RUN cat /srv/version
```

The set comprehension collects the digests whose version is not a key of `replace_map`, the versions that are not replaced: here only `1.1`. The new rule allows `app:1.1` whether a pin or a Dockerfile asked for it, and a digest of the repository that is in neither table is still refused.

### When a pin goes wrong

A digest that is not a digest, or a first argument that is not `input.image`, makes `pin_image` fail. Buildx returns errors for both (`invalid digest` and `first argument is not the same as input image`, from the source), but the policy evaluation does not report errors from functions: the call becomes undefined, the rule does not match, and the image is refused with nothing in the log, even at debug level:

```console runnable
$ sed -n '7,10p' Dockerfile.rego
allow if {
	input.image.fullRepo == "localhost:5000/lab/app"
	pin_image(input.image, "sha256:1234")
}
$ docker buildx build --progress=plain . 2>&1 | grep -E 'policy decision for source docker|^#[0-9]+ \[|^#[0-9]+ [0-9.]+ 1\.[0-9]$|^ERROR'
#1 0.005 policy decision for source docker-image://localhost:5000/lab/app:1.0 (linux/arm64): DENY
#2 [internal] load build definition from Dockerfile
0.005 policy decision for source docker-image://localhost:5000/lab/app:1.0 (linux/arm64): DENY
ERROR: failed to build: failed to solve: localhost:5000/lab/app:1.0: failed to resolve source metadata for localhost:5000/lab/app:1.0: could not resolve image due to policy: source "docker-image://localhost:5000/lab/app:1.0" not allowed by policy: action DENY
$ docker buildx build --progress=plain --policy log-level=debug . 2>&1 | grep -iE 'pin_image|invalid' | head -n 3
$ sed -n '7,10p' Dockerfile.rego
allow if {
	input.image.fullRepo == "localhost:5000/lab/app"
	pin_image({"ref": input.image.ref}, "sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3")
}
$ docker buildx build --progress=plain . 2>&1 | grep -E 'policy decision for source docker|^#[0-9]+ \[|^#[0-9]+ [0-9.]+ 1\.[0-9]$|^ERROR'
#1 0.005 policy decision for source docker-image://localhost:5000/lab/app:1.0 (linux/arm64): DENY
#2 [internal] load build definition from Dockerfile
0.005 policy decision for source docker-image://localhost:5000/lab/app:1.0 (linux/arm64): DENY
ERROR: failed to build: failed to solve: localhost:5000/lab/app:1.0: failed to resolve source metadata for localhost:5000/lab/app:1.0: could not resolve image due to policy: source "docker-image://localhost:5000/lab/app:1.0" not allowed by policy: action DENY
```

Two rules that both match with different pins do not fail either:

```console runnable
$ sed -n '7,15p' Dockerfile.rego
allow if {
	input.image.fullRepo == "localhost:5000/lab/app"
	pin_image(input.image, "sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3")
}

allow if {
	input.image.tag == "1.0"
	pin_image(input.image, "sha256:0000000000000000000000000000000000000000000000000000000000000000")
}
$ docker buildx build --progress=plain . 2>&1 | grep -E 'policy decision for source docker|^#[0-9]+ \[|^#[0-9]+ [0-9.]+ 1\.[0-9]$|^ERROR'
#1 0.005 policy decision for source docker-image://localhost:5000/lab/app:1.0 (linux/arm64): convert to docker-image://localhost:5000/lab/app:1.0@sha256:0000000000000000000000000000000000000000000000000000000000000000
#1 0.006 policy decision for source docker-image://localhost:5000/lab/app:1.0@sha256:0000000000000000000000000000000000000000000000000000000000000000 (linux/arm64): ALLOW
#2 [internal] load build definition from Dockerfile
#3 [internal] load metadata for localhost:5000/lab/app:1.0
ERROR: failed to build: failed to solve: localhost:5000/lab/app:1.0: failed to resolve source metadata for localhost:5000/lab/app:1.0: localhost:5000/lab/app:1.0@sha256:0000000000000000000000000000000000000000000000000000000000000000: not found
$ sed -n '7,15p' Dockerfile.rego
allow if {
	input.image.tag == "1.0"
	pin_image(input.image, "sha256:0000000000000000000000000000000000000000000000000000000000000000")
}

allow if {
	input.image.fullRepo == "localhost:5000/lab/app"
	pin_image(input.image, "sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3")
}
$ docker buildx build --progress=plain . 2>&1 | grep -E 'policy decision for source docker|^ERROR'
#1 0.005 policy decision for source docker-image://localhost:5000/lab/app:1.0 (linux/arm64): convert to docker-image://localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3
#1 0.007 policy decision for source docker-image://localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3 (linux/arm64): ALLOW
#1 0.014 policy decision for source docker-image://localhost:5000/lab/app:1.0@sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3 (linux/arm64): ALLOW
```

Only one of the two calls ran, so there was only one pin. OPA stops evaluating `allow` once one body has proved it true, and in both orders here the body it proved first was the one written last. Nothing documents that order, so do not rely on it. The error the source has for two pins, `multiple image pins`, appears only when one evaluation calls `pin_image` with two different digests, as two calls in one body do:

```console runnable
$ sed -n '7,11p' Dockerfile.rego
allow if {
	input.image.fullRepo == "localhost:5000/lab/app"
	pin_image(input.image, "sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3")
	pin_image(input.image, "sha256:0000000000000000000000000000000000000000000000000000000000000000")
}
$ docker buildx build --progress=plain . 2>&1 | grep -E 'policy decision for source docker|^ERROR'
ERROR: failed to build: failed to solve: multiple image pins set to docker-image://localhost:5000/lab/app:1.0 (linux/arm64): map[sha256:0000000000000000000000000000000000000000000000000000000000000000:{} sha256:32bd63e47991b9145ee9b044485c4348499f19f203f79e6b5d083405cd1c99a3:{}]
```

A digest that is well formed but not in the repository passes the policy, since the policy does not look it up, and fails when BuildKit resolves it. So does a digest from another repository, here `base:1.0`'s:

```console runnable
$ sed -n '7,10p' Dockerfile.rego
allow if {
	input.image.fullRepo == "localhost:5000/lab/app"
	pin_image(input.image, "sha256:0000000000000000000000000000000000000000000000000000000000000000")
}
$ docker buildx build --progress=plain . 2>&1 | grep -E 'policy decision for source docker|^#[0-9]+ \[|^#[0-9]+ [0-9.]+ 1\.[0-9]$|^ERROR'
#1 0.005 policy decision for source docker-image://localhost:5000/lab/app:1.0 (linux/arm64): convert to docker-image://localhost:5000/lab/app:1.0@sha256:0000000000000000000000000000000000000000000000000000000000000000
#1 0.006 policy decision for source docker-image://localhost:5000/lab/app:1.0@sha256:0000000000000000000000000000000000000000000000000000000000000000 (linux/arm64): ALLOW
#2 [internal] load build definition from Dockerfile
#3 [internal] load metadata for localhost:5000/lab/app:1.0
ERROR: failed to build: failed to solve: localhost:5000/lab/app:1.0: failed to resolve source metadata for localhost:5000/lab/app:1.0: localhost:5000/lab/app:1.0@sha256:0000000000000000000000000000000000000000000000000000000000000000: not found
$ sed -n '7,10p' Dockerfile.rego
allow if {
	input.image.fullRepo == "localhost:5000/lab/app"
	pin_image(input.image, "sha256:3f16782a62b5f7d8fd4e31c469a5f04751dbf2481fe161d3bd75758e468e0375")
}
$ docker buildx build --progress=plain . 2>&1 | grep -E 'policy decision for source docker|^#[0-9]+ \[|^#[0-9]+ [0-9.]+ 1\.[0-9]$|^ERROR'
#1 0.004 policy decision for source docker-image://localhost:5000/lab/app:1.0 (linux/arm64): convert to docker-image://localhost:5000/lab/app:1.0@sha256:3f16782a62b5f7d8fd4e31c469a5f04751dbf2481fe161d3bd75758e468e0375
#1 0.006 policy decision for source docker-image://localhost:5000/lab/app:1.0@sha256:3f16782a62b5f7d8fd4e31c469a5f04751dbf2481fe161d3bd75758e468e0375 (linux/arm64): ALLOW
#2 [internal] load build definition from Dockerfile
#3 [internal] load metadata for localhost:5000/lab/app:1.0
ERROR: failed to build: failed to solve: localhost:5000/lab/app:1.0: failed to resolve source metadata for localhost:5000/lab/app:1.0: localhost:5000/lab/app:1.0@sha256:3f16782a62b5f7d8fd4e31c469a5f04751dbf2481fe161d3bd75758e468e0375: not found
```

The check of the converted reference allowed it, and the build failed when it looked the digest up in `lab/app`: a digest belongs to one repository.

Write pin rules so that at most one of them can match an image.

## Git inputs

`ADD` with a Git URL, and a build context that is a Git URL, are Git inputs. The lab's repository has these references:

```console runnable
$ git ls-remote git://localhost/lib.git
72b39c9ab2ffab487a4bfac9d45dfadf2631e841	HEAD
379df639601f567d3523f9edbaf97cf7ed5bd00d	refs/heads/dev
72b39c9ab2ffab487a4bfac9d45dfadf2631e841	refs/heads/main
fc8a870c092e44346d1e5e217af46c5d43aa92a2	refs/tags/v1.0.0
4c567e0b79849f232d7fe253ac7cc840457914ef	refs/tags/v1.0.1
fc8a870c092e44346d1e5e217af46c5d43aa92a2	refs/tags/v1.0.1^{}
683d88505a4a3ad0fbde8b7a469c0926d2e67198	refs/tags/v1.1.0
98e82c9b16324363a691b55c65b690735703829b	refs/tags/v1.1.0^{}
f002a7ad86bf4f3e94ea5124c7733401b446c2a2	refs/tags/v1.1.0-other
98e82c9b16324363a691b55c65b690735703829b	refs/tags/v1.1.0-other^{}
1ab9bb249d1e7698c2085ea8cd38accbab17e950	refs/tags/v1.2.0
72b39c9ab2ffab487a4bfac9d45dfadf2631e841	refs/tags/v1.2.0^{}
379df639601f567d3523f9edbaf97cf7ed5bd00d	refs/tags/v2.0.0-rc1
$ git --git-dir=/home/learner/lab/srv/git/lib.git log --all --format='%h %an <%ae> %s%d'
379df63 Lab Maintainer <maintainer@lab.test> work in progress (tag: v2.0.0-rc1, dev)
72b39c9 Lab Maintainer <maintainer@lab.test> sign with ssh (HEAD -> main, tag: v1.2.0)
98e82c9 Lab Maintainer <maintainer@lab.test> greet in app.txt (tag: v1.1.0-other, tag: v1.1.0)
fc8a870 Lab Maintainer <maintainer@lab.test> first release (tag: v1.0.1, tag: v1.0.0)
```

- **`v1.0.0`** is a lightweight tag: the ref points straight at the commit `fc8a870`.
- **`v1.0.1`** is an annotated tag on the same commit. `4c567e0` is the tag object; `^{}` shows the commit it points to.
- **`v1.1.0`** is an annotated tag signed with the maintainer's GPG key, on commit `98e82c9`, which is signed with the same key and has a `Signed-off-by` line.
- **`v1.1.0-other`** is the same commit, tagged and signed by another key.
- **`v1.2.0`** is a tag signed with an SSH key, on the SSH-signed commit `72b39c9`, which `main` points to.
- **`dev`** and **`v2.0.0-rc1`** point at an unsigned commit.

The signed references were made with the usual Git commands, with GnuPG keys that have no passphrase and an SSH key made with `ssh-keygen -t ed25519`:

```bash runnable
gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key "Lab Maintainer <maintainer@lab.test>" ed25519 sign never
git config user.signingkey maintainer@lab.test
git commit -S -s -m "greet in app.txt"            # -S signs the commit, -s adds Signed-off-by
git tag -s v1.1.0 -m "release 1.1.0"              # a signed annotated tag
git tag -s -u other@lab.test v1.1.0-other -m "…"  # -u picks another key
git -c gpg.format=ssh -c user.signingkey=keys/ssh_signing.pub commit -S -m "sign with ssh"
gpg --armor --export maintainer@lab.test > keys/maintainer.asc   # the public key a policy reads
```

A tag object is a small text file, which `git cat-file -p` prints:

```console runnable
$ git --git-dir=/home/learner/lab/srv/git/lib.git cat-file -p v1.0.1
object fc8a870c092e44346d1e5e217af46c5d43aa92a2
type commit
tag v1.0.1
tagger Lab Maintainer <maintainer@lab.test> 1788256800 +0000

release 1.0.1
```

### What a Git source looks like

A policy that reads the tag object makes Buildx fetch everything. The debug log shows both passes:

```console runnable
$ cat Dockerfile Dockerfile.rego
FROM scratch
ADD git://localhost/lib.git#v1.1.0 /src
package docker

default allow := false

allow if input.local

allow if input.git.tag.tagger.email == "maintainer@lab.test"

decision := {"allow": allow}
$ docker buildx build --progress=plain --policy log-level=debug . 2>&1 | sed -n '/checking policy for source git/,$p' | sed -n '1,/policy decision for source git.*ALLOW/p'
#1 0.016 checking policy for source git://localhost/lib.git#v1.1.0
#1 0.016 policy input: {
#1 0.016   "env": {
#1 0.016     "filename": "Dockerfile",
#1 0.016     "depth": 0
#1 0.016   },
#1 0.016   "git": {
#1 0.016     "schema": "git",
#1 0.016     "host": "localhost",
#1 0.016     "remote": "git://localhost/lib.git",
#1 0.016     "fullURL": "git://localhost/lib.git"
#1 0.016   }
#1 0.016 }
#1 0.016 unknowns for policy evaluation: [git.tagName git.branch git.ref git.checksum git.isAnnotatedTag git.commitChecksum git.isSHA256 git.tag git.commit]
#1 0.017 collected unknowns: [git.tag]
#1 0.017 policy decision for source git://localhost/lib.git#v1.1.0: resolve missing fields [git.tag]
#1 0.266 checking policy for source git://localhost/lib.git#v1.1.0
#1 0.266 policy input: {
#1 0.266   "env": {
#1 0.266     "filename": "Dockerfile",
#1 0.266     "depth": 0
#1 0.266   },
#1 0.266   "git": {
#1 0.266     "schema": "git",
#1 0.266     "host": "localhost",
#1 0.266     "remote": "git://localhost/lib.git",
#1 0.266     "fullURL": "git://localhost/lib.git",
#1 0.266     "tagName": "v1.1.0",
#1 0.266     "ref": "refs/tags/v1.1.0",
#1 0.266     "checksum": "683d88505a4a3ad0fbde8b7a469c0926d2e67198",
#1 0.266     "commitChecksum": "98e82c9b16324363a691b55c65b690735703829b",
#1 0.266     "isAnnotatedTag": true,
#1 0.266     "tag": {
#1 0.266       "object": "98e82c9b16324363a691b55c65b690735703829b",
#1 0.266       "type": "commit",
#1 0.266       "tag": "v1.1.0",
#1 0.266       "tagger": {
#1 0.266         "name": "Lab Maintainer",
#1 0.266         "email": "maintainer@lab.test",
#1 0.266         "when": "2026-09-10T10:00:00Z"
#1 0.266       },
#1 0.266       "message": "release 1.1.0",
#1 0.266       "pgpSignature": {
#1 0.266         "version": 4,
#1 0.266         "keyID": "9f39f9c9adce0a20"
#1 0.266       }
#1 0.266     },
#1 0.266     "commit": {
#1 0.266       "tree": "23f400e7c763cbdb355d494732e7f760fc865a15",
#1 0.266       "parents": [
#1 0.266         "fc8a870c092e44346d1e5e217af46c5d43aa92a2"
#1 0.266       ],
#1 0.266       "author": {
#1 0.266         "name": "Lab Maintainer",
#1 0.266         "email": "maintainer@lab.test",
#1 0.266         "when": "2026-09-10T10:00:00Z"
#1 0.266       },
#1 0.266       "committer": {
#1 0.266         "name": "Lab Maintainer",
#1 0.266         "email": "maintainer@lab.test",
#1 0.266         "when": "2026-09-10T10:00:00Z"
#1 0.266       },
#1 0.266       "message": "greet in app.txt\n\nSigned-off-by: Lab Maintainer \u003cmaintainer@lab.test\u003e",
#1 0.266       "pgpSignature": {
#1 0.266         "version": 4,
#1 0.266         "keyID": "9f39f9c9adce0a20"
#1 0.266       }
#1 0.266     }
#1 0.266   }
#1 0.266 }
#1 0.269 policy response: &{Allow:0xfc4f6e893e0 DenyMessages:[] Caps:map[]}
#1 0.269 policy decision for source git://localhost/lib.git#v1.1.0: ALLOW
```

- **The first pass** knows only what the URL says: `schema`, `host`, `remote` and `fullURL`. Everything else is in `unknowns`, and the rule needed `git.tag`.
- **One fetch** filled in every field: BuildKit asked the server for the ref, then read the tag object and the commit it points to.
- **`checksum` and `commitChecksum`** differ for an annotated tag: the tag object `683d885…` and the commit `98e82c9…`. `isAnnotatedTag` is true because they differ (`g.Checksum != g.CommitChecksum`, from the source).
- **`tag`** is the parsed tag object: `object` and `type` (what it points to), `tag` (its name), `tagger`, `message`, and `pgpSignature` with the signature's `version` and `keyID`. The docs list `tagger`, `message` and the signatures.
- **`commit`** is the parsed commit: `tree` and `parents`, which the docs do not list, `author` and `committer` with `name`, `email` and `when`, `message`, and its own `pgpSignature`.

Buildx checks that each object hashes to the checksum it came with before a policy sees it (`obj.VerifyChecksum`, from the source), so a server cannot hand the policy a commit different from the one that is built.

### The fields for each kind of reference

This policy prints the reference fields in one line, with `-` for a field that is not set, and the Dockerfile takes the whole Git URL as an argument:

```console runnable
$ cat Dockerfile Dockerfile.rego
FROM scratch
ARG SRC
ADD ${SRC} /src
package docker

default allow := false

allow if input.local

f(k) := object.get(input.git, k, "-")

allow if {
	input.git.commit
	print("ref", f("ref"), "tagName", f("tagName"), "branch", f("branch"), "isCommitRef", f("isCommitRef"), "isAnnotatedTag", f("isAnnotatedTag"), "checksum", substring(f("checksum"), 0, 7), "commitChecksum", substring(f("commitChecksum"), 0, 7), "subDir", f("subDir"), "tag", object.get(input.git, ["tag", "tag"], "-"))
}

decision := {"allow": allow}
$ docker buildx build --progress=plain --build-arg SRC='git://localhost/lib.git#v1.0.0' . 2>&1 | grep -E 'Dockerfile.rego:|^ERROR' | tail -n 1
#1 0.257 Dockerfile.rego:11: ref refs/tags/v1.0.0 tagName v1.0.0 branch - isCommitRef - isAnnotatedTag - checksum fc8a870 commitChecksum fc8a870 subDir - tag -
$ docker buildx build --progress=plain --build-arg SRC='git://localhost/lib.git#v1.0.1' . 2>&1 | grep -E 'Dockerfile.rego:|^ERROR' | tail -n 1
#1 0.246 Dockerfile.rego:11: ref refs/tags/v1.0.1 tagName v1.0.1 branch - isCommitRef - isAnnotatedTag true checksum 4c567e0 commitChecksum fc8a870 subDir - tag v1.0.1
$ docker buildx build --progress=plain --build-arg SRC='git://localhost/lib.git#v1.1.0' . 2>&1 | grep -E 'Dockerfile.rego:|^ERROR' | tail -n 1
#1 0.239 Dockerfile.rego:11: ref refs/tags/v1.1.0 tagName v1.1.0 branch - isCommitRef - isAnnotatedTag true checksum 683d885 commitChecksum 98e82c9 subDir - tag v1.1.0
$ docker buildx build --progress=plain --build-arg SRC='git://localhost/lib.git#main' . 2>&1 | grep -E 'Dockerfile.rego:|^ERROR' | tail -n 1
#1 0.254 Dockerfile.rego:11: ref refs/heads/main tagName - branch main isCommitRef - isAnnotatedTag - checksum 72b39c9 commitChecksum 72b39c9 subDir - tag -
$ docker buildx build --progress=plain --build-arg SRC='git://localhost/lib.git#dev' . 2>&1 | grep -E 'Dockerfile.rego:|^ERROR' | tail -n 1
#1 0.238 Dockerfile.rego:11: ref refs/heads/dev tagName - branch dev isCommitRef - isAnnotatedTag - checksum 379df63 commitChecksum 379df63 subDir - tag -
$ docker buildx build --progress=plain --build-arg SRC='git://localhost/lib.git#refs/tags/v1.0.1' . 2>&1 | grep -E 'Dockerfile.rego:|^ERROR' | tail -n 1
#1 0.241 Dockerfile.rego:11: ref refs/tags/v1.0.1 tagName v1.0.1 branch - isCommitRef - isAnnotatedTag true checksum 4c567e0 commitChecksum fc8a870 subDir - tag v1.0.1
$ docker buildx build --progress=plain --build-arg SRC='git://localhost/lib.git#refs/heads/dev' . 2>&1 | grep -E 'Dockerfile.rego:|^ERROR' | tail -n 1
#1 0.245 Dockerfile.rego:11: ref refs/heads/dev tagName - branch dev isCommitRef - isAnnotatedTag - checksum 379df63 commitChecksum 379df63 subDir - tag -
$ docker buildx build --progress=plain --build-arg SRC='git://localhost/lib.git#fc8a870c092e44346d1e5e217af46c5d43aa92a2' . 2>&1 | grep -E 'Dockerfile.rego:|^ERROR' | tail -n 1
#1 0.011 Dockerfile.rego:11: ref fc8a870c092e44346d1e5e217af46c5d43aa92a2 tagName - branch - isCommitRef true isAnnotatedTag - checksum fc8a870 commitChecksum fc8a870 subDir - tag -
$ docker buildx build --progress=plain --build-arg SRC='git://localhost/lib.git#fc8a870' . 2>&1 | grep -E 'Dockerfile.rego:|^ERROR' | tail -n 1
ERROR: failed to build: failed to solve: failed to load LLB: error evaluating the source policy: error resolving source metadata from policy request: repository does not contain ref fc8a870, output: ""
$ docker buildx build --progress=plain --build-arg SRC='git://localhost/lib.git#main:docs' . 2>&1 | grep -E 'Dockerfile.rego:|^ERROR' | tail -n 1
#1 0.244 Dockerfile.rego:11: ref refs/heads/main tagName - branch main isCommitRef - isAnnotatedTag - checksum 72b39c9 commitChecksum 72b39c9 subDir docs tag -
$ docker buildx build --progress=plain --build-arg SRC='git://localhost/lib.git' . 2>&1 | grep -E 'Dockerfile.rego:|^ERROR' | tail -n 1
#1 0.421 Dockerfile.rego:11: ref refs/heads/main tagName - branch main isCommitRef - isAnnotatedTag - checksum 72b39c9 commitChecksum 72b39c9 subDir - tag -
```

- **`ref` is always the full name**, `refs/tags/v1.0.0` or `refs/heads/main`, however the URL wrote it. `tagName` and `branch` are the short names, and only one of them is set.
- **A lightweight tag** has `tagName` but no `isAnnotatedTag` and no `tag` object, and its `checksum` is the commit.
- **An annotated tag** has `isAnnotatedTag`, a `tag` object and two different checksums.
- **A full commit SHA** is the only reference with `isCommitRef`, and `ref` is the SHA itself. A short SHA fails before the policy decides: `repository does not contain ref fc8a870`.
- **`#main:docs`** sets `subDir` to `docs`, and **no fragment at all** means the default branch, `main` here.

The query form of a Git URL, which BuildKit also accepts, gives the same fields:

```console runnable
$ docker buildx build --progress=plain --build-arg SRC='git://localhost/lib.git?tag=v1.0.1' . 2>&1 | grep -E 'Dockerfile.rego:|^ERROR' | tail -n 1
#1 0.249 Dockerfile.rego:11: ref refs/tags/v1.0.1 tagName v1.0.1 branch - isCommitRef - isAnnotatedTag true checksum 4c567e0 commitChecksum fc8a870 subDir - tag v1.0.1
$ docker buildx build --progress=plain --build-arg SRC='git://localhost/lib.git?branch=dev&subdir=docs' . 2>&1 | grep -E 'Dockerfile.rego:|^ERROR' | tail -n 1
#1 0.240 Dockerfile.rego:11: ref refs/heads/dev tagName - branch dev isCommitRef - isAnnotatedTag - checksum 379df63 commitChecksum 379df63 subDir docs tag -
$ docker buildx build --progress=plain --build-arg SRC='git://localhost/lib.git?ref=v1.0.1&checksum=fc8a870c092e44346d1e5e217af46c5d43aa92a2' . 2>&1 | grep -E 'Dockerfile.rego:|^ERROR' | tail -n 1
#1 0.230 Dockerfile.rego:11: ref refs/tags/v1.0.1 tagName v1.0.1 branch - isCommitRef - isAnnotatedTag true checksum 4c567e0 commitChecksum fc8a870 subDir - tag v1.0.1
```

`checksum=` in the URL makes BuildKit check that the reference resolves to that commit (from the Dockerfile reference), but the policy does not see it: the source is `git://localhost/lib.git#v1.0.1`, and nothing in the input tells a pinned URL from an unpinned one. The build arguments are in `input.env.args`, though, since this Dockerfile passes the URL as one:

```console runnable
$ docker buildx build --progress=plain --policy log-level=debug --build-arg SRC='git://localhost/lib.git?ref=v1.0.1&checksum=fc8a870c092e44346d1e5e217af46c5d43aa92a2' . 2>&1 | grep -A12 'checking policy for source git' | head -n 14
#1 0.015 checking policy for source git://localhost/lib.git#v1.0.1
#1 0.016 policy input: {
#1 0.016   "env": {
#1 0.016     "args": {
#1 0.016       "SRC": "git://localhost/lib.git?ref=v1.0.1\u0026checksum=fc8a870c092e44346d1e5e217af46c5d43aa92a2"
#1 0.016     },
#1 0.016     "filename": "Dockerfile",
#1 0.016     "depth": 0
#1 0.016   },
#1 0.016   "git": {
#1 0.016     "schema": "git",
#1 0.016     "host": "localhost",
#1 0.016     "remote": "git://localhost/lib.git",
--
```

A repository in SHA-256 format has 64-character checksums and `isSHA256`, which the docs do not list:

```console runnable
$ git --git-dir=/home/learner/lab/srv/git/sha.git show-ref
616884b6491a2652d4c33a2dd599141745a806d56e826cb955a3d6a1a23af467 refs/heads/main
a66d569a91a7f6921c53b50ac700fb6a152d4627319565029ad2c3b88da6da5d refs/tags/v1.0.0
$ docker buildx build --progress=plain --policy log-level=debug --build-arg SRC=git://localhost/sha.git#v1.0.0 . 2>&1 | grep -E '"(isSHA256|checksum|commitChecksum|tree)"' | tail -n 4
#1 0.234     "isSHA256": true,
#1 0.234     "checksum": "a66d569a91a7f6921c53b50ac700fb6a152d4627319565029ad2c3b88da6da5d",
#1 0.234     "commitChecksum": "616884b6491a2652d4c33a2dd599141745a806d56e826cb955a3d6a1a23af467",
#1 0.234       "tree": "b2bcb33f1d7bfbb35b059a2f2bedb81afec0d26bf2844d723eda704ca22131e5",
```

A `git://` URL was used everywhere because `docker buildx policy eval` shows such URLs wrongly (the previous lesson covered it). BuildKit also clones over plain HTTP from a web server, when the repository has had `git update-server-info` run in it: `ADD http://localhost:8000/lib.git#v1.1.0` is a Git input with `schema` `http`.

### The docs' Git rules, run

The Dockerfile from the previous section stays; each policy below replaces `Dockerfile.rego`, and the builds show only the policy's lines. First, the docs' "use `ref` for any type of reference" example, `input.git.ref == "v0.26.1"`, with the lab's tag:

```console runnable
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local

allow if input.git.ref == "v1.1.0"

decision := {"allow": allow}
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v1.1.0 . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.008 policy decision for source git://localhost/lib.git#v1.1.0: resolve missing fields [git.ref]
#1 0.097 policy decision for source git://localhost/lib.git#v1.1.0: DENY
```

`ref` is `refs/tags/v1.1.0`, so the rule never matches a tag. Compare `tagName`, `branch`, or `ref` with the full name.

The docs' version allowlist records whether each tag is annotated. With a lightweight tag in the list:

```console runnable
$ cat Dockerfile.rego
package docker

default allow := false

allowed_versions := [
	{"tag": "v1.1.0", "annotated": true, "sha": "98e82c9"},
	{"tag": "v1.0.0", "annotated": false, "sha": "fc8a870"},
]

is_lib if input.git.remote == "git://localhost/lib.git"

allow if not is_lib

allow if {
	is_lib
	some version in allowed_versions
	input.git.tagName == version.tag
	input.git.isAnnotatedTag == version.annotated
	startswith(input.git.commitChecksum, version.sha)
}

decision := {"allow": allow}
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v1.1.0 . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.007 policy decision for source git://localhost/lib.git#v1.1.0: resolve missing fields [git.tagName git.isAnnotatedTag git.commitChecksum]
#1 0.094 policy decision for source git://localhost/lib.git#v1.1.0: ALLOW
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v1.0.0 . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.007 policy decision for source git://localhost/lib.git#v1.0.0: resolve missing fields [git.tagName git.isAnnotatedTag git.commitChecksum]
#1 0.098 policy decision for source git://localhost/lib.git#v1.0.0: DENY
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v1.1.0-other . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.007 policy decision for source git://localhost/lib.git#v1.1.0-other: resolve missing fields [git.tagName git.isAnnotatedTag git.commitChecksum]
#1 0.096 policy decision for source git://localhost/lib.git#v1.1.0-other: DENY
```

`v1.0.0` is in the list and was refused. For a lightweight tag `isAnnotatedTag` is missing, not `false`, and `undefined == false` is not true. `object.get` gives a default for a missing key:

```console runnable
$ grep -n isAnnotatedTag Dockerfile.rego
18:	object.get(input.git, "isAnnotatedTag", false) == version.annotated
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v1.0.0 . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.007 policy decision for source git://localhost/lib.git#v1.0.0: resolve missing fields [git.tagName git.commitChecksum]
#1 0.095 policy decision for source git://localhost/lib.git#v1.0.0: ALLOW
```

`v1.1.0-other` was refused by the list, although it is the same commit as `v1.1.0`, because its tag name is not in the list. `allow if not is_lib`, also from the docs, lets every other input through, local ones included.

The docs' regular expression allows only release tags. The same rule prints what `semver.is_valid` says about each tag:

```console runnable
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local

allow if {
	input.git.remote == "git://localhost/lib.git"
	print("tag", input.git.tagName, "semver", semver.is_valid(input.git.tagName), "without v", semver.is_valid(trim_prefix(input.git.tagName, "v")))
	regex.match(`^v[0-9]+\.[0-9]+\.[0-9]+$`, input.git.tagName)
}

decision := {"allow": allow}
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v1.1.0 . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.008 policy decision for source git://localhost/lib.git#v1.1.0: resolve missing fields [git.tagName]
#1 0.098 Dockerfile.rego:9: tag v1.1.0 semver true without v true
#1 0.098 Dockerfile.rego:9: tag v1.1.0 semver true without v true
#1 0.098 policy decision for source git://localhost/lib.git#v1.1.0: ALLOW
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v2.0.0-rc1 . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.007 policy decision for source git://localhost/lib.git#v2.0.0-rc1: resolve missing fields [git.tagName]
#1 0.094 Dockerfile.rego:9: tag v2.0.0-rc1 semver true without v true
#1 0.094 Dockerfile.rego:9: tag v2.0.0-rc1 semver true without v true
#1 0.094 policy decision for source git://localhost/lib.git#v2.0.0-rc1: DENY
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v1.1.0-other . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.007 policy decision for source git://localhost/lib.git#v1.1.0-other: resolve missing fields [git.tagName]
#1 0.095 Dockerfile.rego:9: tag v1.1.0-other semver true without v true
#1 0.096 Dockerfile.rego:9: tag v1.1.0-other semver true without v true
#1 0.096 policy decision for source git://localhost/lib.git#v1.1.0-other: DENY
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#main . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.006 policy decision for source git://localhost/lib.git#main: resolve missing fields [git.tagName]
#1 0.098 Dockerfile.rego:9: tag <undefined> semver <undefined> without v <undefined>
#1 0.098 Dockerfile.rego:9: tag <undefined> semver <undefined> without v <undefined>
#1 0.098 policy decision for source git://localhost/lib.git#main: DENY
```

- **The expression keeps pre-releases out**: `v2.0.0-rc1` and `v1.1.0-other` are refused. `semver.is_valid` accepts both, with or without the `v`, so a `semver` rule would let them in.
- **`main` has no `tagName`**, and `print` shows `<undefined>` for each value it could not compute.

The docs check commit metadata with the author's email and a `Signed-off-by` line:

```console runnable
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local

allow if {
	input.git.commit.author.email == "maintainer@lab.test"
	contains(input.git.commit.message, "Signed-off-by:")
}

decision := {"allow": allow}
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v1.1.0 . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.007 policy decision for source git://localhost/lib.git#v1.1.0: resolve missing fields [git.commit]
#1 0.238 policy decision for source git://localhost/lib.git#v1.1.0: ALLOW
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v1.0.1 . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.007 policy decision for source git://localhost/lib.git#v1.0.1: resolve missing fields [git.commit]
#1 0.242 policy decision for source git://localhost/lib.git#v1.0.1: DENY
```

`resolve missing fields [git.commit]` took about 0.23 s here against 0.09 s for the reference fields: BuildKit fetched the commit to read it. Anyone can write any name and email into a commit, so these rules describe a commit; they do not prove who made it. Signatures do.

### Is it signed?

The docs say `pgpSignature` "is `null` for unsigned commits". It is missing, like every other empty field, and that changes what a rule can test:

```console runnable
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local

allow if input.git.commit.pgpSignature != null

deny_msg contains "unsigned (== null)" if input.git.commit.pgpSignature == null

deny_msg contains "unsigned (not)" if {
	input.git.commit
	not input.git.commit.pgpSignature
}

decision := {"allow": allow, "deny_msg": deny_msg}
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v1.1.0 . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)|^#[0-9]+ [0-9.]+  - '
#1 0.009 policy decision for source git://localhost/lib.git#v1.1.0: resolve missing fields [git.commit]
#1 0.235 policy decision for source git://localhost/lib.git#v1.1.0: ALLOW
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v1.0.0 . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)|^#[0-9]+ [0-9.]+  - '
#1 0.007 policy decision for source git://localhost/lib.git#v1.0.0: resolve missing fields [git.commit]
#1 0.237 policy decision for source git://localhost/lib.git#v1.0.0: DENY
#1 0.237  - unsigned (not)
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#main . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)|^#[0-9]+ [0-9.]+  - '
#1 0.007 policy decision for source git://localhost/lib.git#main: resolve missing fields [git.commit]
#1 0.236 policy decision for source git://localhost/lib.git#main: DENY
#1 0.236  - unsigned (not)
```

- **`!= null`** works for `allow`: a missing field makes the comparison undefined, and the rule does not match.
- **`== null`** never matches, so the message `unsigned (== null)` never appeared. Test for a missing field with `not`.
- **`main` was refused too**: its commit is signed, with SSH, which is `sshSignature`:

```console runnable
$ docker buildx build --progress=plain --policy log-level=debug --build-arg SRC=git://localhost/lib.git#main . 2>&1 | grep -A3 '"sshSignature"' | tail -n 4
0.236       "sshSignature": {
0.236         "version": 1,
0.236         "pubKey": "SHA256:Zlb/iuL+xNEagjlkRXzm+d3cRoRjALZkqCaSfGZe0uM"
0.236       }
```

`pubKey` is the SHA-256 fingerprint of the key that signed, in the form `ssh-keygen -l` prints; `keyID` in a `pgpSignature` is the PGP key's ID. Both say who claims to have signed, not that the signature is valid: anyone can put a key ID in a signature. Checking it needs the public key.

### Verifying signatures: `verify_git_signature`

`verify_git_signature(object, keyfile)` checks the signature of `input.git.tag` or `input.git.commit` against public keys in a file. The build context has the maintainer's and the other signer's PGP keys, and the SSH key's public half:

```console runnable
$ ls keys
maintainer.asc
other.asc
ssh_signing.pub
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local

allow if {
	input.git.tagName != ""
	verify_git_signature(input.git.tag, "keys/maintainer.asc")
}

decision := {"allow": allow}
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v1.1.0 . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.007 policy decision for source git://localhost/lib.git#v1.1.0: resolve missing fields [git.tagName git.tag]
#1 0.239 policy decision for source git://localhost/lib.git#v1.1.0: ALLOW
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v1.1.0-other . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.007 policy decision for source git://localhost/lib.git#v1.1.0-other: resolve missing fields [git.tagName git.tag]
#1 0.239 policy decision for source git://localhost/lib.git#v1.1.0-other: DENY
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v1.0.1 . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.006 policy decision for source git://localhost/lib.git#v1.0.1: resolve missing fields [git.tagName git.tag]
#1 0.229 policy decision for source git://localhost/lib.git#v1.0.1: DENY
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v1.0.0 . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.007 policy decision for source git://localhost/lib.git#v1.0.0: resolve missing fields [git.tagName git.tag]
#1 0.232 policy decision for source git://localhost/lib.git#v1.0.0: DENY
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v1.2.0 . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.006 policy decision for source git://localhost/lib.git#v1.2.0: resolve missing fields [git.tagName git.tag]
#1 0.234 policy decision for source git://localhost/lib.git#v1.2.0: DENY
```

Only `v1.1.0` passed. `v1.1.0-other` is signed by a key not in the file, `v1.0.1` is not signed, `v1.0.0` has no tag object at all, and `v1.2.0` is signed with SSH while the file holds a PGP key. The docs say the function returns `false` for an invalid signature. In the source it returns an error, `verification failes` (sic), which the evaluation turns into an undefined call, as with `pin_image`. The effect in an `allow` rule is the same, but nothing says why a build was refused:

```console runnable
$ docker buildx build --progress=plain --policy log-level=debug --build-arg SRC=git://localhost/lib.git#v1.1.0-other . 2>&1 | grep -iE 'verif|signature|error' | grep -v -E '"(pgpSignature|sshSignature)"' | head -n 5
#1 ERROR: failed to solve: failed to load LLB: error evaluating the source policy: source "git://localhost/lib.git#v1.1.0-other" not allowed by policy: action DENY
#4 0.225 -----BEGIN PGP SIGNATURE-----
#4 0.225 -----END PGP SIGNATURE-----
#4 0.228 gpgsig -----BEGIN PGP SIGNATURE-----
#4 0.228  -----END PGP SIGNATURE-----
```

The only matches are the refusal and the signature blocks of the objects that BuildKit's Git step, `#4`, printed. A key file may hold several keys, one after the other, and any of them may have signed:

```console runnable
$ cat keys/maintainer.asc keys/other.asc > keys/team.asc
$ grep -n verify Dockerfile.rego
9:	verify_git_signature(input.git.tag, "keys/team.asc")
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v1.1.0-other . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.008 policy decision for source git://localhost/lib.git#v1.1.0-other: resolve missing fields [git.tagName git.tag]
#1 0.236 policy decision for source git://localhost/lib.git#v1.1.0-other: ALLOW
```

The docs describe PGP keys only. The same function verifies SSH signatures with an SSH public key file, the one-line `ssh-ed25519 AAAA… comment` format:

```console runnable
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local

allow if verify_git_signature(input.git.commit, "keys/ssh_signing.pub")

allow if verify_git_signature(input.git.commit, "keys/maintainer.asc")

decision := {"allow": allow}
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#main . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.008 policy decision for source git://localhost/lib.git#main: resolve missing fields [git.commit]
#1 0.234 policy decision for source git://localhost/lib.git#main: ALLOW
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v1.1.0 . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.007 policy decision for source git://localhost/lib.git#v1.1.0: resolve missing fields [git.commit]
#1 0.230 policy decision for source git://localhost/lib.git#v1.1.0: ALLOW
$ docker buildx build --progress=plain --build-arg SRC=git://localhost/lib.git#v1.0.0 . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.007 policy decision for source git://localhost/lib.git#v1.0.0: resolve missing fields [git.commit]
#1 0.227 policy decision for source git://localhost/lib.git#v1.0.0: DENY
```

`main` passed the SSH rule, `v1.1.0` the PGP rule, and the unsigned `v1.0.0` neither.

The docs say the key file's path is "relative to policy directory". It is relative to the build context's root, as for `load_json` (the previous lesson): the three functions share one file reader. Here `sub/Dockerfile.rego` verifies the commit with `keys/maintainer.asc`, the layout the docs draw, the key sits in `sub/keys/`, and the root's `keys` folder has been renamed to `keys.off`:

```console runnable
$ find . -name '*.asc' -o -name 'Dockerfile*' | sort
./Dockerfile
./Dockerfile.rego
./keys.off/maintainer.asc
./keys.off/other.asc
./keys.off/team.asc
./sub/Dockerfile
./sub/Dockerfile.rego
./sub/keys/maintainer.asc
$ docker buildx build --progress=plain -f sub/Dockerfile --build-arg SRC=git://localhost/lib.git#v1.1.0 . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.006 policy decision for source git://localhost/lib.git#v1.1.0: resolve missing fields [git.commit]
#1 0.233 policy decision for source git://localhost/lib.git#v1.1.0: DENY
$ grep -n verify sub/Dockerfile.rego
7:allow if verify_git_signature(input.git.commit, "sub/keys/maintainer.asc")
$ docker buildx build --progress=plain -f sub/Dockerfile --build-arg SRC=git://localhost/lib.git#v1.1.0 . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.007 policy decision for source git://localhost/lib.git#v1.1.0: resolve missing fields [git.commit]
#1 0.225 policy decision for source git://localhost/lib.git#v1.1.0: ALLOW
```

`keys/maintainer.asc` was looked for at the root, which no longer has a `keys` folder, and the build was refused with no message, as with a bad signature. `sub/keys/maintainer.asc` works. A wrong path and a wrong signature look the same, so test a policy with a reference that must pass as well as ones that must fail.

### Stricter rules for one target

The docs' last Git example lets development builds use any reference and requires signed version tags for the release target. A Dockerfile with both stages:

```console runnable
$ cat Dockerfile.target Dockerfile.target.rego
FROM scratch AS dev
ADD git://localhost/lib.git#dev /src

FROM scratch AS release
ARG REF=v1.1.0
ADD git://localhost/lib.git#${REF} /src
package docker

default allow := false

allow if input.local

is_lib if input.git.remote == "git://localhost/lib.git"

is_version_tag if {
	is_lib
	regex.match(`^v[0-9]+\.[0-9]+\.[0-9]+$`, input.git.tagName)
}

# Version tags must be signed
allow if {
	is_version_tag
	input.git.tagName != ""
	verify_git_signature(input.git.tag, "keys/maintainer.asc")
}

# Non-version refs allowed in development
allow if {
	is_lib
	not is_version_tag
	input.env.target != "release"
}

decision := {"allow": allow}
$ docker buildx build --progress=plain -f Dockerfile.target --target dev . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.007 policy decision for source git://localhost/lib.git#dev: resolve missing fields [git.tagName git.tag]
#1 0.227 policy decision for source git://localhost/lib.git#dev: ALLOW
$ docker buildx build --progress=plain -f Dockerfile.target --target release . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.007 policy decision for source git://localhost/lib.git#v1.1.0: resolve missing fields [git.tagName git.tag]
#1 0.230 policy decision for source git://localhost/lib.git#v1.1.0: ALLOW
$ docker buildx build --progress=plain -f Dockerfile.target --target release --build-arg REF=v1.0.1 . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.008 policy decision for source git://localhost/lib.git#v1.0.1: resolve missing fields [git.tagName git.tag]
#1 0.237 policy decision for source git://localhost/lib.git#v1.0.1: DENY
$ docker buildx build --progress=plain -f Dockerfile.target --target release --build-arg REF=dev . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.007 policy decision for source git://localhost/lib.git#dev: resolve missing fields [git.tagName git.tag]
#1 0.234 policy decision for source git://localhost/lib.git#dev: DENY
$ docker buildx build --progress=plain -f Dockerfile.target --build-arg REF=dev . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source git)'
#1 0.008 policy decision for source git://localhost/lib.git#dev: resolve missing fields [git.tagName git.tag]
#1 0.234 policy decision for source git://localhost/lib.git#dev: DENY
```

- **`--target dev`** checked only the `dev` stage's source: BuildKit reads only the stages a target needs, so the release stage's `ADD` was never checked.
- **`--target release`** allowed the signed `v1.1.0`, and refused the unsigned `v1.0.1` and the branch `dev`.
- **No `--target`** builds the last stage, but `input.env.target` is then missing, not `"release"`. `input.env.target != "release"` is undefined, so the development rule did not match and `dev` was refused. That is the safe direction here. A rule written the other way round, `input.env.target == "dev"` for leniency, would also be safe; a rule that relaxes when `target` is *not* `release` through `not`, such as `not input.env.target == "release"`, would let a build without `--target` through.

## Downloads

`ADD https://…` is an HTTP input. The first lesson on policies showed that `input.http.checksum` is found by downloading the file. The lab's web server logs every request, and it restarts before each build below so that its log holds only that build's requests:

```console runnable
$ ls /home/learner/lab/srv/http; cat /home/learner/lab/srv/http/app.txt; sha256sum /home/learner/lab/srv/http/app.txt
app.txt
app.txt.asc
app.txt.other.asc
lib.git
hello
5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03  /home/learner/lab/srv/http/app.txt
$ cat Dockerfile Dockerfile.rego
FROM scratch
ADD --checksum=sha256:5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03 http://localhost:8000/app.txt /app.txt
package docker

default allow := false

allow if input.local

allow if input.http.checksum == "sha256:5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03"

decision := {"allow": allow}
$ docker builder prune -af >/dev/null; docker buildx build --progress=plain . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source http|missing fields)'
#1 0.012 policy decision for source http://localhost:8000/app.txt: resolve missing fields [http.checksum]
#1 0.013 policy decision for source http://localhost:8000/app.txt: ALLOW
$ grep GET /home/learner/lab/http.log | cut -d' ' -f6-
"GET /app.txt HTTP/1.1" 200 -
```

- **`ADD --checksum` does not fill in `input.http.checksum`.** The Dockerfile gives the SHA-256, and Buildx still asked for it (`resolve missing fields [http.checksum]`): `sourceToInput` starts every download with an empty checksum (from the source).
- **One request** served both the policy and the `ADD`, after `docker builder prune -af` emptied BuildKit's cache: the policy's download is kept and reused.

The same build again, with `--no-cache`:

```console runnable
$ docker buildx build --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source http|missing fields)'
#1 0.007 policy decision for source http://localhost:8000/app.txt: resolve missing fields [http.checksum]
#1 0.008 policy decision for source http://localhost:8000/app.txt: ALLOW
$ grep GET /home/learner/lab/http.log | cut -d' ' -f6-
```

No request at all: a download with a known checksum that is already in the cache is not downloaded again, even with `--no-cache`, and the policy was answered from that cache. When the Dockerfile's checksum is wrong, the policy step has nothing to do with it:

```console runnable
$ cat Dockerfile Dockerfile.rego
FROM scratch
ADD --checksum=sha256:0000000000000000000000000000000000000000000000000000000000000000 http://localhost:8000/app.txt /app.txt
package docker

default allow := false

allow if input.local

allow if input.http.host == "localhost:8000"

decision := {"allow": allow}
$ docker buildx build --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source http|missing fields)|^ERROR'
#1 0.009 policy decision for source http://localhost:8000/app.txt: ALLOW
ERROR: failed to build: failed to solve: digest mismatch sha256:5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03: sha256:0000000000000000000000000000000000000000000000000000000000000000
$ grep GET /home/learner/lab/http.log | cut -d' ' -f6-
"GET /app.txt HTTP/1.1" 200 -
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local

allow if {
	input.http.host == "localhost:8000"
	input.http.checksum != ""
}

decision := {"allow": allow}
$ docker buildx build --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source http|missing fields)|^ERROR'
#1 0.011 policy decision for source http://localhost:8000/app.txt: resolve missing fields [http.checksum]
#1 0.012 policy decision for source http://localhost:8000/app.txt: ALLOW
ERROR: failed to build: failed to solve: digest mismatch sha256:5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03: sha256:0000000000000000000000000000000000000000000000000000000000000000
```

The first policy reads only `host`, allows the download, and the `ADD` fails with `digest mismatch`, the file's real SHA-256 first. The second policy reads `checksum`, gets the real one, allows it, and the `ADD` fails the same way. A policy compares the checksum with values *it* holds; the Dockerfile's `--checksum` is checked separately, by BuildKit.

### The URL's parts, and `hasAuth`

A query string is split into `query`, a map from each name to a list of values:

```console runnable
$ cat Dockerfile
FROM scratch
ADD http://localhost:8000/app.txt?v=1&arch=arm64 /app.txt
$ docker buildx build --progress=plain --policy log-level=debug . 2>&1 | grep -A20 'checking policy for source http' | grep -A16 '"http"' | head -n 17
#1 0.009   "http": {
#1 0.009     "url": "http://localhost:8000/app.txt?v=1\u0026arch=arm64",
#1 0.009     "schema": "http",
#1 0.009     "host": "localhost:8000",
#1 0.009     "path": "/app.txt",
#1 0.009     "query": {
#1 0.009       "arch": [
#1 0.009         "arm64"
#1 0.009       ],
#1 0.009       "v": [
#1 0.009         "1"
#1 0.009       ]
#1 0.009     }
#1 0.009   }
#1 0.009 }
--
#1 0.013 checking policy for source http://localhost:8000/app.txt?v=1&arch=arm64
```

The input reference also lists `hasAuth`. Buildx sets it only when the source carries an authorization header secret (`pb.AttrHTTPAuthHeaderSecret`, from the source), which the Dockerfile frontend does not add for `ADD`: its `llb.HTTP` call in `convert_copy.go` passes a file name, a checksum and a step name, no authorization (from the source). In a Dockerfile build, `hasAuth` is always missing.

### Verifying a download's PGP signature

Many projects publish a detached signature next to each download, `file.asc`. `verify_http_pgp_signature(input.http, signature, keys)` checks a download against such a signature, and it is not in the docs. Both files are read from the build context, like the Git key files; the signature is not fetched from the server:

```console runnable
$ cat Dockerfile Dockerfile.rego
FROM scratch
ADD http://localhost:8000/app.txt /app.txt
package docker

default allow := false

allow if input.local

allow if verify_http_pgp_signature(input.http, "sigs/app.txt.asc", "keys/maintainer.asc")

decision := {"allow": allow}
$ find . -type f | sort
./Dockerfile
./Dockerfile.rego
./keys/maintainer.asc
./sigs/app.txt.asc
./sigs/app.txt.other.asc
$ docker buildx build --progress=plain --no-cache --policy log-level=debug . 2>&1 | grep -E 'unknowns|missing fields|decision for source http'
#1 0.009 unknowns for policy evaluation: [http.checksum]
#1 0.010 policy decision for source http://localhost:8000/app.txt: resolve missing fields []
#1 0.019 policy decision for source http://localhost:8000/app.txt: ALLOW
$ grep GET /home/learner/lab/http.log | cut -d' ' -f6-
"GET /app.txt HTTP/1.1" 200 -
```

- **`resolve missing fields []`** is not empty in what it asks for. A PGP signature is computed over the file's hash followed by a few bytes from the signature itself, so the function sends BuildKit a checksum request with that suffix and the hash algorithm the signature uses (SHA-256, SHA-384 or SHA-512, from the source). BuildKit computes it while downloading, once.
- **The file was downloaded once**, and the check passed.

With the signature made by the other key, and with a signature file that does not exist:

```console runnable
$ grep -n verify Dockerfile.rego
7:allow if verify_http_pgp_signature(input.http, "sigs/app.txt.other.asc", "keys/maintainer.asc")
$ docker buildx build --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source http|missing fields)'
#1 0.007 policy decision for source http://localhost:8000/app.txt: resolve missing fields []
#1 0.014 policy decision for source http://localhost:8000/app.txt: DENY
$ grep -n verify Dockerfile.rego
7:allow if verify_http_pgp_signature(input.http, "sigs/missing.asc", "keys/maintainer.asc")
$ docker buildx build --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ .*(Dockerfile.rego:|decision for source http|missing fields)'
#1 0.010 policy decision for source http://localhost:8000/app.txt: DENY
```

A signature by the wrong key returns `false` after the download. A missing file is an error, reported like the others as nothing: the rule is undefined and the download refused before anything was fetched.

The source has two more functions for downloads, which this lab cannot run because they need Sigstore: `artifact_attestation(input.http, bundle)` verifies a Sigstore bundle file from the context against the download's SHA-256 and returns the signature in the shape of `input.image.signatures`, and `github_attestation(input.http, "owner/repo")` fetches the attestations GitHub stores for that digest. `github_release_attestation(input.http)` and `docker_github_builder_bundle(input.http, file, repo)` in `builtins.rego` wrap them for release downloads from `github.com`.

## Mistakes to avoid

```mistakes
- **`repo == "library/alpine"`.** From the input reference; `repo` is `alpine`. Compare `fullRepo` with `docker.io/library/alpine`.
- **`host == "localhost"` for a registry with a port.** `host` is `localhost:5000`.
- **A rule on the tag of a reference with a digest.** The tag is not checked against the digest; `app:1.1@<digest of 1.0>` has `tag` `1.1`.
- **Pinning `checksum` to a platform image's digest.** `checksum` is the index digest for a tag; take it from `imagetools inspect`'s `Digest:` line.
- **Trusting `arch` to describe the image.** `os`, `arch` and `variant` are the platform being built.
- **`semver` rules for release-only versions.** `2.0.0-rc1` passes `>= 1.21.0`, and `1.21` is not a valid version at all.
- **Attestation rules for images that are not OCI indexes.** In BuildKit 0.33 they crash the daemon. Only a condition in the same rule body keeps the fields from being fetched; a separate rule that allows the image does not.
- **The docs' `replace_map` as written.** The pinned digest is checked again and refused; allow the new digests too.
- **Two `pin_image` rules that can both match.** One pin wins silently.
- **`input.git.ref == "v1.1.0"`.** `ref` is `refs/tags/v1.1.0`; use `tagName`.
- **`isAnnotatedTag == false`, `pgpSignature == null`.** Missing fields are undefined, not false or null; use `not` or `object.get`.
- **Key files next to the policy.** Paths start at the build context's root, and a missing key looks exactly like a bad signature.
- **Expecting `ADD --checksum` or `?checksum=` to be visible to the policy.** Compare `input.http.checksum` or `input.git.commitChecksum` with values in the policy.
```

## Practice

```quiz
id: vi-registry1
question: "A policy refuses images from Docker Hub with `deny_msg contains \"no Docker Hub\" if input.image.host == \"docker.io\"` and allows every other image. Which reference gets through?"
options:
  - text: "`registry-1.docker.io/library/alpine:3.22`: its `host` stays `registry-1.docker.io`, although it is Docker Hub's registry"
    correct: true
  - "`index.docker.io/library/alpine:3.22`"
  - "`docker.io/library/alpine:3.22`"
  - "None of them: Buildx maps every Docker Hub address to `docker.io`"
explain: "Buildx normalizes `index.docker.io` to `docker.io`, as the Docker CLI does, but not `registry-1.docker.io`. Allowlists are safer than denylists for names."
```

```quiz
id: vi-platform
question: "On an arm64 machine, a policy has `allow if input.image.arch == \"amd64\"`, and the Dockerfile uses an image that exists only for amd64. What does `docker buildx build .` do?"
options:
  - text: "Refuses the image: `arch` is the platform being built, arm64, not the image's"
    correct: true
  - "Allows it: `arch` comes from the image manifest"
  - "Allows it and runs the image under emulation"
  - "Fails with `no match for platform in manifest` before the policy runs"
explain: "`sourceToInput` copies `platform`, `os`, `arch` and `variant` from the build's platform. With `--platform linux/amd64` the same image is allowed."
```

```quiz
id: vi-sbom-provenance
question: "An image was pushed with `--provenance=false --sbom=true`. What does a policy see?"
options:
  - text: "`hasProvenance` is true and `provenance` is missing"
    correct: true
  - "`hasProvenance` is false"
  - "Both are missing"
  - "`provenance` holds the SBOM"
explain: "`hasProvenance` is true when the index has an attestation manifest of any kind. Check `input.image.provenance` to require an actual provenance."
```

```quiz
id: vi-replace-map
question: "A policy pins `app:1.0` to a patched digest with `pin_image` in a rule that requires `input.image.checksum` to be the old digest, and has no other rule for the app. What happens to the build?"
options:
  - text: "It fails: after `convert to`, the new reference is checked again, and its checksum is not the old digest"
    correct: true
  - "It builds with the patched image"
  - "It builds with the old image, because the pin is ignored"
  - "It fails with `multiple image pins`"
explain: "Add a rule that allows the patched digests themselves. The docs' replacement-map example has the same gap."
```

```quiz
id: vi-pin-dockerfile-digest
question: "The Dockerfile says `FROM app:1.0@sha256:aaa…` and the policy calls `pin_image(input.image, \"sha256:bbb…\")` for `app` and allows the result. Which image does the build use?"
options:
  - text: "`sha256:bbb…`: the policy's pin replaces the digest the Dockerfile wrote"
    correct: true
  - "`sha256:aaa…`: a digest in the Dockerfile cannot be changed"
  - "Neither: the build fails with a digest conflict"
  - "`sha256:aaa…`, with a warning"
explain: "`addPinToImage` keeps the name and tag and replaces the digest. `load metadata` still names the Dockerfile's reference, while `FROM` shows the pinned one."
```

```quiz
id: vi-lightweight-annotated
question: "A policy allows `{\"tag\": \"v1.0.0\", \"annotated\": false}` with `input.git.isAnnotatedTag == version.annotated`, and `v1.0.0` is a lightweight tag. What happens?"
options:
  - text: "It is refused: `isAnnotatedTag` is missing for a lightweight tag, and a comparison with a missing field is undefined"
    correct: true
  - "It is allowed: `isAnnotatedTag` is false"
  - "The build fails with a Rego error"
  - "It is allowed, because lightweight tags are not checked"
explain: "Empty fields are left out of the input. `object.get(input.git, \"isAnnotatedTag\", false)` gives the default."
```

```quiz
id: vi-key-path
question: "`policies/release.rego` calls `verify_git_signature(input.git.tag, \"keys/maintainer.asc\")`, and the key is in `policies/keys/`. The build loads that policy. What happens to a correctly signed tag?"
options:
  - text: "It is refused with no message: the path is read from the build context's root, where there is no `keys/maintainer.asc`"
    correct: true
  - "It is allowed: key paths are relative to the policy"
  - "The build fails with `failed opening file`"
  - "It is allowed with a warning"
explain: "`verify_git_signature`, `verify_http_pgp_signature` and `load_json` share one reader rooted at the context. Write `policies/keys/maintainer.asc`, and test with a tag that must pass."
```

```quiz
id: vi-ssh-signature
question: "A commit is signed with an SSH key. Which rule allows it only when the signature is valid?"
options:
  - text: "`verify_git_signature(input.git.commit, \"keys/signing.pub\")` with the SSH public key in `keys/signing.pub`"
    correct: true
  - "`input.git.commit.pgpSignature != null`"
  - "`input.git.commit.sshSignature != null`"
  - "`input.git.commit.sshSignature.pubKey == \"SHA256:…\"`"
explain: "The signature fields say who claims to have signed; only `verify_git_signature` checks the signature against a key. It takes PGP and SSH public keys."
```

```quiz
id: vi-add-checksum
question: "A Dockerfile has `ADD --checksum=sha256:… https://example.com/tool.tar.gz /`. What does a policy that reads `input.http.checksum` do?"
options:
  - text: "Asks BuildKit to resolve it: the Dockerfile's checksum is not in the input, so the file is fetched (or taken from the cache)"
    correct: true
  - "Reads the Dockerfile's `--checksum` value, with no download"
  - "Sees `checksum` as an empty string"
  - "Fails, because `checksum` is only for downloads without `--checksum`"
explain: "Every download starts with no checksum in the input. The Dockerfile's value is checked by BuildKit on its own, with `digest mismatch` if it is wrong."
```

```command
id: vi-eval-variant
question: "Print the policy input for docker-image://alpine:3.22 as a linux/arm/v7 build would see it."
accept:
  - docker buildx policy eval --print --platform linux/arm/v7 docker-image://alpine:3.22
  - docker buildx policy eval --platform linux/arm/v7 --print docker-image://alpine:3.22
pattern: '^docker buildx policy eval(?=.* --print( |$))(?=.* --platform(=| )linux/arm/v7( |$))( (--print|--platform(=| )linux/arm/v7))+ docker-image://alpine:3\.22$'
```

```exercise
id: signed-release-tags
title: Signed release tags only
prompt: |
  `~/lab/policy/gitsig` builds a library from a Git repository that a web server on the node serves:

  ```dockerfile
  FROM scratch
  ARG REF=v1.0.0
  ADD http://localhost:8000/lib.git#${REF} /src
  ```

  The repository has these tags: `v1.0.0`, signed by the maintainer; `v1.1.0`, signed by another key; `v1.2.0`, not signed; `v1.3.0-rc1`, signed by the maintainer; and `v1.4.0`, a lightweight tag. The maintainer's public key is in `keys/maintainer.asc` in the same folder.

  Write its `Dockerfile.rego` so that it allows local inputs, and Git only from `http://localhost:8000/lib.git`, only for tags of the form `vX.Y.Z`, and only when the tag is signed by the maintainer's key.

  The checks build the folder with each tag and with the branch `main`, without keeping an image.
file: /home/learner/lab/policy/gitsig/Dockerfile.rego
lang: rego
starter: |
  package docker

  default allow := false

  allow if input.local

  decision := {"allow": allow}
lint:
  - name: The policy verifies the tag
    match: 'verify_git_signature\(\s*input\.git\.tag'
hints:
  - "`input.git.remote` is `http://localhost:8000/lib.git`, and `input.git.tagName` is the tag without `refs/tags/`."
  - "`regex.match(`^v[0-9]+\\.[0-9]+\\.[0-9]+$`, input.git.tagName)` keeps pre-releases out."
  - "The key path is read from the build context's root: `keys/maintainer.asc`."
setup: |
  mkdir -p /home/learner/lab/policy/gitsig/keys /home/learner/lab/policy/gitsrv && cd /home/learner/lab/policy
  export GNUPGHOME=/home/learner/lab/policy/.gnupg
  if [ ! -d gitsrv/lib.git ]; then
    rm -rf .gnupg work && mkdir -m 700 .gnupg
    gpg -q --batch --pinentry-mode loopback --passphrase '' --quick-gen-key "Lab Maintainer <maintainer@lab.test>" ed25519 sign never 2>/dev/null
    gpg -q --batch --pinentry-mode loopback --passphrase '' --quick-gen-key "Other Signer <other@lab.test>" ed25519 sign never 2>/dev/null
    git init -q -b main work && cd work
    git config user.name "Lab Maintainer" && git config user.email maintainer@lab.test
    echo v1 > app.txt && git add . && git commit -qm "first release"
    git tag -s -u maintainer@lab.test v1.0.0 -m "release 1.0.0"
    git tag -s -u other@lab.test v1.1.0 -m "release 1.1.0"
    git tag -a v1.2.0 -m "release 1.2.0"
    git tag -s -u maintainer@lab.test v1.3.0-rc1 -m "release candidate"
    git tag v1.4.0
    cd .. && git clone -q --bare work gitsrv/lib.git && git -C gitsrv/lib.git update-server-info && rm -rf work
  fi
  gpg --armor --export maintainer@lab.test > gitsig/keys/maintainer.asc
  printf 'FROM scratch\nARG REF=v1.0.0\nADD http://localhost:8000/lib.git#${REF} /src\n' > gitsig/Dockerfile
  M=http.server
  pkill -f "[h]ttp.server 8000" || true
  setsid -f python3 -m $M 8000 --directory /home/learner/lab/policy/gitsrv > /dev/null 2>&1 < /dev/null
before: |
  M=http.server
  pgrep -f "[h]ttp.server 8000 --directory" >/dev/null || setsid -f python3 -m $M 8000 --directory /home/learner/lab/policy/gitsrv > /dev/null 2>&1 < /dev/null
  sleep 1
checks:
  - name: v1.0.0, signed by the maintainer, builds
    run: 'cd /home/learner/lab/policy/gitsig && docker buildx build -q --output type=cacheonly --build-arg REF=v1.0.0 . >/dev/null 2>&1 && echo built || echo refused'
    expect: built
  - name: v1.1.0, signed by another key, is refused
    run: 'cd /home/learner/lab/policy/gitsig && docker buildx build -q --output type=cacheonly --build-arg REF=v1.1.0 . >/dev/null 2>&1 && echo built || echo refused'
    expect: refused
  - name: v1.2.0, not signed, is refused
    run: 'cd /home/learner/lab/policy/gitsig && docker buildx build -q --output type=cacheonly --build-arg REF=v1.2.0 . >/dev/null 2>&1 && echo built || echo refused'
    expect: refused
  - name: The signed pre-release v1.3.0-rc1 is refused
    run: 'cd /home/learner/lab/policy/gitsig && docker buildx build -q --output type=cacheonly --build-arg REF=v1.3.0-rc1 . >/dev/null 2>&1 && echo built || echo refused'
    expect: refused
  - name: The lightweight tag v1.4.0 and the branch main are refused
    run: 'cd /home/learner/lab/policy/gitsig && for r in v1.4.0 main; do docker buildx build -q --output type=cacheonly --build-arg REF=$r . >/dev/null 2>&1 && echo "$r built"; done; echo done'
    expect: done
solution: |
  package docker

  default allow := false

  allow if input.local

  allow if {
    input.git.remote == "http://localhost:8000/lib.git"
    regex.match(`^v[0-9]+\.[0-9]+\.[0-9]+$`, input.git.tagName)
    verify_git_signature(input.git.tag, "keys/maintainer.asc")
  }

  decision := {"allow": allow}
```

```task
id: pin-from-policy
title: Upgrade a base image from the policy
goal: |
  The button below starts a registry on `localhost:5000` and pushes two versions of an image, `lab/app:1.0` and `lab/app:1.1`, each with its version in `/version`. It writes `~/lab/policy/pin/Dockerfile`:

  ```dockerfile
  FROM localhost:5000/lab/app:1.0
  RUN cat /version
  ```

  Without changing the Dockerfile, write `Dockerfile.rego` in that folder so that:

  - local inputs are allowed
  - `localhost:5000/lab/app:1.0` is replaced with `lab/app:1.1` by its digest, using `pin_image`
  - the replacement is itself allowed, so the build succeeds and its `RUN` step prints `1.1`
  - any other image, such as `busybox:1.37`, is refused

  `docker buildx imagetools inspect localhost:5000/lab/app:1.1` prints the digest on its `Digest:` line.
setup: |
  docker start labreg >/dev/null 2>&1 || docker run -d --name labreg -p 5000:5000 registry:3 >/dev/null
  mkdir -p /home/learner/lab/policy/pin /home/learner/lab/policy/pinsrc && cd /home/learner/lab/policy/pinsrc
  printf 'FROM alpine:3.22\nARG VERSION\nRUN echo "$VERSION" > /version\n' > Dockerfile
  sleep 2
  for v in 1.0 1.1; do docker buildx build -q --push --build-arg VERSION=$v -t localhost:5000/lab/app:$v . >/dev/null; done
  printf 'FROM localhost:5000/lab/app:1.0\nRUN cat /version\n' > /home/learner/lab/policy/pin/Dockerfile
  cd /home/learner
hints:
  - "`pin_image(input.image, \"sha256:…\")` goes in an `allow` rule for `fullRepo` `localhost:5000/lab/app` and `tag` `1.0`."
  - "After `convert to`, the reference `…:1.0@sha256:<1.1's digest>` is checked again: allow `checksum` equal to that digest."
  - "`docker buildx build --progress=plain .` shows the `convert to` line and the `RUN` output."
checks:
  - name: The build prints 1.1
    run: 'cd /home/learner/lab/policy/pin && docker buildx build --no-cache --progress=plain --output type=cacheonly . 2>&1 | grep -oE "^#[0-9]+ [0-9.]+ 1\.[01]$" | awk "{print \$3}" | tail -n 1'
    expect: "1.1"
  - name: The policy converts the image
    run: 'cd /home/learner/lab/policy/pin && docker buildx build --no-cache --progress=plain --output type=cacheonly . 2>&1 | grep -c "convert to docker-image://localhost:5000/lab/app:1.0@$(crane digest localhost:5000/lab/app:1.1)" | sed "s/^[1-9][0-9]*$/converted/"'
    expect: converted
  - name: Other images are refused
    run: 'cd /home/learner/lab/policy/pin && docker buildx policy eval docker-image://busybox:1.37 >/dev/null 2>&1 && echo allowed || echo refused'
    expect: refused
  - name: The Dockerfile is unchanged
    run: 'head -n 1 /home/learner/lab/policy/pin/Dockerfile'
    expect: FROM localhost:5000/lab/app:1.0
solution: |
  cd /home/learner/lab/policy/pin
  D=$(docker buildx imagetools inspect localhost:5000/lab/app:1.1 | awk '/^Digest:/ {print $2}')
  cat > Dockerfile.rego <<EOF
  package docker

  default allow := false

  allow if input.local

  app_1_1 := "$D"

  allow if {
    input.image.fullRepo == "localhost:5000/lab/app"
    input.image.tag == "1.0"
    pin_image(input.image, app_1_1)
  }

  allow if {
    input.image.fullRepo == "localhost:5000/lab/app"
    input.image.checksum == app_1_1
  }

  decision := {"allow": allow}
  EOF
  docker buildx build --progress=plain . 2>&1 | grep -E "convert to|^#[0-9]+ [0-9.]+ 1\.[01]$"
  cd /home/learner
```
