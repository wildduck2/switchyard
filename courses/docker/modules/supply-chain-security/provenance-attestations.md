---
id: provenance-attestations
title: Provenance attestations
summary: "An SBOM says what is in an image; provenance says how it came to be: from which source and commit, on which base images, with which build arguments, by which builder. BuildKit writes it in SLSA's format on every push. Read it back, choose between min and max, build from Git so that every input is pinned, and know what provenance gives away and what it cannot prove on its own."
minutes: 24
objectives:
  - Read the source, commit, base images and builder that an image's provenance names
  - Choose between min and max, and know what max publishes, build argument values included
  - Read the predicate type and the index entry that ties an attestation to its image
  - Build from a Git URL so that the provenance pins every input, and name the builder
  - Know which SLSA build level BuildKit's provenance reaches, and what signing adds
sources:
  - title: Provenance attestations
    url: https://docs.docker.com/build/metadata/attestations/slsa-provenance/
  - title: "Attestations with GitHub Actions"
    url: https://docs.docker.com/build/ci/github-actions/attestations/
  - title: "SLSA security levels"
    url: https://slsa.dev/spec/v1.0/levels
resources:
  - title: "BuildKit's SLSA definitions"
    url: https://github.com/moby/buildkit/blob/master/docs/attestations/slsa-definitions.md
    kind: reference
    note: "Every field BuildKit writes into provenance, for SLSA v0.2 and v1."
  - title: docker buildx history
    url: https://docs.docker.com/reference/cli/docker/buildx/history/
    kind: docs
    note: "Past builds on a builder, with their provenance, logs and results."
---

## What provenance records

**Provenance** is a record of how an artifact was built. BuildKit writes it in the format of SLSA (Supply-chain Levels for Software Artifacts, said "salsa"), as an in-toto statement in the attestation manifest, beside the SBOM from the last lesson. A push gets one even without asking, in `min` mode. It has two halves: `buildDefinition`, what the builder was asked to do, and `runDetails`, who did it and when.

This build pushes an image from a folder that is a Git checkout:

```sh runnable
docker buildx build --build-arg VERSION=1.4.0 -t localhost:5000/prov:min --push .
docker buildx imagetools inspect localhost:5000/prov:min --format '{{json .Provenance.SLSA}}' > prov.json
```

| Field | In `prov.json` |
| --- | --- |
| `buildDefinition.externalParameters.configSource` | `{"path": "Dockerfile"}` |
| `buildDefinition.externalParameters.request` | the frontend, `dockerfile.v0`, and the local folders it read, `context` and `dockerfile` |
| `buildDefinition.internalParameters` | the builder's platform, `linux/arm64`, and the Dockerfile frontend's version, `1.27.0` |
| `buildDefinition.resolvedDependencies` | every image the build pulled, with its digest |
| `runDetails.builder.id` | empty, until you name the builder |
| `runDetails.metadata` | `invocationId`, `startedOn`, `finishedOn`, how complete the record is, and the Git source |

`resolvedDependencies` answers a question that a tag cannot: which `alpine:3.22` was this built on?

```console runnable
$ jq -r '.buildDefinition.resolvedDependencies[] | "\(.uri) \(.digest.sha256)"' prov.json
pkg:docker/alpine@3.22?platform=linux%2Farm64 5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
```

The tag moves with every Alpine release; the digest stays what the build used. When a base image turns out to be bad, the provenance of every image in a registry says which were built on it. A build with `--sbom=true` lists the scanner image here too, `pkg:docker/docker/buildkit-syft-scanner@stable-1`.

## Where the source comes from

Building a folder that is a Git checkout, Buildx reads the remote and the commit and sends them along, and the provenance records them in `runDetails.metadata.buildkit_metadata.vcs`:

```console runnable
$ jq -c '.runDetails.metadata.buildkit_metadata.vcs' prov.json
{"localdir:context":".","localdir:dockerfile":".","revision":"430fc1f9dbaed8c041a70872ac0f34800d70318e","source":"https://github.com/example/app.git"}
```

