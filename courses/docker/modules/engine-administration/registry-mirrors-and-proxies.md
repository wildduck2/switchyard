---
id: registry-mirrors-and-proxies
title: Registry mirrors, insecure registries and proxies
summary: "Pulls do not always go straight to Docker Hub over the internet: a company caches Hub's images on a mirror, runs registries of its own, and sends outgoing traffic through a proxy. Learn the daemon settings for each, which ones a reload applies, and why a proxy for the daemon and a proxy for containers are set in different places."
minutes: 20
objectives:
  - Pull Docker Hub images through a mirror with `registry-mirrors`, and know which pulls it covers
  - Run a pull-through cache from the `registry` image, and watch it fill
  - Check a daemon.json with `dockerd --validate` before anything reads it
  - Use a registry without a trusted certificate through `insecure-registries`, and know the risk
  - Set a proxy for the daemon's pulls in daemon.json, and for containers and builds in the client's config.json
sources:
  - title: "dockerd: registry mirrors and insecure registries"
    url: https://docs.docker.com/reference/cli/dockerd/#insecure-registries
  - title: Configure the daemon to use a proxy
    url: https://docs.docker.com/engine/daemon/proxy/
  - title: Use a proxy server with the Docker CLI
    url: https://docs.docker.com/engine/cli/proxy/
resources:
  - title: Registry as a pull-through cache
    url: https://distribution.github.io/distribution/recipes/mirror/
    kind: guide
    note: "Run your own mirror of Docker Hub with the registry image."
  - title: Test an insecure registry
    url: https://distribution.github.io/distribution/about/insecure/
    kind: guide
    note: "Trusting a registry's certificate instead of turning verification off."
---

## Mirrors for Docker Hub

A **mirror** is a registry that caches Docker Hub: the first pull of an image fetches it from Hub, later pulls on any host get the copy. It saves bandwidth and Hub's pull limits, and keeps pulls working when Hub is slow. Your sandbox has one:

```console runnable
$ jq -c '."registry-mirrors"' /etc/docker/daemon.json
["http://mirror:5000"]
$ docker info -f '{{json .RegistryConfig.IndexConfigs}}' | jq -c '.["docker.io"].Mirrors'
["http://mirror:5000/"]
```

`docker info` prints the same thing in a form you can read at a glance, next to the other registry settings:

```console runnable
$ docker info | grep -A4 'Insecure Registries:'
 Insecure Registries:
  ::1/128
  127.0.0.0/8
 Registry Mirrors:
  http://mirror:5000/
```

```diagram registry-mirror-flow
The daemon tries each mirror in turn for Docker Hub images, then Hub itself; other registries are always contacted directly.
```

- **Only Docker Hub images use it.** `nginx` and `docker.io/library/nginx` go to the mirror; `ghcr.io/…`, `quay.io/…` and your own registries do not.
- **Only pulls.** `docker push` and `docker login` talk to Hub itself.
- **It falls back.** When no mirror answers, the daemon pulls from Hub, so a broken mirror slows pulls down instead of stopping them.
- **A reload applies it.** `registry-mirrors` is on the reload list.

### Running one

Any registry can be a mirror. The `registry` image becomes one when `REGISTRY_PROXY_REMOTEURL` is set — `https://registry-1.docker.io` to cache Docker Hub, or any other registry's URL. Two of them, one in front of the other, show what the caching actually is. The upstream holds an image; the cache in front of it holds nothing:

```console runnable
$ docker run -d --name up-reg --network regdemo -p 127.0.0.1:5000:5000 registry:3
$ docker run -d --name cache-reg --network regdemo -p 127.0.0.1:5001:5000 \
    -e REGISTRY_PROXY_REMOTEURL=http://up-reg:5000 registry:3
$ docker push 127.0.0.1:5000/demo/busybox:1
 Info -> Not all multiplatform-content is present and only the available single-platform image was pushed
         sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e -> sha256:d82c2ab94640ded77cf76514ce6a84870761105058a4a9e51b05a8a79be97a6c
$ curl -s http://127.0.0.1:5000/v2/_catalog
{"repositories":["demo/busybox"]}
$ curl -s http://127.0.0.1:5001/v2/_catalog
{"repositories":[]}
```

