---
id: offline-and-air-gapped
title: Offline and air-gapped transfers
summary: "Some networks never reach the internet: factories, ships, classified sites. Images get there as files. [[images-and-registries]] used docker save and load; here you move images between registries without a daemon, with skopeo and crane, through OCI layouts and archives, keep every platform when you need it, and arrive with the same digests you left with."
minutes: 20
objectives:
  - Copy images between registries, OCI layouts and archives with skopeo and crane
  - Keep digests unchanged across a transfer, and copy every platform of an index when needed
  - Carry images across an air gap into another registry, and load archives into a daemon under the right names
sources:
  - title: "skopeo copy"
    url: https://github.com/containers/skopeo/blob/main/docs/skopeo-copy.1.md
  - title: OCI image layout specification
    url: https://github.com/opencontainers/image-spec/blob/main/image-layout.md
resources:
  - title: "skopeo sync"
    url: https://github.com/containers/skopeo/blob/main/docs/skopeo-sync.1.md
    kind: reference
    note: "Copies whole repositories, or a list of images from a YAML file."
  - title: crane
    url: https://github.com/google/go-containerregistry/blob/main/cmd/crane/doc/crane.md
    kind: tool
    note: "copy, pull --format=oci, push, digest, ls, export."
  - title: "containers-transports(5)"
    url: https://github.com/containers/image/blob/main/docs/containers-transports.5.md
    kind: reference
    note: "Every place skopeo reads from and writes to: docker://, oci:, oci-archive:, docker-archive:, dir:, docker-daemon:."
---

## Images without a daemon

`docker save` and `docker load` need a Docker Engine on both sides, and go through its image store. Two tools copy images directly, from a registry or a file to a registry or a file:

- **skopeo** names each side with a **transport**: `docker://` for a registry, `oci:` for an OCI layout directory, `oci-archive:` for the same as a tar file, `docker-archive:` for a `docker save` file, `docker-daemon:` for a daemon's image store.
- **crane**, from Google's go-containerregistry, has one command per job: `copy`, `pull`, `push`, `digest`, `ls`, `manifest`.

Both are installed on the nodes. Neither needs a daemon, and neither unpacks layers: they copy blobs.

```console
$ skopeo list-tags --tls-verify=false docker://localhost:5000/team/api
{
    "Repository": "localhost:5000/team/api",
    "Tags": [
        "1"
    ]
}
$ crane digest --insecure localhost:5000/team/api:1
sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
```

`--tls-verify=false` and `--insecure` let them talk plain HTTP to the lab registry, like `--plain-http` for oras.

## OCI layouts and archives

An **OCI layout** is a registry's content in a directory: the `oci-layout` marker, an `index.json` naming the images, and the blobs by digest. `docker save` writes one as a tar file; skopeo writes one directly:

```console
$ skopeo copy --src-tls-verify=false docker://localhost:5000/team/api:1 oci:/tmp/layout:team/api:1
Getting image source signatures
Copying blob sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
Copying config sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547
Writing manifest to image destination
$ ls /tmp/layout
blobs  index.json  oci-layout
$ jq -c . /tmp/layout/index.json
{"schemaVersion":2,"manifests":[{"mediaType":"application/vnd.oci.image.manifest.v1+json","digest":"sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f","size":1025,"annotations":{"org.opencontainers.image.ref.name":"team/api:1"}}]}
```

The directory is created if its parent exists. The part after the path's colon, `team/api:1`, is stored as `org.opencontainers.image.ref.name`: a name inside the layout. One layout holds many images, each under its own name, and shares their blobs. `skopeo inspect oci:/tmp/layout:team/api:1` reads one back.

`crane pull --format=oci` writes the same thing, and `crane push` sends a layout to a registry. The digest never changes, because the manifest's bytes do not:

```console
$ crane pull --insecure --format=oci localhost:5000/team/api:1 /tmp/cl
$ crane push --insecure /tmp/cl localhost:5000/team/pushed:1
… pushed blob: sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
… pushed blob: sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547
… localhost:5000/team/pushed:1: digest: sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f size: 1025
localhost:5000/team/pushed@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
$ crane copy --insecure localhost:5000/team/api:1 localhost:5000/team/copied:1
… Copying from localhost:5000/team/api:1 to localhost:5000/team/copied:1
… mounted blob: sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
… mounted blob: sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547
… localhost:5000/team/copied:1: digest: sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f size: 1025
```

