---
id: deleting-and-garbage-collection
title: Deleting images and reclaiming space
summary: "A registry that receives a build from every commit fills its disk. Deleting an image through the API frees nothing by itself: it removes a manifest, and the layers stay until garbage collection finds that nothing uses them. Delete by digest, run the collector safely, and understand why images with attestations need `--delete-untagged`."
minutes: 15
objectives:
  - Delete manifests by digest and tags by name, and predict which tags go with them
  - Reclaim space with registry garbage-collect while nothing writes to the registry
  - Explain why an index's children survive until --delete-untagged
sources:
  - title: "Distribution: garbage collection"
    url: https://distribution.github.io/distribution/about/garbage-collection/
  - title: "Distribution configuration: storage"
    url: https://distribution.github.io/distribution/about/configuration/#storage
resources:
  - title: "crane delete"
    url: https://github.com/google/go-containerregistry/blob/main/cmd/crane/doc/crane_delete.md
    kind: reference
    note: "Deletes a reference, resolving a tag to its digest for you."
  - title: Harbor tag retention
    url: https://goharbor.io/docs/main/working-with-projects/working-with-images/create-tag-retention-rules/
    kind: docs
    note: "Retention rules in a registry product, for comparison with a script."
---

## Two steps

Deleting from a registry happens in two steps, and only the second frees space:

1. **Delete manifests** through the API. The image disappears from pulls and tag lists. Its layers stay on disk: another manifest might use them.
2. **Collect garbage**: a separate command marks every blob that some manifest still uses, and removes the rest.

```console
$ docker exec registry du -sh /var/lib/registry
19.8M	/var/lib/registry
$ curl -s -o /dev/null -w '%{http_code}\n' -X DELETE localhost:5000/v2/team/app/manifests/sha256:…
202
$ docker exec registry du -sh /var/lib/registry
19.7M	/var/lib/registry
```

## Deleting manifests

Deletes must be allowed with `storage.delete.enabled`. The configuration file in registry:3 allows them; a registry that does not answers:

```console
$ curl -s -X DELETE localhost:5000/v2/x/y/manifests/sha256:2604…
{"errors":[{"code":"UNSUPPORTED","message":"The operation is unsupported."}]}
```

A DELETE names either a digest or a tag, and the two do different things:

- **By digest**, it deletes the manifest, and **every tag** that points to it.
- **By tag**, registry:3 removes only that tag. The manifest stays, and other tags on it keep working.

```console
$ curl -s localhost:5000/v2/lab/c/tags/list
{"name":"lab/c","tags":["1","2","latest"]}
$ curl -s -o /dev/null -w '%{http_code}\n' -X DELETE localhost:5000/v2/lab/c/manifests/2
202
$ curl -s localhost:5000/v2/lab/c/tags/list
{"name":"lab/c","tags":["1","latest"]}
$ curl -s -o /dev/null -w '%{http_code}\n' -X DELETE localhost:5000/v2/lab/c/manifests/sha256:2604…
202
$ curl -s localhost:5000/v2/lab/c/tags/list
{"name":"lab/c","tags":[]}
```

`1` and `latest` pointed to the same digest, so both went. Not every registry deletes by tag; the portable way is to resolve the tag with HEAD, as the previous lesson did, and delete the digest, knowing what else points to it. `crane delete` and `skopeo delete` do that for you.

The repository itself stays in the catalog, empty, after its last tag is gone.

```quiz
id: delete-digest
question: "`team/api:2.4.1`, `team/api:2.4` and `team/api:latest` are the same image. You DELETE `/v2/team/api/manifests/<its digest>`. What is left?"
options:
  - text: "None of the three tags"
    correct: true
  - text: "2.4 and latest: only the tag you looked up is deleted"
    why: "A delete by digest removes the manifest and every tag that points to it."
  - text: "All three, until garbage collection runs"
    why: "Tags go at once; garbage collection is about blobs."
explain: "Delete by digest when you mean the image; delete by tag, where supported, when you mean one name."
```

## Garbage collection

The collector is the `registry` binary's second command. It reads the same configuration, so it finds the same storage:

```console
$ docker exec registry registry garbage-collect --dry-run /etc/distribution/config.yml 2>/dev/null | tail -2
18 blobs marked, 2 blobs and 0 manifests eligible for deletion
blob eligible for deletion: sha256:…
```

`--dry-run` lists what would go. The debug lines of the image's default configuration go to standard error, which `2>/dev/null` drops.

It must not run while clients push: a blob uploaded during the mark phase, whose manifest is not written yet, looks unused and is deleted, and the push that follows fails or leaves a broken image. Two safe ways:

- **Stop the registry** and run the collector in a one-off container on the same volume. The image's entrypoint passes `garbage-collect` on to the binary:

  ```sh
  docker stop registry
  docker run --rm --volumes-from registry registry:3 garbage-collect /etc/distribution/config.yml
  docker start registry
  ```

- **Make it read-only** while the collector runs, so pulls keep working and pushes are refused with `405 Method Not Allowed`. The setting is a map, so as an environment variable it is given as JSON:

  ```sh
  docker run -d --name registry -p 5000:5000 -v registry-data:/var/lib/registry \
    -e 'REGISTRY_STORAGE_MAINTENANCE_READONLY={"enabled": true}' registry:3
  ```

  `REGISTRY_STORAGE_MAINTENANCE_READONLY_ENABLED=true` does not work: the registry exits with `panic: readonly config key must contain additional keys`.

Abandoned uploads are cleaned up by the registry itself: `Starting upload purge in 47m0s` in its log is that job, which by default removes uploads older than a week.

## Indexes and --delete-untagged

