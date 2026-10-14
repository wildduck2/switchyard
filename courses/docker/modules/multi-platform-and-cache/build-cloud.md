---
id: build-cloud
title: Docker Build Cloud
summary: "Docker Build Cloud runs BuildKit for you, on an amd64 and an arm64 machine per builder, with one cache and one build history for the whole team. You build with the same commands; what changes is where the work happens and what travels over the network. This lesson runs Buildx's real cloud driver against a local stand-in for Docker's servers, so every request, error and result below is real: connecting a builder, how results come back, which builder `docker build` picks, what a teammate can see, and how CI, the dashboard settings and the firewall fit in."
minutes: 35
objectives:
  - Explain what Build Cloud runs, where, and what it shares between a team's builds
  - Connect a cloud builder, read what Buildx stores and asks Docker's servers for, and remove it
  - Know which outputs load an image, push it or leave it in the cloud cache, and what each sends over the network
  - Choose the builder for one build, for every `docker buildx build`, and for `docker build` and Compose, and switch back
  - Keep secrets, context uploads and cache pruning from hurting the rest of the team
  - Set Build Cloud up in CI, behind a firewall and in the dashboard's builder settings
sources:
  - title: Docker Build Cloud
    url: https://docs.docker.com/build-cloud/
  - title: Docker Build Cloud setup
    url: https://docs.docker.com/build-cloud/setup/
  - title: Building with Docker Build Cloud
    url: https://docs.docker.com/build-cloud/usage/
  - title: Use Docker Build Cloud in CI
    url: https://docs.docker.com/build-cloud/ci/
  - title: Builder settings
    url: https://docs.docker.com/build-cloud/builder-settings/
  - title: Optimize for building in the cloud
    url: https://docs.docker.com/build-cloud/optimization/
  - title: Docker Build Cloud release notes
    url: https://docs.docker.com/build-cloud/release-notes/
  - title: Cloud driver
    url: https://docs.docker.com/build/builders/drivers/cloud/
resources:
  - title: "Buildx cloud driver source"
    url: https://github.com/docker/buildx/tree/master/driver/cloud
    kind: reference
    note: "factory.go holds the service addresses and driver options, create.go the node lookup, login.go the tokens, driver.go the health check and the cloud pull."
  - title: "Build variables: BUILDX_BUILDER"
    url: https://docs.docker.com/build/building/variables/#buildx_builder
    kind: docs
    note: "The variable that picks the builder for docker build, docker buildx build and Compose."
  - title: "Load results from Docker Build Cloud"
    url: https://docs.docker.com/build/exporters/#load-results-from-docker-build-cloud
    kind: docs
    note: "The exporters page's rules for loading results from a cloud builder."
  - title: "Docker Build Cloud roles and permissions"
    url: https://docs.docker.com/security/roles-and-permissions/core-roles/#docker-build-cloud
    kind: docs
    note: "Which organization roles can create builders, change settings and build."
---

## A builder you do not run

