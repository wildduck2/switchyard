---
id: tagging-and-versioning
title: Tagging and versioning
summary: "Tags are how people talk about images, and digests are how machines stay sure. This lesson takes an image name apart (registry, namespace, repository, tag) with the rules the parser enforces and the Docker Hub defaults it fills in, builds one release under four tags, and pushes them with `--all-tags`. It then moves the moving tags to the next release while the exact one stays put, shows that `latest` is only a name, runs and pulls by digest (a tag next to a digest is ignored), labels images with the OCI keys, adds annotations, and pins a base image by digest."
minutes: 25
objectives:
  - Read an image reference as registry, namespace, repository, tag and digest, and know the defaults and the characters each part allows
  - Tag one build with exact and moving semantic version tags, push them all, and move the moving tags on the next release
  - Explain why `latest` and other moving tags are wrong for deployments, and run and pull an image by its digest
  - Record the version, revision and source with OCI labels and annotations, and pin base images by digest
sources:
  - title: Build, tag, and publish an image
    url: https://docs.docker.com/get-started/docker-concepts/building-images/build-tag-and-publish-an-image/
  - title: "docker image tag"
    url: https://docs.docker.com/reference/cli/docker/image/tag/
  - title: "docker image push: --all-tags"
    url: https://docs.docker.com/reference/cli/docker/image/push/#all-tags
  - title: "Building best practices: pin base image versions"
    url: https://docs.docker.com/build/building/best-practices/#pin-base-image-versions
  - title: "Dockerfile reference: LABEL"
    url: https://docs.docker.com/reference/dockerfile/#label
resources:
  - title: "Semantic Versioning"
    url: https://semver.org/
    kind: spec
    note: "MAJOR.MINOR.PATCH, and what each number promises."
  - title: "OCI image annotations"
    url: https://github.com/opencontainers/image-spec/blob/main/annotations.md
    kind: spec
    note: "The standard org.opencontainers.image.* keys for labels and annotations."
  - title: "distribution/reference"
    url: https://pkg.go.dev/github.com/distribution/reference
    kind: reference
    note: "The grammar of image references that Docker and registries parse; this lesson quotes it as \"the source\"."
  - title: "docker/metadata-action"
    url: https://github.com/docker/metadata-action
    kind: tool
    note: "Generates tags, labels and annotations from Git refs in GitHub Actions; [[ci-cd]] uses it."
---

## What a name is made of

"A Docker image reference consists of several components that describe where the image is stored and its identity" (from the reference):

```text
[HOST[:PORT]/]NAMESPACE/REPOSITORY[:TAG]
```

- **`HOST`**: "Specifies the registry location where the image resides. If omitted, Docker defaults to Docker Hub (`docker.io`)."
- **`PORT`**: "An optional port number for the registry, if necessary (for example, `:5000`)."
- **`NAMESPACE/REPOSITORY`**: "If the namespace is omitted, Docker defaults to `library`, the namespace reserved for Docker Official Images."
- **`TAG`**: "An optional identifier used to specify a particular version or variant of the image. If no tag is provided, Docker defaults to `latest`."

After the tag can come `@` and a digest, which names the content itself. The grammar, from the source:

```text
reference                       := name [ ":" tag ] [ "@" digest ]
name                            := [domain '/'] remote-name
domain                          := host [':' port-number]
path-component                  := alpha-numeric [separator alpha-numeric]*
path (or "remote-name")         := path-component ['/' path-component]*
alpha-numeric                   := /[a-z0-9]+/
separator                       := /[_.]|__|[-]*/
tag                             := /[\w][\w.-]{0,127}/
digest                          := digest-algorithm ":" digest-hex
digest-hex                      := /[0-9a-fA-F]{32,}/ ; At least 128 bit digest value
```

- A **name** is path components joined by `/`, each lowercase letters and digits, joined inside by `.`, `_`, `__` or any number of `-`.
- A **tag** is `\w` (a letter of either case, a digit or `_`) followed by up to 127 of `\w`, `.` and `-`: at most 128 characters.
- A **digest** is an algorithm, `:`, and at least 32 hex characters; in practice `sha256:` and 64.

Docker shows short ("familiar") names and stores full ones. Three tags of the same image, and the names `docker save` writes for them:

```console runnable
$ docker tag alpine:3.22 shop && docker tag alpine:3.22 myhost/api:1 && docker tag alpine:3.22 localhost:5000/team/api:1 && docker image ls --format '{{.Repository}}:{{.Tag}}' | grep -E 'shop|api'
shop:latest
myhost/api:1
localhost:5000/team/api:1
$ docker save shop myhost/api:1 localhost:5000/team/api:1 | tar -xO index.json | jq -r '.manifests[].annotations["io.containerd.image.name"]'
docker.io/library/shop:latest
docker.io/myhost/api:1
localhost:5000/team/api:1
```

