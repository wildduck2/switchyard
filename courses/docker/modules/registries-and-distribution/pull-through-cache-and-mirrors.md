---
id: pull-through-cache-and-mirrors
title: Pull-through caches
summary: "Twenty hosts pulling the same image from Docker Hub download it twenty times. Run registry:3 as a pull-through cache in front of a stand-in Docker Hub you control, point the daemon at it (a path works, though the recipe says it can't), and read every request and log line of a pull. Watch it follow a changed tag, serve stale tags when upstream is down, count hits and misses, expire content (only with deletes on), refuse pushes, and pull private images with its own credentials or a credential helper. Then mirror with BuildKit."
minutes: 35
objectives:
  - Run registry:3 as a pull-through cache, point a daemon at it, and read what a pull asks it for
  - Explain how the cache follows a changed tag, what it serves when upstream is down, and why the mirror decides what a tag means
  - Set the time to live, and know that expiry needs deletes enabled
  - Give a cache credentials for its upstream, with a password or a credential helper, and secure it
  - Cache registries other than Docker Hub, and mirror any registry in BuildKit
sources:
  - title: "Distribution: registry as a pull through cache"
    url: https://distribution.github.io/distribution/recipes/mirror/
  - title: "Distribution configuration: proxy"
    url: https://distribution.github.io/distribution/about/configuration/#proxy
  - title: Mirror the Docker Hub library
    url: https://docs.docker.com/docker-hub/image-library/mirror/
resources:
  - title: "BuildKit: registry mirrors"
    url: https://docs.docker.com/build/buildkit/configure/#registry-mirror
    kind: docs
    note: "Mirrors for any registry in a buildx builder's buildkitd.toml."
  - title: "containerd: registry host configuration"
    url: https://github.com/containerd/containerd/blob/main/docs/hosts.md
    kind: reference
    note: "hosts.toml, which mirrors any registry for containerd and Kubernetes nodes."
  - title: "Moby: ValidateMirror"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/pkg/registry/config.go
    kind: reference
    note: "What the daemon accepts in registry-mirrors: a path yes, a query, fragment or password no."
  - title: Google's mirror of Docker Hub
    url: https://cloud.google.com/artifact-registry/docs/pull-cached-dockerhub-images
    kind: docs
    note: "mirror.gcr.io, a public cache of popular Docker Hub images."
---
## A registry that fetches for you

The docs describe the problem: "If you have multiple instances of Docker running in your environment, such as multiple physical or virtual machines all running Docker, each daemon goes out to the internet and fetches an image it doesn't have locally" (from the docs, *Mirror the Docker Hub library*). Twenty hosts pulling the same image download it twenty times, and spend twenty pulls of Docker Hub's limit. A **pull-through cache** is a registry that fetches an image the first time someone asks for it, stores it, and serves everyone after that from its own disk:

> The Registry can be configured as a pull through cache. In this mode a Registry responds to all normal docker pull requests but stores all content locally.

The docs also name the alternative: "if the set of images you are using is well delimited, you can simply pull them manually and push them to a simple, local, private registry."

```diagram pull-through-cache
The daemon asks the cache; the cache asks upstream only when it does not have the image yet.
```

A cache in front of the real Docker Hub would spend real pulls each time you try something. So this lesson puts a stand-in in its place: **fakehub**, an ordinary `registry:3` on the network `hubnet`, holding `library/alpine:3.22`, the name Docker Hub gives the official `alpine` image. Because you control what it holds, you can also change it and watch what the cache does.

```console runnable
$ curl -s localhost:5200/v2/_catalog; curl -s localhost:5200/v2/library/alpine/tags/list; docker image ls -q alpine | wc -l
{"repositories":["library/alpine"]}
{"name":"library/alpine","tags":["3.22"]}
0
```

The node has no `alpine` image (`0`). Now the cache. It is `registry:3` with one setting, `proxy.remoteurl`, the upstream it fetches from:

```console runnable
$ docker run -d --name hubcache --restart unless-stopped --network hubnet -p 5100:5000 -v hubcache:/var/lib/registry -e REGISTRY_PROXY_REMOTEURL=http://fakehub:5000 -e REGISTRY_LOG_LEVEL=info registry:3 >/dev/null; sleep 2; docker logs hubcache 2>&1 | grep -o 'msg="[^"]*"'
msg="redis not configured"
msg="using inmemory blob descriptor cache"
msg="Starting cached object TTL expiration scheduler..."
msg="Starting upload purge in 15m0s"
msg="Registry configured as a proxy cache to http://fakehub:5000"
msg="Registry does not implement RepositoryRemover. Will not be able to delete repos and tags"
msg="providing prometheus metrics on /metrics"
msg="debug server listening :5001"
msg="listening on [::]:5000"
```

- **`--network hubnet`**: the cache reaches the stand-in by its name, `fakehub`. For the real Docker Hub, the value is `https://registry-1.docker.io`.
- **`-v hubcache:/var/lib/registry`**: the cached images, in a named volume.
- **`-e REGISTRY_PROXY_REMOTEURL=http://fakehub:5000`**: what makes it a cache.

The log shows three lines a plain registry doesn't print:

- **`Starting cached object TTL expiration scheduler...`**: the scheduler that forgets cached content after a while, in *How long it keeps things* below.
- **`Registry configured as a proxy cache to http://fakehub:5000`**.
- **`Registry does not implement RepositoryRemover. Will not be able to delete repos and tags`**: the cache can't delete through the API.

The cache contacts its upstream as it starts, and one that can't reach it doesn't start at all:

```console runnable
$ docker run -d --name badcache -e REGISTRY_PROXY_REMOTEURL=http://127.0.0.1:5999 registry:3 >/dev/null; sleep 3; docker ps -a --filter name=badcache --format '{{.Status}}'; docker logs badcache 2>&1 | grep -A2 panic; docker rm -f badcache >/dev/null
Exited (2) 3 seconds ago
panic: Get "http://127.0.0.1:5999/v2/": dial tcp 127.0.0.1:5999: connect: connection refused

goroutine 1 [running]:
```

**`Exited (2)`** after a Go **`panic`**: nothing listens on `127.0.0.1:5999`. To find out how to log in upstream, the cache sends `GET /v2/` and reads the challenge in the answer (from the source, `registry/proxy/proxyauth.go`):

