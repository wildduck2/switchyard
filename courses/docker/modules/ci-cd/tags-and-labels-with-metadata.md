---
id: tags-and-labels-with-metadata
title: Tags and labels with metadata-action
summary: "A release gets several tags, a branch build gets others, and a pull request gets none that anyone deploys. metadata-action works them out from the event that started the workflow, and adds the OCI labels and annotations that say where an image came from. Learn its tag types and their order, semver tags and when latest is added, labels and annotations and the level an annotation lands on, how to pass all of it to build-push-action or Bake, and how to run a workflow for a tag or a pull request with act."
minutes: 40
objectives:
  - Turn branch pushes, tag pushes, pull requests and schedules into image tags with metadata-action's tag types
  - Make semver tags from a Git tag, and know when latest is added and when it is not
  - Add OCI labels and annotations, and choose the level an annotation is attached to
  - Pass metadata-action's outputs to build-push-action and to Bake
  - Run a workflow for a tag push or a pull request with act and an event file
sources:
  - title: "GitHub Actions: manage tags and labels"
    url: https://docs.docker.com/build/ci/github-actions/manage-tags-labels/
  - title: "GitHub Actions: annotations"
    url: https://docs.docker.com/build/ci/github-actions/annotations/
  - title: Annotations
    url: https://docs.docker.com/build/metadata/annotations/
resources:
  - title: "docker/metadata-action"
    url: https://github.com/docker/metadata-action
    kind: tool
    note: "Every tag type with its attributes and default priority, flavors, global expressions and outputs."
  - title: "OCI image annotations"
    url: https://github.com/opencontainers/image-spec/blob/main/annotations.md
    kind: reference
    note: "The org.opencontainers.image.* keys, and what each one should hold."
  - title: "act: events"
    url: https://nektosact.com/usage/index.html#events
    kind: tool
    note: "Running a workflow for an event, with an event file that sets its ref and payload."
---

## Tags from the event

The production module's tag scheme gives a release `1.4.2` the tags `1.4.2`, `1.4`, `1` and `latest`, and every build a tag for its commit. Written by hand, a workflow needs a step that parses `github.ref` and a branch of `if`s for each event. metadata-action does that work: it reads the event, the ref and the commit, and returns the tags and labels to build with.

```yaml title=".github/workflows/release.yml"
name: release

on:
  push:
    branches: [main]
    tags: ["v*"]
  pull_request:

jobs:
  docker:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7

      - name: Work out tags and labels
        id: meta
        uses: docker/metadata-action@v6
        with:
          images: acme/web
          tags: |
            type=ref,event=branch
            type=ref,event=pr
            type=semver,pattern={{version}}
            type=semver,pattern={{major}}.{{minor}}
            type=semver,pattern={{major}}
            type=sha

      - uses: docker/setup-buildx-action@v4

      - uses: docker/build-push-action@v7
        with:
          context: .
          push: ${{ github.event_name != 'pull_request' }}
          tags: ${{ steps.meta.outputs.tags }}
          labels: ${{ steps.meta.outputs.labels }}
          annotations: ${{ steps.meta.outputs.annotations }}
```

`images` is the repository, or several, one per line: each tag is made for every image. For the three events it runs on, this workflow makes:

| Event | Ref | Tags |
| --- | --- | --- |
| push to `main` | `refs/heads/main` | `main`, `sha-2d43c5f` |
| push of a tag | `refs/tags/v1.4.2` | `1.4.2`, `1.4`, `1`, `latest`, `sha-2d43c5f` |
| push of a tag | `refs/tags/v2.0.0-rc.1` | `2.0.0-rc.1`, `sha-2d43c5f` |
| pull request 7 | `refs/pull/7/merge` | `pr-7`, `sha-2d43c5f` |

Each line of `tags` is a **type** and its attributes, separated by commas. A type makes a tag only for the events it knows, so `type=semver` makes nothing for a branch push and `type=ref,event=pr` makes nothing for a tag.

## The tag types