- `shop` got the tag `latest`, the namespace `library` and the registry `docker.io`.
- **`myhost/api` is a Docker Hub name**, in the namespace `myhost`. The part before the first `/` counts as a registry only if it is `localhost` ("localhost is a reserved namespace and always considered a domain"), contains a `.` or a `:` ("Likely a domain or IP-address"), or is not all lowercase ("Uppercase namespaces are not allowed, so if the first element is not lowercase, we assume it to be a domain-name"), all from the source's `splitDockerDomain`. Anything else goes to `docker.io`, so `docker push myhost/api:1` would go to Docker Hub. Write `myhost.example.com/api` or `myhost:5000/api`.
- The legacy name `index.docker.io` is rewritten to `docker.io`, and `library/` is added "only on Docker Hub, not on other domains" (from the source).
- `localhost:5000/team/api` has a registry, so no `library` is added.

What the parser refuses:

```console runnable
$ docker tag alpine:3.22 Shop:1
error parsing reference: "Shop:1" is not a valid repository/tag: invalid reference format: repository name (library/Shop) must be lowercase
$ docker tag alpine:3.22 shop:1.0+build.5
error parsing reference: "shop:1.0+build.5" is not a valid repository/tag: invalid reference format
$ docker tag alpine:3.22 shop:-rc1
error parsing reference: "shop:-rc1" is not a valid repository/tag: invalid reference format
$ docker tag alpine:3.22 shop:$(printf 'a%.0s' $(seq 129))
error parsing reference: "shop:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" is not a valid repository/tag: invalid reference format
$ docker tag alpine:3.22 shop:$(printf 'a%.0s' $(seq 128)) && echo 128 ok
128 ok
$ docker tag alpine:3.22 shop:1.0_build.5 && docker tag alpine:3.22 shop:V1.0 && echo ok
ok
```

- **`Shop:1`**: a single element, so it was normalized to `library/Shop` first, and repository names must be lowercase. The message names the normalized form.
- **`+` is not allowed** in tags, so semver build metadata (`1.0.0+build.5`) cannot be a tag. Use `_` or `-` instead, or put it in a label.
- **`-rc1`**: a tag must start with `\w`, not `-` or `.`.
- **129 characters** is one too many; 128 works.
- **Capitals in tags are fine** (`V1.0`); only the name must be lowercase.

`docker rmi` of a name only removes the name while other names point to the image:

```console runnable
$ docker rmi shop myhost/api:1 localhost:5000/team/api:1 shop:1.0_build.5 shop:V1.0 shop:$(printf 'a%.0s' $(seq 128)) | sort | uniq -c
      1 Untagged: localhost:5000/team/api:1
      1 Untagged: myhost/api:1
      1 Untagged: shop:1.0_build.5
      1 Untagged: shop:V1.0
      1 Untagged: shop:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
      1 Untagged: shop:latest
```

Six `Untagged` lines and no `Deleted`: `alpine:3.22` still names the image.

## One release, several tags

Release 1.4.2 of an application, with labels from build arguments, under four tags at once. `-t` can be repeated, and `-q` prints only the image ID:

```console runnable
$ cat Dockerfile
FROM alpine:3.22
ARG VERSION=dev
ARG REVISION=unknown
LABEL org.opencontainers.image.title=shop-api \
      org.opencontainers.image.version=$VERSION \
      org.opencontainers.image.revision=$REVISION \
      org.opencontainers.image.source=https://github.com/example/shop-api
RUN echo "$VERSION" > /version
CMD ["cat", "/version"]
$ docker build -q --build-arg VERSION=1.4.2 --build-arg REVISION=3f2c1ab -t localhost:5000/shop-api:1.4.2 -t localhost:5000/shop-api:1.4 -t localhost:5000/shop-api:1 -t localhost:5000/shop-api:latest .
sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0
$ docker image ls --format 'table {{.Repository}}\t{{.Tag}}\t{{.ID}}' localhost:5000/shop-api
REPOSITORY                TAG       IMAGE ID
localhost:5000/shop-api   1         83e89447601a
localhost:5000/shop-api   1.4       83e89447601a
localhost:5000/shop-api   1.4.2     83e89447601a
localhost:5000/shop-api   latest    83e89447601a
```

One image, one ID, four names. The labels the build arguments filled in, and finding images by one:

