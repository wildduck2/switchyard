---
id: imagetools
title: Manifest lists with imagetools
summary: "`docker buildx imagetools` works on indexes in the registry itself, without pulling anything. Learn to inspect an index and each image in it, merge images built on different machines into one tag, add, drop and annotate platforms, and copy an image between repositories and registries with its digest intact."
minutes: 34
objectives:
  - Inspect an index and its images with `imagetools inspect`, `--raw` and `--format`
  - Merge single-platform images into one multi-platform tag with `imagetools create`
  - Add and filter platforms, and annotate an index
  - Copy an image between repositories and registries without changing its digest
  - Build a list up platform by platform with `manifest create --amend`, and know what `manifest push --purge` removes and what it leaves in the registry
  - Fill in a missing platform field with `manifest annotate`, and see why it cannot be trusted to correct one
sources:
  - title: docker buildx imagetools create
    url: https://docs.docker.com/reference/cli/docker/buildx/imagetools/create/
  - title: docker buildx imagetools inspect
    url: https://docs.docker.com/reference/cli/docker/buildx/imagetools/inspect/
  - title: "Multi-platform builds with GitHub Actions: distribute the build across runners"
    url: https://docs.docker.com/build/ci/github-actions/multi-platform/#distribute-build-across-multiple-runners
resources:
  - title: "Image and registry exporters"
    url: https://docs.docker.com/build/exporters/image-registry/
    kind: reference
    note: "Every option of --output type=image, including push-by-digest and name-canonical."
  - title: "OCI image annotations"
    url: https://github.com/opencontainers/image-spec/blob/main/annotations.md
    kind: spec
    note: "The predefined org.opencontainers.image.* keys, such as source, description and licenses."
  - title: "docker manifest"
    url: https://docs.docker.com/reference/cli/docker/manifest/
    kind: reference
    note: "An older, experimental command for manifest lists. imagetools does the same work, attestations included."
---

## Working in the registry

`docker buildx imagetools` reads and writes indexes in a registry. It pulls nothing into the image store: to build a new index, it only writes the index, and copies whatever blobs the destination does not already have straight from the source registry. That makes it the tool for two jobs, merging images built separately into one tag, and copying images from one name to another.

Here two images were built and pushed one platform at a time, as two machines would, from a Dockerfile with `FROM alpine:3.22` and `CMD ["uname", "-m"]`:

```sh runnable
docker build --platform linux/amd64 -t localhost:5000/learn/hi:amd64 --push .
docker build --platform linux/arm64 -t localhost:5000/learn/hi:arm64 --push .
```

`inspect` shows what the registry holds for a name. Each push is an index of its own, holding the image and its attestation:

```console runnable
$ docker buildx imagetools inspect localhost:5000/learn/hi:amd64
Name:      localhost:5000/learn/hi:amd64
MediaType: application/vnd.oci.image.index.v1+json
Digest:    sha256:6bedbea4ce3487da3968ad1122d331390a0165689b8a702df33910a620823850

Manifests:
  Name:        localhost:5000/learn/hi:amd64@sha256:cab6bbd83517d080ac26fa31cdd02682535d1346b6bf29d7d1ce650a742679fb
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    linux/amd64

  Name:        localhost:5000/learn/hi:amd64@sha256:53dcc4af078907fad7d930fa71230e582571641422b5716f86244bbf770832d5
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    unknown/unknown
```

`--raw` prints the index's JSON, as the previous lesson did with `jq`. `--format` takes a Go template over the index and the configs of its images, with `.Manifest` for the index and `.Image` for the configs, keyed by platform:

```console runnable
$ docker buildx imagetools inspect alpine:3.22 --format '{{json .Image}}' | jq -c keys
["linux/386","linux/amd64","linux/arm/v6","linux/arm/v7","linux/arm64","linux/ppc64le","linux/riscv64","linux/s390x"]
$ docker buildx imagetools inspect alpine:3.22 --format '{{(index .Image "linux/arm64").Config.Cmd}}'
[/bin/sh]
```

## The older command: `docker manifest`