| Type | Makes | Default priority |
| --- | --- | --- |
| `type=schedule` | `nightly`, or a `pattern` such as `{{date 'YYYYMMDD'}}`, for a scheduled run | 1000 |
| `type=semver,pattern=…` | versions from a Git tag that is a semantic version | 900 |
| `type=pep440,pattern=…` | the same for Python's version scheme | 900 |
| `type=match,pattern=…` | a regular expression's match, or one `group` of it, from a Git tag | 800 |
| `type=edge` | `edge` for a push to the default branch | 700 |
| `type=ref,event=branch` | the branch name, with `/` turned into `-` | 600 |
| `type=ref,event=tag` | the Git tag as it is | 600 |
| `type=ref,event=pr` | `pr-` and the pull request's number | 600 |
| `type=raw,value=…` | exactly the value | 200 |
| `type=sha` | `sha-` and the first 7 characters of the commit; `format=long` for all 40 | 100 |

With no `tags` input, it uses `type=schedule`, `type=ref,event=branch`, `type=ref,event=tag` and `type=ref,event=pr`. The tags come out sorted by **priority**, and the first one is the image's **version**: the `version` output and the `org.opencontainers.image.version` label. `priority=` on a line changes the order.

The action logs what it made of your input, with every attribute filled in, which is the fastest way to check a `tags` block you are unsure about:

```console
::group::Context info
eventName: push
sha: bd230626fa60efeb2e407c16ed5fd47838f5f212
ref: refs/tags/v1.4.2
::endgroup::
::group::Processing tags input
type=semver,pattern={{version}},value=,match=,enable=true,priority=900
type=semver,pattern={{major}}.{{minor}},value=,match=,enable=true,priority=900
type=semver,pattern={{major}},value=,match=,enable=true,priority=900
type=edge,branch=,enable=true,priority=700
type=ref,event=pr,prefix=pr-,enable=true,priority=600
type=sha,prefix=sha-,format=short,enable=true,priority=100
::endgroup::
::group::Processing flavor input
latest=auto
prefix=
prefixLatest=false
suffix=
suffixLatest=false
::endgroup::
```

Two things to read there. The defaults are explicit - `priority=900` on the semver lines, `prefix=sha-` and `format=short` on the sha line - so a priority you did not set is visible before it surprises you. And this block is **identical for every event**: the same six types are processed on a branch push, a tag push and a pull request. What changes is how many of them produce anything.

The same workflow, run three times on the same commit, from the three event files - each one's `Docker image version` and `Docker tags` groups:

```console
# act push                      # act push -e tag.json       # act pull_request -e pr.json
edge                            1.4.2                        pr-7
localhost:5000/lab/tags:edge    …/lab/tags:1.4.2             …/lab/tags:pr-7
…/lab/tags:sha-bd23062          …/lab/tags:1.4               …/lab/tags:sha-bd23062
                                …/lab/tags:1
                                …/lab/tags:sha-bd23062
                                …/lab/tags:latest
```

Six types, two tags from a branch push, five from the tag, two from the pull request, and the version is the first of each. Note where `latest` is: **after** `sha-bd23062`, the lowest-priority tag. `latest` is appended by `flavor` once the sorted list exists rather than taking part in the sort, so it never becomes the version no matter what priorities you set.

After the three runs, the registry holds the union:

```console runnable
$ curl -s localhost:5000/v2/lab/tags/tags/list | jq -c '.tags | sort'
["1","1.4","1.4.2","edge","latest","sha-bd23062"]
```

Five of those point at the same digest, because the three runs built the same commit. `sha-bd23062` appearing once rather than three times is the useful part: the sha tag is the one that is stable across events, which is why deployments reference it and `latest` is for people.

Every type also takes `prefix=`, `suffix=` and `enable=`. `enable` takes an expression, either GitHub's or one of the action's own, such as `{{is_default_branch}}`, `{{branch}}`, `{{tag}}`, `{{sha}}` and `{{date 'YYYYMMDD'}}`:

```yaml
          tags: |
            type=raw,value=stable,enable={{is_default_branch}}
            type=sha,prefix={{branch}}-,enable=${{ github.event_name == 'push' }}
```

## Semver tags and latest

`type=semver` reads a Git tag like `v1.4.2` and fills its `pattern`: `{{version}}` is `1.4.2`, `{{major}}.{{minor}}` is `1.4`, `{{major}}` is `1`, and `{{raw}}` is the tag as it is, `v1.4.2`. A Git tag that is not a semantic version makes no semver tags at all.

A **pre-release** such as `v2.0.0-rc.1` only gets the full version from any pattern, because `2.0` and `2` promise users a release, not a candidate. Version `0.x` is by semver's rules unstable, so its tag `0` says nothing; disable the `{{major}}` line for it:

```yaml
            type=semver,pattern={{major}},enable=${{ !startsWith(github.ref, 'refs/tags/v0.') }}
```