```go
func getAuthURLs(remoteURL string) ([]string, error) {
	authURLs := []string{}

	remote, err := url.Parse(remoteURL)
	if err != nil {
		return nil, err
	}

	resp, err := http.Get(remoteURL + "/v2/")
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()

	for _, c := range challenge.ResponseChallenges(resp) {
		if strings.EqualFold(c.Scheme, "bearer") && realmAllowed(remote, c.Parameters["realm"]) {
			authURLs = append(authURLs, c.Parameters["realm"])
		}
	}

	return authURLs, nil
}
```

An error there reaches `app.go`, which panics (from the source, `registry/handlers/app.go`):

```go
	// configure as a pull through cache
	if config.Proxy.RemoteURL != "" {
		app.registry, err = proxy.NewRegistryPullThroughCache(ctx, app.registry, app.driver, config.Proxy)
		if err != nil {
			panic(err.Error())
		}
		app.isCache = true
		dcontext.GetLogger(app).Info("Registry configured as a proxy cache to ", config.Proxy.RemoteURL)
	}
```

With `--restart unless-stopped`, a cache whose upstream is down at boot restarts in a loop until it comes back.

## Pointing a daemon at it

The daemon setting is **`registry-mirrors`** in `daemon.json`, a list of URLs. Add the cache before the mirror the lab's nodes already use, and reload:

```console runnable
$ jq '."registry-mirrors" = ["http://node1:5100"] + ."registry-mirrors"' /etc/docker/daemon.json > d.json && sudo cp d.json /etc/docker/daemon.json; cat /etc/docker/daemon.json; sudo sandbox-dockerd reload
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://node1:5100",
    "http://mirror:5000"
  ]
}
```

`sandbox-dockerd reload` sends the daemon `SIGHUP`, like `systemctl reload docker`: *Configuring the daemon with daemon.json* in [[engine-administration]] lists `registry-mirrors` among the options a reload applies. A mirror with an `http://` address needs no `insecure-registries` entry.

```console runnable
$ docker info -f '{{json .RegistryConfig.IndexConfigs}}' | jq -c '.["docker.io"]'
{"Name":"docker.io","Mirrors":["http://node1:5100/","http://mirror:5000/"],"Secure":true,"Official":true}
```

The mirrors belong to **`docker.io`** only, which is why they sit under its entry in `IndexConfigs`. The daemon added a trailing `/` to each. `docker info` lists them too:

```console runnable
$ docker info 2>/dev/null | sed -n '/Registry Mirrors/,/Live Restore/p'
 Registry Mirrors:
  http://node1:5100/
  http://mirror:5000/
 Live Restore Enabled: false
```

### What may be a mirror

The Distribution recipe says "The URL of a pull-through registry mirror must be the root of a domain. No path components other than an optional trailing slash (`/`) are allowed", with a table that refuses `https://mirror.company.example/foo`, `#bar` and `?baz=1`. Ask the daemon, with `dockerd --validate`, which checks a configuration file without starting anything:

```console runnable
$ for m in http://node1:5100/cache 'http://node1:5100/?x=1' node1:5100 http://ci:pw@node1:5100; do echo "{\"registry-mirrors\": [\"$m\"]}" > m.json; dockerd --validate --config-file m.json 2>&1 | cut -c1-200; done
configuration OK
unable to configure the Docker daemon with file m.json: merged configuration validation from file and command line flags failed: invalid mirror: query or fragment at end of the URI "http://node1:5100/
unable to configure the Docker daemon with file m.json: merged configuration validation from file and command line flags failed: invalid mirror: no scheme specified for "node1:5100": must use either '
unable to configure the Docker daemon with file m.json: merged configuration validation from file and command line flags failed: invalid mirror: username/password not allowed in URI "http://ci:xxxxx@n
```

The path is **accepted**, and the other three are refused: a query, no scheme, and a user and password, whose password the message replaces with `xxxxx`. The daemon's check (from the source, `daemon/pkg/registry/config.go` in Docker 29.8.1):

```go
func ValidateMirror(mirrorURL string) (string, error) {
	// Fast path for missing scheme, as url.Parse splits by ":", which can
	// cause the hostname to be considered the "scheme" when using "hostname:port".
	if scheme, _, ok := strings.Cut(mirrorURL, "://"); !ok || scheme == "" {
		return "", invalidParamf("invalid mirror: no scheme specified for %q: must use either 'https://' or 'http://'", mirrorURL)
	}
	uri, err := url.Parse(mirrorURL)
	if err != nil {
		return "", invalidParamWrapf(err, "invalid mirror: %q is not a valid URI", mirrorURL)
	}
	if uri.Scheme != "http" && uri.Scheme != "https" {
		return "", invalidParamf("invalid mirror: unsupported scheme %q in %q: must use either 'https://' or 'http://'", uri.Scheme, uri)
	}
	if uri.RawQuery != "" || uri.Fragment != "" {
		return "", invalidParamf("invalid mirror: query or fragment at end of the URI %q", uri)
	}
	if uri.User != nil {
		// strip password from output
		uri.User = url.UserPassword(uri.User.Username(), "xxxxx")
		return "", invalidParamf("invalid mirror: username/password not allowed in URI %q", uri)
	}
	return strings.TrimSuffix(mirrorURL, "/") + "/", nil
}
```

Nothing refuses a path. To see one work, give the cache a path of its own with `http.prefix`:

```console runnable
$ docker run -d --name hubcache --network hubnet -p 5100:5000 -e REGISTRY_PROXY_REMOTEURL=http://fakehub:5000 -e REGISTRY_HTTP_PREFIX=/cache/ registry:3 >/dev/null; sleep 2; curl -s -o /dev/null -w '%{http_code} ' localhost:5100/v2/; curl -s -o /dev/null -w '%{http_code}\n' localhost:5100/cache/v2/
404 200
```

**`404`** at `/v2/`, **`200`** at `/cache/v2/`. Point the daemon at `http://node1:5100/cache`:

```console runnable
$ jq '."registry-mirrors" = ["http://node1:5100/cache"] + ."registry-mirrors"' /etc/docker/daemon.json > d.json && sudo cp d.json /etc/docker/daemon.json; sudo sandbox-dockerd reload; docker info 2>/dev/null | sed -n '/Registry Mirrors/,/Live Restore/p'
 Registry Mirrors:
  http://node1:5100/cache/
  http://mirror:5000/
 Live Restore Enabled: false
```