`imagetools` is not the only way to build an index by hand. The Engine CLI has carried
`docker manifest` since before Buildx existed, and it is still there:

```console runnable
$ docker manifest --help
Usage:  docker manifest COMMAND

EXPERIMENTAL:
  docker manifest is an experimental feature.
  Experimental features provide early access to product functionality. These
  features may change between releases without warning, or can be removed from a
  future release.

Commands:
  annotate    Add additional information to a local image manifest
  create      Create a local manifest list for annotating and pushing to a registry
  inspect     Display an image manifest, or manifest list
  push        Push a manifest list to a repository
  rm          Delete one or more manifest lists from local storage
```

Five subcommands, and the shape of the work is different from `imagetools`:

- **It is a two-step, stateful workflow.** `create` builds the list in **local storage**, which is
  the CLI's own wording - `docker manifest rm` is documented as "Delete one or more manifest lists
  from local storage". `annotate` edits it there and `push` sends it to the registry, so nothing
  reaches the registry until you push, and a list you forget to push sits on the client until `rm`
  removes it. `imagetools create` writes the index straight into the registry in one command and
  keeps nothing locally.
- **The EXPERIMENTAL banner is in the help, not in the output.** The reference carries the same
  warning - "This command is experimental. Experimental features are intended for testing and
  feedback as their functionality or design may change between releases without warning or can be
  removed entirely in a future release" - but a subcommand that actually runs prints no banner at
  all. Counted, with each call's exit status beside it:

  ```console
  docker manifest inspect --insecure localhost:5000/lab/mf:amd64   exit=0  EXPERIMENTAL lines: 0
  docker manifest inspect --insecure localhost:5000/lab/mf:multi   exit=0  EXPERIMENTAL lines: 0
  docker manifest --help                                           exit=0  EXPERIMENTAL lines: 5
  docker manifest rm localhost:5000/lab/mf:multi                   exit=0  EXPERIMENTAL lines: 0
  ```

  Every one exited 0, which is what makes the zeros worth anything - a command that errors may
  never reach the point of printing a banner. `inspect` opens with the JSON and nothing else:

  ```console runnable
  $ docker manifest inspect --insecure localhost:5000/lab/mf:multi | head -2
  {
     "schemaVersion": 2,
  ```

  So nothing warns you at the point of use. It still works; the banner is the warning, and you
  have to go looking for it.
- **`annotate` sets the platform fields by hand.** Its five options are `--os`, `--arch`,
  `--variant`, `--os-version` and `--os-features`. With `imagetools`, the platform comes from each
  source image's own config, so there is nothing to type and nothing to mistype.

### The two-step workflow, run

Two single-platform images in a registry, and `create` on them. Note what the registry has
afterwards, which is the whole point of the word "local":

```console runnable
$ docker manifest create --insecure localhost:5000/lab/mf:multi \
    localhost:5000/lab/mf:amd64 localhost:5000/lab/mf:arm64
Created manifest list localhost:5000/lab/mf:multi
$ curl -s -o /dev/null -w '%{http_code}\n' http://localhost:5000/v2/lab/mf/manifests/multi
404
$ curl -s http://localhost:5000/v2/lab/mf/tags/list | jq -c '.tags | sort'
["amd64","arm64"]
```

The list exists and the registry has never heard of it. It is on the client, in files named after
the reference:

```console runnable
$ find <HOME>/.docker/manifests -type f
<HOME>/.docker/manifests/localhost-5000_lab_mf-multi/localhost-5000_lab_mf-amd64
<HOME>/.docker/manifests/localhost-5000_lab_mf-multi/localhost-5000_lab_mf-arm64
```

`annotate` edits those files. The arm64 entry before and after `--variant v8`:

```console
{"ref":"mf:arm64","platform":{"architecture":"arm64","os":"linux"}}
{"ref":"mf:arm64","platform":{"architecture":"arm64","os":"linux","variant":"v8"}}
```

Nothing has reached the registry yet. `push` is what does, and the variant typed in by hand is
what a different tool reads back out:

```console runnable
$ docker manifest push --insecure localhost:5000/lab/mf:multi
sha256:83f623112b7bf4d5b601eb7a24bc94f1c705b78ae7ed5c7bf8394b89bd1c62ae
$ crane manifest --insecure localhost:5000/lab/mf:multi | jq -c '{mediaType, entries: [.manifests[] | "\(.platform.os)/\(.platform.architecture)\(if .platform.variant then "/" + .platform.variant else "" end)"]}'
{"mediaType":"application/vnd.oci.image.index.v1+json","entries":["linux/amd64","linux/arm64/v8"]}
```

And `rm` takes away the local copy only - the pushed index is not its business:

```console runnable
$ docker manifest rm localhost:5000/lab/mf:multi      # local lists: 1 -> 0
$ curl -s -o /dev/null -w '%{http_code}\n' http://localhost:5000/v2/lab/mf/manifests/multi
200
```

One more thing this needs that the lesson above does not mention. The source images have to be
plain image manifests. Built with attestations on - the default - even a single-platform push is an
index, and `create` refuses it outright:

```console
localhost:5000/lab/mf:amd64 is a manifest list
```

`--provenance=false --sbom=false` on those builds is what makes them ordinary manifests.
`imagetools create` has no such restriction, which is one more reason it is the command to reach
for.

#### The two flags that decide what is left behind

`create` will not touch a list that already exists, and the refusal names the flag that lets it:

```console runnable
$ docker manifest create --insecure localhost:5000/lab/mf:multi localhost:5000/lab/mf:amd64
Created manifest list localhost:5000/lab/mf:multi
$ docker manifest create --insecure localhost:5000/lab/mf:multi localhost:5000/lab/mf:arm64; echo "exit=$?"
refusing to amend an existing manifest list with no --amend flag
exit=1
$ docker manifest create --insecure --amend localhost:5000/lab/mf:multi localhost:5000/lab/mf:arm64
Created manifest list localhost:5000/lab/mf:multi
$ docker manifest inspect --insecure localhost:5000/lab/mf:multi | grep -E "architecture|\"os\""
            "architecture": "amd64",
            "os": "linux"
            "architecture": "arm64",
            "os": "linux"
```

`-a, --amend  Amend an existing manifest list` - it adds to the list instead of replacing it, which
is how a list is built up one platform at a time, perhaps as each architecture's build finishes.
The amending `create` printed the same `Created manifest list` line as the first one, and the list
now holds both.

That "local storage" has a shape on disk worth seeing: one directory per list, one file per source
manifest, each named after its reference with `:` and `/` flattened to `-` and `_`:

```console runnable
$ find /home/learner/.docker/manifests -type f | sort
/home/learner/.docker/manifests/localhost-5000_lab_mf-multi/localhost-5000_lab_mf-amd64
/home/learner/.docker/manifests/localhost-5000_lab_mf-multi/localhost-5000_lab_mf-arm64
```

Which is what makes `--purge` concrete - `-p, --purge  Remove the local manifest list after push`:

```console runnable
$ docker manifest push --insecure --purge localhost:5000/lab/mf:multi
sha256:c97f697890db7fa3c72c01f96d9950f52135d329d9da7497b69c9961163e7e42
$ find /home/learner/.docker/manifests -type f | wc -l
0
$ ls /home/learner/.docker/manifests | wc -l
0
$ docker buildx imagetools inspect --raw localhost:5000/lab/mf:multi | grep -c architecture
2
$ docker manifest push --insecure localhost:5000/lab/mf:multi; echo "exit=$?"
No such manifest: localhost:5000/lab/mf:multi
exit=1
```

The push worked, the registry holds both architectures, and the local copy is gone - the directory
too, not only the files inside it. A second push has nothing left to send and says so at exit 1.
Without the flag the local list survives its own push, and the push can be repeated:

```console runnable
$ docker manifest push --insecure localhost:5000/lab/mf:keep
sha256:c97f697890db7fa3c72c01f96d9950f52135d329d9da7497b69c9961163e7e42
$ find /home/learner/.docker/manifests -type f | wc -l
2
$ docker manifest push --insecure localhost:5000/lab/mf:keep
sha256:c97f697890db7fa3c72c01f96d9950f52135d329d9da7497b69c9961163e7e42
```

