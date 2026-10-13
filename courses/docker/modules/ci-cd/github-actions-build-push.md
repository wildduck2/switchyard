---
id: github-actions-build-push
title: Build and push with GitHub Actions
summary: "Docker's actions replace the shell steps of a pipeline with three steps that take inputs: login-action signs in to a registry, setup-buildx-action creates a BuildKit builder, and build-push-action builds and pushes and returns the digest. Learn what each one does and which docker command it stands for, the Git context the build uses unless you give it a path, credentials for Docker Hub and GHCR, what the build action adds on its own, and why actions belong pinned to a commit; then run the real actions with act."
minutes: 25
objectives:
  - Sign in to Docker Hub, GHCR or another registry with login-action, with credentials from variables and secrets
  - Create a builder with setup-buildx-action, and know what it runs and removes
  - Build and push with build-push-action, and read its digest, imageid and metadata outputs
  - "Know when the build uses the Git context and when to give it `context: .`"
  - Pin actions to a full commit SHA, and keep them current
  - "Run the build as a check only with `call: check`, which fails the job on a warning"
sources:
  - title: Docker Build GitHub Actions
    url: https://docs.docker.com/build/ci/github-actions/
  - title: "GitHub Actions: SBOM and provenance attestations"
    url: https://docs.docker.com/build/ci/github-actions/attestations/
  - title: "GitHub Actions: build summary"
    url: https://docs.docker.com/build/ci/github-actions/build-summary/
  - title: "GitHub Actions: local registry"
    url: https://docs.docker.com/build/ci/github-actions/local-registry/
  - title: "GitHub Actions: configure your builder"
    url: https://docs.docker.com/build/ci/github-actions/configure-builder/
resources:
  - title: "docker/build-push-action"
    url: https://github.com/docker/build-push-action
    kind: tool
    note: "Every input and output, the Git and path contexts, and the environment variables that control summaries."
  - title: "docker/login-action"
    url: https://github.com/docker/login-action
    kind: tool
    note: "Examples for Docker Hub, GHCR, ECR, Google Artifact Registry, ACR and other registries."
  - title: "docker/setup-buildx-action"
    url: https://github.com/docker/setup-buildx-action
    kind: tool
    note: "Drivers, BuildKit versions and configuration, and appending nodes to a builder."
  - title: "Security hardening for GitHub Actions"
    url: https://docs.github.com/en/actions/reference/security/secure-use
    kind: guide
    note: "Pinning actions to commits, keeping secrets out of logs, and GITHUB_TOKEN permissions."
---

## Three actions instead of a script

The last lesson's build job was shell commands. Docker's actions do the same work as steps with inputs, and do it the same way on every runner:

```yaml title=".github/workflows/release.yml"
name: release

on:
  push:
    branches: [main]
  pull_request:

jobs:
  docker:
    runs-on: ubuntu-latest
    permissions:
      contents: read
    steps:
      - name: Log in to Docker Hub
        if: github.event_name != 'pull_request'
        uses: docker/login-action@v4
        with:
          username: ${{ vars.DOCKERHUB_USERNAME }}
          password: ${{ secrets.DOCKERHUB_TOKEN }}

      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@v4

      - name: Build and push
        id: build
        uses: docker/build-push-action@v7
        with:
          push: ${{ github.event_name != 'pull_request' }}
          tags: acme/web:latest
```

| Action | Does | By hand |
| --- | --- | --- |
| `docker/login-action` | signs in, and signs out when the job ends | `docker login` |
| `docker/setup-buildx-action` | creates a builder with the `docker-container` driver, starts it and makes it the default; removes it when the job ends | `docker buildx create --use --bootstrap` |
| `docker/build-push-action` | builds with Buildx, and pushes if `push` is true | `docker buildx build --push` |

The version after `@` is a Git tag of the action's repository. `v4` and `v7` are **major** tags that the maintainers move to each release, so a workflow gets fixes without changing, and never a release with breaking changes.

## Inputs are flags

Each input of build-push-action is a flag of `docker buildx build`:

| Input | Flag |
| --- | --- |
| `context` | the context argument |
| `file` | `--file` |
| `tags`, `labels`, `annotations` | `--tag`, `--label`, `--annotation` |
| `build-args`, `secrets`, `ssh` | `--build-arg`, `--secret`, `--ssh` |
| `target`, `platforms` | `--target`, `--platform` |
| `push`, `load`, `outputs` | `--push`, `--load`, `--output` |
| `cache-from`, `cache-to` | `--cache-from`, `--cache-to` |
| `provenance`, `sbom` | `--provenance`, `--sbom` |
| `call` | `--call`, such as `check` for build checks only |