**latest** comes from the `flavor` input, `latest=auto` by default. In that mode it is added for the tags that `type=semver`, `type=pep440`, `type=match` and `type=ref,event=tag` make, and for nothing else, so a push to `main` never moves `latest`. There is a trap in it: `type=semver` adds no `latest` for a pre-release, but `type=ref,event=tag` does, so with the default tags, pushing `v2.0.0-rc.1` moves `latest` to the release candidate.

To control it yourself, turn it off and add it where you mean it:

```yaml
          flavor: |
            latest=false
          tags: |
            type=semver,pattern={{version}}
            type=raw,value=latest,enable=${{ startsWith(github.ref, 'refs/tags/v') && !contains(github.ref, '-') }}
```

`flavor` also takes a `prefix=` and a `suffix=` for every tag, for images that come in variants: `suffix=-alpine,onlatest=true` makes `1.4.2-alpine` and `latest-alpine`.

```quiz
id: rc-latest
question: "A workflow uses metadata-action with no `tags` input and the default flavor. Someone pushes the Git tag `v3.0.0-rc.2`. Which tags does the image get?"
options:
  - "`3.0.0-rc.2` only"
  - "`3.0.0-rc.2`, `3.0` and `3`"
  - text: "`v3.0.0-rc.2` and `latest`"
    correct: true
  - "`v3.0.0-rc.2`, `sha-…` and `latest`"
explain: "The default tags include `type=ref,event=tag`, which makes the tag as it is, and `latest=auto` adds `latest` for it, pre-release or not. `type=semver` would have left `latest` alone."
```

```quiz
id: meta-latest-rc-trap
question: "With `flavor: latest=auto` (the default) and the default `tags`, you push the Git tag `v2.0.0-rc.1`. Where does `latest` end up?"
options:
  - text: "On the release candidate - `type=semver` correctly adds no `latest` for a pre-release, but `type=ref,event=tag` is in the default set and it does"
    correct: true
  - text: "Unmoved, because `latest=auto` skips pre-releases"
    why: "It skips them for the semver type only. The default tag set has another type that does not."
  - text: "Unmoved, because `latest` follows the default branch rather than tags"
    why: "Reversed: a push to `main` never moves `latest` in `auto` mode; tag pushes are exactly what does."
  - text: "On the release candidate, and `v2.0` and `v2` are created too"
    why: "A pre-release gets only the full version from any pattern, so `2.0` and `2` are not made - they would promise a release."
explain: "The fix is to stop guessing: `latest=false`, then `type=raw,value=latest,enable=${{ startsWith(github.ref, 'refs/tags/v') && !contains(github.ref, '-') }}` - the `contains('-')` being what excludes a pre-release. While you are there, `0.x` is unstable by semver's own rules, so the `{{major}}` line deserves an `enable` that drops `v0.` tags too."
```

## Labels and annotations

The `labels` output holds the OCI labels, filled from the repository and the run:

| Label | From |
| --- | --- |
| `org.opencontainers.image.title` | the repository's name |
| `org.opencontainers.image.description` | the repository's description |
| `org.opencontainers.image.url`, `….source` | the repository's page |
| `org.opencontainers.image.version` | the first tag |
| `org.opencontainers.image.created` | the time of the run |
| `org.opencontainers.image.revision` | the commit SHA |
| `org.opencontainers.image.licenses` | the repository's licence, as GitHub detects it |

The action asks the GitHub API for the repository's name, description, page and licence. A `labels` input adds labels or replaces these, one `key=value` per line.

The `Docker labels` group from the tag run above:

```console
::group::Docker labels
org.opencontainers.image.created=2026-10-08T13:42:20.349Z
org.opencontainers.image.description=
org.opencontainers.image.licenses=
org.opencontainers.image.revision=bd230626fa60efeb2e407c16ed5fd47838f5f212
org.opencontainers.image.source=https://github.com/lab/tags
org.opencontainers.image.title=tags
org.opencontainers.image.url=https://github.com/lab/tags
org.opencontainers.image.version=1.4.2
::endgroup::
```

`description` and `licenses` are **present and empty**, because this repository has neither set. That is worth knowing before writing a check: the keys always exist, so `jq -r '.["org.opencontainers.image.licenses"]'` gives an empty string rather than `null`, and an image whose licence label is empty is one where nobody filled in the GitHub field. `title` is the repository's name alone, not `owner/name`. `version` is `1.4.2` here and `edge` or `pr-7` for the other two events - the first tag, as promised.