```console runnable
$ docker pull -q alpine:3.22; docker logs hubcache 2>/dev/null | cut -d'"' -f2 | cut -c1-100
docker.io/library/alpine:3.22
GET /v2/ HTTP/1.1
GET /cache/v2/ HTTP/1.1
HEAD /cache/v2/library/alpine/manifests/3.22?ns=docker.io HTTP/1.1
GET /cache/v2/library/alpine/manifests/sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b
GET /cache/v2/library/alpine/blobs/sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df0
GET /cache/v2/library/alpine/blobs/sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca6
```

The daemon sent every request under **`/cache/v2/`**. The first two lines, `/v2/` and `/cache/v2/`, are the two `curl` requests. So a mirror can sit under a path, and the recipe's table is out of date.

### The first pull

```console runnable
$ docker pull alpine:3.22
3.22: Pulling from library/alpine
16fc4f52163f: Pulling fs layer
16fc4f52163f: Download complete
16fc4f52163f: Pull complete
Digest: sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
Status: Downloaded newer image for alpine:3.22
docker.io/library/alpine:3.22
```

An ordinary pull, of `docker.io/library/alpine:3.22`: the name still says Docker Hub. What reached the cache, from its access log on standard output:

```console runnable
$ docker logs hubcache 2>/dev/null | cut -d'"' -f2,3 | cut -c1-110
HEAD /v2/library/alpine/manifests/3.22?ns=docker.io HTTP/1.1" 200 0
GET /v2/library/alpine/manifests/sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f?ns=do
GET /v2/library/alpine/blobs/sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547?ns=docker
GET /v2/library/alpine/blobs/sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306?ns=docker
```

- **`HEAD …/manifests/3.22`**: the tag, resolved to a digest.
- **`GET …/manifests/sha256:2e1a7aa4…`**: the manifest, by that digest, the one `docker pull` printed.
- **`GET …/blobs/sha256:e09dd31e…`** and **`…/blobs/sha256:16fc4f52…`**: the config and the layer.
- **`?ns=docker.io`** on each: the daemon names the registry the image belongs to, since the mirror stands in for it.

On its standard error, the cache logged what it did:

```console runnable
$ docker logs hubcache 2>&1 >/dev/null | grep -o 'msg="[^"]*"' | grep -v 'response completed' | tail -n +10 | sort | uniq -c
      1 msg="Adding new scheduler entry for library/alpine@sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306 with ttl=167h59m59.999998s"
      1 msg="Adding new scheduler entry for library/alpine@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f with ttl=167h59m59.999997875s"
      1 msg="Adding new scheduler entry for library/alpine@sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547 with ttl=167h59m59.999998583s"
      6 msg="Challenge established with upstream: http://fakehub:5000/v2/"
```

**Three `Adding new scheduler entry` lines**, one for each object it fetched and stored, each to expire in 168 hours. **`Challenge established with upstream`**, six times for one pull: before each request to upstream, the cache checks whether it knows how upstream wants to be authenticated (from the source, `registry/proxy/proxyregistry.go`):

```go
// tryEstablishChallenges will attempt to get a challenge type for the upstream if none currently exist
func (r *remoteAuthChallenger) tryEstablishChallenges(ctx context.Context) error {
	r.Lock()
	defer r.Unlock()

	remoteURL := r.remoteURL
	remoteURL.Path = "/v2/"
	challenges, err := r.cm.GetChallenges(remoteURL)
	if err != nil {
		return err
	}

	if len(challenges) > 0 {
		return nil
	}

	// establish challenge type with upstream
	if err := ping(r.cm, remoteURL.String(), challengeHeader); err != nil {
		return err
	}
	dcontext.GetLogger(ctx).Infof("Challenge established with upstream: %s", remoteURL.Redacted())

	return nil
}
```

`fakehub` asks for no authentication, so its `/v2/` answer has no challenge, nothing is remembered, and the cache pings again next time. Against an upstream that does ask, like Docker Hub, it pings once.

### When the mirror is down

The daemon tries the mirrors in order, then the registry itself. Stop the cache and pull something:

```console runnable
$ docker stop hubcache >/dev/null; docker rmi busybox:1.36 >/dev/null 2>&1; docker pull -q busybox:1.36; echo "exit $?"; sandbox-dockerd logs 400 | grep 'node1:5100' | grep -o 'msg="[^"]*"' | tail -2 | cut -c1-220
docker.io/library/busybox:1.36
exit 0
msg="Reloaded configuration"
msg="trying next host"
```

The pull worked. In the daemon's log, the `Reloaded configuration` line is from the reload, and **`trying next host`** is the pull: `node1:5100` didn't answer, and the daemon went on to the next mirror, `mirror:5000`. A mirror that is down costs a failed connection, not a failed pull.

## What the cache keeps

```console runnable
$ curl -s localhost:5100/v2/_catalog; docker exec hubcache find /var/lib/registry/docker/registry/v2/blobs -name data | wc -l; sleep 6; docker exec hubcache ls /var/lib/registry
{"repositories":["library/alpine"]}
3
docker
scheduler-state.json
```

The **catalog** lists only what has been pulled through the cache. **Three blobs** on disk: the manifest, config and layer. And `scheduler-state.json`, which the scheduler writes every 5 seconds when something changed:

```console runnable
$ docker exec hubcache cat /var/lib/registry/scheduler-state.json | jq .
{
  "library/alpine@sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306": {
    "Key": "library/alpine@sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306",
    "ExpiryData": "2026-10-12T04:01:54.698259042Z",
    "EntryType": 0
  },
  "library/alpine@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f": {
    "Key": "library/alpine@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f",
    "ExpiryData": "2026-10-12T04:01:54.657147125Z",
    "EntryType": 1
  },
  "library/alpine@sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547": {
    "Key": "library/alpine@sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547",
    "ExpiryData": "2026-10-12T04:01:54.674480084Z",
    "EntryType": 0
  }
}
```

- **`Key`**: the repository and digest.
- **`ExpiryData`**: when it expires, 7 days after the pull.
- **`EntryType`**: `0` for a blob, `1` for a manifest (from the source, `registry/proxy/scheduler/scheduler.go`, `entryTypeBlob = iota` followed by `entryTypeManifest`).