`keep` was created from both manifests in one command while `multi` was amended into shape, and
every push of either printed the same digest. An index is content-addressed: two lists assembled
from the same two manifests **are** the same index, however they were built, and the tag is the
only thing that differs.

So `--purge` is `push` followed by the `rm` above, in one command, and it is the better habit for a
publish you only do once - the local list is state that stops mattering the moment it is pushed,
and a list left lying around is a list that can be pushed again later with contents you have
forgotten.

#### The one thing this command does that `imagetools` cannot

While a list is still local, `annotate` edits the platform block of one entry in it:

```console runnable
$ docker manifest annotate --help
Usage:  docker manifest annotate [OPTIONS] MANIFEST_LIST MANIFEST

Add additional information to a local image manifest

Options:
      --arch string           Set architecture
      --os string             Set operating system
      --os-features strings   Set operating system feature
      --os-version string     Set operating system version
      --variant string        Set architecture variant
```

Two references, the list first and then the entry inside it. A freshly created list carries only
what the source manifests declared, which is an architecture and an OS:

```console runnable
$ docker manifest inspect --insecure localhost:5000/lab/ann:multi | grep -A5 '"platform"'
         "platform": {
            "architecture": "amd64",
            "os": "linux"
         }
      },
```

`--variant` fills in the field `arm64` images often leave out:

```console runnable
$ docker manifest annotate localhost:5000/lab/ann:multi localhost:5000/lab/ann:arm64 \
    --os linux --arch arm64 --variant v8
$ docker manifest inspect --insecure localhost:5000/lab/ann:multi | grep -A6 '"platform"'
         "platform": {
            "architecture": "arm64",
            "os": "linux",
            "variant": "v8"
         }
```

Nothing is printed on success, and no `--insecure` is needed — the list it edits is on disk, so
this command talks to no registry at all. The other two fields land under names that are not quite
the flags that set them:

```console runnable
$ docker manifest annotate localhost:5000/lab/ann:multi localhost:5000/lab/ann:amd64 \
    --os linux --arch amd64 --os-version 5.15 --os-features labfeature
$ docker manifest inspect --insecure localhost:5000/lab/ann:multi | grep -A8 '"architecture": "amd64"'
            "architecture": "amd64",
            "os": "linux",
            "os.version": "5.15",
            "os.features": [
               "labfeature"
            ]
         }
```

`--os-version` writes `os.version` and `--os-features` writes `os.features`, with dots, because
those are the spec's names for them. `os-features` is a list, so it takes a comma-separated value
and repeats.

Both references have to be right, and there is only one message for getting either of them wrong:

```console runnable
$ docker manifest annotate localhost:5000/lab/ann:multi localhost:5000/lab/ann:nosuch --arch s390x
manifest for image localhost:5000/lab/ann:nosuch does not exist in localhost:5000/lab/ann:multi
$ echo $?
1
$ docker manifest annotate localhost:5000/lab/nolist:multi localhost:5000/lab/ann:amd64 --arch amd64
manifest for image localhost:5000/lab/ann:amd64 does not exist in localhost:5000/lab/nolist:multi
$ echo $?
1
```

The second list does not exist at all, and the error still blames the entry. So an `annotate` that
fails this way is telling you one of the two references is wrong, not which — check the list name
first, since a typo there is the one that produces this while looking fine.

#### It will write a platform that is not true

This is the part to be careful with. Nothing checks the annotation against the image:

```console runnable
$ docker manifest annotate localhost:5000/lab/ann:multi localhost:5000/lab/ann:amd64 --os linux --arch s390x
$ echo $?
0
$ docker manifest inspect --insecure localhost:5000/lab/ann:multi | grep '"architecture"'
            "architecture": "s390x",
            "architecture": "arm64",
```

An `amd64` image is now listed as `s390x`, at exit 0 and with no warning. The annotation is
metadata in the index, not anything read out of the image, and `push` sends it as given:

```console runnable
$ docker manifest push --insecure localhost:5000/lab/ann:multi
sha256:9531d152df1a0d9a27f5baa5d17c84c749189f17abb519a91aab16aec0a38b26
$ docker buildx imagetools inspect localhost:5000/lab/ann:multi
Name:      localhost:5000/lab/ann:multi
  Name:       localhost:5000/lab/ann:multi@sha256:cab6bbd83517d080ac26fa31cdd02682535d1346b6bf29d7d1ce650a742679fb
  Platform:   linux/s390x
  Name:       localhost:5000/lab/ann:multi@sha256:bef69a77b981ca893d7fd6508b8c2bd71162dade8d3f299c2961f251cfb8713e
  Platform:   linux/arm64/v8
```

A machine on `s390x` pulling this tag now gets an `amd64` image and fails to run it, with nothing
in the registry to say why — the index is internally consistent and the manifest it points at is
real. The failure surfaces on someone else's machine, long after the push.

The edit lives in the local file until then, which is where to look if you are unsure what a list
is about to carry:

```console runnable
$ grep -o '"architecture":"[a-z0-9]*"' /home/learner/.docker/manifests/localhost-5000_lab_ann-two/localhost-5000_lab_ann-amd64
"architecture":"s390x"
```

So the honest use for `annotate` is filling in what a source manifest left blank — a `variant`, an
`os.version` for a Windows image whose build number matters — and not correcting what it declared.
If an entry's architecture looks wrong, the image is the thing to fix.

So `docker manifest inspect` is a fine way to look at an index from a shell that has no Buildx,
and `annotate` is the one writing command with no `imagetools` equivalent, since `imagetools
create` takes every platform field from the images themselves and gives you no way to say
otherwise. For everything else that writes, prefer `imagetools create`: one step, no local state,
and platform data that cannot disagree with the image it describes.

## Merging images into one tag

`imagetools create` writes a new index from the images it is given, and pushes it under each `-t`:

```console runnable
$ docker buildx imagetools create -t localhost:5000/learn/hi:1 localhost:5000/learn/hi:amd64 localhost:5000/learn/hi:arm64
#1 0.000 copying sha256:53dcc4af078907fad7d930fa71230e582571641422b5716f86244bbf770832d5 from localhost:5000/learn/hi:amd64 to localhost:5000/learn/hi
#1 0.000 copying sha256:cab6bbd83517d080ac26fa31cdd02682535d1346b6bf29d7d1ce650a742679fb from localhost:5000/learn/hi:amd64 to localhost:5000/learn/hi
#1 0.000 copying sha256:bef69a77b981ca893d7fd6508b8c2bd71162dade8d3f299c2961f251cfb8713e from localhost:5000/learn/hi:arm64 to localhost:5000/learn/hi
#1 0.017 pushing sha256:b8f0c155eeb540f3db6d7b536a676247ae9c6df6e96b5787302e9421624fac6d to localhost:5000/learn/hi:1
#1 DONE 0.0s
```

```diagram imagetools-merge
```

The new index lists four entries: the amd64 image, its attestation, the arm64 image and its attestation. The images keep their digests, `cab6bbd83517…` for amd64 as before, because nothing was rebuilt. A source can be a tag, as here, or a digest, `name@sha256:…`.

`--dry-run` prints the index JSON instead of pushing it, which is a safe way to check a command first.

```quiz
id: create-pulls
question: "`docker buildx imagetools create -t reg/app:1 reg/app:amd64 reg/app:arm64` runs on a laptop. What lands in the laptop's image store?"
options:
  - text: Nothing
    correct: true
  - text: "Both images, so it can push them"
    why: "imagetools works on the registry. It writes the index there, and copies blobs from registry to registry."
  - text: "The image for the laptop's own platform"
    why: "It never uses the image store, not even for one platform."
  - text: "A tag `reg/app:1` without layers"
    why: "The tag is created in the registry only. `docker image ls` shows nothing new."
explain: "That is why imagetools is fast, and why its sources must be in a registry."
```

## Adding, dropping and annotating

