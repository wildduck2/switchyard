---
id: pull-through-cache-and-mirrors
title: Pull-through caches
summary: "Twenty hosts pulling the same image from Docker Hub download it twenty times and spend twenty pulls of your limit. A pull-through cache fetches it once and serves every host from its own disk. Run one with registry:3, point daemons at it, see what it caches, for how long, and what it refuses, and cache registries other than Docker Hub."
minutes: 15
objectives:
  - Run registry:3 as a pull-through cache of Docker Hub, and point a daemon at it
  - Read what the cache holds and how long it keeps it, and know that it refuses pushes
  - Cache other registries, knowing that registry-mirrors covers Docker Hub only
sources:
  - title: "Distribution: mirror recipe"
    url: https://distribution.github.io/distribution/recipes/mirror/
  - title: "Distribution configuration: proxy"
    url: https://distribution.github.io/distribution/about/configuration/#proxy
resources:
  - title: "BuildKit: registry mirrors"
    url: https://docs.docker.com/build/buildkit/configure/#registry-mirror
    kind: docs
    note: "Mirrors for any registry in a buildx builder's buildkitd.toml."
  - title: "containerd: registry host configuration"
    url: https://github.com/containerd/containerd/blob/main/docs/hosts.md
    kind: reference
    note: "hosts.toml, which mirrors any registry for containerd and Kubernetes nodes."
  - title: Google's mirror of Docker Hub
    url: https://cloud.google.com/artifact-registry/docs/pull-cached-dockerhub-images
    kind: docs
    note: "mirror.gcr.io, a public cache of popular Docker Hub images."
---

## A registry that fetches for you

[[engine-administration]] pointed a daemon at a mirror with `registry-mirrors`. The mirror itself is an ordinary registry with one setting: the address of the registry it caches. It then refuses pushes, and answers pulls by fetching from upstream the first time and from its disk afterwards:

```sh
docker run -d --name hubcache --restart unless-stopped -p 5100:5000 \
  -v hubcache:/var/lib/registry \
  -e REGISTRY_PROXY_REMOTEURL=https://registry-1.docker.io \
  registry:3
```

```console
$ docker logs hubcache 2>&1 | grep -i -e proxy -e scheduler
time="…" level=info msg="Starting cached object TTL expiration scheduler..." …
time="…" level=info msg="Registry configured as a proxy cache to https://registry-1.docker.io" …
```

```diagram pull-through-cache
The daemon asks the cache; the cache asks upstream only when it does not have the image yet.
```

Your sandbox runs one: every node's daemon lists `http://mirror:5000` as its mirror, which is why the images you pull here cost Docker Hub almost nothing.

A cache contacts its upstream as it starts, and one that cannot reach it does not start at all. With a restart policy, it restarts in a loop; the log says why:

```console
$ docker ps -a --filter name=hubcache --format '{{.Status}}'
Restarting (2) Less than a second ago
$ docker logs hubcache 2>&1 | grep panic
panic: Get "http://mirror:5000/v2/": dial tcp: lookup mirror on 8.8.8.8:53: no such host
```

Here the upstream was that sandbox cache, `mirror`: a name the nodes resolve, but containers inside them do not.

## Pointing a daemon at it

On node2, add the cache in front of the mirror it already has, and reload:

```sh
jq '."registry-mirrors" = ["http://node1:5100"] + ."registry-mirrors"' /etc/docker/daemon.json > /tmp/d.json && mv /tmp/d.json /etc/docker/daemon.json
sandbox-dockerd reload
```

```console
$ docker info -f '{{json .RegistryConfig.IndexConfigs}}' | jq -c '.["docker.io"].Mirrors'
["http://node1:5100/","http://mirror:5000/"]
```

A mirror with an `http://` address needs no `insecure-registries` entry. The daemon tries the mirrors in order, then Docker Hub, and names the upstream namespace in each request, which the cache's access log, on its standard output, shows:

```console
$ docker pull -q busybox:1.36
docker.io/library/busybox:1.36
$ docker logs hubcache 2>/dev/null | grep busybox/manifests | cut -d'"' -f2
HEAD /v2/library/busybox/manifests/1.36?ns=docker.io HTTP/1.1
GET /v2/library/busybox/manifests/sha256:73aaf090f3d85aa34ee199857f03fa3a95c8ede2ffd4cc2cdb5b94e566b11662?ns=docker.io HTTP/1.1
GET /v2/library/busybox/manifests/sha256:bd44eb136a95dcc8dc58995e43abc40a413f2e8e3d4a2aae6bccbe94686acb05?ns=docker.io HTTP/1.1
GET /v2/library/busybox/manifests/sha256:f460228af1a366e38fde461b880629971d27e9c3b1d11d909cb6482fef7597ae?ns=docker.io HTTP/1.1
```

A HEAD resolves the tag; then come the index, this node's platform manifest, and that platform's attestation manifest.

## What it keeps, and what it refuses

The catalog lists what has been pulled through the cache, not everything upstream:

```console
$ curl -s localhost:5100/v2/_catalog
{"repositories":["library/busybox"]}
$ docker exec hubcache du -sh /var/lib/registry
2.0M	/var/lib/registry
```

Only the platform that was pulled is stored: 2 MB of busybox for one architecture, not every platform in its index. Tag lists, on the other hand, are passed through to upstream, so they show every tag Docker Hub has.

Each cached image has a **time to live**, 168 hours unless you set `REGISTRY_PROXY_TTL`; after it, the next pull fetches it again. Its log says so when it stores something:

```console
$ docker logs hubcache 2>&1 | grep -o 'Adding new scheduler entry.*ttl=[0-9hms.]*' | head -1
Adding new scheduler entry for library/busybox@sha256:73aaf090… with ttl=167h59m59.9999975s
```

It is a cache, not a registry you own: pushes are refused, and so are deletes.

```console
$ docker push localhost:5100/me/alpine:1
unauthorized
$ curl -s -X POST localhost:5100/v2/me/alpine/blobs/uploads/
{"errors":[{"code":"UNSUPPORTED","message":"The operation is unsupported."}]}
$ curl -s -o /dev/null -w '%{http_code}\n' -X DELETE localhost:5100/v2/library/busybox/manifests/sha256:73aaf090…
405
```

With `REGISTRY_PROXY_USERNAME` and `REGISTRY_PROXY_PASSWORD`, the cache pulls from Docker Hub as that account, with its limits and access to its private repositories. Anyone who can reach the cache can then pull those private images, so keep such a cache on a network you control.

```quiz
id: cache-first-pull
question: "Ten hosts pull `nginx:1.27` through an empty cache, one after another. How many pulls does Docker Hub count?"
options:
  - text: "One: the cache fetches it the first time and serves the other nine from disk"
    correct: true
  - text: "Ten: the cache forwards every pull"
    why: "Only misses go upstream; hits are served from the cache's storage."
  - text: "None: caches are free"
    why: "The cache's own fetch is a pull, counted against its address or account."
explain: "Hosts share the cache's single fetch, until the time to live runs out."
```

## Other registries

`registry-mirrors` applies to Docker Hub images only; `ghcr.io/…`, `quay.io/…` and your own registries are always contacted directly. One registry:3 cache fronts one upstream, so to cache GitHub's registry, run a second one:

```sh
docker run -d --name ghcrcache -p 5101:5000 -e REGISTRY_PROXY_REMOTEURL=https://ghcr.io registry:3
docker pull node1:5101/owner/image:tag
```

The image name then changes to the cache's, which Dockerfiles and Compose files must use. Two other clients can mirror any registry under its own name:

- **BuildKit**, for builds in a buildx builder, reads mirrors per registry from `buildkitd.toml`:

  ```toml
  [registry."ghcr.io"]
    mirrors = ["node1:5101"]
  ```