Tag lists are not the cache's own. Push a second tag to the stand-in, and ask the cache:

```console runnable
$ docker tag busybox localhost:5200/library/alpine:edge; docker push -q localhost:5200/library/alpine:edge >/dev/null 2>&1; curl -s localhost:5100/v2/library/alpine/tags/list; curl -s localhost:5100/v2/_catalog
{"name":"library/alpine","tags":["3.22","edge"]}
{"repositories":["library/alpine"]}
```

`edge` is listed, though nobody pulled it through the cache: the tag list came from upstream. The catalog is still the cache's own.

### Hits and misses

Remove the image and pull it again, then read the cache's metrics:

```console runnable
$ docker rmi alpine:3.22 >/dev/null; docker pull -q alpine:3.22; docker exec hubcache wget -qO- localhost:5001/metrics | grep -E '^registry_proxy_(hits|misses|requests)_total'
docker.io/library/alpine:3.22
registry_proxy_hits_total{type="blob"} 2
registry_proxy_hits_total{type="manifest"} 3
registry_proxy_misses_total{type="blob"} 2
registry_proxy_misses_total{type="manifest"} 1
registry_proxy_requests_total{type="blob"} 4
registry_proxy_requests_total{type="manifest"} 4
```

| Metric | Manifest | Blob | Where they came from |
| --- | --- | --- | --- |
| `registry_proxy_requests_total` | 4 | 4 | Each pull asked for the manifest twice (`HEAD` by tag, `GET` by digest) and for two blobs. |
| `registry_proxy_misses_total` | 1 | 2 | Fetched from upstream: the manifest once, both blobs on the first pull. |
| `registry_proxy_hits_total` | 3 | 2 | Served from disk: everything after the first fetch. |

The manifest counters are set in `proxymanifeststore.go`, where `fromRemote` says whether the manifest came from upstream:

```go
func (pms proxyManifestStore) Get(ctx context.Context, dgst digest.Digest, options ...distribution.ManifestServiceOption) (distribution.Manifest, error) {
	// At this point `dgst` was either specified explicitly, or returned by the
	// tagstore with the most recent association.
	var fromRemote bool
	manifest, err := pms.localManifests.Get(ctx, dgst, options...)
	if err != nil {
		if err := pms.authChallenger.tryEstablishChallenges(ctx); err != nil {
			return nil, err
		}

		manifest, err = pms.remoteManifests.Get(ctx, dgst, options...)
		if err != nil {
			return nil, err
		}
		fromRemote = true
	}

	_, payload, err := manifest.Payload()
	if err != nil {
		return nil, err
	}

	proxyMetrics.ManifestPush(uint64(len(payload)), !fromRemote)
	if fromRemote {
		proxyMetrics.ManifestPull(uint64(len(payload)))

```

`ManifestPush` counts a request, and a hit when `!fromRemote`; `ManifestPull` counts a miss (from the source, `proxymetrics.go`):

```go
func (pmc *proxyMetricsCollector) ManifestPull(bytesPulled uint64) {
	atomic.AddUint64(&pmc.manifestMetrics.Misses, 1)
	atomic.AddUint64(&pmc.manifestMetrics.BytesPulled, bytesPulled)

	misses.WithValues("manifest").Inc(1)
	pulledBytes.WithValues("manifest").Inc(float64(bytesPulled))
}

// ManifestPush tracks metrics about manifests pushed to clients
func (pmc *proxyMetricsCollector) ManifestPush(bytesPushed uint64, isHit bool) {
	atomic.AddUint64(&pmc.manifestMetrics.Requests, 1)
	atomic.AddUint64(&pmc.manifestMetrics.BytesPushed, bytesPushed)

	requests.WithValues("manifest").Inc(1)
	pushedBytes.WithValues("manifest").Inc(float64(bytesPushed))

	if isHit {
		atomic.AddUint64(&pmc.manifestMetrics.Hits, 1)

		hits.WithValues("manifest").Inc(1)
	}
}
```