Within one registry, `crane copy` **mounts** the blobs, as the API lesson did by hand: nothing is uploaded again. crane writes no ref name into the layout's index.json; give images names in a layout with skopeo.

For a single file to carry, `oci-archive:` writes the layout as a tar, or you tar the directory yourself.

## Loading into a daemon, under the right name

`docker load` reads OCI archives as well as its own. It names the image from the `io.containerd.image.name` annotation, which `docker save` writes, or else from the ref name, which should therefore be a full image name:

```console
$ skopeo copy -q --src-tls-verify=false docker://localhost:5000/team/api:1 oci-archive:/tmp/b.tar:registry.lab/tools/b:1
$ docker load -i /tmp/b.tar
Loaded image: registry.lab/tools/b:1
$ skopeo copy -q --src-tls-verify=false docker://localhost:5000/team/api:1 oci:/tmp/l1:b1
$ tar -C /tmp/l1 -cf /tmp/l1.tar . && docker load -i /tmp/l1.tar
Loaded image: b1:latest
```

With the containerd image store, the loaded image's ID is its manifest digest, and pushing it again sends the same manifest: the digest survives a load.

```console
$ docker image inspect -f '{{.Id}}' registry.lab/tools/b:1
sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
```

```quiz
id: ref-name
question: "You copy an image into `oci:/data/layout:web` and load the tarred layout with docker load. What is the loaded image called?"
options:
  - text: "web:latest"
    correct: true
  - text: "The name it had in the source registry"
    why: "The layout knows only the ref name you gave it, web."
  - text: "It has no name, only an ID"
    why: "docker load uses the ref name when there is no image name annotation."
explain: "Give the layout a full image name, such as registry.lab/web:1, to load it under that name."
```

## All platforms, or one

A tag such as `alpine:3.22` points to an index of many platforms. skopeo copies **only the host's platform** by default, as a plain manifest, so the copy has a different digest than the tag. `--multi-arch all` copies the index and every platform, and keeps the digest:

```console
$ skopeo copy -q --src-tls-verify=false docker://mirror:5000/library/alpine:3.22 oci:/tmp/one:alpine
$ jq -r '.manifests[0].mediaType' /tmp/one/index.json; du -sh /tmp/one
application/vnd.oci.image.manifest.v1+json
3.9M	/tmp/one
$ skopeo copy -q --multi-arch all --src-tls-verify=false docker://mirror:5000/library/alpine:3.22 oci:/tmp/all:alpine
$ jq -r '.manifests[0].mediaType' /tmp/all/index.json; du -sh /tmp/all
application/vnd.oci.image.index.v1+json
28.5M	/tmp/all
```

Eight platforms, and their attestations, take seven times the space. Copy them all when the other side runs other architectures, or when something there refers to the image **by digest**: a Dockerfile pinned to `alpine:3.22@sha256:5291…` names the index, and a copy of one platform does not have it.

`docker save` behaves like the image store it reads from: without `--platform`, it writes the index but only the blobs of the platforms the host has, which is enough for `docker load` on a host of the same platform only. `docker save --platform linux/amd64` names that platform's manifest alone, not the index.

```quiz
id: multi-arch-digest
question: "The isolated site's Compose file uses `postgres:17@sha256:<the index digest>`. You carried postgres:17 with `skopeo copy` and no other option. What happens there?"
options:
  - text: "The pull fails: only one platform's manifest was copied, and the index with that digest is not there"
    correct: true
  - text: "It works: skopeo copies the whole index by default"
    why: "By default, skopeo copies the host's platform only."
  - text: "It works, but pulls the other platforms from the internet"
    why: "The site has no internet; the digest must be in its registry."
explain: "Use --multi-arch all when digests of indexes must survive."
```

## Across the gap

The whole journey, with the digest unchanged at every step:

```diagram air-gap-transfer
From a registry to a layout to a single file, across the gap, and back into a registry on the other side.
```

```sh
# connected side
skopeo copy --multi-arch all docker://registry.corp/team/api:1 oci:/transfer/layout:team/api:1
tar -C /transfer/layout -cf /transfer/bundle.tar .
sha256sum /transfer/bundle.tar > /transfer/bundle.tar.sha256
# isolated side, after the files cross
sha256sum -c bundle.tar.sha256
mkdir layout && tar -C layout -xf bundle.tar
skopeo copy --multi-arch all oci:layout:team/api:1 docker://registry.isolated/team/api:1
```