Three options change what goes into the new index:

- **`--append`** adds the sources to what the `-t` tag already holds, instead of replacing it:

  ```console runnable
  $ docker buildx imagetools create --append -t localhost:5000/learn/hi:1 localhost:5000/learn/hi:armv7
  $ docker buildx imagetools inspect localhost:5000/learn/hi:1 | awk '/Platform:/ {print $2}'
  linux/amd64
  unknown/unknown
  linux/arm64
  unknown/unknown
  linux/arm/v7
  unknown/unknown
  ```

- **`-p` / `--platform`** keeps only the platforms you name, with their attestations. `-p linux/arm64` on `hi:1` gives back an index with the same digest as `hi:arm64`, because it is the same index.
- **`--annotation 'index:KEY=VALUE'`** writes an annotation on the new index. The `index:` prefix is required; without it, `imagetools` answers `ERROR: "" annotations are not supported yet`.

```console runnable
$ docker buildx imagetools create -p linux/amd64 -p linux/arm64 \
    --annotation 'index:org.opencontainers.image.source=https://github.com/example/hi' \
    -t localhost:5000/prod/hi:2 localhost:5000/learn/hi:1
$ docker buildx imagetools inspect --raw localhost:5000/prod/hi:2 | jq -c .annotations
{"org.opencontainers.image.source":"https://github.com/example/hi"}
```

`create` does not check what it merges. Given two `linux/amd64` images, it writes both into the index without a word, and a pull takes the first one listed.

## Copying between repositories and registries

With one source and no filter, `create` copies the index as it is, so the copy has the same digest. That is how an image is **promoted**, from a test repository to a production one, or from Docker Hub into your own registry, with all its platforms and attestations:

```console runnable
$ docker buildx imagetools create -t localhost:5000/prod/hi:1 localhost:5000/learn/hi:1
$ docker buildx imagetools create -t localhost:5000/mirror/alpine:3.22 alpine:3.22
#1 0.000 copying sha256:d66f3df088e46ca480666689c2011bbf82726fd784997d4c0c31693d0e726105 from docker.io/library/alpine:3.22 to localhost:5000/mirror/alpine
…
#1 9.614 pushing sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 to localhost:5000/mirror/alpine:3.22
```

The mirror's `alpine:3.22` has the index digest Docker Hub's has, `5291449c3df7…`, so a deployment pinned to that digest gets the same image from either.

Doing the same with `pull`, `tag` and `push` goes through the image store, which holds only some platforms. Docker then pushes the one for its own platform, as a plain manifest with that image's digest, and says so:

```console runnable
$ docker pull -q localhost:5000/mirror/alpine:3.22
$ docker tag localhost:5000/mirror/alpine:3.22 localhost:5000/prod/alpine:3.22
$ docker push localhost:5000/prod/alpine:3.22
…
 Info -> Not all multiplatform-content is present and only the available single-platform image was pushed
         sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 -> sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
```

```command
id: raw-index
question: "Print the raw JSON of the index behind `localhost:5000/learn/hi:1`."
accept:
  - docker buildx imagetools inspect --raw localhost:5000/learn/hi:1
  - docker buildx imagetools inspect localhost:5000/learn/hi:1 --raw
pattern: '^docker buildx imagetools inspect (--raw localhost:5000/learn/hi:1|localhost:5000/learn/hi:1 --raw)$'
placeholder: docker buildx imagetools …
```

## One platform per machine

Big multi-platform builds often run each platform on a machine of that platform, such as one CI runner per architecture, then merge the results. Each runner pushes its image **by digest**, without a tag, so that no runner's push overwrites another's, and writes the digest to a metadata file:

```sh runnable
docker buildx build --builder ci --platform linux/amd64 \
  --output type=image,name=localhost:5000/learn/app,push-by-digest=true,name-canonical=true,push=true \
  --metadata-file amd64.json .
jq -r '."containerimage.digest"' amd64.json
```

One last job merges the digests into the tag:

```sh runnable
docker buildx imagetools create -t localhost:5000/learn/app:1 \
  localhost:5000/learn/app@sha256:e4314a66cccb… localhost:5000/learn/app@sha256:ad2e1284995c…
```

