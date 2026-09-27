---
id: save-load-and-remove
title: Saving, loading, and removing images
summary: Sometimes there is no registry in reach, and sooner or later the disk fills up. Learn to pack images into a file and unpack them elsewhere, and to remove images without breaking containers or deleting what you still need.
minutes: 14
objectives:
  - Save one or more images to a tar file, compressed or not, and load them back
  - Explain the difference between untagging and deleting an image
  - Handle the conflict when a container still uses an image
  - Find and prune dangling and unused images, and check disk use with `docker system df`
sources:
  - title: docker image save
    url: https://docs.docker.com/reference/cli/docker/image/save/
  - title: docker image load
    url: https://docs.docker.com/reference/cli/docker/image/load/
  - title: docker image rm
    url: https://docs.docker.com/reference/cli/docker/image/rm/
  - title: docker image prune
    url: https://docs.docker.com/reference/cli/docker/image/prune/
resources:
  - title: "Prune unused Docker objects"
    url: https://docs.docker.com/engine/manage-resources/pruning/
    kind: docs
    note: "Images, containers, volumes, networks and build cache: what each prune command removes and how to filter it."
  - title: "OCI image layout"
    url: https://github.com/opencontainers/image-spec/blob/main/image-layout.md
    kind: spec
    note: "The folder structure inside a docker save tar file: oci-layout, index.json and blobs."
  - title: "docker system df"
    url: https://docs.docker.com/reference/cli/docker/system/df/
    kind: reference
    note: "How much space images, containers, volumes and the build cache take, and how much is reclaimable."
---

## Images as files

`docker save` writes images, with all their layers and metadata, into a tar archive. `docker load` reads one back into another daemon's image store. No registry, no network: a USB stick or `scp` is enough. This is how images reach air-gapped machines, or get attached to a bug report.

```sh
mkdir -p /root/lab/m03
docker save -o /root/lab/m03/snapshot.tar learn/snapshot:1.0
ls -lh /root/lab/m03/snapshot.tar
tar -tf /root/lab/m03/snapshot.tar
```

```console
$ tar -tf /root/lab/m03/snapshot.tar
blobs/
blobs/sha256/
blobs/sha256/03d196005155eb0acb833f8291d0bc456aa8fa17efb9c3996c6c678a552ca39a
blobs/sha256/a44b7e5dc674654259e47d9d5f1fce65215a5b2215fe1918442a5821dc45ec22
blobs/sha256/c482d1dab9e3ca9ae2cf301e120d7a87d69ff3cda5f961925838783c0c7e14d2
blobs/sha256/c6dbbb8c0e9186fbc53731a2aad74e272e5e1036aba1b5d1716b8fd186a56d1b
index.json
manifest.json
oci-layout
```

The archive is an **OCI image layout**: the same blobs a registry would store, plus `index.json` naming the images. `manifest.json` is kept for older tools.

- Several images go into one file: `docker save -o bundle.tar alpine:3.22 busybox:latest`. Shared layers are stored once.
- Without `-o`, `docker save` writes to standard output, so you can compress on the fly: `docker save alpine:3.22 | gzip > alpine.tar.gz`.
- `docker load -i FILE` (or `docker load < FILE`) accepts plain and gzip-compressed archives, and prints what it loaded:

```console
$ docker load -i /root/lab/m03/snapshot.tar
Loaded image: learn/snapshot:1.0
```

```quiz
id: save-vs-export
question: You need to move `api:2.3` to a server with no internet access. What do you run on your machine?
options:
  - "`docker push api:2.3`"
  - text: "`docker save -o api.tar api:2.3`, then copy the file and run `docker load -i api.tar` on the server"
    correct: true
  - "`docker commit api:2.3 api.tar`"
  - "`docker cp api:2.3 api.tar`"
explain: Save and load move images as files, with their names, layers and configuration.
```

## Removing images

`docker rmi NAME` (or `docker image rm`) removes a **name**. What happens to the image itself depends on what else refers to it:

- If other tags point to the same image, only the name goes: `Untagged: learn/x:1`.
- If it was the last name, the image and any layers no other image needs are deleted too: `Untagged:` and `Deleted:` lines.
- If a **container** was created from it, even a stopped one, Docker refuses:

```console
$ docker run -d --name holder alpine:3.22 sleep 1d
$ docker rmi alpine:3.22
Error response from daemon: conflict: unable to delete alpine:3.22 (must be forced) - container 58c158e9d02e is using its referenced image 276d81b17684
```

The clean fix is to remove the containers first, then the image. `docker rmi -f` **untags** the image anyway, but the layers stay as long as the container exists, and `docker ps` then shows the container's image as a bare ID. Forcing rarely achieves what you wanted.

The conflict only appears when you remove the **last** name. If `learn/base:1` also points to the same image, `docker rmi alpine:3.22` simply untags `alpine:3.22`, even while a container uses the image, because nothing is deleted.

```quiz
id: rmi-shared
question: "`alpine:3.22` and `learn/base:1` point to the same image. What does `docker rmi learn/base:1` do?"
options:
  - text: Removes only the name `learn/base:1`
    correct: true
  - Deletes the image, so `alpine:3.22` disappears too
  - Fails because the image has two names
  - Deletes the layers but keeps the names
explain: The image is deleted only when its last name goes, and only if no container uses it.
```

## Dangling and unused images

A **dangling** image has no name left. It appears when you build or pull a new image under an existing name: the name moves, and the old image is left without one. Docker Engine 29 shows them as `<untagged>`; older versions show `<none>:<none>`.

```sh
docker images -f dangling=true
docker image prune
docker image prune -a
docker system df
```

| Command | Removes |
| --- | --- |
| `docker image prune` | dangling images only |
| `docker image prune -a` | every image not used by any container, **including ones you pulled on purpose** |
| `docker image prune -a --filter until=24h` | the same, but only images older than 24 hours |

Both ask for confirmation. `-f` skips the prompt, which is what scripts use. `docker system df` shows the space used by images, containers, volumes and the build cache, and how much of it is reclaimable.

```warning Prune -a in shared environments
`docker image prune -a` on a build server deletes every cached base image, so the next builds download everything again. Prefer plain `prune`, or add an `until` filter.
```

```command
id: prune-dangling
question: Remove all dangling images without being asked for confirmation.
accept:
  - docker image prune -f
  - docker image prune --force
  - docker image prune -f --filter dangling=true
pattern: '^docker image prune (-f|--force)( --filter dangling=true)?$'
```

```mistakes
- **Forcing `rmi` to get rid of an image in use.** Remove the container first.
- **Running `docker image prune -a` casually.** It deletes every image no container uses.
- **Expecting `docker save` to include containers or volumes.** It saves images only.
- **Confusing `save` with `export`.** `docker export` flattens a container's filesystem and drops the image metadata.
```

## Practice

```task
id: save-load
title: Move an image through a file
goal: Save `learn/snapshot:1.0` to `/root/lab/m03/snapshot.tar`, remove the image from your store, then load it back from the file and run it.
hints:
  - "`docker rmi learn/snapshot:1.0` may complain that a container uses it. Remove `snap-src` first."
setup: |
  docker image inspect learn/snapshot:1.0 >/dev/null 2>&1 || { docker rm -f snap-src >/dev/null 2>&1; docker run --name snap-src alpine:3.22 sh -c 'echo "committed layer" > /snapshot.txt' && docker commit -c 'CMD ["cat", "/snapshot.txt"]' snap-src learn/snapshot:1.0 >/dev/null; }
  mkdir -p /root/lab/m03
checks:
  - name: snapshot.tar is an image archive
    run: tar -tf /root/lab/m03/snapshot.tar | grep -c -E '^(index|manifest)\.json$'
    match: '[12]'
  - name: The image was loaded back and runs
    run: docker run --rm learn/snapshot:1.0
    expect: committed layer
  - name: It was removed and loaded in between
    run: docker events --since 60m --until "$(( $(date +%s) + 1 ))" --filter type=image --filter event=load --format '{{.Action}}' | head -1
    expect: load
solution: |
  mkdir -p /root/lab/m03
  docker save -o /root/lab/m03/snapshot.tar learn/snapshot:1.0
  docker rm -f snap-src
  docker rmi learn/snapshot:1.0
  docker load -i /root/lab/m03/snapshot.tar
  docker run --rm learn/snapshot:1.0
```