Inputs that take lists, like `tags`, take one item per line or items separated by commas. The action prints the command it runs, so a job's log shows exactly what was built:

```console
[command]/usr/bin/docker buildx build --attest type=provenance,mode=max,builder-id=https://github.com/lab/app/actions/runs/1/attempts/1 --tag localhost:5000/lab/app:1 --metadata-file /tmp/…/build-metadata-d3329e2fc9.json --push .
```

It has three outputs, read as `steps.build.outputs.<name>`:

| Output | Holds |
| --- | --- |
| `digest` | the digest of what was pushed, for signing and deploying |
| `imageid` | the image ID |
| `metadata` | the whole metadata file as JSON, as `--metadata-file` writes it |

A step that echoes all three shows them being set and then read:

```console
[release/docker]     ::set-output:: digest=sha256:6fec31888f36d656a00511491294724736dec517bd0545a6119d465ad377e30a
[release/docker]     ::set-output:: imageid=sha256:6fec31888f36d656a00511491294724736dec517bd0545a6119d465ad377e30a
[release/docker]   | digest=sha256:6fec31888f36d656a00511491294724736dec517bd0545a6119d465ad377e30a
[release/docker]   | imageid=sha256:6fec31888f36d656a00511491294724736dec517bd0545a6119d465ad377e30a
```

In that run the two are the same string, because the build pushed an index and both names refer to it. Do not build anything on them being equal — `digest` is the one to pass to a deploy or a signature, since that is what it is documented to be.

## What it builds from

With no `context` input, build-push-action does not read the runner's files at all. It builds from the **Git context** of the commit, the URL `https://github.com/<owner>/<repo>.git#<sha>`, which BuildKit fetches itself. That is why the workflow above has no `actions/checkout` step. It also means a file that an earlier step creates or changes is not in the build.

`context: .` builds from the runner's working directory instead, a **path context**, and needs `actions/checkout` first:

```yaml
      - uses: actions/checkout@v7
      - name: Generate the version file
        run: git describe --tags > VERSION
      - uses: docker/build-push-action@v7
        with:
          context: .
          push: true
          tags: acme/web:latest
```

A subdirectory of the Git context is `context: "{{defaultContext}}:web"`. In a private repository, the action passes its `github-token` input, the job's `GITHUB_TOKEN` by default, so BuildKit can fetch the Git context.

```quiz
id: git-context
question: "A step writes `VERSION` into the checkout, and the Dockerfile does `COPY VERSION /`. build-push-action has no `context` input, and the build fails with `\"/VERSION\": not found`. Why?"
options:
  - "`actions/checkout` removes files it did not check out"
  - text: "Without `context`, the action builds from the commit's Git URL, which does not have the file; `context: .` builds from the working directory"
    correct: true
  - "Files written by `run:` steps belong to another user"
  - "`.dockerignore` excludes files that are not committed"
explain: "The default Git context is the commit as it is in the repository. Anything made during the job needs a path context."
```

## Registries and credentials

login-action takes a `registry`, which defaults to Docker Hub, a `username` and a `password`:

```yaml
      - name: Log in to GHCR
        uses: docker/login-action@v4
        with:
          registry: ghcr.io
          username: ${{ github.actor }}
          password: ${{ secrets.GITHUB_TOKEN }}