`created` is the time of the run, so two builds of the same commit get different labels and different digests. For builds that should be reproducible, set it from the commit instead:

```yaml
          labels: |
            org.opencontainers.image.created={{commit_date 'YYYY-MM-DDTHH:mm:ss.SSS[Z]'}}
```

Labels live in the image's config. **Annotations** live in the manifest, or in the index above it, where a registry can read them without downloading the config. The `annotations` output has the same keys, each with the level it goes on:

```console
manifest:org.opencontainers.image.created=2026-09-28T17:42:19.415Z
manifest:org.opencontainers.image.description=
manifest:org.opencontainers.image.licenses=
manifest:org.opencontainers.image.revision=2d43c5f1b7e2c4a9d8e6f3b1a0c9d8e7f6a5b4c3
…
```

The level is `manifest` by default. An image for several platforms is an index of manifests, and registries such as GHCR show the index's annotations, so set the levels with an environment variable on the metadata step:

```yaml
      - name: Work out tags and labels
        id: meta
        uses: docker/metadata-action@v6
        env:
          DOCKER_METADATA_ANNOTATIONS_LEVELS: manifest,index
        with:
          images: acme/web
```

With that variable the output has each key twice, once per level:

```console
index:org.opencontainers.image.created=2026-10-08T13:43:04.948Z
index:org.opencontainers.image.revision=bd230626fa60efeb2e407c16ed5fd47838f5f212
index:org.opencontainers.image.title=tags
index:org.opencontainers.image.version=1.4.2
manifest:org.opencontainers.image.created=2026-10-08T13:43:04.948Z
manifest:org.opencontainers.image.revision=bd230626fa60efeb2e407c16ed5fd47838f5f212
manifest:org.opencontainers.image.title=tags
manifest:org.opencontainers.image.version=1.4.2
```

### The step that is easy to forget

Setting the levels changes the **output** and nothing else. `build-push-action` has a separate
`annotations` input, and most workflows - including the one in this lesson's exercise - pass
`tags` and `labels` and stop there. Then the annotations are computed, logged, and thrown away:

```console runnable
$ docker buildx imagetools inspect --raw localhost:5000/lab/tags:1.4.2 | jq -c '{mediaType, annotations}'
{"mediaType":"application/vnd.oci.image.index.v1+json","annotations":null}
```

An index, no annotations, and nothing anywhere said so. Add the one line:

```yaml
      - uses: docker/build-push-action@v7
        with:
          context: .
          push: ${{ github.event_name != 'pull_request' }}
          tags: ${{ steps.meta.outputs.tags }}
          labels: ${{ steps.meta.outputs.labels }}
          annotations: ${{ steps.meta.outputs.annotations }}
```

and the same build writes them to both documents:

```console runnable
$ docker buildx imagetools inspect --raw localhost:5000/lab/tags:1.4.2 | jq -c '.annotations'
{"org.opencontainers.image.created":"2026-10-08T13:43:37.126Z","org.opencontainers.image.description":"","org.opencontainers.image.licenses":"","org.opencontainers.image.revision":"bd230626fa60efeb2e407c16ed5fd47838f5f212","org.opencontainers.image.source":"https://github.com/lab/tags","org.opencontainers.image.title":"tags","org.opencontainers.image.url":"https://github.com/lab/tags","org.opencontainers.image.version":"1.4.2"}
$ docker buildx imagetools inspect --raw localhost:5000/lab/tags@sha256:… | jq -c '{mediaType, annotations: (.annotations | keys | length)}'
{"mediaType":"application/vnd.oci.image.manifest.v1+json","annotations":8}
```

Eight keys on the index from the `index:` lines, the same eight on the image manifest from the
`manifest:` lines, and the same eight again as labels in the config from the `labels` input. Three
copies of the same facts in three places, which is what lets a registry page, a `docker inspect`
and an admission controller each read them without the others.

### Which document holds which

One build can set both, and they come back out of two different places. `--annotation` and
`--label` are the same flags `build-push-action` feeds from metadata-action's two outputs, so this
is the workflow above without the workflow:

```sh runnable
docker buildx build \
  --label org.opencontainers.image.version=9.9.9 \
  --annotation org.opencontainers.image.description=lives-in-the-manifest \
  --output type=registry -t node1:5000/lab/an2:1 .
```