A high miss count means many images are pulled once; a hit rate that drops after a week is the time to live at work.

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
explain: "Hosts share the cache's single fetch, until the time to live runs out. The docs: \"Mirrors of Docker Hub are still subject to Docker's fair use policy.\""
```

## When upstream changes, or goes away

The docs: "When a pull is attempted with a tag, the Registry checks the remote to ensure if it has the latest version of the requested content." Pull `alpine:3.22` through the cache, which then has it:

```console runnable
$ docker pull -q alpine:3.22; docker image inspect -f '{{.Id}}' alpine:3.22
docker.io/library/alpine:3.22
sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
```

Change what the tag means upstream: a container that creates `/rebuilt`, committed and pushed to the stand-in under the same tag:

```console runnable
$ docker run --name mod alpine:3.22 touch /rebuilt; docker commit mod localhost:5200/library/alpine:3.22 >/dev/null; docker rm mod >/dev/null; docker push -q localhost:5200/library/alpine:3.22; docker rmi localhost:5200/library/alpine:3.22 >/dev/null
localhost:5200/library/alpine:3.22
```

Pull again:

```console runnable
$ docker pull alpine:3.22; docker image inspect -f '{{.Id}}' alpine:3.22; docker run --rm alpine:3.22 ls /rebuilt
3.22: Pulling from library/alpine
0354f51a1b9b: Pulling fs layer
0354f51a1b9b: Download complete
0354f51a1b9b: Pull complete
Digest: sha256:c8533e7602afb83163e537f09896cdfdbc0a91ca4f0b7ff48bb25dacd464bcd4
Status: Downloaded newer image for alpine:3.22
docker.io/library/alpine:3.22
sha256:c8533e7602afb83163e537f09896cdfdbc0a91ca4f0b7ff48bb25dacd464bcd4
/rebuilt
```

A new digest, **`c8533e76…`**, and the file is there: the cache asked upstream about the tag and fetched the new manifest. It kept the old one:

```console runnable
$ docker exec hubcache find /var/lib/registry/docker/registry/v2/repositories/library/alpine/_manifests/revisions -name link | wc -l; docker exec hubcache cat /var/lib/registry/docker/registry/v2/repositories/library/alpine/_manifests/tags/3.22/current/link; echo
2
sha256:c8533e7602afb83163e537f09896cdfdbc0a91ca4f0b7ff48bb25dacd464bcd4
```

**Two manifest revisions** stored, and the tag's `current/link` points at the new one. The tag lookup goes to upstream first and falls back to the cache's own tag (from the source, `registry/proxy/proxytagservice.go`):

```go
// Get attempts to get the most recent digest for the tag by checking the remote
// tag service first and then caching it locally.  If the remote is unavailable
// the local association is returned
func (pt proxyTagService) Get(ctx context.Context, tag string) (v1.Descriptor, error) {
	err := pt.authChallenger.tryEstablishChallenges(ctx)
	if err == nil {
		desc, err := pt.remoteTags.Get(ctx, tag)
		if err == nil {
			err := pt.localTags.Tag(ctx, tag, desc)
			if err != nil {
				return v1.Descriptor{}, err
			}
			return desc, nil
		}
	}

	desc, err := pt.localTags.Get(ctx, tag)
	if err != nil {
		return v1.Descriptor{}, err
	}
	return desc, nil
}
```

So stop the upstream. A tag the cache has, and one it doesn't:

```console runnable
$ docker pull -q localhost:5100/library/alpine:3.22; docker tag busybox localhost:5200/library/alpine:edge; docker push -q localhost:5200/library/alpine:edge; curl -s localhost:5100/v2/library/alpine/tags/list
localhost:5100/library/alpine:3.22
localhost:5200/library/alpine:edge

 Info -> Not all multiplatform-content is present and only the available single-platform image was pushed
         sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e -> sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83
{"name":"library/alpine","tags":["3.22","edge"]}
```

`3.22` was pulled through the cache; `edge` is only upstream. The `Info` lines are the push's: the node has only its own platform of busybox, so the push sent that platform's manifest instead of the whole index, as *Tagging and pushing to a registry* in [[images-and-registries]] showed. Now stop **fakehub**:

```console runnable
$ docker stop fakehub >/dev/null; sleep 2; T=$(date +%s); sleep 2; docker rmi localhost:5100/library/alpine:3.22 >/dev/null; docker pull -q localhost:5100/library/alpine:3.22; docker pull -q localhost:5100/library/alpine:edge; curl -s localhost:5100/v2/library/alpine/tags/list
localhost:5100/library/alpine:3.22
Error response from daemon: failed to resolve reference "localhost:5100/library/alpine:edge": localhost:5100/library/alpine:edge: not found
{"name":"library/alpine","tags":["3.22"]}
```

- **`3.22`** still pulls: the remote lookup failed, and the cache answered with its own tag. Nothing tells the client that the answer may be stale.
- **`edge`** is **`not found`**: the cache never had it.
- The **tag list** falls back too, to the tags the cache has.

```console runnable
$ docker start fakehub >/dev/null; sleep 2; curl -s localhost:5100/v2/library/alpine/tags/list
{"name":"library/alpine","tags":["3.22","edge"]}
```

Back up, the tag list is upstream's again.

### The cache decides what a tag means

`edge` on the stand-in is really busybox. Pull it by Docker Hub's name, through the daemon's mirror:

```console runnable
$ docker pull -q alpine:edge; docker run --rm alpine:edge sh -c 'command -v apk || echo no apk'
docker.io/library/alpine:edge
no apk
```

**`no apk`**: Alpine's package manager isn't there, because the image is busybox, served as `docker.io/library/alpine:edge`. The daemon checks that content matches its digest, but a tag is just a name the registry answers for, and a mirror answers for Docker Hub. Run only mirrors you trust, over TLS when they aren't on your machine, and pin digests (`alpine@sha256:…`) where it matters: no mirror can serve other content for a digest.

## How long it keeps things

`proxy.ttl` sets how long a cached object stays: "Cache 168h(7 days) by default, set to 0 to disable cache expiration" (from the docs). The source agrees:

```go
	if config.TTL == nil {
		// Default TTL is 7 days
		ttl = &repositoryTTL
	} else if *config.TTL > 0 {
		ttl = config.TTL
	} else {
		// TTL is disabled, never expire
		ttl = nil
	}
```

The docs add a warning: "For the scheduler to clean up old entries, `delete` must be enabled in the registry configuration." Test it with two caches that keep things for **20 seconds**, one with deletes turned off:

```console runnable
$ docker run -d --name ttloff --network hubnet -p 5102:5000 -e REGISTRY_PROXY_REMOTEURL=http://fakehub:5000 -e REGISTRY_PROXY_TTL=20s -e REGISTRY_STORAGE_DELETE_ENABLED=false registry:3 >/dev/null; docker run -d --name ttlon --network hubnet -p 5103:5000 -e REGISTRY_PROXY_REMOTEURL=http://fakehub:5000 -e REGISTRY_PROXY_TTL=20s registry:3 >/dev/null; sleep 2; for p in 5102 5103; do docker pull -q localhost:$p/library/alpine:3.22 >/dev/null; docker rmi localhost:$p/library/alpine:3.22 >/dev/null; done; sleep 6; for c in ttloff ttlon; do echo "$c: $(docker exec $c find /var/lib/registry/docker/registry/v2/blobs -name data | wc -l) blobs, $(docker exec $c cat /var/lib/registry/scheduler-state.json | jq length) entries"; done
ttloff: 3 blobs, 3 entries
ttlon: 3 blobs, 3 entries
```

Each holds **3 blobs**, with **3 scheduler entries**. Twenty seconds later:

```console runnable
$ sleep 20; for c in ttloff ttlon; do echo "$c: $(docker exec $c find /var/lib/registry/docker/registry/v2/blobs -name data | wc -l) blobs, $(docker exec $c find /var/lib/registry/docker/registry/v2/repositories -path '*revisions*' -name link | wc -l) revisions"; docker logs $c 2>&1 | grep -e 'level=error' -e 'Deleting blob' | grep -o 'msg="[^"]*"' | cut -c1-150; done
ttloff: 3 blobs, 1 revisions
msg="Scheduler error returned from OnExpire(library/alpine@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f): operation unsuppo
msg="Scheduler error returned from OnExpire(library/alpine@sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547): operation unsuppo
msg="Scheduler error returned from OnExpire(library/alpine@sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306): operation unsuppo
ttlon: 1 blobs, 0 revisions
msg="Deleting blob: /docker/registry/v2/blobs/sha256/e0/e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547"
msg="Deleting blob: /docker/registry/v2/blobs/sha256/16/16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306"
```

- **`ttloff`** logged **`Scheduler error returned from OnExpire(…): operation unsupported`** for each of the three objects, and kept all 3 blobs and its manifest revision. They stay on disk for good.
- **`ttlon`** logged **`Deleting blob`** for the config and the layer and removed them. One blob is left, the manifest's own: the code that would schedule it is commented out (`// pms.scheduler.AddBlob(blobRef, repositoryTTL)` in `proxymanifeststore.go`).

