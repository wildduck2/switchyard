---
id: bake-in-ci
title: Bake in CI
summary: "The Bake file you run on your machine is the one CI should run. Learn what CI adds on top: checks before building, pushing and reading digests back from `--metadata-file`, cache per target, tags from Git through `docker/metadata-action`, building straight from a Git URL, and the GitHub Actions workflow that puts it together."
minutes: 21
objectives:
  - Check a Bake project before building with `--print`, `--call check` and `--call outline`
  - Push with `--push` and read names and digests from `--metadata-file`
  - Add registry cache per target from the file or the command line
  - Take tags and labels from `docker/metadata-action` through an inherited placeholder target
  - Build from a remote Git definition, and add local files with `cwd://`
sources:
  - title: Remote Bake file definition
    url: https://docs.docker.com/build/bake/remote-definition/
  - title: Bake with GitHub Actions
    url: https://docs.docker.com/build/ci/github-actions/
  - title: "docker buildx bake"
    url: https://docs.docker.com/reference/cli/docker/buildx/bake/
resources:
  - title: "docker/bake-action"
    url: https://github.com/docker/bake-action
    kind: tool
    note: "The GitHub Action that runs Bake, with its inputs: files, targets, set, push and source."
  - title: "docker/metadata-action: Bake definition"
    url: https://github.com/docker/metadata-action#bake-definition
    kind: tool
    note: "How the action writes tags and labels as a Bake file for a docker-metadata-action target."
  - title: "Build checks"
    url: https://docs.docker.com/build/checks/
    kind: guide
    note: "The rules --call check runs on every Dockerfile."
---

## One file, two places

A CI job should build what a developer builds, so it runs the same Bake file and changes only what CI needs: where images go, their tags, the cache, and what is kept from the build. Everything in this lesson is a flag, a variable or an extra file on top of the project's `docker-bake.hcl`:

```hcl
variable "REGISTRY" {
  default = "localhost:5000"
}

variable "TAG" {
  default = "dev"
}

group "default" {
  targets = ["app", "api"]
}

target "app" {
  context = "app"
  tags    = ["${REGISTRY}/ci/app:${TAG}"]
}

target "api" {
  context = "api"
  tags    = ["${REGISTRY}/ci/api:${TAG}"]
}
```

## Before building

Three commands cost almost nothing and catch most mistakes before a runner spends minutes building:

| Command | Shows | Fails when |
| --- | --- | --- |
| `docker buildx bake --print` | the resolved targets as JSON; worth saving as a job log or artifact | a file, variable or validation is wrong |
| `docker buildx bake --call check` | the build checks of every target's Dockerfile, target by target | with `--check`, on any warning |
| `docker buildx bake --call outline app` | the build arguments and secrets a target's Dockerfile takes, with their values | the Dockerfile cannot be parsed |

`--call check` runs the Dockerfile build checks on every target without building it. The output names the rule, links to it, and points at the line:

```console runnable
$ docker buildx bake --call check app
app
Check complete, 2 warnings have been found!
WARNING: FromAsCasing - https://docs.docker.com/go/dockerfile/rule/from-as-casing/
'as' and 'FROM' keywords' casing do not match
app/Dockerfile:1
--------------------
   1 | >>> FROM alpine:3.22 as build
   2 |     ARG MSG=hello
   3 |     ENV GREETING hello
--------------------
WARNING: LegacyKeyValueFormat - https://docs.docker.com/go/dockerfile/rule/legacy-key-value-format/
"ENV key=value" should be used instead of legacy "ENV key value" format
app/Dockerfile:3
--------------------
   1 |     FROM alpine:3.22 as build
   2 |     ARG MSG=hello
   3 | >>> ENV GREETING hello
   4 |     RUN echo "$MSG" > /msg
   5 |     CMD ["cat", "/msg"]
--------------------
```

On its own that exits 0 — warnings are printed and the job carries on. `--check` is what turns them into a failure, which is the form a CI step wants:

```console runnable
$ docker buildx bake --call check --check app
Check complete, 2 warnings have been found!
$ echo $?
1
```