```task
id: rmi-conflict
title: Remove an image that is in use
goal: |
  The button below creates `learn/holdme:1`, an image with no other name, and a container named `holder` that runs it. Try `docker rmi learn/holdme:1` and read the error. Then remove the image properly, so that it is really **deleted**, not just untagged.
hints:
  - Find every container created from it with `docker ps -a --filter ancestor=learn/holdme:1`.
  - "`docker rmi -f` would only untag it while `holder` exists."
setup: |
  docker rm -f holder >/dev/null 2>&1; docker rmi learn/holdme:1 >/dev/null 2>&1
  docker run --name holdme-src alpine:3.22 sh -c 'echo held > /held.txt' >/dev/null && docker commit holdme-src learn/holdme:1 >/dev/null && docker rm holdme-src >/dev/null
  docker run -d --name holder learn/holdme:1 sleep 1d >/dev/null
checks:
  - name: learn/holdme:1 and holder are gone
    run: echo "$(docker image ls -q learn/holdme:1 | wc -l) $(docker ps -aq --filter name=^holder$ | wc -l)"
    expect: 0 0
  - name: The image was deleted, not only untagged
    run: |
      since=$(( $(date +%s) - 3600 )); until=$(( $(date +%s) + 1 ))
      id=$(docker events --since $since --until $until --filter type=image --filter event=untag --format '{{.Actor.ID}} {{.Actor.Attributes.name}}' | grep ' learn/holdme:1$' | tail -1 | cut -d' ' -f1)
      [ -n "$id" ] && docker events --since $since --until $until --filter type=image --filter event=delete --format '{{.Actor.ID}}' | grep -qx "$id" && echo deleted
    expect: deleted
solution: |
  docker rmi learn/holdme:1
  docker rm -f $(docker ps -aq --filter ancestor=learn/holdme:1)
  docker rmi learn/holdme:1
```

```exercise
id: bundle-script
title: Bundle images for an offline machine
prompt: |
  Write a script that saves `alpine:3.22` and `busybox:latest` into **one gzip-compressed** archive at `/root/lab/m03/bundle.tar.gz`, pulling them first if they are missing. The checker then loads the archive to prove it works.
file: /root/lab/m03/bundle.sh
lang: shell
starter: |
  #!/bin/sh
  set -e
  mkdir -p /root/lab/m03
lint:
  - name: Uses docker save
    match: 'docker (image )?save'
  - name: Compresses with gzip
    match: 'gzip'
before: rm -f /root/lab/m03/bundle.tar.gz; sh /root/lab/m03/bundle.sh >/dev/null 2>&1
checks:
  - name: bundle.tar.gz is valid gzip
    run: gzip -t /root/lab/m03/bundle.tar.gz && echo gzip-ok
    expect: gzip-ok
  - name: It holds both images
    run: gzip -dc /root/lab/m03/bundle.tar.gz | tar -xOf - manifest.json | jq -r '.[].RepoTags[]' | sort | tr '\n' ' '
    expect: alpine:3.22 busybox:latest
  - name: docker load accepts it
    run: docker load -i /root/lab/m03/bundle.tar.gz | grep -c '^Loaded image'
    expect: "2"
solution: |
  #!/bin/sh
  set -e
  mkdir -p /root/lab/m03
  docker pull -q alpine:3.22 >/dev/null
  docker pull -q busybox:latest >/dev/null
  docker save alpine:3.22 busybox:latest | gzip > /root/lab/m03/bundle.tar.gz
```