**Credentials are masked.** The remote in that checkout has a token in it, and the provenance does not:

```console runnable
$ git remote get-url origin
https://ci-bot:labtoken@github.com/example/app.git
$ jq -c '.runDetails.metadata.buildkit_metadata.vcs' min.json
{"localdir:context":".","localdir:dockerfile":".","revision":"9d1683e2fcdeba8125d98f2ad8cbd32dca33443f","source":"https://xxxxx:xxxxx@github.com/example/app.git"}
```

Both halves are replaced, so the user name goes too. The URL is no longer one you can clone, which is the right trade.

**Uncommitted changes are not.** Edit a file without committing, build, and the revision is the last commit, with nothing in the record to say the files differed:

```console runnable
$ git rev-parse HEAD
9d1683e2fcdeba8125d98f2ad8cbd32dca33443f
$ git status --porcelain
 M Dockerfile
$ docker buildx imagetools inspect localhost:5000/prov:dirty --format '{{json .Provenance.SLSA}}' |
    jq -r '.runDetails.metadata.buildkit_metadata.vcs.revision'
9d1683e2fcdeba8125d98f2ad8cbd32dca33443f
```

The image was built from a modified `Dockerfile` and its provenance names a commit that does not contain the modification. Nothing in the record is false — Buildx reported the checkout's `HEAD`, which is what it was asked for — and nothing in it is useful for finding the source either. Build releases from a clean checkout.

`BUILDX_GIT_INFO=0` leaves the Git source out. `BUILDX_GIT_LABELS=1` also writes it into the image as labels, which `docker inspect` shows without any attestation tooling at all:

```console runnable
$ docker buildx build --load -t prov/labels:1 .
$ docker image inspect prov/labels:1 -f '{{json .Config.Labels}}'
null
$ BUILDX_GIT_LABELS=1 docker buildx build --load -t prov/labels:2 .
$ docker image inspect prov/labels:2 -f '{{json .Config.Labels}}'
{"com.docker.image.source.entrypoint":"Dockerfile","org.opencontainers.image.revision":"9d1683e2fcdeba8125d98f2ad8cbd32dca33443f","org.opencontainers.image.source":"https://xxxxx:xxxxx@github.com/example/app.git"}
```

Three labels, not two: the path of the Dockerfile inside the repository comes with them. The masking holds here too — a label is part of the image config, readable by anyone who can pull, so this is the one place it matters most.

That record is only what Buildx found in `.git`. The files BuildKit read came from a folder, which has no digest, so the provenance cannot pin them: `buildkit_completeness` says `"resolvedDependencies": false`. Give BuildKit a Git URL instead, and it fetches the commit itself and records it with its hash. Here from a repository served on the node:

```console runnable
$ docker buildx build -t localhost:5000/prov:git --push "http://127.0.0.1:8088/app.git#master"
$ docker buildx imagetools inspect localhost:5000/prov:git --format '{{json .Provenance.SLSA}}' |
    jq -c '.buildDefinition.externalParameters.configSource, .buildDefinition.resolvedDependencies[1], .runDetails.metadata.buildkit_completeness'
{"digest":{"sha1":"430fc1f9dbaed8c041a70872ac0f34800d70318e"},"path":"Dockerfile","uri":"http://127.0.0.1:8088/app.git#master"}
{"digest":{"sha1":"430fc1f9dbaed8c041a70872ac0f34800d70318e"},"uri":"http://127.0.0.1:8088/app.git#master"}
{"request":true,"resolvedDependencies":true}
```

Every input now has a digest: the base image and the commit. That is what a build from a CI checkout of a pinned commit, or from `docker buildx build https://github.com/OWNER/REPO.git#COMMIT`, records.