```

| Registry | Username | Password | Also needs |
| --- | --- | --- | --- |
| Docker Hub | `vars.DOCKERHUB_USERNAME` | `secrets.DOCKERHUB_TOKEN`, a personal or organization access token | |
| GitHub Container Registry | `github.actor` | `secrets.GITHUB_TOKEN`, made for each job | `permissions: packages: write` on the job |
| any other | the registry's user or robot account | a token from the registry | `registry:` set to its host |

**Variables** (`vars.*`) are for values anyone may see. **Secrets** (`secrets.*`) are masked in logs and are not given to workflows that a pull request from a fork starts, which is one more reason to skip login and push for pull requests. An account password never goes in a secret: a token can be scoped to push only and revoked on its own.

login-action signs out in its post step, when the job ends, unless `logout: false`.

## What build-push-action adds

Some of what the action does is not in its inputs:

- **Provenance.** It adds a provenance attestation to every image it pushes: `mode=max` in public repositories and `mode=min` in private ones. The command above shows it as `--attest type=provenance,mode=max,builder-id=…`, where `builder-id` is the URL of the run. `provenance: false` turns it off, and `sbom: true` adds an SBOM. Images that are only loaded get no attestations.
- **A build summary.** On GitHub, the job's page shows the build's Dockerfile, its duration, cache use and any error, and a build record archive that Docker Desktop's Builds view can import. `DOCKER_BUILD_SUMMARY: false` and `DOCKER_BUILD_RECORD_UPLOAD: false` in the step's `env` turn them off.
- **Build check annotations.** Warnings from build checks show up as annotations on the run; `DOCKER_BUILD_CHECKS_ANNOTATIONS: false` turns them off.

setup-buildx-action creates a `docker-container` builder, which runs BuildKit in a container of its own and pulls `moby/buildkit:buildx-stable-1` for it. It prints the command, which is worth reading because it is not only what you asked for:

```console
[release/docker]     ::group::Creating a new builder instance
[release/docker]   | [command]/usr/bin/docker buildx create --name builder-aaa3b45f-5bb3-409a-91db-80a55f760b23 --driver docker-container --driver-opt network=host --buildkitd-flags --allow-insecure-entitlement security.insecure --allow-insecure-entitlement network.host --use
[release/docker]   | #1 creating container buildx_buildkit_builder-aaa3b45f-5bb3-409a-91db-80a55f760b230
[release/docker]   | #1 creating container buildx_buildkit_builder-aaa3b45f-5bb3-409a-91db-80a55f760b230 0.4s done
[release/docker]   | Driver:        docker-container
```

The name is a UUID, so two jobs on one runner do not collide. `--driver-opt network=host` is the `driver-opts` input. The two `--allow-insecure-entitlement` flags are the action's own doing: it grants the builder `security.insecure` and `network.host` so that a build asking for them with `allow:` can have them. Nothing uses them unless a build asks, but the builder is created able to say yes. Inputs change that: `driver-opts: image=moby/buildkit:v0.33.0` pins BuildKit, `version:` pins Buildx, `buildkitd-config-inline:` configures BuildKit, and `driver-opts: network=host` puts BuildKit on the runner's network, which a registry on the runner's `localhost` needs.

## Pinning actions

A tag like `@v7` is a pointer, and whoever controls the action's repository can move it. In March 2025, the tags of `tj-actions/changed-files` were moved to a commit that printed the secrets of every workflow that ran it into public logs (CVE-2025-30066). Workflows that named a commit kept running the code they had reviewed.

A full commit SHA cannot be moved:

```yaml
      - uses: docker/build-push-action@c3c9e263c25d99ce0380d002d59b67737d91b0dc # v7.4.0
```

The comment keeps the version readable, and Dependabot and Renovate update both the SHA and the comment when a release comes out:

```yaml title=".github/dependabot.yml"
version: 2
updates:
  - package-ecosystem: github-actions
    directory: /
    schedule:
      interval: weekly
```

A repository's or organization's settings can require every action to be pinned to a full SHA.

```quiz
id: pin-why
question: "Why pin `uses:` to a commit SHA instead of `@v7`?"
options:
  - "Tags are slower to resolve than commits"
  - "GitHub deletes old major tags"
  - text: "A tag can be moved to other code by whoever controls the action's repository; a commit SHA always names the same code"
    correct: true
  - "Only SHA-pinned actions can read secrets"