Pull from the cache and it fetches from the upstream, hands over the image, and keeps a copy:

```console runnable
$ docker pull 127.0.0.1:5001/demo/busybox:1
1: Pulling from demo/busybox
af820adcc158: Pulling fs layer
af820adcc158: Download complete
af820adcc158: Pull complete
Digest: sha256:d82c2ab94640ded77cf76514ce6a84870761105058a4a9e51b05a8a79be97a6c
Status: Downloaded newer image for 127.0.0.1:5001/demo/busybox:1
127.0.0.1:5001/demo/busybox:1
$ curl -s http://127.0.0.1:5001/v2/_catalog
{"repositories":["demo/busybox"]}
$ curl -s http://127.0.0.1:5001/v2/demo/busybox/tags/list
{"name":"demo/busybox","tags":["1"]}
```

Both ports are on `127.0.0.1`, which is why plain HTTP works without any `insecure-registries` entry — see the next section. The cache's tag list holds only the tag it has been asked for, not everything the upstream has: it is a cache, not a copy.

A proxy cache is read-only, and says so rather than quietly accepting writes:

```console runnable
$ docker push 127.0.0.1:5001/demo/other:1
error from registry: unsupported
$ curl -s -X DELETE -o /dev/null -w '%{http_code}\n' http://127.0.0.1:5001/v2/demo/busybox/manifests/1
405
```

Which is the concrete reason behind "only pulls" above. If you need somewhere to push, that is a second registry, not this one. Its own log says what it is:

```console runnable
$ docker logs cache-reg | head -1
level=info msg="Registry configured as a proxy cache to http://up-reg:5000"
```

```quiz
id: mirror-scope
question: "Every host has `\"registry-mirrors\": [\"https://hub-cache.corp\"]`. Which of these pulls can the mirror serve?"
options:
  - text: "`docker pull redis:7`"
    correct: true
  - text: "`docker pull docker.io/grafana/grafana`"
    correct: true
  - text: "`docker pull ghcr.io/org/api:2`"
    why: "registry-mirrors covers Docker Hub only. Other registries are contacted directly."
  - text: "`docker push docker.io/team/api:2`"
    why: "Pushes go to the registry itself, never to a mirror."
explain: "A short name like redis:7 means docker.io/library/redis:7, so it is a Hub image too."
```

## Insecure registries

The daemon talks to every registry over HTTPS and checks its certificate, with one exception, which it will tell you about:

```console runnable
$ docker info -f '{{json .RegistryConfig.InsecureRegistryCIDRs}}'
["::1/128","127.0.0.0/8"]
```

Those two ranges are compiled in, not configured — nothing in `daemon.json` put them there. So a registry on `localhost:5000` works over plain HTTP; the same registry by another name does not:

```console runnable
$ docker push node1:5000/tools/alpine:1
failed to do request: Head "https://node1:5000/v2/tools/alpine/blobs/sha256:33be…": http: server gave HTTP response to HTTPS client
```

There are two ways to use such a registry:

- **Trust its certificate.** For a registry with HTTPS and a certificate from a private CA, put the CA's certificate in `/etc/docker/certs.d/<host>:<port>/ca.crt` on every host. Traffic stays encrypted and verified.
- **List it in `insecure-registries`.** The daemon then accepts plain HTTP, or HTTPS without checking the certificate, for that registry. Entries are `host:port` names or CIDR ranges such as `10.0.0.0/8`. A reload applies it.

```console runnable
$ docker info -f '{{json .RegistryConfig.IndexConfigs}}' | jq -c '.["node1:5000"]'
{"Name":"node1:5000","Mirrors":[],"Secure":false,"Official":false}
```

Anyone on the network path to an insecure registry can read what you push and swap what you pull. Keep it to labs and to registries on a network you control.

### Check the file before the daemon reads it

Both settings in this lesson are edits to `daemon.json`, and a daemon that fails to start because of a typo in one is a bad way to find out. `dockerd --validate` reads a file, says whether the daemon could use it, and starts nothing. Write the candidate somewhere harmless first:

```json
{
  "registry-mirrors": ["http://mirror:5000"],
  "insecure-registries": ["node1:5000", "10.0.0.0/8"]
}
```

```console runnable
$ dockerd --validate --config-file /home/learner/cfgtest/daemon.json
configuration OK
```

It checks types, not just whether the JSON parses. Here the same setting is given one mirror instead of a list of them — valid JSON, and still not a config the daemon can take:

```json
{
  "registry-mirrors": "http://mirror:5000"
}
```

```console runnable
$ dockerd --validate --config-file /home/learner/cfgtest/bad.json
unable to configure the Docker daemon with file /home/learner/cfgtest/bad.json: invalid JSON: json: cannot unmarshal string into Go struct field Config.CommonConfig.ServiceOptions.registry-mirrors of type []string
```

`of type []string` is the whole answer: the field wants a list. That is more than a failed daemon start will tell you, and it costs nothing to ask before replacing the real file.

```quiz
id: insecure-risk
question: "Why is `insecure-registries` a poor fix for a production registry that has a certificate from your company's own CA?"
options:
  - text: "It stops the daemon checking the certificate, so an attacker in the middle could serve different images; trusting the CA in certs.d keeps the check"
    correct: true
  - text: "It makes the registry reachable from outside the company"
    why: "It changes only how this daemon connects, not who can reach the registry."
  - text: "It needs a restart of every container on the host"
    why: "A reload applies it, and containers are not affected at all."