`registry:3`'s own configuration file sets `storage.delete.enabled: true`, as *Running a registry* showed, so a cache from the image cleans up unless you turn deletes off. What expiry does (from the source, `proxyregistry.go`):

```go
		s.OnBlobExpire(func(ref reference.Reference) error {
			var r reference.Canonical
			var ok bool
			if r, ok = ref.(reference.Canonical); !ok {
				return fmt.Errorf("unexpected reference type : %T", ref)
			}

			repo, err := registry.Repository(ctx, r)
			if err != nil {
				return err
			}

			blobs := repo.Blobs(ctx)

			// Clear the repository reference and descriptor caches
			err = blobs.Delete(ctx, r.Digest())
			if err != nil {
				return err
			}

			err = v.RemoveBlob(r.Digest().String())
			if err != nil {
				return err
			}

			return nil
		})
```

The tag links and the catalog entry stay:

```console runnable
$ docker exec ttlon find /var/lib/registry/docker/registry/v2/repositories -name link | cut -d/ -f8-; curl -s localhost:5103/v2/_catalog
repositories/library/alpine/_manifests/tags/3.22/current/link
repositories/library/alpine/_manifests/tags/3.22/index/sha256/2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f/link
{"repositories":["library/alpine"]}
```

The next pull fetches the expired objects again:

```console runnable
$ docker pull -q localhost:5103/library/alpine:3.22; docker exec ttlon find /var/lib/registry/docker/registry/v2/blobs -name data | wc -l
localhost:5103/library/alpine:3.22
3
```

Back to 3 blobs. A long time to live saves upstream pulls, and a short one frees disk sooner; either way, a tag pulled through the cache is checked against upstream on every pull, as above.

```quiz
id: cache-ttl-delete
question: "A cache runs with `REGISTRY_PROXY_TTL=24h` and `REGISTRY_STORAGE_DELETE_ENABLED=false`. What happens to an image a day after it was pulled through it?"
options:
  - text: "Its blobs stay on disk, and the log shows Scheduler error … operation unsupported"
    correct: true
  - text: "Its blobs are deleted, since the time to live is separate from deletes"
    why: "Expiry deletes through the same storage code as the API, which refuses with deletes turned off."
  - text: "The cache refuses to start, because a time to live needs deletes"
    why: "It starts; the error appears only when an entry expires."
explain: "As the docs warn, the scheduler cleans up only with `storage.delete.enabled: true`, which registry:3's own file sets."
```

## What it refuses

A cache only fetches:

```console runnable
$ docker tag busybox localhost:5100/me/b:1; docker push localhost:5100/me/b:1; curl -s -X POST localhost:5100/v2/me/b/blobs/uploads/; echo
The push refers to repository [localhost:5100/me/b]
55d2dadd4bbc: Unavailable
error from registry: unsupported
unsupported
{"errors":[{"code":"UNSUPPORTED","message":"The operation is unsupported."}]}
```

The push stops with **`unsupported`**, the message of the `UNSUPPORTED` error that the `curl` gets for starting an upload. Deletes too:

```console runnable
$ D=$(curl -sI -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5100/v2/library/alpine/manifests/3.22 | tr -d '\r' | awk 'tolower($1)=="docker-content-digest:" {print $2}'); curl -s -w ' %{http_code}\n' -X DELETE localhost:5100/v2/library/alpine/manifests/$D
{"errors":[{"code":"UNSUPPORTED","message":"The operation is unsupported."}]}
 405
```

**`405`**. The manifest store of a cache refuses both (from the source, `proxymanifeststore.go`):

```go
func (pms proxyManifestStore) Put(ctx context.Context, manifest distribution.Manifest, options ...distribution.ManifestServiceOption) (digest.Digest, error) {
	var d digest.Digest
	return d, distribution.ErrUnsupported
}

func (pms proxyManifestStore) Delete(ctx context.Context, dgst digest.Digest) error {
	return distribution.ErrUnsupported
}
```

Push your own images to a registry of your own, not to the cache.

## A cache with credentials

Without a login, Docker Hub limits pulls by address, and private repositories are out of reach. The cache can log in to its upstream, with `proxy.username` and `proxy.password`. Run a second stand-in, **privhub**, that requires a password, with `team/secret:1` pushed to it:

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' localhost:5300/v2/team/secret/tags/list
401
```

`401` without a password. A cache with no credentials:

```console runnable
$ docker run -d --name nocreds --network hubnet -p 5104:5000 -e REGISTRY_PROXY_REMOTEURL=http://privhub:5000 registry:3 >/dev/null; sleep 2; docker pull localhost:5104/team/secret:1; curl -s localhost:5104/v2/team/secret/tags/list; echo
Error response from daemon: failed to resolve reference "localhost:5104/team/secret:1": localhost:5104/team/secret:1: not found
{"errors":[{"code":"NAME_UNKNOWN","message":"repository name not known to registry","detail":{"name":"team/secret"}}]}
```

**`not found`**, and the tag list gives **`NAME_UNKNOWN`**: upstream refused, and the cache has nothing. With credentials:

```console runnable
$ docker run -d --name withcreds --network hubnet -p 5105:5000 -e REGISTRY_PROXY_REMOTEURL=http://privhub:5000 -e REGISTRY_PROXY_USERNAME=cacheuser -e REGISTRY_PROXY_PASSWORD=hub-pass-19 registry:3 >/dev/null; sleep 2; curl -s localhost:5105/v2/team/secret/tags/list; docker pull -q localhost:5105/team/secret:1
{"name":"team/secret","tags":["1"]}
localhost:5105/team/secret:1
```

The tag list and the pull work, and **the client sent no password**. That is the docs' warning:

> If you specify a username and password, it's very important to understand that private resources that this user has access to Docker Hub is made available on your mirror. **You must secure your mirror** by implementing authentication if you expect these resources to stay private!

Put the cache behind TLS and htpasswd, as *TLS and authentication* did for a plain registry, or keep it on a network only your hosts reach.

```console runnable
$ docker logs withcreds 2>&1 | grep -c 'Challenge established'; docker logs privhub 2>&1 | grep -o 'auth.user.name=[a-z]*' | sort | uniq -c
1
     46 auth.user.name=cacheuser