explain: "Moving tags is how the tj-actions/changed-files compromise reached thousands of workflows. A SHA pins the code; Dependabot or Renovate keep it current."
```

## Running Docker's actions here

act runs these actions too. The sandbox keeps login-action, setup-buildx-action, build-push-action, metadata-action and bake-action from pinned releases in `/opt/actions`, and `~/.actrc` maps them, by major tag, full tag or commit:

```console runnable
$ grep build-push ~/.actrc
--local-repository docker/build-push-action@v7=/opt/actions/build-push-action
--local-repository docker/build-push-action@v7.4.0=/opt/actions/build-push-action
--local-repository docker/build-push-action@c3c9e263c25d99ce0380d002d59b67737d91b0dc=/opt/actions/build-push-action
```

Because act runs on the node, the Git context would be fetched from github.com, where the lab's repositories do not exist, so the workflows here use `context: .`. Pass variables and secrets on the command line:

```console runnable
$ act push --var REGISTRY_USER=ci -s REGISTRY_PASSWORD=ci-pass
[release/docker] ⭐ Run Main docker/login-action@v4
[release/docker]   ✅  Success - Main docker/login-action@v4 [486.582583ms]
[release/docker] ⭐ Run Main docker/setup-buildx-action@v4
[release/docker]   ✅  Success - Main docker/setup-buildx-action@v4 [5.92591442s]
[release/docker] ⭐ Run Main docker/build-push-action@v7
…
[release/docker]   ⚙  ::set-output:: digest=sha256:830b35b7b8dc496128690b941ab2b688ce6bab3ebb6ae85914f855ac6bc83ce5
[release/docker]   ✅  Success - Main docker/build-push-action@v7 [4.366350502s]
[release/docker] 🏁  Job succeeded
```

The list of steps is where the actions' tidying-up becomes visible. Every one of the three has a **post** step, and they run in reverse order after the job's own steps:

```console runnable
$ act push --var REGISTRY_USER=ci -s REGISTRY_PASSWORD=ci-pass 2>&1 | grep -E 'Run Main |Run Post |Job succeeded'
[release/docker]  Run Main actions/checkout@v7
[release/docker]  Run Main Log in to the registry
[release/docker]  Run Main Set up Docker Buildx
[release/docker]  Run Main Build and push
[release/docker]  Run Main What the build returned
[release/docker]  Run Post Build and push
[release/docker]  Run Post Set up Docker Buildx
[release/docker]  Run Post Log in to the registry
[release/docker]   Job succeeded
```

That is where login-action signs out and setup-buildx-action removes the builder it made. The builder was a container, so it can be counted:

```console runnable
$ docker container ls -a --filter name=buildx --format '{{.Names}}' | wc -l
0
$ act push --var REGISTRY_USER=ci -s REGISTRY_PASSWORD=ci-pass >/dev/null 2>&1
$ docker container ls -a --filter name=buildx --format '{{.Names}}' | wc -l
0
```

None before, none after, and one in between — which matters on a self-hosted runner, where a builder left behind would hold its cache and its disk until something removed it.

The `call` input turns the same step into a check that publishes nothing. With a Dockerfile that has `FROM alpine:3.22 as build` and `ENV GREETING hello` in it:

```console runnable
$ act push -j lint
[check/lint]   | Check complete, 2 warnings have been found!
[check/lint]   | WARNING: FromAsCasing - https://docs.docker.com/go/dockerfile/rule/from-as-casing/
[check/lint]   | WARNING: LegacyKeyValueFormat - https://docs.docker.com/go/dockerfile/rule/legacy-key-value-format/
[check/lint]     ::error::Check complete, 2 warnings have been found!
$ echo $?
1
```

`call: check` fails the job on a warning, which `--call check` on the command line does not — there, `--check` is the flag that makes warnings fatal. The `::error::` is what puts the message on the run's summary page.

```command
id: act-secret
question: Run the push workflows with act, with the variable `REGISTRY_USER` set to `ci` and the secret `REGISTRY_PASSWORD` set to `ci-pass`.
accept:
  - act push --var REGISTRY_USER=ci -s REGISTRY_PASSWORD=ci-pass
  - act push -s REGISTRY_PASSWORD=ci-pass --var REGISTRY_USER=ci
  - act push --var REGISTRY_USER=ci --secret REGISTRY_PASSWORD=ci-pass
  - act push --secret REGISTRY_PASSWORD=ci-pass --var REGISTRY_USER=ci