The dry run above found only 2 blobs to delete, after two 8 MB images were deleted. The images were built with BuildKit, so each tag pointed to an **index** whose children are the image manifest and an attestation manifest. Deleting the index left its children behind, untagged but still manifests, and everything they use stays marked:

```diagram registry-mark-and-sweep
The collector marks what tags reach. Deleting a tag's index leaves its children, untagged; only --delete-untagged sweeps them and their layers.
```

`--delete-untagged` also removes manifests that no tag reaches, while keeping the children of indexes that are still tagged:

```console
$ docker run --rm --volumes-from registry registry:3 garbage-collect /etc/distribution/config.yml 2>/dev/null | grep marked
18 blobs marked, 2 blobs and 0 manifests eligible for deletion
$ docker run --rm --volumes-from registry registry:3 garbage-collect --delete-untagged /etc/distribution/config.yml 2>/dev/null | grep marked
8 blobs marked, 10 blobs and 4 manifests eligible for deletion
$ docker exec registry du -sh /var/lib/registry
4.3M	/var/lib/registry
```

It also removes images pushed by digest only, with no tag, which some pipelines do on purpose. Know whether yours does before you add the flag.

```quiz
id: untagged-children
question: "You deleted `team/app:dev-1`, an image built with BuildKit, by digest, and ran `garbage-collect`. Its 8 MB layer is still on disk. Why?"
options:
  - text: "The deleted index's image manifest is still in the repository, untagged, and it uses the layer"
    correct: true
  - text: "Garbage collection needs a restart of the registry to take effect"
    why: "It deletes files directly; nothing needs a restart."
  - text: "Layers are only deleted after a week"
    why: "That is the upload purge, for abandoned uploads."
explain: "Run it again with --delete-untagged."
```

## Practice

```task
id: free-space
title: Clean up the dev builds
goal: |
  The registry **registry** on port 5000 holds `team/app:1`, `team/app:dev-1` and `team/app:dev-2`, each an image with attestations. Delete the two **dev** images and reclaim their space: their big layers must be gone from the disk. `team/app:1` must still pull, and the registry must be running at the end.
hints:
  - "Resolve each tag to its digest with a HEAD that accepts `application/vnd.oci.image.index.v1+json`, then DELETE that digest."
  - "Stop the registry, then `docker run --rm --volumes-from registry registry:3 garbage-collect --delete-untagged /etc/distribution/config.yml`."
setup: |
  mkdir -p /root/lab/reg/gc
  docker rm -f registry >/dev/null 2>&1
  docker volume rm registry-data >/dev/null 2>&1
  docker run -d --name registry -p 5000:5000 -v registry-data:/var/lib/registry -e REGISTRY_LOG_LEVEL=info registry:3 >/dev/null
  docker pull -q alpine:3.22 >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
  cd /root/lab/reg/gc
  printf 'FROM alpine:3.22\nRUN echo app > /app\n' > Dockerfile
  docker build -q -t localhost:5000/team/app:1 . >/dev/null && docker push -q localhost:5000/team/app:1 >/dev/null
  : > /root/lab/reg/gc/.dev-layers
  for t in dev-1 dev-2; do
    printf 'FROM alpine:3.22\nRUN head -c 8000000 /dev/urandom > /%s\n' $t > Dockerfile
    docker build -q -t localhost:5000/team/app:$t . >/dev/null && docker push -q localhost:5000/team/app:$t >/dev/null
    crane manifest --insecure --platform linux/$(docker version -f '{{.Server.Arch}}') localhost:5000/team/app:$t | jq -r '.layers[-1].digest' >> /root/lab/reg/gc/.dev-layers
    docker rmi localhost:5000/team/app:$t >/dev/null
  done
  rm -f Dockerfile
checks:
  - name: Only team/app:1 is left
    run: curl -s --max-time 3 localhost:5000/v2/team/app/tags/list
    expect: '{"name":"team/app","tags":["1"]}'
    within: 6
  - name: The dev layers are gone from the disk
    run: for d in $(cat /root/lab/reg/gc/.dev-layers); do h=${d#sha256:}; docker run --rm -v registry-data:/r alpine:3.22 test -e /r/docker/registry/v2/blobs/sha256/$(echo $h | cut -c1-2)/$h/data && echo "$d is still there"; done; echo checked
    expect: checked
  - name: team/app:1 still pulls, layers included
    run: rm -f /tmp/.app.tar && crane pull --insecure --platform linux/$(docker version -f '{{.Server.Arch}}') localhost:5000/team/app:1 /tmp/.app.tar && echo pulled
    expect: pulled
  - name: The registry is running
    run: docker inspect -f '{{.State.Running}}' registry
    expect: "true"
solution: |
  for t in dev-1 dev-2; do
    d=$(curl -sI -H 'Accept: application/vnd.oci.image.index.v1+json' -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/team/app/manifests/$t | tr -d '\r' | awk 'tolower($1) == "docker-content-digest:" {print $2}')
    curl -s -X DELETE localhost:5000/v2/team/app/manifests/$d
  done
  docker stop registry
  docker run --rm --volumes-from registry registry:3 garbage-collect --delete-untagged /etc/distribution/config.yml >/dev/null 2>&1
  docker start registry
```

```mistakes Common mistakes
- **Deleting and expecting free space.** The API removes manifests; only garbage collection removes blobs.
- **Collecting while pushes run.** Blobs of uploads in progress look unused and are deleted. Stop the registry or make it read-only.
- **Deleting by digest to remove one tag.** Every tag on that digest goes with it.
- **Forgetting --delete-untagged with BuildKit images.** The children of a deleted index keep their layers.
```