```

**One** `Challenge established` this time: `privhub` answers `/v2/` with a `Basic` challenge, which the cache remembers. And privhub's log names **`cacheuser`** for every authorized request, the setup's push included: upstream sees the cache's account, not the hosts behind it.

### A credential helper instead of a password

`proxy.exec` runs a command for the credentials instead: "Run a custom exec-based Docker credential helper to retrieve the credentials to authenticate with the upstream registry" (from the docs). It speaks the protocol of the CLI's helpers, which *TLS and authentication* traced: the command is run with `get`, the host on standard input, and answers JSON:

```console runnable
$ cat helper/creds.sh
#!/bin/sh
# creds.sh: a credential helper for the cache; answers get with a fixed login
read -r host
echo "$1 $host" >> /tmp/calls.log
printf '{"ServerURL":"%s","Username":"cacheuser","Secret":"hub-pass-19"}\n' "$host"
```

```console runnable
$ docker run -d --name execcache --network hubnet -p 5106:5000 -v /home/learner/lab/cache/helper:/helper:ro -e REGISTRY_PROXY_REMOTEURL=http://privhub:5000 -e REGISTRY_PROXY_EXEC_COMMAND=/helper/creds.sh -e REGISTRY_PROXY_EXEC_LIFETIME=1h registry:3 >/dev/null; sleep 2; docker pull -q localhost:5106/team/secret:1; curl -s localhost:5106/v2/team/secret/tags/list; docker exec execcache cat /tmp/calls.log
localhost:5106/team/secret:1
{"name":"team/secret","tags":["1"]}
get privhub:5000
```

One call, **`get privhub:5000`**. The cache reuses the answer for `lifetime`, here `1h`, then runs the command again; "If set to zero, the command will be executed for every request. If not set, the command will only be executed once" (from the docs). The source (from `registry/proxy/proxyauth_exec.go`):

```go
func (c *execCredentials) Basic(url *url.URL) (string, string) {
	c.m.Lock()
	defer c.m.Unlock()

	now := time.Now()
	if c.creds != nil && (c.lifetime == nil || now.Before(c.expiry)) {
		return c.creds.Username, c.creds.Secret
	}

	creds, err := client.Get(c.helper, url.Host)
	if err != nil {
		logrus.Errorf("failed to run command: %v", err)
		return "", ""
	}
	c.creds = creds
	if c.lifetime != nil && *c.lifetime > 0 {
		c.expiry = now.Add(*c.lifetime)
	}

	return c.creds.Username, c.creds.Secret
}
```

`client.Get` is the same function the Docker CLI uses to call its helpers, from `docker-credential-helpers`. A helper can then fetch short-lived tokens, so no long-lived password sits in the cache's configuration.

```quiz
id: cache-credentials
question: "A cache runs with `REGISTRY_PROXY_USERNAME` and `REGISTRY_PROXY_PASSWORD` for an account that can read a private repository. Who can pull that repository through the cache?"
options:
  - text: "Anyone who can reach the cache, unless the cache itself requires authentication"
    correct: true
  - text: "Only clients that log in with the same account"
    why: "The cache uses its own credentials upstream; clients sent none in the lesson and got the image."
  - text: "Nobody: private repositories are never cached"
    why: "They are cached like any other: the docs note that 'These private repositories are stored in the proxy cache's storage.'"
explain: "Secure the cache with TLS and authentication, or keep it on a private network."
```

## Other registries and other clients

`registry-mirrors` is for Docker Hub only. The recipe says: "Currently Docker daemon supports only mirrors of Docker Hub. It is not possible to run the Docker daemon against a pull through cache with another upstream registry." `IndexConfigs` showed it: the mirrors sit under `docker.io`. And "It's currently possible to mirror only one upstream registry at a time", so one `registry:3` caches one upstream.

To cache `ghcr.io`, run a second cache with `REGISTRY_PROXY_REMOTEURL=https://ghcr.io`, and pull through its name, `node1:5101/owner/image:tag`. The image names in Dockerfiles and Compose files change to the cache's.

**BuildKit** in a builder of its own, such as the `docker-container` driver's, runs outside the daemon and reads its registry settings from `buildkitd.toml`, which can mirror **any** registry, under that registry's own name. Make a `docker-container` builder on `hubnet` that mirrors `docker.io` through the cache:

```console runnable
$ cat bk.toml; docker buildx create --name mirrored --driver docker-container --driver-opt network=hubnet --buildkitd-config bk.toml --bootstrap >/dev/null 2>&1; docker buildx ls --format '{{.Name}} {{.DriverEndpoint}} {{.Status}}' | grep mirrored
[registry."docker.io"]
  mirrors = ["hubcache:5000"]
[registry."hubcache:5000"]
  http = true
mirrored docker-container
mirrored0 unix:///var/run/docker.sock running
```

- **`[registry."docker.io"] mirrors = ["hubcache:5000"]`**: pulls from Docker Hub go to the cache first.
- **`[registry."hubcache:5000"] http = true`**: the cache speaks plain HTTP.
- **`--buildkitd-config bk.toml`** copies the file into the builder; **`--driver-opt network=hubnet`** puts its container on the network where `hubcache` resolves.

```console runnable
$ printf 'FROM alpine:edge\nRUN command -v apk || echo no apk\n' | docker buildx build --builder mirrored --progress plain --no-cache - 2>&1 | grep -E '^#[0-9]+ (\[|resolve|no apk|DONE)' | head -8
#1 [internal] load build definition from Dockerfile
#1 DONE 0.0s
#2 [internal] load metadata for docker.io/library/alpine:edge
#2 DONE 0.0s
#3 [internal] load .dockerignore
#3 DONE 0.0s
#4 [1/2] FROM docker.io/library/alpine:edge@sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83
#4 resolve docker.io/library/alpine:edge@sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83 done
```