```console runnable
$ docker buildx imagetools inspect --raw localhost:5000/lab/an2:1 | jq -c '{mediaType, annotations}'
{"mediaType":"application/vnd.oci.image.manifest.v1+json","annotations":{"org.opencontainers.image.description":"lives-in-the-manifest"}}
$ docker buildx imagetools inspect localhost:5000/lab/an2:1 --format '{{json .Image.Config.Labels}}'
{"org.opencontainers.image.version":"9.9.9"}
```

The annotation is in the manifest, the label is in the config, and neither appears in the other:

```console
  manifest annotations: ["org.opencontainers.image.description"]
  config labels:        ["org.opencontainers.image.version"]
```

```quiz
id: meta-label-vs-annotation-doc
question: "One build sets `--label org.opencontainers.image.version=9.9.9` and `--annotation org.opencontainers.image.description=…`. Where does each land?"
options:
  - text: "The label in the image config, read back by `imagetools inspect --format '{{json .Image.Config.Labels}}'`; the annotation in the manifest, read back by `inspect --raw` - and neither appears in the other document"
    correct: true
  - text: "Both in the manifest's `annotations`, since Buildx normalizes labels into annotations on push"
    why: "The two reads show disjoint sets: one key in the config, the other in the manifest."
  - text: "Both in the config, with annotations being a newer name for the same field"
    why: "They are different OCI fields in different documents, which is the whole reason both flags exist."
  - text: "The label in the manifest and the annotation in the index"
    why: "Reversed for the label, and the annotation goes on the manifest by default - the index only with `manifest,index`."
explain: "These are the same two flags that `build-push-action` feeds from metadata-action's `labels` and `annotations` outputs, which is why a workflow can set a description that no registry page shows: the annotation is on the platform manifest and the page reads the index. `manifest,index` **adds** the index copy - it does not move anything off the manifests."
```

### The level, on a real index

`docker buildx imagetools inspect --raw` on the pushed tag shows the index and its `annotations` -
and with the default level, there are none to show. A two-platform build with nothing set:

```console runnable
$ docker buildx imagetools inspect --raw localhost:5000/lab/annot:1 | jq -c '{mediaType, index_annotations: (.annotations // "NONE"), platforms: [.manifests[].platform.architecture]}'
{"mediaType":"application/vnd.oci.image.index.v1+json","index_annotations":"NONE","platforms":["amd64","arm64"]}
```

Empty, and that is the document a registry page reads. The descriptors inside it are bare too,
which is also where the two attestation manifests of a provenance build show themselves:

```console
  linux/amd64      sha256:5670094c2fb0  descriptor_annotations=none
  linux/arm64      sha256:98d293125b24  descriptor_annotations=none
  unknown/unknown  sha256:51ae5f5e4e21  descriptor_annotations={"vnd.docker.reference.type":"attestation-manifest"}
  unknown/unknown  sha256:342345d8b77e  descriptor_annotations={"vnd.docker.reference.type":"attestation-manifest"}
```

The annotations are one level down, on each platform's own manifest, which is what `manifest` as a
default means:

```console runnable
$ docker buildx imagetools inspect --raw localhost:5000/lab/annot@sha256:98d293125b24… | jq -c '{mediaType, annotations}'
{"mediaType":"application/vnd.oci.image.manifest.v1+json","annotations":{"org.opencontainers.image.description":"from-the-manifest-level"}}
```

With `manifest,index`, the same build writes both documents. The two builds below used different
description strings on purpose, so the output says which document answered:

```console runnable
$ docker buildx imagetools inspect --raw localhost:5000/lab/annot:2 | jq -c '.annotations'
{"org.opencontainers.image.description":"from-the-INDEX-level"}
$ # each platform's manifest, unchanged by the index level
  sha256:d69e4750c217  {"org.opencontainers.image.description":"from-the-manifest-level"}
  sha256:1e274b02a1af  {"org.opencontainers.image.description":"from-the-manifest-level"}
```

So `manifest,index` **adds** the index; it does not move anything off the manifests. That is why a
package page can be blank while `inspect` on a platform digest shows a perfectly good description.