The `docker` driver runs BuildKit inside the Engine, a `docker-container` builder runs it in a container on your machine, and a `remote` builder runs it wherever you put it (this module's lesson on build drivers covers all three). **Docker Build Cloud** is BuildKit that Docker runs for you. In the docs' words, it "is a service that lets you build your container images faster, both locally and in CI. Builds run on cloud infrastructure optimally dimensioned for your workloads, no configuration required. The service uses a remote build cache, ensuring fast builds anywhere and for all team members" (from the docs).

You still type `docker buildx build`. "The difference is in where and how that build gets executed" (from the docs): the build request goes to a BuildKit instance in the cloud instead of the one bundled with the Engine, "All data is encrypted in transit", and the remote builder "sends the resulting build output to the destination that you specify. For example, back to your local Docker Engine image store, or to an image registry" (from the docs).

The docs list three benefits: improved build speed, a shared build cache, and native multi-platform builds. What that means in practice:

- **Native amd64 and arm64.** Each cloud builder has a `linux/amd64` node and a `linux/arm64` node, so a two-platform build runs each half on a machine of that architecture, without QEMU.
- **One cache for the team.** Every build on the builder, from any laptop or CI job, reuses the layers any other build made.
- **One history for the team.** Build records, logs and build arguments are visible to everyone who uses the builder.

How it is isolated: "Each cloud builder provisioned to an organization is completely isolated to a single Amazon EC2 instance, with a dedicated EBS volume for build cache, and encryption in transit. That means there are no shared processes or data between cloud builders" (from the docs). And one limit: "Docker Build Cloud is only available in the US East region" (from the docs).

### Getting access

You need a Docker account, and then one of two things (from the docs):

- "Users with a free Personal account can opt-in to a 7-day free trial, with the option to subscribe for access", started from the Docker Build Cloud Dashboard at `app.docker.com/build`.
- "All users with a paid Docker subscription have access to Docker Build Cloud included with their Docker suite of products."

Builders are created in that dashboard, per organization. Who may create builders, change their settings or only build with them is set by the organization's roles, listed on the roles and permissions page in the resources.

### Prerequisites

"Install Docker Desktop version 4.26.0 or later, or Buildx version 0.37.0 or later" (from the docs). Buildx 0.37.0 is the first release whose standard build contains the `cloud` driver; before it, the driver shipped only in Docker Desktop's own Buildx. Without Desktop, check the version, and if it is older, install Buildx as a CLI plugin from its GitHub releases:

```console runnable
$ docker buildx version
github.com/docker/buildx v0.37.1 0b265a9f62db554fa9aba6dd19e1bd5704bc7d8a
```

The sandbox has v0.37.1, and `cloud` is among the drivers `docker buildx create` accepts:

```console runnable
$ docker buildx create --help | grep -A1 -- "--driver string"
      --driver string             Driver to use (available: "cloud",
                                  "docker-container", "kubernetes", "remote")
```

`docker` is not in the list because it cannot be created: each Docker context already has one `docker` builder.

## How this lesson reaches Build Cloud

A real cloud builder needs a Docker account with Build Cloud, and this course never signs in to Docker's services for you. So the sandbox runs **Buildx's real cloud driver against a stand-in** for Docker's servers, on the node itself. Everything Buildx, the Engine and BuildKit print below is real; only the servers they talk to are local.

What the cloud driver talks to is written in its source, `driver/cloud/factory.go` of Buildx v0.37.1:

```go
const (
	DriverName      = "cloud"
	AuthHost        = "https://auth.docker.io"
	ProxyAddress    = "tcp://build-cloud.docker.com:443"
	RegistryAddress = "build-cloud.docker.com:443"
	HealthAddress   = "https://build-cloud.docker.com:443/v2/"
```

and `create.go` adds `hubHostDefault = "https://hub.docker.com"` (from the source). Five services, then:

| Service | Real address | Used for | Stand-in |
| --- | --- | --- | --- |
| Docker Hub's API | `https://hub.docker.com` | Trading your Docker login for a Hub token, and listing the builder's nodes | Python server on `localhost:8081` |
| Auth server | `https://auth.docker.io` | Trading your Docker login for a token that may build on one node | Python server on `localhost:8082` |
| Build proxy | `tcp://build-cloud.docker.com:443` | BuildKit's gRPC API: the build itself | Two BuildKit daemons, `127.0.0.1:12341` and `12342` |
| Cloud registry | `build-cloud.docker.com:443` | Serving built images to your Engine, and the health check on `/v2/` | Python server on `localhost:5055` |

The driver accepts options, all starting with `internal.`, that replace these addresses. The docs mention none of them, and the source marks the TLS ones as "only intended for development and testing" (from the source). Even these refuse a host outside `localhost`, `docker.io` and `docker.com` (or their subdomains), unless the host name has no dot at all. The sandbox's containers:

```console runnable
$ docker ps --format "{{.Names}}  {{.Command}}" --no-trunc
registry  "/entrypoint.sh /etc/docker/registry/config.yml"
bc-arm64  "/usr/bin/buildkitd-entrypoint --addr tcp://127.0.0.1:12342"
bc-amd64  "/usr/bin/buildkitd-entrypoint --addr tcp://127.0.0.1:12341"
```

`bc-amd64` and `bc-arm64` are `moby/buildkit` containers playing the builder's two nodes, each listening on its own TCP port without TLS; `registry` is a plain registry on `localhost:5000` for the pushes later. The options that point the driver at the stand-in are kept in a shell variable, `STANDIN`, to keep the commands short:

```console runnable
$ echo "$STANDIN" | tr , "\n"
internal.auth.entry=localhost:5055
internal.hub.host=http://localhost:8081
internal.auth.host=http://localhost:8082
internal.tls.insecure=true
```

- `internal.auth.entry=localhost:5055`: whose saved `docker login` to use. The real default is `https://index.docker.io/v1/`, the entry `docker login` writes for Docker Hub.
- `internal.hub.host` and `internal.auth.host`: the Hub API and the auth server.
- `internal.tls.insecure=true`: plain HTTP and gRPC, since the stand-in has no certificates.

The node addresses (`internal.cloud.proxy.address` and the others) are not in the list: the driver gets them from the Hub API, as the next section shows.

Two things differ from the real service. The stand-in's `linux-amd64` node is a BuildKit on this arm64 machine, which runs amd64 steps under the QEMU emulation the Docker Desktop VM already has; Build Cloud's amd64 node is an amd64 machine. And the stand-in accepts any token it issued, without checking what it allows. As a guard, the sandbox shell also sets `HTTPS_PROXY` and `HTTP_PROXY` to a closed local port: Go never sends `localhost` through a proxy, so the stand-in works, while a request to any real Docker server would fail instead of leaving the machine.

## Connecting a builder

The docs' two steps are to sign in and to connect:

```sh
docker login
docker buildx create --driver cloud <ORG>/<BUILDER_NAME>
```

"Replace `<ORG>` with the Docker Hub namespace of your Docker organization (or your username if you are using a personal account), and `<BUILDER_NAME>` with the name you chose when creating the builder in the dashboard" (from the docs). For the organization `acme` and a builder named `default`, that is `docker buildx create --driver cloud acme/default`. And: "This command connects Buildx to an existing Docker Build Cloud builder. It does not create a new cloud builder. To add a new builder, use the Docker Build Cloud Dashboard" (from the docs).

Docker Desktop does the same from its settings: sign in with the **Sign in** button, open **Settings**, then the **Builders** tab, and under **Available builders** select **Connect to builder**.

### Without signing in

Skip the login, and the driver stops before it sends anything:

```console runnable
$ docker buildx create --driver cloud acme/default
ERROR: unknown builder: failed to fetch hub token: retrieving user credentials: no credentials found for https://index.docker.io/v1/
```

Read it from the inside out. `retrieving user credentials: no credentials found for https://index.docker.io/v1/`: the driver looked in the CLI's credential store for Docker Hub's entry and found nothing. `failed to fetch hub token`: without a login it cannot ask Docker Hub for a token. `unknown builder`: so it cannot look the builder up. The credential lookup is the first thing the driver does, so no request left the machine.

The endpoint must have exactly one slash:

```console runnable
$ docker buildx create --driver cloud acme
ERROR: builder should be in the format: <account>/<builder>
```

### Signing in and connecting

The stand-in's registry plays the part of Docker Hub's login, with the made-up account `lab-user` and the password `labtoken`:

```console runnable
$ echo labtoken | docker login localhost:5055 -u lab-user --password-stdin

WARNING! Your credentials are stored unencrypted in '/home/learner/.docker/config.json'.
Configure a credential helper to remove this warning. See
https://docs.docker.com/go/credential-store/

Login Succeeded
```

The warning means the password went into `~/.docker/config.json`, base64-encoded rather than encrypted, because no credential helper is set up; [[registries-and-distribution]] covers credential helpers. Now the connection:

```console runnable
$ docker buildx create --driver cloud --driver-opt "$STANDIN" acme/default
cloud-acme-default
```

Buildx prints the new builder's name. The cloud driver names it itself, in the source's words `DriverName + "-" + strings.ReplaceAll(strings.ToLower(builder), "/", "-")` (from the source): `cloud-`, then the endpoint in lower case with the slash turned into a dash. The docs call it `cloud-ORG-BUILDER_NAME`.

### What Buildx asked for

The stand-in logs one line per request: which server, the method and path, the credentials sent (passwords masked as `***`), and the status it answered. The log was empty before the `docker login`:

```console runnable
$ cat /home/learner/lab/bc/cloudsrv.log
registry GET /v2/ auth=- -> 401
registry GET /v2/ auth=Basic lab-user:*** -> 200
hub POST /v2/auth/token auth=- -> 200 identifier=lab-user
hub GET /v2/cloud-builds/accounts/acme/builder-groups/default/instances auth=Bearer hub-token-1 -> 200
registry GET /v2/ auth=- -> 401
registry GET /v2/ auth=- -> 401
auth GET /token?service=build.docker.com&scope=builder:acme/default_linux-amd64:build auth=Basic lab-user:*** -> 200
auth GET /token?service=build.docker.com&scope=builder:acme/default_linux-arm64:build auth=Basic lab-user:*** -> 200
```

Line by line:

1. `registry GET /v2/ auth=- -> 401`: `docker login` checks the registry without credentials, and the 401 tells it which kind to send.
2. `registry GET /v2/ auth=Basic lab-user:*** -> 200`: it sends the user and password, and they are accepted. That is all `docker login` does before saving them.
3. `hub POST /v2/auth/token ... identifier=lab-user`: `docker buildx create` begins. The driver posts the saved login, as JSON with an `identifier` and a `secret`, to Docker Hub's token endpoint, and gets a Hub token back.
4. `hub GET /v2/cloud-builds/accounts/acme/builder-groups/default/instances auth=Bearer hub-token-1`: with that token, it asks Docker Hub's Cloud Builds API for the nodes of the builder `acme/default`. This is the call that fails when the organization or builder does not exist.
5. The two `registry GET /v2/ auth=- -> 401` lines are the **health check**, one per node. The driver calls the cloud registry's `/v2/` without credentials and wants exactly a 401: "hit the /v2 to check if the registry is up" (from the source). A 401 proves the service answers; any other status marks the node as failing.
6. The two `auth GET /token?service=build.docker.com&scope=builder:acme/default_linux-...:build` lines: for each node, the driver trades the saved login, as HTTP Basic credentials, for a token whose scope is "build on this node". It sends that token with every gRPC call to BuildKit, and reuses it for a minute before asking again.

The node list is the heart of it. This is the arm64 entry the stand-in returned in step 4:

```console runnable
$ curl -s -H "Authorization: Bearer hub-token-1" localhost:8081/v2/cloud-builds/accounts/acme/builder-groups/default/instances | jq ".results[1]"
{
  "name": "linux-arm64",
  "platform": "linux/arm64",
  "endpoint": "cloud://acme/default_linux-arm64",
  "data_plane": {
    "name": "us-east-1",
    "display_name": "US East",
    "proxy_endpoint": "tcp://localhost:12342",
    "registry_endpoint": "http://localhost:5055",
    "health_endpoint": "http://localhost:5055/v2/"
  }
}
```

- `name`, `platform`: the node's name in Buildx and the one platform it builds natively.
- `endpoint`: `cloud://acme/default_linux-arm64`, the builder name plus `_` and the node's name. This is also the builder name in the token's scope.
- `data_plane`: where the node lives. `us-east-1` and `US East` match the docs' region; the three endpoints are where to send builds, where to pull results, and what to health-check. On the real service all three are `build-cloud.docker.com:443`.

### What Buildx stored

```console runnable
$ docker buildx ls
NAME/NODE            DRIVER/ENDPOINT                        STATUS    BUILDKIT   PLATFORMS
cloud-acme-default   cloud
 \_ linux-arm64       \_ cloud://acme/default_linux-arm64   running   v0.32.2    linux/amd64 (+2), linux/arm64*, linux/arm (+2), linux/ppc64le, (3 more)
 \_ linux-amd64       \_ cloud://acme/default_linux-amd64   running   v0.32.2    linux/amd64* (+2), linux/arm64, linux/arm (+2), linux/ppc64le, (3 more)
default*             docker
 \_ default           \_ default                            running   v0.33.0    linux/amd64 (+2), linux/arm64, linux/ppc64le, linux/s390x, (2 more)
```

One builder, `cloud-acme-default`, with the driver `cloud` and two nodes named after the node list. The arm64 node comes first, although the stand-in listed amd64 first: the driver moves nodes whose architecture matches the client's to the front, in the source's words "Bubble builders with arch matching local to the front" (from the source). `running` means the health check passed and BuildKit answered with its version, `v0.32.2` in the stand-in. In **PLATFORMS**, the `*` marks the platform the node was given, `linux/arm64*` and `linux/amd64*`: that is how Buildx routes each platform of a build to the right node. The other platforms are what that BuildKit could also build under emulation; Buildx prefers the node marked for a platform. `default*` still has the star in the NAME column: creating a builder does not select it.

The builder is a JSON file in Buildx's config directory:

```console runnable
$ jq ".Nodes[0]" ~/.docker/buildx/instances/cloud-acme-default
{
  "Name": "linux-arm64",
  "Endpoint": "cloud://acme/default_linux-arm64",
  "Platforms": [
    {
      "architecture": "arm64",
      "os": "linux"
    }
  ],
  "DriverOpts": {
    "internal.auth.entry": "localhost:5055",
    "internal.auth.host": "http://localhost:8082",
    "internal.cloud.health.address": "http://localhost:5055/v2/",
    "internal.cloud.proxy.address": "tcp://localhost:12342",
    "internal.cloud.registry.address": "http://localhost:5055",
    "internal.hub.host": "http://localhost:8081",
    "internal.tls.insecure": "true"
  },
  "Flags": null,
  "Files": null
}
```

Each node keeps the options given at creation plus the three `internal.cloud.*` addresses from the node list, and `Flags` and `Files` stay `null`: the cloud driver takes no BuildKit flags or config file. Nothing about the builder is stored in Build Cloud by this command, and nothing in Build Cloud is changed by `docker buildx rm` later.

`docker buildx inspect` shows the same, plus what BuildKit reports about itself:

```console runnable
$ docker buildx inspect cloud-acme-default | sed -n "1,18p"
Name:          cloud-acme-default
Driver:        cloud
Last Activity: 2026-09-30 11:32:56 +0000 UTC

Nodes:
Name:             linux-arm64
Endpoint:         cloud://acme/default_linux-arm64
Driver Options:   internal.cloud.registry.address="http://localhost:5055" internal.hub.host="http://localhost:8081" internal.tls.insecure="true" internal.auth.entry="localhost:5055" internal.auth.host="http://localhost:8082" internal.cloud.health.address="http://localhost:5055/v2/" internal.cloud.proxy.address="tcp://localhost:12342"
Status:           running
BuildKit version: v0.32.2
Platforms:        linux/arm64*, linux/amd64, linux/amd64/v2, linux/riscv64, linux/ppc64le, linux/s390x, linux/386, linux/arm/v7, linux/arm/v6
Labels:
 org.mobyproject.buildkit.worker.executor:         oci
 org.mobyproject.buildkit.worker.hostname:         node1
 org.mobyproject.buildkit.worker.network:          host
 org.mobyproject.buildkit.worker.oci.process-mode: sandbox
 org.mobyproject.buildkit.worker.selinux.enabled:  false
 org.mobyproject.buildkit.worker.snapshotter:      overlayfs
```

The Labels and the garbage collection rules that follow them are the stand-in BuildKit's own. On a real cloud builder they describe Docker's machines, and the cache size comes from the builder settings, below.

## Building on it

The docs' build command is the usual one plus `--builder`:

```sh
docker buildx build --builder cloud-<ORG>-<BUILDER_NAME> --tag <IMAGE> .
```

The project is a two-line Dockerfile that records the machine it ran on:

```dockerfile
FROM alpine
RUN uname -m > /arch
CMD ["cat", "/arch"]
```

The stand-in's log is emptied first, so that it shows only this build:

```console runnable
$ : > /home/learner/lab/bc/cloudsrv.log
$ docker buildx build --builder cloud-acme-default -t lab/app:1 --progress plain .
#0 building with "cloud-acme-default" instance using cloud driver

#1 [internal] load build definition from Dockerfile
#1 transferring dockerfile: 91B done
#1 DONE 0.0s

#2 [internal] load metadata for docker.io/library/alpine:latest
#2 DONE 0.4s

#3 [internal] load .dockerignore
#3 transferring context: 2B done
#3 DONE 0.0s

#4 [1/2] FROM docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6
#4 resolve docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6 done
#4 sha256:a9986cd6f37dbddae7862a6d4be71683472e7c2ea708e87db14f8a6393c00f00 4.19MB / 4.19MB 0.0s done
#4 extracting sha256:a9986cd6f37dbddae7862a6d4be71683472e7c2ea708e87db14f8a6393c00f00 0.1s done
#4 DONE 0.1s

#5 [2/2] RUN uname -m > /arch
#5 DONE 0.1s

#6 exporting to image
#6 exporting layers 0.0s done
#6 exporting manifest sha256:1447f9bbdd2326cf95887c131a9a5ff323403ce1cdd67fd6b99242faa9677364 done
#6 exporting config sha256:73a66a0cfb3544eab97f5ebde81668f0ad47cf4a461337eabe6a0764cc97211f done
#6 DONE 0.0s

#7 cloud pull
#7 pulling layer 11b8a4cd40b6 0.1s
#7 pulling layer a9986cd6f37d
#7 pulling layer 11b8a4cd40b6 0.1s done
#7 pulling layer a9986cd6f37d 0.1s done
#7 DONE 0.1s
```

- `#0 building with "cloud-acme-default" instance using cloud driver`: the first line of every Buildx build names the builder and its driver. It is how you check which builder a build really used.
- `#1` to `#5` ran on the arm64 node: no `--platform` was given, and "If you don't specify the platform, the cloud builder automatically builds for the architecture matching your local environment" (from the docs). What went up to it was the Dockerfile, `91B`, and the `.dockerignore` step's `2B`: there is no ignore file, and the Dockerfile copies nothing from the context.
- `#4` pulled alpine's arm64 layer, `a9986cd6f37d`, into the builder, not into your Engine.
- `#6 exporting to image` wrote the image into the builder's own store: manifest `1447f9bbdd23…`, config `73a66a0cfb35…`.
- `#7 cloud pull` is the cloud driver's own step: your Engine pulls the image from the cloud registry, layer by layer. Two layers: alpine's, and the one the `RUN` made, `11b8a4cd40b6`.

The image is in the Engine, with the manifest's digest as its ID, and it ran on arm64:

```console runnable
$ docker images lab/app
IMAGE       ID             DISK USAGE   CONTENT SIZE   EXTRA
lab/app:1   1447f9bbdd23       13.5MB         4.19MB
$ docker run --rm lab/app:1
aarch64
```

### How the image came back

The stand-in saw the pull:

```console runnable
$ cat /home/learner/lab/bc/cloudsrv.log
registry GET /v2/ auth=- -> 401
auth GET /token?service=build.docker.com&scope=builder:acme/default_linux-arm64:build auth=Basic lab-user:*** -> 200
registry HEAD /v2/acme/default_linux-arm64/manifests/sha256:1447f9bbdd2326cf95887c131a9a5ff323403ce1cdd67fd6b99242faa9677364 auth=Bearer bc-acme-default_linux-arm64 -> 200 application/vnd.oci.image.manifest.v1+json
registry GET /v2/acme/default_linux-arm64/manifests/sha256:1447f9bbdd2326cf95887c131a9a5ff323403ce1cdd67fd6b99242faa9677364 auth=Bearer bc-acme-default_linux-arm64 -> 200 application/vnd.oci.image.manifest.v1+json
registry GET /v2/acme/default_linux-arm64/blobs/sha256:73a66a0cfb3544eab97f5ebde81668f0ad47cf4a461337eabe6a0764cc97211f auth=Bearer bc-acme-default_linux-arm64 -> 200 application/octet-stream
registry GET /v2/acme/default_linux-arm64/blobs/sha256:11b8a4cd40b69f7b2c62c3fa2e0bdb1ff106034e1d89187fa680156467518a8c auth=Bearer bc-acme-default_linux-arm64 -> 200 application/octet-stream
registry GET /v2/acme/default_linux-arm64/blobs/sha256:a9986cd6f37dbddae7862a6d4be71683472e7c2ea708e87db14f8a6393c00f00 auth=Bearer bc-acme-default_linux-arm64 -> 200 application/octet-stream
```

The health check and a build token for the arm64 node, as before (a token lasts the driver a minute, so a new command asks again). Then it is the Engine, not Buildx, that talks to the cloud registry: a `HEAD` and a `GET` of the manifest by digest, then the config blob `73a66a0cfb35…` and the two layer blobs. It authenticates with `Bearer bc-acme-default_linux-arm64`, the same build token: the driver hands the Engine that token, in the source's words "Reuse the same token used for the build" (from the source), so your Engine can read what your build produced and nothing else. The repository path is the node's builder name, `acme/default_linux-arm64`.

In the source, the Engine pulls the reference `<registry>/<builder>@<digest>`, then tags it with your `-t` names and removes the temporary reference, which is why `docker images` shows only `lab/app:1`. Pulling with a registry token needs, on an Engine with the containerd image store, Engine 25.0 or later (Docker Desktop always qualifies); on an older one Buildx does not set up the cloud pull.

"Loading build results back to the client only pulls the layers that were changed compared to previous builds" (from the docs). A second version adds one step:

```console runnable
$ echo "RUN echo v2 > /version" >> Dockerfile
$ : > /home/learner/lab/bc/cloudsrv.log
$ docker buildx build --builder cloud-acme-default -t lab/app:2 --progress plain .
#0 building with "cloud-acme-default" instance using cloud driver

#1 [internal] load build definition from Dockerfile
#1 transferring dockerfile: 114B done
#1 DONE 0.0s

#2 [internal] load metadata for docker.io/library/alpine:latest
#2 DONE 0.4s

#3 [internal] load .dockerignore
#3 transferring context: 2B done
#3 DONE 0.0s

#4 [1/3] FROM docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6
#4 resolve docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6 done
#4 DONE 0.0s

#5 [2/3] RUN uname -m > /arch
#5 CACHED

#6 [3/3] RUN echo v2 > /version
#6 DONE 0.0s

#7 exporting to image
#7 exporting layers 0.0s done
#7 exporting manifest sha256:f7106d6042e03ad21ebc0a4bd9057d9064f41db1adbe34851a30d361712cc7a1 done
#7 exporting config sha256:e19b6312ebf6cecbbb5dfdb54d1e2e94c07de00c712d31f36beb5005af23a786 done
#7 DONE 0.0s

#8 cloud pull
#8 pulling layer c86e0be8b705
#8 pulling layer c86e0be8b705 0.0s done
#8 DONE 0.1s
```

`#5` is `CACHED`: the builder kept the `uname` layer from the first build. The cloud pull fetched one layer, `c86e0be8b705`, and the registry log agrees:

```console runnable
$ grep registry /home/learner/lab/bc/cloudsrv.log
registry GET /v2/ auth=- -> 401
registry HEAD /v2/acme/default_linux-arm64/manifests/sha256:f7106d6042e03ad21ebc0a4bd9057d9064f41db1adbe34851a30d361712cc7a1 auth=Bearer bc-acme-default_linux-arm64 -> 200 application/vnd.oci.image.manifest.v1+json
registry GET /v2/acme/default_linux-arm64/manifests/sha256:f7106d6042e03ad21ebc0a4bd9057d9064f41db1adbe34851a30d361712cc7a1 auth=Bearer bc-acme-default_linux-arm64 -> 200 application/vnd.oci.image.manifest.v1+json
registry GET /v2/acme/default_linux-arm64/blobs/sha256:e19b6312ebf6cecbbb5dfdb54d1e2e94c07de00c712d31f36beb5005af23a786 auth=Bearer bc-acme-default_linux-arm64 -> 200 application/octet-stream
registry GET /v2/acme/default_linux-arm64/blobs/sha256:c86e0be8b705a52248adbbcdafabfb61a6677b763de617431a9575520ba2ced8 auth=Bearer bc-acme-default_linux-arm64 -> 200 application/octet-stream
```

After the health check: the manifest, the new config `e19b6312ebf6…` and the new layer. Alpine's layer and the `uname` layer were already in the Engine, so it never asked for them. That is what makes loading tolerable over a slow link: only what changed comes down.

### One platform, the other node

`--platform linux/amd64` sends the whole build to the amd64 node:

```console runnable
$ docker buildx build --builder cloud-acme-default --platform linux/amd64 -t lab/app:amd64 --progress plain .
#0 building with "cloud-acme-default" instance using cloud driver

#1 [internal] load build definition from Dockerfile
#1 transferring dockerfile: 114B done
#1 DONE 0.0s

#2 [internal] load metadata for docker.io/library/alpine:latest
#2 DONE 0.4s

#3 [internal] load .dockerignore
#3 transferring context: 2B done
#3 DONE 0.0s

#4 [1/3] FROM docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6
#4 resolve docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6 done
#4 sha256:e2de96513ba9eb53b431787ec8a65cdde380ac4772a3e4c4b714dcfde2a102b5 3.85MB / 3.85MB 0.0s done
#4 extracting sha256:e2de96513ba9eb53b431787ec8a65cdde380ac4772a3e4c4b714dcfde2a102b5 0.0s done
#4 DONE 0.1s

#5 [2/3] RUN uname -m > /arch
#5 DONE 0.1s

#6 [3/3] RUN echo v2 > /version
#6 DONE 0.0s

#7 exporting to image
#7 exporting layers 0.0s done
#7 exporting manifest sha256:67b708d94d95e8dcacd437035719c26893ff2b61e97c6b7377b4eab5c267cc07 0.0s done
#7 exporting config sha256:c5fbb5473064cb8d08d6abfd9987c3763f18b3a7643ab51966d4158686a9ef50 done
#7 DONE 0.0s

#8 cloud pull
#8 pulling layer c86e0be8b705
#8 pulling layer c86e0be8b705 0.1s done
#8 pulling layer e2de96513ba9 0.1s done
#8 pulling layer 9f46be0bf550 0.1s done
#8 DONE 0.1s
$ docker run --rm --platform linux/amd64 lab/app:amd64
x86_64
```

`#4` pulled alpine's amd64 layer, `e2de96513ba9`, since this node had never built alpine. Neither `RUN` was cached: the arm64 node's cache is its own disk, and an amd64 build needs amd64 layers anyway. The cloud pull lists three layers: alpine's amd64 layer, the amd64 `uname` layer `9f46be0bf550`, and `c86e0be8b705`, the same digest as on arm64: `echo v2 > /version` writes the same bytes on both machines, so the layer is identical. And the image prints `x86_64`. `--platform linux/amd64` on `docker run` picks the amd64 image and silences the platform warning; on this arm64 machine it runs under emulation.

### Two platforms, and what the result needs

"To run multi-platform builds, you must specify all of the platforms that you want to build for using the `--platform` flag" (from the docs). With a tag and nothing else:

```console runnable
$ docker buildx build --builder cloud-acme-default --platform linux/amd64,linux/arm64 -t lab/app:multi --progress plain .
#0 building with "cloud-acme-default" instance using cloud driver

#1 [internal] load build definition from Dockerfile
#1 transferring dockerfile: 114B done
#1 DONE 0.0s

#2 [internal] load build definition from Dockerfile
#2 transferring dockerfile: 114B done
#2 DONE 0.0s

#3 [linux/amd64 internal] load metadata for docker.io/library/alpine:latest
#3 ...

#4 [linux/arm64 internal] load metadata for docker.io/library/alpine:latest
#4 DONE 0.4s

#5 [internal] load .dockerignore
#5 transferring context: 2B done
#5 DONE 0.0s

#6 [linux/arm64 1/3] FROM docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6
#6 resolve docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6 done
#6 DONE 0.0s

#7 [linux/arm64 2/3] RUN uname -m > /arch
#7 CACHED

#8 [linux/arm64 3/3] RUN echo v2 > /version
#8 CACHED

#3 [linux/amd64 internal] load metadata for docker.io/library/alpine:latest
#3 DONE 0.5s

#9 [internal] load .dockerignore
#9 transferring context: 2B done
#9 DONE 0.0s

#10 [linux/amd64 1/3] FROM docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6
#10 resolve docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6 done
#10 DONE 0.0s

#11 [linux/amd64 2/3] RUN uname -m > /arch
#11 CACHED

#12 [linux/amd64 3/3] RUN echo v2 > /version
#12 CACHED
WARNING: No output specified with cloud driver. Build result will only remain in the build cache. To push result image into registry use --push or to load image into docker use --load
```

Buildx split the build by the `*` platforms: the metadata and Dockerfile steps carry a `[linux/amd64 …]` or `[linux/arm64 …]` prefix, and the two halves ran at the same time, one on each node. The Dockerfile and context went to each node, so there are two `load build definition` and two `load .dockerignore` steps. Both `RUN` steps were `CACHED` on both nodes, and then nothing was exported: no `exporting to image`, no `cloud pull`. The warning says so: `No output specified with cloud driver. Build result will only remain in the build cache.` A tag loads only a single-platform build that runs on one node, as the docs put it: "If you use `--tag`, Buildx automatically loads the image when the build targets a single platform and runs on one cloud node" (from the docs). In the source, the check is literally `if opt.MultiDriver || len(opt.Platforms) > 1 { return nil }` (from the source).

Asking for the load explicitly does not help:

```console runnable
$ docker buildx build --builder cloud-acme-default --platform linux/amd64,linux/arm64 -t lab/app:both --load --progress plain .
ERROR: failed to build: oci for multi-node builds currently not supported
$ docker images lab/app
IMAGE           ID             DISK USAGE   CONTENT SIZE   EXTRA
lab/app:1       1447f9bbdd23       13.5MB         4.19MB
lab/app:2       f7106d6042e0       13.5MB         4.19MB
lab/app:amd64   67b708d94d95         13MB         3.85MB
```

`oci for multi-node builds currently not supported`: two nodes cannot produce one image to load, so the build fails before it starts, and no `lab/app:both` appears. A multi-platform image goes to a registry, which the docs show as:

```sh
docker buildx build --builder cloud-<ORG>-<BUILDER_NAME> \
  --platform linux/amd64,linux/arm64 \
  --tag <IMAGE> \
  --push .
```

Here, with the sandbox's registry:

```console runnable
$ docker buildx build --builder cloud-acme-default --platform linux/amd64,linux/arm64 -t localhost:5000/acme/app:2 --push --progress plain .
#0 building with "cloud-acme-default" instance using cloud driver

#1 [internal] load build definition from Dockerfile
#1 transferring dockerfile: 114B done
#1 DONE 0.0s

#2 [internal] load build definition from Dockerfile
#2 transferring dockerfile: 114B done
#2 DONE 0.0s

#3 [linux/amd64 internal] load metadata for docker.io/library/alpine:latest
#3 ...

#4 [linux/arm64 internal] load metadata for docker.io/library/alpine:latest
#4 DONE 0.4s

#5 [internal] load .dockerignore
#5 transferring context: 2B done
#5 DONE 0.0s

#6 [linux/arm64 1/3] FROM docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6
#6 resolve docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6 done
#6 DONE 0.0s

#7 [linux/arm64 2/3] RUN uname -m > /arch
#7 CACHED

#8 [linux/arm64 3/3] RUN echo v2 > /version
#8 CACHED

#3 [linux/amd64 internal] load metadata for docker.io/library/alpine:latest
#3 DONE 0.5s

#9 [internal] load .dockerignore
#9 transferring context: 2B done
#9 DONE 0.0s

#10 [linux/amd64 1/3] FROM docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6
#10 resolve docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6 done
#10 DONE 0.0s

#11 [linux/amd64 2/3] RUN uname -m > /arch
#11 CACHED

#12 [linux/amd64 3/3] RUN echo v2 > /version
#12 CACHED

#13 exporting to image
#13 exporting layers done
#13 exporting manifest sha256:67b708d94d95e8dcacd437035719c26893ff2b61e97c6b7377b4eab5c267cc07 done
#13 exporting config sha256:c5fbb5473064cb8d08d6abfd9987c3763f18b3a7643ab51966d4158686a9ef50 done
#13 exporting attestation manifest sha256:a33afc80e5d373803efa931bb98475b9fcee0348985d59ead69635c66c5a8812
#13 exporting attestation manifest sha256:a33afc80e5d373803efa931bb98475b9fcee0348985d59ead69635c66c5a8812 0.0s done
#13 exporting manifest list sha256:44b337dfaf8024eb6c42f7970e85b2d2a4e7cf05ef456699c642d60817275856 0.0s done
#13 pushing layers 0.0s done
#13 pushing manifest for localhost:5000/acme/app 0.0s done
#13 DONE 0.1s

#14 exporting to image
#14 exporting layers done
#14 exporting manifest sha256:f7106d6042e03ad21ebc0a4bd9057d9064f41db1adbe34851a30d361712cc7a1 done
#14 exporting config sha256:e19b6312ebf6cecbbb5dfdb54d1e2e94c07de00c712d31f36beb5005af23a786 0.0s done
#14 exporting attestation manifest sha256:8b5d63642132fd48385c3d7eec1767f42b76f25741039e282779bb62d30dcf91 0.0s done
#14 exporting manifest list sha256:9831a74def6ac1234963eed2b5edcb3ed89a4e23e46d8208ff038d4487deb86d done
#14 pushing layers 0.0s done
#14 pushing manifest for localhost:5000/acme/app 0.0s done
#14 DONE 0.1s

#15 merging manifest list localhost:5000/acme/app:2
#15 DONE 0.0s
```

Each node exported and pushed its own half: `#13` is the amd64 node, with the same manifest `67b708d94d95…` as `lab/app:amd64`, and `#14` the arm64 node, with `f7106d6042e0…`, the same as `lab/app:2`. Each half got an `attestation manifest`, the provenance BuildKit attaches when it pushes, and a one-platform `manifest list`, pushed by digest (`pushing manifest for localhost:5000/acme/app`, no tag). Then `#15 merging manifest list localhost:5000/acme/app:2`: Buildx combined the two lists into one index under the tag. The image went from the builders to the registry directly; nothing came down to your machine. That is why the CI docs recommend it: "it's recommended that you push the result to a registry directly, rather than loading the image and then pushing it" (from the docs).

```console runnable
$ docker buildx imagetools inspect localhost:5000/acme/app:2
Name:      localhost:5000/acme/app:2
MediaType: application/vnd.oci.image.index.v1+json
Digest:    sha256:7e046138969cf9957d692d9d29febcb9b14e4d63964819f42ae6fdbb44593c73

Manifests:
  Name:        localhost:5000/acme/app:2@sha256:67b708d94d95e8dcacd437035719c26893ff2b61e97c6b7377b4eab5c267cc07
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    linux/amd64

  Name:        localhost:5000/acme/app:2@sha256:a33afc80e5d373803efa931bb98475b9fcee0348985d59ead69635c66c5a8812
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    unknown/unknown
  Annotations:
    vnd.docker.reference.digest: sha256:67b708d94d95e8dcacd437035719c26893ff2b61e97c6b7377b4eab5c267cc07
    vnd.docker.reference.type:   attestation-manifest

  Name:        localhost:5000/acme/app:2@sha256:f7106d6042e03ad21ebc0a4bd9057d9064f41db1adbe34851a30d361712cc7a1
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    linux/arm64

  Name:        localhost:5000/acme/app:2@sha256:8b5d63642132fd48385c3d7eec1767f42b76f25741039e282779bb62d30dcf91
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    unknown/unknown
  Annotations:
    vnd.docker.reference.digest: sha256:f7106d6042e03ad21ebc0a4bd9057d9064f41db1adbe34851a30d361712cc7a1
    vnd.docker.reference.type:   attestation-manifest
```

An OCI image index, `application/vnd.oci.image.index.v1+json`, with one image per platform, and one `unknown/unknown` attestation manifest per image, whose `vnd.docker.reference.digest` names the image it describes. OCI media types and provenance attached this way are BuildKit's defaults; the release notes below say when Build Cloud's BuildKit changed to them.

### Only the cache

"To keep a tagged result in the build cache instead of loading it into Docker Engine, use the `cacheonly` exporter" (from the docs):

```console runnable
$ docker buildx build --builder cloud-acme-default --platform linux/amd64,linux/arm64 -t localhost:5000/acme/app:2 --output type=cacheonly --progress plain .
#0 building with "cloud-acme-default" instance using cloud driver

#1 [internal] load build definition from Dockerfile
#1 transferring dockerfile: 114B done
#1 DONE 0.0s

#2 [internal] load build definition from Dockerfile
#2 transferring dockerfile: 114B done
#2 DONE 0.0s

#3 [linux/amd64 internal] load metadata for docker.io/library/alpine:latest
#3 DONE 0.4s

#4 [linux/arm64 internal] load metadata for docker.io/library/alpine:latest
#4 DONE 0.4s

#5 [internal] load .dockerignore
#5 transferring context: 2B done
#5 DONE 0.0s

#6 [linux/amd64 1/3] FROM docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6
#6 resolve docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6 done
#6 DONE 0.0s

#7 [linux/amd64 2/3] RUN uname -m > /arch
#7 CACHED

#8 [linux/amd64 3/3] RUN echo v2 > /version
#8 CACHED

#9 [internal] load .dockerignore
#9 transferring context: 2B done
#9 DONE 0.0s

#10 [linux/arm64 1/3] FROM docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6
#10 resolve docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6 done
#10 DONE 0.0s

#11 [linux/arm64 2/3] RUN uname -m > /arch
#11 CACHED

#12 [linux/arm64 3/3] RUN echo v2 > /version
#12 CACHED
```

The same build as the tag-only one, without the warning: `cacheonly` is an explicit "no output", in the source "a fake exporter to opt out of default behaviors" (from the source). It is how CI checks a pull request, or warms the cache for the team, without pushing anything.

With neither a tag nor an output, "Buildx leaves an untagged build result in the cloud build cache and doesn't load it into Docker Engine" (from the docs), with the same warning as before:

```console runnable
$ docker buildx build --builder cloud-acme-default --progress plain .
#0 building with "cloud-acme-default" instance using cloud driver

#1 [internal] load build definition from Dockerfile
#1 transferring dockerfile: 114B done
#1 DONE 0.0s

#2 [internal] load metadata for docker.io/library/alpine:latest
#2 DONE 0.4s

#3 [internal] load .dockerignore
#3 transferring context: 2B done
#3 DONE 0.0s

#4 [1/3] FROM docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6
#4 resolve docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6 done
#4 DONE 0.0s

#5 [2/3] RUN uname -m > /arch
#5 CACHED

#6 [3/3] RUN echo v2 > /version
#6 CACHED
WARNING: No output specified with cloud driver. Build result will only remain in the build cache. To push result image into registry use --push or to load image into docker use --load
```

### --load without a tag

"Use `--load` to request loading explicitly" (from the docs). With a tag, `--load` becomes the same cloud pull as above. Without a tag there is nothing to pull by name, so Buildx falls back to the way it loads from any remote builder:

```console runnable
$ docker buildx build --builder cloud-acme-default --load --progress plain .
#0 building with "cloud-acme-default" instance using cloud driver

#1 [internal] load build definition from Dockerfile
#1 transferring dockerfile: 114B done
#1 DONE 0.0s

#2 [internal] load metadata for docker.io/library/alpine:latest
#2 DONE 0.4s

#3 [internal] load .dockerignore
#3 transferring context: 2B done
#3 DONE 0.0s

#4 [1/3] FROM docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6
#4 resolve docker.io/library/alpine:latest@sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6 done
#4 DONE 0.0s

#5 [2/3] RUN uname -m > /arch
#5 CACHED

#6 [3/3] RUN echo v2 > /version
#6 CACHED

#7 exporting to oci image format
#7 exporting layers done
#7 exporting manifest sha256:f7106d6042e03ad21ebc0a4bd9057d9064f41db1adbe34851a30d361712cc7a1 done
#7 exporting config sha256:e19b6312ebf6cecbbb5dfdb54d1e2e94c07de00c712d31f36beb5005af23a786 done
#7 sending tarball 0.1s done
#7 DONE 0.1s

#8 importing to docker
#8 DONE 0.0s
$ docker images lab/app; docker images --filter dangling=true
IMAGE           ID             DISK USAGE   CONTENT SIZE   EXTRA
lab/app:1       1447f9bbdd23       13.5MB         4.19MB
lab/app:2       f7106d6042e0       13.5MB         4.19MB
lab/app:amd64   67b708d94d95         13MB         3.85MB
IMAGE        ID             DISK USAGE   CONTENT SIZE   EXTRA
<untagged>   f7106d6042e0       13.5MB         4.19MB
```

`#7 exporting to oci image format` and `sending tarball`: the builder packed the whole image into a tar stream and sent it down the build connection, and `#8 importing to docker` loaded it. That is every layer, whatever your Engine already had. The result is an untagged image; its ID is `lab/app:2`'s, because the build was the same one, but it is listed on its own as `<untagged>`. So give a loaded image a tag, and the Engine gets only the changed layers.

The docs also note that "The target Docker context determines which Docker Engine image store receives the result": the image goes to the Engine of the current context, or of the context named by the output's `context` option.

The rules, then:

| You add | On a cloud builder |
| --- | --- |
| nothing | Built, kept in the cloud cache, with a warning |
| `-t`, one platform | Cloud pull: the Engine downloads the layers it lacks |
| `-t`, several platforms | Built, kept in the cloud cache, with a warning |
| `--load`, several platforms | Fails: `oci for multi-node builds currently not supported` |
| `--load`, no tag | The whole image as a tarball, untagged |
| `--push` | Each node pushes its platform; Buildx merges the index |
| `--output type=cacheonly` | Built, kept in the cloud cache, no warning |

```quiz
id: cloud-multi
question: "You build `--platform linux/amd64,linux/arm64 -t acme/api:2` on a cloud builder, with no other output option. Where is the image?"
options:
  - text: "Only in the builder's cache: Buildx warns that no output was specified"
    correct: true
  - text: "In your Engine, like a single-platform build with a tag"
    why: "A tag loads only a single-platform build that runs on one node."
  - text: "Pushed to Docker Hub as acme/api:2"
    why: "Nothing is pushed without `--push`."
  - text: "Nowhere: the build fails because one builder cannot build two platforms"
    why: "Each platform runs on its own node; the build succeeds."
explain: "Add `--push` to send it to a registry. `--load` fails for two platforms on two nodes, and `--output type=cacheonly` keeps it in the cache without the warning."
```

```quiz
id: cloud-changed
question: "You change the last `RUN` of a Dockerfile and build it again with `-t` on the same cloud builder, for your own platform. What does your Engine download?"
options:
  - text: "The manifest, the new config and the new layer"
    correct: true
  - text: "Every layer of the image again"
    why: "The Engine pulls by digest and skips the layers it already has."
  - text: "Nothing: the image stays in the cloud until you push it"
    why: "A tag on a single-platform build loads the result."
  - text: "A tarball of the whole image"
    why: "That is `--load` without a tag."
explain: "The cloud pull asks the cloud registry only for what the Engine lacks, which is why loading a small change is fast even over a slow link."
```

## Which builder a command uses

`--builder` picks the builder for one command. To make the cloud builder the default, the docs give:

```sh
docker buildx use cloud-<ORG>-<BUILDER_NAME> --global
```

or, in Docker Desktop, **Settings**, **Builders**, the cloud builder under **Available builders**, and **Use** in its drop-down menu. Buildx keeps the choice in one small file, `current`:

```console runnable
$ cat ~/.docker/buildx/current; echo
{"Key":"unix:///var/run/docker.sock","Name":"","Global":false}
$ docker buildx use cloud-acme-default --global
$ cat ~/.docker/buildx/current; echo
{"Key":"unix:///var/run/docker.sock","Name":"cloud-acme-default","Global":true}
```

- `Key`: the Docker endpoint the choice was made for. For the `default` context it is the Engine's address, `unix:///var/run/docker.sock`; for any other context, its name.
- `Name`: the builder. Empty means the context's own `docker` builder.
- `Global`: `true` from `--global`, the flag's help says "Builder persists context changes". The choice then holds in every context.

(`echo` only adds the newline the file does not end with.) `docker buildx ls` moves the star:

```console runnable
$ docker buildx ls
NAME/NODE             DRIVER/ENDPOINT                        STATUS    BUILDKIT   PLATFORMS
cloud-acme-default*   cloud
 \_ linux-arm64        \_ cloud://acme/default_linux-arm64   running   v0.32.2    linux/amd64 (+2), linux/arm64*, linux/arm (+2), linux/ppc64le, (3 more)
 \_ linux-amd64        \_ cloud://acme/default_linux-amd64   running   v0.32.2    linux/amd64* (+2), linux/arm64, linux/arm (+2), linux/ppc64le, (3 more)
default               docker
 \_ default            \_ default                            running   v0.33.0    linux/amd64 (+2), linux/arm64, linux/ppc64le, linux/s390x, (2 more)
```

### docker build ignores it

"Changing your default builder with `docker buildx use` only changes the default builder for the `docker buildx build` command. The `docker build` command still uses the `default` builder, unless you specify the `--builder` flag explicitly" (from the docs). The first line of each build's log shows the builder:

```console runnable
$ docker build --progress plain -t lab/app:plain . > build.log 2>&1; head -1 build.log
#0 building with "default" instance using docker driver
$ docker buildx build --progress plain -t lab/app:bx . > build.log 2>&1; head -1 build.log
#0 building with "cloud-acme-default" instance using cloud driver
```

(The log goes to a file first, and `head` reads the file. `| head -1` would close the pipe after one line and cancel the build.) The reason is in the Docker CLI, which hands `docker build` to Buildx. Unless `--builder` or `BUILDX_BUILDER` is already set, it adds `BUILDX_BUILDER=` followed by the current context's name, because a user "would expect `docker build` to always create a local docker image (default context builder)" (from the source). `docker image build`, `docker bake` and the `docker builder` commands are handed over the same way, so they too use the context's builder; `docker buildx bake` uses the selection.

`BUILDX_BUILDER` is the variable any Buildx command reads, and `--builder` overrides both:

```console runnable
$ BUILDX_BUILDER=default docker buildx build --progress plain -t lab/app:bx . > build.log 2>&1; head -1 build.log
#0 building with "default" instance using docker driver
$ docker build --builder cloud-acme-default --progress plain -t lab/app:plain . > build.log 2>&1; head -1 build.log
#0 building with "cloud-acme-default" instance using cloud driver
```

So for scripts such as `make` files that call `docker build`, the docs' advice is to "update your build commands to `docker buildx build`", or to set `BUILDX_BUILDER` (from the docs).

### Compose

"To build with Docker Build Cloud using `docker compose build`, first set the cloud builder as your selected builder, then run your build" (from the docs), with Buildx 0.37.0 or later. The selection above is still in place:

```console runnable
$ cat compose.yaml
services:
  app:
    build: .
    image: lab/app:compose
$ docker compose --progress plain build > build.log 2>&1; grep -E "cloud pull|naming to|unpacking to|Built" build.log
#9 cloud pull
 Image lab/app:compose Built
```

A `cloud pull` step: Compose built on the cloud builder, and the image came back like any tagged single-platform build. (On the `docker` builder the log would instead end with `naming to` and `unpacking to`.) Besides the selection, "you can also use the `docker compose build --builder` flag or the `BUILDX_BUILDER` environment variable to select the cloud builder" (from the docs).

### Switching back

The docs' way to "revert to the default `docker` builder" is `docker context use default`, which "doesn't remove the builder from your system. It only changes the builder that's automatically selected to run your builds" (from the docs). With the `--global` choice above:

```console runnable
$ docker context use default
default
Current context is now "default"
$ docker buildx inspect | head -2
Name:          cloud-acme-default
Driver:        cloud
```

Still the cloud builder. (`docker buildx inspect` without a name inspects the current builder.) A global choice holds in every context, including `default`. The command that clears it is `docker buildx use default`:

```console runnable
$ docker buildx use default
$ docker buildx inspect | head -2
Name:          default
Driver:        docker
```

`docker context use default` does work for a choice made **without** `--global` in **another** context, which is the usual case on Docker Desktop, whose context is `desktop-linux`. A context `lab` for the same Engine shows it:

```console runnable
$ docker context create lab --docker host=unix:///var/run/docker.sock
lab
Successfully created context "lab"
$ docker context use lab
lab
Current context is now "lab"
$ docker buildx use cloud-acme-default
$ cat ~/.docker/buildx/current; echo
{"Key":"lab","Name":"cloud-acme-default","Global":false}
$ docker context use default
default
Current context is now "default"
$ docker buildx inspect | head -2
Name:          default
Driver:        docker
```

The choice was stored with `"Key":"lab"` and `"Global":false`, so in the `default` context Buildx falls back to its `docker` builder. And the choice does not come back with the context:

```console runnable
$ docker context use lab
lab
Current context is now "lab"
$ docker buildx inspect | head -2
Name:   lab
Driver: docker
$ docker context use default && docker context rm lab
default
Current context is now "default"
lab
```

`lab`, the `docker` builder of the `lab` context. There is one `current` file, not one per context: when Buildx found a key that did not match, it reset the file to the new context, and the `lab` choice was gone. A choice that survives switching needs `docker buildx use --default NAME`, which also writes the name to a file for that context under `~/.docker/buildx/defaults/`; Buildx reads that file when `current` does not match (from the source).

```quiz
id: cloud-docker-build
question: "You ran `docker buildx use cloud-acme-default --global`. Which builder does `docker build -t api .` use?"
options:
  - text: "The `default` builder of the current context"
    correct: true
  - text: "cloud-acme-default, because it was selected globally"
    why: "The CLI sets `BUILDX_BUILDER` to the context's name for `docker build`, unless `--builder` or `BUILDX_BUILDER` is given."
  - text: "Whichever builder ran the last build"
    why: "Buildx keeps no such memory."
  - text: "It fails, because the default builder is no longer selected"
    why: "`docker build` works as before."
explain: "`docker buildx build`, `docker buildx bake` and Compose use the selection; `docker build` needs `--builder cloud-acme-default` or `BUILDX_BUILDER`."
```

```quiz
id: cloud-unset
question: "After `docker buildx use cloud-acme-default --global`, which command makes `docker buildx build` use the `docker` builder again?"
options:
  - text: "docker buildx use default"
    correct: true
  - text: "docker context use default"
    why: "A global choice holds in every context. This only helps for a non-global choice made in another context."
  - text: "docker buildx rm cloud-acme-default"
    why: "That removes the builder from your machine, which works but is not needed."
  - text: "docker logout"
    why: "Builds on the cloud builder would fail instead."
explain: "`docker buildx use default` writes an empty builder name with `Global` false to Buildx's `current` file."
```

```command
id: cloud-global-cmd
question: "Make the builder `cloud-acme-ci` the one every `docker buildx build` uses, in every Docker context."
accept:
  - docker buildx use cloud-acme-ci --global
  - docker buildx use --global cloud-acme-ci
pattern: '^docker buildx use (cloud-acme-ci --global|--global cloud-acme-ci)$'
```

## What travels over the network

"Docker Build Cloud runs your builds remotely, and not on the machine where you invoke the build. This means that file transfers between the client and builder happen over the network" (from the docs), with "a higher latency and lower bandwidth than local transfers". The service already does two things about it (from the docs): "It uses attached storage volumes for build cache, which makes reading and writing cache very fast", and loading "only pulls the layers that were changed", as the cloud pull above showed. The rest is up to the project.

### Dockerignore files

Every file of the context that the build uses is uploaded. A context with a 50 MB file, and a Dockerfile that copies everything:

```console runnable
$ cat Dockerfile
FROM scratch
COPY . /src
$ head -c 50000000 /dev/urandom > big.bin; ls -l
total 48836
-rw-r--r-- 1 learner learner       25 Oct 13 09:02 Dockerfile
-rw-r--r-- 1 learner learner 50000000 Oct 13 09:02 big.bin
$ docker buildx build --builder cloud-acme-default --output type=cacheonly --progress plain . 2>&1 | grep "transferring context"
#2 transferring context: 2B done
#3 transferring context: 50.01MB 0.8s done
```

The first `transferring context` line is the `.dockerignore` file, `2B` because there is none; the second is the context, `50.01MB` in 0.8 s over the sandbox's loopback. Over a home uplink of 20 Mbit/s the same upload would take about 20 seconds, on every build that changes it. With the file ignored:

```console runnable
$ echo big.bin > .dockerignore
$ docker buildx build --builder cloud-acme-default --output type=cacheonly --progress plain . 2>&1 | grep "transferring context"
#2 transferring context: 48B done
#3 transferring context: 77B done
```

`48B` is the ignore file, and the context is down to `77B`. The docs' list of things to ignore (from the docs):

- `.git`: "skip sending the version control history in the build context. Note that this means you won't be able to run Git commands in your build steps, such as `git rev-parse`."
- "Directories containing build artifacts, such as binaries."
- "Vendor directories for package managers, such as `node_modules`."

"In general, the contents of your `.dockerignore` file should be similar to what you have in your `.gitignore`" (from the docs). [[writing-dockerfiles]] covers the ignore file's syntax.

### The other four

- **Slim base images.** Smaller `FROM` images make smaller results, which matters when they are loaded back. The docs name Alpine, "a good example of a minimal Docker image", and `scratch`, "which contains nothing at all. Useful for creating images of statically linked binaries" (from the docs).
- **Multi-stage builds.** "Multi-stage builds can make your build run faster, because stages can run in parallel", and a final stage with "only the resources that your program requires to run", fed by `COPY --from`, makes the result smaller (from the docs).
- **Fetch remote files in the build.** "Downloading files on the Docker Build Cloud server directly is better, because it will likely be faster than transferring the files with the build context" (from the docs): use `ADD` with a URL, or `wget` or `rsync` in a `RUN`, instead of downloading to your machine and sending the file up.
- **Multi-threaded tools.** "Some tools that you use in your build instructions may not utilize multiple cores by default. One such example is `make` which uses a single thread by default, unless you specify the `make --jobs=<n>` option" (from the docs). A cloud builder has cores to spare.

## Shared means shared

A cloud builder belongs to the organization, and everything it keeps is the team's. The sandbox adds a teammate: `DOCKER_CONFIG=~/mate` gives the CLI a second configuration directory, as a second laptop would have, where the made-up user `lab-mate` signs in and connects to the same builder.

```console runnable
$ echo labtoken2 | DOCKER_CONFIG=/home/learner/mate docker login localhost:5055 -u lab-mate --password-stdin 2>&1 | tail -1
Login Succeeded
$ DOCKER_CONFIG=/home/learner/mate docker buildx create --driver cloud --driver-opt "$STANDIN" acme/default
cloud-acme-default
```

### The history

The teammate's `docker buildx history ls` lists every build on the builder, all of them from `lab-user`. Its first rows, from the 25 it printed:

```console runnable
$ DOCKER_CONFIG=/home/learner/mate docker buildx history ls --builder cloud-acme-default
BUILD ID                    NAME      STATUS      CREATED AT               DURATION
xze94ztr09pqxab5p9llilylr             Completed   Less than a second ago   0.8s
71w1uwbxlwl9p1mopzk8djd1h             Completed   1 second ago             0.0s
fmja62rq9r2bow886zldeowtr             Completed   2 seconds ago            1.0s
```

Further down, a multi-platform build appears twice with the same ID, once per node that ran half of it. The docs sell this as a feature: the Docker Desktop **Builds** view shows teammates' builds too, with "Ongoing and completed builds", "Build configuration, statistics, dependencies, and results", "Build source (Dockerfile)" and "Build logs and errors", so a team can troubleshoot "without having to send build logs and benchmarks back and forth between each other" (from the docs).

### Build arguments are not secrets

The newest build, the one at the top, was `lab-user`'s build of this Dockerfile:

```console runnable
$ cat Dockerfile
FROM alpine
ARG TOKEN
RUN --mount=type=secret,id=token test -n "$TOKEN" && test -s /run/secrets/token
```

It needs a token twice: once as a build argument, `TOKEN`, and once as a secret mount, `id=token`. `lab-user` built it with both, the argument from the command line and the secret from an environment variable:

```console runnable
$ TOKEN=from-a-secret docker buildx build --builder cloud-acme-default --platform linux/arm64 --build-arg TOKEN=lab-arg-value --secret id=token,env=TOKEN --provenance mode=max -t localhost:5000/acme/args:1 --push --progress plain . > build.log 2>&1; tail -2 build.log
 1 warning found (use docker --debug to expand):
 - SecretsUsedInArgOrEnv: Do not use ARG or ENV instructions for sensitive data (ARG "TOKEN") (line 2)
```

The Dockerfile checks already warn about the argument: `SecretsUsedInArgOrEnv`. The teammate inspects that build:

```console runnable
$ DOCKER_CONFIG=/home/learner/mate docker buildx history inspect --builder cloud-acme-default
Ref:		xze94ztr09pqxab5p9llilylr
Dockerfile:	Dockerfile
Platforms:	linux/arm64

Started:	2026-09-30 11:34:18
Duration:	0.8s
Build Steps:	6/6 (17% cached)


BUILD ARG	VALUE
TOKEN		lab-arg-value

Materials:
URI						DIGEST
pkg:docker/alpine@latest?platform=linux%2Farm64	sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6

Attachments:
DIGEST									PLATFORM	TYPE
sha256:29c591710c2ace963f2f0ac3835afa29a17f495226fb65cd023c018180626dba			application/vnd.oci.image.index.v1+json
sha256:744c3932e4a25c01b7a6b4d4005c0b76be066680747435393adff2a2997fdfb1			https://slsa.dev/provenance/v1
sha256:27355fc57807f2b1f114ac25c7ee29ccf1aca21aedad51daf09befedf49a2f5d	linux/arm64	application/vnd.oci.image.manifest.v1+json

Print build logs: docker buildx history logs xze94ztr09pqxab5p9llilylr
View build in Docker Desktop: docker-desktop://dashboard/build/cloud-acme-default/linux-arm64/xze94ztr09pqxab5p9llilylr
```

`BUILD ARG` `TOKEN` `lab-arg-value`: the value, readable by anyone who can use the builder. The secret appears nowhere. The last line is the Desktop link for the same record, under the builder and the node that ran it. The pushed image's provenance, `mode=max`, has the argument too, for anyone who can pull the image:

```console runnable
$ docker buildx imagetools inspect localhost:5000/acme/args:1 --format "{{json .Provenance}}" | jq ".SLSA.buildDefinition.externalParameters.request | {args, secrets}"
{
  "args": {
    "build-arg:TOKEN": "lab-arg-value"
  },
  "secrets": [
    {
      "id": "token",
      "optional": true
    }
  ]
}
```

`args` holds `build-arg:TOKEN` with its value; `secrets` holds only the id `token`. That is the docs' warning, shown: "Build arguments are stored in the cache and their values are exposed through attestations. Secret mounts don't leak outside of the build and are never included in attestations" (from the docs). With Build Cloud, "use the `--secret` and `--ssh` CLI flags for the `docker buildx` command. The traffic is encrypted and secrets are never stored in the build cache" (from the docs); [[buildkit-builds]] covers both.

```quiz
id: cloud-args
question: "A developer passes an API token with `--build-arg` to a build on the team's cloud builder. Who can read the token's value?"
options:
  - text: "Anyone who can use the builder, from its build history, and anyone who can pull an image with max provenance"
    correct: true
  - text: "Nobody, because Build Cloud encrypts traffic in transit"
    why: "Encryption in transit protects the connection, not the history record."
  - text: "Only the developer who ran the build"
    why: "The build history is shared by everyone who uses the builder."
  - text: "Only Docker's staff"
    why: "`docker buildx history inspect` shows it to any teammate."
explain: "Pass credentials with `--secret` or `--ssh`: secret mounts are not stored in the cache, the history or attestations."
```

### One cache

Both clients see the same cache:

```console runnable
$ docker buildx du --builder cloud-acme-default | tail -2
Reclaimable:	76.61MB
Total:		76.61MB
$ DOCKER_CONFIG=/home/learner/mate docker buildx du --builder cloud-acme-default | tail -2
Reclaimable:	76.61MB
Total:		76.61MB
```

So the teammate's first build of the project is already cached:

```console runnable
$ DOCKER_CONFIG=/home/learner/mate docker buildx build --builder cloud-acme-default -t lab/app:mate --progress plain . 2>&1 | grep -A1 "RUN "
#5 [2/3] RUN uname -m > /arch
#5 CACHED
--
#6 [3/3] RUN echo v2 > /version
#6 CACHED
```

Both `RUN` steps `CACHED`, for a client that never built the project. For a team, or for CI jobs that start from nothing, this is most of what Build Cloud is for.

### Pruning

"You don't need to manage Docker Build Cloud cache manually. The system manages it for you through garbage collection. Old cache is automatically removed if you hit your storage limit. You can check your current cache state using the `docker buildx du` command" (from the docs). And `docker buildx prune` "works like pruning the cache for any other builder" (from the docs), with the warning that "Pruning a cloud builder's cache also removes the cache for other team members using the same builder". The teammate prunes:

```console runnable
$ DOCKER_CONFIG=/home/learner/mate docker buildx prune --builder cloud-acme-default -af | tail -1
Total:	76.62MB
$ docker buildx du --builder cloud-acme-default | tail -2
Reclaimable:	0B
Total:		0B
$ docker buildx build --builder cloud-acme-default -t lab/app:2 --progress plain . 2>&1 | grep -A1 "RUN "
#5 [2/3] RUN uname -m > /arch
#5 DONE 0.1s
--
#6 [3/3] RUN echo v2 > /version
#6 DONE 0.1s
```

76.62 MB gone, from both nodes, and `lab-user`'s cache is `0B`. The next build runs both steps again: `DONE`, not `CACHED`. On a real builder that is every teammate and every CI job paying for a full rebuild.

```quiz
id: cloud-prune
question: A teammate runs `docker buildx prune -af` on the team's cloud builder. What happens?
options:
  - text: The cache is cleared for everyone who uses the builder, on both nodes
    correct: true
  - text: Only the teammate's own cache records are removed
    why: "There is one cache per builder node, shared by all its users."
  - text: Nothing, because Build Cloud manages its cache by itself
    why: "It collects old cache on its own, but a manual prune still clears it."
  - text: The builder is deleted
    why: "`docker buildx rm` removes a builder from your machine; prune only clears its cache."
explain: "Leave the cloud cache to Build Cloud's own garbage collection, and read it with `docker buildx du`."
```

## Builder settings

Some things a local builder takes as flags are set for a cloud builder in the dashboard, on the **Builder settings** page: "disk allocation, private resource access, and firewall settings for your cloud builders in your organization" (from the docs). The driver refuses the local ways:

```console runnable
$ docker buildx create --driver cloud --driver-opt "$STANDIN,memory=2g" --name cloud-x acme/default
ERROR: failed to initialize builder cloud-x (linux-arm64): invalid driver option memory for cloud driver
$ docker buildx create --driver cloud --driver-opt "$STANDIN" --buildkitd-flags "--debug" --name cloud-x acme/default
ERROR: failed to initialize builder cloud-x (linux-arm64): setting buildkit flags is not supported for cloud driver
```

`memory` is a `docker-container` driver option. The cloud driver accepts only `default-load`, the old `builder` and `org` names, and the `internal.*` options. BuildKit flags are refused, and so is a `buildkitd.toml` given with `--buildkitd-config`: "setting config file is not supported" (from the source). Both errors come after the node lookup, when Buildx initializes the first node, and the builder is not saved: the `docker buildx ls` further down has no `cloud-x`.

### Disk allocation and cache space

"The **Disk allocation** setting lets you control how much of the available storage is dedicated to the build cache. A lower allocation increases storage available for active builds" (from the docs). It is a slider, a percentage of the storage used for build caching, and "Any changes take effect immediately". The storage comes with the subscription (from the docs):

| Subscription | Build cache space |
| --- | --- |
| Personal | N/A |
| Pro | 50GB |
| Team | 100GB |
| Business | 200GB |

That space "is split equally between these two builders", the amd64 one and the arm64 one: 25 GB each on Pro, 50 GB on Team, 100 GB on Business. "If you only build for one architecture, be aware that your effective cache space is half of your subscription's total allocation" (from the docs). More space means a higher subscription, and the docs' tip goes the other way: "If you build large images, consider allocating less storage for caching to leave more space for active builds."

### Private resource access

A cloud builder is not on your network, so "if your organization hosts a private PyPI repository on a private network, Docker Build Cloud would not be able to access it by default" (from the docs). Private resource access lets it: enter the host name and port of the private resource, and select **Add**. The docs flag an important limit: "Private resource access requires the private Buildx client. The `cloud` driver in standard Buildx doesn't support this feature" (from the docs); a builder that uses it needs Docker's private Buildx release until standard Buildx catches up. It is also how the usage docs cover "a private registry or registry mirror on an internal network".

Authentication is still yours: build secrets for npm or PyPI repositories, and `docker login` before the build for OCI registries. A private registry means signing in twice, "once to Docker Hub (to access Docker Build Cloud), and once to your private registry (to push/pull images)" (from the docs):

```sh
echo $DOCKER_PAT | docker login docker.io -u <username> --password-stdin
echo $REGISTRY_PASSWORD | docker login registry.example.com -u <username> --password-stdin
docker build --builder <cloud-builder> --tag registry.example.com/<image> --push .
```

### Firewall

The builder's own egress can be limited: select **Enable firewall: Restrict cloud builder egress to specific public IP address**, enter an IP address to allow, and select **Add** (from the docs). Only the listed addresses are then reachable from `RUN` steps and pulls, which limits what a malicious build step could reach.

## Behind your own firewall

The other direction is your network reaching Build Cloud. The docs' list of addresses to allow (from the docs):

- `3.211.38.21`
- `https://auth.docker.io`
- `https://build-cloud.docker.com`
- `https://hub.docker.com`

They are the services of the stand-in table: `auth.docker.io` for the build tokens, `build-cloud.docker.com` on port 443 for both the gRPC build proxy and the cloud registry, and `hub.docker.com` for the Hub token and the node list. Allowing `build-cloud.docker.com` only for HTTPS is not enough, since the builds themselves are gRPC on the same port. The Engine needs the cloud registry too, for the cloud pull.

## Credentials, errors and removal

Every command that talks to a node asks for a token with the saved login, so signing out breaks the builder at once:

```console runnable
$ docker logout localhost:5055
Removing login credentials for localhost:5055
$ docker buildx ls
NAME/NODE            DRIVER/ENDPOINT                        STATUS    BUILDKIT   PLATFORMS
cloud-acme-default   cloud
 \_ linux-arm64       \_ cloud://acme/default_linux-arm64   error                linux/arm64*
 \_ linux-amd64       \_ cloud://acme/default_linux-amd64   error                linux/amd64*
default*             docker
 \_ default           \_ default                            running   v0.33.0    linux/amd64 (+2), linux/arm64, linux/ppc64le, linux/s390x, (2 more)

Failed to get status for cloud-acme-default (linux-arm64): listing workers: failed to list workers: fetching auth token: retrieving user credentials: no credentials found for localhost:5055
Failed to get status for cloud-acme-default (linux-amd64): listing workers: failed to list workers: fetching auth token: retrieving user credentials: no credentials found for localhost:5055
$ docker buildx build --builder cloud-acme-default --progress plain .
ERROR: failed to build: listing workers for Build: failed to list workers: fetching auth token: retrieving user credentials: no credentials found for localhost:5055
```

Both nodes are `error`, and the reason is printed under the table: listing BuildKit's workers needs a token, and the token needs `credentials found for` the auth entry. On the real service the entry is `https://index.docker.io/v1/`, so this is what an expired or removed Docker Hub login looks like. A builder that is not in the organization fails at the node lookup:

```console runnable
$ docker buildx create --driver cloud --driver-opt "$STANDIN" acme/nope
ERROR: unknown builder: failed to get builders: failed to get builders, got: 404 Not Found. Trace ID: . Response body: {"detail": "builder group not found"}
```

The Hub API answered 404, and the driver prints the status, the `Trace ID` header (empty from the stand-in; Docker's servers fill it in, and support asks for it) and the start of the body.

Removing the builder:

```console runnable
$ echo labtoken | docker login localhost:5055 -u lab-user --password-stdin 2>&1 | tail -1
Login Succeeded
$ docker buildx rm cloud-acme-default
cloud-acme-default removed
$ docker buildx ls
NAME/NODE     DRIVER/ENDPOINT   STATUS    BUILDKIT   PLATFORMS
default*      docker
 \_ default    \_ default       running   v0.33.0    linux/amd64 (+2), linux/arm64, linux/ppc64le, linux/s390x, (2 more)
$ DOCKER_CONFIG=/home/learner/mate docker buildx ls
NAME/NODE            DRIVER/ENDPOINT                        STATUS    BUILDKIT   PLATFORMS
cloud-acme-default   cloud
 \_ linux-arm64       \_ cloud://acme/default_linux-arm64   running   v0.32.2    linux/amd64 (+2), linux/arm64*, linux/arm (+2), linux/ppc64le, (3 more)
 \_ linux-amd64       \_ cloud://acme/default_linux-amd64   running   v0.32.2    linux/amd64* (+2), linux/arm64, linux/arm (+2), linux/ppc64le, (3 more)
default*             docker
 \_ default           \_ default                            running   v0.33.0    linux/amd64 (+2), linux/arm64, linux/ppc64le, linux/s390x, (2 more)
```

`docker buildx rm` deletes the local JSON file and nothing else; in the source, the driver's `Rm` and `Stop` simply return. The teammate's connection still works, and the builder, its cache and its history stay in Build Cloud until someone deletes the builder in the dashboard.

## In CI

"Using Docker Build Cloud in CI can speed up your build pipelines" (from the docs), in three steps: "Sign in to a Docker account", "Set up Buildx and connect to the builder", "Run the build". Push results directly rather than loading them, and when a job should only check that the image builds, "export the results to the build cache or build without tagging the image" (from the docs). "Builds on Docker Build Cloud have a timeout limit that depends on your subscription plan. Builds that run for longer than your limit are automatically cancelled" (from the docs).

### Credentials

CI needs "both an access token and a username" (from the docs):

- An **organization access token** (OAT), if you can create them, with `DOCKER_ACCOUNT` set to the organization's name. It needs the **cloud-connect** scope, the **Read public repositories** permission, and **Repository access** with **Image push** for the target repository, added under **Repository**, **Add repository**.
- Otherwise a **personal access token** (PAT) with `DOCKER_ACCOUNT` set to your username, with **Read & write** access. "Building with Docker Build Cloud only requires read access, but you need write access to push images to a Docker Hub repository" (from the docs).

The docs' examples read three variables: `DOCKER_ACCESS_TOKEN`, the token, kept as a secret; `DOCKER_ACCOUNT`, the organization or user; and `CLOUD_BUILDER_NAME`, the builder's name from the dashboard. They also need Buildx 0.37.0 or later: "The Docker CLI version doesn't determine the installed Buildx plugin version, and CI runner images may include an earlier Buildx release" (from the docs), so check `docker buildx version` in the job and install the plugin if it is older.

### GitHub Actions

The docs' workflow, with the action versions this course uses:

```yaml
name: ci

on:
  push:
    branches:
      - "main"

jobs:
  docker:
    runs-on: ubuntu-latest
    steps:
      - name: Login to Docker Hub
        uses: docker/login-action@v4
        with:
          username: ${{ vars.DOCKER_ACCOUNT }}
          password: ${{ secrets.DOCKER_ACCESS_TOKEN }}

      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@v4
        with:
          driver: cloud
          endpoint: "${{ vars.DOCKER_ACCOUNT }}/${{ vars.CLOUD_BUILDER_NAME }}" # for example, "acme/default"

      - name: Build and push
        uses: docker/build-push-action@v7
        with:
          tags: "<IMAGE>" # for example, "acme/my-image:latest"
          # For pull requests, export results to the build cache.
          # Otherwise, push to a registry.
          outputs: ${{ github.event_name == 'pull_request' && 'type=cacheonly' || 'type=registry' }}
```

- `login-action` runs `docker login` with the token, which the driver needs for every node request.
- `setup-buildx-action` with `driver: cloud` and `endpoint` is `docker buildx create --driver cloud ORG/NAME --use`, done by the action; [[ci-cd]] covers the action.
- `build-push-action` "automatically uses the builder set up by `setup-buildx-action`" (from the docs). The `outputs` expression is `type=cacheonly` on pull requests and `type=registry`, a push, otherwise.

A step that calls `docker build` directly would use the `default` builder, for the reason shown above. The docs' two ways out are `docker buildx build`, or `BUILDX_BUILDER` set to the action's output:

```yaml
- name: Set up Docker Buildx
  id: builder
  uses: docker/setup-buildx-action@v4
  with:
    driver: cloud
    endpoint: "${{ vars.DOCKER_ACCOUNT }}/${{ vars.CLOUD_BUILDER_NAME }}"

- name: Build
  run: |
    docker build .
  env:
    BUILDX_BUILDER: ${{ steps.builder.outputs.name }}
```

### Other CI systems

Every other example in the docs is the same three commands in that system's syntax. The docs' plain shell script:

```bash
#!/bin/bash

# Login to Docker Hub with an access token. See https://docs.docker.com/build-cloud/ci/#creating-access-tokens
echo "$DOCKER_ACCESS_TOKEN" | docker login --username $DOCKER_ACCOUNT --password-stdin

# Connect to your builder and set it as the default builder
docker buildx create --use --driver cloud "${DOCKER_ACCOUNT}/${CLOUD_BUILDER_NAME}"

# Cache-only image build
docker buildx build \
    --tag temp \
    --output type=cacheonly \
    .

# Build, tag, and push a multi-arch docker image
docker buildx build \
    --platform linux/amd64,linux/arm64 \
    --push \
    --tag "<IMAGE>" \
    .
```

`--use` selects the new builder for the current context, so the later `docker buildx build` commands use it without `--builder`. What changes per system, in the docs' examples:

| System | Where the three steps go |
| --- | --- |
| GitLab | `image: docker:cli` with a `docker:dind` service; login and `docker buildx create --use` in `before_script`; one job pushes, one uses `--output type=cacheonly` |
| CircleCI | A `machine` executor, `ubuntu-2204:current`; a `build_push` job for releases and a `build_cache` job for pull requests |
| Buildkite | The token exported by an agent `environment` hook for the pipeline `build-push-docker`, the `docker-login#v2.1.0` plugin, and a `build.sh` with the create and both builds |
| Jenkins | `credentials('docker-access-token')` and `credentials('docker-account')` in `environment`, and the commands as `sh` steps |
| Travis CI | The `docker` service, login in `before_install`, create in `before_script`, the push in `script` |
| Bitbucket Pipelines | `image: docker:cli`, the three variables as deployment variables, the `docker` service, and `$BITBUCKET_REPO_SLUG` as the image name |
| Docker Compose | The shell script's login and `docker buildx create --use`, then `docker compose build` |

The driver also tells Docker where a build comes from. Each gRPC call carries a `user-context` header: `local`, unless the environment has `CI=true`; then `github`, `gitlab`, `circleci`, `travis` or `buildkite` when `GITHUB_ACTIONS`, `GITLAB_CI`, `CIRCLECI`, `TRAVIS` or `BUILDKITE` is `true`, `jenkins` when `JENKINS_HOME` is set, and `ci` otherwise (from the source). With it go `buildx-version` and `user-platform`, the client's OS and architecture.

## Release notes

Build Cloud's release notes track the BuildKit its builders run and the Buildx it is verified against, which "is distributed with Docker Desktop and Docker Engine rather than with Docker Build Cloud, so your client version depends on how you installed Docker" (from the docs). In short:

| Date | Change |
| --- | --- |
| 2026-09-14 | BuildKit v0.33.0: exported attestations such as SBOMs may be 80 MiB instead of 40 (the old error ended in `sbom.spdx.json exceeds 41943040 bytes`); the built-in Dockerfile frontend is v1.27.0 for builds without a `# syntax=` line; credentials in HTTP source URLs and Git bundles are redacted in more output; Git advice messages are hidden unless `BUILDKIT_GIT_ADVICE=1`. Verified against Buildx v0.37.0. Fixes for `no active session for` with concurrent remote-cache builds, `failed to apply diffs: snapshot does not exist`, and a dropped remote cache link |
| 2026-08-18 | BuildKit v0.32.2: attestation manifests may again be pushed before the image they refer to, as the OCI distribution spec allows; for a registry that rejects that, `--output type=image,oci-artifact=false`. Buildx v0.36.1 |
| 2026-08-03 | BuildKit v0.32.1, up from v0.20.0: OCI media types by default (`oci-mediatypes=false` to opt out), attestations as OCI artifacts (`oci-artifact=false`), and SLSA v1 provenance instead of v0.2 (`--attest type=provenance,version=v0.2` to keep the old one). Buildx v0.36.0, up from v0.21.0 |
| 2025-12-19 | Fixes for building Docker Hardened Images, for gRPC message size errors on large transfers, and for a 500 error when pulling images whose attestations or signatures are resolved through the OCI referrers fallback |
| 2025-06-04 | Build timeouts set by the subscription plan instead of one fixed limit |
| 2025-04-29 | Dockerfile and context mistakes, such as denied base image pulls, invalid stage names and bad `chmod` or `mkdir` targets, reported as build errors instead of internal errors |
| 2025-04-09 | A consolidated cloud usage report for all the organization's builds |
| 2025-03-05 | Custom date ranges in build usage reports |
| 2025-02-24 | The Build settings page: disk allocation, private resource access and firewall |

The 2026-08-03 entry matters most if you verify images: "A verifier that doesn't recognize the new predicate type may report that no attestation was found rather than failing outright, which can silently weaken a supply chain check" (from the docs). The sandbox's BuildKit, v0.32.2, has the same defaults: the pushed index above is `application/vnd.oci.image.index.v1+json`, and the teammate's `history inspect` lists the provenance as `https://slsa.dev/provenance/v1`.

## When it pays off

Build Cloud fits when builds are slow on the machines that run them, when you publish amd64 and arm64 images and do not want to emulate one of them, and when a team or a CI system rebuilds the same project many times and can share one cache. It fits less when the context is huge and every build loads its image back, when builds must stay on your own network (private resource access helps only with the client that supports it), or when a `docker-container` builder on a large machine, or a `remote` builder you host, already gives you a shared cache. [[developer-workflows]] compares it with Docker Offload, which moves the whole Engine instead of only the builds.

```command
id: cloud-connect-cmd
question: "Connect Buildx to the existing cloud builder `ci` of the Docker organization `acme`."
accept:
  - docker buildx create --driver cloud acme/ci
  - docker buildx create --driver=cloud acme/ci
pattern: '^docker buildx create --driver[ =]cloud acme/ci$'
```

```mistakes Common mistakes
- **Expecting a multi-platform build to load.** A tag loads only a single-platform build on one node, and `--load` fails for two nodes. Push multi-platform images from the builder.
- **Loading without a tag.** `--load` alone sends the whole image as a tarball. With `-t`, the Engine pulls only the layers it lacks.
- **Selecting the builder and running `docker build`.** The CLI points `docker build` at the context's builder. Use `docker buildx build`, `--builder` or `BUILDX_BUILDER`.
- **Switching back with `docker context use default`.** It does not undo `--global`. `docker buildx use default` does.
- **Uploading the whole repository.** Without a good `.dockerignore`, the context upload can take longer than the build.
- **Passing credentials as build arguments.** Teammates read them in the shared history, and anyone who can pull reads them in max provenance. Use `--secret` or `--ssh`.
- **Pruning a shared builder.** It clears the cache on both nodes for everyone.
- **Thinking `docker buildx rm` deletes the builder.** It removes the local connection only; builders are deleted in the dashboard.
- **Allowing only HTTPS to build-cloud.docker.com.** The builds are gRPC on the same port, and the cloud pull needs its registry.
```

## Practice

The sandbox cannot reach Build Cloud, but the builder choices above work the same with any builder. The tasks use a `docker-container` builder that is never started, so they pull nothing.

```task
id: global-builder
title: A builder for every docker buildx build
goal: |
  Create a `docker-container` builder named `team`, without starting it, and make it the builder that `docker buildx build` uses in every Docker context.
checks:
  - name: team is a docker-container builder
    run: docker buildx inspect team | awk '/^Driver:/{print $2; exit}'
    expect: docker-container
  - name: team is selected for every context
    run: jq -r '.Name + " " + (.Global|tostring)' ~/.docker/buildx/current
    expect: team true
  - name: It is the current builder
    run: docker buildx inspect | awk '/^Name:/{print $2; exit}'
    expect: team
solution: |
  docker buildx create --name team --driver docker-container
  docker buildx use team --global
  docker buildx ls
```

```task
id: switch-back
title: Back to the docker builder
goal: |
  With `team` selected globally, as in the previous task, make `docker buildx build` use the context's `docker` builder again, in a way that clears the global choice. Keep the `team` builder.
checks:
  - name: The global choice is cleared
    run: jq -r '"[" + .Name + "] " + (.Global|tostring)' ~/.docker/buildx/current
    expect: "[] false"
  - name: The current builder is default
    run: docker buildx inspect | awk '/^Name:/{print $2; exit}'
    expect: default
  - name: team still exists
    run: docker buildx inspect team | awk '/^Name:/{print $2; exit}'
    expect: team
solution: |
  docker buildx inspect team >/dev/null 2>&1 || docker buildx create --name team --driver docker-container
  docker buildx use team --global
  docker buildx use default
  docker buildx ls
```

With a Docker account that has Build Cloud, try the rest on a project of your own:

```checklist
id: try-build-cloud
title: A build in the cloud
intro: "On a project you build often, with a Docker account that has Build Cloud."
items:
  - id: builder
    text: "Create a builder in the Build Cloud dashboard, sign in with `docker login`, and connect it with `docker buildx create --driver cloud ORG/BUILDER`."
  - id: nodes
    text: "Run `docker buildx ls` and find the two nodes, the `*` platforms and the BuildKit version."
  - id: ignore
    text: "Check `.dockerignore`, and read the `transferring context` size in a `--progress plain` build."
  - id: time
    text: "Time one build locally and one with `--builder cloud-ORG-BUILDER`, then run each a second time to see the cache."
  - id: multi
    text: "Build `--platform linux/amd64,linux/arm64` with `--push`, and compare with the same build under emulation."
  - id: history
    text: "Open a teammate's build in `docker buildx history ls` or Docker Desktop's Builds view."
  - id: back
    text: "Switch back with `docker buildx use default`, and check the `*` in `docker buildx ls`."
```