Two flags with almost the same name doing different jobs: `--call check` chooses what to ask the build for, and `--check` decides whether a warning is fatal.

```console runnable
$ docker buildx bake --call outline app 2>/dev/null
app

BUILD ARG   VALUE   DESCRIPTION
MSG         hello
```

`app/Dockerfile` declares `ARG MSG=hello`. A value set in the Bake file or with `--set` shows up in the VALUE column instead.

## Pushing, and what comes back

`--push` adds a registry output to every target; its help calls it a shorthand for `--set=*.output=type=registry`. `--metadata-file` writes what each build produced:

```console runnable
$ TAG=1.0.0 docker buildx bake --push --metadata-file md.json
$ jq -r 'to_entries[] | "\(.key) \(.value["image.name"]) \(.value["containerimage.digest"][0:19])"' md.json
api localhost:5000/ci/api:1.0.0 sha256:44a72e1d3d0d
app localhost:5000/ci/app:1.0.0 sha256:18db39173a71
```

The file has one object per target, keyed by the target's name:

| Key | Holds |
| --- | --- |
| `image.name` | the tags, joined with commas when there are several |
| `containerimage.digest` | the digest of what was pushed, for signing, deploying or `docker pull name@digest` |
| `containerimage.descriptor` | the media type, digest and size of the image or index |
| `buildx.build.ref` | the build's reference, for `docker buildx history inspect` |
| `buildx.build.provenance` | a summary of the provenance; `BUILDX_METADATA_PROVENANCE=disabled` leaves it out |
| `cache.manifest` | the descriptor of the cache the target exported; present only when it had a `cache-to` |

Asking the file rather than trusting the table is one command, and the two switches above are visible in it:

```console runnable
$ jq -r '.app | keys[]' md.json
buildx.build.provenance
buildx.build.ref
cache.manifest
containerimage.descriptor
containerimage.digest
image.name
$ BUILDX_METADATA_PROVENANCE=disabled TAG=1.0.1 docker buildx bake --push --metadata-file md2.json
$ jq -r '.app | keys[]' md2.json
buildx.build.ref
cache.manifest
containerimage.descriptor
containerimage.digest
image.name
```

A later job step deploys `…@sha256:…` from this file instead of a tag, so it gets exactly the image that was built even if the tag moves.

`--sbom=true` and `--provenance=mode=max` add attestations to every target, like `--set '*.attest=…'`.

## Cache per target

Every target needs its own cache, or one overwrites the other's. The file is the place for it, with the registry as a variable:

```hcl
target "app" {
  context    = "app"
  tags       = ["${REGISTRY}/ci/app:${TAG}"]
  cache-from = ["type=registry,ref=${REGISTRY}/ci/cache:app"]
  cache-to   = ["type=registry,ref=${REGISTRY}/ci/cache:app,mode=max"]
}
```

`--print` is enough to check that each target got its own ref:

```console runnable
$ docker buildx bake --print 2>/dev/null | jq -c '.target | map_values(."cache-to")'
{"api":[{"mode":"max","ref":"localhost:5000/ci/cache:api","type":"registry"}],"app":[{"mode":"max","ref":"localhost:5000/ci/cache:app","type":"registry"}]}
```

Or from the job, for one target: `--set 'app.cache-to=type=registry,ref=localhost:5000/ci/cache:app,mode=max'`. A `--set '*.cache-to=…'` with one `ref` for every target is the mistake to avoid, and it is worth seeing what it actually does, because nothing complains:

```console runnable
$ docker buildx bake --print --set '*.cache-to=type=registry,ref=localhost:5000/ci/cache,mode=max' 2>/dev/null | jq -c '.target | map_values(."cache-to"[0])'
{"api":{"mode":"max","ref":"localhost:5000/ci/cache","type":"registry"},"app":{"mode":"max","ref":"localhost:5000/ci/cache","type":"registry"}}
```