```quiz
id: annotation-level
question: "A multi-platform image is pushed to GHCR with metadata-action's annotations, and the package page shows no description. The build used the default settings. What is missing?"
options:
  - "`labels:` on build-push-action"
  - text: "`DOCKER_METADATA_ANNOTATIONS_LEVELS: manifest,index`, so the annotations are also put on the index that the registry reads"
    correct: true
  - "`provenance: false`, because provenance replaces annotations"
  - "A `description:` input on metadata-action"
explain: "By default the annotations go on each platform's manifest. A multi-platform image is an index, and GHCR reads the index's annotations."
```

## Using the outputs

| Output | Holds |
| --- | --- |
| `tags` | full references, one per line: `acme/web:1.4.2` |
| `tag-names` | the tags without the repository: `1.4.2` |
| `version` | the first tag |
| `labels`, `annotations` | one `key=value` per line |
| `json` | tags, labels and annotations as one JSON object |
| `bake-file-tags`, `bake-file-labels`, `bake-file-annotations` | paths of Bake files that set them on a target |

build-push-action takes `tags`, `labels` and `annotations` as they are. `json` is for picking one value in an expression:

```yaml
          build-args: |
            VERSION=${{ fromJSON(steps.meta.outputs.json).labels['org.opencontainers.image.version'] }}
```

Each output is also set as an environment variable for later steps, such as `DOCKER_METADATA_OUTPUT_VERSION`.

With Bake, the Bake files define a target named `docker-metadata-action`, which a target in your own file inherits:

```hcl title="docker-bake.hcl"
target "docker-metadata-action" {}

target "web" {
  inherits = ["docker-metadata-action"]
  context  = "."
}
```

```yaml
      - uses: docker/bake-action@v7
        with:
          source: .
          files: |
            ./docker-bake.hcl
            cwd://${{ steps.meta.outputs.bake-file-tags }}
            cwd://${{ steps.meta.outputs.bake-file-labels }}
          targets: web
          push: ${{ github.event_name != 'pull_request' }}
```

`cwd://` reads a file from the runner's working directory rather than from the Bake source.

## Other events with act

`act push` runs a push to the branch that is checked out. For a tag push or a pull request, give act an **event file**, the payload GitHub would send:

```json title="tag.json"
{ "ref": "refs/tags/v1.4.2" }
```

```json title="pr.json"
{ "number": 7, "pull_request": { "number": 7, "head": { "ref": "fix-footer" }, "base": { "ref": "main" } } }
```

```console runnable
$ act push -e tag.json
$ act pull_request -e pr.json
```

act sets `github.ref` from the event's `ref`, and for `pull_request` to `refs/pull/<number>/merge` from the top-level `number`, which is what metadata-action reads; without it the tag comes out as `pr--f-nil-`. The commit is still the one checked out.

```command
id: act-tag-event
question: Run the workflows for a push, with the event payload in `tag.json`.
accept:
  - act push -e tag.json
  - act push --eventpath tag.json
  - act -e tag.json push
  - act --eventpath tag.json push
pattern: '^act (push (-e|--eventpath) tag\.json|(-e|--eventpath) tag\.json push)$'
```

```mistakes
- **Deploying `latest`.** metadata-action moves it on every release, and with `type=ref,event=tag` on release candidates too. Deploy the digest.
- **Writing `pattern=v{{version}}` and expecting it on branches.** Semver types only make tags for Git tags that are semantic versions.
- **Tagging `{{major}}` for `0.x` releases.** Disable it for major version zero.
- **Leaving `created` as the run's time when you check that builds are reproducible.** Use `{{commit_date …}}`.
- **Annotating only manifests of a multi-platform image.** Add `index` to `DOCKER_METADATA_ANNOTATIONS_LEVELS`.
- **Setting the annotation levels and not passing the output.** Without `annotations: ${{ steps.meta.outputs.annotations }}` on the build step, the annotations are computed, logged and discarded - the index comes out with `annotations: null`.
- **Expecting a priority to move `latest`.** It is appended after the sort, so it is never the version.
```

## Practice

