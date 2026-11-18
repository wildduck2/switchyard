---
id: building-images-and-compose
title: "Building images and Compose"
summary: "From mounting files into the official image to shipping an image of your own: COPY the configuration and the site, test it with RUN nginx -t so a broken configuration never becomes an image, build a static site in a multi-stage Dockerfile with precompressed files, add a HEALTHCHECK, and add a dynamic module built --with-compat. Then nginx in front of an app with Compose: a user network, Docker's DNS at 127.0.0.11, start-up ordered by depends_on and health checks, and an upstream that follows the app's replicas with resolve. The module ends with how Apache httpd, HAProxy, Caddy, Traefik, Envoy and hardened images do the same in containers."
minutes: 45
objectives:
  - "Build an image FROM nginx:1.31.8 that copies its configuration and content and tests them with RUN nginx -t"
  - "Write a multi-stage Dockerfile for a static site with precompressed files and gzip_static"
  - "Add a HEALTHCHECK, read a container's health, and know what Docker does and does not do with it"
  - "Add a third-party dynamic module to the image, built --with-compat in a build stage"
  - "Run nginx in front of an app with Compose: a user network, Docker's DNS at 127.0.0.11, and depends_on with service_healthy"
  - "Make an upstream follow replicas that come and go with zone, resolve and a resolver with a short valid time"
  - "Compare how Apache httpd, HAProxy, Caddy, Traefik, Envoy and hardened images run in containers"
sources:
  - title: "Docker docs: Dockerfile reference (COPY --from, RUN, HEALTHCHECK, ARG)"
    url: https://docs.docker.com/reference/dockerfile/
  - title: "Docker docs: Multi-stage builds"
    url: https://docs.docker.com/build/building/multi-stage/
  - title: "Docker docs: Compose file reference, services (depends_on, healthcheck)"
    url: https://docs.docker.com/reference/compose-file/services/
  - title: "Docker docs: Networking overview (DNS services)"
    url: https://docs.docker.com/engine/network/
  - title: "nginx: ngx_http_upstream_module (zone, server resolve, resolver)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
  - title: "nginx: ngx_http_gzip_static_module"
    url: https://nginx.org/en/docs/http/ngx_http_gzip_static_module.html
  - title: "docker-nginx: adding third-party modules"
    url: https://github.com/nginx/docker-nginx/tree/master/modules
  - title: "Docker Hub: httpd"
    url: https://hub.docker.com/_/httpd
  - title: "Docker Hub: haproxy"
    url: https://hub.docker.com/_/haproxy
  - title: "Docker Hub: caddy"
    url: https://hub.docker.com/_/caddy
  - title: "Traefik: Docker provider"
    url: https://doc.traefik.io/traefik/reference/install-configuration/providers/docker/
  - title: "Envoy: Installing Envoy (images)"
    url: https://www.envoyproxy.io/docs/envoy/latest/start/install
  - title: "Envoy: Using the Envoy Docker image"
    url: https://www.envoyproxy.io/docs/envoy/latest/start/docker
  - title: "Chainguard: nginx image"
    url: https://images.chainguard.dev/directory/image/nginx/overview
resources:
  - title: "Docker docs: Dockerfile best practices"
    url: https://docs.docker.com/build/building/best-practices/
    kind: docs
    note: "Layer order and caching, small images, and pinning base images by digest."
  - title: "nginx-prometheus-exporter"
    url: https://github.com/nginx/nginx-prometheus-exporter
    kind: tool
    note: "NGINX's exporter as a sidecar container beside nginx, scraping stub_status."
---

## An image of your own

Bind mounts suit a server you look after by hand. For anything you deploy more than once, the configuration and the content belong in an image: one tag, built and tested once, the same everywhere it runs. The files:

```sh runnable
mkdir -p ~/lab/img/html
tee ~/lab/img/site.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name _;
    root /usr/share/nginx/html;

    location = /health {
        access_log off;
        default_type text/plain;
        return 200 "ok\n";
    }
}
EOF
echo "built into the image" > ~/lab/img/html/index.html
tee ~/lab/img/Dockerfile > /dev/null <<'EOF'
FROM nginx:1.31.8

COPY site.conf /etc/nginx/conf.d/default.conf
COPY html/ /usr/share/nginx/html/

RUN nginx -t

HEALTHCHECK --interval=10s --timeout=3s --start-period=10s --start-interval=1s --retries=3 \
    CMD curl -fsS -m 2 -o /dev/null http://127.0.0.1/health || exit 1
EOF
```