Until then, the repository holds no tag at all. `push-by-digest` needs a builder of its own, here `ci`, created with the `docker-container` driver and `--driver-opt network=host`, so that its container reaches this host's `localhost:5000`. The default builder answers `push-by-digest is currently not implemented for docker driver, please create a new builder instance`. The next lesson covers builders and their drivers.

```quiz
id: same-digest
question: "You merge `app:amd64` and `app:arm64` into `app:1` with `imagetools create`. How does the digest of the amd64 image inside `app:1` compare with the one inside `app:amd64`?"
options:
  - text: It is the same
    correct: true
  - text: It is new, because the image was pushed again
    why: "The image manifest is unchanged, so its digest is too. Only the index is new."
  - text: It is new, because the index annotations changed
    why: "Annotations on the index change the index's digest, never the digests of the images in it."
  - text: "`app:1` holds no digests, only tags"
    why: "An index names every entry by digest."
explain: "A digest is a hash of the bytes, and `create` does not touch the images' bytes."
```

```mistakes Common mistakes
- **Naming a local image as a source.** imagetools only reads registries, so `hi-local` means Docker Hub's `library/hi-local`, and fails with `pull access denied`. Push first.
- **Merging two images of the same platform.** Nothing warns, and pulls take the first.
- **Leaving out `-t`.** `create` refuses with `can't push with no tags specified, please set --tag or --dry-run`.
- **Annotating without the `index:` prefix.** `imagetools create` only annotates the index, and says so.
- **Promoting with `pull`, `tag` and `push`.** Unless the host holds every platform, only its own goes, under a new digest. `imagetools create` copies registry to registry, digest intact.
```

## Practice

```task
id: merge
title: Two builds, one tag
goal: |
  The button below pushes `localhost:5000/learn/hi:amd64` and `localhost:5000/learn/hi:arm64`, one image each. Merge them into `localhost:5000/learn/hi:1`, without building anything.
hints:
  - "`docker buildx imagetools create -t NEW SOURCE…`"
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  for i in 1 2 3 4 5; do curl -s localhost:5000/v2/ >/dev/null && break; sleep 1; done
  mkdir -p /home/learner/lab/mp/hi && cd /home/learner/lab/mp/hi
  [ -f id.txt ] || head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n' > id.txt
  printf 'FROM alpine:3.22\nCOPY id.txt /\nCMD ["uname", "-m"]\n' > Dockerfile
  for a in amd64 arm64; do docker build -q --platform linux/$a -t localhost:5000/learn/hi:$a --push . >/dev/null 2>&1; done
checks:
  - name: hi:1 holds a linux/amd64 and a linux/arm64 image
    run: docker buildx imagetools inspect localhost:5000/learn/hi:1 | awk '/Platform:/ && $2 != "unknown/unknown" {print $2}' | sort | paste -sd' '
    expect: linux/amd64 linux/arm64
  - name: They are the images pushed as hi:amd64 and hi:arm64
    run: |
      img() { docker buildx imagetools inspect --raw localhost:5000/learn/hi:$1 | jq -r '.manifests[] | select(.platform.os != "unknown") | .digest' | sort; }
      { img amd64; img arm64; } | sort > /tmp/want.txt
      img 1 | cmp -s - /tmp/want.txt && echo same
    expect: same
solution: |
  docker buildx imagetools create -t localhost:5000/learn/hi:1 localhost:5000/learn/hi:amd64 localhost:5000/learn/hi:arm64
```

```task
id: append-armv7
title: One more platform
goal: |
  The button below pushes `localhost:5000/learn/hi:armv7`, for `linux/arm/v7`, and makes sure `hi:1` exists. Add the armv7 image to `localhost:5000/learn/hi:1`, keeping the two it has.
