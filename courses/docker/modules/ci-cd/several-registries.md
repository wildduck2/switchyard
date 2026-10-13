---
id: several-registries
title: Several registries in one workflow
summary: "Three pages of Docker's GitHub Actions docs deal with more than one registry: pushing one build to two registries, copying an image from one registry to another, and updating a Docker Hub repository's description. This lesson runs all three with act against registries that need a login, and reads what happens underneath: BuildKit fetching credentials per registry, login-action's post step logging out, `imagetools create` copying through the runner and wrapping single manifests in an index, signatures left behind on registries without the referrers API, `registry-auth` and `scope` in login-action, how Buildx picks a scoped login, and the two Docker Hub endpoints and the URL-completion trap in dockerhub-description."
minutes: 40
objectives:
  - Push one build to two registries by logging in to both and listing every tag
  - Copy a pushed image to another registry with `docker buildx imagetools create`, and know what it copies and what it leaves behind
  - Log in to several registries in one step with `registry-auth`, and give one repository its own credentials with `scope`
  - Update a Docker Hub repository's description from the README with dockerhub-description, and know which inputs to leave out
sources:
  - title: "GitHub Actions: push to multiple registries"
    url: https://docs.docker.com/build/ci/github-actions/push-multi-registries/
  - title: "GitHub Actions: copy image between registries"
    url: https://docs.docker.com/build/ci/github-actions/copy-image-registries/
  - title: "GitHub Actions: update Docker Hub description"
    url: https://docs.docker.com/build/ci/github-actions/update-dockerhub-desc/
  - title: "docker buildx imagetools create"
    url: https://docs.docker.com/reference/cli/docker/buildx/imagetools/create/
resources:
  - title: "docker/login-action"
    url: https://github.com/docker/login-action
    kind: tool
    note: "The `registry-auth`, `scope`, `ecr` and `logout` inputs, and the registry-specific examples."
  - title: "peter-evans/dockerhub-description"
    url: https://github.com/peter-evans/dockerhub-description
    kind: tool
    note: "The third-party action the docs use for Docker Hub descriptions."
  - title: "Docker Hub API reference"
    url: https://docs.docker.com/reference/api/hub/latest/
    kind: reference
    note: "`POST /v2/auth/token`, and `/v2/users/login` marked deprecated."
  - title: "OCI distribution spec: listing referrers"
    url: https://github.com/opencontainers/distribution-spec/blob/main/spec.md#listing-referrers
    kind: spec
    note: "The referrers API and the `sha256-<digest>` tag schema for registries without it."
  - title: "Distribution token authentication"
    url: https://distribution.github.io/distribution/spec/auth/token/
    kind: spec
    note: "How a registry sends a client to a token server, and what a scope is."
---

## Three pages, one theme

Docker's GitHub Actions docs have three short pages that go beyond one registry:

| Page | What it does | How |
| --- | --- | --- |
| Push to multiple registries | one build ends up in Docker Hub and GHCR | two login steps, then every tag in build-push-action's `tags` |
| Copy image between registries | the build is pushed once, then copied | `docker buildx imagetools create` in a `run` step |
| Update Docker Hub description | the repository page on Docker Hub shows the README | the third-party action `peter-evans/dockerhub-description` |

Each page is a single workflow with no explanation. This lesson runs each one with act in `~/lab/ci/multireg`, a Git repository on node1, against two registries that need a login:

- **`localhost:5000`** takes the user `ci` with the password `ci-pass`.
- **`localhost:5001`** takes the user `mirror` with the password `mirror-pass`.

Both are `registry:3` with htpasswd authentication, so an anonymous request gets `401`:

```console runnable
$ curl -s -o /dev/null -w "%{http_code}\n" localhost:5000/v2/
401
$ curl -s -o /dev/null -w "%{http_code}\n" localhost:5001/v2/
401
$ cat Dockerfile
FROM alpine:3.22
RUN echo "built for $(uname -m)" > /msg
CMD ["cat", "/msg"]
```

The Dockerfile writes the machine name that `RUN` sees, so an image built for two platforms says which one you started.

## Pushing to two registries

The docs' workflow (from the docs):

```yaml
name: ci

on:
  push:

jobs:
  docker:
    runs-on: ubuntu-latest
    steps:
      - name: Login to Docker Hub
        uses: docker/login-action@v4
        with:
          username: ${{ vars.DOCKERHUB_USERNAME }}
          password: ${{ secrets.DOCKERHUB_TOKEN }}

      - name: Login to GitHub Container Registry
        uses: docker/login-action@v4
        with:
          registry: ghcr.io
          username: ${{ github.repository_owner }}
          password: ${{ secrets.GITHUB_TOKEN }}

      - name: Set up QEMU
        uses: docker/setup-qemu-action@v4

      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@v4

      - name: Build and push
        uses: docker/build-push-action@v7
        with:
          platforms: linux/amd64,linux/arm64
          push: true
          tags: |
            user/app:latest
            user/app:1.0.0
            ghcr.io/user/app:latest
            ghcr.io/user/app:1.0.0
```

Step by step:

- **The first login** has no `registry`, so login-action logs in to Docker Hub (the source uses `docker.io` when `registry` is empty). `vars.DOCKERHUB_USERNAME` is a repository variable and `secrets.DOCKERHUB_TOKEN` a secret; the token should be a personal access token, not the account password.
- **The second login** goes to GHCR. `github.repository_owner` is the user or organisation that owns the repository, and `secrets.GITHUB_TOKEN` is the token GitHub creates for each job. To push packages it needs `packages: write` in the workflow's `permissions`; the page leaves that out.
- **Set up QEMU** registers emulators, so the runner can execute `RUN` steps for other CPUs. Its `action.yml` (from the source) runs the image in its `image` input, `docker.io/tonistiigi/binfmt:latest` by default, for the `platforms` input, `all` by default; `reset: true` removes existing emulators first, and `cache-image: true` (the default) keeps the binfmt image in the GitHub Actions cache. The `platforms` output lists what is available afterwards.
- **Set up Docker Buildx** creates a docker-container builder, as in the earlier lessons.
- **Build and push** builds for two platforms and pushes to four tags in two registries. The docs' example has no checkout and no `context`, so it builds the Git context (the pushed commit), as in the earlier lessons.

Here the workflow gets `actions/checkout` and `context: .`, the two logins point at `localhost:5000` and `localhost:5001`, and the builder gets `driver-opts: network=host` so it can reach them. There is no QEMU step:

```console runnable
$ docker buildx inspect default | grep -i platforms
Platforms:        linux/arm64, linux/amd64, linux/amd64/v2, linux/riscv64, linux/ppc64le, linux/s390x, linux/386
$ docker run --rm --platform linux/amd64 alpine:3.22 uname -m
x86_64
```

node1 is an arm64 machine, but emulators for amd64 and others are already registered in the kernel it shares with Docker Desktop's VM, so the amd64 alpine runs and says `x86_64`. setup-qemu-action would register them again. Registering them changes the kernel that node1 shares with Docker Desktop's VM and every other node, so the sandbox never runs it. A hosted x86_64 GitHub runner has none registered, so there the step is what lets the arm64 half of the build run.

The lab's workflow is the docs' workflow with those changes:

```yaml
name: ci

on:
  push:

jobs:
  docker:
    runs-on: ubuntu-latest
    steps:
      - name: Checkout
        uses: actions/checkout@v7

      - name: Login to the first registry
        uses: docker/login-action@v4
        with:
          registry: localhost:5000
          username: ${{ vars.REGISTRY_USER }}
          password: ${{ secrets.REGISTRY_PASSWORD }}

      - name: Login to the second registry
        uses: docker/login-action@v4
        with:
          registry: localhost:5001
          username: ${{ vars.MIRROR_USER }}
          password: ${{ secrets.MIRROR_PASSWORD }}

      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@v4
        with:
          driver-opts: network=host

      - name: Build and push
        uses: docker/build-push-action@v7
        with:
          context: .
          platforms: linux/amd64,linux/arm64
          push: true
          tags: |
            localhost:5000/lab/app:latest
            localhost:5000/lab/app:1.0.0
            localhost:5001/lab/app:latest
            localhost:5001/lab/app:1.0.0

      - name: Show the logins
        run: jq '.auths | keys' ~/.docker/config.json
```

act takes repository variables with `--var` and secrets with `-s`:

```console runnable
$ act push --var REGISTRY_USER=ci -s REGISTRY_PASSWORD=ci-pass --var MIRROR_USER=mirror -s MIRROR_PASSWORD=mirror-pass > ../push.log 2>&1; echo "exit $?"
exit 0
$ grep -E "Run (Main|Post)|Logging into|Login Succeeded|Logout from|Job " ../push.log
[ci/docker] ⭐ Run Main Checkout
[ci/docker] ⭐ Run Main Login to the first registry
[ci/docker]   | Logging into localhost:5000...
[ci/docker]   | Login Succeeded!
[ci/docker] ⭐ Run Main Login to the second registry
[ci/docker]   | Logging into localhost:5001...
[ci/docker]   | Login Succeeded!
[ci/docker] ⭐ Run Main Set up Docker Buildx
[ci/docker] ⭐ Run Main Build and push
[ci/docker] ⭐ Run Main Show the logins
[ci/docker] ⭐ Run Post Build and push
[ci/docker] ⭐ Run Post Set up Docker Buildx
[ci/docker] ⭐ Run Post Login to the second registry
[ci/docker]   ❓  ::group::Logout from localhost:5001
[ci/docker] ⭐ Run Post Login to the first registry
[ci/docker]   ❓  ::group::Logout from localhost:5000
[ci/docker] 🏁  Job succeeded
```

- **`Logging into localhost:5000...`** and **`Login Succeeded!`** are login-action's own lines. It runs `docker login --password-stdin --username <user> <registry>` (from the source), so the password never appears on a command line.
- **The `Run Post` steps** run after every main step, in reverse order: build-push-action, then setup-buildx-action (which removes its builder), then the two logins.
- **`::group::Logout from localhost:5001`** is login-action's post step. `logout` defaults to `true`, and the post step runs `docker logout` for each registry the main step logged in to. act prints the `::group::` workflow command with `❓`, because it does not render groups; on GitHub it is a foldable group in the log.

build-push-action ran one build, with every tag:

```console runnable
$ grep -o "docker buildx build .*" ../push.log
docker buildx build --iidfile /home/learner/.cache/act/d79c56bd0840779d/tmp/docker-actions-toolkit-BhmoNL/build-iidfile-1a5c10d2aa.txt --platform linux/amd64,linux/arm64 --attest type=provenance,mode=max,builder-id=https://github.com/lab/app/actions/runs/1/attempts/1 --tag localhost:5000/lab/app:latest --tag localhost:5000/lab/app:1.0.0 --tag localhost:5001/lab/app:latest --tag localhost:5001/lab/app:1.0.0 --metadata-file /home/learner/.cache/act/d79c56bd0840779d/tmp/docker-actions-toolkit-BhmoNL/build-metadata-866111bdf7.json --push .
```