skopeo and crane copy the image, not what refers to it: an SBOM or a signature attached as in the lesson on OCI artifacts stays behind. `oras cp -r` copies both into a layout, and out of it on the other side:

```console
$ oras cp -r --from-plain-http localhost:5000/team/api:1 --to-oci-layout /transfer/layout:api-1
Copied  9de3dbef6ad3 application/vnd.oci.image.manifest.v1+json
Copied [registry] localhost:5000/team/api:1 => [oci-layout] /transfer/layout:api-1
Digest: sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
$ oras discover --oci-layout /transfer/layout:api-1
/transfer/layout@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
└── application/spdx+json
    └── sha256:9de3dbef6ad3aa627bbbc492d0465cf7b5ffa48c4a42996ca727c710fe9d8005
        └── [annotations]
            └── org.opencontainers.image.created: "…"
$ oras cp -r --from-oci-layout layout:api-1 registry.isolated/team/api:1
```

oras splits a layout reference at its **last** colon, into a directory and a tag, and a tag cannot hold a `/`: `/transfer/layout:team/api:1` writes the directory `/transfer/layout:team/api`. Name the image in the layout with a plain tag, such as `api-1`.

For many images, `skopeo sync` copies whole repositories, or a list of images from a YAML file, into a directory or a registry. Record the digests you sent, and compare them on arrival: the transfer is correct when they match.

## Practice

```task
id: export-bundle
title: Pack an image for the air gap
goal: |
  The registry on port 5000 has **team/api:1**. Copy it into the OCI layout directory `/root/lab/reg/offline/layout` under the name **team/api:1**, with the same digest, and pack the layout into `/root/lab/reg/offline/bundle.tar`.
hints:
  - "`skopeo copy --src-tls-verify=false docker://localhost:5000/team/api:1 oci:/root/lab/reg/offline/layout:team/api:1`."
  - "`tar -C DIR -cf FILE .` packs the directory's contents, not the directory."
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  rm -rf /root/lab/reg/offline && mkdir -p /root/lab/reg/offline
  docker pull -q alpine:3.22 >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
  crane digest --insecure localhost:5000/team/api:1 >/dev/null 2>&1 || { docker tag alpine:3.22 localhost:5000/team/api:1 && docker push -q localhost:5000/team/api:1 >/dev/null; }
checks:
  - name: The layout has team/api:1 with the registry's digest
    run: '[ "$(skopeo inspect oci:/root/lab/reg/offline/layout:team/api:1 | jq -r .Digest)" = "$(crane digest --insecure localhost:5000/team/api:1)" ] && echo same'
    expect: same
  - name: bundle.tar is the layout, at its top level
    run: tar -tf /root/lab/reg/offline/bundle.tar | sed 's|^\./||' | grep -x -e oci-layout -e index.json | sort
    expect: |-
      index.json
      oci-layout
solution: |
  skopeo copy --src-tls-verify=false docker://localhost:5000/team/api:1 oci:/root/lab/reg/offline/layout:team/api:1
  tar -C /root/lab/reg/offline/layout -cf /root/lab/reg/offline/bundle.tar .
```

```task
id: import-bundle
title: Unpack it on the other side
node: 2
goal: |
  node2 plays the isolated site. Its registry, **inside**, runs on port 5000 of node2. Bring `/root/lab/reg/offline/bundle.tar` over from node1, and put **team/api:1** into node2's registry with the same digest it has on node1's, without pulling from node1's registry.
hints:
  - "`scp node1:/root/lab/reg/offline/bundle.tar …`, then unpack it into a directory."
  - "`skopeo copy --dest-tls-verify=false oci:DIR:team/api:1 docker://localhost:5000/team/api:1`."
setup: |
  ssh node1 sh -s <<'EOF'
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  mkdir -p /root/lab/reg/offline
  docker pull -q alpine:3.22 >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
  crane digest --insecure localhost:5000/team/api:1 >/dev/null 2>&1 || { docker tag alpine:3.22 localhost:5000/team/api:1 && docker push -q localhost:5000/team/api:1 >/dev/null; }
  if [ ! -f /root/lab/reg/offline/bundle.tar ]; then
    skopeo copy -q --src-tls-verify=false docker://localhost:5000/team/api:1 oci:/root/lab/reg/offline/layout:team/api:1
    tar -C /root/lab/reg/offline/layout -cf /root/lab/reg/offline/bundle.tar .
  fi
  EOF
  docker rm -f inside >/dev/null 2>&1
  docker run -d --name inside -p 5000:5000 registry:3 >/dev/null
  rm -rf /root/lab/reg/offline && mkdir -p /root/lab/reg/offline