```quiz
id: complete-provenance
question: "The same Dockerfile is built twice: from a local checkout, then from the repository's Git URL at the same commit. Only the second has `buildkit_completeness.resolvedDependencies` true. Why?"
options:
  - "Local builds skip provenance for the files they copy"
  - text: "BuildKit read the local files from a folder, which has no digest; from the Git URL it fetched a commit, and recorded its hash"
    correct: true
  - "The first build had uncommitted changes"
  - "Git URLs turn on `mode=max`"
explain: "Buildx still records the checkout's remote and commit in `buildkit_metadata.vcs`, but only as what it found in `.git`, not as an input BuildKit resolved."
```

## min and max

`--provenance=mode=max`, short for `--attest type=provenance,mode=max`, records much more. Built with `--build-arg VERSION=1.4.0` and a secret mount for a token, the same two-step build's provenance grows four times over:

```console runnable
$ wc -c min.json max.json
     1852 min.json
     7608 max.json
     9460 total
```

The gap widens with the number of build steps, because most of what `max` adds is per-step:

| Recorded | min | max |
| --- | --- | --- |
| base images and their digests, source and commit, times, platform | yes | yes |
| build argument values: `"build-arg:VERSION": "1.4.0"` | no | yes |
| secret IDs: `{"id": "token", "optional": true}` | no | yes |
| every build step, with its command and environment, in `internalParameters.buildConfig` | no | yes |
| the Dockerfile itself, base64 in `buildkit_metadata.source` | no | yes |
| the layers each step made, in `buildkit_metadata.layers` | no | yes |

`max` is what makes a build reproducible from its record. It also publishes all of it to anyone who can pull the image, build arguments first.

In that `max` provenance, the build argument's value is there and the secret's is not:

```console runnable
$ jq -c '.buildDefinition.externalParameters.request.args' max.json
{"build-arg:VERSION":"1.4.0"}
$ jq -c '.buildDefinition.externalParameters.request.secrets' max.json
[{"id":"token","optional":true}]
$ grep -c labtoken max.json
0
```

The secret is named, never quoted: its ID, and whether the build required it. Not one byte of its value is in the record. Build the same thing with the token as a build argument instead, and ask the provenance where that string appears:

```console runnable
$ docker buildx build --provenance=mode=max --build-arg NPM_TOKEN=labtoken -t localhost:5000/prov:leak --push .
$ jq -r 'paths(scalars) as $p | select(getpath($p) | tostring | test("labtoken")) | $p | map(tostring) | join(".")' leak.json
buildDefinition.externalParameters.request.args.build-arg:NPM_TOKEN
buildDefinition.externalParameters.request.root.request.args.build-arg:NPM_TOKEN
buildDefinition.internalParameters.buildConfig.llbDefinition.1.op.Op.exec.meta.env.1
```

Three places, from one flag. The first two are the request as the client sent it, recorded twice because `max` keeps the frontend's own request as well. The third is the worst of them — the environment of a build step:

```console runnable
$ jq -r '.buildDefinition.internalParameters.buildConfig.llbDefinition[1].op.Op.exec.meta.env[]' leak.json
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
NPM_TOKEN=labtoken
```

That is every `RUN` after the `ARG`, each with the value in its environment, published in an attestation that anyone who can pull the image can read. Redacting it later is not possible: the attestation is content-addressed and already pushed. A secret mount, from [[buildkit-builds]], is the fix, and `min` leaves secrets out of the record entirely.

In GitHub Actions, `docker/build-push-action` adds provenance by default: `mode=max` for a public repository, `mode=min` for a private one.

Other options of `--attest type=provenance`:

| Option | Does |
| --- | --- |
| `builder-id=URL` | fills `runDetails.builder.id`, such as the CI run that built the image |
| `version=v0.2` | writes SLSA 0.2 instead, predicate type `https://slsa.dev/provenance/v0.2`, with `invocation`, `materials` and `metadata`, for tools that only read the older format |