The four `tags` lines became four `--tag` flags, `platforms` became `--platform linux/amd64,linux/arm64`, and `push: true` became `--push`. `--attest type=provenance,mode=max,…` is added by build-push-action on its own, as the earlier lessons showed.

BuildKit runs in the builder container, but the credentials are in the runner's `~/.docker/config.json`. It asks the client, `docker buildx build`, for them over the build session, once per registry:

```console runnable
$ grep -E "sharing credentials|pushing (layers|manifest)" ../push.log
[ci/docker]   | #10 [auth] sharing credentials for localhost:5000
[ci/docker]   | #9 pushing layers 0.1s done
[ci/docker]   | #9 pushing manifest for localhost:5000/lab/app:latest@sha256:bb0518eb7cba5402902fe12d3f9ef57658ef469fbe47c0e016e0d91ab5a15ddb 0.0s done
[ci/docker]   | #11 [auth] sharing credentials for localhost:5001
[ci/docker]   | #9 pushing layers done
[ci/docker]   | #9 pushing manifest for localhost:5000/lab/app:1.0.0@sha256:bb0518eb7cba5402902fe12d3f9ef57658ef469fbe47c0e016e0d91ab5a15ddb 0.0s done
[ci/docker]   | #9 pushing manifest for localhost:5001/lab/app:latest@sha256:bb0518eb7cba5402902fe12d3f9ef57658ef469fbe47c0e016e0d91ab5a15ddb 0.0s done
[ci/docker]   | #9 pushing manifest for localhost:5001/lab/app:1.0.0@sha256:bb0518eb7cba5402902fe12d3f9ef57658ef469fbe47c0e016e0d91ab5a15ddb
[ci/docker]   | #9 pushing manifest for localhost:5001/lab/app:1.0.0@sha256:bb0518eb7cba5402902fe12d3f9ef57658ef469fbe47c0e016e0d91ab5a15ddb 0.0s done
```

- **`[auth] sharing credentials for localhost:5000`** is BuildKit's vertex for fetching one registry's credentials. There is one for each registry, not one per tag.
- **`pushing layers`** appears once per registry: the layers are uploaded to each registry from the builder.
- **`pushing manifest for …@sha256:bb0518…`** appears once per tag, and every tag gets the same digest. It is one image index, pushed four times.

While the job runs, both logins are in `config.json`; after the job they are gone:

```console runnable
$ grep -A5 "Run Main Show the logins" ../push.log
[ci/docker] ⭐ Run Main Show the logins
[ci/docker]   | [
[ci/docker]   |   "localhost:5000",
[ci/docker]   |   "localhost:5001"
[ci/docker]   | ]
[ci/docker]   ✅  Success - Main Show the logins [4.277667ms]
$ jq ".auths | keys" ~/.docker/config.json
[]
```

act runs the job on node1 itself (`ubuntu-latest` is mapped to `-self-hosted`), so the job's `~/.docker/config.json` is node1's. On GitHub the runner is thrown away after the job; the logout matters on self-hosted runners, where the next job would find the credentials.

To read the registries now, log in again:

```console runnable
$ echo ci-pass | docker login -u ci --password-stdin localhost:5000

WARNING! Your credentials are stored unencrypted in '/home/learner/.docker/config.json'.
Configure a credential helper to remove this warning. See
https://docs.docker.com/go/credential-store/

Login Succeeded
$ echo mirror-pass | docker login -u mirror --password-stdin localhost:5001

WARNING! Your credentials are stored unencrypted in '/home/learner/.docker/config.json'.
Configure a credential helper to remove this warning. See
https://docs.docker.com/go/credential-store/

Login Succeeded
$ for ref in localhost:5000/lab/app:latest localhost:5000/lab/app:1.0.0 localhost:5001/lab/app:latest localhost:5001/lab/app:1.0.0; do echo "$ref"; docker buildx imagetools inspect "$ref" | grep "^Digest"; done
localhost:5000/lab/app:latest
Digest:    sha256:bb0518eb7cba5402902fe12d3f9ef57658ef469fbe47c0e016e0d91ab5a15ddb
localhost:5000/lab/app:1.0.0
Digest:    sha256:bb0518eb7cba5402902fe12d3f9ef57658ef469fbe47c0e016e0d91ab5a15ddb
localhost:5001/lab/app:latest
Digest:    sha256:bb0518eb7cba5402902fe12d3f9ef57658ef469fbe47c0e016e0d91ab5a15ddb
localhost:5001/lab/app:1.0.0
Digest:    sha256:bb0518eb7cba5402902fe12d3f9ef57658ef469fbe47c0e016e0d91ab5a15ddb
$ docker buildx imagetools inspect localhost:5001/lab/app:latest
Name:      localhost:5001/lab/app:latest
MediaType: application/vnd.oci.image.index.v1+json
Digest:    sha256:bb0518eb7cba5402902fe12d3f9ef57658ef469fbe47c0e016e0d91ab5a15ddb
           
Manifests: 
  Name:        localhost:5001/lab/app:latest@sha256:68875125e0832f5039034ff76924760b226fd028bd5defd1165c101a3c38035c
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    linux/amd64
               
  Name:        localhost:5001/lab/app:latest@sha256:894e5f132ef0321b5ec1a159f7b8fd03cf6ec4cc6ebbb7203bdb2cf488ed5b0c
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    linux/arm64
               
  Name:        localhost:5001/lab/app:latest@sha256:a407d68133037d040963e0566a6c0c7342a1a9eb1f76e427b7d4efcdebfe1f12
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    unknown/unknown
  Annotations: 
    vnd.docker.reference.type:   attestation-manifest
    vnd.docker.reference.digest: sha256:68875125e0832f5039034ff76924760b226fd028bd5defd1165c101a3c38035c
               
  Name:        localhost:5001/lab/app:latest@sha256:f032e4be163a4b2b3ee68eb38ae416dda0c3d93f40cf8e78526f44c5d63840ee
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    unknown/unknown
  Annotations: 
    vnd.docker.reference.type:   attestation-manifest
    vnd.docker.reference.digest: sha256:894e5f132ef0321b5ec1a159f7b8fd03cf6ec4cc6ebbb7203bdb2cf488ed5b0c
$ docker run --rm -q --platform linux/amd64 localhost:5001/lab/app:1.0.0
built for x86_64
$ docker run --rm -q --platform linux/arm64 localhost:5001/lab/app:1.0.0
built for aarch64
```

- **The four digests** are the same: both registries hold the same index.
- **`imagetools inspect`** shows the index's four entries: the amd64 and arm64 images, and one attestation manifest for each, `unknown/unknown` with `vnd.docker.reference.digest` naming the image it describes. Those hold the provenance that `--attest type=provenance,mode=max` asked for.
- **`docker run --platform`** picks one entry. The amd64 image runs under the registered emulator and says `x86_64`; the arm64 one runs natively and says `aarch64`.

```quiz
id: push-two-registries
question: "build-push-action pushes one multi-platform build to `localhost:5000/lab/app:1.0.0` and `localhost:5001/lab/app:1.0.0`. What does the log show?"
options:
  - text: "One `[auth] sharing credentials` step per registry, the layers pushed to each registry, and the same index digest for every tag"
    correct: true
  - "Two builds, one per registry, with different digests"
  - "One push to the first registry, which then replicates to the second"
  - "A credentials step per tag"
explain: "One build produces one index. BuildKit fetches the credentials of each registry from the client, uploads the layers to each, and pushes the same manifest under every tag."
```

## Copying instead of pushing twice

The second page pushes to Docker Hub only, then copies the result to GHCR (from the docs):

```yaml
      - name: Build and push
        uses: docker/build-push-action@v7
        with:
          platforms: linux/amd64,linux/arm64
          push: true
          tags: |
            user/app:latest
            user/app:1.0.0

      - name: Push image to GHCR
        run: |
          docker buildx imagetools create \
            --tag ghcr.io/user/app:latest \
            --tag ghcr.io/user/app:1.0.0 \
            user/app:latest
```

The rest of the workflow is the same as the first page's. `docker buildx imagetools create` takes the source, `user/app:latest`, and writes it under each `--tag`. The lab's version tags only `localhost:5000` in build-push-action and copies to `localhost:5001` the same way:

```console runnable
$ act push --var REGISTRY_USER=ci -s REGISTRY_PASSWORD=ci-pass --var MIRROR_USER=mirror -s MIRROR_PASSWORD=mirror-pass > ../copy.log 2>&1; echo "exit $?"
exit 0
$ grep -E "Run Main|Job " ../copy.log
[ci/docker] ⭐ Run Main Checkout
[ci/docker] ⭐ Run Main Login to the first registry
[ci/docker] ⭐ Run Main Login to the second registry
[ci/docker] ⭐ Run Main Set up Docker Buildx
[ci/docker] ⭐ Run Main Build and push
[ci/docker] ⭐ Run Main Push image to the second registry
[ci/docker] 🏁  Job succeeded
$ grep -o "docker buildx build .*" ../copy.log
docker buildx build --iidfile /home/learner/.cache/act/aca1742a56d20928/tmp/docker-actions-toolkit-lCdPMg/build-iidfile-022c1b2e8c.txt --platform linux/amd64,linux/arm64 --attest type=provenance,mode=max,builder-id=https://github.com/lab/app/actions/runs/1/attempts/1 --tag localhost:5000/lab/app:latest --tag localhost:5000/lab/app:1.0.0 --metadata-file /home/learner/.cache/act/aca1742a56d20928/tmp/docker-actions-toolkit-lCdPMg/build-metadata-34a2eb2160.json --push .
$ grep -A5 "Run Main Push image to the second registry" ../copy.log
[ci/docker] ⭐ Run Main Push image to the second registry
[ci/docker]   | [+] Building 0.0s (0/1)                                                         
[ci/docker]   |  => [internal] pushing localhost:5001/lab/app                              0.0s
[ci/docker]   | [+] Building 0.1s (1/1) FINISHED                                                
[ci/docker]   |  => [internal] pushing localhost:5001/lab/app                              0.1s
[ci/docker]   | 
```

- **The build** now has only the two `localhost:5000` tags.
- **The copy step** prints one progress line, `[internal] pushing localhost:5001/lab/app`, in the TTY form, because act gives steps a terminal. It took 0.1 seconds: nothing was built.