Both targets now export to the same tag. The build succeeds, the cache is written twice, and whichever finished last is the one that is there — so the next run gets a hit for one target and a miss for the other, and which one changes from run to run. A cache that makes builds slower at random is harder to notice than one that is missing. On GitHub Actions the `gha` cache backend works too, with a `scope` per target. The `docker` driver exports registry cache only with the containerd image store, as the cache backends lesson showed.

## Tags from Git

CI tags usually come from the Git ref: `1.2.3`, `1.2` and `latest` for the tag `v1.2.3`, `main` for a push to main, `pr-42` for a pull request. `docker/metadata-action` works them out and writes them as a **Bake file** for a target called `docker-metadata-action`. The project declares that target empty and inherits it:

```hcl
target "docker-metadata-action" {}

target "app" {
  inherits = ["docker-metadata-action"]
  context  = "app"
}
```

The action's file is passed after the project's, so its tags and labels fill the placeholder and `app` inherits them. Simulated with a `meta.json` like the one the action writes:

```console runnable
$ docker buildx bake -f docker-bake.hcl -f meta.json --print app 2>/dev/null | jq -c '.target.app.tags'
["localhost:5000/meta/app:1.2.3","localhost:5000/meta/app:1.2","localhost:5000/meta/app:latest"]
```

If `app` keeps a `tags` line of its own, that line wins over the inherited tags, as the inheritance lesson showed, and the metadata tags are silently ignored while the labels still arrive. The same `meta.json`, against a target with `tags = ["app:dev"]`:

```console runnable
$ docker buildx bake -f own.hcl -f meta.json --print app 2>/dev/null | jq -c '.target.app | {tags, labels}'
{"tags":["app:dev"],"labels":{"org.opencontainers.image.version":"1.2.3"}}
```

That is the whole failure in one line, and it is a quiet one: the version label says `1.2.3`, so the image looks correctly built, and the only wrong thing is the tag it was pushed under. A job that checks its own `--print` output for the tag it meant to push would catch it. A default tag for local builds belongs in the placeholder: `target "docker-metadata-action" { tags = ["app:dev"] }`, which the action's file replaces in CI.