The docs still name v0.2 as the default; the sandbox's Buildx writes v1. `imagetools` reports both under the key `SLSA`, so to see which was written you have to read the attestation itself — find the manifest the index marks as one, and fetch the blob it points at:

```console runnable
$ docker buildx imagetools inspect localhost:5000/prov:min --raw | jq -r '.manifests[] | select(.annotations) | .annotations'
{
  "vnd.docker.reference.digest": "sha256:30eb1e1a7c0e5082d9c425d225621e587eba9b09b585f489d782f7cfceec9ce1",
  "vnd.docker.reference.type": "attestation-manifest"
}
$ curl -s "http://localhost:5000/v2/prov/blobs/$BLOB" | jq -r .predicateType
https://slsa.dev/provenance/v1
```

`vnd.docker.reference.digest` is the image manifest this attestation is about, which is how a verifier knows the two belong together. Built with `version=v0.2`, the same blob says `https://slsa.dev/provenance/v0.2`, and the predicate underneath is a different shape:

```console runnable
$ curl -s "http://localhost:5000/v2/prov/blobs/$BLOB_V02" | jq -r '.predicate | keys[]'
buildType
builder
invocation
materials
metadata
$ curl -s "http://localhost:5000/v2/prov/blobs/$BLOB_V1" | jq -r '.predicate | keys[]'
buildDefinition
runDetails
```

So a tool written against v0.2 looks for `materials` and `invocation`, and finds neither in a v1 record. That is the only reason to ask for the older version.

`--provenance=false`, or `BUILDX_NO_DEFAULT_ATTESTATIONS=1` in the environment, pushes a plain image manifest with no index at all, as some older registries and tools expect:

```console runnable
$ docker buildx build --provenance=false -t localhost:5000/prov:none --push .
$ docker buildx imagetools inspect localhost:5000/prov:none --raw | jq -r .mediaType
application/vnd.oci.image.manifest.v1+json
$ docker buildx imagetools inspect localhost:5000/prov:min --raw | jq -r '.mediaType, (.manifests | length)'
application/vnd.oci.image.index.v1+json
2
```

A manifest against an index of two: the image, and the attestation beside it. That second entry is what a registry or a tool that does not understand indexes trips over, and what turning provenance off removes.

A Bake target takes the same options as a list:

```hcl
target "app" {
  tags   = ["localhost:5000/app:bake"]
  attest = ["type=sbom", "type=provenance,mode=max,builder-id=https://ci.example.com/runs/42"]
}
```

```quiz
id: build-arg-token
question: "A CI job runs `docker build --build-arg NPM_TOKEN=$NPM_TOKEN --provenance=mode=max -t registry.example.com/web:1 --push .` Who can read the token?"
options:
  - "Nobody: provenance records build argument names, not values"
  - "Only the CI job, because provenance stays in the build cache"
  - text: "Anyone who can pull the image, from its provenance attestation"
    correct: true
  - "Only people with push access to the repository"
explain: "`max` records build argument values, and the environment of each `RUN` step. Mount the token as a secret: `--secret id=npm,env=NPM_TOKEN` and `RUN --mount=type=secret,id=npm,env=NPM_TOKEN`."
```

## Build history keeps it too

BuildKit keeps a record of every build, provenance included, whether or not the build attached one:

```console runnable
$ docker buildx history inspect
Name:           prov
...
VCS Repository: https://github.com/example/app.git
VCS Revision:   430fc1f9dbaed8c041a70872ac0f34800d70318e
...
Materials:
URI                                             DIGEST
pkg:docker/alpine@3.22?platform=linux%2Farm64   sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8

Attachments:
DIGEST          PLATFORM      TYPE
sha256:ee5b…                  https://slsa.dev/provenance/v1
sha256:d92c…    linux/arm64   application/vnd.oci.image.manifest.v1+json
```

