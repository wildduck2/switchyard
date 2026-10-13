---
id: pipeline-anatomy
title: Anatomy of an image pipeline
summary: "A pipeline turns a commit into a running image in stages that fail as early and as cheaply as they can. Learn the six stages of an image pipeline and why the image you test must be the image you ship, how a GitHub Actions workflow lays them out as jobs and steps, how the digest travels from the build job to the deploy job, and how to check a workflow with actionlint and run it on your own machine with act."
minutes: 22
objectives:
  - Put lint, build, test, scan, push and deploy in order, and say what each one stops
  - Build one image, and deploy the digest you tested instead of a tag or a rebuild
  - Read a workflow's triggers, jobs, steps, needs, outputs and permissions
  - Check a workflow with actionlint and run it locally with act
sources:
  - title: Continuous integration with Docker
    url: https://docs.docker.com/build/ci/
  - title: Docker Build GitHub Actions
    url: https://docs.docker.com/build/ci/github-actions/
  - title: Test before push with GitHub Actions
    url: https://docs.docker.com/build/ci/github-actions/test-before-push/
  - title: Build checks
    url: https://docs.docker.com/build/checks/
resources:
  - title: "Workflow syntax for GitHub Actions"
    url: https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax
    kind: reference
    note: "Every key of a workflow file: on, permissions, env, jobs, needs, outputs, if and steps."
  - title: "Passing information between jobs"
    url: https://docs.github.com/en/actions/how-tos/write-workflows/choose-what-workflows-do/pass-job-outputs
    kind: guide
    note: "Step outputs through GITHUB_OUTPUT, job outputs, and needs.<job>.outputs."
  - title: "act user guide"
    url: https://nektosact.com/
    kind: tool
    note: "Running GitHub Actions workflows locally: events, jobs, variables, secrets and runners."
  - title: "actionlint"
    url: https://github.com/rhysd/actionlint
    kind: tool
    note: "The static checker for workflow files, with the list of everything it checks."
---

## From a commit to a running digest

Every change to an image goes through the same stages, in the same order:

| Stage | In the sandbox | Stops |
| --- | --- | --- |
| **lint** | `docker build --check .` | a Dockerfile mistake, in seconds, before anything is built |
| **build** | `docker build -t localhost:5000/lab/web:sha-1a2b3c4 .` | code that does not build |
| **test** | run that image and talk to it | an image that builds but does not work |
| **scan** | `trivy image --exit-code 1 --ignore-unfixed …` | known vulnerabilities that have a fix |
| **push** | `docker push localhost:5000/lab/web:sha-1a2b3c4` | nothing: it publishes, and returns the digest |
| **deploy** | `docker run … localhost:5000/lab/web@sha256:…` | nothing: it runs exactly what was tested |

The order is the point. The cheap stages come first, so a typo costs seconds instead of a build. Nothing leaves the pipeline until it has passed lint, test and scan, so a broken or vulnerable image never reaches the registry, where somebody could pull it.

```diagram image-pipeline
```

Two rules hold the stages together:

- **Build once.** The test stage tests one image, and every later stage uses that same image. A deploy job that runs `docker build` again gets a different image: the base image's tag may have moved since, and so may every package the Dockerfile installs.
- **Deploy the digest.** A tag can be moved by the next push, so the deploy stage runs the image by the digest push returned. The digest names exactly the bytes that were tested.

A pull request runs lint, build, test and scan, and stops. It checks the change without publishing anything; code from a fork should never be able to push to your registry.

```quiz
id: scan-before-push
question: "Why does the scan stage come before push, and not after it?"
options:
  - "Trivy can only scan images in the local image store"
  - text: "So an image with fixable vulnerabilities never reaches the registry, where people and deployments could pull it"
    correct: true
  - "Pushing is slower than scanning"
  - "A registry refuses images that have not been scanned"
explain: "Trivy scans images in registries too. The order matters because push publishes: once an image is in the registry, anything that can pull it may run it."
```

## A workflow is jobs and steps

On GitHub Actions, a pipeline is a YAML file in `.github/workflows/`. This one runs the six stages for a small web server:

```yaml title=".github/workflows/ci.yml"
name: ci

on:
  push:
    branches: [main]
  pull_request:

permissions:
  contents: read

env:
  IMAGE: localhost:5000/lab/web

jobs:
  lint:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - run: docker build --check .

  build:
    needs: lint
    runs-on: ubuntu-latest
    outputs:
      digest: ${{ steps.push.outputs.digest }}
    steps:
      - uses: actions/checkout@v7
      - name: Build
        run: docker build -t "$IMAGE:sha-${GITHUB_SHA::7}" .
      - name: Test
        run: |
          docker run -d --name test -p 8081:8080 "$IMAGE:sha-${GITHUB_SHA::7}"
          curl -fsS --retry 5 --retry-all-errors --retry-connrefused localhost:8081 | grep "hello from ci"
      - name: Remove the test container
        if: always()
        run: docker rm -f test
      - name: Scan
        run: trivy image --quiet --exit-code 1 --severity HIGH,CRITICAL --ignore-unfixed "$IMAGE:sha-${GITHUB_SHA::7}"
      - name: Push
        id: push
        if: github.event_name == 'push'
        run: |
          docker push --quiet "$IMAGE:sha-${GITHUB_SHA::7}"
          echo "digest=$(docker image inspect --format '{{.Id}}' "$IMAGE:sha-${GITHUB_SHA::7}")" >> "$GITHUB_OUTPUT"

  deploy:
    needs: build
    if: github.event_name == 'push'
    runs-on: ubuntu-latest
    steps:
      - run: |
          docker rm -f web
          docker run -d --name web -p 8080:8080 "$IMAGE@${{ needs.build.outputs.digest }}"
```

| Key | Means |
| --- | --- |
| `on` | the events that start the workflow: here a push to `main`, and any pull request |
| `permissions` | what the job's `GITHUB_TOKEN` may do; `contents: read` is enough to check out code |
| `env` | variables every step sees, like `$IMAGE` |
| `jobs` | units that run on their own runner, in parallel unless `needs` orders them |
| `runs-on` | the kind of runner; `ubuntu-latest` has Docker, Buildx and Compose installed |
| `steps` | commands in order: `uses` runs an action, `run` a shell script with `bash -e` |
| `needs` | the jobs that must succeed first; a failed lint job means no build job at all |
| `if` | a condition; `github.event_name == 'push'` skips the step or job for pull requests |

`${{ … }}` is an **expression**, which GitHub fills in before the step runs. `$IMAGE` and `$GITHUB_SHA` are plain environment variables, which the shell expands; `${GITHUB_SHA::7}` is the commit's first seven characters.

### Why the test step needs three retry options

`docker run -d` returns when the container has been **created and started**, not when the program
inside it is listening. The published port is already in place by then, so the first request does
not bounce off a closed port - something accepts the TCP connection and then drops it, because
nothing is reading on the other side yet. curl reports that as error 56, not as a refusal:

```text
[ci/build]   | 37532ab7d06bb329066e1e66cf5a68e1656c4e6e42174f660e39dc52de33ed25
[ci/build]   | curl: (56) Recv failure: Connection reset by peer
[ci/build]   ❌  Failure - Main Test [93.345042ms]
[ci/build] exit status 1
```

93 milliseconds: the request went out before the server had bound its socket. This is the ordinary
shape of a flaky pipeline - it passes on a quiet machine and fails on a busy one, which is the
worst way for a test to fail.

The three options each do one job, and `curl --help all` describes them in one line apiece:

| Option | What curl says it does |
| --- | --- |
| `--retry <num>` | "Retry request if transient problems occur" |
| `--retry-connrefused` | "Retry on connection refused (with --retry)" |
| `--retry-all-errors` | "Retry all errors (with --retry)" |
| `--retry-delay <seconds>` | "Wait time between retries" |
| `--retry-max-time <seconds>` | "Retry only within this period" |

The last two bound the waiting. Without `--retry-max-time` a retry loop in a pipeline can wait far longer than the test it is guarding, which turns a fast failure into a slow one.

`--retry` on its own treats timeouts and some 5xx replies as transient, and a reset is neither.
`--retry-connrefused` adds exactly one more condition, a refused connection - which is the error
you get when **no** port is published yet, not the one above. So a pipeline that publishes a port
and then curls it needs `--retry-all-errors`: it is the only one of the three that covers a
connection the kernel accepted and the server then reset.