pattern: '^act push ((--var REGISTRY_USER=ci) (-s|--secret) REGISTRY_PASSWORD=ci-pass|(-s|--secret) REGISTRY_PASSWORD=ci-pass (--var REGISTRY_USER=ci))$'
```

```mistakes
- **Building from the Git context after changing files.** The build never sees them. Check out and use `context: .`.
- **Logging in and pushing for pull requests.** Secrets are not there for forks, and a pull request should not publish. Guard both with `github.event_name != 'pull_request'`.
- **Putting a password in a secret.** Use an access token that can only push, and revoke it on its own.
- **Forgetting `permissions: packages: write` for GHCR.** The push is denied with the default read-only token.
- **Trusting `@v7` for code that sees your secrets.** Pin to a commit SHA and let Dependabot or Renovate update it.
```

## Practice

```exercise
id: release-workflow
title: A release workflow with Docker's actions
prompt: |
  The button below starts a registry on `localhost:5000` that needs a login, user `ci` and password `ci-pass`, and creates `~/lab/ci/app`, a Git repository with a Dockerfile.

  Write `.github/workflows/release.yml` with one job, `docker`, that runs on `ubuntu-latest` for pushes to `main` and for pull requests, and:

  - signs in to `localhost:5000` with the variable `REGISTRY_USER` and the secret `REGISTRY_PASSWORD`, only for pushes
  - sets up Buildx with a builder that can reach the registry on `localhost`
  - builds the working directory and tags it `localhost:5000/lab/app:<commit SHA>`, pushing only for pushes

  The checker empties the registry and runs `actionlint`, then `act pull_request` and `act push --var REGISTRY_USER=ci -s REGISTRY_PASSWORD=ci-pass` in the folder, which leave their output in `/tmp/act-pr.log` and `/tmp/act-push.log`.
file: /home/learner/lab/ci/app/.github/workflows/release.yml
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
  - name: It uses build-push-action
    match: 'docker/build-push-action@'
  - name: It signs in with login-action
    match: 'docker/login-action@'
setup: |
  @include shared/app.sh
before: |
  # an empty registry, so the pull request's run has nothing to leave behind
  docker rm -f -v registry >/dev/null 2>&1
  @include shared/app.sh
  docker logout localhost:5000 >/dev/null 2>&1
  act pull_request > /tmp/act-pr.log 2>&1; echo $? > /tmp/act-pr.exit
  curl -s -u ci:ci-pass localhost:5000/v2/_catalog | jq -r '.repositories | length' > /tmp/act-pr.repos
  act push --var REGISTRY_USER=ci -s REGISTRY_PASSWORD=ci-pass > /tmp/act-push.log 2>&1; echo $? > /tmp/act-push.exit
checks:
  - name: actionlint finds nothing
    run: cd /home/learner/lab/ci/app && actionlint && echo clean
    expect: clean
  - name: act pull_request succeeds
    run: |
      c=$(cat /tmp/act-pr.exit); echo "$c"
      [ "$c" = 0 ] || grep -aE 'Job failed|::error|❌|Error: ' /tmp/act-pr.log | tail -4
    expect: "0"
  - name: A pull request builds and pushes nothing
    run: grep -q "docker buildx build" /tmp/act-pr.log && cat /tmp/act-pr.repos
    expect: "0"
  - name: act push succeeds
    run: |
      c=$(cat /tmp/act-push.exit); echo "$c"
      [ "$c" = 0 ] || grep -aE 'Job failed|::error|❌|Error: ' /tmp/act-push.log | tail -4
    expect: "0"
  - name: The registry has localhost:5000/lab/app tagged with the commit SHA
    run: curl -s -u ci:ci-pass localhost:5000/v2/lab/app/tags/list | jq -r '.tags // [] | .[]' | grep -cx "$(git -C /home/learner/lab/ci/app rev-parse HEAD)"
    expect: "1"
  - name: The digest the action returned is the one in the registry
    run: 'd=$(curl -sI -u ci:ci-pass -H "Accept: application/vnd.oci.image.index.v1+json" localhost:5000/v2/lab/app/manifests/$(git -C /home/learner/lab/ci/app rev-parse HEAD) | tr -d "\r" | awk "tolower(\$1)==\"docker-content-digest:\"{print \$2}") && grep -q "set-output:: digest=$d" /tmp/act-push.log && echo same digest'
    expect: same digest
solution: |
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

        - name: Log in to the registry
          if: github.event_name != 'pull_request'
          uses: docker/login-action@v4
          with:
            registry: localhost:5000
            username: ${{ vars.REGISTRY_USER }}
            password: ${{ secrets.REGISTRY_PASSWORD }}

        - name: Set up Docker Buildx
          uses: docker/setup-buildx-action@v4
          with:
            driver-opts: network=host

        - name: Build and push
          uses: docker/build-push-action@v7
          with:
            context: .
            push: ${{ github.event_name != 'pull_request' }}
            tags: localhost:5000/lab/app:${{ github.sha }}
```