`docker buildx history inspect attachment --type provenance` prints the predicate of the latest build, or of the build whose ref you give, which shows what an attestation would contain before anything is pushed. `docker buildx history ls` lists the refs.

## What it proves, and what it does not

SLSA's build track has three levels, each a claim about the provenance and the platform that made it:

| Level | Requires | BuildKit |
| --- | --- | --- |
| Build L1 | provenance exists, saying how the artifact was built | any push |
| Build L2 | a hosted build platform generates it and signs it | a CI service that signs the provenance it attaches |
| Build L3 | builds are isolated from each other, and the signing key is out of reach of build steps | the hosted platform's job, not BuildKit's |

BuildKit's attestation is unsigned. Anyone who can push to a repository can push an index with provenance of their own making, pointing at any commit. It becomes evidence once it is signed and the signature is checked, which is the lesson Signing and verification. Even then it records what the builder was told and fetched; it says nothing about whether the code at that commit is safe.

```quiz
id: dirty-revision
question: "You change `app.py` without committing, then build and push the checkout. Its latest commit is `430fc1f`. What does the provenance record as the revision?"
options:
  - "`430fc1f-dirty`"
  - "No revision, because the tree has changes"
  - text: "`430fc1f`, with nothing saying the files differ from it"
    correct: true
  - "The digest of the changed `app.py`"
explain: "Buildx records the checkout's HEAD. Build releases from a clean checkout, or from the Git URL, so that the commit is what BuildKit actually read."
```

```command
id: push-max-provenance
question: "Build the current folder with maximum provenance and push it as `localhost:5000/app:3`."
accept:
  - docker build --provenance=mode=max -t localhost:5000/app:3 --push .
  - docker buildx build --provenance=mode=max -t localhost:5000/app:3 --push .
  - docker build -t localhost:5000/app:3 --provenance=mode=max --push .
  - docker build --attest type=provenance,mode=max -t localhost:5000/app:3 --push .
pattern: '^docker (buildx )?build(?=.* (--provenance(=| )mode=max|--attest(=| )type=provenance,mode=max)( |$))(?=.* (-t|--tag)(=| )localhost:5000/app:3( |$))(?=.* --push( |$))( (--provenance(=| )mode=max|--attest(=| )type=provenance,mode=max|(-t|--tag)(=| )localhost:5000/app:3|--push))+ \.$'
```

```mistakes
- **Passing credentials as build arguments with `mode=max`.** Everyone who can pull the image can read them; use secret mounts.
- **Trusting the revision of a dirty checkout.** Buildx records the last commit, not the files it sent.
- **Reading unsigned provenance as proof.** Anyone who can push can write it; verify a signature first.
- **Expecting a plain manifest after a push.** The provenance BuildKit adds by default makes an index; `--provenance=false` if a tool cannot read one.
- **Looking for v0.2 fields in v1.** `materials` is `resolvedDependencies` now, and `invocation` is `externalParameters`.
```

## Practice