After the job, the login-action post steps have logged out again, so checking needs a login. With only `localhost:5000` logged in, the second registry answers `401`:

```console runnable
$ for ref in localhost:5000/lab/app:latest localhost:5000/lab/app:1.0.0 localhost:5001/lab/app:latest localhost:5001/lab/app:1.0.0; do echo "$ref"; docker buildx imagetools inspect "$ref" | grep "^Digest"; done
localhost:5000/lab/app:latest
Digest:    sha256:68c58e056eb2fcbbe589d3a35b4c87b85747481d324d5955448116e1b9278618
localhost:5000/lab/app:1.0.0
Digest:    sha256:68c58e056eb2fcbbe589d3a35b4c87b85747481d324d5955448116e1b9278618
localhost:5001/lab/app:latest
ERROR: unexpected status from HEAD request to http://localhost:5001/v2/lab/app/manifests/latest: 401 Unauthorized
localhost:5001/lab/app:1.0.0
ERROR: unexpected status from HEAD request to http://localhost:5001/v2/lab/app/manifests/1.0.0: 401 Unauthorized
```

The digest is `68c58e…`, not the `bb0518…` of the first run. setup-buildx-action created a new builder with an empty cache, so the `RUN` step ran again; the file it wrote has a new timestamp, so the layer, both images and the index got new digests.

A copy without a login to the destination fails the same way, and shows how the copy works:

```console runnable
$ docker buildx imagetools create --tag localhost:5001/lab/app:copy localhost:5000/lab/app:latest; echo "exit $?"
#1 [internal] pushing localhost:5001/lab/app
#1 0.000 copying sha256:f50af943e76ec1e93962ad50acefd41a4264730e0df608955f5bcda790c1f7ad from localhost:5000/lab/app:latest to localhost:5001/lab/app
#1 0.000 copying sha256:974f564724786b9cf2ed40288c50c754515ffc0daffe55a5b029708c3e15b9aa from localhost:5000/lab/app:latest to localhost:5001/lab/app
#1 0.000 copying sha256:52f201047a5eaa7719554a4b81452eac39f681f23da06e8f885aa43b848a96fe from localhost:5000/lab/app:latest to localhost:5001/lab/app
#1 0.000 copying sha256:a55e6bf414a940892b3a2f139a2996d8b8dd87c01735ec47293d63e3bc87458c from localhost:5000/lab/app:latest to localhost:5001/lab/app
#1 ERROR: copy sha256:974f564724786b9cf2ed40288c50c754515ffc0daffe55a5b029708c3e15b9aa from localhost:5000/lab/app:latest to localhost:5001/lab/app:copy: unexpected status from HEAD request to http://localhost:5001/v2/lab/app/blobs/sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306: 401 Unauthorized
------
 > [internal] pushing localhost:5001/lab/app:
0.000 copying sha256:f50af943e76ec1e93962ad50acefd41a4264730e0df608955f5bcda790c1f7ad from localhost:5000/lab/app:latest to localhost:5001/lab/app
0.000 copying sha256:974f564724786b9cf2ed40288c50c754515ffc0daffe55a5b029708c3e15b9aa from localhost:5000/lab/app:latest to localhost:5001/lab/app
0.000 copying sha256:52f201047a5eaa7719554a4b81452eac39f681f23da06e8f885aa43b848a96fe from localhost:5000/lab/app:latest to localhost:5001/lab/app
0.000 copying sha256:a55e6bf414a940892b3a2f139a2996d8b8dd87c01735ec47293d63e3bc87458c from localhost:5000/lab/app:latest to localhost:5001/lab/app
------
ERROR: copy sha256:974f564724786b9cf2ed40288c50c754515ffc0daffe55a5b029708c3e15b9aa from localhost:5000/lab/app:latest to localhost:5001/lab/app:copy: unexpected status from HEAD request to http://localhost:5001/v2/lab/app/blobs/sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306: 401 Unauthorized
exit 1
```

- **`copying sha256:… from … to …`** is one line per manifest in the index: the two images and the two attestation manifests, copied in parallel. Each copy takes the manifest's config and layers along.
- **`HEAD request to http://localhost:5001/v2/lab/app/blobs/sha256:16fc4f…`** is the copy asking the destination whether it already has a blob, before uploading it. The request comes from the `docker buildx` client on the runner, with the runner's credentials: the copy goes from the source registry, through the client, to the destination. No builder is involved, even though the progress is drawn like a build.
- **`401 Unauthorized`** and **exit 1**: nothing is tagged in the destination.

After logging in to `localhost:5001`, the copy works, and the copies have the source's digest:

```console runnable
$ echo mirror-pass | docker login -u mirror --password-stdin localhost:5001 2>/dev/null
Login Succeeded
$ for ref in localhost:5000/lab/app:latest localhost:5000/lab/app:1.0.0 localhost:5001/lab/app:latest localhost:5001/lab/app:1.0.0; do echo "$ref"; docker buildx imagetools inspect "$ref" | grep "^Digest"; done
localhost:5000/lab/app:latest
Digest:    sha256:68c58e056eb2fcbbe589d3a35b4c87b85747481d324d5955448116e1b9278618
localhost:5000/lab/app:1.0.0
Digest:    sha256:68c58e056eb2fcbbe589d3a35b4c87b85747481d324d5955448116e1b9278618
localhost:5001/lab/app:latest
Digest:    sha256:68c58e056eb2fcbbe589d3a35b4c87b85747481d324d5955448116e1b9278618
localhost:5001/lab/app:1.0.0
Digest:    sha256:68c58e056eb2fcbbe589d3a35b4c87b85747481d324d5955448116e1b9278618
$ docker buildx imagetools inspect --raw localhost:5001/lab/app:latest | jq ".manifests | length"
4
$ docker buildx imagetools create --tag localhost:5001/lab/app:copy localhost:5000/lab/app:latest
#1 [internal] pushing localhost:5001/lab/app
#1 0.000 copying sha256:f50af943e76ec1e93962ad50acefd41a4264730e0df608955f5bcda790c1f7ad from localhost:5000/lab/app:latest to localhost:5001/lab/app
#1 0.000 copying sha256:a55e6bf414a940892b3a2f139a2996d8b8dd87c01735ec47293d63e3bc87458c from localhost:5000/lab/app:latest to localhost:5001/lab/app
#1 0.000 copying sha256:974f564724786b9cf2ed40288c50c754515ffc0daffe55a5b029708c3e15b9aa from localhost:5000/lab/app:latest to localhost:5001/lab/app
#1 0.000 copying sha256:52f201047a5eaa7719554a4b81452eac39f681f23da06e8f885aa43b848a96fe from localhost:5000/lab/app:latest to localhost:5001/lab/app
#1 0.017 pushing sha256:68c58e056eb2fcbbe589d3a35b4c87b85747481d324d5955448116e1b9278618 to localhost:5001/lab/app:copy
#1 DONE 0.0s
```

- **The digests** of `localhost:5001` equal `localhost:5000`'s: the index was copied byte for byte, attestation manifests included (`4` entries).
- **`pushing sha256:68c58e… to localhost:5001/lab/app:copy`** is the last line: after the four manifests, the index itself is pushed under the tag.

### The options of `imagetools create`

```console runnable
$ docker buildx imagetools create --help
Usage:  docker buildx imagetools create [OPTIONS] [SOURCE...]

Create a new image based on source images

Options:
      --annotation stringArray   Add annotation to the image
      --append                   Append to existing manifest
      --builder string           Override the configured builder instance
  -D, --debug                    Enable debug logging
      --dry-run                  Show final image instead of pushing
  -f, --file stringArray         Read source descriptor from file
      --metadata-file string     Write create result metadata to a file
  -p, --platform stringArray     Filter specified platforms of target image
      --prefer-index             When only a single source is specified,
                                 prefer outputting an image index or
                                 manifest list instead of performing a
                                 carbon copy (default true)
      --progress string          Set type of progress output ("auto",
                                 "none", "plain", "rawjson", "tty"). Use
                                 plain to show container output (default
                                 "auto")
  -t, --tag stringArray          Set reference for new image
```

The promote-by-digest lesson used it to merge digests and to add tags. For copying, four options matter: `--dry-run`, `--prefer-index`, `--platform` and `--metadata-file`.

`--dry-run` prints the index it would push, and pushes nothing:

```console runnable
$ docker buildx imagetools create --dry-run --tag localhost:5001/lab/app:copy localhost:5000/lab/app:latest
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.index.v1+json",
  "manifests": [
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:52f201047a5eaa7719554a4b81452eac39f681f23da06e8f885aa43b848a96fe",
      "size": 669,
      "platform": {
        "architecture": "amd64",
        "os": "linux"
      }
    },
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:974f564724786b9cf2ed40288c50c754515ffc0daffe55a5b029708c3e15b9aa",
      "size": 669,
      "platform": {
        "architecture": "arm64",
        "os": "linux"
      }
    },
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:a55e6bf414a940892b3a2f139a2996d8b8dd87c01735ec47293d63e3bc87458c",
      "size": 836,
      "annotations": {
        "vnd.docker.reference.digest": "sha256:52f201047a5eaa7719554a4b81452eac39f681f23da06e8f885aa43b848a96fe",
        "vnd.docker.reference.type": "attestation-manifest"
      },
      "platform": {
        "architecture": "unknown",
        "os": "unknown"
      }
    },
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:f50af943e76ec1e93962ad50acefd41a4264730e0df608955f5bcda790c1f7ad",
      "size": 836,
      "annotations": {
        "vnd.docker.reference.digest": "sha256:974f564724786b9cf2ed40288c50c754515ffc0daffe55a5b029708c3e15b9aa",
        "vnd.docker.reference.type": "attestation-manifest"
      },
      "platform": {
        "architecture": "unknown",
        "os": "unknown"
      }
    }
  ]
}
```

Each entry is a descriptor: the manifest's `mediaType`, `digest` and `size` in bytes, and its `platform`. The attestation manifests carry the two `vnd.docker.reference.*` annotations that tie each one to its image.

**`--prefer-index`** matters when the source is a single manifest, not an index. A one-platform image built without provenance is one:

```console runnable
$ docker buildx build -q --provenance=false --platform linux/arm64 -t localhost:5000/lab/one:1 --push .
sha256:0cbbf8637b56689b5c0ec95e5a44381fe1cf284306f72bdb83468e82c46b2068
$ docker buildx imagetools create --tag localhost:5001/lab/one:1 localhost:5000/lab/one:1
#1 [internal] pushing localhost:5001/lab/one
#1 0.000 copying sha256:0cbbf8637b56689b5c0ec95e5a44381fe1cf284306f72bdb83468e82c46b2068 from localhost:5000/lab/one:1 to localhost:5001/lab/one
#1 0.039 pushing sha256:c4a83a33ff1d1f14a04ee067bb5f58559edcb744649590e95788dcea2cc54bfe to localhost:5001/lab/one:1
#1 DONE 0.0s
$ docker buildx imagetools inspect localhost:5000/lab/one:1 | head -3
Name:      localhost:5000/lab/one:1
MediaType: application/vnd.oci.image.manifest.v1+json
Digest:    sha256:0cbbf8637b56689b5c0ec95e5a44381fe1cf284306f72bdb83468e82c46b2068
$ docker buildx imagetools inspect localhost:5001/lab/one:1 | head -3
Name:      localhost:5001/lab/one:1
MediaType: application/vnd.oci.image.index.v1+json
Digest:    sha256:c4a83a33ff1d1f14a04ee067bb5f58559edcb744649590e95788dcea2cc54bfe
```

The source is an image manifest (`…image.manifest.v1+json`, `0cbbf8…`). The copy is an index (`…image.index.v1+json`) with a new digest, `c4a83a…`, that holds that manifest as its only entry. `--prefer-index` defaults to `true`, so a single manifest gets wrapped. A deployment pinned to `@sha256:0cbbf8…` still finds the manifest inside, but the tag's digest is not the source's. `--prefer-index=false` makes a carbon copy:

```console runnable
$ docker buildx imagetools create --prefer-index=false --tag localhost:5001/lab/one:carbon localhost:5000/lab/one:1
#1 [internal] pushing localhost:5001/lab/one
#1 0.000 copying sha256:0cbbf8637b56689b5c0ec95e5a44381fe1cf284306f72bdb83468e82c46b2068 from localhost:5000/lab/one:1 to localhost:5001/lab/one
#1 0.016 pushing sha256:0cbbf8637b56689b5c0ec95e5a44381fe1cf284306f72bdb83468e82c46b2068 to localhost:5001/lab/one:carbon
#1 DONE 0.0s
$ docker buildx imagetools inspect localhost:5001/lab/one:carbon | head -3
Name:      localhost:5001/lab/one:carbon
MediaType: application/vnd.oci.image.manifest.v1+json
Digest:    sha256:0cbbf8637b56689b5c0ec95e5a44381fe1cf284306f72bdb83468e82c46b2068
```

`--platform` keeps only some platforms, and `--metadata-file` writes what was pushed:

```console runnable
$ docker buildx imagetools create --platform linux/arm64 --metadata-file ../meta.json --tag localhost:5001/lab/app:arm64 localhost:5000/lab/app:latest
#1 [internal] pushing localhost:5001/lab/app
#1 0.000 copying sha256:f50af943e76ec1e93962ad50acefd41a4264730e0df608955f5bcda790c1f7ad from localhost:5000/lab/app:latest to localhost:5001/lab/app
#1 0.000 copying sha256:974f564724786b9cf2ed40288c50c754515ffc0daffe55a5b029708c3e15b9aa from localhost:5000/lab/app:latest to localhost:5001/lab/app
#1 0.012 pushing sha256:91d7e9d98a4d16617b7b2f8692952cb43ed81a545d272e6db5b94d82999eec01 to localhost:5001/lab/app:arm64
#1 DONE 0.0s
$ docker buildx imagetools inspect localhost:5001/lab/app:arm64
Name:      localhost:5001/lab/app:arm64
MediaType: application/vnd.oci.image.index.v1+json
Digest:    sha256:91d7e9d98a4d16617b7b2f8692952cb43ed81a545d272e6db5b94d82999eec01
           
Manifests: 
  Name:        localhost:5001/lab/app:arm64@sha256:974f564724786b9cf2ed40288c50c754515ffc0daffe55a5b029708c3e15b9aa
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    linux/arm64
               
  Name:        localhost:5001/lab/app:arm64@sha256:f50af943e76ec1e93962ad50acefd41a4264730e0df608955f5bcda790c1f7ad
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    unknown/unknown
  Annotations: 
    vnd.docker.reference.digest: sha256:974f564724786b9cf2ed40288c50c754515ffc0daffe55a5b029708c3e15b9aa
    vnd.docker.reference.type:   attestation-manifest
$ cat ../meta.json
{
  "containerimage.descriptor": {
    "mediaType": "application/vnd.oci.image.index.v1+json",
    "digest": "sha256:91d7e9d98a4d16617b7b2f8692952cb43ed81a545d272e6db5b94d82999eec01",
    "size": 855
  },
  "image.name": "localhost:5001/lab/app"
}
```

- **Two manifests were copied**: the arm64 image `974f56…` and its attestation manifest `f50af9…`, which comes along because its annotation names the kept image.
- **The new index**, `91d7e9…`, is a new digest: it lists fewer entries than the source.
- **`meta.json`** has the pushed index's descriptor under `containerimage.descriptor` and the repository under `image.name`, keys a build's metadata file has too, so a later step can read the digest with `jq -r '."containerimage.descriptor".digest'`.

```quiz
id: prefer-index
question: "`localhost:5000/lab/one:1` is a single image manifest, `sha256:0cbbf8…`. After `docker buildx imagetools create --tag localhost:5001/lab/one:1 localhost:5000/lab/one:1`, what is `localhost:5001/lab/one:1`?"
options:
  - text: "An image index with a new digest, holding the `0cbbf8…` manifest as its only entry"
    correct: true
  - "The same manifest, `sha256:0cbbf8…`"
  - "An error: imagetools create needs an index"
  - "An index with an attestation manifest added"
explain: "`--prefer-index` defaults to true, so a single source manifest is wrapped in an index. `--prefer-index=false` makes a carbon copy with the same digest."
```

```quiz
id: copy-through-client
question: "In a workflow, `docker buildx imagetools create --tag ghcr.io/user/app:1 user/app:1` fails with `401 Unauthorized` on a `HEAD` request to `ghcr.io/v2/user/app/blobs/…`. What is missing?"
options:
  - text: "A login to ghcr.io on the runner: the copy runs in the buildx client with the runner's credentials"
    correct: true
  - "`driver-opts: network=host` on the builder"
  - "`push: true` in build-push-action"
  - "A QEMU step for the second platform"
explain: "imagetools create does not use the builder. The client reads from the source and writes to the destination itself, so it needs a login to both, and login-action's post step removes them only at the end of the job."
```

## Signatures and other referrers

A cosign signature is not in the index. It is a separate manifest whose `subject` field names the image it signs, a **referrer**. Registries list the referrers of a digest in two ways (from the OCI distribution spec):

- **The referrers API**, `GET /v2/<name>/referrers/<digest>`, which returns an index of referrers.
- **The tag schema**, for registries without the API: the client keeps that index under the tag `sha256-<digest hex>`, and updates it when it pushes a referrer.

Buildx 0.37.1's `imagetools create` copies referrers too. Its source (from the source, `util/imagetools/create.go`):

```go
var supportedArtifactTypes = map[string]struct{}{
	artifactTypeAttestationManifest: {},
	artifactTypeCosignSignature:     {},
	artifactTypeSigstoreBundle:      {},
}
```

The three types are `application/vnd.docker.attestation.manifest.v1+json`, `application/vnd.dev.cosign.artifact.sig.v1+json` and `application/vnd.dev.sigstore.bundle.v0.3+json`. For every manifest it copies, it asks for referrers and keeps those whose `artifactType` is in the list. Whether a cosign signature makes it across depends on details, so here is the test, on the lab's two registries. First, an image with the default builder (the docker driver can push to `localhost`), its index digest and its arm64 digest, and a signature on each. The key pair comes from `cosign generate-key-pair`, and `offline.json` from `cosign signing-config create` with every `--no-default-…` flag, so nothing is sent to Sigstore's public services:

```console runnable
$ docker buildx build -q --platform linux/amd64,linux/arm64 -t localhost:5000/lab/app:1.0.0 --push . > /dev/null; echo "exit $?"
exit 0
$ docker buildx imagetools inspect localhost:5000/lab/app:1.0.0 --format "{{json .Manifest}}" | jq -r .digest | tee index
sha256:31bb5078172ee41d1d07851d8148a505472340227d9298e4f565f1c5f87c93d1
$ docker buildx imagetools inspect localhost:5000/lab/app:1.0.0 --format "{{json .Manifest}}" | jq -r ".manifests[] | select(.platform.architecture == \"arm64\") | .digest" | tee arm64
sha256:0cbbf8637b56689b5c0ec95e5a44381fe1cf284306f72bdb83468e82c46b2068
$ cosign sign --yes --key cosign.key --signing-config offline.json localhost:5000/lab/app@$(cat index) 2>&1 | tail -1
Signing artifact...
$ cosign sign --yes --key cosign.key --signing-config offline.json localhost:5000/lab/app@$(cat arm64) 2>&1 | tail -1
Signing artifact...
```

The arm64 digest is `0cbbf8…` again, the same as `lab/one:1` above: both were built by the default builder, which had the `RUN` step in its cache, so the arm64 image is byte for byte the earlier one. The index is new, because it holds new provenance attestations.

`registry:3` has no referrers API, so cosign used the tag schema:

```console runnable
$ curl -s -o /dev/null -w "%{http_code}\n" -u ci:ci-pass localhost:5000/v2/lab/app/referrers/$(cat index)
404
$ curl -s -u ci:ci-pass localhost:5000/v2/lab/app/tags/list | jq -c .tags
["1.0.0","sha256-0cbbf8637b56689b5c0ec95e5a44381fe1cf284306f72bdb83468e82c46b2068","sha256-31bb5078172ee41d1d07851d8148a505472340227d9298e4f565f1c5f87c93d1"]
$ crane manifest localhost:5000/lab/app:sha256-$(cut -d: -f2 arm64) | jq -c ".manifests[] | {artifactType, digest}"
{"artifactType":"application/vnd.oci.empty.v1+json","digest":"sha256:3c774055e5ff1bf01679ab137cf5643dff0d7d28d4cf8a85d27001af2494e4c0"}
$ crane manifest localhost:5000/lab/app@$(crane manifest localhost:5000/lab/app:sha256-$(cut -d: -f2 arm64) | jq -r ".manifests[0].digest") | jq -c "{artifactType, config: .config.mediaType, subject: .subject.digest}"
{"artifactType":"application/vnd.dev.sigstore.bundle.v0.3+json","config":"application/vnd.oci.empty.v1+json","subject":"sha256:0cbbf8637b56689b5c0ec95e5a44381fe1cf284306f72bdb83468e82c46b2068"}
```