- **containerd**, as Kubernetes nodes use it, reads a `hosts.toml` per registry.

```quiz
id: mirror-scope-cache
question: "Hosts list the cache in registry-mirrors, but `docker pull ghcr.io/org/tool:1` still goes to GitHub. How do you cache it?"
options:
  - text: "Run a second cache with REGISTRY_PROXY_REMOTEURL=https://ghcr.io and pull through its name"
    correct: true
  - text: "Add ghcr.io to the same cache's REGISTRY_PROXY_REMOTEURL"
    why: "A registry:3 cache has exactly one upstream."
  - text: "Add ghcr.io to registry-mirrors"
    why: "registry-mirrors lists mirrors of Docker Hub; it has no way to say which registry an entry mirrors."
explain: "One cache per upstream; the daemon's mirrors cover Docker Hub only."
```

## Practice

```task
id: run-a-cache
title: A cache for node2
goal: |
  Run **hubcache** on node1 from `registry:3`, on port **5100**, as a pull-through cache of Docker Hub, **https://registry-1.docker.io**, with its data in the volume **hubcache**. Then point node2's daemon at it, before its current mirror, without restarting node2's daemon, and pull `busybox:1.36` on node2 through it.
hints:
  - "`-e REGISTRY_PROXY_REMOTEURL=https://registry-1.docker.io`."
  - "On node2: prepend `http://node1:5100` to `registry-mirrors` in `/etc/docker/daemon.json`, then `sandbox-dockerd reload`."
setup: |
  docker rm -f hubcache >/dev/null 2>&1
  docker volume rm hubcache >/dev/null 2>&1
  ssh node2 'sandbox-dockerd config-reset >/dev/null 2>&1; sandbox-dockerd reload >/dev/null 2>&1; docker rmi -f busybox:1.36 >/dev/null 2>&1; true'
checks:
  - name: hubcache caches Docker Hub on port 5100, in the hubcache volume
    run: docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}{{range .Mounts}}{{.Name}}{{end}} {{(index (index .HostConfig.PortBindings "5000/tcp") 0).HostPort}}' hubcache | grep -e REGISTRY_PROXY_REMOTEURL -e ' 5100'
    expect: |-
      REGISTRY_PROXY_REMOTEURL=https://registry-1.docker.io
      hubcache 5100
  - name: node2's daemon tries hubcache first
    node: 2
    run: docker info -f '{{json .RegistryConfig.IndexConfigs}}' | jq -r '.["docker.io"].Mirrors[0]'
    expect: http://node1:5100/
  - name: node2 has busybox:1.36
    node: 2
    run: docker image inspect -f '{{index .RepoTags 0}}' busybox:1.36
    expect: busybox:1.36
  - name: busybox came through hubcache
    run: curl -s --max-time 3 localhost:5100/v2/_catalog
    expect: '{"repositories":["library/busybox"]}'
solution: |
  docker run -d --name hubcache --restart unless-stopped -p 5100:5000 -v hubcache:/var/lib/registry -e REGISTRY_PROXY_REMOTEURL=https://registry-1.docker.io registry:3
  ssh node2 'jq ".\"registry-mirrors\" = [\"http://node1:5100\"] + .\"registry-mirrors\"" /etc/docker/daemon.json > /tmp/d.json && mv /tmp/d.json /etc/docker/daemon.json && sandbox-dockerd reload && docker pull -q busybox:1.36'
```

```mistakes Common mistakes
- **Pushing to the cache.** It only fetches from upstream; push to a registry of your own.
- **Expecting registry-mirrors to cover ghcr.io or quay.io.** It covers Docker Hub; run a cache per registry and use its name.
- **A cache with your Hub credentials on an open network.** Everyone who reaches it pulls your private images.
- **Restarting the daemon to add a mirror.** `registry-mirrors` is applied by a reload.
- **An upstream the cache cannot reach.** It exits as it starts; `docker logs` shows the panic.
```