A readiness check in the image is better still - `HEALTHCHECK` plus `docker run --wait`, or a
`healthcheck` in Compose with `depends_on: condition: service_healthy` - because then the wait is
part of the image rather than a flag the next person may drop.

## Handing the digest on

Each job starts on a fresh runner, so the deploy job cannot see the build job's images or files. It gets the digest through **outputs**:

1. The push step writes `digest=sha256:…` to the file named by `$GITHUB_OUTPUT`. That makes it the step output `steps.push.outputs.digest`; the step needs an `id` for this.
2. The build job lists it under `outputs`, which makes it a job output.
3. The deploy job reads it as `needs.build.outputs.digest`, which only works for jobs it `needs`.

In Docker 29's containerd image store, an image's ID is the digest of its index, and `docker push` keeps it. So `docker image inspect --format '{{.Id}}'` after the push gives the digest the registry now has. That is the hinge the whole pipeline turns on, so it is worth checking rather than believing:

```console runnable
$ docker info -f '{{.DriverStatus}}'
[[driver-type io.containerd.snapshotter.v1]]
$ docker push -q localhost:5000/lab/anat:1
localhost:5000/lab/anat:1
$ docker image inspect --format '{{.Id}}' localhost:5000/lab/anat:1
sha256:3292559b9059f105e7cd5a58eb61b88b470b23608741fb25ed09f7dcc827e577
$ curl -sI -u ci:ci-pass -H 'Accept: application/vnd.oci.image.index.v1+json' localhost:5000/v2/lab/anat/manifests/1 | tr -d '\r' | grep -i docker-content-digest
docker-content-digest: sha256:3292559b9059f105e7cd5a58eb61b88b470b23608741fb25ed09f7dcc827e577
```

The same string on both sides. The first command is the precondition: `io.containerd.snapshotter.v1` is the containerd store, and this identity is a property of it. On the old graph driver an image ID was the digest of its *config*, which is not what the registry addresses, so the same `inspect` there gives you a digest the registry has never heard of.

The deploy job then runs `localhost:5000/lab/web@sha256:…`, the same bytes the test step ran. Through a three-job workflow it looks like this:

```console runnable
$ act push
[ci/build]     ::set-output:: digest=sha256:c1a58909b1af65a8ac2662cebf1cacc1539b68798c64da478ff41879f9e6f536
[ci/build]   Job succeeded
[ci/deploy]   | deploying sha256:c1a58909b1af65a8ac2662cebf1cacc1539b68798c64da478ff41879f9e6f536
[ci/deploy]   | anat
[ci/deploy]   Job succeeded
```

One digest, set in one job and read in the next, with the container's own output under it.

```quiz
id: outputs-chain
question: "The deploy job's `run:` uses `${{ needs.build.outputs.digest }}`, and it comes out empty. The push step writes `digest=…` to `$GITHUB_OUTPUT`. What is most likely missing?"
options:
  - "`permissions: packages: write` on the deploy job"
  - text: "The push step's `id: push`, or the build job's `outputs:` entry that maps `steps.push.outputs.digest`"
    correct: true
  - "`needs: build` on the push step"
  - "An `env:` entry for the digest on the workflow"
explain: "A step output needs a step `id`, and a job output needs an `outputs:` entry in the job. An expression that names something missing is empty, not an error, which is one reason to run actionlint."
```

Worth seeing what "empty, not an error" costs. Take the workflow above and delete one line, the push step's `id: push`:

```console runnable
$ actionlint
.github/workflows/ci.yml:11:19: property "push" is not defined in object type {} [expression]
   |
11 |       digest: ${{ steps.push.outputs.digest }}
   |                   ^~~~~~~~~~~~~~~~~~~~~~~~~
$ echo $?
1
$ act push
[ci/deploy]   | deploying
[ci/deploy]   | docker: invalid reference format
[ci/deploy]   Job failed
```

`deploying` with nothing after it, and the deploy failing on `invalid reference format` rather than on anything that mentions outputs. The build job succeeded and pushed, so the registry has a new image that nothing deployed. This one happens to break loudly because an empty digest is not a valid reference; an empty value used as a tag, an environment variable or a `--filter` would not, and the job would go green having done the wrong thing.