- **`404`** on `/referrers/`: no API.
- **Two `sha256-…` tags**: cosign's fallback indexes, one for each signed digest.
- **The fallback index's entry** says `"artifactType":"application/vnd.oci.empty.v1+json"`. The signature manifest itself says `"artifactType":"application/vnd.dev.sigstore.bundle.v0.3+json"`, with the empty config and a `subject` naming the arm64 image. cosign v3.0.6 wrote the config's media type into the fallback entry, not the manifest's `artifactType`.

Now the copy, and what Buildx asked the source registry (its log, filtered to requests from Buildx's registry client, which identifies as `containerd`):

```console runnable
$ docker buildx imagetools create --tag localhost:5001/lab/app:1.0.0 localhost:5000/lab/app:1.0.0 2>&1 | grep -c copying
4
$ docker logs registry 2>&1 | grep containerd | grep -o "GET /v2/lab/app/[a-z]*/sha256.\{13\}" | sort -u
GET /v2/lab/app/blobs/sha256:01209df41b97
GET /v2/lab/app/blobs/sha256:16fc4f52163f
GET /v2/lab/app/blobs/sha256:2f61a257e971
GET /v2/lab/app/blobs/sha256:53f8f5e03afd
GET /v2/lab/app/blobs/sha256:8b8ea621496f
GET /v2/lab/app/blobs/sha256:a62347293ef6
GET /v2/lab/app/blobs/sha256:c4951acc1a88
GET /v2/lab/app/blobs/sha256:de2ce9d3a267
GET /v2/lab/app/manifests/sha256-0cbbf8637b56
GET /v2/lab/app/manifests/sha256-728b2229d8ea
GET /v2/lab/app/manifests/sha256-82669ad02774
GET /v2/lab/app/manifests/sha256-84fe6f84fddd
GET /v2/lab/app/manifests/sha256:0cbbf8637b56
GET /v2/lab/app/manifests/sha256:31bb5078172e
GET /v2/lab/app/manifests/sha256:728b2229d8ea
GET /v2/lab/app/manifests/sha256:82669ad02774
GET /v2/lab/app/manifests/sha256:84fe6f84fddd
GET /v2/lab/app/referrers/sha256:0cbbf8637b56
GET /v2/lab/app/referrers/sha256:728b2229d8ea
GET /v2/lab/app/referrers/sha256:82669ad02774
GET /v2/lab/app/referrers/sha256:84fe6f84fddd
$ for d in $(cat index) $(cat arm64); do cosign verify --key cosign.pub --insecure-ignore-tlog=true localhost:5001/lab/app@$d > /dev/null 2>&1; echo "${d:0:19} exit $?"; done
sha256:31bb5078172e exit 10
sha256:0cbbf8637b56 exit 10
```

- **`referrers/sha256:…`** requests went out for the four manifests inside the index, and each got a 404, so Buildx fell back to the tag schema: **`manifests/sha256-…`**. That fallback comes from containerd's registry client, which Buildx uses.
- **No request for the index's own referrers.** `31bb50…` appears only as `manifests/sha256:31bb5078172e`: the index was fetched, but nobody asked what refers to it. The signature on the index is never considered.
- **The arm64 signature was found** (`sha256-0cbbf8637b56` was read) and dropped: its fallback entry says `vnd.oci.empty.v1+json`, which is not in `supportedArtifactTypes`.
- **`cosign verify` exits 10** for both digests: "no signatures found" in the mirror. `--insecure-ignore-tlog=true` is there because the offline signatures have no transparency-log entry; without it, even a found signature fails.

What if the fallback entry had the right type? Rewriting it by hand shows the second half of the problem:

```console runnable
$ crane manifest localhost:5000/lab/app:sha256-$(cut -d: -f2 arm64) | jq -c ".manifests[0].artifactType = \"application/vnd.dev.sigstore.bundle.v0.3+json\"" > fixed.json && oras manifest push localhost:5000/lab/app:sha256-$(cut -d: -f2 arm64) fixed.json --media-type application/vnd.oci.image.index.v1+json | tail -1
Digest: sha256:3619352ba46ad3c231f6f6d709dc2372d5f5e82d904e75124c90269cadaacb9d
$ docker buildx imagetools create --tag localhost:5001/lab/app:1.0.0 localhost:5000/lab/app:1.0.0 2>&1 | grep -c copying
4
$ crane manifest localhost:5000/lab/app:sha256-$(cut -d: -f2 arm64) | jq -r ".manifests[0].digest" | tee sig
sha256:3c774055e5ff1bf01679ab137cf5643dff0d7d28d4cf8a85d27001af2494e4c0
$ curl -s -o /dev/null -w "%{http_code}\n" -u mirror:mirror-pass -H "Accept: application/vnd.oci.image.manifest.v1+json" localhost:5001/v2/lab/app/manifests/$(cat sig)
200
$ curl -s -u mirror:mirror-pass localhost:5001/v2/lab/app/tags/list | jq -c .tags
["1.0.0"]
$ cosign verify --key cosign.pub --insecure-ignore-tlog=true localhost:5001/lab/app@$(cat arm64) 2>&1 > /dev/null | grep -v WARNING; echo "exit ${PIPESTATUS[0]}"
Error: no signatures found
error during command execution: no signatures found
exit 10
```

- **`200`**: this time the signature manifest `3c7740…` was copied to the mirror.
- **`["1.0.0"]`**: but no `sha256-0cbbf8…` tag was written there. The mirror has no referrers API either, and Buildx writes the fallback index only when the destination is an OCI layout on disk (from the source: `r.ociReferrers.record` runs only for `dest.IsOCILayout()`). The signature sits in the mirror with nothing pointing to it.
- **`cosign verify`** still finds nothing.

So on registries without the referrers API, `imagetools create` does not carry signatures, and on any registry it never looks at the index's own. oras does both halves for the digest you give it:

```console runnable
$ oras cp -r localhost:5000/lab/app:1.0.0 localhost:5001/lab/app:1.0.0 | tail -1
Digest: sha256:31bb5078172ee41d1d07851d8148a505472340227d9298e4f565f1c5f87c93d1
$ curl -s -u mirror:mirror-pass localhost:5001/v2/lab/app/tags/list | jq -c .tags
["1.0.0","sha256-31bb5078172ee41d1d07851d8148a505472340227d9298e4f565f1c5f87c93d1"]
$ crane manifest localhost:5001/lab/app:sha256-$(cut -d: -f2 index) | jq -c ".manifests[] | {artifactType, digest}"
{"artifactType":"application/vnd.dev.sigstore.bundle.v0.3+json","digest":"sha256:8e310f7d40ffd270cb61e07324d4b01af944f7d391226f16c6332b8a2ed28b77"}
$ for d in $(cat index) $(cat arm64); do cosign verify --key cosign.pub --insecure-ignore-tlog=true localhost:5001/lab/app@$d > /dev/null 2>&1; echo "${d:0:19} exit $?"; done
sha256:31bb5078172e exit 0
sha256:0cbbf8637b56 exit 10
```

- **`-r`** (recursive) copies the referrers of the index along with it, and oras writes the fallback tag `sha256-31bb50…` in the mirror, with the right `artifactType`.
- **The index's signature verifies** in the mirror (exit 0).
- **The arm64 signature does not** (exit 10): `oras cp -r` follows the referrers of the digest you copy, not those of the manifests inside it. Copy each signed digest, or sign in the target registry.

The practical rule: sign the index digest (the one `docker pull` and deployments use), copy with `oras cp -r` when signatures must travel, or sign again after the copy. `imagetools create` is right for the image and its attestation manifests, which live inside the index.

```quiz
id: signature-copy
question: "An index is signed with cosign in a registry without the referrers API, then copied with `docker buildx imagetools create` to another such registry. Why does `cosign verify` fail in the copy?"
options:
  - text: "Buildx asks for referrers of the manifests inside the index, not of the index itself, and writes no `sha256-<digest>` fallback tag in a registry"
    correct: true
  - "imagetools create changes the index digest"
  - "cosign signatures are stored inside the image layers"
  - "The copy drops the attestation manifests"
explain: "The copy keeps the index digest. Signatures are separate manifests found through the referrers API or the tag schema; on a registry without the API, `oras cp -r` writes the fallback tag, Buildx does not."
```

## One step for several logins: `registry-auth`

login-action's inputs (from the source, `action.yml`):

| Input | Description | Default |
| --- | --- | --- |
| `registry` | Server address of Docker registry. If not set then will default to Docker Hub | |
| `username` | Username used to log against the Docker registry | |
| `password` | Password or personal access token used to log against the Docker registry | |
| `ecr` | Specifies whether the given registry is ECR (auto, true or false) | |
| `scope` | Scope for the authentication token | |
| `logout` | Log out from the Docker registry at the end of a job | `true` |
| `registry-auth` | Raw authentication to registries, defined as YAML objects | |

`registry-auth` replaces the per-registry inputs with a YAML list, so one step logs in to several registries:

```yaml
      - name: Login to both registries
        uses: docker/login-action@v4
        with:
          registry-auth: |
            - registry: localhost:5000
              username: ${{ vars.REGISTRY_USER }}
              password: ${{ secrets.REGISTRY_PASSWORD }}
            - registry: localhost:5001
              username: ${{ vars.MIRROR_USER }}
              password: ${{ secrets.MIRROR_PASSWORD }}
          logout: false

      - name: Show the logins
        run: jq -M '.auths | keys' ~/.docker/config.json
```

Each list entry takes `registry`, `username`, `password`, and also `scope` and `ecr` (from the source; `registry` defaults to `docker.io` there too). The value is a block scalar (`|`), so the list is text that login-action parses as YAML after GitHub has filled in the `${{ }}` expressions. `logout: false` keeps the logins after the job:

```console runnable
$ act push --var REGISTRY_USER=ci -s REGISTRY_PASSWORD=ci-pass --var MIRROR_USER=mirror -s MIRROR_PASSWORD=mirror-pass > ../auth.log 2>&1; echo "exit $?"
exit 0
$ grep -E "Run (Main|Post)|group::Login|Logging into|Login Succeeded|Job " ../auth.log
[ci/docker] ⭐ Run Main Checkout
[ci/docker] ⭐ Run Main Login to both registries
[ci/docker]   ❓  ::group::Login to localhost:5000
[ci/docker]   | Logging into localhost:5000...
[ci/docker]   | Login Succeeded!
[ci/docker]   ❓  ::group::Login to localhost:5001
[ci/docker]   | Logging into localhost:5001...
[ci/docker]   | Login Succeeded!
[ci/docker] ⭐ Run Main Show the logins
[ci/docker] ⭐ Run Post Login to both registries
[ci/docker] 🏁  Job succeeded
$ jq ".auths | keys" ~/.docker/config.json
[
  "localhost:5000",
  "localhost:5001"
]
$ docker logout localhost:5000; docker logout localhost:5001
Removing login credentials for localhost:5000
Removing login credentials for localhost:5001
```

- **`::group::Login to localhost:5000`**: with more than one entry, each login gets its own group (from the source: a single entry logs in without a group).
- **`Run Post Login to both registries`** printed nothing: `logout: false`, so the post step skipped the logouts, and both logins are still in node1's `config.json` after the job. On a self-hosted runner, the next job would find them; remove them by hand, as here.

`registry-auth` cannot be mixed with the other inputs:

```yaml
      - name: Login
        uses: docker/login-action@v4
        with:
          registry: localhost:5000
          registry-auth: |
            - registry: localhost:5001
              username: ${{ vars.MIRROR_USER }}
              password: ${{ secrets.MIRROR_PASSWORD }}
```

```console runnable
$ act push --var MIRROR_USER=mirror -s MIRROR_PASSWORD=mirror-pass > ../mixed.log 2>&1; echo "exit $?"
exit 1
$ grep -E "Run Main|error|Job " ../mixed.log
[ci/docker] ⭐ Run Main Login
[ci/docker]   ❗  ::error::Cannot use registry-auth with other inputs
[ci/docker] 🏁  Job failed
Error: Job 'docker' failed
```

The check covers `registry`, `username`, `password`, `scope` and `ecr` (from the source); only `logout` may sit beside `registry-auth`.

Four more errors, from four steps with `continue-on-error: true` on the first three: `scope: lab/app@Push`, `scope: ../../../../etc@push`, `password: ${{ secrets.MISSING }}` with no such secret, and a wrong password for `localhost:5000`:

```console runnable
$ act push > ../errors.log 2>&1; echo "exit $?"
exit 1
$ grep -E "Run Main|Logging into|error|Job " ../errors.log
[ci/docker] ⭐ Run Main Capital letters in the actions
[ci/docker]   ❗  ::error::Invalid scope 'lab/app@Push': scope actions must be lowercase names separated by commas
[ci/docker] ⭐ Run Main A scope that climbs out
[ci/docker]   ❗  ::error::Invalid scope '../../../../etc@push': resolved config path escapes the Buildx config directory
[ci/docker] ⭐ Run Main A secret that is not set
[ci/docker]   ❗  ::error::Password required
[ci/docker] ⭐ Run Main A wrong password
[ci/docker]   | Logging into localhost:5000...
[ci/docker]   ❗  ::error::Error response from daemon: login attempt to http://localhost:5000/v2/ failed with status: 401 Unauthorized
[ci/docker] 🏁  Job failed
Error: Job 'docker' failed
```

- **`Invalid scope 'lab/app@Push'`**: the part after `@` must match `^[a-z]+(,[a-z]+)*$` (from the source), so `push` or `pull,push`, lowercase.
- **`resolved config path escapes the Buildx config directory`**: the scope becomes a folder name (next section), and login-action refuses one that resolves outside it.
- **`Password required`**: an unset secret is an empty string. There is also `Username required`, and `Username and password required` when both are empty (from the source). Without `username` and `password` login-action does not fall back to anything, except for the two cases below.
- **`Error response from daemon: … 401 Unauthorized`** is `docker login`'s own error, passed through. The step fails before anything is built.

Two special paths are in the source, and need AWS or Docker Hub, so they are not run here:

- **`ecr: auto`** (the default) treats a registry that matches Amazon ECR's host pattern as ECR: it logs `Retrieving registries data through AWS SDK...`, trades `username` and `password` (an AWS access key ID and secret access key) for ECR's registry token with the AWS SDK, and logs in with that.
- **Docker Hub OIDC**: when the registry is Docker Hub, the environment has `DOCKERHUB_OIDC_CONNECTIONID` and there is no `password`, login-action exchanges the job's GitHub OIDC token at `identity.docker.com` for a Docker Hub token. The value must be a UUID, or it fails with `Invalid DOCKERHUB_OIDC_CONNECTIONID. Must be a valid UUID.`

## One repository, other credentials: `scope`

`scope` logs in for part of a registry only. login-action does not write it to `~/.docker/config.json`. It sets `DOCKER_CONFIG` for `docker login` to a folder under Buildx's configuration (from the source): `~/.docker/buildx/config/<registry>/<repository>@<actions>/config.json`. Docker Hub's `docker.io` becomes `registry-1.docker.io` in that path. Buildx reads these folders when BuildKit asks for credentials; the `docker` CLI does not. The setting is ignored when the environment has `DOCKER_LOGIN_SCOPE_DISABLED=true` (from the source).

It only works with registries that use **token authentication**: the registry answers `401` with a `Www-Authenticate: Bearer` challenge that names a token server, and the client asks that server for a token for a **scope** such as `repository:lab/app:pull,push`. Docker Hub, GHCR and most hosted registries work this way. The lab has one on `localhost:5002`, with a token server on `localhost:5555` that knows two users:

```python
USERS = {"reader": ("reader-pass", ["pull"], "*"), "pusher": ("pusher-pass", ["pull", "push"], "lab/app")}
```

`reader` may pull everything, and `pusher` may pull and push `lab/app`. The token server grants only what the user may do, and logs each request:

```console runnable
$ curl -si localhost:5002/v2/ | grep -i -E "^HTTP|www-auth"
HTTP/1.1 401 Unauthorized
Www-Authenticate: Bearer realm="http://localhost:5555/token",service="lab-registry"
```

The workflow logs in twice to the same registry, once plainly as `reader` and once as `pusher` with `scope: lab/app@push`, then pushes with build-push-action and with `docker push`:

```yaml
      - name: Login to pull
        uses: docker/login-action@v4
        with:
          registry: localhost:5002
          username: ${{ vars.READ_USER }}
          password: ${{ secrets.READ_TOKEN }}

      - name: Login to push lab/app
        uses: docker/login-action@v4
        with:
          registry: localhost:5002
          username: ${{ vars.PUSH_USER }}
          password: ${{ secrets.PUSH_TOKEN }}
          scope: lab/app@push

      - name: Show the config files
        run: find ~/.docker -name config.json | sort

      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@v4
        with:
          driver-opts: network=host

      - name: Build and push
        uses: docker/build-push-action@v7
        with:
          context: .
          push: true
          tags: localhost:5002/lab/app:latest

      - name: Push with the docker CLI
        run: docker tag alpine:3.22 localhost:5002/lab/app:cli && docker push -q localhost:5002/lab/app:cli
```

```console runnable
$ act push --var READ_USER=reader -s READ_TOKEN=reader-pass --var PUSH_USER=pusher -s PUSH_TOKEN=pusher-pass > ../scope.log 2>&1; echo "exit $?"
exit 1
$ grep -E "Run (Main|Post)|Logging into|Alternative config dir|\[auth\]|pushing manifest|denied|Job " ../scope.log
[ci/docker] ⭐ Run Main Checkout
[ci/docker] ⭐ Run Main Login to pull
[ci/docker]   | Logging into localhost:5002...
[ci/docker] ⭐ Run Main Login to push lab/app
[ci/docker]   | Logging into localhost:5002 (scope lab/app@push)...
[ci/docker] ⭐ Run Main Show the config files
[ci/docker] ⭐ Run Main Set up Docker Buildx
[ci/docker] ⭐ Run Main Build and push
[ci/docker]   | #6 [auth] lab/app:pull,push token for localhost:5002
[ci/docker]   | #7 pushing manifest for localhost:5002/lab/app:latest@sha256:44cfee74cc34bea8a44b6ed3483db95e9ffd6ef9158507d07575cffab4fef3da
[ci/docker]   | #7 pushing manifest for localhost:5002/lab/app:latest@sha256:44cfee74cc34bea8a44b6ed3483db95e9ffd6ef9158507d07575cffab4fef3da done
[ci/docker] ⭐ Run Main Push with the docker CLI
[ci/docker]   | push access denied, repository does not exist or may require authorization: server message: insufficient_scope: authorization failed
[ci/docker] ⭐ Run Post Build and push
[ci/docker] ⭐ Run Post Set up Docker Buildx
[ci/docker] ⭐ Run Post Login to push lab/app
[ci/docker]   | Alternative config dir: /home/learner/.docker/buildx/config/localhost:5002/lab/app@push
[ci/docker] ⭐ Run Post Login to pull
[ci/docker] 🏁  Job failed
Error: Job 'docker' failed
$ grep -A3 "Run Main Show the config files" ../scope.log
[ci/docker] ⭐ Run Main Show the config files
[ci/docker]   | /home/learner/.docker/buildx/config/localhost:5002/lab/app@push/config.json
[ci/docker]   | /home/learner/.docker/config.json
[ci/docker]   ✅  Success - Main Show the config files [1.827333ms]
```

- **`Logging into localhost:5002 (scope lab/app@push)...`** marks the scoped login.
- **Two `config.json` files**: `reader` in the default one, `pusher` in `buildx/config/localhost:5002/lab/app@push/`.
- **`[auth] lab/app:pull,push token for localhost:5002`**: BuildKit asked for a token to push `lab/app`, Buildx picked the scoped login, and the push worked.
- **`push access denied … insufficient_scope`**: `docker push` read only `~/.docker/config.json`, so it pushed as `reader`, who may not push.
- **`Alternative config dir: …`** is the post step logging out of the scoped folder.

The token server's log shows who asked for what:

```console runnable
$ docker logs tokensrv
token for reader: (no scope) -> nothing
token for pusher: (no scope) -> nothing
token for pusher: repository:lab/app:pull,push -> lab/app:pull,push
token for reader: repository:lab/app:pull repository:lab/app:pull,push -> lab/app:pull lab/app:pull
token for reader: repository:lab/app:pull,push -> lab/app:pull
$ cat ~/.docker/buildx/config/localhost:5002/lab/app@push/config.json
{
	"auths": {}
}
```

- **Lines 1 and 2** are the two `docker login` calls. A login only checks the password, with no scope.
- **Line 3** is BuildKit's push: `pusher`, for `repository:lab/app:pull,push`, granted.
- **Lines 4 and 5** are `docker push` as `reader`: it asks for `pull,push` and gets only `pull`, so the registry refuses the upload.
- **The scoped `config.json`** is empty after the post step's logout; the folder stays.

How Buildx picks a folder (from the source, `dockerconfig` in Buildx 0.37.1):

- It walks `~/.docker/buildx/config/` and reads each folder name as `<host>[/<repo>][@<actions>]`.
- A folder is a candidate only when BuildKit's request carries **exactly one scope** (`len(parsedScopes) == 1`), the host matches, the repository (if the folder names one) is the request's, and every action in the folder name is among the request's actions.
- Among candidates, one with a repository wins over one without, then the one with more actions. Otherwise Buildx uses `~/.docker/config.json`.

The first rule has a consequence. A registry with Basic authentication, like `localhost:5000` with htpasswd, sends no scope in its challenge:

```yaml
      - name: Login to push lab/app
        uses: docker/login-action@v4
        with:
          registry: localhost:5000
          username: ${{ vars.REGISTRY_USER }}
          password: ${{ secrets.REGISTRY_PASSWORD }}
          scope: lab/app@push
```

```console runnable
$ act push --var REGISTRY_USER=ci -s REGISTRY_PASSWORD=ci-pass > ../scope-basic.log 2>&1; echo "exit $?"
exit 1
$ grep -E "Logging into|ERROR: failed to build|Job " ../scope-basic.log
[ci/docker]   | Logging into localhost:5000 (scope lab/app@push)...
[ci/docker]   | ERROR: failed to build: failed to solve: failed to push localhost:5000/lab/app:scoped: unexpected status from HEAD request to http://localhost:5000/v2/lab/app/blobs/sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a: 401 Unauthorized
[ci/docker] 🏁  Job failed
Error: Job 'docker' failed
```

The login succeeded, into the scoped folder. At push time BuildKit had no scope to send, so Buildx looked in `~/.docker/config.json`, found nothing for `localhost:5000`, and the push went out anonymous: `401`. Use `scope` only with token registries.

```quiz
id: scope-docker-cli
question: "A workflow logs in to `ghcr.io` as a read-only user, then again with `scope: acme/app@push` as a user who may push. A later `run` step does `docker push ghcr.io/acme/app:1`. What happens?"
options:
  - text: "It pushes as the read-only user and is refused: the scoped login is only in Buildx's configuration"
    correct: true
  - "It pushes as the second user, because the scope matches"
  - "It fails because two logins to one registry conflict"
  - "It pushes anonymously"
explain: "login-action writes a scoped login to `~/.docker/buildx/config/ghcr.io/acme/app@push/config.json`. Only Buildx reads it; `docker push` uses `~/.docker/config.json`."
```

## The Docker Hub description

The third page adds one step to the first page's workflow (from the docs):

```yaml
      - name: Update repo description
        uses: peter-evans/dockerhub-description@e98e4d1628a5f3be2be7c231e50981aee98723ae # v4.0.0
        with:
          username: ${{ vars.DOCKERHUB_USERNAME }}
          password: ${{ secrets.DOCKERHUB_TOKEN }}
          repository: user/app
```

This is not a Docker action. It is pinned to a commit SHA with the version in a comment, which is how third-party actions should be referenced. Its inputs (from the source, `action.yml`):

| Input | Description |
| --- | --- |
| `username` | Docker Hub username (required) |
| `password` | Docker Hub password or Personal Access Token with read/write/delete scope (required) |
| `repository` | `<namespace>/<name>`; default `github.repository`, lowercased |
| `short-description` | the one-line description |
| `readme-filepath` | default `./README.md` |
| `enable-url-completion` | makes relative URLs absolute; default `false` |
| `image-extensions` | what counts as an image; default `bmp,gif,jpg,jpeg,png,svg,webp` |

Each input also has an environment variable alternative: `DOCKERHUB_USERNAME` or `DOCKER_USERNAME`, `DOCKERHUB_PASSWORD` or `DOCKER_PASSWORD`, `DOCKERHUB_REPOSITORY` or `DOCKER_REPOSITORY`, `SHORT_DESCRIPTION`, `README_FILEPATH`, `ENABLE_URL_COMPLETION` and `IMAGE_EXTENSIONS`.

The action talks to `https://hub.docker.com`. To run it without Docker Hub, node1 points `hub.docker.com` to `127.0.0.1` for the run, where a small HTTPS server with a lab certificate answers and logs each request with the secrets replaced by `<redacted>`. act passes the lab CA to the action's Node.js with `--env NODE_EXTRA_CA_CERTS=…`. The README has an image, two relative links and an anchor:

```console runnable
$ grep hub.docker.com /etc/hosts
127.0.0.1 hub.docker.com
$ cat README.md
# lab/app

A tiny image that says which architecture it was built for.

![the platforms](docs/platforms.png)

Read [the usage notes](docs/usage.md) or jump to [running it](#running-it).

## Running it

    docker run --rm lab/app
```

The workflow is the docs' step with `repository: lab/app` and `short-description: A tiny image that says which architecture it was built for`:

```console runnable
$ act push --env NODE_EXTRA_CA_CERTS=/home/learner/lab/ci/hub/ca.pem --var DOCKERHUB_USERNAME=lab -s DOCKERHUB_TOKEN=labtoken > ../hub.log 2>&1; echo "exit $?"
exit 0
$ grep -E "Run Main|GoGitActionCache fetch|  \| |Job " ../hub.log
[ci/docker] GoGitActionCache fetch https://github.com/peter-evans/dockerhub-description with ref e98e4d1628a5f3be2be7c231e50981aee98723ae at /home/learner/.cache/act/peter-evans-dockerhub-description.git
[ci/docker] GoGitActionCache fetch https://github.com/peter-evans/dockerhub-description with ref e98e4d1628a5f3be2be7c231e50981aee98723ae at /home/learner/.cache/act/peter-evans-dockerhub-description.git resolved to e98e4d1628a5f3be2be7c231e50981aee98723ae
[ci/docker] ⭐ Run Main Checkout
[ci/docker] ⭐ Run Main Update repo description
[ci/docker]   | Reading description source file
[ci/docker]   | (node:16218) [DEP0040] DeprecationWarning: The `punycode` module is deprecated. Please use a userland alternative instead.
[ci/docker]   | (Use `node --trace-deprecation ...` to show where the warning was created)
[ci/docker]   | Acquiring token
[ci/docker]   | (node:16218) [DEP0169] DeprecationWarning: `url.parse()` behavior is not standardized and prone to errors that have security implications. Use the WHATWG URL API instead. CVEs are not issued for `url.parse()` vulnerabilities.
[ci/docker]   | Sending PATCH request
[ci/docker]   | Request successful
[ci/docker] 🏁  Job succeeded
$ cat ../requests.log
POST /v2/users/login
  username: lab
  password: <redacted>
PATCH /v2/repositories/lab/app
  Authorization: JWT <token>
  full_description:
    | # lab/app
    | 
    | A tiny image that says which architecture it was built for.
    | 
    | ![the platforms](docs/platforms.png)
    | 
    | Read [the usage notes](docs/usage.md) or jump to [running it](#running-it).
    | 
    | ## Running it
    | 
    |     docker run --rm lab/app
  description: A tiny image that says which architecture it was built for
```

- **`GoGitActionCache fetch …`**: act clones the action from GitHub at the pinned commit.
- **`Reading description source file`, `Acquiring token`, `Sending PATCH request`, `Request successful`** are the action's four steps. The two `DeprecationWarning` lines come from its bundled libraries on the runner's Node.js.
- **`POST /v2/users/login`** with `username` and `password` gets a token, sent back as **`Authorization: JWT <token>`**.
- **`PATCH /v2/repositories/lab/app`** sets `full_description` (the README, unchanged) and `description` (the short description). A step without `short-description` sends only `full_description` (from the source), leaving the current one alone.

The Docker Hub API reference marks `POST /v2/users/login` as deprecated: "Deprecated: Use [Create access token] instead", which is `POST /v2/auth/token` with `identifier` and `secret`. The newer release of the action uses it. Pinned to v5.0.0, with `enable-url-completion: false` added:

```console runnable
$ tail -8 .github/workflows/ci.yml
      - name: Update repo description
        uses: peter-evans/dockerhub-description@1b9a80c056b620d92cedb9d9b5a223409c68ddfa # v5.0.0
        with:
          username: ${{ vars.DOCKERHUB_USERNAME }}
          password: ${{ secrets.DOCKERHUB_TOKEN }}
          repository: lab/app
          short-description: A tiny image that says which architecture it was built for
          enable-url-completion: false
$ act push --env NODE_EXTRA_CA_CERTS=/home/learner/lab/ci/hub/ca.pem --var DOCKERHUB_USERNAME=lab -s DOCKERHUB_TOKEN=labtoken > ../hub5.log 2>&1; echo "exit $?"
exit 0
$ grep -E "Run Main|  \| |Job " ../hub5.log
[ci/docker] ⭐ Run Main Checkout
[ci/docker] ⭐ Run Main Update repo description
[ci/docker]   | Reading description source file
[ci/docker]   | Acquiring token
[ci/docker]   | Sending PATCH request
[ci/docker]   | Request successful
[ci/docker] 🏁  Job succeeded
$ cat ../requests.log
POST /v2/auth/token
  identifier: lab
  secret: <redacted>
PATCH /v2/repositories/lab/app
  Authorization: Bearer <token>
  full_description:
    | # lab/app
    | 
    | A tiny image that says which architecture it was built for.
    | 
    | ![the platforms](https://github.com/lab/app/raw/main/docs/platforms.png)
    | 
    | Read [the usage notes](https://github.com/lab/app/blob/main/docs/usage.md) or jump to [running it](https://github.com/lab/app/blob/main/README.md#running-it).
    | 
    | ## Running it
    | 
    |     docker run --rm lab/app
  description: A tiny image that says which architecture it was built for
```

- **`POST /v2/auth/token`** with `identifier` and `secret`, and **`Authorization: Bearer`**: v5 uses the current endpoint. v5 also runs on Node.js 24 (`using: 'node24'`), v4 on Node.js 20, which is why the deprecation warnings are gone.
- **The URLs were completed**, although the step says `enable-url-completion: false`. The action reads the input with (from the source, the same line in v4.0.0 and v5.0.0):

```js
enableUrlCompletion: Boolean(core.getInput('enable-url-completion')),
```

`core.getInput` returns the text `"false"`, and in JavaScript `Boolean("false")` is `true`: any non-empty string is. Only an absent or empty input means `false`. To turn completion off, leave the input out; to turn it on, any value works.

What completion does, from the source: the prefix is `${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}`, then `/raw/<GITHUB_REF_NAME>/` for images (by `image-extensions`), `/blob/<GITHUB_REF_NAME>/` for other relative links, and `/blob/<GITHUB_REF_NAME>/README.md` before an anchor. act filled those from the checkout: `https://github.com/lab/app`, branch `main`. Docker Hub does not host a repository's files, so on Docker Hub relative links and images break; completion points them at GitHub.

A wrong token fails at the first request:

```console runnable
$ act push --env NODE_EXTRA_CA_CERTS=/home/learner/lab/ci/hub/ca.pem --var DOCKERHUB_USERNAME=lab -s DOCKERHUB_TOKEN=wrong > ../hub-wrong.log 2>&1; echo "exit $?"
exit 1
$ grep -E "Run Main|  \| |error|Job " ../hub-wrong.log
[ci/docker] ⭐ Run Main Checkout
[ci/docker] ⭐ Run Main Update repo description
[ci/docker]   | Reading description source file
[ci/docker]   | Acquiring token
[ci/docker]   ❗  ::error::Unexpected response: 401 Unauthorized
[ci/docker] 🏁  Job failed
Error: Job 'docker' failed
$ cat ../requests.log
POST /v2/auth/token
  identifier: lab
  secret: <redacted>
```

And the limits, from the source: the short description is cut to 100 bytes and the README to 25,000 bytes, each with a warning, and the step still succeeds:

```console runnable
$ grep -o "short-description: .*" .github/workflows/ci.yml | cut -d" " -f2- | wc -c
104
$ act push --env NODE_EXTRA_CA_CERTS=/home/learner/lab/ci/hub/ca.pem --var DOCKERHUB_USERNAME=lab -s DOCKERHUB_TOKEN=labtoken > ../hub-long.log 2>&1; echo "exit $?"
exit 0
$ grep -E "warning|Request" ../hub-long.log
[ci/docker]   🚧  ::warning::The short description exceeds DockerHub's limit and has been truncated to 100 bytes.
[ci/docker]   | Request successful
$ grep "  description:" ../requests.log
  description: A tiny image that says which architecture it was built for, on amd64 and arm64, built by GitHub Acti
```

`wc -c` counts the newline too, so the text is 103 bytes, and the last three, `ons`, were cut. The cut is in bytes, not characters, so a description with multi-byte characters loses fewer letters.

Afterwards `hub.docker.com` goes back to normal on node1:

```console runnable
$ grep -c hub.docker.com /etc/hosts
0
```

```quiz
id: url-completion-false
question: "A dockerhub-description step sets `enable-url-completion: false`. What happens to the README's relative links?"
options:
  - text: "They are made absolute: the action reads the input with `Boolean()`, and the string \"false\" is true"
    correct: true
  - "They are left as they are"
  - "The step fails because the input expects a boolean"
  - "They are removed from the description"
explain: "Leave the input out to keep links as they are. Any non-empty value turns completion on."
```

```quiz
id: hub-token-endpoint
question: "Which Docker Hub endpoint does dockerhub-description v5 use to get its token, and which one is deprecated?"
options:
  - text: "`POST /v2/auth/token` (identifier, secret); `POST /v2/users/login` is deprecated"
    correct: true
  - "`POST /v2/users/login`; `POST /v2/auth/token` is deprecated"
  - "It sends the password with every PATCH request"
  - "It uses `docker login` and reads `config.json`"
explain: "v4.0.0, the version the docs pin, still uses `/v2/users/login` and sends the token as `JWT`; v5 uses `/v2/auth/token` and `Bearer`."
```

## Which way to use

```diagram registry-copy-paths
Three ways to get one image into two registries: BuildKit pushes it to each; imagetools create copies it through the client; oras cp -r also takes the digest's referrers and writes the fallback tag.
```

| | Every tag in build-push-action | `imagetools create` after the push | `oras cp -r` |
| --- | --- | --- | --- |
| Who uploads | the builder | the buildx client on the runner | the oras client |
| Layers | uploaded from the builder to each registry | read from the first registry, written to the second | the same |
| Digest in the second registry | same | same for an index; a new index for a single manifest unless `--prefer-index=false` | same |
| Attestation manifests | in the index | copied | copied |
| Signatures on the index | none yet | not looked up | copied, fallback tag written |
| Signatures on platform manifests | none yet | looked up; not linked in a registry without the referrers API | not followed |
| Other options | | `--platform`, `--annotation`, `--metadata-file`, `--dry-run` | |
| Needs | logins to both before the build | logins to both on the runner | logins to both |

```command
id: imagetools-copy
question: Copy the image `localhost:5000/lab/app:1.0.0` to `localhost:5001/lab/app:1.0.0` with Buildx.
accept:
  - docker buildx imagetools create --tag localhost:5001/lab/app:1.0.0 localhost:5000/lab/app:1.0.0
  - docker buildx imagetools create -t localhost:5001/lab/app:1.0.0 localhost:5000/lab/app:1.0.0
  - docker buildx imagetools create localhost:5000/lab/app:1.0.0 --tag localhost:5001/lab/app:1.0.0
  - docker buildx imagetools create localhost:5000/lab/app:1.0.0 -t localhost:5001/lab/app:1.0.0
pattern: '^docker buildx imagetools create ((--tag|-t)[ =]localhost:5001/lab/app:1\.0\.0 localhost:5000/lab/app:1\.0\.0|localhost:5000/lab/app:1\.0\.0 (--tag|-t)[ =]localhost:5001/lab/app:1\.0\.0)$'
```

```mistakes Common mistakes
- **Reading the registries after the job with the job's logins.** login-action's post step logs out; log in again, or set `logout: false` knowingly (and clean up on self-hosted runners).
- **Copying without a login to the destination.** `imagetools create` runs in the client and needs credentials for both registries on the runner.
- **Expecting `imagetools create` to keep a single manifest's digest.** It wraps it in an index unless `--prefer-index=false`.
- **Expecting signatures to follow `imagetools create`.** Signatures on the index are never looked up, and on registries without the referrers API the copied ones are not linked. Use `oras cp -r` for the signed digest, or sign after the copy.
- **Mixing `registry-auth` with `registry`, `username`, `password`, `scope` or `ecr`.** The step fails; put every login in the list.
- **Writing scope actions in capitals, or with a path.** `lab/app@push` or `lab/app@pull,push`; nothing that leaves the Buildx config folder.
- **Using `scope` with a Basic-auth registry, or for `docker push`.** Only Buildx reads scoped logins, and only for token registries.
- **Setting `enable-url-completion: false`.** It turns completion on; leave the input out.
- **Using the account password for Docker Hub.** Use a personal access token with the scopes the action needs.
```

## Practice

```exercise
id: push-and-copy
title: Push once, copy to a mirror
prompt: |
  `~/lab/ci/multireg` is a Git repository with a `Dockerfile`. Two registries need a login: `localhost:5000` (the variable `REGISTRY_USER` and the secret `REGISTRY_PASSWORD`) and `localhost:5001` (the variable `MIRROR_USER` and the secret `MIRROR_PASSWORD`).

  Write `.github/workflows/ci.yml` with one job, `docker`, on `ubuntu-latest` for pushes, that:

  - checks out the repository
  - logs in to both registries in **one** login-action step
  - sets up Buildx with a builder that can reach registries on `localhost`
  - builds the folder for `linux/amd64` and `linux/arm64` and pushes it to `localhost:5000/lab/app:1.0.0` only
  - copies that image to `localhost:5001/lab/app:1.0.0` with Buildx, without building again

  The checker runs `actionlint`, then `act push` in the folder with the variables and secrets set, which leaves its output in `/tmp/act-multireg.log`.
file: /home/learner/lab/ci/multireg/.github/workflows/ci.yml
lang: yaml
starter: |
  name: ci

  on:
    push:

  jobs:
    docker:
      runs-on: ubuntu-latest
      steps:
        - uses: actions/checkout@v7
lint:
  - name: It logs in with registry-auth
    match: 'registry-auth'
  - name: It copies with imagetools create
    match: 'imagetools create'
setup: |
  @include shared/multireg.sh
before: |
  docker rm -f -v registry registry2 >/dev/null 2>&1
  @include shared/multireg.sh
  act push --var REGISTRY_USER=ci -s REGISTRY_PASSWORD=ci-pass --var MIRROR_USER=mirror -s MIRROR_PASSWORD=mirror-pass > /tmp/act-multireg.log 2>&1; echo $? > /tmp/act-multireg.exit
checks:
  - name: actionlint finds nothing
    run: cd /home/learner/lab/ci/multireg && actionlint && echo clean
    expect: clean
  - name: act push succeeds
    run: |
      c=$(cat /tmp/act-multireg.exit); echo "$c"
      [ "$c" = 0 ] || grep -aE 'Job failed|::error|❌|Error: ' /tmp/act-multireg.log | tail -4
    expect: "0"
  - name: One step logged in to both registries
    run: grep -c "::group::Login to localhost:500[01]" /tmp/act-multireg.log
    expect: "2"
  - name: The build pushed to localhost:5000 only
    run: |
      l=$(grep -o "docker buildx build .*" /tmp/act-multireg.log)
      echo "$l" | grep -q -- "--tag localhost:5000/lab/app:1.0.0" && ! echo "$l" | grep -q "localhost:5001" && echo first-only
    expect: first-only
  - name: Both registries hold the same index
    run: |
      d() { curl -s -o /dev/null -D - -u "$1" -H "Accept: application/vnd.oci.image.index.v1+json" "http://$2/v2/lab/app/manifests/1.0.0" | tr -d '\r' | sed -n 's/^[Dd]ocker-[Cc]ontent-[Dd]igest: //p'; }
      a=$(d ci:ci-pass localhost:5000); b=$(d mirror:mirror-pass localhost:5001)
      [ -n "$a" ] && [ "$a" = "$b" ] && echo same
    expect: same
  - name: The mirror's copy has both platforms
    run: |
      curl -s -u mirror:mirror-pass -H "Accept: application/vnd.oci.image.index.v1+json" localhost:5001/v2/lab/app/manifests/1.0.0 | jq -r '[.manifests[].platform | select(.os == "linux") | .architecture] | sort | join(",")'
    expect: amd64,arm64
solution: |
  name: ci

  on:
    push:

  jobs:
    docker:
      runs-on: ubuntu-latest
      steps:
        - uses: actions/checkout@v7

        - name: Login to both registries
          uses: docker/login-action@v4
          with:
            registry-auth: |
              - registry: localhost:5000
                username: ${{ vars.REGISTRY_USER }}
                password: ${{ secrets.REGISTRY_PASSWORD }}
              - registry: localhost:5001
                username: ${{ vars.MIRROR_USER }}
                password: ${{ secrets.MIRROR_PASSWORD }}

        - name: Set up Docker Buildx
          uses: docker/setup-buildx-action@v4
          with:
            driver-opts: network=host

        - name: Build and push
          uses: docker/build-push-action@v7
          with:
            context: .
            platforms: linux/amd64,linux/arm64
            push: true
            tags: localhost:5000/lab/app:1.0.0

        - name: Copy to the mirror
          run: docker buildx imagetools create --tag localhost:5001/lab/app:1.0.0 localhost:5000/lab/app:1.0.0
```