explain: "insecure means no verification. Distribute the CA certificate instead."
```

## Proxies: the daemon's, and the containers'

Behind a company proxy, two different things need it, and each is set in its own place.

| Traffic | Set in | Applies |
| --- | --- | --- |
| **The daemon's**: pulls, pushes, logins | `"proxies"` in daemon.json, or `HTTP_PROXY` in the service's environment | after a restart |
| **Containers' and builds'**: what runs inside them | `"proxies"` in the client's `~/.docker/config.json` | to containers and builds created afterwards |

The daemon's proxy:

```json
{
  "proxies": {
    "http-proxy": "http://proxy.lab:3128",
    "https-proxy": "http://proxy.lab:3128",
    "no-proxy": "localhost,127.0.0.0/8,mirror"
  }
}
```

```console runnable
$ docker info -f '{{.HTTPProxy}} {{.NoProxy}}'
http://proxy.lab:3128 localhost,127.0.0.0/8,mirror
```

It is not on the reload list: a reload ignores it. `no-proxy` lists what the daemon reaches directly, such as a mirror or registry inside the network.

The daemon's proxy never reaches a container. For those, the client adds proxy variables to each container it creates, and to each build as build arguments:

```json
{
  "proxies": {
    "default": {
      "httpProxy": "http://proxy.lab:3128",
      "httpsProxy": "http://proxy.lab:3128",
      "noProxy": "localhost,127.0.0.0/8,mirror"
    }
  }
}
```

```console runnable
$ docker run --rm alpine env | grep -i proxy | sort
HTTPS_PROXY=http://proxy.lab:3128
HTTP_PROXY=http://proxy.lab:3128
NO_PROXY=localhost,127.0.0.0/8,mirror
http_proxy=http://proxy.lab:3128
https_proxy=http://proxy.lab:3128
no_proxy=localhost,127.0.0.0/8,mirror
```

The client writes them into the container's configuration, where `docker inspect` shows them to anyone who can use the daemon. Put a proxy password there and you have published it.

```quiz
id: which-proxy
question: "`docker pull` works through the proxy, but `apt-get update` inside a container times out. What is missing?"
options:
  - text: "The client's proxy settings in `~/.docker/config.json`, which containers get as environment variables"
    correct: true
  - text: "A restart of the daemon, to pass its proxy to containers"
    why: "The daemon's proxy is for the daemon's own connections only; containers never get it."
  - text: "`no-proxy` for the container's network"
    why: "no-proxy lists what goes direct. The container has no proxy at all."
explain: "Pulls use the daemon's proxy; containers and builds use the client's."
```

## Practice

```task
id: insecure-push
title: Push to the team registry
goal: |
  A registry runs on the node at **node1:5000**, over plain HTTP. Push the image `node1:5000/tools/alpine:1`, which is already tagged. Do it without restarting dockerd, and keep the node's Docker Hub mirror.