```console runnable
$ docker image inspect -f '{{json .Config.Labels}}' localhost:5000/shop-api:1 | jq .
{
  "org.opencontainers.image.revision": "3f2c1ab",
  "org.opencontainers.image.source": "https://github.com/example/shop-api",
  "org.opencontainers.image.title": "shop-api",
  "org.opencontainers.image.version": "1.4.2"
}
$ docker image ls --filter 'label=org.opencontainers.image.version=1.4.2' --format '{{.Repository}}:{{.Tag}}'
localhost:5000/shop-api:1
localhost:5000/shop-api:1.4
localhost:5000/shop-api:1.4.2
localhost:5000/shop-api:latest
```

- `ARG VERSION=dev` declares a build argument with a default; `--build-arg VERSION=1.4.2` sets it, and `LABEL` expands `$VERSION`. Without `--build-arg` the label would say `dev`.
- The keys are the OCI image spec's standard ones (from the spec):
  - **`org.opencontainers.image.version`**: "version of the packaged software"
  - **`org.opencontainers.image.revision`**: "Source control revision identifier for the packaged software."
  - **`org.opencontainers.image.source`**: "URL to get source code for building the image (string)"
  - `title`, and also `description`, `created`, `authors`, `url`, `documentation`, `vendor`, `licenses`, `ref.name`, `base.name` and `base.digest`.
- When a container misbehaves at 3 a.m., `revision` says which commit it runs, whatever tag it was started from.

Each tag promises something different:

- **`1.4.2`** never moves. It always means this build.
- **`1.4`** moves to each new patch release: "the latest 1.4, with fixes".
- **`1`** moves to each new minor release: "the latest compatible version".
- **`latest`** is just the default tag. It moves only when someone tags it; Docker does not move it for you.

```diagram tag-scheme
```

Users pick the level of change they accept; deployments pin the exact version, or better, the digest.

### Pushing every tag

`--all-tags` pushes "all tags of a local image" (from the reference):

```console runnable
$ docker push --all-tags localhost:5000/shop-api
The push refers to repository [localhost:5000/shop-api]
e7f75b9c3855: Pushed
44136fa355b3: Pushed
2c0960d2f911: Pushed
16fc4f52163f: Pushed
1: digest: sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0 size: 855
44136fa355b3: Already exists
2c0960d2f911: Layer already exists
16fc4f52163f: Layer already exists
e7f75b9c3855: Already exists
1.4: digest: sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0 size: 855
44136fa355b3: Already exists
2c0960d2f911: Layer already exists
16fc4f52163f: Layer already exists
e7f75b9c3855: Already exists
1.4.2: digest: sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0 size: 855
16fc4f52163f: Layer already exists
e7f75b9c3855: Already exists
44136fa355b3: Already exists
2c0960d2f911: Layer already exists
latest: digest: sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0 size: 855
$ curl -s localhost:5000/v2/shop-api/tags/list
{"name":"shop-api","tags":["1","1.4","1.4.2","latest"]}
```

- The blobs went up once, with the first tag; for the others the registry already had them (`Layer already exists`, `Already exists`), and only the tag was written.
- Every tag got the same **digest**, `sha256:83e8…`, the image's ID. With the containerd image store the ID is the digest of the image index, and `size: 855` is the index's size in bytes.
- The registry at `localhost:5000` is `registry:3` running in the node. The Registry API's `GET /v2/<name>/tags/list` lists the tags.

A `HEAD` request for `manifests/<tag>` returns the digest in the `Docker-Content-Digest` header without downloading anything, the cheapest way to see where a tag points. The `Accept` header asks for the OCI index:

```console runnable
$ for t in 1 1.4 1.4.2 latest; do echo "$t $(curl -sI -H 'Accept: application/vnd.oci.image.index.v1+json' localhost:5000/v2/shop-api/manifests/$t | grep -i docker-content-digest | tr -d '\r')"; done
1 Docker-Content-Digest: sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0
1.4 Docker-Content-Digest: sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0
1.4.2 Docker-Content-Digest: sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0
latest Docker-Content-Digest: sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0
```

The index behind the digest, and what the four blobs are:

```console runnable
$ curl -s -H 'Accept: application/vnd.oci.image.index.v1+json' localhost:5000/v2/shop-api/manifests/1.4.2 | jq '{mediaType, manifests: [.manifests[] | {mediaType, platform, annotations}]}'
{
  "mediaType": "application/vnd.oci.image.index.v1+json",
  "manifests": [
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "platform": {
        "architecture": "arm64",
        "os": "linux"
      },
      "annotations": null
    },
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "platform": {
        "architecture": "unknown",
        "os": "unknown"
      },
      "annotations": {
        "vnd.docker.reference.digest": "sha256:65b0c9e8fbd3deb6770b3e66fa78c27b03f1ae4948a452ff8c4a059b8673c91b",
        "vnd.docker.reference.type": "attestation-manifest"
      }
    }
  ]
}
$ curl -s -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/shop-api/manifests/1.4.2 | jq -r '.manifests[].digest' | while read m; do curl -s -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/shop-api/manifests/$m | jq -c '{config: .config.digest[7:19], layers: [.layers[] | .digest[7:19] + " " + .mediaType]}'; done
{"config":"6b6241a1bec6","layers":["16fc4f52163f application/vnd.oci.image.layer.v1.tar+gzip","2c0960d2f911 application/vnd.oci.image.layer.v1.tar+gzip"]}
{"config":"44136fa355b3","layers":["e7f75b9c3855 application/vnd.in-toto+json"]}
```