```quiz
id: meta-tags
question: "`app` inherits `docker-metadata-action` and also sets `tags = [\"app:dev\"]`. In CI, the metadata file sets tags `1.2.3` and `latest` on `docker-metadata-action`. What does `app` push?"
options:
  - "`1.2.3` and `latest`, because the metadata file is read last"
  - "All three tags"
  - text: "Only `app:dev`: the target's own tags win over inherited ones"
    correct: true
  - "Nothing: Bake stops on the conflict"
explain: "The metadata file changes the placeholder target, not `app`. `app` inherits from the placeholder, and its own `tags` replace inherited ones. Move the default tag into the placeholder."
```

## Building from Git

Bake can read its files from a Git repository instead of the working directory:

```console runnable
$ docker buildx bake --list targets "https://github.com/docker/buildx.git#v0.37.1" 2>/dev/null | head -4
TARGET          DESCRIPTION
binaries
binaries-cross
default         binaries
```

The files come from the repository at that ref, and so does every context: the target's `context` becomes the Git URL. Nothing needs to be checked out. A local file is added with `cwd://`, which reads it from the working directory:

```console runnable
$ docker buildx bake --print "https://github.com/docker/buildx.git#v0.37.1" -f cwd://local.hcl binaries 2>/dev/null | jq -c '.target.binaries | {context, tags}'
{"context":"https://github.com/docker/buildx.git#v0.37.1","tags":["local/override:1"]}
```

A plain `-f local.hcl` next to a Git URL would be looked for in the repository. For a private repository, Bake takes a token from `BUILDX_BAKE_GIT_AUTH_TOKEN`.

```quiz
id: cwd
question: "A job runs `docker buildx bake https://github.com/acme/app.git#v2` and wants to add `ci.hcl`, which exists only on the runner. How is it passed?"
options:
  - "`-f ci.hcl`"
  - text: "`-f cwd://ci.hcl`"
    correct: true
  - "`-f file://ci.hcl`"
  - "It cannot: a remote definition takes no other files"
explain: "Next to a Git definition, file names are read from the repository. `cwd://` reads from the working directory."
```

## In GitHub Actions

`docker/bake-action` runs Bake in a workflow. Since v6 it builds from the Git context of the commit by default, like the command above, so a file made during the job, such as the metadata file, needs `cwd://`:

```yaml
jobs:
  bake:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      packages: write
    steps:
      - uses: docker/setup-buildx-action@v4
      - uses: docker/login-action@v4
        with:
          registry: ghcr.io
          username: ${{ github.actor }}
          password: ${{ secrets.GITHUB_TOKEN }}
      - id: meta
        uses: docker/metadata-action@v6
        with:
          images: ghcr.io/${{ github.repository }}
      - uses: docker/bake-action@v7
        with:
          files: |
            ./docker-bake.hcl
            cwd://${{ steps.meta.outputs.bake-file }}
          targets: app
          push: ${{ github.event_name != 'pull_request' }}
          set: |
            *.cache-from=type=gha,scope=app
            *.cache-to=type=gha,scope=app,mode=max
```

The action writes the metadata file of the build to its `metadata` output, the same JSON as `--metadata-file`. The course's CI/CD module builds on this workflow.

```command
id: push-meta
question: Push the default group of the Bake files in the current directory and write the build results to `md.json`.
accept:
  - docker buildx bake --push --metadata-file md.json
  - docker bake --push --metadata-file md.json
  - docker buildx bake --metadata-file md.json --push
  - docker bake --metadata-file md.json --push
pattern: '^docker (buildx )?bake (--push --metadata-file md\.json|--metadata-file md\.json --push)$'
```

```mistakes
- **Giving every target the same cache `ref`.** Each build overwrites the others' cache; give each target its own.
- **Keeping `tags` in a target that inherits `docker-metadata-action`.** The metadata tags are ignored; put the default in the placeholder.
- **Passing a local file to a remote definition without `cwd://`.** Bake looks for it in the repository.
- **Deploying by tag after a push.** Read `containerimage.digest` from the metadata file and deploy the digest.
- **Writing a CI-only Bake file from scratch.** Add a small file on top of the project's with `-f`, or set values with variables and `--set`.
```

## Practice

```task
id: ship
title: Push and keep the receipts
goal: |
  The button below starts a new, empty registry on `localhost:5000` and creates `~/lab/bake/ship`, whose `docker-bake.hcl` builds `app` and `api` as `localhost:5000/ship/app:${TAG}` and `localhost:5000/ship/api:${TAG}`.

  Without editing any file, run **one** Bake command in `~/lab/bake/ship` that:

  - pushes both with `TAG` set to `1.0.0`
  - writes the build results to `~/lab/bake/ship/md.json`
  - exports `app`'s cache, with `mode=max`, to `localhost:5000/ship/cache:app`
hints:
  - "`--var TAG=1.0.0 --push --metadata-file md.json`"
  - "`--set 'app.cache-to=type=registry,ref=localhost:5000/ship/cache:app,mode=max'`"
setup: |
  docker rm -f registry >/dev/null 2>&1; docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  for i in 1 2 3 4 5 6 7 8 9 10; do curl -sf localhost:5000/v2/ >/dev/null && break; sleep 1; done
  mkdir -p /home/learner/lab/bake/ship/app /home/learner/lab/bake/ship/api && cd /home/learner/lab/bake/ship
  rm -f md.json docker-bake.override.hcl docker-bake.json compose.yaml
  printf 'FROM alpine:3.22\nRUN echo ship > /msg\nCMD ["cat","/msg"]\n' > app/Dockerfile
  cp app/Dockerfile api/Dockerfile
  printf 'variable "TAG" {\n  default = "dev"\n}\n\ngroup "default" {\n  targets = ["app", "api"]\n}\n\ntarget "app" {\n  context = "app"\n  tags    = ["localhost:5000/ship/app:${TAG}"]\n}\n\ntarget "api" {\n  context = "api"\n  tags    = ["localhost:5000/ship/api:${TAG}"]\n}\n' > docker-bake.hcl
checks:
  - name: ship/app and ship/api are in the registry as 1.0.0
    run: for r in app api; do curl -s localhost:5000/v2/ship/$r/tags/list | jq -r '.tags // [] | map(select(. == "1.0.0")) | join(" ")'; done
    expect: |-
      1.0.0
      1.0.0
  - name: md.json names both images, and app's digest is the one in the registry
    run: cd /home/learner/lab/bake/ship && jq -r '.app["image.name"], .api["image.name"]' md.json && d=$(curl -sI -H 'Accept:application/vnd.oci.image.index.v1+json' -H 'Accept:application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/ship/app/manifests/1.0.0 | tr -d '\r' | awk 'tolower($1)=="docker-content-digest:"{print $2}') && [ "$d" = "$(jq -r '.app["containerimage.digest"]' md.json)" ] && echo same digest
    expect: |-
      localhost:5000/ship/app:1.0.0
      localhost:5000/ship/api:1.0.0
      same digest
  - name: app's cache is at localhost:5000/ship/cache:app
    run: curl -s localhost:5000/v2/ship/cache/tags/list | jq -r '.tags // [] | join(" ")'
    expect: app
solution: |
  cd /home/learner/lab/bake/ship
  docker buildx bake --var TAG=1.0.0 --push --metadata-file md.json --set 'app.cache-to=type=registry,ref=localhost:5000/ship/cache:app,mode=max'
  cd ~
```

```exercise
id: meta-ready
title: Ready for metadata-action
prompt: |
  Make this Bake file ready for `docker/metadata-action`:

  - a placeholder target `docker-metadata-action` that `app` inherits
  - on a developer's machine, with no metadata file, `app` is still tagged `metax/app:dev`
  - in CI, with the action's file passed after this one, `app` takes the action's tags and labels, and **only** those tags

  The checker prints `app` without and with a `meta.json` like the action's, which tags `metax/app:1.2.3` and `metax/app:latest` and sets the label `org.opencontainers.image.version` to `1.2.3`. Then it builds with it.
file: /home/learner/lab/bake/metax/docker-bake.hcl
lang: hcl
starter: |
  target "app" {
    context = "app"
    tags    = ["metax/app:dev"]
  }
lint:
  - name: app inherits the placeholder
    match: 'inherits\s*=\s*\[\s*"docker-metadata-action"\s*\]'
before: |
  mkdir -p /home/learner/lab/bake/metax/app && cd /home/learner/lab/bake/metax
  printf 'FROM alpine:3.22\nCMD ["echo","metax"]\n' > app/Dockerfile
  printf '{\n  "target": {\n    "docker-metadata-action": {\n      "tags": ["metax/app:1.2.3", "metax/app:latest"],\n      "labels": {\n        "org.opencontainers.image.version": "1.2.3"\n      }\n    }\n  }\n}\n' > meta.json
  docker rmi metax/app:1.2.3 metax/app:latest >/dev/null 2>&1; true
checks:
  - name: Without meta.json, app is tagged metax/app:dev
    run: cd /home/learner/lab/bake/metax && docker buildx bake --print app 2>/dev/null | jq -r '.target.app.tags | join(" ")'
    expect: metax/app:dev
  - name: With meta.json, app has only the action's tags, and its label
    run: cd /home/learner/lab/bake/metax && docker buildx bake -f docker-bake.hcl -f meta.json --print app 2>/dev/null | jq -r '(.target.app.tags | sort | join(" ")), .target.app.labels["org.opencontainers.image.version"]'
    expect: |-
      metax/app:1.2.3 metax/app:latest
      1.2.3
  - name: The CI build gives metax/app:1.2.3 with the version label
    run: cd /home/learner/lab/bake/metax && docker buildx bake -f docker-bake.hcl -f meta.json app >/dev/null 2>&1 && docker image inspect metax/app:1.2.3 --format '{{index .Config.Labels "org.opencontainers.image.version"}}'
    expect: 1.2.3
solution: |
  target "docker-metadata-action" {
    tags = ["metax/app:dev"]
  }

  target "app" {
    inherits = ["docker-metadata-action"]
    context  = "app"
  }
```