- **`FROM nginx:1.31.8`**: the official image as the base, with its entrypoint, command, stop signal and user. In production, pin it by digest as well, `FROM nginx:1.31.8@sha256:...`, as the first lesson showed.
- **`COPY site.conf /etc/nginx/conf.d/default.conf`** replaces the image's server with ours. Its checksum is no longer the package's, so the IPv6 script will leave it alone; add `listen [::]:80;` yourself if you want IPv6.
- **`COPY html/ /usr/share/nginx/html/`** copies the folder's contents over the welcome page.
- **`RUN nginx -t`** tests the configuration at build time, inside the image being built. If the test fails, the build fails, and no image with a broken configuration ever gets a tag.
- **`HEALTHCHECK ... CMD ...`** tells Docker how to ask the container whether it is well, below.

```console runnable
$ docker image inspect nginx:1.31.8 > /dev/null 2>&1 || docker pull -q nginx:1.31.8; docker build -q -t lab/site:1 ~/lab/img
sha256:6e1f4c0b9a2d7e3f5c8b1a0d4e6f2c9b7a5d3e1f0c8b6a4d2e0f9c7b5a3d1e2f

$ docker run -d --name site -p 127.0.0.1:8092:80 lab/site:1 > /dev/null; i=0; until [ "$(docker inspect -f '{{.State.Health.Status}}' site)" = healthy ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8092/; docker ps --filter name=site --format '{{.Names}} {{.Status}}'
built into the image
site Up 2 seconds (healthy)
```
<!-- capture: the new image's id (the build reads nginx:1.31.8 from the local store), the page, and (healthy) after a second or two -->

- **`docker build -q -t lab/site:1 ~/lab/img`** builds from the folder (the build context) with its `Dockerfile`, tags the result `lab/site:1`, and with **`-q`** prints only the image id.
- **`(healthy)`** in `docker ps`: the health check has passed.

A configuration error at build time:

```console runnable
$ mkdir -p ~/lab/bad && cp ~/lab/img/Dockerfile ~/lab/bad/ && cp -r ~/lab/img/html ~/lab/bad/ && sed 's/return 200/retrun 200/' ~/lab/img/site.conf > ~/lab/bad/site.conf; docker build --progress=plain -t lab/site:bad ~/lab/bad 2>&1 | grep -E '\[emerg\]|^ERROR'; docker image inspect lab/site:bad > /dev/null 2>&1 || echo "no image lab/site:bad"
#9 0.212 nginx: [emerg] unknown directive "retrun" in /etc/nginx/conf.d/default.conf:9
ERROR: failed to build: failed to solve: process "/bin/sh -c nginx -t" did not complete successfully: exit code: 1
no image lab/site:bad
```
<!-- capture: nginx's error with the step number and time BuildKit puts in front, the build's ERROR line, and no tag -->

- **`--progress=plain`** prints every step's output as plain lines, each starting with the step number and the seconds since it began; `-q` would hide nginx's message.
- **The tag never existed**: whatever deploys `lab/site:bad` finds nothing, instead of an image that cannot start.

One limit of `RUN nginx -t` at build time: the build has no network of yours. A configuration with `proxy_pass http://app:8080;` or `server app:8080;` fails the test with `host not found in upstream`, because `app` exists only at run time. Such names go in a `resolve` upstream (below), which tests without them; otherwise the only test left is the container's start, which fails as loudly but later.

## Health checks

```console runnable
$ docker inspect -f '{{json .Config.Healthcheck}}' lab/site:1 | jq -c .; docker inspect site | jq -c '.[0].State.Health | {Status, FailingStreak, last: .Log[-1].ExitCode}'
{"Test":["CMD-SHELL","curl -fsS -m 2 -o /dev/null http://127.0.0.1/health || exit 1"],"Interval":10000000000,"Timeout":3000000000,"StartPeriod":10000000000,"StartInterval":1000000000,"Retries":3}
{"Status":"healthy","FailingStreak":0,"last":0}
```
<!-- capture: the image's check with durations in nanoseconds, and the container's health -->

| Option | Default | Means |
| --- | --- | --- |
| `--interval` | 30s | Time between checks once the container has started |
| `--timeout` | 30s | A check that runs longer counts as failed |
| `--start-period` | 0s | Grace time at start: failures do not count, the first success makes it healthy |
| `--start-interval` | 5s | Time between checks during the start period (Docker Engine 25 and later) |
| `--retries` | 3 | Consecutive failures that make it `unhealthy` |

- **`CMD-SHELL`**: the command runs with `/bin/sh -c` inside the container, so the image needs the tool: the official Debian and Alpine images have `curl`, the `-slim` ones and the unprivileged Alpine slim image do not, and a distroless image has no shell at all.
- **The exit code** is the answer: 0 healthy, 1 unhealthy (2 is reserved, hence `|| exit 1`). Docker keeps the last few results with up to 4096 bytes of each output.
- **`curl -fsS -m 2`**: `-f` makes an HTTP error a failure, `-m 2` keeps a hung server from holding the check until the timeout.