```task
id: trace-an-image
title: Trace an image to its source
goal: |
  The button below builds `~/lab/prov/src`, a Git checkout, and pushes it as **localhost:5000/team/api:1** with maximum provenance. Using only what the registry holds about that image, write:

  - the commit it was built from into `~/lab/prov/commit.txt`
  - the digest of its base image, as `sha256:` and the hex digits, into `~/lab/prov/base.txt`
  - the value of the build argument `VERSION` into `~/lab/prov/version.txt`
hints:
  - "`docker buildx imagetools inspect localhost:5000/team/api:1 --format '{{json .Provenance.SLSA}}'` prints the provenance."
  - "The commit is in `runDetails.metadata.buildkit_metadata.vcs`, the base image in `buildDefinition.resolvedDependencies`, the build arguments in `buildDefinition.externalParameters.request.args`."
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  mkdir -p /home/learner/lab/prov/src && cd /home/learner/lab/prov/src
  if [ ! -d .git ]; then
    printf 'FROM alpine:3.22\nARG VERSION=dev\nRUN echo "$VERSION" > /version\nCMD ["cat", "/version"]\n' > Dockerfile
    git init -q -b main && git add Dockerfile
    git -c user.name=lab -c user.email=lab@example.com commit -qm "api $(date +%s)"
    git remote add origin https://github.com/example/api.git
  fi
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
  docker buildx build -q --provenance=mode=max --build-arg VERSION=2.7.1 -t localhost:5000/team/api:1 --push . >/dev/null
checks:
  - name: commit.txt names the commit the image was built from
    run: '[ "$(tr -d " \n" < /home/learner/lab/prov/commit.txt)" = "$(git -C /home/learner/lab/prov/src rev-parse HEAD)" ] && echo same'
    expect: same
  - name: base.txt names the base image's digest
    run: '[ "$(tr -d " \n" < /home/learner/lab/prov/base.txt)" = "$(docker buildx imagetools inspect localhost:5000/team/api:1 --format "{{json .Provenance.SLSA}}" | jq -r ".buildDefinition.resolvedDependencies[] | select(.uri | startswith(\"pkg:docker/alpine@\")) | \"sha256:\" + .digest.sha256")" ] && echo same'
    expect: same
  - name: version.txt has the build argument's value
    run: tr -d ' \n' < /home/learner/lab/prov/version.txt
    expect: 2.7.1
solution: |
  docker buildx imagetools inspect localhost:5000/team/api:1 --format '{{json .Provenance.SLSA}}' > /tmp/prov.json
  jq -r '.runDetails.metadata.buildkit_metadata.vcs.revision' /tmp/prov.json > /home/learner/lab/prov/commit.txt
  jq -r '.buildDefinition.resolvedDependencies[] | select(.uri | startswith("pkg:docker/alpine@")) | "sha256:" + .digest.sha256' /tmp/prov.json > /home/learner/lab/prov/base.txt
  jq -r '.buildDefinition.externalParameters.request.args["build-arg:VERSION"]' /tmp/prov.json > /home/learner/lab/prov/version.txt
```

```task
id: build-from-git
title: Provenance that pins every input
goal: |
  The button below serves a Git repository at **http://127.0.0.1:8088/app.git**, from a container named `gitweb`. Build its branch `main` straight from that URL and push it as **localhost:5000/app:git**, with provenance whose builder is **https://ci.example.com/runs/42**.
hints:
  - "The build context can be a Git URL, with the branch after `#`."
  - "`--provenance=mode=min,builder-id=URL` keeps the default mode and names the builder."
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  if [ ! -d /home/learner/lab/prov/srv/app.git ]; then
    rm -rf /home/learner/lab/prov/app && mkdir -p /home/learner/lab/prov/app && cd /home/learner/lab/prov/app
    printf 'FROM alpine:3.22\nCOPY message /message\nCMD ["cat", "/message"]\n' > Dockerfile
    echo "built from git" > message
    git init -q -b main && git add . && git -c user.name=lab -c user.email=lab@example.com commit -qm "app $(date +%s)"
    mkdir -p /home/learner/lab/prov/srv && git clone -q --bare /home/learner/lab/prov/app /home/learner/lab/prov/srv/app.git
    git -C /home/learner/lab/prov/srv/app.git update-server-info
  fi
  docker inspect gitweb >/dev/null 2>&1 || docker run -d --name gitweb -p 127.0.0.1:8088:80 -v /home/learner/lab/prov/srv:/usr/share/nginx/html:ro nginx:alpine >/dev/null
  docker start gitweb >/dev/null