hints:
  - "The push fails with `http: server gave HTTP response to HTTPS client`: the daemon needs to accept HTTP for that registry."
  - "`insecure-registries` in daemon.json, applied with `sudo sandbox-dockerd reload`."
setup: |
  sudo sandbox-dockerd config-reset >/dev/null 2>&1
  sudo sandbox-dockerd start >/dev/null
  mkdir -p /home/learner/lab/eng
  docker rm -f registry >/dev/null 2>&1
  docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker pull -q alpine >/dev/null
  docker tag alpine node1:5000/tools/alpine:1
  cat /var/run/docker.pid > /home/learner/lab/eng/.dockerd.pid
checks:
  - name: The daemon treats node1:5000 as insecure and keeps the mirror
    run: docker info -f '{{json .RegistryConfig.IndexConfigs}}' | jq -r '.["node1:5000"].Secure, .["docker.io"].Mirrors[0]'
    expect: |-
      false
      http://mirror:5000/
  - name: The registry has tools/alpine:1
    run: curl -s --max-time 3 node1:5000/v2/tools/alpine/tags/list
    expect: '{"name":"tools/alpine","tags":["1"]}'
  - name: dockerd was not restarted
    run: '[ "$(cat /var/run/docker.pid)" = "$(cat /home/learner/lab/eng/.dockerd.pid)" ] && echo same process'
    expect: same process
solution: |
  jq '. + {"insecure-registries": ["node1:5000"]}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd reload
  docker push node1:5000/tools/alpine:1
```

```task
id: behind-a-proxy
title: Behind the company proxy
goal: |
  The node moves behind the proxy **http://proxy.lab:3128**, for HTTP and HTTPS. Configure both sides:

  - the **daemon** uses it for its own connections, except to `localhost`, `127.0.0.0/8` and `mirror`, so pulls through the mirror keep working;
  - every new **container** gets it as its proxy variables, with the same exceptions.

  There is no real proxy in the sandbox; only the settings are checked.
hints:
  - "The daemon: `proxies` with `http-proxy`, `https-proxy` and `no-proxy` in daemon.json, then a restart."
  - "Containers: `proxies.default` with `httpProxy`, `httpsProxy` and `noProxy` in `~/.docker/config.json`."
  - "Write no-proxy as `localhost,127.0.0.0/8,mirror` in both places."
setup: |
  sudo sandbox-dockerd config-reset >/dev/null 2>&1
  sudo sandbox-dockerd start >/dev/null
  mkdir -p /home/learner/lab/eng
  rm -f /home/learner/.docker/config.json
checks:
  - name: The daemon uses the proxy, except for the mirror
    run: docker info -f '{{.HTTPProxy}} {{.HTTPSProxy}} {{.NoProxy}}'
    expect: http://proxy.lab:3128 http://proxy.lab:3128 localhost,127.0.0.0/8,mirror
  - name: New containers get the proxy variables
    run: docker run --rm alpine sh -c 'echo "$HTTP_PROXY $HTTPS_PROXY $NO_PROXY"'
    expect: http://proxy.lab:3128 http://proxy.lab:3128 localhost,127.0.0.0/8,mirror
solution: |
  jq '. + {"proxies": {"http-proxy": "http://proxy.lab:3128", "https-proxy": "http://proxy.lab:3128", "no-proxy": "localhost,127.0.0.0/8,mirror"}}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd restart
  mkdir -p /home/learner/.docker
  echo '{"proxies": {"default": {"httpProxy": "http://proxy.lab:3128", "httpsProxy": "http://proxy.lab:3128", "noProxy": "localhost,127.0.0.0/8,mirror"}}}' > /home/learner/.docker/config.json
```

```mistakes Common mistakes
- **Expecting a mirror to serve ghcr.io or your own registry.** `registry-mirrors` covers Docker Hub only.
- **`insecure-registries` for a registry that has a private CA.** Trust the CA in `/etc/docker/certs.d` instead and keep verification.
- **Reloading after setting the daemon's proxy.** `proxies` needs a restart.
- **Setting the proxy on the daemon and expecting containers to use it.** Containers and builds get it from the client's `config.json`.
- **Credentials in the client's proxy URL.** They end up in every container's configuration.
```