What Docker does with `unhealthy`: shows it, and nothing else. `--restart` policies react to exits, not to health. Compose's `depends_on` waits for it (below), Swarm replaces unhealthy tasks, and Kubernetes ignores `HEALTHCHECK` and uses its own probes ([[nginx-and-kubernetes]]). The last lesson's container with no workers was "running" and served nothing; a health check like this one would have marked it unhealthy after three tries.

```console runnable
$ docker rm -f site > /dev/null
```

## A multi-stage static site

Real sites are built: a generator or a bundler turns sources into files. A multi-stage Dockerfile runs that build in one stage and copies only its output into the nginx stage, so the tools never reach the final image. The sources:

```sh runnable
mkdir -p ~/lab/multi/src
tee ~/lab/multi/src/index.html.in > /dev/null <<'EOF'
<!doctype html>
<html>
<head><link rel="stylesheet" href="/app.css"><title>Shop</title></head>
<body><h1>Shop ${SITE_VERSION}</h1></body>
</html>
EOF
for i in 1 2 3 4 5 6 7 8; do printf '.card-%s { margin: 0 auto; padding: 1rem; border: 1px solid #ccc; }\n' "$i"; done > ~/lab/multi/src/app.css
tee ~/lab/multi/site.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name _;
    root /usr/share/nginx/html;
    gzip_static on;

    location = /health {
        access_log off;
        default_type text/plain;
        return 200 "ok\n";
    }
}
EOF
tee ~/lab/multi/Dockerfile > /dev/null <<'EOF'
FROM nginx:1.31.8 AS build
ARG SITE_VERSION=1.0
WORKDIR /src
COPY src/ ./
RUN mkdir /out \
 && envsubst '${SITE_VERSION}' < index.html.in > /out/index.html \
 && cp app.css /out/ \
 && gzip -k -9 /out/index.html /out/app.css

FROM nginx:1.31.8
COPY site.conf /etc/nginx/conf.d/default.conf
COPY --from=build /out/ /usr/share/nginx/html/
RUN nginx -t
HEALTHCHECK --interval=10s --timeout=3s --start-period=10s --start-interval=1s \
    CMD curl -fsS -m 2 -o /dev/null http://127.0.0.1/health || exit 1
EOF
```

