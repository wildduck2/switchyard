---
id: build-cloud
title: Docker Build Cloud
summary: "Docker Build Cloud runs BuildKit for you, on machines of each architecture, with one cache for the whole team. You build with the same commands; what changes is where the work happens and what has to travel over the network. Learn what it offloads, how to connect to it, where the time goes, and when it pays off."
minutes: 9
sandbox: none
objectives:
  - Explain what Build Cloud runs, where, and what it shares between a team's builds
  - Connect a cloud builder and use it for one build, or for every build
  - Keep context uploads and image loads from eating the time it saves
  - Decide when Build Cloud pays off and when a local or self-hosted builder fits better
sources:
  - title: Docker Build Cloud
    url: https://docs.docker.com/build-cloud/
  - title: Docker Build Cloud setup
    url: https://docs.docker.com/build-cloud/setup/
  - title: Building with Docker Build Cloud
    url: https://docs.docker.com/build-cloud/usage/
resources:
  - title: "Optimize for building in the cloud"
    url: https://docs.docker.com/build-cloud/optimization/
    kind: docs
    note: "What makes remote builds slow, and the ignore files, base images and stages that help."
  - title: "Build Cloud in CI"
    url: https://docs.docker.com/build-cloud/ci/
    kind: docs
    note: "Connecting a cloud builder from GitHub Actions and other CI systems."
---

## A builder you do not run

A `docker-container` builder runs BuildKit in a container on your machine; a `remote` builder runs it wherever you put it. **Build Cloud** is BuildKit that Docker runs: each cloud builder is its own Amazon EC2 instance, in the US East region, used by one organization. You still type `docker buildx build`; Buildx sends the build there instead.

What that brings:

- **Native amd64 and arm64.** A multi-platform build runs each platform on a machine of that architecture, without QEMU.
- **One cache for the team.** Every build on the builder, from any laptop or CI job, reuses the layers any other build made.
- **Shared history.** Build records are visible to everyone who uses the builder, so a teammate can look at a failed build without being sent its logs.

What it costs: a Docker subscription (a Personal account gets a trial), the build context going up over the network, and results coming back over it.

## Connecting a builder

A builder is created in the Build Cloud dashboard. Then, signed in:

```sh
docker login
docker buildx create --driver cloud ORG/BUILDER
```

Buildx names the local endpoint `cloud-ORG-BUILDER`: `acme/default` becomes `cloud-acme-default`. It is used like any builder from [[buildkit-builds]]:

```sh
# one build
docker buildx build --builder cloud-acme-default -t acme/api:1 .
# every docker buildx build from now on, in every context
docker buildx use cloud-acme-default --global
# and back to the local builder
docker buildx use default
```

`docker compose build` uses the selected builder too. Plain `docker build` does not: it always uses `default`, unless `--builder` or `BUILDX_BUILDER` says otherwise.

## Results, and where the time goes

A cloud builder is not the Engine's image store, so the result has to be sent somewhere:

| You add | You get |
| --- | --- |
| nothing | an untagged result left in the cloud cache |
| `--tag`, single platform | the image loaded into your Engine, over the network |
| `--push` | the image sent from the builder straight to the registry |
| `--output type=cacheonly` | nothing but a warmer cache |

A multi-platform build must list every platform, `--platform linux/amd64,linux/arm64`; without it, the builder targets your machine's platform. Such a build ends with `--push`, or with `cacheonly` to warm the cache.

The network is where remote builds lose time:

- **The context goes up.** Everything the ignore file does not exclude is uploaded: `.git`, `node_modules` and build output belong in `.dockerignore`.
- **Images come down.** Loading a large image back takes as long as downloading it. `--push` avoids that.
- **Downloads are faster on the builder.** `ADD https://…` or `curl` in a `RUN` fetches over the data centre's connection instead of your uplink.
- **Parallel tools use the machine.** Multi-stage builds run independent stages at once, and `make --jobs` uses more than one core.

```quiz
id: cloud-multi
question: "You build `--platform linux/amd64,linux/arm64 -t acme/api:2` on a cloud builder, with no other output option. Where is the image?"
options:
  - text: "Nowhere you can run it: a multi-platform result is not loaded, so it needs `--push`"
    correct: true
  - text: "In your Engine, like a single-platform build with a tag"
    why: "A tag loads a single-platform result only."
  - text: "Pushed to Docker Hub as acme/api:2"
    why: "Nothing is pushed without `--push`."
  - text: "The build fails, because a cloud builder cannot build two platforms"
    why: "Each platform runs natively on a machine of its own architecture."
explain: "`--push` sends it from the builder to the registry; `--output type=cacheonly` only warms the cache."
```

## Shared means shared

The cache and the history are the team's, which has consequences:

- **Build arguments stay in the cache and show in attestations.** Pass credentials with `--secret` or `--ssh`, as in [[buildkit-builds]]; secret mounts never leave the build.
- **`docker buildx prune` clears everyone's cache**, not just yours. Build Cloud collects old cache by itself when its storage fills, and `docker buildx du` shows what it holds.
- **The network must reach it.** Firewalls have to allow `build-cloud.docker.com`, `auth.docker.io` and `hub.docker.com`.

## When it pays off

Build Cloud fits when builds are slow on the machines that run them, when you publish amd64 and arm64 images and do not want to emulate one of them, and when a team or a CI system rebuilds the same project many times and can share one cache. It fits less when the context is huge and every build loads its image back, when builds must stay on your own network, or when a `docker-container` builder on a large machine, or a `remote` builder you host, already gives you a shared cache.

```quiz
id: cloud-prune
question: A teammate runs `docker buildx prune` on the team's cloud builder. What happens?
options:
  - text: The cache is cleared for everyone who uses the builder
    correct: true
  - text: Only the teammate's own cache entries are removed
    why: "There is one cache per builder, shared by all its users."
  - text: Nothing, because Build Cloud manages its cache by itself
    why: "It collects old cache on its own, but a manual prune still clears it."
  - text: The builder is deleted
    why: "`docker buildx rm` removes a builder; prune only clears its cache."
explain: "Leave the cloud cache to Build Cloud's own collection, and check it with `docker buildx du`."
```

## Practice

Build Cloud needs a Docker account with access to it, so this lesson has no sandbox tasks. If you have access, try it on a project of your own:

```checklist
id: try-build-cloud
title: A build in the cloud
intro: "On a project you build often, with a Docker account that has Build Cloud."
items:
  - id: builder
    text: "Create a builder in the Build Cloud dashboard and connect it with `docker buildx create --driver cloud ORG/BUILDER`."
  - id: ignore
    text: "Check `.dockerignore`: `.git`, dependency folders and build output are not uploaded."
  - id: time
    text: "Time one build locally and one with `--builder cloud-ORG-BUILDER`, then run each a second time to see the cache."
  - id: multi
    text: "Build `--platform linux/amd64,linux/arm64` with `--push`, and compare with the same build under emulation."
  - id: back
    text: "Switch back with `docker buildx use default`, and check the `*` in `docker buildx ls`."
```

```mistakes Common mistakes
- **Loading every result back.** Push multi-platform and large images from the builder instead.
- **Uploading the whole repository.** Without a good `.dockerignore`, the context upload can take longer than the build.
- **Passing credentials as build arguments.** They stay in a cache the whole team can read.
- **Pruning a shared builder.** It clears the cache for everyone.
```