```exercise
id: release-tags
title: Tags for branches, releases and pull requests
prompt: |
  The button below starts a registry on `localhost:5000` and creates `~/lab/ci/tags`, a Git repository with a Dockerfile and the event files `tag.json` (the Git tag `v1.4.2`) and `pr.json` (pull request 7).

  Write `.github/workflows/release.yml` with one job, `docker`, that runs for pushes to `main`, pushes of tags that start with `v`, and pull requests. It builds the working directory for `localhost:5000/lab/tags` with Buildx on the node's network, pushes for pushes only, and tags it with metadata-action:

  - `edge` for a push to `main`
  - `1.4.2`, `1.4`, `1` and `latest` for the Git tag `v1.4.2`
  - `pr-7` for pull request 7
  - `sha-` and the short commit for every build

  The image gets metadata-action's labels. The checker empties the registry and runs `act push`, `act push -e tag.json` and `act pull_request -e pr.json` in the folder, which leave their output in `/tmp/act-main.log`, `/tmp/act-tag.log` and `/tmp/act-pr.log`.
file: /home/learner/lab/ci/tags/.github/workflows/release.yml
lang: yaml
starter: |
  name: release

  on:
    push:
      branches: [main]
    pull_request:

  jobs:
    docker:
      runs-on: ubuntu-latest
      steps:
        - uses: actions/checkout@v7
lint:
  - name: It uses metadata-action
    match: 'docker/metadata-action@'
  - name: It runs for tags that start with v
    match: 'tags:.*v'
setup: |
  @include shared/tags.sh
before: |
  docker rm -f -v registry >/dev/null 2>&1
  @include shared/tags.sh
  act push > /tmp/act-main.log 2>&1; echo $? > /tmp/act-main.exit
  act pull_request -e pr.json > /tmp/act-pr.log 2>&1; echo $? > /tmp/act-pr.exit
  curl -s localhost:5000/v2/lab/tags/tags/list | jq -r '.tags // [] | sort | join(" ")' > /tmp/act-main.tags
  act push -e tag.json > /tmp/act-tag.log 2>&1; echo $? > /tmp/act-tag.exit
checks:
  - name: actionlint finds nothing
    run: cd /home/learner/lab/ci/tags && actionlint && echo clean
    expect: clean
  - name: The three runs succeed
    run: |
      echo "$(cat /tmp/act-main.exit) $(cat /tmp/act-tag.exit) $(cat /tmp/act-pr.exit)"
      for l in main tag pr; do
        [ "$(cat /tmp/act-$l.exit)" = 0 ] ||
          { echo "--- act-$l"; grep -aE 'Job failed|::error|❌|Error: ' /tmp/act-$l.log | tail -4; }
      done
    expect: 0 0 0
  - name: A push to main is tagged edge and sha-<commit>, and the pull request pushes nothing
    run: sed "s/sha-$(git -C /home/learner/lab/ci/tags rev-parse --short=7 HEAD)/sha-<commit>/" /tmp/act-main.tags
    expect: edge sha-<commit>
  - name: v1.4.2 adds 1, 1.4, 1.4.2 and latest
    run: curl -s localhost:5000/v2/lab/tags/tags/list | jq -r '.tags // [] | sort | join(" ")' | sed "s/sha-$(git -C /home/learner/lab/ci/tags rev-parse --short=7 HEAD)/sha-<commit>/"
    expect: 1 1.4 1.4.2 edge latest sha-<commit>
  - name: The pull request's build is tagged pr-7
    run: grep -c 'localhost:5000/lab/tags:pr-7' /tmp/act-pr.log
    match: '[1-9][0-9]*'
  - name: 1.4.2 has the version and revision labels
    run: docker buildx imagetools inspect localhost:5000/lab/tags:1.4.2 --format '{{json .Image}}' | jq -r '.config.Labels | "\(.["org.opencontainers.image.version"]) \(.["org.opencontainers.image.revision"])"' | sed "s/$(git -C /home/learner/lab/ci/tags rev-parse HEAD)/<commit>/"
    expect: 1.4.2 <commit>
solution: |
  name: release

  on:
    push:
      branches: [main]
      tags: ["v*"]
    pull_request:

  jobs:
    docker:
      runs-on: ubuntu-latest
      steps:
        - uses: actions/checkout@v7

        - name: Work out tags and labels
          id: meta
          uses: docker/metadata-action@v6
          with:
            images: localhost:5000/lab/tags
            tags: |
              type=edge
              type=ref,event=pr
              type=semver,pattern={{version}}
              type=semver,pattern={{major}}.{{minor}}
              type=semver,pattern={{major}}
              type=sha

        - name: Set up Docker Buildx
          uses: docker/setup-buildx-action@v4
          with:
            driver-opts: network=host

        - name: Build and push
          uses: docker/build-push-action@v7
          with:
            context: .
            push: ${{ github.event_name != 'pull_request' }}
            tags: ${{ steps.meta.outputs.tags }}
            labels: ${{ steps.meta.outputs.labels }}
```