- **`FROM nginx:1.31.8 AS build`** names the first stage. A real build stage would be `FROM node:22 AS build` with `RUN npm ci && npm run build`, or Hugo, or a Rust tool; here nginx's own image is the builder because it has `envsubst` and `gzip`, and is already on the node.
- **`ARG SITE_VERSION=1.0`** is a build argument with a default, set with `--build-arg`. Inside `RUN` it is an environment variable, which is what `envsubst '${SITE_VERSION}'` reads; the Dockerfile does not expand variables in `RUN` lines, the shell does, and the single quotes keep it from doing so.
- **`gzip -k -9`** writes `index.html.gz` and `app.css.gz` beside the originals (`-k` keeps them), at the best compression, once, at build time.
- **`COPY --from=build /out/ /usr/share/nginx/html/`** copies from the first stage's file system into the second. `--from` also takes a stage's number or any image name.
- **`gzip_static on;`** ([ngx_http_gzip_static_module](https://nginx.org/en/docs/http/ngx_http_gzip_static_module.html)) sends `FILE.gz` instead of `FILE` to a client that accepts gzip, so nginx never compresses these files on the fly. [[compression-and-response-filters]] has the module in full.

```console runnable
$ docker build -q --build-arg SITE_VERSION=1.1 -t lab/shop:1.1 ~/lab/multi > /dev/null; docker run -d --name shop -p 127.0.0.1:8093:80 lab/shop:1.1 > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8093/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8093/ | grep h1; curl -sS -m 10 -H 'Accept-Encoding: gzip' -D - -o /dev/null http://127.0.0.1:8093/app.css | grep -i -E '^content-(encoding|length)'
<body><h1>Shop 1.1</h1></body>
Content-Length: 128
Content-Encoding: gzip
```
<!-- capture: the version from the build argument, and the precompressed CSS: its length (the .gz file's size) and Content-Encoding gzip -->

```console runnable
$ docker history --no-trunc --format '{{.CreatedBy}}' lab/shop:1.1 | head -n 4 | cut -c 1-80
HEALTHCHECK &{["CMD-SHELL" "curl -fsS -m 2 -o /dev/null http://127.0.0.1/health |
RUN /bin/sh -c nginx -t # buildkit
COPY /out/ /usr/share/nginx/html/ # buildkit
COPY site.conf /etc/nginx/conf.d/default.conf # buildkit
```
<!-- capture: the final stage's four steps on top of nginx:1.31.8's history, and nothing from the build stage -->

**`docker history`** lists the steps that made the image, newest first; **`--no-trunc`** keeps it from shortening each step, and `cut` shortens them evenly instead. The final stage's four are there, on top of the official image's own; the build stage left no trace but the files it produced. With a Node builder, that is the difference between an image the size of nginx's own and one that also carries Node and its `node_modules`.

```console runnable
$ docker rm -f shop > /dev/null
```

## A dynamic module in the image

The official image has nginx.org's modules; anything else, headers-more for example, is built as a dynamic module against the same version, as [[modules-and-building-from-source]] did on the node. In a Dockerfile, the build happens in a stage of its own:

```dockerfile
FROM nginx:1.31.8 AS build
RUN apt-get update \
 && apt-get install -y --no-install-recommends build-essential curl ca-certificates libpcre2-dev zlib1g-dev libssl-dev \
 && curl -fsSL https://nginx.org/download/nginx-1.31.8.tar.gz | tar -xz -C /usr/src \
 && curl -fsSL https://github.com/openresty/headers-more-nginx-module/archive/refs/tags/v0.41.tar.gz | tar -xz -C /usr/src
WORKDIR /usr/src/nginx-1.31.8
RUN ./configure --with-compat --add-dynamic-module=/usr/src/headers-more-nginx-module-0.41 \
 && make modules

FROM nginx:1.31.8
COPY --from=build /usr/src/nginx-1.31.8/objs/ngx_http_headers_more_filter_module.so /usr/lib/nginx/modules/
RUN sed -i '1i load_module modules/ngx_http_headers_more_filter_module.so;' /etc/nginx/nginx.conf \
 && nginx -t
```

- **`--with-compat`** gives the module the same binary signature as the packaged nginx, so the `.so` loads into the image's `nginx` without rebuilding it; **`make modules`** builds only the modules.
- **The same version, 1.31.8,** in both stages. When the base moves to 1.31.9, the module must be rebuilt, which this Dockerfile does by changing two numbers; a mismatch fails `nginx -t` with `module ... version 1031008 instead of 1031009`.
- **The compiler, headers and sources** stay in the build stage; the final image gains one `.so` file.
- **`/usr/lib/nginx/modules/`** is where the package keeps modules; `/etc/nginx/modules` is a link to it.

NGINX's own [docker-nginx/modules](https://github.com/nginx/docker-nginx/tree/master/modules) folder does the same through nginx's packaging tools: `docker build --build-arg ENABLED_MODULES="ndk lua" -t my-nginx-with-lua .` builds the listed modules from pkg-oss, or from sources you add, and installs them into the official image. It is not run here: it compiles for minutes and downloads more than this lab should.

## nginx in front of an app with Compose

Compose describes several containers, their network and their order in one file. The usual shape: nginx publishes a port and proxies to an app that publishes nothing. The app here is nginx too, answering with its container's host name so you can tell replicas apart:

```sh runnable
mkdir -p ~/lab/stack/app ~/lab/stack/web
tee ~/lab/stack/app/default.conf > /dev/null <<'EOF'
server {
    listen 8080;
    default_type text/plain;

    location = /health {
        access_log off;
        return 200 "ok\n";
    }

    location / {
        return 200 "app $hostname\n";
    }
}
EOF
tee ~/lab/stack/web/default.conf > /dev/null <<'EOF'
upstream app {
    server app:8080;
}

server {
    listen 80;

    location / {
        proxy_pass http://app;
    }
}
EOF
tee ~/lab/stack/compose.yaml > /dev/null <<'EOF'
name: stack

services:
  app:
    image: nginx:1.31.8
    volumes:
      - ./app:/etc/nginx/conf.d:ro
    healthcheck:
      test: ["CMD", "curl", "-fsS", "-m", "2", "-o", "/dev/null", "http://127.0.0.1:8080/health"]
      interval: 10s
      timeout: 3s
      retries: 3
      start_period: 10s
      start_interval: 1s

  web:
    image: nginx:1.31.8
    ports:
      - "127.0.0.1:8098:80"
    volumes:
      - ./web:/etc/nginx/conf.d:ro
    depends_on:
      app:
        condition: service_healthy

networks:
  default:
    ipam:
      config:
        - subnet: 198.51.100.0/24
EOF
```

- **`name: stack`** names the project: containers become `stack-app-1` and `stack-web-1`, the network `stack_default`.
- **`app`** publishes no port: only containers on its network reach it, as `app:8080`. **`$hostname`** is nginx's variable for the machine's host name, which Docker sets to the container's short id.
- **`healthcheck:`** is `HEALTHCHECK` in Compose's words. `test: ["CMD", ...]` runs the command directly, without a shell.
- **`depends_on: app: condition: service_healthy`** makes Compose start `web` only once `app` is healthy. The other conditions are `service_started`, the default, and `service_completed_successfully` for a one-off job; `restart: true` also restarts `web` when Compose restarts `app`.
- **`networks: default:`** configures the network Compose creates for the project, here in the documentation range `198.51.100.0/24`, so the addresses below read the same everywhere; it is a different range from the `lab` network's `192.0.2.0/24`, since Docker refuses two networks whose ranges overlap.
- **The folders are mounted**, not single files, for the reason of the third lesson.

Why the order matters: a name in a `server` or `proxy_pass` line is looked up once, when nginx starts, and a name that does not resolve stops it:

```console runnable
$ docker run --rm --network none -v ~/lab/stack/web:/etc/nginx/conf.d:ro nginx:1.31.8 nginx -t 2>&1 | grep emerg
2026/11/18 10:50:12 [emerg] 1#1: host not found in upstream "app:8080" in /etc/nginx/conf.d/default.conf:2
nginx: [emerg] host not found in upstream "app:8080" in /etc/nginx/conf.d/default.conf:2
```
<!-- capture: the host-not-found error from a container with no network, where nothing resolves -->

**`--network none`** gives the container no network at all, only loopback, so every name fails at once; the same happens on the default bridge or during a build, where no container is called `app`.

Now the stack:

```console runnable
$ cd ~/lab/stack && docker compose --progress quiet up -d --wait && docker compose ps --format '{{.Name}} {{.State}} {{.Health}}'
stack-app-1 running healthy
stack-web-1 running

$ for i in $(seq 6); do curl -sS -m 5 http://127.0.0.1:8098/; done | sort | uniq -c
      6 app 5f0c3b2a9d1e

$ docker compose exec web grep nameserver /etc/resolv.conf; docker compose exec web getent ahostsv4 app | awk '{print $1}' | sort -u
nameserver 127.0.0.11
198.51.100.2
```
<!-- capture: app healthy and web running, six answers from one app container (its id varies), Docker's DNS in web's resolv.conf, and app's one address -->

- **`--progress quiet`** silences Compose's progress display; **`--wait`** returns once every service is running, and healthy where it has a check.
- **`docker compose ps --format`** prints each container's state and health.
- **`nameserver 127.0.0.11`**: on a network you create, Docker gives every container its embedded DNS server, which answers the names of the services and containers on that network and forwards everything else to the host's servers. The default bridge has none of this, which is why `app` did not resolve there.
- **`getent ahostsv4 app`** asks the C library, as nginx does at start: one address.

## Replicas that come and go

Scale the app to three containers:

```console runnable
$ docker compose --progress quiet up -d --wait --scale app=3; docker compose exec web getent ahostsv4 app | awk '{print $1}' | sort -u; for i in $(seq 12); do curl -sS -m 5 http://127.0.0.1:8098/; done | sort | uniq -c
198.51.100.2
198.51.100.4
198.51.100.5
      12 app 5f0c3b2a9d1e
```
<!-- capture: three addresses in DNS, and all twelve answers still from the first app container -->

DNS knows three addresses; nginx still sends everything to the one it looked up at start. A reload would look again, but only once: the next change would need another. Since 1.27.3, open-source nginx can follow a name by itself, with [`resolve`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#resolve) on the `server` line (before that it was NGINX Plus only):

```sh runnable
tee ~/lab/stack/web/default.conf > /dev/null <<'EOF'
upstream app {
    zone app 64k;
    resolver 127.0.0.11 valid=5s ipv6=off;
    server app:8080 resolve;
}

server {
    listen 80;

    location / {
        proxy_pass http://app;
    }
}
EOF
```

- **`zone app 64k;`** keeps the group in shared memory, which `resolve` requires: the workers share one list of addresses that changes at run time.
- **`resolver 127.0.0.11 valid=5s ipv6=off;`**, in the `upstream` block since 1.27.3 (in `http` before), names Docker's DNS. **`valid=5s`** overrides the answer's lifetime: Docker's DNS answers with a TTL of 600 seconds, so without it nginx would notice a change ten minutes late. **`ipv6=off`** skips the AAAA queries this IPv4 network never answers.
- **`server app:8080 resolve;`** "monitors changes of the IP addresses that correspond to a domain name of the server, and automatically modifies the upstream configuration without the need of restarting nginx". It also lets nginx start while `app` does not resolve yet: the group is empty, requests get 502, and the servers appear as soon as the name does.

```console runnable
$ docker compose exec web nginx -t 2>&1 | tail -n 1; docker compose exec web nginx -s reload 2>/dev/null; i=0; until [ "$(for j in $(seq 12); do curl -s -m 2 http://127.0.0.1:8098/; done | sort -u | wc -l)" -ge 3 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.5; done; for i in $(seq 12); do curl -sS -m 5 http://127.0.0.1:8098/; done | sort | uniq -c
nginx: configuration file /etc/nginx/nginx.conf test is successful
      4 app 5f0c3b2a9d1e
      4 app 8a1d6e4c2b9f
      4 app c3e7f1a0d5b8
```
<!-- capture: the test, then four answers from each of three app containers (ids vary) -->

Scale down to two, and nginx follows within the five seconds:

```console runnable
$ docker compose --progress quiet up -d --wait --scale app=2; i=0; until [ "$(for j in $(seq 12); do curl -s -m 2 http://127.0.0.1:8098/; done | sort -u | wc -l)" -eq 2 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 0.5; done; for i in $(seq 12); do curl -sS -m 5 http://127.0.0.1:8098/; done | sort | uniq -c
      6 app 5f0c3b2a9d1e
      6 app 8a1d6e4c2b9f
```
<!-- capture: six answers each from the two remaining containers -->

In the seconds between the container's removal and the next lookup, a request sent to the old address waits for the connection to fail, and nginx passes it to the next server (`proxy_next_upstream error` is the default): slower, not lost. A service in front of the replicas, or a health check of nginx's own ([[health-failover-and-affinity]]), narrows that window further.

Two more containers you will see beside nginx in Compose files: a metrics exporter, `nginx/nginx-prometheus-exporter` scraping `stub_status` over the project's network ([[observability]]), and a certificate tool, which the ACME module in the image now makes optional ([[certificates-and-acme]]).

```console runnable
$ docker compose --progress quiet down; cd
```

**`docker compose down`** removes the project's containers and its network; images stay.

```mistakes
- **Building without `RUN nginx -t`.** A broken configuration becomes a tagged image, and fails only where it is deployed.
- **`RUN nginx -t` on a configuration with run-time names.** `app` does not resolve during the build; use `resolve`, or test at start.
- **A `HEALTHCHECK` with `curl` in an image that has none** (alpine-slim, the unprivileged Alpine image, distroless). Every check fails; use a tool the image has.
- **Expecting Docker to restart an unhealthy container.** It only reports it; Compose ordering, Swarm and orchestrators act on it.
- **A static `server app:8080;` in front of scaled replicas.** nginx keeps the addresses it found at start; use `zone`, `resolve` and a `resolver` with a short `valid`.
- **`resolve` without `valid=`.** Docker's DNS answers live 600 seconds.
- **`depends_on` without a condition.** It waits only for the app's container to start, not for the app to be ready.
```

## How others do it

Every server in this course's comparisons ships an official container image, and each one answers the questions of this module (foreground, signals, reloads, user, state) its own way:

| Server | Image | In the foreground | Reload in a container | Stop signal | User |
| --- | --- | --- | --- | --- | --- |
| nginx | `nginx`, `nginx/nginx-unprivileged` | `nginx -g 'daemon off;'` behind `exec` | `docker kill -s HUP` or `nginx -s reload` | `SIGQUIT`, graceful | Root master, workers 101; or all 101 |
| Apache httpd | `httpd` | `httpd-foreground`: removes a stale pid file, then `exec httpd -DFOREGROUND` | `docker exec NAME httpd -k graceful` | `SIGWINCH`, graceful | Root parent, `www-data` children |
| HAProxy | `haproxy` | The entrypoint adds `-W -db`: master-worker mode, no background | `docker kill -s HUP`, as its image docs show | `SIGUSR1`, soft stop | `haproxy` since 2.4 |
| Caddy | `caddy` | `caddy run --config /etc/caddy/Caddyfile` | `docker exec -w /etc/caddy NAME caddy reload` | None set: Docker's `SIGTERM` | None set: root |
| Traefik | `traefik` | `traefik` | None needed: it watches Docker's events and labels | None set: Docker's `SIGTERM` | None set: root |
| Envoy | `envoyproxy/envoy`, `envoyproxy/envoy:distroless-VERSION` | `envoy` | New configuration over xDS, or a hot restart | None set: Docker's `SIGTERM` | Switches to `envoy`, uid 101; distroless runs as `nonroot` |

- **[Apache httpd](https://hub.docker.com/_/httpd)**: the image's configuration is `/usr/local/apache2/conf/httpd.conf`, and its `STOPSIGNAL SIGWINCH` is httpd's graceful stop, the same choice nginx's image makes with `SIGQUIT`. Its helper script exists because "Apache gets grumpy about PID files pre-existing" after an unclean stop. [[apache-httpd-compared]] runs it.
- **[HAProxy](https://hub.docker.com/_/haproxy)**: since 2.4 the image runs as `USER haproxy`, so its docs pass `--sysctl net.ipv4.ip_unprivileged_port_start=0` for low ports, the setting this module's fifth lesson read; they test a configuration with `haproxy -c -f`, the same habit as `nginx -t`. In master-worker mode the master stays as PID 1 and reloads by starting new workers beside the old ones, which is what nginx's binary upgrade did and its container cannot.
- **[Caddy](https://hub.docker.com/_/caddy)**: the image's important volume is `/data`, and its docs are blunt about it: "The data directory must not be treated as a cache", because Caddy keeps its TLS certificates, private keys and OCSP staples there. nginx's ACME module keeps state too, and the same rule applies to its `acme_issuer` state path. Caddy's docs also warn against mounting the `Caddyfile` as a single file, the inode trap of the third lesson, and build images with plugins through a `caddy:builder` stage and `xcaddy`, its version of the dynamic-module stage above.
- **[Traefik](https://doc.traefik.io/traefik/reference/install-configuration/providers/docker/)**: configuration comes from the containers themselves. Its Docker provider reads `/var/run/docker.sock` and turns labels such as `traefik.http.routers.shop.rule=Host(...)` and `traefik.http.services.shop.loadbalancer.server.port=8080` into routes, for every container unless `exposedByDefault` is false. Replicas come and go with no `resolve` and no reload. The price is in its own docs: "Accessing the Docker API without any restriction is a security concern".
- **[Envoy](https://www.envoyproxy.io/docs/envoy/latest/start/docker)**: `envoyproxy/envoy:VERSION` is Ubuntu-based; `distroless-VERSION` is the core binary "upon a distroless (nonroot/nossl) base image", which its docs call "the most efficient and secure way to deploy Envoy in a container". The default image starts as root and switches to `envoy` (`ENVOY_UID` and `ENVOY_GID`, 101 by default), logs to standard output and error like nginx's, and can run with a read-only root file system. In production its configuration usually arrives over xDS from a control plane rather than from a file.
- **Hardened images**: [Chainguard's nginx](https://images.chainguard.dev/directory/image/nginx/overview), `cgr.dev/chainguard/nginx`, is a minimal image in the distroless style: nginx as the entrypoint, the `nginx` user on port 8080, no shell or package manager, IPv4 only by default, and none of the official image's entrypoint scripts, so no templates. The attack surface shrinks with the tools; so does `docker exec` debugging, which needs a debugging container beside it.

When you would pick each: the **official nginx image** for most work, with the unprivileged variant where the platform forbids root; **Chainguard or another distroless nginx** where scanners and policy count every package, and you can live without a shell and templates; **httpd** where `.htaccess` or an Apache module is the requirement; **HAProxy** for a load balancer that reloads without dropping connections in a container; **Caddy** where automatic certificates matter more than anything else and a volume for `/data` is easy; **Traefik** for a Docker or Kubernetes host whose routes should follow the containers on their own; and **Envoy** where a control plane already speaks xDS, as in a service mesh.

## Practice

```quiz
id: bc-test
question: "Why put `RUN nginx -t` in a Dockerfile?"
options:
  - "nginx needs it to start in a container"
  - text: "A configuration error fails the build, so no image with a broken configuration gets a tag"
    correct: true
  - "It makes nginx start faster"
  - "It compresses the configuration"
explain: "The test runs in the image being built, with the files it will ship."
```

```quiz
id: bc-multi
question: "In a multi-stage build, what reaches the final image from a stage `FROM node:22 AS build`?"
options:
  - "Everything in the build stage"
  - "The node binary and node_modules"
  - text: "Only what a `COPY --from=build` line copies"
    correct: true
  - "Nothing; stages cannot share files"
explain: "The final image is the last stage; earlier stages exist only during the build."
```

```quiz
id: bc-health
question: "A container's health check fails three times in a row. What does Docker do by itself?"
options:
  - "Restarts the container"
  - "Sends it SIGQUIT"
  - text: "Marks it unhealthy; restarting is up to Compose ordering, Swarm or an orchestrator"
    correct: true
  - "Removes it from the network"
explain: "Restart policies react to exits, not to health."
```

```quiz
id: bc-dns
question: "nginx on a Compose network proxies to `server app:8080;`. You scale `app` to three replicas. Which answer describes what nginx does?"
options:
  - "It spreads requests over the three at once"
  - text: "It keeps sending to the address it resolved at start, until a reload"
    correct: true
  - "It fails, because the name now has three addresses"
  - "It re-resolves every 600 seconds"
explain: "Names in static server lines are resolved at start only. `zone`, `resolve` and a `resolver` make it follow."
```

```quiz
id: bc-valid
question: "Why `resolver 127.0.0.11 valid=5s;` and not just `resolver 127.0.0.11;` for Docker's DNS?"
options:
  - "127.0.0.11 refuses queries without valid="
  - text: "Docker's DNS answers with a 600-second TTL, which nginx would honour; valid= shortens it"
    correct: true
  - "valid= sets how long nginx waits for an answer"
  - "Without it, nginx queries AAAA records"
explain: "`resolver_timeout` is the wait; `ipv6=off` skips AAAA."
```

```quiz
id: bc-depends
question: "What does `depends_on: app: condition: service_healthy` change?"
options:
  - text: "Compose starts web only after app's health check has passed"
    correct: true
  - "web restarts whenever app becomes unhealthy"
  - "web's requests go only to healthy app replicas"
  - "Compose builds app before web"
explain: "It orders start-up; nothing more. `restart: true` adds restarting web when Compose restarts app."
```

```quiz
id: bc-others
question: "Which server's container image is configured mainly by labels on the other containers, read through the Docker socket?"
options:
  - "Caddy"
  - "HAProxy"
  - text: "Traefik"
    correct: true
  - "Envoy"
explain: "Traefik's Docker provider; its docs warn that unrestricted Docker API access is a security concern."
```

```task
id: bc-follow
title: Follow the replicas
goal: |
  The Compose project in `~/lab/stack` runs `web` (nginx, published on `127.0.0.1:8098`) in front of one `app` container, through a static `server app:8080;`. Scale `app` to three replicas and make `web` spread requests over all three, so that it would also follow any later change in their number. Change only `web`'s configuration in `~/lab/stack/web/` and reload it: do not restart or recreate `web`.
setup: |
  @include shared/nginx-image.sh
  docker network rm lab > /dev/null 2>&1
  mkdir -p /home/learner/lab/stack/app /home/learner/lab/stack/web
  docker compose -p stack down --remove-orphans > /dev/null 2>&1
  tee /home/learner/lab/stack/app/default.conf > /dev/null <<'EOF'
  server {
      listen 8080;
      default_type text/plain;

      location = /health {
          access_log off;
          return 200 "ok\n";
      }

      location / {
          return 200 "app $hostname\n";
      }
  }
  EOF
  tee /home/learner/lab/stack/web/default.conf > /dev/null <<'EOF'
  upstream app {
      server app:8080;
  }

  server {
      listen 80;

      location / {
          proxy_pass http://app;
      }
  }
  EOF
  tee /home/learner/lab/stack/compose.yaml > /dev/null <<'EOF'
  name: stack

  services:
    app:
      image: nginx:1.31.8
      volumes:
        - ./app:/etc/nginx/conf.d:ro
      healthcheck:
        test: ["CMD", "curl", "-fsS", "-m", "2", "-o", "/dev/null", "http://127.0.0.1:8080/health"]
        interval: 10s
        timeout: 3s
        retries: 3
        start_period: 10s
        start_interval: 1s

    web:
      image: nginx:1.31.8
      ports:
        - "127.0.0.1:8098:80"
      volumes:
        - ./web:/etc/nginx/conf.d:ro
      depends_on:
        app:
          condition: service_healthy

  networks:
    default:
      ipam:
        config:
          - subnet: 198.51.100.0/24
  EOF
  cd /home/learner/lab/stack && docker compose up -d --wait --wait-timeout 120 > /dev/null 2>&1
  docker inspect -f '{{.Id}} {{.State.StartedAt}}' stack-web-1 > /home/learner/lab/stack/.web-started 2>/dev/null
  true
hints:
  - "`docker compose up -d --wait --scale app=3` from `~/lab/stack`."
  - "In `web/default.conf`: `zone app 64k;`, `resolver 127.0.0.11 valid=5s ipv6=off;` and `server app:8080 resolve;` inside the `upstream` block."
  - "`docker compose exec web nginx -t`, then `docker compose exec web nginx -s reload`."
checks:
  - name: app runs three replicas
    run: docker ps -q --filter label=com.docker.compose.project=stack --filter label=com.docker.compose.service=app | wc -l
    expect: "3"
  - name: web's upstream server uses resolve
    run: docker exec stack-web-1 nginx -T 2>/dev/null | grep -qE 'server[[:space:]]+app:8080[^;]*[[:space:]]resolve' && echo "server app:8080 ... resolve" || echo "no 'server app:8080 ... resolve' line in web's configuration"
    expect: server app:8080 ... resolve
  - name: Requests through web reach all three replicas
    run: |
      n=$(for i in 1 2 3 4 5 6 7 8 9 10 11 12; do curl -fsS -m 5 http://127.0.0.1:8098/ 2>/dev/null; done | grep '^app ' | sort -u | wc -l)
      echo "$n distinct app replicas answered"
    expect: 3 distinct app replicas answered
    within: 30
  - name: web was reloaded, not restarted or recreated
    run: |
      now=$(docker inspect -f '{{.Id}} {{.State.StartedAt}}' stack-web-1 2>/dev/null)
      [ -n "$now" ] && [ "$now" = "$(cat /home/learner/lab/stack/.web-started)" ] && echo "same web container, same start" || echo "web was restarted or recreated: reload it instead"
    expect: same web container, same start
solution: |
  cd ~/lab/stack
  docker compose up -d --wait --scale app=3
  tee web/default.conf > /dev/null <<'EOF'
  upstream app {
      zone app 64k;
      resolver 127.0.0.11 valid=5s ipv6=off;
      server app:8080 resolve;
  }

  server {
      listen 80;

      location / {
          proxy_pass http://app;
      }
  }
  EOF
  docker compose exec web nginx -t && docker compose exec web nginx -s reload
```