- The index has the `linux/arm64` image and an **attestation manifest** for it (BuildKit's default provenance, in-toto JSON), which is why the push listed four blobs: Alpine's layer `16fc…`, the `RUN` layer `2c09…`, and the attestation's config `4413…` and statement `e7f7…`. [[supply-chain-security]] reads attestations.
- `docker push` names each blob by the first 12 hex digits of its digest, which the `[7:19]` slices print (characters 7 to 18, after `sha256:`).

After the push, the local image knows its digest in the registry:

```console runnable
$ docker image ls --digests --format '{{.Repository}}:{{.Tag}} {{.Digest}}' localhost:5000/shop-api
localhost:5000/shop-api:1 sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0
localhost:5000/shop-api:1.4 sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0
localhost:5000/shop-api:1.4.2 sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0
localhost:5000/shop-api:latest sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0
$ docker image inspect -f '{{json .RepoDigests}}' localhost:5000/shop-api:1
["localhost:5000/shop-api@sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0"]
```

`RepoDigests` holds `repository@digest` for each registry the image was pushed to or pulled from: the name to deploy.

## Moving tags on the next release

Release 1.4.3 tags `1.4.3`, `1.4` and `1`, and not `latest`:

```console runnable
$ docker build -q --build-arg VERSION=1.4.3 --build-arg REVISION=9b7e0d4 -t localhost:5000/shop-api:1.4.3 -t localhost:5000/shop-api:1.4 -t localhost:5000/shop-api:1 .
sha256:c220bc6bcc2520845382a08596b697ea26941b6d2e759bf3e0bbcd8e712b3ee9
$ docker image ls --format 'table {{.Repository}}\t{{.Tag}}\t{{.ID}}' localhost:5000/shop-api
REPOSITORY                TAG       IMAGE ID
localhost:5000/shop-api   1         c220bc6bcc25
localhost:5000/shop-api   1.4       c220bc6bcc25
localhost:5000/shop-api   1.4.3     c220bc6bcc25
localhost:5000/shop-api   1.4.2     83e89447601a
localhost:5000/shop-api   latest    83e89447601a
$ docker run --rm localhost:5000/shop-api
1.4.2
$ docker run --rm localhost:5000/shop-api:1
1.4.3
```

- `1` and `1.4` moved to the new image; `1.4.2` and `latest` stayed.
- `localhost:5000/shop-api` with no tag means `:latest`, and `latest` still names 1.4.2 because nobody moved it. **`latest` is the default tag, not the newest image.** Pushing again moves the tags in the registry as well:

```console runnable
$ docker push --all-tags localhost:5000/shop-api
The push refers to repository [localhost:5000/shop-api]
44136fa355b3: Already exists
4463aa8f47c9: Pushed
16fc4f52163f: Layer already exists
1bfba37addcb: Pushed
1: digest: sha256:c220bc6bcc2520845382a08596b697ea26941b6d2e759bf3e0bbcd8e712b3ee9 size: 855
1bfba37addcb: Already exists
44136fa355b3: Already exists
4463aa8f47c9: Layer already exists
16fc4f52163f: Layer already exists
1.4: digest: sha256:c220bc6bcc2520845382a08596b697ea26941b6d2e759bf3e0bbcd8e712b3ee9 size: 855
e7f75b9c3855: Already exists
44136fa355b3: Already exists
2c0960d2f911: Layer already exists
16fc4f52163f: Layer already exists
1.4.2: digest: sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0 size: 855
16fc4f52163f: Layer already exists
1bfba37addcb: Already exists
44136fa355b3: Already exists
4463aa8f47c9: Layer already exists
1.4.3: digest: sha256:c220bc6bcc2520845382a08596b697ea26941b6d2e759bf3e0bbcd8e712b3ee9 size: 855
2c0960d2f911: Layer already exists
16fc4f52163f: Layer already exists
e7f75b9c3855: Already exists
44136fa355b3: Already exists
latest: digest: sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0 size: 855
$ for t in 1 1.4 1.4.2 1.4.3 latest; do echo "$t $(curl -sI -H 'Accept: application/vnd.oci.image.index.v1+json' localhost:5000/v2/shop-api/manifests/$t | grep -i docker-content-digest | tr -d '\r')"; done
1 Docker-Content-Digest: sha256:c220bc6bcc2520845382a08596b697ea26941b6d2e759bf3e0bbcd8e712b3ee9
1.4 Docker-Content-Digest: sha256:c220bc6bcc2520845382a08596b697ea26941b6d2e759bf3e0bbcd8e712b3ee9
1.4.2 Docker-Content-Digest: sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0
1.4.3 Docker-Content-Digest: sha256:c220bc6bcc2520845382a08596b697ea26941b6d2e759bf3e0bbcd8e712b3ee9
latest Docker-Content-Digest: sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0
```

- The registry overwrote `1` and `1.4` without asking: a registry tag is a pointer anyone with push access can move. Some registries can be set to refuse that (immutable tags); the plain registry cannot.
- Only two new blobs (`4463…`, `1bfb…`): the new `RUN` layer and the new attestation statement. Alpine's layer and the attestation config were shared.
- A server that restarts and pulls `:1` now gets 1.4.3, while its neighbour that pulled an hour ago runs 1.4.2. That is why deployments do not use moving tags.

### Rebuilding under the same tag

With the containerd image store, a build that takes a tag from an image removes that image if no other name points to it; a build without `-t` leaves an untagged, **dangling** one:

```console runnable
$ cat Dockerfile
FROM alpine:3.22
RUN echo one > /msg
$ docker build -q -t lab/app:dev . | tee first.id
sha256:69c76923caa971a2a172038539a7ef18e6b6f357182ccac69b39c9cd81bf8b77
$ sed -i 's/one/two/' Dockerfile && docker build -q -t lab/app:dev .
sha256:611991e2bdcf144aa079ecee887167db79fac7ffc23c09c65a4de468b4568fe3
$ docker image ls -a --format '{{.ID}} {{.Repository}}:{{.Tag}}' | grep -E 'lab/app|<none>'
611991e2bdcf lab/app:dev
$ docker image inspect $(cat first.id)
[]
Error response from daemon: No such image: sha256:69c76923caa971a2a172038539a7ef18e6b6f357182ccac69b39c9cd81bf8b77
$ docker build -q .
sha256:7074b79205ba81989396ab3da36fb8f9bafba282af8f8e565f43a1ba57b51acb
$ docker image ls --filter dangling=true --format '{{.ID}} {{.Repository}}:{{.Tag}}'
7074b79205ba <none>:<none>
$ docker image prune -f
Deleted Images:
untagged: sha256:7074b79205ba81989396ab3da36fb8f9bafba282af8f8e565f43a1ba57b51acb
deleted: sha256:7074b79205ba81989396ab3da36fb8f9bafba282af8f8e565f43a1ba57b51acb
deleted: sha256:575c0c77bc8d3597704514e030263db50ef956afc22871a4874d40ed92b43887

Total reclaimed space: 2.63kB
```

The first `lab/app:dev` is gone: anything that still needs it has to have it by digest in a registry. (The classic image store kept such images as `<none>:<none>`.)

## Digests: names that never move

"By pinning your images to a digest, you're guaranteed to always use the same image version, even if a publisher replaces the tag with a new image" (from the docs). A digest is the SHA-256 of the manifest (here the index) bytes, so it cannot point anywhere else. `name@digest` runs exactly the 1.4.2 image, whatever the tags say now, and a tag written next to the digest is ignored:

```console runnable
$ docker run --rm localhost:5000/shop-api@sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0
1.4.2
$ docker run --rm localhost:5000/shop-api:9.9.9@sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0
1.4.2
```

There is no `9.9.9` tag; with a digest present, the tag is decoration. The docs' pinned `FROM` line uses that for readability (`alpine:3.21@sha256:…`), which also means a wrong tag there goes unnoticed (below).

Removing the local tags and pulling by digest:

```console runnable
$ docker rmi localhost:5000/shop-api:1.4.2 localhost:5000/shop-api:latest
Untagged: localhost:5000/shop-api:1.4.2
Untagged: localhost:5000/shop-api:latest
Deleted: sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0
$ docker pull localhost:5000/shop-api@sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0
localhost:5000/shop-api@sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0: Pulling from shop-api
2c0960d2f911: Pulling fs layer
e7f75b9c3855: Download complete
44136fa355b3: Already exists
2c0960d2f911: Already exists
2c0960d2f911: Pull complete
Digest: sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0
Status: Downloaded newer image for localhost:5000/shop-api@sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0
localhost:5000/shop-api@sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0
$ docker image ls --digests --format 'table {{.Repository}}\t{{.Tag}}\t{{.Digest}}' localhost:5000/shop-api
REPOSITORY                TAG       DIGEST
localhost:5000/shop-api   <none>    sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0
localhost:5000/shop-api   1         sha256:c220bc6bcc2520845382a08596b697ea26941b6d2e759bf3e0bbcd8e712b3ee9
localhost:5000/shop-api   1.4       sha256:c220bc6bcc2520845382a08596b697ea26941b6d2e759bf3e0bbcd8e712b3ee9
localhost:5000/shop-api   1.4.3     sha256:c220bc6bcc2520845382a08596b697ea26941b6d2e759bf3e0bbcd8e712b3ee9
$ docker tag localhost:5000/shop-api@sha256:83e89447601a399793c94386a8612c086a2f8bf50d82f74dcf2c16aadd921cb0 localhost:5000/shop-api:1.4.2 && docker image ls --format '{{.Repository}}:{{.Tag}} {{.ID}}' localhost:5000/shop-api
localhost:5000/shop-api:1.4.2 83e89447601a
localhost:5000/shop-api:1 c220bc6bcc25
localhost:5000/shop-api:1.4 c220bc6bcc25
localhost:5000/shop-api:1.4.3 c220bc6bcc25
```

- The last tag went, so the image was `Deleted` (only the name record; shared blobs stay in the content store, hence `Already exists` in the pull).
- A pull by digest leaves an image with no tag (`<none>`) and its digest. `docker tag` accepts the digest reference as a source to name it again.
- A registry serves a manifest by digest until the manifest itself is deleted, whether or not a tag still points to it. Deployments pinned to `@sha256:83e8…` keep working after every tag has moved on.

## Labels and annotations

Labels live in the image config, next to `Env` and `Cmd`. When a `LABEL` value is quoted, "Be sure to use double quotes and not single quotes", because "single quotes will take the string as is without unpacking the variable's value" (from the reference).

Labels are inherited, and the last value wins: "Labels included in base images (images in the `FROM` line) are inherited by your image. If a label already exists but with a different value, the most-recently-applied value overrides any previously-set value" (from the reference). `docker build --label` is applied last:

```console runnable
$ docker image inspect -f '{{json .Config.Labels}}' nginx:alpine
{"maintainer":"NGINX Docker Maintainers <docker-maint@nginx.com>"}
$ cat Dockerfile
FROM nginx:alpine
LABEL org.opencontainers.image.version=from-dockerfile
$ docker build -q -t lab/lbl . > /dev/null && docker image inspect -f '{{json .Config.Labels}}' lab/lbl
{"maintainer":"NGINX Docker Maintainers <docker-maint@nginx.com>","org.opencontainers.image.version":"from-dockerfile"}
$ docker build -q --label org.opencontainers.image.version=from-cli --label maintainer= -t lab/lbl . > /dev/null && docker image inspect -f '{{json .Config.Labels}}' lab/lbl
{"maintainer":"","org.opencontainers.image.version":"from-cli"}
```

- The image inherited nginx's `maintainer`, which is not the maintainer of this image. A label cannot be deleted, only overwritten, here with an empty value.
- `--label` from the command line beat the Dockerfile's `LABEL`: CI can stamp version and revision without Dockerfile changes.

**Annotations** carry the same keys on the manifests and the index instead of the config, where registries and tools can read them without downloading the config. `--annotation` takes an optional level (`manifest` by default, `index`, `manifest-descriptor`, `index-descriptor`):

```console runnable
$ docker buildx build -q --build-arg VERSION=1.4.3 --annotation org.opencontainers.image.version=1.4.3 --annotation index:org.opencontainers.image.revision=9b7e0d4 -t localhost:5000/shop-api:ann --push . > /dev/null; echo "exit $?"
exit 0
$ curl -s -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/shop-api/manifests/ann | jq -c '{mediaType, annotations}'
{"mediaType":"application/vnd.oci.image.index.v1+json","annotations":{"org.opencontainers.image.revision":"9b7e0d4"}}
$ curl -s -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/shop-api/manifests/ann | jq -r '.manifests[0].digest' | xargs -I{} curl -s -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/shop-api/manifests/{} | jq -c '{mediaType, annotations}'
{"mediaType":"application/vnd.oci.image.manifest.v1+json","annotations":{"org.opencontainers.image.version":"1.4.3"}}
```

The unprefixed annotation landed on the platform manifest, the `index:` one on the index. [[buildkit-builds]] covers `--annotation` and [[ci-cd]] generates labels and annotations from Git with `docker/metadata-action`.

## Pinning base images

The same problem on the other side: `FROM alpine:3.22` is a moving tag. "If you rebuild the image 3 months later, the same tag might point to a different version" (from the docs). The digest of the local `alpine:3.22`, and a Dockerfile pinned to it:

```console runnable
$ docker image inspect -f '{{json .RepoDigests}}' alpine:3.22
["alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8"]
$ cat Dockerfile
FROM alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
RUN cat /etc/alpine-release
$ docker build --no-cache --progress=plain . 2>&1 | grep -E '^#[0-9]+ \[|^#[0-9]+ [0-9.]+ 3\.'
#1 [internal] load build definition from Dockerfile
#2 [internal] load metadata for docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#3 [internal] load .dockerignore
#4 [1/2] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#5 [2/2] RUN cat /etc/alpine-release
#5 0.077 3.22.6
```

The tag in a pinned `FROM` is not checked against the digest:

```console runnable
$ cat wrong.Dockerfile
FROM alpine:3.21@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
RUN cat /etc/alpine-release
$ docker build --no-cache --progress=plain -f wrong.Dockerfile . 2>&1 | grep -E '^#[0-9]+ \[|^#[0-9]+ [0-9.]+ 3\.'
#1 [internal] load build definition from wrong.Dockerfile
#2 [internal] load metadata for docker.io/library/alpine:3.21@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#3 [internal] load .dockerignore
#4 [1/2] FROM docker.io/library/alpine:3.21@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#5 [2/2] RUN cat /etc/alpine-release
#5 0.098 3.22.6
```

It says 3.21 and builds 3.22.6. Let a tool write and update the pair: "To keep your base images up-to-date automatically, use GitHub Dependabot with `package-ecosystem: \"docker\"`. Dependabot raises pull requests to update your base image tags and digests on a schedule" (from the docs). The trade-off, from the docs too: pinning means "you're opting out of automated security fixes", unless a bot moves the pin. [[supply-chain-security]] sets that up with Renovate and Dependabot.

```quiz
id: latest-deploy
question: Why is deploying `myapp:latest` risky?
options:
  - latest images are slower
  - text: The tag moves, or does not, whenever someone pushes; different servers or restarts can run different code
    correct: true
  - latest is not allowed in production
  - It skips the image cache
explain: "Deploy an exact version tag or, better, a digest. And `latest` is only the default name: in the run above it still pointed at 1.4.2 after 1.4.3 was released."
```

```quiz
id: tag-moves
question: You release 1.4.3 and push the tags 1.4.3, 1.4 and 1. What does `shop-api:1.4.2` now refer to?
options:
  - text: The same image as before; only 1.4 and 1 moved
    correct: true
  - The new 1.4.3 image
  - Nothing, it was deleted
  - The previous minor version
explain: Exact version tags are never reused. The registry's `Docker-Content-Digest` for 1.4.2 stayed `sha256:83e8…`.
```

```quiz
id: name-hub
question: "Where does `docker push buildhost/app:1` send the image?"
options:
  - text: "To Docker Hub, namespace `buildhost`: the first part is a registry only with a `.`, a `:`, capitals, or `localhost`"
    correct: true
  - "To a registry on the host `buildhost`"
  - "To the local image store only"
  - "Nowhere; the name is invalid"
explain: "`docker save` showed `myhost/api:1` stored as `docker.io/myhost/api:1`. Use `buildhost.example.com/app` or `buildhost:5000/app`."
```

```quiz
id: tag-plus
question: "Your version is `2.1.0+build.7`. What happens with `docker tag app 'registry.example.com/app:2.1.0+build.7'`?"
options:
  - text: "`invalid reference format`: `+` is not allowed in tags"
    correct: true
  - "The tag is created as written"
  - "Docker drops everything after `+`"
  - "Docker turns `+` into `-`"
explain: "Tags allow letters, digits, `_`, `.` and `-`, up to 128 characters. Use `2.1.0-build.7` or put the build metadata in a label."
```

```quiz
id: tag-and-digest
question: "What runs with `docker run registry.example.com/app:2.0@sha256:<digest of 1.9>`?"
options:
  - text: "1.9: when a digest is given, the tag is ignored"
    correct: true
  - "2.0"
  - "An error, because they disagree"
  - "Whichever was pulled last"
explain: "`shop-api:9.9.9@sha256:83e8…` ran 1.4.2, and a `FROM alpine:3.21@<3.22 digest>` built 3.22.6."
```

```command
id: push-all-cmd
question: Push every local tag of the repository `localhost:5000/shop-api`.
accept:
  - docker push --all-tags localhost:5000/shop-api
  - docker push -a localhost:5000/shop-api
  - docker image push --all-tags localhost:5000/shop-api
pattern: '^docker (image )?push (--all-tags|-a) localhost:5000/shop-api$'
```

```mistakes Common mistakes
- **Deploying `latest`** or other moving tags. Deploy an exact version or a digest.
- **Assuming `latest` is the newest build.** It moves only when you tag it.
- **Reusing a version tag** for a different build. Consumers cache it, and the old image may be gone locally.
- **A registry host without a dot or port** (`myhost/app`), which is a Docker Hub namespace.
- **`+` in tags** from semver build metadata; tags allow only `[A-Za-z0-9_.-]`.
- **No labels**, so nobody can tell which commit an image came from. Stamp version, revision and source from CI.
- **Inherited labels that lie**, such as a base image's `maintainer`. Overwrite them.
- **A pinned `FROM tag@digest` whose tag is wrong.** Only the digest counts; let Dependabot or Renovate write both.
- **Tagging by hand** in CI. Generate tags from Git tags and commits.
```

## Practice

```task
id: shop-api
title: A release with three tags
goal: |
  The button below starts `registry:3` on port 5000. In `~/lab/m11/shop-api`, write a Dockerfile `FROM alpine:3.22` that labels the image with `org.opencontainers.image.version` from a build argument `VERSION` and prints `shop-api` by default. Build version **1.4.2** tagged `localhost:5000/shop-api:1.4.2`, `:1.4` and `:1`, and push all tags at once.
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null; sleep 1
checks:
  - name: The label says 1.4.2
    run: docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.version"}}' localhost:5000/shop-api:1
    expect: 1.4.2
  - name: The registry has all three tags on one digest
    run: 'curl -s localhost:5000/v2/shop-api/tags/list | jq -r ''[.tags[] | select(. == "1" or . == "1.4" or . == "1.4.2")] | sort | join(",")''; for t in 1 1.4 1.4.2; do curl -sI -H ''Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json'' localhost:5000/v2/shop-api/manifests/$t | grep -i docker-content-digest; done | sort -u | wc -l'
    expect: |-
      1,1.4,1.4.2
      1
solution: |
  mkdir -p /home/learner/lab/m11/shop-api && cd /home/learner/lab/m11/shop-api
  printf 'FROM alpine:3.22\nARG VERSION=dev\nLABEL org.opencontainers.image.version=$VERSION\nCMD ["echo", "shop-api"]\n' > Dockerfile
  docker build --build-arg VERSION=1.4.2 -t localhost:5000/shop-api:1.4.2 -t localhost:5000/shop-api:1.4 -t localhost:5000/shop-api:1 .
  docker push --all-tags localhost:5000/shop-api
  cd /home/learner
```

```exercise
id: release-script
title: A release script
prompt: |
  Write `release.sh VERSION`, for versions like `2.3.1`. It builds the Dockerfile in `~/lab/m11/release` with the build argument `VERSION`, tags the image `localhost:5000/notes:X.Y.Z`, `:X.Y` and `:X`, and pushes all of them.

  The checker releases 2.3.1, then 2.4.0, and checks where each tag points.
file: /home/learner/lab/m11/release.sh
lang: shell
starter: |
  #!/bin/sh
  # usage: release.sh X.Y.Z
  set -e
  v="$1"
lint:
  - name: Uses the build argument
    match: '--build-arg[ =]VERSION'
before: |
  mkdir -p /home/learner/lab/m11/release && cd /home/learner/lab/m11/release
  printf 'FROM alpine:3.22\nARG VERSION=dev\nLABEL org.opencontainers.image.version=$VERSION\nRUN echo $VERSION > /version\nCMD ["cat", "/version"]\n' > Dockerfile
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null; sleep 1
checks:
  - name: Releasing 2.3.1 and then 2.4.0 works
    run: sh /home/learner/lab/m11/release.sh 2.3.1 >/dev/null 2>&1 && sh /home/learner/lab/m11/release.sh 2.4.0 >/dev/null 2>&1 && curl -s localhost:5000/v2/notes/tags/list | jq -r '.tags | sort | join(",")'
    expect: 2,2.3,2.3.1,2.4,2.4.0
  - name: 2 and 2.4 point to 2.4.0, 2.3 stays at 2.3.1
    run: for t in 2 2.4 2.3; do docker run --rm --pull always localhost:5000/notes:$t 2>/dev/null; done
    expect: |-
      2.4.0
      2.4.0
      2.3.1
solution: |
  #!/bin/sh
  # usage: release.sh X.Y.Z
  set -e
  v="$1"
  minor="${v%.*}"
  major="${v%%.*}"
  r=localhost:5000/notes
  docker build --build-arg VERSION="$v" -t "$r:$v" -t "$r:$minor" -t "$r:$major" /home/learner/lab/m11/release
  docker push "$r:$v"
  docker push "$r:$minor"
  docker push "$r:$major"
```