checks:
  - name: The provenance records the commit on main as the build's source
    run: '[ "$(docker buildx imagetools inspect localhost:5000/app:git --format "{{json .Provenance.SLSA}}" | jq -r .buildDefinition.externalParameters.configSource.digest.sha1)" = "$(git --git-dir /home/learner/lab/prov/srv/app.git rev-parse main)" ] && echo same'
    expect: same
  - name: Every input is pinned
    run: docker buildx imagetools inspect localhost:5000/app:git --format '{{json .Provenance.SLSA}}' | jq -c .runDetails.metadata.buildkit_completeness
    expect: '{"request":true,"resolvedDependencies":true}'
  - name: The builder is named
    run: docker buildx imagetools inspect localhost:5000/app:git --format '{{json .Provenance.SLSA}}' | jq -r .runDetails.builder.id
    expect: https://ci.example.com/runs/42
  - name: The image runs
    run: docker run --rm localhost:5000/app:git
    expect: built from git
solution: |
  docker buildx build --provenance=mode=min,builder-id=https://ci.example.com/runs/42 -t localhost:5000/app:git --push "http://127.0.0.1:8088/app.git#main"
```

```exercise
id: bake-attestations
title: Attestations without a leak
prompt: |
  This Bake file builds `api` and passes it a token as a build argument. The Dockerfile beside it already reads the token from a secret mount with the ID `token`, and builds only when it gets one.

  Change the file so that `docker buildx bake --push api`, run with the token in the environment variable `TOKEN`:

  - builds, getting the token as the secret `token`
  - attaches an SBOM, and provenance in `max` mode whose builder is `https://ci.example.com/runs/42`
  - publishes the token nowhere in the provenance
file: /home/learner/lab/bake/docker-bake.hcl
lang: hcl
starter: |
  variable "TOKEN" {}

  target "api" {
    tags = ["localhost:5000/team/api:2"]
    args = {
      VERSION = "2.0.0"
      TOKEN   = TOKEN
    }
  }
lint:
  - name: api attaches attestations
    match: 'attest\s*='
  - name: api mounts a secret
    match: 'secret\s*='
before: |
  mkdir -p /home/learner/lab/bake
  printf 'FROM alpine:3.22\nARG VERSION=dev\nRUN --mount=type=secret,id=token,env=TOKEN test -n "$TOKEN" && echo "$VERSION" > /version\nCMD ["cat", "/version"]\n' > /home/learner/lab/bake/Dockerfile
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
checks:
  - name: bake builds and pushes api with the token as a secret
    run: cd /home/learner/lab/bake && TOKEN=s3cr3t-lab-token docker buildx bake --push api >/dev/null 2>&1 && docker run --rm localhost:5000/team/api:2
    expect: 2.0.0
  - name: The image has an SBOM and provenance
    run: att=$(crane manifest --insecure localhost:5000/team/api:2 | jq -r '.manifests[] | select(.annotations["vnd.docker.reference.type"] == "attestation-manifest") | .digest'); [ -n "$att" ] && crane manifest --insecure localhost:5000/team/api@$att | jq -r '.layers[].annotations["in-toto.io/predicate-type"]' | sort
    expect: |-
      https://slsa.dev/provenance/v1
      https://spdx.dev/Document
  - name: The provenance is max, with the builder named
    run: docker buildx imagetools inspect localhost:5000/team/api:2 --format '{{json .Provenance.SLSA}}' | jq -r '[.runDetails.builder.id, .buildDefinition.externalParameters.request.args["build-arg:VERSION"]] | join(" ")'
    expect: https://ci.example.com/runs/42 2.0.0
  - name: The token is nowhere in the provenance
    run: p=$(docker buildx imagetools inspect localhost:5000/team/api:2 --format '{{json .Provenance}}') && [ -n "$p" ] && echo "$p" | grep -c s3cr3t-lab-token
    expect: "0"
solution: |
  variable "TOKEN" {}

  target "api" {
    tags   = ["localhost:5000/team/api:2"]
    args   = { VERSION = "2.0.0" }
    secret = ["id=token,env=TOKEN"]
    attest = ["type=sbom", "type=provenance,mode=max,builder-id=https://ci.example.com/runs/42"]
  }
```
