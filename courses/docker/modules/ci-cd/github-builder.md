---
id: github-builder
title: Docker's reusable build workflows
summary: "Docker GitHub Builder moves a whole build job into reusable workflows that Docker maintains: Buildx and BuildKit setup, the runner for each platform, cache, provenance, signing and the multi-platform manifest. This lesson calls `build.yml` and `bake.yml` with act, follows the four jobs a call becomes through the v1.17.0 source, and shows the rules they enforce: the runner mapping, when signing happens, a source that comes from the Git server at the pushed commit, one Bake target per call, registry identities that may hold no secrets, and why only GitHub-hosted runners are allowed."
minutes: 50
objectives:
  - Call `build.yml` or `bake.yml` with the permissions, inputs and secrets they need, and read the outputs they return
  - Predict the platform jobs and their runners from `platforms`, `distribute` and a `runner` mapping
  - Explain what the prepare, build and finalize jobs do, and why the build uses the pushed commit and not the checkout
  - Choose between `registry-auths` and `registry-identities`, and know what the validator rejects
sources:
  - title: "Docker GitHub Builder"
    url: https://docs.docker.com/build/ci/github-actions/github-builder/
  - title: "Docker GitHub Builder architecture"
    url: https://docs.docker.com/build/ci/github-actions/github-builder/architecture/
  - title: "Build with Docker GitHub Builder"
    url: https://docs.docker.com/build/ci/github-actions/github-builder/build/
  - title: "Bake with Docker GitHub Builder"
    url: https://docs.docker.com/build/ci/github-actions/github-builder/bake/
resources:
  - title: "docker/github-builder"
    url: https://github.com/docker/github-builder
    kind: tool
    note: "`build.yml`, `bake.yml`, `verify.yml` and the README's tables of inputs, secrets and outputs. This lesson reads v1.17.0."
  - title: "GitHub Docs: reuse workflows"
    url: https://docs.github.com/en/actions/how-tos/reuse-automations/reuse-workflows
    kind: reference
    note: "`jobs.<id>.uses`, `with`, `secrets`, `permissions` and outputs of a called workflow."
  - title: "docker/github-builder#56"
    url: https://github.com/docker/github-builder/issues/56
    kind: article
    note: "Why cache entries written outside the trusted workflow must not reach a later build."
  - title: "Docker Hub OIDC connections"
    url: https://docs.docker.com/enterprise/security/oidc-connections/
    kind: docs
    note: "The `connection_id` a `dockerhub` registry identity needs."
---

## Steps, or one call

Every GitHub Actions lesson so far wrote the build job step by step: login-action, setup-qemu-action, setup-buildx-action, metadata-action, build-push-action. The docs sum up what that costs: "your repository owns every detail of how the build runs", including "runner selection, cache setup, Provenance settings, signing behavior, and multi-platform manifest handling" (from the docs). Docker GitHub Builder moves that into reusable workflows in the `docker/github-builder` repository, "so your workflow only decides when to build and which inputs to pass" (from the docs).

This is the conventional job the docs start from (from the docs):

```yaml
jobs:
  docker:
    runs-on: ubuntu-latest
    steps:
      - name: Login to Docker Hub
        uses: docker/login-action@v4
        with:
          username: ${{ vars.DOCKERHUB_USERNAME }}
          password: ${{ secrets.DOCKERHUB_TOKEN }}

      - name: Set up QEMU
        uses: docker/setup-qemu-action@v4

      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@v4

      - name: Docker meta
        uses: docker/metadata-action@v6
        id: meta
        with:
          images: name/app

      - name: Build and push
        uses: docker/build-push-action@v7
        with:
          push: ${{ github.event_name != 'pull_request' }}
          tags: ${{ steps.meta.outputs.tags }}
          labels: ${{ steps.meta.outputs.labels }}
          cache-from: type=gha
          cache-to: type=gha
```

And this is the same build as a call (from the docs):

```yaml
jobs:
  build:
    uses: docker/github-builder/.github/workflows/build.yml@v1
    permissions:
      contents: read # to fetch the repository content
      id-token: write # for signing attestation(s) with GitHub OIDC Token
    with:
      output: image
      push: ${{ github.event_name != 'pull_request' }}
      meta-images: name/app
    secrets:
      registry-auths: |
        - registry: docker.io
          username: ${{ vars.DOCKERHUB_USERNAME }}
          password: ${{ secrets.DOCKERHUB_TOKEN }}
```

What each key of the call does:

- **`uses:`** on a job, not on a step, makes the job a call to another workflow: `<owner>/<repo>/<path to the workflow file>@<ref>`. A calling job has no `runs-on` and no `steps`; the called workflow brings its own jobs.
- **`with:`** passes the inputs the called workflow declares under `on.workflow_call.inputs`. `build.yml` declares 32 of them; a key it does not declare is an error. The only required one is `output`.
- **`secrets:`** passes the secrets it declares: `registry-auths` (a YAML list of logins, the format of login-action's `registry-auth`) and `github-token`. The `secrets` context is not allowed inside `with:`, so a password can only travel here.
- **`permissions:`** sets what the `GITHUB_TOKEN` may do in every job of the called workflow. `contents: read` lets the build fetch the repository; `id-token: write` lets a job ask GitHub for an OIDC token, which the workflow uses to sign attestation manifests, to sign and verify cache entries, and for keyless logins to Docker Hub, AWS and Google Cloud.

Two entry points exist. `build.yml` takes Dockerfile inputs close to build-push-action's (`context`, `file`, `target`, `build-args`, `labels`, `annotations`, `platforms`). `bake.yml` takes a Bake definition (`files`, `target`, `set`, `vars`) and builds one target per call. A third, `verify.yml`, checks the signatures a build produced. The docs list what the centralised path gives you: "a pinned BuildKit environment", multi-platform builds distributed "across runners when that helps", and "signed SLSA provenance that records both the source commit and the builder identity" (from the docs).

## What `@v1` runs

`@v1` is a Git tag in `docker/github-builder`, and it moves: each 1.x release points it at a new commit.

```console runnable
$ git ls-remote https://github.com/docker/github-builder.git refs/tags/v1 refs/tags/v1.17.0
58cb9f5b71b1836d6f690c1e95effdeb9b98cb8a	refs/tags/v1
58cb9f5b71b1836d6f690c1e95effdeb9b98cb8a	refs/tags/v1.17.0
```

`git ls-remote` asks a remote for its refs without cloning. Both tags point at the same commit today, so `@v1` runs v1.17.0. To freeze the workflow, call it by commit: `build.yml@58cb9f5b71b1836d6f690c1e95effdeb9b98cb8a # v1.17.0`.

A release fixes more than the YAML. The top of `build.yml` pins every tool it uses (from the source):

```yaml
env:
  BUILDX_VERSION: "v0.36.1"
  BUILDKIT_IMAGE: "moby/buildkit:v0.32.2"
  SBOM_IMAGE: "docker/buildkit-syft-scanner:1.12.0"
  BINFMT_IMAGE: "tonistiigi/binfmt:qemu-v10.2.3-68"
  RUNTIME_MODULE: "@docker/github-builder-runtime@0.95.0"
  RUNTIME_INSTALL_ARGS: |
    --loglevel=error
    --no-save
    --package-lock=false
    --ignore-scripts
    --omit=dev
    --prefer-offline
    --fund=false
    --audit=false
  COSIGN_VERSION: "v3.1.3"
  LOCAL_EXPORT_DIR: "/tmp/buildx-output"
  MATRIX_SIZE_LIMIT: "20"
  BUILDX_METADATA_PROVENANCE: "false"
  BUILDX_SEND_GIT_QUERY_AS_INPUT: "true"
  NPM_CONFIG_FETCH_RETRIES: "5"
```

| Variable | What it fixes |
| --- | --- |
| `BUILDX_VERSION` | the Buildx client setup-buildx-action downloads; the one on the runner is not used |
| `BUILDKIT_IMAGE` | the BuildKit image of the `docker-container` builder every job creates |
| `SBOM_IMAGE` | the SBOM generator when `sbom: true` |
| `BINFMT_IMAGE` | the QEMU installer when `setup-qemu: true` |
| `RUNTIME_MODULE` | an npm package with the JavaScript every `github-script` step `require`s: input parsing, Cosign, Sigstore, Buildx and imagetools wrappers |
| `RUNTIME_INSTALL_ARGS` | flags for `npm install`: errors only, no `package.json` or lock file written, no install scripts run, no dev dependencies, the npm cache first, no funding or audit messages |
| `COSIGN_VERSION` | the Cosign that signs and verifies |
| `LOCAL_EXPORT_DIR` | where `output: local` writes files on the runner |
| `MATRIX_SIZE_LIMIT` | the most platform jobs one call may start |
| `BUILDX_METADATA_PROVENANCE` | `false`: Buildx leaves provenance out of the metadata file (see [Buildx variables](/courses/docker/buildkit-builds/build-tool-variables)) |
| `BUILDX_SEND_GIT_QUERY_AS_INPUT` | `true`: Buildx resolves a Git context URL with a `?query` itself and sends it as the build's input, instead of handing the query string to the Dockerfile frontend (from the source) |
| `NPM_CONFIG_FETCH_RETRIES` | npm retries a failed download five times |

So upgrading BuildKit or Cosign in your builds means moving to a newer github-builder release, not editing your workflow.

## Running it in the sandbox

act runs reusable workflows, but this one needs four workarounds, and each says something about how the workflow is built.

1. Every step of the workflow that runs JavaScript uses `actions/github-script`, which needs a GitHub token, so act runs with `-s GITHUB_TOKEN=labtoken`. With a token set, act uses it to download every action from GitHub, and GitHub refuses the fake one. So a wrapper, `act-gb`, maps every action the workflow pins, by commit, to a local clone:

   ```bash
   #!/bin/bash
   # act with every action github-builder v1.17.0 pins mapped to a local clone
   C=/home/learner/lab/ci/gbcache
   exec act "$@" -P ubuntu-24.04-arm=-self-hosted \
     --local-repository docker/github-builder@v1=${GB_DIR:-$C/github-builder} \
     --local-repository actions/github-script@3a2844b7e9c422d3c10d287c895573f7108da1b3=$C/github-script \
     --local-repository docker/setup-buildx-action@37fe631027851001ddb9b187196cc803df7f5f0e=$C/setup-buildx-action \
     --local-repository docker/build-push-action@53b7df96c91f9c12dcc8a07bcb9ccacbed38856a=$C/build-push-action \
     --local-repository docker/bake-action@d3418bd7d0e9324001bca92fa8ba175ea7e6dc9b=$C/bake-action \
     --local-repository docker/setup-qemu-action@96fe6ef7f33517b61c61be40b68a1882f3264fb8=$C/setup-qemu-action \
     --local-repository aws-actions/configure-aws-credentials@e6de054238d6b7531b4efff3b6587d9aade6a06c=$C/configure-aws-credentials \
     --local-repository google-github-actions/auth@7c6bc770dae815cd3e89ee6cdf493a5fab2cc093=$C/gcp-auth \
     --local-repository actions/upload-artifact@043fb46d1a93c77aae656e7c1c64a875d1fc6a0a=$C/upload-artifact
   ```

   `-P ubuntu-24.04-arm=-self-hosted` runs jobs labelled `ubuntu-24.04-arm` directly on the node, as `~/.actrc` already does for `ubuntu-24.04`. The action clones are checked out at the exact commits `build.yml` pins; act loads even the actions of steps whose `if:` is false, so AWS, Google and QEMU are there too.
2. `build.yml` calls another workflow with a local path, `uses: ./.github/workflows/setup-registry-identities.yml`. act looks for that path in the caller's repository, not in `docker/github-builder`, so the lab repository carries a copy.
3. The build jobs refuse to run anywhere but a GitHub-hosted runner. The runs below that get past that check use a lab copy of v1.17.0 without it, shown before they start.
4. The build fetches its source from the Git server, not from the runner's folder. The lab starts a `git daemon` on the node and points the workflow at it.

The repository at `~/lab/ci/gb` holds a Dockerfile with three stages (a `build` stage writing `/out/app.txt` from `ARG VERSION` and `TARGETPLATFORM`, a `binaries` stage with only that file, and a `runtime` stage that prints it) and caller workflows in `wf/`. The first caller:

```console runnable
$ cat wf/image.yml
name: ci

on:
  push:
    branches:
      - "main"

permissions:
  contents: read

jobs:
  build:
    uses: docker/github-builder/.github/workflows/build.yml@v1
    permissions:
      contents: read
      id-token: write
    with:
      output: image
      push: false
      platforms: linux/amd64,linux/arm64
      target: runtime
      build-args: |
        VERSION={{meta.version}}
      meta-images: localhost:5000/lab/app
      meta-tags: |
        type=ref,event=branch
        type=sha
```

`meta-images` is required for `output: image`: it names the image. `meta-tags` goes to metadata-action. `build-args` uses a template, `{{meta.version}}`, which the workflow fills in with metadata-action's version output.

## One call, four jobs

```diagram github-builder-jobs
Your one job becomes four: registry-identities and prepare, one build job per platform, and finalize, which assembles the result and returns the outputs.
```

```console runnable
$ act-gb push -W wf/image.yml -s GITHUB_TOKEN=labtoken > ../image.log 2>&1; echo "exit $?"
exit 1
$ grep -E 'Run Main|Job (succeeded|failed)' ../image.log
[registry-identities/setup-registry-identities/setup-registry-identities] ⭐ Run Main Install dependencies
[build/build/prepare            ] ⭐ Run Main Install dependencies
[registry-identities/setup-registry-identities/setup-registry-identities] ⭐ Run Main Validate registry identities
[registry-identities/setup-registry-identities/setup-registry-identities] 🏁  Job succeeded
[build/build/prepare            ] ⭐ Run Main Install Cosign
[build/build/prepare            ] ⭐ Run Main Check dependencies signatures
[build/build/prepare            ] ⭐ Run Main Set outputs
[build/build/prepare            ] 🏁  Job succeeded
[build/build/build-1            ] ⭐ Run Main Require GitHub-hosted Linux runner
[build/build/build-2            ] ⭐ Run Main Require GitHub-hosted Linux runner
[build/build/build-2            ] 🏁  Job failed
[build/build/build-1            ] 🏁  Job failed
```

`push` runs the workflow for a push event. `act` prints `Run Main <step>` as each step starts and `Job succeeded` or `Job failed` at the end of each job. The job names show the nesting: `build/build/prepare` is the `prepare` job of `build.yml`, called by the job `build`; `build-1` and `build-2` are the two entries of the build job's matrix. `finalize` never started, because the build jobs failed. Each build job stopped at its first step, which the next sections explain.

### registry-identities

The first job is itself a reusable workflow, `setup-registry-identities.yml`, called with `registry-login: ${{ inputs.push && inputs.output == 'image' }}`. With `push: false` there is nothing to log in to:

```console runnable
$ grep -E 'registry-identities.*(Registry|skipping)' ../image.log
[registry-identities/setup-registry-identities/setup-registry-identities]   | Registry authentication not required; skipping npm install
[registry-identities/setup-registry-identities/setup-registry-identities]   | Registry authentication not required; skipping validation
```

It validates the `registry-identities` input (a later section), and its outputs tell the build and finalize jobs which keyless logins to run.

### prepare: tools first

`prepare` runs on `ubuntu-24.04` whatever the platforms are, and its first three steps check the tools before anything reads your input. The first run on a clean machine shows them in full:

```text
[build/build/prepare            ]   | [command]/usr/bin/npm install --loglevel=error --no-save --package-lock=false --ignore-scripts --omit=dev --prefer-offline --fund=false --audit=false @docker/github-builder-runtime@0.95.0
[build/build/prepare            ]   | added 216 packages in 19s
[build/build/prepare            ] ⭐ Run Main Install Cosign
[build/build/prepare            ]   | Use 3.1.3 version spec cache key for v3.1.3
[build/build/prepare            ]   | GitHub Actions cache disabled
[build/build/prepare            ]   | Downloading https://github.com/sigstore/cosign/releases/download/v3.1.3/cosign-linux-arm64
[build/build/prepare            ]   | Downloading keyless verification bundle at https://github.com/sigstore/cosign/releases/download/v3.1.3/cosign-linux-arm64.sigstore.json
[build/build/prepare            ]   | Verifying keyless verification bundle signature
[build/build/prepare            ]   | Fetching Sigstore TUF trusted root metadata
[build/build/prepare            ]   | Verifying artifact signature
[build/build/prepare            ]   | Cosign binary signature verified! https://search.sigstore.dev?logIndex=2352242192
[build/build/prepare            ]   | Copying /home/learner/.cache/act/925e080a904db1ec/tmp/fa4b211b-4901-482c-b585-803e59d7daea to /home/learner/.bin/3.1.3/linux-arm64/cosign
[build/build/prepare            ]   | Cached to /home/learner/.bin/3.1.3/linux-arm64/cosign
[build/build/prepare            ]   | Fixing perms
[build/build/prepare            ]   | Added Cosign to PATH
[build/build/prepare            ]   | Binary path: /home/learner/.cache/act/925e080a904db1ec/tmp/docker-actions-toolkit-dkbBIf/cosign-bin/cosign
[build/build/prepare            ]   | [command]/home/learner/.cache/act/925e080a904db1ec/tmp/docker-actions-toolkit-dkbBIf/cosign-bin/cosign version --json
[build/build/prepare            ]   | {
[build/build/prepare            ]   |   "gitVersion": "v3.1.3",
[build/build/prepare            ]   |   "gitCommit": "11926fa5bbbbde47e88fc006b625a17769b743b2",
[build/build/prepare            ]   |   "gitTreeState": "clean",
[build/build/prepare            ]   |   "buildDate": "2026-08-05T23:43:27Z",
[build/build/prepare            ]   |   "goVersion": "go1.26.4",
[build/build/prepare            ]   |   "compiler": "gc",
[build/build/prepare            ]   |   "platform": "linux/arm64"
[build/build/prepare            ]   | }
[build/build/prepare            ]   ✅  Success - Main Install Cosign [43.448612729s]
[build/build/prepare            ]   ⚙  ::set-output:: result=
[build/build/prepare            ]   ⚙  ::add-path:: /home/learner/.cache/act/925e080a904db1ec/tmp/docker-actions-toolkit-dkbBIf/cosign-bin
[build/build/prepare            ] ⭐ Run Main Check dependencies signatures
```

- **Install dependencies** runs `npm install` with the flags from `RUNTIME_INSTALL_ARGS` and the pinned runtime package: 216 packages, in 19 s from the network and in 2 s the next time, from the npm cache (`--prefer-offline`). It tries three times, waiting 50 ms and then 100 ms, before it fails with `npm install failed after 3 attempts`.
- **Install Cosign** downloads the Cosign binary for the runner's architecture (`linux-arm64` here, because the node is an Arm machine) and its `.sigstore.json` bundle from Cosign's GitHub release, fetches Sigstore's trusted root through TUF, and checks the binary's signature; the link names its entry in Rekor, the transparency log. `ghaNoCache: true` keeps the binary out of the GitHub Actions cache, which is why the log says `GitHub Actions cache disabled`. It is copied to `~/.bin/3.1.3/linux-arm64/cosign`, added to `PATH`, and `cosign version --json` proves it runs.

On the next run the binary is found where it was cached, and the third step checks three images:

```console runnable
$ grep -E 'prepare.*(\[command\]npm|added [0-9]+ packages|Downloading|Verifying|Fetching|Cosign binary|Cached to|Signature manifest verified)' ../runners.log
[build/build/prepare            ]   | added 216 packages in 15s
[build/build/prepare            ]   | Cosign binary found in /home/learner/.bin/3.1.3/linux-arm64/cosign
[build/build/prepare            ]   ❓  ::group::Verifying moby/buildkit:v0.32.2
[build/build/prepare            ]   | Signature manifest verified: https://oci.dag.dev/?image=moby/buildkit@sha256:01f4fbfb03ba2ea383d0c1b6ad65cade2cf80f08493811deabcafe0269c4b4f3
[build/build/prepare            ]   ❓  ::group::Verifying docker/buildkit-syft-scanner:1.12.0
[build/build/prepare            ]   | Signature manifest verified: https://oci.dag.dev/?image=docker/buildkit-syft-scanner@sha256:93a1375d06f1876fe3e377344b2ba1fcf854a163552b91fc5b07a467a63d53ae
[build/build/prepare            ]   ❓  ::group::Verifying tonistiigi/binfmt:qemu-v10.2.3-68
[build/build/prepare            ]   | Signature manifest verified: https://oci.dag.dev/?image=tonistiigi/binfmt@sha256:d7ca2d20abcf2d7f55b2845cd893b7746f1f4149ecc32861a233add2014be6a8
$ grep -E 'prepare.*\[command\].*cosign verify' ../runners.log | head -1
[build/build/prepare            ]   | [command]cosign verify --experimental-oci11 --certificate-oidc-issuer https://token.actions.githubusercontent.com --certificate-identity-regexp ^https://github.com/docker/github-builder(-experimental)?/.github/workflows/bake.yml.*$ moby/buildkit@sha256:d13f03d347d55b25cee9c2dd9241f4a159d4200d634a6b6b7963b1aa1a66b44b
```

- **Check dependencies signatures** runs `cosign verify` on the BuildKit, SBOM and binfmt images the workflow pins, before any of them is used. `--experimental-oci11` finds signatures through the OCI 1.1 referrers of the digest. `--certificate-oidc-issuer https://token.actions.githubusercontent.com` accepts only certificates issued to a GitHub Actions job, and `--certificate-identity-regexp` only to a run of `bake.yml` in `docker/github-builder` or `docker/github-builder-experimental`: these images are built and signed by the same project's Bake workflow. The digest in the command is not the tag's index digest: the runtime looks up the attestation manifest for the runner's platform and verifies that, the same kind of object `build.yml` signs for you later. `Signature manifest verified` links the signature manifest in a registry browser.

This step reads from Docker Hub without logging in. While this lesson was being written, the machine's address used up Docker Hub's anonymous pull limit, and the check stopped the whole workflow before any build:

```console runnable
$ act-gb push -s GITHUB_TOKEN=labtoken --env GITHUB_SERVER_URL=git://172.17.0.1:9418 -W wf/bake-default.yml > ../bake-default.log 2>&1; echo "exit $?"
exit 1
$ grep -E 'prepare.*(Set bake source|git://|::error::|Job (succeeded|failed))' ../bake-default.log
[bake/bake/prepare            ]   ❗  ::error::Failed to verify tonistiigi/binfmt:qemu-v10.2.3-68: ERROR: failed to copy: httpReadSeeker: failed open: unexpected status from GET request to https://registry-1.docker.io/v2/tonistiigi/binfmt/manifests/sha256:7429dfa031ef51a2e784a23b5b6261cfc7f244ffca9dd71e405bb20fdc4c76da: 429 Too Many Requests%0Atoomanyrequests: You have reached your unauthenticated pull rate limit. https://www.docker.com/increase-rate-limit
[bake/bake/prepare            ] 🏁  Job failed
```

### prepare: your input

The fourth step, **Set outputs**, parses your input and prints what it decided:

```console runnable
$ sed -n '/::group::Set runner config/,/::endgroup::/p' ../image.log
[build/build/prepare            ]   ❓  ::group::Set runner config
[build/build/prepare            ]   | {
[build/build/prepare            ]   |   "defaultRunner": "ubuntu-24.04",
[build/build/prepare            ]   |   "rules": [
[build/build/prepare            ]   |     {
[build/build/prepare            ]   |       "pattern": "linux/arm",
[build/build/prepare            ]   |       "runner": "ubuntu-24.04-arm"
[build/build/prepare            ]   |     },
[build/build/prepare            ]   |     {
[build/build/prepare            ]   |       "pattern": "linux/arm64",
[build/build/prepare            ]   |       "runner": "ubuntu-24.04-arm"
[build/build/prepare            ]   |     }
[build/build/prepare            ]   |   ]
[build/build/prepare            ]   | }
[build/build/prepare            ]   ❓  ::endgroup::
$ sed -n '/::group::Set includes output/,/::endgroup::/p' ../image.log
[build/build/prepare            ]   ❓  ::group::Set includes output
[build/build/prepare            ]   | [
[build/build/prepare            ]   |   {
[build/build/prepare            ]   |     "index": 0,
[build/build/prepare            ]   |     "platform": "linux/amd64",
[build/build/prepare            ]   |     "runner": "ubuntu-24.04"
[build/build/prepare            ]   |   },
[build/build/prepare            ]   |   {
[build/build/prepare            ]   |     "index": 1,
[build/build/prepare            ]   |     "platform": "linux/arm64",
[build/build/prepare            ]   |     "runner": "ubuntu-24.04-arm"
[build/build/prepare            ]   |   }
[build/build/prepare            ]   | ]
[build/build/prepare            ]   ❓  ::endgroup::
$ grep -E '::set-output:: (privateRepo|metaImages|sign|ghaCacheSign)=' ../image.log
[build/build/prepare            ]   ⚙  ::set-output:: privateRepo=false
[build/build/prepare            ]   ⚙  ::set-output:: metaImages=localhost:5000/lab/app
[build/build/prepare            ]   ⚙  ::set-output:: sign=false
[build/build/prepare            ]   ⚙  ::set-output:: ghaCacheSign=false
```

- **Set runner config** is the parsed `runner` input. This call left it out, so it is the default mapping, `default=ubuntu-24.04`, `linux/arm=ubuntu-24.04-arm`, `linux/arm64=ubuntu-24.04-arm`: one default and two rules.
- **Set includes output** is the matrix of build jobs: one entry per platform, each with an index, the platform and the runner it resolved to.
- **`privateRepo`** comes from the event's `repository.private` field. act's push event has none, so `false`, as for a public repository. It changes the provenance mode and signing later.
- **`metaImages`** is `meta-images`, lowercased.
- **`sign`** is `false` because nothing is pushed (the rules are below).
- **`ghaCacheSign`** is `true` only when the job can ask for an OIDC token (`ACTIONS_ID_TOKEN_REQUEST_TOKEN` and `ACTIONS_ID_TOKEN_REQUEST_URL` are set, which `id-token: write` does on GitHub). act sets neither.

### build: one job per platform

```console runnable
$ grep -E 'Matrix|GitHub-hosted' ../image.log
[build/build/prepare            ] 🧪  Matrix: map[name:<nil>]
[build/build/build-1            ] 🧪  Matrix: map[index:0 platform:linux/amd64 runner:ubuntu-24.04]
[build/build/build-2            ] 🧪  Matrix: map[index:1 platform:linux/arm64 runner:ubuntu-24.04-arm]
[build/build/build-1            ] ⭐ Run Main Require GitHub-hosted Linux runner
[build/build/build-2            ] ⭐ Run Main Require GitHub-hosted Linux runner
[build/build/build-2            ]   ❗  ::error::This workflow requires a GitHub-hosted Linux runner, got: environment=unknown, os=Linux
[build/build/build-2            ]   ❌  Failure - Main Require GitHub-hosted Linux runner [67.39175ms]
[build/build/build-1            ]   ❗  ::error::This workflow requires a GitHub-hosted Linux runner, got: environment=unknown, os=Linux
[build/build/build-1            ]   ❌  Failure - Main Require GitHub-hosted Linux runner [73.106625ms]
```

The build job's matrix is `include: ${{ fromJson(needs.prepare.outputs.includes) }}` and its `runs-on` is `${{ matrix.runner }}`, so each entry becomes a job on the runner it names. `prepare` and `finalize` have a matrix too, with one entry, `name: ${{ inputs.job-name-prefix }}`: it only puts the `job-name-prefix` input into the job names in GitHub's UI (`<nil>` here, as the input is empty).

The first step of every build job is a guard (from the source):

```js
const runnerEnvironment = core.getInput('runner-environment');
const runnerOS = core.getInput('runner-os');
if (runnerEnvironment !== 'github-hosted' || runnerOS !== 'Linux') {
  core.setFailed(`This workflow requires a GitHub-hosted Linux runner, got: environment=${runnerEnvironment || 'unknown'}, os=${runnerOS || 'unknown'}`);
}
```

Its inputs are `${{ runner.environment }}` and `${{ runner.os }}`. GitHub sets `runner.environment` to `github-hosted` or `self-hosted`; act does not set it, so `unknown`. Why the workflow insists is the subject of the last section.

## Choosing runners

The `runner` input is either one runner label for every job or a mapping, one `pattern=label` per line. The default (from the source):

```yaml
runner: |
  default=ubuntu-24.04
  linux/arm=ubuntu-24.04-arm
  linux/arm64=ubuntu-24.04-arm
```

"A mapping must define a `default` runner. Other keys are platform prefixes, and the most specific matching prefix wins" (from the docs). "Prefix" is by path part, not by characters (from the source):

```js
const matchesPlatformPrefix = (pattern, platform) => {
  const patternParts = pattern.split('/');
  const platformParts = platform.split('/');
  return patternParts.length <= platformParts.length &&
    patternParts.every((part, index) => part === platformParts[index]);
};
```

and among the rules that match, the one with the most parts wins; `>=` makes the later of two equally long rules win (from the source):

```js
const specificity = rule.pattern.split('/').length;
if (!match || specificity >= match.specificity) {
  match = {runner: rule.runner, specificity};
}
```

A mapping with a `linux` rule, three platforms, and no `linux/arm64` line:

```console runnable
$ cat wf/runners.yml
name: runners

on: push

jobs:
  build:
    uses: docker/github-builder/.github/workflows/build.yml@v1
    permissions:
      contents: read
      id-token: write
    with:
      output: image
      push: false
      platforms: linux/amd64,linux/arm64,linux/arm/v7
      runner: |
        default=ubuntu-24.04
        linux=ubuntu-24.04
        linux/arm=ubuntu-24.04-arm
      meta-images: localhost:5000/lab/app
$ act-gb push -W wf/runners.yml -s GITHUB_TOKEN=labtoken > ../runners.log 2>&1; echo "exit $?"
exit 1
$ sed -n '/::group::Set includes output/,/::endgroup::/p' ../runners.log
[build/build/prepare            ]   ❓  ::group::Set includes output
[build/build/prepare            ]   | [
[build/build/prepare            ]   |   {
[build/build/prepare            ]   |     "index": 0,
[build/build/prepare            ]   |     "platform": "linux/amd64",
[build/build/prepare            ]   |     "runner": "ubuntu-24.04"
[build/build/prepare            ]   |   },
[build/build/prepare            ]   |   {
[build/build/prepare            ]   |     "index": 1,
[build/build/prepare            ]   |     "platform": "linux/arm64",
[build/build/prepare            ]   |     "runner": "ubuntu-24.04"
[build/build/prepare            ]   |   },
[build/build/prepare            ]   |   {
[build/build/prepare            ]   |     "index": 2,
[build/build/prepare            ]   |     "platform": "linux/arm/v7",
[build/build/prepare            ]   |     "runner": "ubuntu-24.04-arm"
[build/build/prepare            ]   |   }
[build/build/prepare            ]   | ]
[build/build/prepare            ]   ❓  ::endgroup::
```

- `linux/amd64` matches only `linux` (one part): `ubuntu-24.04`.
- `linux/arm64` matches `linux`, but not `linux/arm`: `arm` and `arm64` are different parts. So `ubuntu-24.04`, an x86-64 runner, which can only build Arm images through emulation (and `setup-qemu` is `false` unless you set it).
- `linux/arm/v7` matches `linux` and `linux/arm`; two parts beat one: `ubuntu-24.04-arm`.

The README's example of a `linux` rule is exactly this mapping, and it sends `linux/arm64` to x86-64. The docs' version of the example adds `linux/arm64=ubuntu-24.04-arm`.

```quiz
id: runner-prefix
question: "The `runner` input is `default=ubuntu-24.04`, `linux=ubuntu-24.04` and `linux/arm=ubuntu-24.04-arm`, one per line. Which runner builds `linux/arm64`?"
options:
  - text: "`ubuntu-24.04`: prefixes are compared part by part, `arm` is not `arm64`, so only the `linux` rule matches"
    correct: true
  - "`ubuntu-24.04-arm`: `linux/arm` is a prefix of the string `linux/arm64`"
  - "`ubuntu-24.04-arm`: Arm platforms always go to Arm runners"
  - "None: `prepare` fails because `linux/arm64` has no line of its own"
explain: "`matchesPlatformPrefix` splits both on `/` and compares the parts, so `linux/arm` matches `linux/arm/v7` but not `linux/arm64`. The run above printed `\"runner\": \"ubuntu-24.04\"` for `linux/arm64`. Add `linux/arm64=ubuntu-24.04-arm` for a native Arm runner."
```

A mapping without `default`, and a deprecated single value:

```console runnable
$ sed -n '/with:/,$p' wf/no-default.yml
    with:
      output: image
      platforms: linux/amd64
      runner: |
        linux/amd64=ubuntu-24.04
        linux/arm64=ubuntu-24.04-arm
      meta-images: localhost:5000/lab/app
$ act-gb push -W wf/no-default.yml -s GITHUB_TOKEN=labtoken > ../no-default.log 2>&1; echo "exit $?"
exit 1
$ grep -E 'prepare.*(::error::|::warning::|Job (succeeded|failed))' ../no-default.log
[build/build/prepare            ]   ❗  ::error::Runner mapping must define a default runner
[build/build/prepare            ] 🏁  Job failed
$ sed -n '/with:/,$p' wf/auto.yml
    with:
      output: image
      platforms: linux/amd64,linux/arm64
      runner: auto
      meta-images: localhost:5000/lab/app
$ act-gb push -W wf/auto.yml -s GITHUB_TOKEN=labtoken > ../auto.log 2>&1; echo "exit $?"
exit 1
$ grep -E 'prepare.*(::error::|::warning::|Job (succeeded|failed))' ../auto.log
[build/build/prepare            ]   🚧  ::warning::The runner input value "auto" is deprecated; use a runner mapping with default=ubuntu-24.04, linux/arm=ubuntu-24.04-arm, and linux/arm64=ubuntu-24.04-arm instead
[build/build/prepare            ] 🏁  Job succeeded
$ grep -E '::set-output:: (includes|sign)=' ../auto.log ../local-with-push.log
../auto.log:[build/build/prepare            ]   ⚙  ::set-output:: sign=false
../auto.log:[build/build/prepare            ]   ⚙  ::set-output:: includes=[{"index":0,"platform":"linux/amd64","runner":"ubuntu-24.04"},{"index":1,"platform":"linux/arm64","runner":"ubuntu-24.04-arm"}]
```

The whole list of what the parser rejects or warns about (from the source):

| `runner` input | Result |
| --- | --- |
| empty | `runner input cannot be empty` |
| one line without `=` | that label for every job |
| `auto` | a warning, then the default mapping |
| `amd64` | a warning, then `ubuntu-24.04` for every job |
| `arm64` | a warning, then `ubuntu-24.04-arm` for every job |
| a line without `=` among several | `Invalid runner mapping: <line>` |
| `=label` | `Runner mapping pattern cannot be empty` |
| `linux/arm=` | `Runner mapping value cannot be empty for linux/arm` |
| `linux//arm=label` or `/arm=label` | `Runner mapping pattern is not a valid platform prefix: …` |
| no `default=` line | `Runner mapping must define a default runner` |

Three more inputs shape the matrix:

- **`distribute`** (default `true`) gives each platform its own job. With `false`, or with no `platforms`, there is one job, index 0, on the default runner, and it builds every platform itself; the `local-with-push` run below shows `includes=[{"index":0,"runner":"ubuntu-24.04"}]`.
- **`MATRIX_SIZE_LIMIT`** is 20: with `distribute: true` and more than 20 platforms, `prepare` fails with `Platforms to build exceed matrix size limit of 20`. The limit exists because a matrix job's outputs must be declared ahead, and `build.yml` declares twenty, `result_0` to `result_19`.
- **`fail-fast`** (default `false`) is the matrix's `fail-fast`: with `true`, one failed platform cancels the others.

## When it signs

`sign` is a string input, `auto`, `true` or `false` (from the source):

```js
const sign =
  inpSign === 'auto'
  ? (inpOutput === 'image' && inpPush) || (inpOutput === 'local' && inpArtifactUpload)
  : inpSign === 'true';

if (inpOutput === 'local' && inpPush) {
  core.warning(`push is ignored when output is local`);
} else if (inpOutput === 'image' && inpArtifactUpload) {
  core.warning(`artifact-upload is ignored when output is image`);
}
if (inpOutput === 'image' && !inpPush && sign) {
  core.setFailed(`signing attestation manifests requires push to be enabled`);
  return;
}
```

```console runnable
$ sed -n '/with:/,$p' wf/sign-without-push.yml
    with:
      output: image
      push: false
      sign: "true"
      meta-images: localhost:5000/lab/app
$ act-gb push -W wf/sign-without-push.yml -s GITHUB_TOKEN=labtoken > ../sign-without-push.log 2>&1; echo "exit $?"
exit 1
$ grep -E 'prepare.*(::error::|::warning::|Job (succeeded|failed))' ../sign-without-push.log
[build/build/prepare            ]   ❗  ::error::signing attestation manifests requires push to be enabled
[build/build/prepare            ] 🏁  Job failed
$ sed -n '/with:/,$p' wf/local-with-push.yml
    with:
      output: local
      push: true
      distribute: false
      platforms: linux/amd64,linux/arm64
$ act-gb push -W wf/local-with-push.yml -s GITHUB_TOKEN=labtoken > ../local-with-push.log 2>&1; echo "exit $?"
exit 1
$ grep -E 'prepare.*(::error::|::warning::|Job (succeeded|failed))' ../local-with-push.log
[build/build/prepare            ]   🚧  ::warning::push is ignored when output is local
[build/build/prepare            ] 🏁  Job succeeded
$ grep -E '::set-output:: (includes|sign)=' ../auto.log ../local-with-push.log
../local-with-push.log:[build/build/prepare            ]   ⚙  ::set-output:: includes=[{"index":0,"runner":"ubuntu-24.04"}]
../local-with-push.log:[build/build/prepare            ]   ⚙  ::set-output:: sign=false
```

| `output` | `push` | `artifact-upload` | `sign: auto` | `sign: "true"` |
| --- | --- | --- | --- | --- |
| `image` | `true` | | signs | signs |
| `image` | `false` | | no | fails in `prepare` |
| `local` | ignored, with a warning | `true` | signs | signs |
| `local` | | `false` | no | signs |

What is signed differs by output. For `image`, after the push, the build job signs each **attestation manifest** in the pushed index with Cosign, keyless, with the job's GitHub OIDC identity, then verifies the signature against `^https://github.com/docker/github-builder/.github/workflows/build.yml.*$` and prints a `cosign verify` command for each one. For `local`, it signs each platform's `provenance.json` and writes a Sigstore bundle next to it. Both need `id-token: write`; act cannot mint GitHub OIDC tokens, so no run here signs.

```quiz
id: sign-needs-push
question: "A pull-request run calls `build.yml` with `output: image`, `push: false` and `sign: \"true\"`. What happens?"
options:
  - text: "`prepare` fails with `signing attestation manifests requires push to be enabled`, and nothing is built"
    correct: true
  - "The images are built and signed locally, and the signatures are pushed later"
  - "`sign` is ignored with a warning, and the build runs unsigned"
  - "The build pushes anyway, because signing needs the registry"
explain: "Signatures are attached to attestation manifests in the registry, so an image that is not pushed cannot be signed. With `sign: auto` the same call builds without signing; only an explicit `\"true\"` fails."
```

## Inside a build job

The lab copy of v1.17.0 drops the guard step and nothing else:

```console runnable
$ git -C /home/learner/lab/ci/gbcache/github-builder-lab log --oneline -2
803edf5 lab: drop the GitHub-hosted runner check
58cb9f5 Merge pull request #276 from docker/dependabot/github_actions/crazy-max-dot-github-6f52f8ed50
$ git -C /home/learner/lab/ci/gbcache/github-builder-lab diff HEAD~1 -- .github/workflows/build.yml
diff --git a/.github/workflows/build.yml b/.github/workflows/build.yml
index 1dd7b54..5bf7d1d 100644
--- a/.github/workflows/build.yml
+++ b/.github/workflows/build.yml
@@ -534,19 +534,6 @@ jobs:
       result_18: ${{ steps.result.outputs.result_18 }}
       result_19: ${{ steps.result.outputs.result_19 }}
     steps:
-      -
-        name: Require GitHub-hosted Linux runner
-        uses: actions/github-script@3a2844b7e9c422d3c10d287c895573f7108da1b3 # v9.0.0
-        env:
-          INPUT_RUNNER-ENVIRONMENT: ${{ runner.environment }}
-          INPUT_RUNNER-OS: ${{ runner.os }}
-        with:
-          script: |
-            const runnerEnvironment = core.getInput('runner-environment');
-            const runnerOS = core.getInput('runner-os');
-            if (runnerEnvironment !== 'github-hosted' || runnerOS !== 'Linux') {
-              core.setFailed(`This workflow requires a GitHub-hosted Linux runner, got: environment=${runnerEnvironment || 'unknown'}, os=${runnerOS || 'unknown'}`);
-            }
       -
         name: Install dependencies
         uses: actions/github-script@3a2844b7e9c422d3c10d287c895573f7108da1b3 # v9.0.0
```

The Git server stand-in serves the lab repository, and a second caller builds both platforms in one job, since two build jobs on one machine collide (the last section shows how):

```console runnable
$ git ls-remote git://172.17.0.1:9418/lab/app.git
7dc25ff33b5f0d7a25f118fd39236579b4cfbf4a	HEAD
7dc25ff33b5f0d7a25f118fd39236579b4cfbf4a	refs/heads/main
$ diff wf/image.yml wf/image-one.yml
--- wf/image.yml
+++ wf/image-one.yml
@@ -17,6 +17,7 @@
     with:
       output: image
       push: false
+      distribute: false
       platforms: linux/amd64,linux/arm64
       target: runtime
       build-args: |
$ GB_DIR=/home/learner/lab/ci/gbcache/github-builder-lab act-gb push -W wf/image-one.yml -s GITHUB_TOKEN=labtoken --env GITHUB_SERVER_URL=git://172.17.0.1:9418 > ../image-one.log 2>&1; echo "exit $?"
exit 1
$ grep -E 'Run Main|Job (succeeded|failed)' ../image-one.log
[registry-identities/setup-registry-identities/setup-registry-identities] ⭐ Run Main Install dependencies
[build/build/prepare            ] ⭐ Run Main Install dependencies
[registry-identities/setup-registry-identities/setup-registry-identities] ⭐ Run Main Validate registry identities
[registry-identities/setup-registry-identities/setup-registry-identities] 🏁  Job succeeded
[build/build/prepare            ] ⭐ Run Main Install Cosign
[build/build/prepare            ] ⭐ Run Main Check dependencies signatures
[build/build/prepare            ] ⭐ Run Main Set outputs
[build/build/prepare            ] 🏁  Job succeeded
[build/build/build              ] ⭐ Run Main Install dependencies
[build/build/build              ] ⭐ Run Main Docker meta
[build/build/build              ] ⭐ Run Main Set GitHub runtime outputs
[build/build/build              ] ⭐ Run Main Set up Docker Buildx
[build/build/build              ] ⭐ Run Main Prepare
[build/build/build              ] ⭐ Run Main Build
[build/build/build              ] ⭐ Run Main Set result output
[build/build/build              ] 🏁  Job succeeded
[build/build/finalize           ] ⭐ Run Main Install dependencies
[build/build/finalize           ] ⭐ Run Main Docker meta
[build/build/finalize           ] ⭐ Run Main Create manifest
[build/build/finalize           ] 🏁  Job failed
```

`GB_DIR` points `act-gb` at the lab copy. `--env GITHUB_SERVER_URL=git://172.17.0.1:9418` replaces `https://github.com` in the job's `github` context with the stand-in (`172.17.0.1` is the node's address on the default bridge, where the builder container runs). act fetches actions from the server URL too, which is why every action is mapped locally.

The steps of the build job, in order:

1. **Install dependencies**, as in `prepare`.
2. **Docker meta** (for `output: image`): metadata-action v6.2.0 with `images: metaImages`, `tags: meta-tags`, `flavor: meta-flavor`, `labels: meta-labels`, `annotations: meta-annotations`.
3. **Set up QEMU**, only with `setup-qemu: true` (not in this run).
4. **Set GitHub runtime outputs**: copies `ACTIONS_ID_TOKEN_REQUEST_TOKEN` and `ACTIONS_ID_TOKEN_REQUEST_URL` into step outputs, masked, so the next step can pass them into the BuildKit container.
5. **Set up Docker Buildx**, below.
6. **Install Cosign**, only when signing or with `cache: true` (not in this run): installs Cosign and copies it and a cache-signing script into the BuildKit container.
7. **Prepare**: turns your inputs into build-push-action inputs.
8. The logins: AWS, Google, Docker Hub OIDC, then `registry-auths`, each only when it applies (none here: `push: false`).
9. **Build**: build-push-action v7.3.0.
10. Signing, **List local output** and **Upload artifact**, when they apply.
11. **Set result output**: this job's result for `finalize`.

Set up Docker Buildx is fixed (from the source):

```yaml
- name: Set up Docker Buildx
  id: buildx
  uses: docker/setup-buildx-action@37fe631027851001ddb9b187196cc803df7f5f0e # v4.3.0
  with:
    version: ${{ env.BUILDX_VERSION }}
    cache-binary: false
    buildkitd-flags: --debug
    driver-opts: |
      image=${{ env.BUILDKIT_IMAGE }}
      env.ACTIONS_ID_TOKEN_REQUEST_TOKEN=${{ steps.github-runtime.outputs.actions-id-token-request-token }}
      env.ACTIONS_ID_TOKEN_REQUEST_URL=${{ steps.github-runtime.outputs.actions-id-token-request-url }}
    buildkitd-config-inline: |
      [cache]
        [cache.gha]
          [cache.gha.sign]
            command = [${{ needs.prepare.outputs.ghaCacheSign == 'true' && '"ghacache-sign-script.sh"' || '' }}]
          [cache.gha.verify]
            required = ${{ needs.prepare.outputs.ghaCacheSign }}
            [cache.gha.verify.policy]
              timestampThreshold = 1
              tlogThreshold = ${{ needs.prepare.outputs.privateRepo == 'true' && '0' || '1' }}
              subjectAlternativeName = "https://github.com/docker/github-builder/.github/workflows/build.yml*"
              githubWorkflowRepository = "${{ github.repository }}"
              issuer = "https://token.actions.githubusercontent.com"
              runnerEnvironment = "github-hosted"
              sourceRepositoryURI = "${{ github.server_url }}/${{ github.repository }}"
```

`version:` downloads Buildx v0.36.1 and `cache-binary: false` keeps it out of the Actions cache. The builder is a `docker-container` builder running the pinned BuildKit image, with debug logs, and with the two OIDC variables in its environment so that Cosign can run inside it. The `[cache.gha]` section is BuildKit's configuration for signing and verifying GitHub Actions cache entries, a later section.

### Prepare, and what it hands to build-push-action

```console runnable
$ grep -E 'build/build.*::set-output:: (context|output|platform|provenance|build-args|labels|annotations|sbom|cache-from|cache-to)=' ../image-one.log
[build/build/build              ]   ⚙  ::set-output:: labels=org.opencontainers.image.created=2026-09-30T08:06:58.910Z
[build/build/build              ]   ⚙  ::set-output:: annotations=manifest:org.opencontainers.image.created=2026-09-30T08:06:58.910Z
[build/build/build              ]   ⚙  ::set-output:: platform=linux/amd64,linux/arm64
[build/build/build              ]   ⚙  ::set-output:: sbom=false
[build/build/build              ]   ⚙  ::set-output:: annotations=
[build/build/build              ]   ⚙  ::set-output:: labels=
[build/build/build              ]   ⚙  ::set-output:: build-args=VERSION=main
[build/build/build              ]   ⚙  ::set-output:: context=git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=7dc25ff33b5f0d7a25f118fd39236579b4cfbf4a&fetch-by-commit=true
[build/build/build              ]   ⚙  ::set-output:: output=type=image,"name=localhost:5000/lab/app",oci-artifact=true,push-by-digest=true,name-canonical=true,push=false
[build/build/build              ]   ⚙  ::set-output:: provenance=mode=max,version=v1,builder-id=git://172.17.0.1:9418/lab/app/actions/runs/1/attempts/1
[build/build/finalize           ]   ⚙  ::set-output:: labels=org.opencontainers.image.created=2026-09-30T08:07:11.421Z
[build/build/finalize           ]   ⚙  ::set-output:: annotations=manifest:org.opencontainers.image.created=2026-09-30T08:07:11.421Z
```

The first `labels` and `annotations` lines are metadata-action's outputs from the Docker meta step (its default `org.opencontainers.image.created`). The rest come from Prepare:

- **`platform`**: with `distribute: true` this job's one platform; with `false`, as here, the whole `platforms` input.
- **`sbom`**: `false`, or `generator=docker/buildkit-syft-scanner:1.12.0` with `sbom: true`.
- **`annotations`** and **`labels`**: your `annotations` and `labels` inputs, after template rendering, plus metadata-action's generated ones only with `set-meta-annotations: true` or `set-meta-labels: true`. Both are empty here: the generated `created` label above is not used.
- **`build-args`**: `VERSION={{meta.version}}` rendered with Handlebars. `meta.version` is metadata-action's `version` output, which for a push to `main` with `type=ref,event=branch` is `main`. The template context has `meta.version` and `meta.tags`; a broken template fails with `Failed to render Handlebars template: …`.
- **`context`**: a Git URL, not `.` (the next section).
- **`output`**: the exporter, table below.
- **`provenance`**: `mode=max,version=v1` for a public repository and `mode=min,version=v1` for a private one, and a `builder-id` with the run's URL (`<server>/<owner>/<repo>/actions/runs/<run id>/attempts/<attempt>`; here the stand-in's address, the lab repository `lab/app`, and act's run 1).

No `cache-from` or `cache-to` line: `cache` is `false` by default. With `cache: true` Prepare sets `cache-from: type=gha,scope=<scope><suffix>` and `cache-to: type=gha,ignore-error=true,scope=<scope><suffix>,mode=<cache-mode>`, where the scope is `cache-scope`, else `target`, else `buildkit`, and the suffix is the job's platform with `/` turned into `-` (`-linux-amd64`), empty when `distribute` is `false`. Each platform job reads and writes its own cache.

The output string's attributes:

| Attribute | Meaning |
| --- | --- |
| `type=image` | the image exporter, which can push |
| `"name=localhost:5000/lab/app"` | every `meta-images` name, comma-separated, quoted as one CSV field |
| `oci-artifact=true` | attestations are stored as OCI artifacts (`artifactType` set) |
| `push-by-digest=true` | push without any tag: each platform job's result is only a digest |
| `name-canonical=true` | also name the image `name@sha256:…` |
| `push=false` | the `push` input |

The tags come later: `finalize` puts them on the index it assembles. For `output: local` the string is `type=local,platform-split=true,dest=/tmp/buildx-output`, and any other value fails with `Invalid output: <value>`; `output: image` without `meta-images` fails here with `meta-images is required when output is image`.

### The build

```console runnable
$ grep -E 'build/build.*\[command\].*buildx.* build ' ../image-one.log
[build/build/build              ]   | [command]/usr/bin/docker buildx build --build-arg VERSION=main --secret id=GIT_AUTH_TOKEN,env=GIT_AUTH_TOKEN --iidfile /home/learner/.cache/act/bc0e38c1912b260b/tmp/docker-actions-toolkit-CNiaLg/build-iidfile-5ac7b6f641.txt --output type=image,"name=localhost:5000/lab/app",oci-artifact=true,push-by-digest=true,name-canonical=true,push=false --platform linux/amd64,linux/arm64 --attest type=provenance,mode=max,version=v1,builder-id=git://172.17.0.1:9418/lab/app/actions/runs/1/attempts/1 --attest type=sbom,disabled=true --target runtime --metadata-file /home/learner/.cache/act/bc0e38c1912b260b/tmp/docker-actions-toolkit-CNiaLg/build-metadata-0bc9f2d62e.json git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=7dc25ff33b5f0d7a25f118fd39236579b4cfbf4a&fetch-by-commit=true
$ grep -E 'build/build.*(load git source|\[build 2/2\] RUN|exporting manifest list|naming to)' ../image-one.log
[build/build/build              ]   | #1 [internal] load git source git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=7dc25ff33b5f0d7a25f118fd39236579b4cfbf4a&fetch-by-commit=true
[build/build/build              ]   | #10 exporting manifest list sha256:f95aed8e599103d84a15322e1f265a8214a72f3e5b81824ab7674c402fde415c done
$ grep -E 'build/build.*::set-output:: (digest|result_0)=' ../image-one.log
[build/build/build              ]   ⚙  ::set-output:: digest=sha256:f95aed8e599103d84a15322e1f265a8214a72f3e5b81824ab7674c402fde415c
[build/build/build              ]   ⚙  ::set-output:: result_0={"verifyCommands":"","imageDigest":"sha256:f95aed8e599103d84a15322e1f265a8214a72f3e5b81824ab7674c402fde415c","artifactName":"","signed":false}
```

build-push-action turns the inputs into one `docker buildx build`:

- `--build-arg VERSION=main`: the rendered `build-args`.
- `--secret id=GIT_AUTH_TOKEN,env=GIT_AUTH_TOKEN`: the step's `secret-envs: GIT_AUTH_TOKEN=GIT_AUTH_TOKEN`, with `GIT_AUTH_TOKEN` set to the `github-token` secret or else `github.token`. BuildKit uses a secret with that id to authenticate Git contexts on HTTPS, so a private repository builds with the job's own token.
- `--iidfile` and `--metadata-file`: temporary files the action reads its `imageid`, `digest` and `metadata` outputs from.
- `--output`, `--platform`, `--target runtime`: from above and the `target` input.
- `--attest type=provenance,…` and `--attest type=sbom,disabled=true`: provenance on, SBOM off.
- The last argument, the context: the Git URL.

The step also sets `BUILDKIT_MULTI_PLATFORM: 1` in its `env:`. Buildx does not read that name from the environment; it reads it from the build arguments (from the source: `opt.BuildArgs["BUILDKIT_MULTI_PLATFORM"]`), where it tells the frontend to wrap even one platform in an index. On this node, with a two-line Dockerfile and an OCI tarball as output:

```console runnable
$ cat Dockerfile
FROM scratch
COPY a /a
$ docker buildx build -q --platform linux/amd64 --provenance false --output type=oci,dest=plain.tar . > /dev/null && tar -xOf plain.tar index.json | jq -c '.manifests[] | {mediaType, platform}'
{"mediaType":"application/vnd.oci.image.manifest.v1+json","platform":{"architecture":"amd64","os":"linux"}}
$ BUILDKIT_MULTI_PLATFORM=1 docker buildx build -q --platform linux/amd64 --provenance false --output type=oci,dest=env.tar . > /dev/null && tar -xOf env.tar index.json | jq -c '.manifests[] | {mediaType, platform}'
{"mediaType":"application/vnd.oci.image.manifest.v1+json","platform":{"architecture":"amd64","os":"linux"}}
$ docker buildx build -q --platform linux/amd64 --provenance false --build-arg BUILDKIT_MULTI_PLATFORM=1 --output type=oci,dest=arg.tar . > /dev/null && tar -xOf arg.tar index.json | jq -c '.manifests[] | {mediaType, platform}'
{"mediaType":"application/vnd.oci.image.index.v1+json","platform":null}
$ docker buildx build -q --platform linux/amd64 --provenance mode=max --output type=oci,dest=prov.tar . > /dev/null && tar -xOf prov.tar index.json | jq -c '.manifests[] | {mediaType, platform}'
{"mediaType":"application/vnd.oci.image.index.v1+json","platform":null}
```

- Without an attestation, one platform gives a plain image manifest, with or without the variable in the environment.
- With `--build-arg BUILDKIT_MULTI_PLATFORM=1`, the same build gives an image index with no platform of its own.
- With a provenance attestation, it is an index too: the attestation manifest has to sit next to the image manifest in one.

The workflow always attests provenance, so every platform job's result is an index, whatever the environment says. BuildKit loads the Git source first (`#1`), and its last step prints the index it produced, `exporting manifest list sha256:f95aed8e…`. The **Set result output** step writes this job's result as `result_<index>`: its `verifyCommands` (empty, nothing was signed), `imageDigest`, `artifactName` (only with `artifact-upload`) and `signed`.

## The source is the pushed commit

The build never looks at the runner's working folder; there is no checkout step. Its context comes from the runtime's `gitContext()` (from the source):

```js
const gitContextAttrs = GitHub.context.ref.startsWith('refs/tags/') ? {checksum: GitHub.context.sha} : {'fetch-by-commit': 'true'};
const buildContext = await new Build().gitContext({subdir: inpContext, attrs: gitContextAttrs});
```

For a branch or pull request it is `<server>/<owner>/<repo>.git?ref=<the event's ref>&checksum=<the event's commit>&fetch-by-commit=true`, plus `&subdir=<context>` when `context` is not `.`. `checksum` is the commit the fetched source must be; `fetch-by-commit=true` makes BuildKit fetch that commit by its hash instead of whatever the ref points at by then, so a newer push to the branch cannot change what this run builds. For a tag, the URL carries `ref=refs/tags/<tag>&checksum=<commit>`. The README states it as a guarantee: "the build is tied to the repository contents as checked in—no additional CI step can silently swap out what is being built" (from the README).

A commit that exists only on the runner therefore does not build. Commit in the lab repository without pushing, and run again:

```console runnable
$ sed -i 's/ARG VERSION=dev/ARG VERSION=unknown/' Dockerfile && git -c user.name=lab -c user.email=lab@example.com commit -qam 'default version' && git log --oneline -1
3543816 default version
$ git ls-remote git://172.17.0.1:9418/lab/app.git refs/heads/main
7dc25ff33b5f0d7a25f118fd39236579b4cfbf4a	refs/heads/main
$ GB_DIR=/home/learner/lab/ci/gbcache/github-builder-lab act-gb push -s GITHUB_TOKEN=labtoken --env GITHUB_SERVER_URL=git://172.17.0.1:9418 -W wf/image-one.yml > ../unpushed.log 2>&1; echo "exit $?"
exit 1
$ grep -E 'build/build.*(::set-output:: context=|load git source|fatal|ERROR|::error::)' ../unpushed.log
[build/build/build              ]   ⚙  ::set-output:: context=git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=354381676ff64031db637de3a665fc4e3114c46c&fetch-by-commit=true
[build/build/build              ]   | #1 [internal] load git source git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=354381676ff64031db637de3a665fc4e3114c46c&fetch-by-commit=true
[build/build/build              ]   | #1 0.010 fatal: Not a valid object name 354381676ff64031db637de3a665fc4e3114c46c^{commit}
[build/build/build              ]   | #1 0.012 fatal: remote error: upload-pack: not our ref 354381676ff64031db637de3a665fc4e3114c46c
[build/build/build              ]   | #1 ERROR: failed to fetch remote git://172.17.0.1:9418/lab/app.git: git stderr:
[build/build/build              ]   | fatal: remote error: upload-pack: not our ref 354381676ff64031db637de3a665fc4e3114c46c
[build/build/build              ]   |  > [internal] load git source git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=354381676ff64031db637de3a665fc4e3114c46c&fetch-by-commit=true:
[build/build/build              ]   | 0.010 fatal: Not a valid object name 354381676ff64031db637de3a665fc4e3114c46c^{commit}
[build/build/build              ]   | 0.012 fatal: remote error: upload-pack: not our ref 354381676ff64031db637de3a665fc4e3114c46c
[build/build/build              ]   | ERROR: failed to build: failed to stat policy file Dockerfile.rego: failed to fetch remote git://172.17.0.1:9418/lab/app.git: git stderr:
[build/build/build              ]   | fatal: remote error: upload-pack: not our ref 354381676ff64031db637de3a665fc4e3114c46c
[build/build/build              ]   ❗  ::error::buildx failed with: : exit status 128
[build/build/build              ]   | time="2026-09-30T08:08:06Z" level=error msg="/moby.buildkit.v1.frontend.LLBBridge/StatFile returned error: rpc error: code = Unknown desc = failed to fetch remote git://172.17.0.1:9418/lab/app.git: git stderr:\nfatal: remote error: upload-pack: not our ref 354381676ff64031db637de3a665fc4e3114c46c\n: exit status 128" spanID=8e1f222fd95b513f traceID=896ccfec4c17c1cdda2d132e3e081bee
[build/build/build              ]   | fatal: remote error: upload-pack: not our ref 354381676ff64031db637de3a665fc4e3114c46c
$ git push -q labsrv main && git ls-remote git://172.17.0.1:9418/lab/app.git refs/heads/main
354381676ff64031db637de3a665fc4e3114c46c	refs/heads/main
```

- The workflow put the new commit into the URL, because act's event says `HEAD` is `3543816`, but the server still has `7dc25ff`.
- BuildKit first looks for the commit in its own Git cache (`Not a valid object name …^{commit}`), then asks the server for it by hash, and the server answers `not our ref`: it has no such object.
- Buildx v0.36.1's first read of the context is a check for a `Dockerfile.rego` build policy next to the Dockerfile, so the error surfaces as `failed to stat policy file Dockerfile.rego`.
- After `git push`, the server's `main` is the new commit, and the next runs build it.

On GitHub the same thing happens if the ref moves away and the commit is garbage-collected, or with a context in a repository the token cannot read. The token is the job's `github.token` unless you pass `github-token` in `secrets:`, for example a token that can also read private submodules.

```quiz
id: pushed-commit
question: "A job before the build job in your workflow runs `go generate` and commits the generated files on the runner without pushing. The build job then calls `build.yml`. What does it build?"
options:
  - text: "The pushed commit the event names, fetched from the Git server; the local commit is not part of it"
    correct: true
  - "The runner's working folder, including the generated files"
  - "The newest commit on the branch at the time the build job starts"
  - "Whatever the previous job uploaded as an artifact"
explain: "The context is a Git URL with `ref`, `checksum` and `fetch-by-commit=true`, built from the event, and each job runs on a fresh machine. A commit that exists only on a runner gives `not our ref` or is simply not there; code that has to be in the image goes through the repository or the Dockerfile."
```

## finalize

`finalize` runs on `ubuntu-24.04` after all build jobs. For `output: image` it runs Docker meta again (for the tag names), the logins with `push: true`, Set up Docker Buildx, and **Create manifest** (from the source):

```js
const digests = [];
for (const key of Object.keys(inpBuildOutputs)) {
  const output = JSON.parse(inpBuildOutputs[key]);
  if (output.imageDigest) {
    digests.push(output.imageDigest);
  }
}
if (digests.length === 0) {
  core.setFailed('No image digests found from build outputs');
  return;
}

let digest;
for (const imageName of inpImageNames) {
  const tags = [];
  for (const tag of inpTagNames) {
    tags.push(`${imageName}:${tag}`);
  }
  const result = await new ImageTools().create({
    sources: digests,
    tags: tags,
    annotations: indexAnnotations,
    skipExec: !inpPush
  });
```

`inpBuildOutputs` is `toJSON(needs.build.outputs)`, the `result_N` outputs of the build jobs. For every name in `meta-images`, one `docker buildx imagetools create` joins the per-platform digests into one index and pushes it under every tag metadata-action produced: `<name>:<tag>`. Annotations go on that index: an `annotations` line `manifest:key=value` (or `index:`, `manifest-descriptor:`, `index-descriptor:`) becomes `index:key=value`, and a line without a type gets `index:` in front. These are the raw `annotations` lines plus, with `set-meta-annotations: true`, metadata-action's; unlike the build job, `finalize` does not run them through the template renderer, so a `{{meta.version}}` in an annotation reaches the index as written. With `push: false`, `skipExec` only builds the command.

Under act this step stops at the first line:

```console runnable
$ grep -E 'finalize.*(Run Main|::error::)' ../image-one.log
[build/build/finalize           ] ⭐ Run Main Install dependencies
[build/build/finalize           ] ⭐ Run Main Docker meta
[build/build/finalize           ] ⭐ Run Main Create manifest
[build/build/finalize           ]   ❗  ::error::Unhandled error: SyntaxError: Unexpected end of JSON input
```

The build job declares all twenty `result_N` outputs, and only `result_0` was set. act passes the other nineteen as empty strings, and `JSON.parse('')` throws. The script relies on GitHub leaving an output that is empty out of `needs.<job>.outputs`.

What the call returns to your workflow, as `needs.<job>.outputs.<name>`:

| Output | Where it comes from |
| --- | --- |
| `digest` | the index digest from Create manifest (image, with `push: true`), or the merged artifact's digest (local, with `artifact-upload: true`) |
| `meta-json` | metadata-action's `json` output (image) |
| `output-type` | the `output` input |
| `signed` | `prepare`'s `sign` |
| `cosign-version` | `v3.1.3` |
| `cosign-verify-commands` | every build job's `cosign verify` commands, one per line, when signed |
| `artifact-name` | `artifact-name` when `artifact-upload` is `true`, otherwise empty |

`digest` is the one to deploy or promote: it names exactly what was built and signed. The README points at the third workflow for checking signatures: pass the outputs "directly to the `verify.yml` reusable workflow with `builder-outputs: ${{ toJSON(needs.<job_id>.outputs) }}`" (from the README):

```yaml
jobs:
  build:
    uses: docker/github-builder/.github/workflows/build.yml@v1
    permissions:
      contents: read
      id-token: write
    with:
      output: image
      push: true
      meta-images: name/app
    secrets:
      registry-auths: |
        - registry: docker.io
          username: ${{ vars.DOCKERHUB_USERNAME }}
          password: ${{ secrets.DOCKERHUB_TOKEN }}

  verify:
    needs: build
    uses: docker/github-builder/.github/workflows/verify.yml@v1
    with:
      builder-outputs: ${{ toJSON(needs.build.outputs) }}
    secrets:
      registry-auths: |
        - registry: docker.io
          username: ${{ vars.DOCKERHUB_USERNAME }}
          password: ${{ secrets.DOCKERHUB_TOKEN }}
```

`verify.yml` reads the JSON; when `signed` is not `true` it warns `No signatures to verify, skipping verification steps`, and when signatures exist but `cosign-version`, `cosign-verify-commands` or `output-type` is missing (or `artifact-name` for local output) it fails with `Missing required builder outputs for signature verification`. Otherwise it installs that Cosign version, logs in (registry-auths or registry identities; the registry is needed to read a private image's signatures), downloads the artifact for local output, and runs every command.

## Local output

`output: local` exports files instead of an image. The `binaries` stage holds only `app.txt`:

```console runnable
$ sed -n '/with:/,$p' wf/local.yml
    with:
      output: local
      distribute: false
      platforms: linux/amd64,linux/arm64
      target: binaries
$ GB_DIR=/home/learner/lab/ci/gbcache/github-builder-lab act-gb push -s GITHUB_TOKEN=labtoken --env GITHUB_SERVER_URL=git://172.17.0.1:9418 -W wf/local.yml > ../local.log 2>&1; echo "exit $?"
exit 0
$ grep -E 'Run Main|Job (succeeded|failed)' ../local.log | grep -v registry-identities
[build/build/prepare            ] ⭐ Run Main Install dependencies
[build/build/prepare            ] ⭐ Run Main Install Cosign
[build/build/prepare            ] ⭐ Run Main Check dependencies signatures
[build/build/prepare            ] ⭐ Run Main Set outputs
[build/build/prepare            ] 🏁  Job succeeded
[build/build/build              ] ⭐ Run Main Install dependencies
[build/build/build              ] ⭐ Run Main Set GitHub runtime outputs
[build/build/build              ] ⭐ Run Main Set up Docker Buildx
[build/build/build              ] ⭐ Run Main Prepare
[build/build/build              ] ⭐ Run Main Build
[build/build/build              ] ⭐ Run Main List local output
[build/build/build              ] ⭐ Run Main Set result output
[build/build/build              ] 🏁  Job succeeded
[build/build/finalize           ] ⭐ Run Main Install dependencies
[build/build/finalize           ] ⭐ Run Main Set outputs
[build/build/finalize           ] 🏁  Job succeeded
$ grep -E 'build/build.*::set-output:: (output|platform)=' ../local.log
[build/build/build              ]   ⚙  ::set-output:: platform=linux/amd64,linux/arm64
[build/build/build              ]   ⚙  ::set-output:: output=type=local,platform-split=true,dest=/tmp/buildx-output
$ sed -n '/Run Main List local output/,/Success - Main List local output/p' ../local.log
[build/build/build              ] ⭐ Run Main List local output
[build/build/build              ]   | [  80]  /tmp/buildx-output
[build/build/build              ]   | ├── [  80]  linux_amd64
[build/build/build              ]   | │   ├── [  28]  app.txt
[build/build/build              ]   | │   └── [ 10K]  provenance.json
[build/build/build              ]   | └── [  80]  linux_arm64
[build/build/build              ]   |     ├── [  28]  app.txt
[build/build/build              ]   |     └── [ 10K]  provenance.json
[build/build/build              ]   |
[build/build/build              ]   | 3 directories, 4 files
[build/build/build              ]   ✅  Success - Main List local output [2.694084ms]
$ cat /tmp/buildx-output/linux_arm64/app.txt /tmp/buildx-output/linux_amd64/app.txt
app unknown for linux/arm64
app unknown for linux/amd64
$ grep -E 'finalize.*(Run Main|::set-output:: (digest|output-type|signed|artifact-name)=|::error::)' ../local.log
[build/build/finalize           ] ⭐ Run Main Install dependencies
[build/build/finalize           ] ⭐ Run Main Set outputs
```

- `type=local,platform-split=true,dest=/tmp/buildx-output`: the local exporter writes each platform to its own folder, named with `_` (`linux_amd64`), even when there is one platform.
- Every folder has a `provenance.json` beside the files: with the local exporter, provenance is a file (10K here, `mode=max`).
- `app unknown for …`: the pushed commit's `ARG VERSION=unknown`, since `build-args` was not set.
- There is no Docker meta step, and `finalize` runs only Install dependencies and Set outputs.
- With `artifact-upload: true`, each build job uploads `/tmp/buildx-output` with actions/upload-artifact as `<artifact-name><suffix>` (`docker-github-builder-assets-linux-amd64` by default; `…0` with one job), `if-no-files-found: error`, and `artifact-retention-days` (0 means the repository's default). `finalize` then runs upload-artifact's `merge` with `pattern: <artifact-name>*` and `delete-merged: true`: one artifact named `artifact-name` remains, and its digest is the `digest` output.
- With `sign: auto` and `artifact-upload: true`, each `provenance.json` is signed and verified at once, and the job adds one `cosign … --bundle <bundle file> <provenance file>` command per file to its `verify-commands`, with paths relative to the output folder.

## bake.yml

`bake.yml` builds from a Bake definition instead of Dockerfile inputs. Its inputs are `build.yml`'s without `annotations`, `build-args`, `file`, `labels`, `platforms`, `shm-size` and `ulimit`, plus four new ones, `files`, `set`, `vars` and `meta-bake-target`; and `target` now defaults to `default`:

| Input | Default | Meaning |
| --- | --- | --- |
| `files` | `{context}/docker-bake.hcl` | the definition files, one per line |
| `target` | `default` | the one target to build |
| `set` | | overrides, `pattern.key=value`, one per line, with metadata templates |
| `vars` | | `NAME=value` lines, passed as environment variables |
| `meta-bake-target` | `docker-metadata-action` | the target name in metadata-action's Bake files |

The lab repository's definition:

```console runnable
$ cat docker-bake.hcl
variable "VERSION" {
  default = "dev"
}

group "default" {
  targets = ["image", "binaries"]
}

target "image" {
  target    = "runtime"
  args      = { VERSION = VERSION }
  platforms = ["linux/amd64", "linux/arm64"]
}

target "binaries" {
  target    = "binaries"
  platforms = ["linux/amd64", "linux/arm64"]
}
```

"Bake workflows build one target per workflow call. Groups and multi-target builds aren't supported because SLSA provenance, digest handling, and manifest creation are scoped to a single target" (from the docs). The platforms come from the target, not from an input.

`prepare` in `bake.yml` sets up Buildx too, because before anything is built it validates the definition by running Buildx on it. The runtime's `getDefinition()` builds the command (from the source): `docker buildx bake <Git source> --file <each file> --set <each override> --sbom <false or generator> --print <target>`, with the environment `vars` plus `BUILDKIT_MULTI_PLATFORM=1` and `BUILDX_BAKE_GIT_AUTH_TOKEN=<github token>`. The same command by hand, with the node's Buildx, for the default target:

```console runnable
$ git ls-remote git://172.17.0.1:9418/lab/app.git refs/heads/main
354381676ff64031db637de3a665fc4e3114c46c	refs/heads/main
$ BUILDKIT_MULTI_PLATFORM=1 docker buildx bake 'git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=354381676ff64031db637de3a665fc4e3114c46c&fetch-by-commit=true' --sbom false --print default
#0 building with "default" instance using docker driver

#1 [internal] load git source git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=354381676ff64031db637de3a665fc4e3114c46c&fetch-by-commit=true
#1 0.027 Initialized empty Git repository in /var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/57/fs/
#1 0.029 fatal: Not a valid object name 354381676ff64031db637de3a665fc4e3114c46c^{commit}
#1 0.083 From git://172.17.0.1:9418/lab/app
#1 0.083  * [new ref]         354381676ff64031db637de3a665fc4e3114c46c -> refs/heads/main
#1 0.089 354381676ff64031db637de3a665fc4e3114c46c
#1 0.093 354381676ff64031db637de3a665fc4e3114c46c
#1 DONE 0.1s
{
  "group": {
    "default": {
      "targets": [
        "binaries",
        "image"
      ]
    }
  },
  "target": {
    "binaries": {
      "attest": [
        {
          "disabled": true,
          "type": "sbom"
        }
      ],
      "context": "git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main\u0026checksum=354381676ff64031db637de3a665fc4e3114c46c\u0026fetch-by-commit=true",
      "dockerfile": "Dockerfile",
      "target": "binaries",
      "platforms": [
        "linux/amd64",
        "linux/arm64"
      ]
    },
    "image": {
      "attest": [
        {
          "disabled": true,
          "type": "sbom"
        }
      ],
      "context": "git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main\u0026checksum=354381676ff64031db637de3a665fc4e3114c46c\u0026fetch-by-commit=true",
      "dockerfile": "Dockerfile",
      "args": {
        "VERSION": "dev"
      },
      "target": "runtime",
      "platforms": [
        "linux/amd64",
        "linux/arm64"
      ]
    }
  }
}
```

- The definition is read from the Git source, as the build will be: `#1 [internal] load git source`, fetched by commit.
- `default` is a group, not a target. The validator looks the target name up among `target` (from the source): `Unable to resolve default target, found: binaries, image`. So `target:` must name a target, and leaving it out picks `default`.

The validator then allows only that target and the targets it names in `contexts` as `target:<name>` (named contexts; an unknown one fails with `Target <a> uses unknown named context target <b>`); any other target in the output fails with `Only one target can be built at once, found unsupported targets: …`. A target that does not exist at all fails in Buildx first:

```console runnable
$ docker buildx bake 'git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=354381676ff64031db637de3a665fc4e3114c46c&fetch-by-commit=true' --print release; echo "exit $?"
#0 building with "default" instance using docker driver

#1 [internal] load git source git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=354381676ff64031db637de3a665fc4e3114c46c&fetch-by-commit=true
#1 CACHED
ERROR: failed to find target release
exit 1
```

`vars` and `set`, the docs' way to override values (`vars` as environment variables, so `VERSION=3543816` here), and a trap in one `set` line:

```console runnable
$ VERSION=3543816 BUILDKIT_MULTI_PLATFORM=1 docker buildx bake 'git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=354381676ff64031db637de3a665fc4e3114c46c&fetch-by-commit=true' --set '*.args.BUILD_RUN_ID=1' --set 'image.platform=linux/amd64,linux/arm64,linux/riscv64' --sbom false --print image
#0 building with "default" instance using docker driver

#1 [internal] load git source git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=354381676ff64031db637de3a665fc4e3114c46c&fetch-by-commit=true
#1 CACHED
{
  "group": {
    "default": {
      "targets": [
        "image"
      ]
    }
  },
  "target": {
    "image": {
      "attest": [
        {
          "disabled": true,
          "type": "sbom"
        }
      ],
      "context": "git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main\u0026checksum=354381676ff64031db637de3a665fc4e3114c46c\u0026fetch-by-commit=true",
      "dockerfile": "Dockerfile",
      "args": {
        "BUILD_RUN_ID": "1",
        "VERSION": "3543816"
      },
      "target": "runtime",
      "platforms": [
        "linux/amd64,linux/arm64,linux/riscv64"
      ]
    }
  }
}
```

`VERSION` from the environment replaced the variable's default `dev`, and `*.args.BUILD_RUN_ID=1` added a build argument to every target. But one `set` line with a comma-separated list gives `platforms` one entry, `"linux/amd64,linux/arm64,linux/riscv64"`:

```console runnable
$ docker buildx bake 'git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=354381676ff64031db637de3a665fc4e3114c46c&fetch-by-commit=true' --set 'image.platform=linux/amd64' --set 'image.platform=linux/arm64' --set 'image.platform=linux/riscv64' --print image 2>/dev/null | jq -c '.target.image.platforms'
["linux/amd64","linux/arm64","linux/riscv64"]
$ docker buildx bake 'git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=354381676ff64031db637de3a665fc4e3114c46c&fetch-by-commit=true' --set 'image.platform=linux/amd64,linux/arm64,linux/riscv64' --print image 2>/dev/null | jq -c '.target.image.platforms'
["linux/amd64,linux/arm64,linux/riscv64"]
```

A `platform` override adds one entry per `--set`. Buildx splits the comma list again when it builds, so a plain `docker buildx bake` never notices; `bake.yml`'s `set` is read with `ignoreComma: true`, so the line stays one override, and the matrix is made from the entries it prints. One entry means one platform job, on the runner that one string resolves to, for all three platforms. The docs' own example, `*.platform=linux/amd64,linux/arm64`, has this shape. To get one job per platform, put the platforms in the definition or give each its own line:

```yaml
set: |
  image.platform=linux/amd64
  image.platform=linux/arm64
```

```quiz
id: bake-set-comma
question: "`bake.yml` is called with `set: image.platform=linux/amd64,linux/arm64` on one line. What does `docker buildx bake --print image` show for `platforms` with that override?"
options:
  - text: "One entry, `\"linux/amd64,linux/arm64\"`, so the workflow's matrix has one entry for both platforms"
    correct: true
  - "Two entries, because Buildx splits every override on commas"
  - "An error, because `platform` takes one value"
  - "The platforms of the definition, because `set` cannot change `platform`"
explain: "A `--set` for `platform` adds one entry, and `bake.yml` reads its `set` input with `ignoreComma: true`, so the line stays whole. The build still covers both platforms, but in one job on one runner. One line per platform gives one job per platform."
```

In each build job, Prepare adds overrides of its own after yours (from the source):

- `*.output=type=image,"name=…",oci-artifact=true,push-by-digest=true,name-canonical=true,push=<push>`, or `*.output=type=local,platform-split=true,dest=/tmp/buildx-output`
- `*.tags=`: tags cleared; `finalize` tags the index
- `*.attest=type=provenance,mode=max,version=v1,builder-id=…` (`mode=min` for a private repository)
- `*.platform=<this job's platform>` with `distribute`
- `*.cache-from=type=gha,scope=<cache-scope or target><suffix>` and `*.cache-to=…,ignore-error=true,…,mode=<cache-mode>` with `cache: true`

It builds with bake-action v7.3.0 (`source`, `files`, `targets`, `sbom`, `set`, and the environment), and reads the digest from bake's metadata as `metadata[<target>]['containerimage.digest']`. metadata-action's tags, and its labels and annotations with `set-meta-labels` and `set-meta-annotations`, arrive as extra Bake files (`cwd://` paths from its `bake-file-*` outputs) defining the target `meta-bake-target`; your target takes them only if it `inherits` that target. Templates work in `set`: `*.args.VERSION={{meta.version}}`.

### bake.yml in the sandbox

Three calls, each in its own workflow file with the same header; only `with:` changes:

```yaml
name: bake-default

on: push

jobs:
  bake:
    uses: docker/github-builder/.github/workflows/bake.yml@v1
    permissions:
      contents: read
      id-token: write
    with:
```

**No target.** The first call leaves `target` out, so it asks for `default`:

```console runnable
$ sed -n '/with:/,$p' wf/bake-default.yml
    with:
      output: image
      push: false
      meta-images: localhost:5000/lab/app
$ act-gb push -s GITHUB_TOKEN=labtoken --env GITHUB_SERVER_URL=git://172.17.0.1:9418 -W wf/bake-default.yml > ../bake-default.log 2>&1; echo "exit $?"
exit 1
$ grep -E 'prepare.*(\[command\].*buildx bake|::error::|Job (succeeded|failed))' ../bake-default.log
[bake/bake/prepare            ]   | [command]/usr/bin/docker buildx bake git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=354381676ff64031db637de3a665fc4e3114c46c&fetch-by-commit=true --sbom false --print default
[bake/bake/prepare            ]   ❗  ::error::Error: Unable to resolve default target, found: binaries, image
[bake/bake/prepare            ] 🏁  Job failed
```

- The command is the one run by hand above: the Git source, `--sbom false`, `--print default`. There is no `--file`, because `files` is empty and Buildx looks for `docker-bake.hcl` in the source itself, and no `--set`, because `set` is empty.
- `Unable to resolve default target, found: binaries, image` is the validator's message: `default` is a group, and the validator lists the targets it found. `prepare` failed, so the `build` and `finalize` jobs, which need it, never started.

**A target, `vars` and `set`.** The second call names `image` and uses the `set` line from the quiz above:

```console runnable
$ sed -n '/with:/,$p' wf/bake-image.yml
    with:
      output: image
      push: false
      target: image
      vars: |
        VERSION=${{ github.sha }}
      set: |
        *.args.BUILD_RUN_ID=${{ github.run_id }}
        image.platform=linux/amd64,linux/arm64,linux/riscv64
      meta-images: localhost:5000/lab/app
$ act-gb push -s GITHUB_TOKEN=labtoken --env GITHUB_SERVER_URL=git://172.17.0.1:9418 -W wf/bake-image.yml > ../bake-image.log 2>&1; echo "exit $?"
exit 1
$ sed -n '/::group::Set envs/,/::endgroup::/p' ../bake-image.log
[bake/bake/prepare            ]   ❓  ::group::Set envs
[bake/bake/prepare            ]   | {
[bake/bake/prepare            ]   |   "VERSION": "354381676ff64031db637de3a665fc4e3114c46c",
[bake/bake/prepare            ]   |   "BUILDKIT_MULTI_PLATFORM": "1",
[bake/bake/prepare            ]   |   "BUILDX_BAKE_GIT_AUTH_TOKEN": "***"
[bake/bake/prepare            ]   | }
[bake/bake/prepare            ]   ❓  ::endgroup::
$ grep -E 'prepare.*(\[command\].*buildx bake|#0 building with)' ../bake-image.log
[bake/bake/prepare            ]   | [command]/usr/bin/docker buildx bake git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=354381676ff64031db637de3a665fc4e3114c46c&fetch-by-commit=true --set *.args.BUILD_RUN_ID=1 --set image.platform=linux/amd64,linux/arm64,linux/riscv64 --sbom false --print image
[bake/bake/prepare            ]   | #0 building with "builder-13c972fc-5870-4f14-9703-2eae9346444d" instance using docker-container driver
$ sed -n '/::group::Set includes output/,/::endgroup::/p' ../bake-image.log
[bake/bake/prepare            ]   ❓  ::group::Set includes output
[bake/bake/prepare            ]   | [
[bake/bake/prepare            ]   |   {
[bake/bake/prepare            ]   |     "index": 0,
[bake/bake/prepare            ]   |     "platform": "linux/amd64,linux/arm64,linux/riscv64",
[bake/bake/prepare            ]   |     "runner": "ubuntu-24.04"
[bake/bake/prepare            ]   |   }
[bake/bake/prepare            ]   | ]
[bake/bake/prepare            ]   ❓  ::endgroup::
$ grep -E '::error::|Job (succeeded|failed)' ../bake-image.log
[registry-identities/setup-registry-identities/setup-registry-identities] 🏁  Job succeeded
[bake/bake/prepare            ] 🏁  Job succeeded
[bake/bake/build              ]   ❗  ::error::This workflow requires a GitHub-hosted Linux runner, got: environment=unknown, os=Linux
[bake/bake/build              ] 🏁  Job failed
```

- **Set envs** is the environment every `buildx bake` of the call gets. `vars` became `VERSION`, with `${{ github.sha }}` expanded to the pushed commit. `BUILDKIT_MULTI_PLATFORM=1` is added to every call, the name `build.yml`'s build step also sets, and `BUILDX_BAKE_GIT_AUTH_TOKEN` lets Buildx fetch the Git source with the workflow's token; the log shows `***` because the runner masks secrets.
- The validator's command has one `--set` per line of `set`. `${{ github.run_id }}` is `1`: this is act's first run of the workflow.
- `#0 building with "builder-…" instance using docker-container driver`: the validation runs on the builder that setup-buildx-action created for the job, not on the node's `default` builder that the hand-run command used.
- **Set includes output** is the matrix: one entry, whose `platform` is the whole comma list. That string matches neither runner rule (`linux/arm`, `linux/arm64`), so it gets `defaultRunner`, `ubuntu-24.04`: one x86-64 runner for all three platforms.
- `prepare` succeeded; the one `build` job then failed at its first step, because this call used the real `github-builder` checkout, which refuses runners that are not GitHub-hosted (see "Why only GitHub-hosted Linux runners" below).

**Local output, one job.** The third call uses the lab copy without the runner check (`GB_DIR`), builds `binaries` to files, and keeps both platforms in one job:

```console runnable
$ sed -n '/with:/,$p' wf/bake-local.yml
    with:
      output: local
      target: binaries
      distribute: false
$ GB_DIR=/home/learner/lab/ci/gbcache/github-builder-lab act-gb push -s GITHUB_TOKEN=labtoken --env GITHUB_SERVER_URL=git://172.17.0.1:9418 -W wf/bake-local.yml > ../bake-local.log 2>&1; echo "exit $?"
exit 0
$ sed -n '/Run Main Prepare/,/Success - Main Prepare/p' ../bake-local.log | grep -v LocalRepositoryCache
[bake/bake/build              ] ⭐ Run Main Prepare
[bake/bake/build              ]   ❓  ::group::Set source output
[bake/bake/build              ]   | git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=354381676ff64031db637de3a665fc4e3114c46c&fetch-by-commit=true
[bake/bake/build              ]   ❓  ::endgroup::
[bake/bake/build              ]   ❓  ::group::Set target output
[bake/bake/build              ]   | binaries
[bake/bake/build              ]   ❓  ::endgroup::
[bake/bake/build              ]   ❓  ::group::Set sbom
[bake/bake/build              ]   | false
[bake/bake/build              ]   ❓  ::endgroup::
[bake/bake/build              ]   ❓  ::group::Set envs
[bake/bake/build              ]   | {
[bake/bake/build              ]   |   "BUILDKIT_MULTI_PLATFORM": "1",
[bake/bake/build              ]   |   "BUILDX_BAKE_GIT_AUTH_TOKEN": "***"
[bake/bake/build              ]   | }
[bake/bake/build              ]   ❓  ::endgroup::
[bake/bake/build              ]   ❓  ::group::Set bake files
[bake/bake/build              ]   | [
[bake/bake/build              ]   |   "docker-bake.hcl"
[bake/bake/build              ]   | ]
[bake/bake/build              ]   ❓  ::endgroup::
[bake/bake/build              ]   ❓  ::group::Set bake overrides
[bake/bake/build              ]   | [
[bake/bake/build              ]   |   "*.output=type=local,platform-split=true,dest=/tmp/buildx-output",
[bake/bake/build              ]   |   "*.tags=",
[bake/bake/build              ]   |   "*.attest=type=provenance,mode=max,version=v1,builder-id=git://172.17.0.1:9418/lab/app/actions/runs/1/attempts/1"
[bake/bake/build              ]   | ]
[bake/bake/build              ]   ❓  ::endgroup::
[bake/bake/build              ]   ✅  Success - Main Prepare [1.462257668s]
```

The build job's Prepare step works out what bake-action gets:

- **source**: the same Git URL, pinned to the commit.
- **target**: `binaries`, the one target.
- **sbom**: `false`, as in every command so far.
- **envs**: no `VERSION` this time, because `vars` is empty.
- **bake files**: `docker-bake.hcl`, the default, as a path inside the Git source.
- **bake overrides**: three of the overrides listed above. The local exporter with a folder per platform; `*.tags=` to clear tags; provenance in `max` mode, whose `builder-id` is the run's URL on the Git server, `…/actions/runs/1/attempts/1`. There is no `*.platform`, because `distribute: false` builds both platforms in this one job, and no cache overrides, because `cache` is off.

bake-action runs Buildx three times:

```console runnable
$ grep -E 'bake/build .*\[command\].*buildx bake' ../bake-local.log
[bake/bake/build              ]   | [command]/usr/bin/docker buildx bake git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=354381676ff64031db637de3a665fc4e3114c46c&fetch-by-commit=true --file docker-bake.hcl --set *.output=type=local,platform-split=true,dest=/tmp/buildx-output --set *.tags= --set *.attest=type=provenance,mode=max,version=v1,builder-id=git://172.17.0.1:9418/lab/app/actions/runs/1/attempts/1 --sbom false --print binaries
[bake/bake/build              ]   | [command]/usr/bin/docker buildx bake git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=354381676ff64031db637de3a665fc4e3114c46c&fetch-by-commit=true --allow fs=* --file docker-bake.hcl --set *.output=type=local,platform-split=true,dest=/tmp/buildx-output --set *.tags= --set *.attest=type=provenance,mode=max,version=v1,builder-id=git://172.17.0.1:9418/lab/app/actions/runs/1/attempts/1 --metadata-file /home/learner/.cache/act/d15ca3d272c703f1/tmp/docker-actions-toolkit-eKlmkn/bake-metadata-c8038bb171.json --sbom false binaries --print
[bake/bake/build              ]   | [command]/usr/bin/docker buildx bake git://172.17.0.1:9418/lab/app.git?ref=refs/heads/main&checksum=354381676ff64031db637de3a665fc4e3114c46c&fetch-by-commit=true --allow fs=* --file docker-bake.hcl --set *.output=type=local,platform-split=true,dest=/tmp/buildx-output --set *.tags= --set *.attest=type=provenance,mode=max,version=v1,builder-id=git://172.17.0.1:9418/lab/app/actions/runs/1/attempts/1 --metadata-file /home/learner/.cache/act/d15ca3d272c703f1/tmp/docker-actions-toolkit-eKlmkn/bake-metadata-c8038bb171.json --sbom false binaries
```

1. **Parsing raw definition**: `--print binaries` with the files and overrides, so the action knows the targets before it builds.
2. **Bake definition**: the real command with `--print` appended, logged so you can read the final definition. It adds `--allow fs=*` ("allow filesystem entitlements by default", from the source, with Buildx 0.18 or later) and `--metadata-file`, a temporary JSON file for the results.
3. The build: the same command without `--print`.

```console runnable
$ grep -E 'bake/build .*#(0|6|7|10) ' ../bake-local.log
[bake/bake/build              ]   | #0 building with "builder-c1a21620-1598-4218-b39b-272ca318d2f0" instance using docker-container driver
[bake/bake/build              ]   | #0 building with "builder-c1a21620-1598-4218-b39b-272ca318d2f0" instance using docker-container driver
[bake/bake/build              ]   | #0 building with "builder-c1a21620-1598-4218-b39b-272ca318d2f0" instance using docker-container driver
[bake/bake/build              ]   | #6 [linux/amd64 build 2/2] RUN mkdir /out && echo "app unknown for linux/amd64" > /out/app.txt
[bake/bake/build              ]   | #6 DONE 0.6s
[bake/bake/build              ]   | #7 [linux/arm64 build 2/2] RUN mkdir /out && echo "app unknown for linux/arm64" > /out/app.txt
[bake/bake/build              ]   | #7 DONE 0.2s
[bake/bake/build              ]   | #10 exporting to client directory
[bake/bake/build              ]   | #10 copying files linux/arm64 10.77kB 0.0s done
[bake/bake/build              ]   | #10 copying files linux/amd64 10.77kB 0.0s done
[bake/bake/build              ]   | #10 DONE 0.0s
$ sed -n '/::group::Metadata/,/::endgroup::/p' ../bake-local.log
[bake/bake/build              ]   ❓  ::group::Metadata
[bake/bake/build              ]   | {
[bake/bake/build              ]   |   "binaries": {
[bake/bake/build              ]   |     "buildx.build.ref": "builder-c1a21620-1598-4218-b39b-272ca318d2f0/builder-c1a21620-1598-4218-b39b-272ca318d2f00/inryqt3gfe827tfnlxifsf70h"
[bake/bake/build              ]   |   }
[bake/bake/build              ]   | }
[bake/bake/build              ]   ❓  ::endgroup::
$ cat /tmp/buildx-output/linux_amd64/app.txt /tmp/buildx-output/linux_arm64/app.txt
app unknown for linux/amd64
app unknown for linux/arm64
$ jq -r '.predicateType, .predicate.buildDefinition.externalParameters.request.frontend, .predicate.runDetails.builder.id' /tmp/buildx-output/linux_arm64/provenance.json
https://slsa.dev/provenance/v1
dockerfile.v0
git://172.17.0.1:9418/lab/app/actions/runs/1/attempts/1
$ grep -E 'Job (succeeded|failed)' ../bake-local.log
[registry-identities/setup-registry-identities/setup-registry-identities] 🏁  Job succeeded
[bake/bake/prepare            ] 🏁  Job succeeded
[bake/bake/build              ] 🏁  Job succeeded
[bake/bake/finalize           ] 🏁  Job succeeded
```

- All three commands used the job's own docker-container builder.
- One job built both platforms: `#6` for `linux/amd64` and `#7` for `linux/arm64`. The amd64 `RUN` works on this Arm node because Docker Desktop's VM already runs amd64 programs through emulation. On a GitHub-hosted runner, a job that builds a foreign platform needs `setup-qemu: true`, which `bake.yml` has too.
- `#10 exporting to client directory` writes one folder per platform, as `platform-split=true` asks.
- **Metadata** has only `buildx.build.ref`, the build's record on the builder. There is no `containerimage.digest`: no image was made, so `finalize` has no digest to tag and runs only Install dependencies and Set outputs.
- `app unknown for …`: the `binaries` target sets no `args`, so the Dockerfile's `ARG VERSION=unknown` stays.
- `provenance.json` is an SLSA v1 provenance (`https://slsa.dev/provenance/v1`) from the `dockerfile.v0` frontend, and its `builder.id` is the `builder-id` from the override.

```quiz
id: bake-no-target
question: "A workflow calls `bake.yml` without `target`, and the definition's `default` group lists `image` and `binaries`. What happens?"
options:
  - text: "`prepare` fails with `Unable to resolve default target, found: binaries, image`, and no build job starts"
    correct: true
  - "Two build jobs start, one for each target in the group"
  - "`image` is built, because it comes first in the group"
  - "The build jobs start and each fails on its own target"
explain: "`bake.yml` builds exactly one target, and `default` must be a target, not a group. The validator in `prepare` runs `buildx bake --print default`, sees two targets, and fails before any build job exists. Name one target in `target:` and call the workflow again for the other."
```

## Logging in: registry-auths and registry-identities

Two ways to give the workflow registry access, usable together.

**`registry-auths`** is a secret: a YAML list in login-action's `registry-auth` format, passed to login-action in the build job (before the build, only with `push: true` and `output: image`), again before signing, and in `finalize`. The two later logins set `DOCKER_LOGIN_SCOPE_DISABLED: true`: before signing "to avoid interfering with cosign OIDC login", and in `finalize` because the "scope feature is not yet supported by Buildx imagetools command" (a FIXME), both from the source's comments. The [several registries](/courses/docker/ci-cd/several-registries) lesson covers the format.

**`registry-identities`** is an input for keyless logins, where the job trades its GitHub OIDC token for a short-lived registry credential. It must hold no secret: "Do not put passwords, tokens, client secrets, private keys, raw cloud credential JSON, or other secret values in this input" (from the README). Three types:

| `type` | Keys | What the job does |
| --- | --- | --- |
| `dockerhub` | `username`, `connection_id`, `registry` (default `docker.io`) | login-action exchanges the OIDC token through the Docker Hub OIDC connection |
| `aws-ecr` | `registry`, `role-to-assume`, `region` | aws-actions/configure-aws-credentials assumes the role, then login-action logs in to the ECR registry |
| `gcp-wif` | `registry`, `workload_identity_provider`, `service_account`, `project_id` (optional) | google-github-actions/auth gets an access token through Workload Identity Federation, and login-action logs in as `oauth2accesstoken` |

The token is minted inside each job that needs it; it "is not accepted as an input and is not passed across the reusable workflow boundary" (from the README). All three need `id-token: write`.

The `registry-identities` job validates the list. Called directly, with `registry-login: true` as `build.yml` passes it for a push:

```console runnable
$ cat wf/ids-ok.yml
name: ids-ok

on: push

jobs:
  ids:
    uses: ./.github/workflows/setup-registry-identities.yml
    with:
      registry-login: true
      registry-identities: |
        - type: dockerhub
          username: lab
          connection_id: 123e4567-e89b-42d3-a456-426614174000
        - type: aws-ecr
          registry: 123456789100.dkr.ecr.us-east-1.amazonaws.com
          role-to-assume: arn:aws:iam::123456789100:role/lab-role
          region: us-east-1
$ act-gb push -W wf/ids-ok.yml -s GITHUB_TOKEN=labtoken > ../ids-ok.log 2>&1; echo "exit $?"
exit 0
$ grep -E '(Registry|registry identit|Validating|Configured|::error::|Job (succeeded|failed))' ../ids-ok.log | grep -v 'Run Main'
[ids/setup-registry-identities/setup-registry-identities]   | Registry identities configured; installing validation dependencies
[ids/setup-registry-identities/setup-registry-identities]   | Validating 2 registry identity entries
[ids/setup-registry-identities/setup-registry-identities]   | Configured dockerhub registry identity for docker.io
[ids/setup-registry-identities/setup-registry-identities]   | Configured aws-ecr registry identity for 123456789100.dkr.ecr.us-east-1.amazonaws.com
[ids/setup-registry-identities/setup-registry-identities]   ✅  Success - Main Validate registry identities [72.022208ms]
[ids/setup-registry-identities/setup-registry-identities] 🏁  Job succeeded
$ grep -E 'set-output:: (dockerhub|aws-ecr)' ../ids-ok.log
[ids/setup-registry-identities/setup-registry-identities]   ⚙  ::set-output:: dockerhub-oidc-enabled=true
[ids/setup-registry-identities/setup-registry-identities]   ⚙  ::set-output:: dockerhub-oidc-registry=docker.io
[ids/setup-registry-identities/setup-registry-identities]   ⚙  ::set-output:: aws-ecr-enabled=true
[ids/setup-registry-identities/setup-registry-identities]   ⚙  ::set-output:: aws-ecr-registry=123456789100.dkr.ecr.us-east-1.amazonaws.com
[ids/setup-registry-identities/setup-registry-identities]   ⚙  ::set-output:: aws-ecr-role-to-assume=arn:aws:iam::123456789100:role/lab-role
[ids/setup-registry-identities/setup-registry-identities]   ⚙  ::set-output:: dockerhub-oidc-username=lab
[ids/setup-registry-identities/setup-registry-identities]   ⚙  ::set-output:: dockerhub-oidc-connection-id=123e4567-e89b-42d3-a456-426614174000
[ids/setup-registry-identities/setup-registry-identities]   ⚙  ::set-output:: aws-ecr-region=us-east-1
```

A valid list sets an `enabled` output and the values for each type. The mistakes it catches:

```console runnable
$ sed -n '/registry-login:/,$p' wf/ids-password.yml
      registry-login: true
      registry-identities: |
        - type: dockerhub
          username: lab
          password: ${{ secrets.DOCKERHUB_TOKEN }}
$ act-gb push -W wf/ids-password.yml -s GITHUB_TOKEN=labtoken; echo "exit $?"
time="2026-09-30T08:17:41Z" level=info msg="Using docker host 'unix:///var/run/docker.sock', and daemon socket 'unix:///var/run/docker.sock'"
Error: workflow is not valid. 'ids-password.yml': Line: 7 Column 5: Failed to match job-factory: Line: 7 Column 5: Unknown Property uses
Line: 8 Column 5: Unknown Property with
Line: 7 Column 5: Failed to match workflow-job: Line: 10 Column 28: Unknown Variable Access secrets
Actions YAML Schema Validation Error detected:
For more information, see: https://nektosact.com/usage/schema.html
exit 1
$ actionlint wf/ids-password.yml; echo "exit $?"
wf/ids-password.yml:10:78: context "secrets" is not allowed here. available contexts are "github", "inputs", "matrix", "needs", "strategy", "vars". see https://docs.github.com/en/actions/learn-github-actions/contexts#context-availability for more details [expression]
exit 1
$ sed -n '/registry-login:/,$p' wf/ids-password2.yml
      registry-login: true
      registry-identities: |
        - type: dockerhub
          username: lab
          password: labtoken
$ act-gb push -W wf/ids-password2.yml -s GITHUB_TOKEN=labtoken > ../ids-password2.log 2>&1; echo "exit $?"
exit 1
$ grep -E '(Registry|registry identit|Validating|Configured|::error::|Job (succeeded|failed))' ../ids-password2.log | grep -v 'Run Main'
[ids/setup-registry-identities/setup-registry-identities]   | Registry identities configured; installing validation dependencies
[ids/setup-registry-identities/setup-registry-identities]   | Validating 1 registry identity entry
[ids/setup-registry-identities/setup-registry-identities]   ❗  ::error::Invalid registry-identities input: registry-identities[0].password is not supported for dockerhub
[ids/setup-registry-identities/setup-registry-identities]   ❌  Failure - Main Validate registry identities [254.642209ms]
[ids/setup-registry-identities/setup-registry-identities] 🏁  Job failed
$ sed -n '/registry-login:/,$p' wf/ids-two.yml
      registry-login: true
      registry-identities: |
        - type: dockerhub
          username: lab
          connection_id: 123e4567-e89b-42d3-a456-426614174000
        - type: dockerhub
          registry: registry-1.docker.io
          username: lab
          connection_id: 123e4567-e89b-42d3-a456-426614174000
$ act-gb push -W wf/ids-two.yml -s GITHUB_TOKEN=labtoken > ../ids-two.log 2>&1; echo "exit $?"
exit 1
$ grep -E '(Registry|registry identit|Validating|Configured|::error::|Job (succeeded|failed))' ../ids-two.log | grep -v 'Run Main'
[ids/setup-registry-identities/setup-registry-identities]   | Registry identities configured; installing validation dependencies
[ids/setup-registry-identities/setup-registry-identities]   | Validating 2 registry identity entries
[ids/setup-registry-identities/setup-registry-identities]   | Configured dockerhub registry identity for docker.io
[ids/setup-registry-identities/setup-registry-identities]   ❗  ::error::Invalid registry-identities input: only one dockerhub registry identity is supported
[ids/setup-registry-identities/setup-registry-identities]   ❌  Failure - Main Validate registry identities [63.937834ms]
[ids/setup-registry-identities/setup-registry-identities] 🏁  Job failed
$ sed -n '/registry-login:/,$p' wf/ids-type.yml
      registry-login: true
      registry-identities: |
        - type: ghcr
          username: lab
$ act-gb push -W wf/ids-type.yml -s GITHUB_TOKEN=labtoken > ../ids-type.log 2>&1; echo "exit $?"
exit 1
$ grep -E '(Registry|registry identit|Validating|Configured|::error::|Job (succeeded|failed))' ../ids-type.log | grep -v 'Run Main'
[ids/setup-registry-identities/setup-registry-identities]   | Registry identities configured; installing validation dependencies
[ids/setup-registry-identities/setup-registry-identities]   | Validating 1 registry identity entry
[ids/setup-registry-identities/setup-registry-identities]   ❗  ::error::Invalid registry-identities input: registry-identities[0].type has unsupported provider ghcr
[ids/setup-registry-identities/setup-registry-identities]   ❌  Failure - Main Validate registry identities [70.45925ms]
[ids/setup-registry-identities/setup-registry-identities] 🏁  Job failed
$ sed -n '/registry-login:/,$p' wf/ids-missing.yml
      registry-login: true
      registry-identities: |
        - type: gcp-wif
          registry: us-docker.pkg.dev
          workload_identity_provider: projects/123456789/locations/global/workloadIdentityPools/github/providers/provider
$ act-gb push -W wf/ids-missing.yml -s GITHUB_TOKEN=labtoken > ../ids-missing.log 2>&1; echo "exit $?"
exit 1
$ grep -E '(Registry|registry identit|Validating|Configured|::error::|Job (succeeded|failed))' ../ids-missing.log | grep -v 'Run Main'
[ids/setup-registry-identities/setup-registry-identities]   | Registry identities configured; installing validation dependencies
[ids/setup-registry-identities/setup-registry-identities]   | Validating 1 registry identity entry
[ids/setup-registry-identities/setup-registry-identities]   ❗  ::error::Invalid registry-identities input: registry-identities[0].service_account must be a non-empty string
[ids/setup-registry-identities/setup-registry-identities]   ❌  Failure - Main Validate registry identities [77.207626ms]
[ids/setup-registry-identities/setup-registry-identities] 🏁  Job failed
```

- A secret in `with:` is not even a valid workflow: act and actionlint both refuse the `secrets` context there, before anything runs.
- A literal password gets past the syntax and fails the validator: only the keys listed for the type are accepted.
- One identity per type; `registry-1.docker.io` is still a second `dockerhub` identity.
- `type` must be one of the three.
- Missing required keys fail with `must be a non-empty string`.

And when no login is needed, nothing is validated, even an unsupported type:

```console runnable
$ sed -n '/registry-login:/,$p' wf/ids-nologin.yml
      registry-login: false
      registry-identities: |
        - type: ghcr
          username: lab
$ act-gb push -W wf/ids-nologin.yml -s GITHUB_TOKEN=labtoken > ../ids-nologin.log 2>&1; echo "exit $?"
exit 0
$ grep -E '(Registry|registry identit|Validating|Configured|::error::|Job (succeeded|failed))' ../ids-nologin.log | grep -v 'Run Main'
[ids/setup-registry-identities/setup-registry-identities]   | Registry authentication not required; skipping npm install
[ids/setup-registry-identities/setup-registry-identities]   | Registry authentication not required; skipping validation
[ids/setup-registry-identities/setup-registry-identities]   ✅  Success - Main Validate registry identities [59.851ms]
[ids/setup-registry-identities/setup-registry-identities] 🏁  Job succeeded
```

```quiz
id: secrets-in-with
question: "A caller passes `password: ${{ secrets.DOCKERHUB_TOKEN }}` inside `registry-identities` under `with:`. What goes wrong?"
options:
  - text: "The workflow is rejected before it runs: the `secrets` context is not available in `with:`, so actionlint and GitHub refuse it"
    correct: true
  - "The token is passed in clear text and printed in the log"
  - "The identity logs in with the password instead of OIDC"
  - "Nothing; the validator strips the password"
explain: "`jobs.<id>.with` can use `github`, `inputs`, `matrix`, `needs`, `strategy` and `vars` only. Secrets go under `secrets:`, as `registry-auths`. And a `dockerhub` identity takes no password at all: the literal one failed the validator with `password is not supported for dockerhub`."
```

## The signed GitHub Actions cache

With `cache: true` the build uses the GitHub Actions cache backend. The README explains the risk: the cache is scoped to a repository, "but repository writers can still create cache entries", and "without verification, a poisoned BuildKit cache could influence a later trusted build" (from the README, which links docker/github-builder#56).

So when OIDC is available (`ghaCacheSign` is `true`), BuildKit signs every cache entry it writes and refuses entries that fail the policy in `[cache.gha.verify]`:

- **`[cache.gha.sign] command`**: BuildKit pipes each entry to `ghacache-sign-script.sh` inside its container, which runs `cosign signing-config create` and `cosign sign-blob --oidc-provider github-actions --new-bundle-format` and returns the bundle; the Install Cosign step copied both files in, and the OIDC variables in the builder's environment let Cosign get a token.
- **`required = true`**: an entry without a valid signature is not imported.
- **The policy**: the certificate's issuer must be GitHub Actions, its subject a run of `docker/github-builder`'s `build.yml` (`bake.yml` in the Bake workflow), `runnerEnvironment` `github-hosted`, the calling workflow's repository and source repository this repository, with at least one trusted timestamp.
- **`tlogThreshold`**: `1` requires a Rekor transparency-log entry for public repositories. For private ones it is `0`, and the script signs with `--no-default-rekor=true`, so nothing about a private repository is published in the public log.

A step in your own repository can still write to the cache, but not with that identity, so its entries are ignored.

## Why only GitHub-hosted Linux runners

Three reasons show up in the source and in the runs.

- **The trust story needs it.** The provenance and signatures say "built by this workflow on a GitHub-hosted runner"; the cache policy even requires `runnerEnvironment = "github-hosted"`. A self-hosted machine could carry state from other jobs.
- **Jobs assume a fresh machine.** setup-buildx-action installs its Buildx into the user's `~/.docker/cli-plugins`. On GitHub each job gets a new VM; on one machine, two platform jobs overwrite each other. Run the first caller (two platforms, `distribute` on) against the lab copy:

```console runnable
$ GB_DIR=/home/learner/lab/ci/gbcache/github-builder-lab act-gb push -s GITHUB_TOKEN=labtoken --env GITHUB_SERVER_URL=git://172.17.0.1:9418 -W wf/image.yml > ../two-jobs.log 2>&1; echo "exit $?"
exit 1
$ grep -E 'build-[12].*(Matrix|Plugin path|Copying .*docker-buildx|unknown command|ETXTBSY|::error::|Job (succeeded|failed))' ../two-jobs.log
[build/build/build-2            ] 🧪  Matrix: map[index:1 platform:linux/arm64 runner:ubuntu-24.04-arm]
[build/build/build-1            ] 🧪  Matrix: map[index:0 platform:linux/amd64 runner:ubuntu-24.04]
[build/build/build-2            ]   | Copying /home/learner/.cache/act/tool_cache/buildx-dl-bin/0.36.1/linux-arm64/docker-buildx to /home/learner/.docker/buildx/.bin/0.36.1/linux-arm64/docker-buildx
[build/build/build-1            ]   | Copying /home/learner/.cache/act/tool_cache/buildx-dl-bin/0.36.1/linux-arm64/docker-buildx to /home/learner/.docker/buildx/.bin/0.36.1/linux-arm64/docker-buildx
[build/build/build-2            ]   | Plugin path: /home/learner/.docker/cli-plugins/docker-buildx
[build/build/build-2            ]   | docker: unknown command: docker buildx
[build/build/build-2            ]   ❗  ::error::The process '/usr/bin/docker' failed with exit code 1
[build/build/build-1            ]   | Plugin path: /home/learner/.docker/cli-plugins/docker-buildx
[build/build/build-2            ] 🏁  Job failed
[build/build/build-1            ] 🏁  Job failed
$ grep -E 'build-1.*Success - Main (Set up Docker Buildx|Build) ' ../two-jobs.log
[build/build/build-1            ]   ✅  Success - Main Set up Docker Buildx [3.838108294s]
[build/build/build-1            ]   ✅  Success - Main Build [4.313436794s]
```

Both jobs copy Buildx v0.36.1 into place at the same moment; for `build-2` the plugin is momentarily not there, and `docker buildx` is an unknown command. Every step of `build-1` succeeded, yet act still prints `Job failed` for it. After every run here, `~/.docker/cli-plugins` has to be removed so the node's own Buildx v0.37.1 is used again.
- **The workflow has Linux in it**: `/tmp/buildx-output`, `tree`, `docker-container` builders.

## Which to use

| | Steps in your job | `build.yml` | `bake.yml` |
| --- | --- | --- | --- |
| Build definition | action inputs | Dockerfile inputs | a Bake target |
| Source | your checkout or any context | the pushed commit, from the Git server | the same |
| Runners | yours, any kind | GitHub-hosted Linux, one per platform | the same |
| Tools | versions you choose | pinned per release | the same |
| Provenance | what you configure | always, `max` (public) or `min` (private), with the workflow as builder | the same |
| Signing | your own Cosign steps | automatic for pushes and uploads | the same |
| Cache | any backend | GitHub Actions cache, signed | the same |
| Several targets | yes | one Dockerfile target | one target per call |

```command
id: bake-print-target
question: Print the resolved Bake definition of the target `image` from `docker-bake.hcl` in the current folder, without building.
accept:
  - docker buildx bake --print image
  - docker buildx bake image --print
  - docker bake --print image
  - docker bake image --print
pattern: '^docker (buildx )?bake (--print image|image --print)$'
```

```mistakes Common mistakes
- **Leaving out `permissions:`.** Without `id-token: write` there is no OIDC token: no signatures, no signed cache, no keyless logins. Grant `contents: read` and `id-token: write` on the calling job.
- **Expecting a `linux/arm` rule to cover `linux/arm64`.** Prefixes match whole parts; give `linux/arm64` its own line, or it runs on the default runner.
- **A runner mapping without `default=`.** `prepare` fails with `Runner mapping must define a default runner`.
- **Setting `sign: "true"` with `push: false`.** `prepare` fails; leave `sign` at `auto` for pull requests.
- **Changing files in the workflow before the build and expecting them in the image.** The build fetches the pushed commit from the Git server, not the runner's folder.
- **Putting secrets under `with:`.** The `secrets` context is not allowed there; `registry-auths` and `github-token` go under `secrets:`.
- **A password in `registry-identities`.** Identities are keyless; the validator rejects `password` for every type.
- **Pointing `bake.yml` at a `default` group with several targets.** It builds one target per call; name it in `target`.
- **Listing platforms with commas on one `set` line.** It stays one entry and one job; write one line per platform.
- **Expecting Handlebars in `annotations` to reach the index.** `finalize` uses the raw lines; templates are rendered only in the build job.
- **Running it on self-hosted or macOS runners.** The build job refuses anything but a GitHub-hosted Linux runner.
```

## Practice

```exercise
id: call-github-builder
title: Call Docker's build workflow
prompt: |
  `~/lab/ci/gbapp` is a Git repository with a `Dockerfile` that takes a `VERSION` build argument. Write `.github/workflows/ci.yml` so that pushes to `main`, tags `v*` and pull requests build it with Docker's reusable workflow instead of steps:

  - one job, `build`, calling `docker/github-builder/.github/workflows/build.yml@v1`, with the permissions it needs to read the repository and sign
  - an image named `docker.io/lab/app`, pushed for everything except pull requests
  - four platforms: `linux/amd64`, `linux/arm64`, `linux/arm/v7` and `linux/riscv64`
  - `linux/arm64` and `linux/arm/v7` built on `ubuntu-24.04-arm`, everything else on `ubuntu-24.04` (decide whether that needs a `runner` input at all)
  - tags for the branch name and, for a tag `v1.2.3`, the version `1.2.3`
  - the build argument `VERSION` set to metadata-action's version
  - a Docker Hub login from the variable `DOCKERHUB_USERNAME` and the secret `DOCKERHUB_TOKEN`

  Nothing runs the workflow: the checks read it with `actionlint` and `yq`, and resolve your runner mapping with the same rules as the workflow's `prepare` job.
file: /home/learner/lab/ci/gbapp/.github/workflows/ci.yml
lang: yaml
starter: |
  name: ci

  on:
    push:
      branches: [main]
      tags: ["v*"]
    pull_request:

  jobs:
    build:
      uses: docker/github-builder/.github/workflows/build.yml@v1
      with:
        output: image
lint:
  - name: It calls build.yml at v1
    match: 'docker/github-builder/\.github/workflows/build\.yml@v1'
  - name: It passes registry-auths
    match: 'registry-auths'
setup: |
  @include shared/github-builder.sh
checks:
  - name: actionlint finds nothing
    run: cd /home/learner/lab/ci/gbapp && actionlint && echo clean
    expect: clean
  - name: The job calls build.yml at v1
    run: yq -r '.jobs.build.uses' /home/learner/lab/ci/gbapp/.github/workflows/ci.yml
    expect: docker/github-builder/.github/workflows/build.yml@v1
  - name: It may read the repository and get an OIDC token
    run: |
      yq -r '(.jobs.build.permissions // .permissions) | to_entries | map(.key + "=" + .value) | sort | join(",")' /home/learner/lab/ci/gbapp/.github/workflows/ci.yml
    expect: contents=read,id-token=write
  - name: It runs for main, v* tags and pull requests
    run: |
      yq -r '[(.on.push.branches // [] | contains(["main"])), (.on.push.tags // [] | contains(["v*"])), (.on | has("pull_request"))] | all' /home/learner/lab/ci/gbapp/.github/workflows/ci.yml
    expect: "true"
  - name: Every key under with is an input of build.yml
    run: |
      known=' runner distribute fail-fast job-name-prefix setup-qemu artifact-name artifact-upload artifact-retention-days annotations build-args cache cache-scope cache-mode context file labels output platforms push sbom shm-size sign target ulimit registry-identities set-meta-annotations set-meta-labels meta-images meta-tags meta-labels meta-annotations meta-flavor '
      for k in $(yq -r '.jobs.build.with // {} | keys | .[]' /home/learner/lab/ci/gbapp/.github/workflows/ci.yml); do
        case "$known" in *" $k "*) ;; *) echo "not an input of build.yml: $k"; exit 0;; esac
      done
      echo all-inputs
    expect: all-inputs
  - name: It builds an image
    run: yq -r '.jobs.build.with.output' /home/learner/lab/ci/gbapp/.github/workflows/ci.yml
    expect: image
  - name: It pushes except for pull requests
    run: |
      p=$(yq -r '.jobs.build.with.push' /home/learner/lab/ci/gbapp/.github/workflows/ci.yml | tr -d ' ')
      case "$p" in "\${{github.event_name!='pull_request'}}"|"\${{github.event_name=='push'}}") echo not-on-prs;; *) echo "push: $p";; esac
    expect: not-on-prs
  - name: Every platform gets the runner asked for
    run: |
      cd /home/learner/lab/ci/gbapp
      R="$(yq -r '.jobs.build.with.runner // ""' .github/workflows/ci.yml)"
      [ -n "$R" ] || R="$(printf 'default=ubuntu-24.04\nlinux/arm=ubuntu-24.04-arm\nlinux/arm64=ubuntu-24.04-arm')"
      P="$(yq -r '.jobs.build.with.platforms // ""' .github/workflows/ci.yml)"
      R="$R" P="$P" node - <<'JS'
      const lines = process.env.R.split("\n").map(l => l.trim()).filter(l => l.length > 0);
      const platforms = process.env.P.split(/[\n,]/).map(p => p.trim()).filter(p => p.length > 0);
      let cfg;
      if (lines.length === 1 && !lines[0].includes("=")) {
        cfg = {defaultRunner: lines[0], rules: []};
      } else {
        cfg = {rules: []};
        for (const line of lines) {
          const idx = line.indexOf("=");
          if (idx === -1) { console.log(`Invalid runner mapping: ${line}`); process.exit(0); }
          const pattern = line.substring(0, idx).trim(), runner = line.substring(idx + 1).trim();
          if (pattern === "default") { cfg.defaultRunner = runner; continue; }
          cfg.rules.push({pattern, runner});
        }
        if (!cfg.defaultRunner) { console.log("Runner mapping must define a default runner"); process.exit(0); }
      }
      const matches = (pattern, platform) => {
        const a = pattern.split("/"), b = platform.split("/");
        return a.length <= b.length && a.every((part, i) => part === b[i]);
      };
      const resolve = platform => {
        let match;
        for (const rule of cfg.rules) {
          if (!matches(rule.pattern, platform)) continue;
          const specificity = rule.pattern.split("/").length;
          if (!match || specificity >= match.specificity) match = {runner: rule.runner, specificity};
        }
        return match ? match.runner : cfg.defaultRunner;
      };
      console.log(platforms.map(p => `${p}=${resolve(p)}`).join(" "));
      JS
    expect: linux/amd64=ubuntu-24.04 linux/arm64=ubuntu-24.04-arm linux/arm/v7=ubuntu-24.04-arm linux/riscv64=ubuntu-24.04
  - name: The image is docker.io/lab/app
    run: yq -r '.jobs.build.with.meta-images' /home/learner/lab/ci/gbapp/.github/workflows/ci.yml
    expect: docker.io/lab/app
  - name: Tags come from the branch and the version
    run: |
      yq -r '.jobs.build.with.meta-tags // ""' /home/learner/lab/ci/gbapp/.github/workflows/ci.yml | tr -d ' ' | grep -cxE 'type=ref,event=branch|type=semver,pattern=\{\{version\}\}'
    expect: "2"
  - name: VERSION comes from metadata-action
    run: |
      yq -r '.jobs.build.with.build-args // ""' /home/learner/lab/ci/gbapp/.github/workflows/ci.yml | tr -d ' ' | grep -x 'VERSION={{meta.version}}'
    expect: VERSION={{meta.version}}
  - name: The Docker Hub login is a secret
    run: |
      f=/home/learner/lab/ci/gbapp/.github/workflows/ci.yml
      [ "$(yq -r '.jobs.build.with | has("registry-auths")' $f)" = false ] || { echo "registry-auths is under with"; exit 0; }
      yq -r '.jobs.build.secrets.registry-auths // "[]"' $f | yq -r '.[] | [.registry, .username, .password] | join(" ")' | tr -d ' '
    expect: docker.io${{vars.DOCKERHUB_USERNAME}}${{secrets.DOCKERHUB_TOKEN}}
solution: |
  name: ci

  on:
    push:
      branches: [main]
      tags: ["v*"]
    pull_request:

  jobs:
    build:
      uses: docker/github-builder/.github/workflows/build.yml@v1
      permissions:
        contents: read
        id-token: write
      with:
        output: image
        push: ${{ github.event_name != 'pull_request' }}
        platforms: linux/amd64,linux/arm64,linux/arm/v7,linux/riscv64
        # the default mapping; leaving runner out gives the same jobs
        runner: |
          default=ubuntu-24.04
          linux/arm=ubuntu-24.04-arm
          linux/arm64=ubuntu-24.04-arm
        meta-images: docker.io/lab/app
        meta-tags: |
          type=ref,event=branch
          type=semver,pattern={{version}}
        build-args: |
          VERSION={{meta.version}}
      secrets:
        registry-auths: |
          - registry: docker.io
            username: ${{ vars.DOCKERHUB_USERNAME }}
            password: ${{ secrets.DOCKERHUB_TOKEN }}
```