## Checking a workflow with actionlint

A mistake in a workflow usually shows up only after a push, as a failed or silently skipped run. **actionlint** reads workflow files and reports mistakes before that: unknown keys, `needs` that name no job, expressions that refer to steps or outputs that do not exist, type errors, and shell mistakes in `run:` scripts, which it checks with ShellCheck when that is installed.

With `needs: biuld` typed in the deploy job:

```console runnable
$ actionlint
.github/workflows/ci.yml:46:3: job "deploy" needs job "biuld" which does not exist in this workflow [job-needs]
   |
46 |   deploy:
   |   ^~~~~~~
.github/workflows/ci.yml:51:81: property "build" is not defined in object type {} [expression]
$ echo $?
1
```

Each finding is `file:line:column: message [rule]`, and the rule name in brackets is what you search the actionlint docs for:

- `[job-needs]` points at the `deploy:` job, whose `needs` names a job that does not exist.
- `[expression]` is a consequence of the same typo: the deploy job reads `${{ needs.build.outputs.digest }}`, and since it does not need `build`, the object `needs` has no property `build`. On GitHub this expression would be an **empty string**, not an error, and the deploy would have run `docker run` with no digest.

With no arguments it checks every file in `.github/workflows` and exits with status 1 when it finds anything, so it can be the first step of the lint job.

## Running it here with act

GitHub runs the workflow when you push. **act** runs it on your machine instead: it reads `.github/workflows`, works out which jobs an event starts, and runs their steps. The sandbox has act 0.2.89 and a `~/.actrc` that sets it up for the node:

- `-P ubuntu-latest=-self-hosted` runs every `ubuntu-latest` job on the node itself, the way a self-hosted runner would, instead of in a runner image of several gigabytes.
- Docker's actions come from copies of pinned releases in `/opt/actions`, instead of being cloned from GitHub.
- `actions/checkout` copies your working tree, including changes you have not committed.

```console runnable
$ act -l
Stage  Job ID  Job name  Workflow name  Workflow file  Events
0      lint    lint      ci             ci.yml         push,pull_request
1      build   build     ci             ci.yml         push,pull_request
2      deploy  deploy    ci             ci.yml         push,pull_request
```

`-l` lists what an event would run without running it. **Stage** is the order that `needs` gives: `build` needs `lint`, so it is in stage 1, and `deploy` needs `build`, so it is in stage 2. Jobs in one stage run at the same time.

```console runnable
$ act push
[ci/lint] ⭐ Run Set up job
[ci/lint]   ✅  Success - Set up job
[ci/lint] ⭐ Run Main actions/checkout@v7
[ci/lint]   ✅  Success - Main actions/checkout@v7 [15.903125ms]
[ci/lint] ⭐ Run Main docker build --check .
[ci/lint]   ✅  Success - Main docker build --check . [919.973875ms]
[ci/lint] ⭐ Run Complete job
[ci/lint]   ✅  Success - Complete job
[ci/lint] 🏁  Job succeeded
[ci/build] ⭐ Run Set up job
…
[ci/build] ⭐ Run Main Push
[ci/build]   ✅  Success - Main Push [201.863958ms]
[ci/build]   ⚙  ::set-output:: digest=sha256:7404b8d72e5ddfa252f25eb0f0ccfb6e4853baf0864cf9f243ba755cd24b9747
[ci/build] ⭐ Run Complete job
[ci/build]   ✅  Success - Complete job
[ci/build] 🏁  Job succeeded
[ci/deploy] ⭐ Run Set up job
[ci/deploy]   ✅  Success - Set up job
[ci/deploy] ⭐ Run Main docker rm -f web
[ci/deploy]   | web
[ci/deploy]   | dd4e92ce420dd922adf116e35a4c1425e2d7ce3f234ccc0d844d36ec774d32a0
[ci/deploy]   ✅  Success - Main docker rm -f web
[ci/deploy] ⭐ Run Complete job
[ci/deploy] Cleaning up container for job deploy
[ci/deploy]   ✅  Success - Complete job
[ci/deploy] 🏁  Job succeeded
```

How to read it:

- Every line starts with `[workflow/job]`.
- `⭐ Run` starts a step, and `✅ Success` or `❌ Failure` ends it, with the time it took. A step without a `name:` is shown by its command, like `docker rm -f web`.
- `Set up job` and `Complete job` are act's own steps around yours.
- Lines with `|` are what the step printed: here `docker rm -f web` printed `web`, and `docker run -d` printed the new container's ID.
- `⚙ ::set-output::` shows a step output being set, here the digest the push step wrote to `$GITHUB_OUTPUT`.
- `🏁 Job succeeded` or `Job failed` ends each job, and act exits with status 1 if any job failed.

`act push` sends a push event for the current branch and commit; `act pull_request` a pull request, which here skips the push step and the deploy job. `-j build` runs one job alone, without the jobs it needs, and `-l` lists the jobs an event would start, in stages. Variables and secrets come from `--var NAME=value` and `-s NAME=value`.

act is not GitHub: jobs share the node, there is no `GITHUB_TOKEN` unless you pass one, and the services GitHub runs for artifacts and caches are missing. It is for trying a workflow quickly; the real run is still the one on GitHub.

```command
id: act-list-pr
question: List the jobs that a pull request would start, without running them.
accept:
  - act pull_request -l
  - act -l pull_request
  - act pull_request --list
  - act --list pull_request
pattern: '^act (pull_request (-l|--list)|(-l|--list) pull_request)$'
```

```quiz
id: rebuild-deploy
question: "A workflow's test job builds and tests `app:test`. Its deploy job, on another runner, runs `docker build -t app:prod .` and deploys `app:prod`. What is wrong?"
options:
  - "Nothing: the Dockerfile and the commit are the same"
  - text: "The deployed image was never tested: a rebuild can pick up a moved base image tag or newer packages"
    correct: true
  - "The deploy job needs `needs: test`, and then it would reuse the image"
  - "`app:prod` should be tagged `latest`"
explain: "A rebuild resolves `FROM` and every download again. Build once, push, and deploy the pushed digest."
```

```mistakes
- **Deploying a tag.** The next push moves it. Deploy `repo@sha256:…`, the digest push returned.
- **Rebuilding in the deploy job.** The result was never tested. Pass the digest on through job outputs.
- **Pushing from pull requests.** A pull request only checks; guard push steps and deploy jobs with `if: github.event_name == 'push'`.
- **Leaving out `id:` on a step whose output a job uses.** The expression is empty, not an error. actionlint catches it.
- **Scanning after pushing.** The vulnerable image is already published. Scan before push.
```

## Practice