`docker.io/library/alpine:edge` resolved to **`sha256:365a051f…`**, busybox's manifest on the stand-in. The cache's access log names the client:

```console runnable
$ docker logs hubcache 2>/dev/null | tail -n 3 | cut -d'"' -f2,6 | cut -c1-150
GET /v2/library/alpine/manifests/sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83?ns=docker.io HTTP/1.1"buildkit/v0.33
GET /v2/library/alpine/blobs/sha256:d2482869a6b838d3b4c9cad0c8085c06277909482771eb525d298fc3a7d07927?ns=docker.io HTTP/1.1"buildkit/v0.33
GET /v2/library/alpine/blobs/sha256:55d2dadd4bbc7132e31b89f47d8f7cc517cac013563328b707c933d42c4a2c07?ns=docker.io HTTP/1.1"buildkit/v0.33
```

**`buildkit/v0.33`**, with `?ns=docker.io` like the daemon. The default builder, whose BuildKit runs inside the daemon, pulls with the daemon's settings, so it gets the same busybox:

```console runnable
$ printf 'FROM alpine:edge\nRUN command -v apk || echo no apk\n' | docker build --progress plain --no-cache - 2>&1 | grep -E 'no apk|apk'
#5 [2/2] RUN command -v apk || echo no apk
#5 0.092 no apk
```

For `ghcr.io`, the same file takes `[registry."ghcr.io"] mirrors = ["node1:5101"]`, and image names stay `ghcr.io/…`. Kubernetes nodes and other containerd clients read a `hosts.toml` per registry, which can do the same.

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
explain: "One cache per upstream; the daemon's mirrors cover Docker Hub only. BuildKit's buildkitd.toml can mirror any registry under its own name."
```

## Practice

```task
id: run-a-cache
title: A cache for node2
goal: |
  Run **hubcache** on node1 from `registry:3`, on port **5100**, as a pull-through cache of Docker Hub, **https://registry-1.docker.io**, with its data in the volume **hubcache**. Then point node2's daemon at it, before its current mirror, without restarting node2's daemon, and pull `busybox:1.36` on node2 through it.
hints:
  - "`-e REGISTRY_PROXY_REMOTEURL=https://registry-1.docker.io`."
  - "On node2: prepend `http://node1:5100` to `registry-mirrors` in `/etc/docker/daemon.json`, then `sudo sandbox-dockerd reload`."
setup: |
  docker rm -f hubcache >/dev/null 2>&1
  docker volume rm hubcache >/dev/null 2>&1
  ssh node2 'sudo sandbox-dockerd config-reset >/dev/null 2>&1; sudo sandbox-dockerd reload >/dev/null 2>&1; docker rmi -f busybox:1.36 >/dev/null 2>&1; true'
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
  ssh node2 'jq ".\"registry-mirrors\" = [\"http://node1:5100\"] + .\"registry-mirrors\"" /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd reload && docker pull -q busybox:1.36'
```

```task
id: cache-a-stand-in
title: A cache that forgets after an hour
goal: |
  A registry called **upstream** runs on the network **cachenet** and holds `library/busybox:1`. Run **edgecache** from `registry:3`, on **cachenet**, published on port **5110**, as a pull-through cache of `http://upstream:5000` that keeps what it fetches for **1h**. Then pull `localhost:5110/library/busybox:1` through it.
hints:
  - "`--network cachenet`, so the name `upstream` resolves."
  - "`REGISTRY_PROXY_REMOTEURL` and `REGISTRY_PROXY_TTL`."
setup: |
  docker rm -f -v edgecache upstream >/dev/null 2>&1
  docker network rm cachenet >/dev/null 2>&1
  docker network create cachenet >/dev/null
  docker run -d --name upstream --network cachenet -p 5210:5000 registry:3 >/dev/null
  sleep 2
  docker tag busybox localhost:5210/library/busybox:1
  docker push -q localhost:5210/library/busybox:1 >/dev/null 2>&1
  docker rmi localhost:5210/library/busybox:1 localhost:5110/library/busybox:1 >/dev/null 2>&1
  true
checks:
  - name: edgecache caches http://upstream:5000 for 1h
    run: docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' edgecache | grep -E '^REGISTRY_PROXY_(REMOTEURL|TTL)=' | sort
    expect: |-
      REGISTRY_PROXY_REMOTEURL=http://upstream:5000
      REGISTRY_PROXY_TTL=1h
  - name: edgecache is on cachenet and published on 5110
    run: docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}{{(index (index .HostConfig.PortBindings "5000/tcp") 0).HostPort}}' edgecache
    expect: cachenet 5110
  - name: The node pulled busybox through edgecache
    run: docker image inspect -f '{{index .RepoTags 0}}' localhost:5110/library/busybox:1
    expect: localhost:5110/library/busybox:1
  - name: edgecache holds library/busybox, scheduled to expire in an hour
    run: docker logs edgecache 2>&1 | grep -q 'ttl=59m59' && curl -s --max-time 3 localhost:5110/v2/_catalog
    expect: '{"repositories":["library/busybox"]}'
solution: |
  docker run -d --name edgecache --network cachenet -p 5110:5000 -e REGISTRY_PROXY_REMOTEURL=http://upstream:5000 -e REGISTRY_PROXY_TTL=1h registry:3
  sleep 2
  docker pull localhost:5110/library/busybox:1
```

```mistakes Common mistakes
- **Pushing to the cache.** It only fetches from upstream, and refuses uploads with `UNSUPPORTED`.
- **Expecting registry-mirrors to cover ghcr.io or quay.io.** It covers Docker Hub; run a cache per registry and use its name, or mirror in `buildkitd.toml`.
- **A cache with credentials on an open network.** Everyone who reaches it pulls what the account can read.
- **Turning deletes off on a cache.** Expired content then stays on disk, with a `Scheduler error` in the log.
- **Restarting the daemon to add a mirror.** `registry-mirrors` is applied by a reload.
- **An upstream the cache can't reach at startup.** It panics and exits; `docker logs` shows why.
- **Trusting a tag from a mirror you don't control.** The mirror decides what a tag means; pin digests.
```