checks:
  - name: inside has team/api:1 with node1's digest
    run: '[ "$(crane digest --insecure localhost:5000/team/api:1)" = "$(ssh node1 crane digest --insecure localhost:5000/team/api:1)" ] && echo same'
    expect: same
    within: 4
  - name: The bundle is on node2
    run: tar -tf /root/lab/reg/offline/bundle.tar | sed 's|^\./||' | grep -cx oci-layout
    expect: "1"
solution: |
  scp node1:/root/lab/reg/offline/bundle.tar /root/lab/reg/offline/bundle.tar
  mkdir -p /root/lab/reg/offline/layout
  tar -C /root/lab/reg/offline/layout -xf /root/lab/reg/offline/bundle.tar
  skopeo copy --dest-tls-verify=false oci:/root/lab/reg/offline/layout:team/api:1 docker://localhost:5000/team/api:1
```

```exercise
id: sync-list
title: Copy a list of images
prompt: |
  Write `/root/lab/reg/offline/sync.sh`, which reads image names from `/root/lab/reg/offline/images.txt`, one per line, such as `team/api:1`, and copies each one from the registry at `localhost:5000` into the OCI layout `/root/lab/reg/offline/many`, under the same name, with every platform. The checks run it and compare digests.
file: /root/lab/reg/offline/sync.sh
lang: shell
starter: |
  #!/bin/sh
  # copies every image listed in images.txt into the layout "many"
  set -e
  cd /root/lab/reg/offline
lint:
  - name: Reads images.txt
    match: images\.txt
  - name: Copies every platform
    match: (--multi-arch[ =]all|--all\b|-a\b)
before: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  docker pull -q alpine:3.22 >/dev/null
  docker pull -q busybox:1.36 >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
  docker tag alpine:3.22 localhost:5000/team/api:1 && docker push -q localhost:5000/team/api:1 >/dev/null
  docker tag busybox:1.36 localhost:5000/team/tools:2 && docker push -q localhost:5000/team/tools:2 >/dev/null
  mkdir -p /root/lab/reg/offline/multi && printf 'FROM alpine:3.22\nRUN echo multi > /multi\n' > /root/lab/reg/offline/multi/Dockerfile
  docker build -q -t localhost:5000/team/web:3 /root/lab/reg/offline/multi >/dev/null && docker push -q localhost:5000/team/web:3 >/dev/null
  printf 'team/api:1\nteam/tools:2\nteam/web:3\n' > /root/lab/reg/offline/images.txt
  rm -rf /root/lab/reg/offline/many
checks:
  - name: sync.sh copies every listed image with its digest
    run: |-
      sh /root/lab/reg/offline/sync.sh >/dev/null 2>&1
      for i in team/api:1 team/tools:2 team/web:3; do
        [ "$(skopeo inspect --raw oci:/root/lab/reg/offline/many:$i | sha256sum | cut -d' ' -f1)" = "$(crane digest --insecure localhost:5000/$i | cut -d: -f2)" ] && echo "$i same"
      done
    expect: |-
      team/api:1 same
      team/tools:2 same
      team/web:3 same
setup: mkdir -p /root/lab/reg/offline
solution: |
  #!/bin/sh
  # copies every image listed in images.txt into the layout "many"
  set -e
  cd /root/lab/reg/offline
  while read -r image; do
    [ -n "$image" ] || continue
    skopeo copy --multi-arch all --src-tls-verify=false "docker://localhost:5000/$image" "oci:/root/lab/reg/offline/many:$image"
  done < images.txt
```

```mistakes Common mistakes
- **Copying one platform of an image that is referenced by digest.** The index digest is not there on the other side; use `--multi-arch all`.
- **A layout ref name that is not an image name.** `docker load` names the image after it: `b1:latest`.
- **Re-compressing on the way.** Converting layers, for example to zstd, changes their digests and the manifest's.
- **Taring the directory instead of its contents.** The layout must be at the top of the archive.
- **Leaving the SBOM and signatures behind.** skopeo and crane copy the image only; `oras cp -r` brings its referrers.
```