hints:
  - "`--append` adds to what the tag already holds."
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  for i in 1 2 3 4 5; do curl -s localhost:5000/v2/ >/dev/null && break; sleep 1; done
  mkdir -p /home/learner/lab/mp/hi && cd /home/learner/lab/mp/hi
  [ -f id.txt ] || head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n' > id.txt
  printf 'FROM alpine:3.22\nCOPY id.txt /\nCMD ["uname", "-m"]\n' > Dockerfile
  for a in amd64 arm64; do docker buildx imagetools inspect localhost:5000/learn/hi:$a >/dev/null 2>&1 || docker build -q --platform linux/$a -t localhost:5000/learn/hi:$a --push . >/dev/null 2>&1; done
  docker buildx imagetools inspect localhost:5000/learn/hi:1 >/dev/null 2>&1 || docker buildx imagetools create -t localhost:5000/learn/hi:1 localhost:5000/learn/hi:amd64 localhost:5000/learn/hi:arm64 >/dev/null 2>&1
  docker build -q --platform linux/arm/v7 -t localhost:5000/learn/hi:armv7 --push . >/dev/null 2>&1
checks:
  - name: hi:1 holds linux/amd64, linux/arm/v7 and linux/arm64
    run: docker buildx imagetools inspect localhost:5000/learn/hi:1 | awk '/Platform:/ && $2 != "unknown/unknown" {print $2}' | sort | paste -sd' '
    expect: linux/amd64 linux/arm/v7 linux/arm64
  - name: Its arm/v7 image is the one pushed as hi:armv7
    run: |
      d() { docker buildx imagetools inspect --raw localhost:5000/learn/hi:$1 | jq -r '.manifests[] | select(.platform.variant == "v7") | .digest'; }
      [ -n "$(d armv7)" ] && [ "$(d armv7)" = "$(d 1)" ] && echo same
    expect: same
solution: |
  docker buildx imagetools create --append -t localhost:5000/learn/hi:1 localhost:5000/learn/hi:armv7
```

```task
id: promote
title: Promote to production
goal: |
  Publish `localhost:5000/prod/hi:1` with only the `linux/amd64` and `linux/arm64` images of `localhost:5000/learn/hi:1`, and the index annotation `org.opencontainers.image.source=https://github.com/example/hi`. The button below makes sure `learn/hi:1` exists.
hints:
  - "`-p` keeps only the platforms you name; repeat it, or separate them with commas."
  - "`--annotation 'index:KEY=VALUE'`"
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  for i in 1 2 3 4 5; do curl -s localhost:5000/v2/ >/dev/null && break; sleep 1; done
  mkdir -p /home/learner/lab/mp/hi && cd /home/learner/lab/mp/hi
  [ -f id.txt ] || head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n' > id.txt
  printf 'FROM alpine:3.22\nCOPY id.txt /\nCMD ["uname", "-m"]\n' > Dockerfile
  docker buildx imagetools inspect localhost:5000/learn/hi:1 >/dev/null 2>&1 || docker build -q --platform linux/amd64,linux/arm64,linux/arm/v7 -t localhost:5000/learn/hi:1 --push . >/dev/null 2>&1
checks:
  - name: prod/hi:1 holds linux/amd64 and linux/arm64 only
    run: docker buildx imagetools inspect localhost:5000/prod/hi:1 | awk '/Platform:/ && $2 != "unknown/unknown" {print $2}' | sort | paste -sd' '
    expect: linux/amd64 linux/arm64
  - name: They are the images of learn/hi:1
    run: |
      d() { docker buildx imagetools inspect --raw localhost:5000/$1 | jq -r '.manifests[] | select(.platform.architecture == "amd64" or .platform.architecture == "arm64") | .digest' | sort; }
      [ "$(d prod/hi:1)" = "$(d learn/hi:1)" ] && echo same
    expect: same
  - name: The index is annotated with its source
    run: docker buildx imagetools inspect --raw localhost:5000/prod/hi:1 | jq -r '.annotations["org.opencontainers.image.source"]'
    expect: https://github.com/example/hi
solution: |
  docker buildx imagetools create -p linux/amd64,linux/arm64 --annotation 'index:org.opencontainers.image.source=https://github.com/example/hi' -t localhost:5000/prod/hi:1 localhost:5000/learn/hi:1
```