```exercise
id: deploy-the-digest
title: Deploy what was tested
prompt: |
  `~/lab/ci/web` holds a web server and a workflow that lints, builds, tests, scans and pushes it, but deploys nothing. The button below also starts a registry on `localhost:5000`.

  Finish `.github/workflows/ci.yml`:

  - the `build` job has an output `digest`, which the `push` step sets to the digest of the image it pushed
  - a `deploy` job runs after `build`, only for pushes, and replaces the container `web` with one that runs `localhost:5000/lab/web@<digest>` and publishes port `8080`

  The checker runs `actionlint`, then `act pull_request` and `act push` in the folder, which leave their output in `/tmp/act-pr.log` and `/tmp/act-push.log`.
file: /home/learner/lab/ci/web/.github/workflows/ci.yml
lang: yaml
starter: |
  name: ci

  on:
    push:
      branches: [main]
    pull_request:

  permissions:
    contents: read

  env:
    IMAGE: localhost:5000/lab/web

  jobs:
    lint:
      runs-on: ubuntu-latest
      steps:
        - uses: actions/checkout@v7
        - run: docker build --check .

    build:
      needs: lint
      runs-on: ubuntu-latest
      steps:
        - uses: actions/checkout@v7
        - name: Build
          run: docker build -t "$IMAGE:sha-${GITHUB_SHA::7}" .
        - name: Test
          run: |
            docker run -d --name test -p 8081:8080 "$IMAGE:sha-${GITHUB_SHA::7}"
            curl -fsS --retry 5 --retry-all-errors --retry-connrefused localhost:8081 | grep "hello from ci"
        - name: Remove the test container
          if: always()
          run: docker rm -f test
        - name: Scan
          run: trivy image --quiet --exit-code 1 --severity HIGH,CRITICAL --ignore-unfixed "$IMAGE:sha-${GITHUB_SHA::7}"
        - name: Push
          if: github.event_name == 'push'
          run: docker push --quiet "$IMAGE:sha-${GITHUB_SHA::7}"
lint:
  - name: The build job has outputs
    match: '\n    outputs:'
  - name: There is a deploy job
    match: '\n  deploy:'
setup: |
  @include shared/web.sh
before: |
  @include shared/web.sh
  docker rm -f web test >/dev/null 2>&1
  # a pull request first, which must deploy nothing, then a push
  act pull_request > /tmp/act-pr.log 2>&1; echo $? > /tmp/act-pr.exit
  docker ps -aq -f name=^web$ | wc -l > /tmp/act-pr.web
  act push > /tmp/act-push.log 2>&1; true
checks:
  - name: actionlint finds nothing
    run: cd /home/learner/lab/ci/web && actionlint && echo clean
    expect: clean
  - name: act pull_request succeeds
    run: |
      c=$(cat /tmp/act-pr.exit); echo "$c"
      # the failing step with the lines around it, not four matches from the end of the log:
      # run 3 reported "Failure - Main Test" and nothing about why the step died
      [ "$c" = 0 ] || { grep -a -B2 -A10 'Failure - Main' /tmp/act-pr.log | head -30; \
        grep -aE '::error|Error:|Conflict|already (in use|allocated)|No such' /tmp/act-pr.log | head -10; }
    expect: "0"
  - name: A pull request deploys nothing
    run: cat /tmp/act-pr.web
    expect: "0"
  - name: act push runs all three jobs
    run: grep -c "Job succeeded" /tmp/act-push.log
    expect: "3"
  - name: web runs the pushed image, by digest
    run: 'd=$(curl -sI -H "Accept: application/vnd.oci.image.index.v1+json" localhost:5000/v2/lab/web/manifests/sha-$(git -C /home/learner/lab/ci/web rev-parse --short=7 HEAD) | tr -d "\r" | awk "tolower(\$1)==\"docker-content-digest:\"{print \$2}") && [ "$(docker inspect web --format "{{.Config.Image}}")" = "localhost:5000/lab/web@$d" ] && echo "by digest"'
    expect: by digest
  - name: It answers on port 8080
    run: curl -fsS --retry 5 --retry-all-errors --retry-connrefused localhost:8080
    expect: <h1>hello from ci</h1>
solution: |
  name: ci

  on:
    push:
      branches: [main]
    pull_request:

  permissions:
    contents: read

  env:
    IMAGE: localhost:5000/lab/web

  jobs:
    lint:
      runs-on: ubuntu-latest
      steps:
        - uses: actions/checkout@v7
        - run: docker build --check .

    build:
      needs: lint
      runs-on: ubuntu-latest
      outputs:
        digest: ${{ steps.push.outputs.digest }}
      steps:
        - uses: actions/checkout@v7
        - name: Build
          run: docker build -t "$IMAGE:sha-${GITHUB_SHA::7}" .
        - name: Test
          run: |
            docker run -d --name test -p 8081:8080 "$IMAGE:sha-${GITHUB_SHA::7}"
            curl -fsS --retry 5 --retry-all-errors --retry-connrefused localhost:8081 | grep "hello from ci"
        - name: Remove the test container
          if: always()
          run: docker rm -f test
        - name: Scan
          run: trivy image --quiet --exit-code 1 --severity HIGH,CRITICAL --ignore-unfixed "$IMAGE:sha-${GITHUB_SHA::7}"
        - name: Push
          id: push
          if: github.event_name == 'push'
          run: |
            docker push --quiet "$IMAGE:sha-${GITHUB_SHA::7}"
            echo "digest=$(docker image inspect --format '{{.Id}}' "$IMAGE:sha-${GITHUB_SHA::7}")" >> "$GITHUB_OUTPUT"

    deploy:
      needs: build
      if: github.event_name == 'push'
      runs-on: ubuntu-latest
      steps:
        - run: |
            docker rm -f web
            docker run -d --name web -p 8080:8080 "$IMAGE@${{ needs.build.outputs.digest }}"
```
