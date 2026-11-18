---
id: traefik-and-its-two-configurations
title: "Traefik and its two configurations"
summary: "Traefik is a Go proxy built for back ends that come and go: it splits its configuration into an install part read once at start (entry points, providers, the API, logs) and a routing part (routers, services, middlewares, TLS) that providers feed and that it applies without a reload. Run it on the lab port with the file provider watching a folder, route a host to two labapp back ends and compare what they receive with nginx, watch a change apply in place and a broken router stay out alone, read the API on a loopback port, and see how the Docker and Kubernetes providers write the same routes from labels and resources."
minutes: 35
objectives:
  - "Say what Traefik is built for and name its four parts (entry points, routers, middlewares, services) with their nginx counterparts"
  - "Tell the install configuration from the routing configuration, and which of the two needs a restart"
  - "Run Traefik with the file provider watching a folder, and route a host to two back ends"
  - "Compare the Host and X-Forwarded headers Traefik and nginx send a back end by default"
  - "Read routers, services and their errors from the API, and poll after every routing change"
  - "Explain how the Docker and Kubernetes providers build routes from labels and resources"
sources:
  - title: "Traefik: configuration overview"
    url: https://doc.traefik.io/traefik/getting-started/configuration-overview/
  - title: "Traefik: boot environment"
    url: https://doc.traefik.io/traefik/reference/install-configuration/boot-environment/
  - title: "Traefik: entry points"
    url: https://doc.traefik.io/traefik/reference/install-configuration/entrypoints/
  - title: "Traefik: providers overview"
    url: https://doc.traefik.io/traefik/reference/install-configuration/providers/overview/
  - title: "Traefik: file provider"
    url: https://doc.traefik.io/traefik/reference/install-configuration/providers/others/file/
  - title: "Traefik: Docker provider"
    url: https://doc.traefik.io/traefik/reference/install-configuration/providers/docker/
  - title: "Traefik: API and dashboard"
    url: https://doc.traefik.io/traefik/reference/install-configuration/api-dashboard/
  - title: "Traefik: HTTP router"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/routing/router/
  - title: "Traefik: HTTP services"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/
  - title: "Traefik source, v3.7.19: forwarded headers"
    url: https://raw.githubusercontent.com/traefik/traefik/v3.7.19/pkg/middlewares/forwardedheaders/forwarded_header.go
  - title: "Traefik Labs blog: Traefik Proxy 3.7"
    url: https://traefik.io/blog/traefik-proxy-3-7-is-available
  - title: "nginx: ngx_http_proxy_module"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
---

## What Traefik is for

Traefik is a reverse proxy and load balancer written in Go, one static binary, MIT-licensed, made by Traefik Labs, which sells Traefik Hub, an API gateway and management layer built on top of it. The lab runs Traefik 3.7.19, from the 3.7 line ("Langres") that Traefik Labs announced in May 2026, with middlewares on services, 85 and more Ingress NGINX annotations, and Gateway API v1.5.1.

It was written for one situation that nginx was not: back ends that appear and disappear by the minute, as containers do. nginx reads a configuration tree that a person or a tool wrote, and `nginx -s reload` starts new workers with the new tree. Traefik instead asks **providers**, such as Docker, Kubernetes, Consul or a folder of files, what should be routed where, and rebuilds its routing table in the running process whenever a provider reports a change. Nobody writes a server block for a new container; the container's labels say what it serves.

Four nouns carry everything Traefik does with HTTP:

| Traefik | What it is | The nearest nginx |
| --- | --- | --- |
| **entry point** | an address and port Traefik listens on | `listen` |
| **router** | a rule matched against each request (host, path, headers...), pointing to one service | `server_name` and `location` together |
| **middleware** | a step that changes the request or answers it before the service: strip a prefix, ask for a password, limit a rate | the directives inside a `location` |
| **service** | how to reach the back ends: a load balancer over servers, or a split, mirror or failover over other services | `upstream` with its `server` lines, and `proxy_pass` |

A request comes in on an entry point, the routers attached to that entry point compete for it, the winner's middlewares run in order, and its service sends the request to a server.

## Two configurations

Traefik's docs split its settings in two, and the split decides what a change costs:

- The **install configuration**, "formerly known as the static configuration", which "set[s] up connections to providers and define[s] the entrypoints Traefik will listen to (these elements don't change often)". It also holds the API, logs, metrics, tracing, certificate resolvers and plugins. Traefik reads it **once, at start**; changing it means restarting the process.
- The **routing configuration**, "formerly known as the dynamic configuration", which "contains everything that defines how the requests are handled by your system": routers, services, middlewares and TLS certificates. It comes from the providers, and it "can change and is seamlessly hot-reloaded, without any request interruption or connection loss".

The install configuration comes from one of three sources, "mutually exclusive (i.e. you can use only one at the same time)": a file, command-line arguments such as `--entryPoints.web.address=:8480`, or environment variables prefixed with `TRAEFIK_`. Without `--configFile`, Traefik looks for `traefik.yml`, `traefik.yaml` or `traefik.toml` in `/etc/traefik/`, `$XDG_CONFIG_HOME/`, `$HOME/.config/` and the current folder. Most people still say static and dynamic; this module uses both pairs of words.

nginx has a single configuration. Every change, a new `listen` or a new header, goes through the same `nginx -t` and `nginx -s reload`, and a reload replaces every worker. Traefik's routing changes never start a new process; its install changes always need one.

## Traefik in the lab

The add-on Servers compared with nginx installed Traefik as `/usr/local/bin/traefik`, and `nlab start traefik CONFIG` runs it as the learner on the lab port 8480. Write the install configuration, and an empty folder for the routing one:

```sh runnable
mkdir -p ~/lab/traefik/dynamic
cat > ~/lab/traefik/traefik.yml <<'EOF'
global:
  checkNewVersion: false
  sendAnonymousUsage: false
entryPoints:
  web:
    address: ":8480"
  traefik:
    address: "127.0.0.1:8488"
api:
  insecure: true
providers:
  file:
    directory: /home/learner/lab/traefik/dynamic
log:
  level: INFO
accessLog:
  filePath: /home/learner/lab/traefik/access.log
EOF
```

- **`global.checkNewVersion: false`**: do not ask Traefik Labs at start whether a newer release exists; **`sendAnonymousUsage: false`** keeps the anonymous usage statistics off, which is already the default. A lab needs neither.
- **`entryPoints.web.address: ":8480"`**: an entry point named `web` on TCP port 8480 on every address. The form is `[host]:port[/tcp|/udp]`, TCP when the protocol is left out. The name is yours; routers refer to it.
- **`entryPoints.traefik.address: "127.0.0.1:8488"`**: an entry point with the reserved name `traefik`, on loopback only. It is where the API and dashboard live, and the docs say it is never one of the default entry points that routers attach to when they name none.
- **`api.insecure: true`**: "Enable the API and the dashboard on the entryPoint named traefik", with no authentication. That is why the `traefik` entry point listens on 127.0.0.1 alone: the docs say plainly that "Enabling the API and the dashboard in production is not recommended", and a real deployment puts the API behind a router with authentication instead.
- **`providers.file.directory`**: the file provider, reading every file in that folder as routing configuration. `watch` defaults to `true`, so Traefik follows changes through file system notifications (fsnotify); the docs recommend a folder over a single `filename`, because a watched single file that is replaced by renaming, as editors and bind mounts do, can lose the watch.
- **`log.level: INFO`**: Traefik's own log, at INFO instead of the default ERROR, so start-up and errors show; it goes to standard output, which nlab writes to `/var/lib/nlab/log/traefik.log`.
- **`accessLog.filePath`**: one line per request, into that file; without `accessLog` Traefik logs no requests at all.

Start it, with two back ends:

```console runnable
$ traefik version
Version:      3.7.19
Codename:     langres
Go version:   go1.25.4
Built:        2026-11-05T13:20:11Z
OS/Arch:      linux/amd64
$ nlab start traefik ~/lab/traefik/traefik.yml
traefik runs /home/learner/lab/traefik/traefik.yml, listening on 8480 8488
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
$ grep -m 1 'Traefik version' /var/lib/nlab/log/traefik.log
2026-11-18T10:12:03Z INF Traefik version 3.7.19 built on 2026-11-05T13:20:11Z version=3.7.19
```
<!-- capture: the version is 3.7.19; the Go version, build date, architecture and the log's time vary -->

`nlab start` ran `traefik --configFile=/home/learner/lab/traefik/traefik.yml` in the background and waited until it listened on 8480; it lists every port the process holds, so the API's 8488 shows too. Starting it again, after any change to `traefik.yml`, stops the old process first: that is the restart the install configuration needs. Traefik has no `nginx -t`: a mistake in the install configuration shows as a process that exits at once, and nlab then prints the end of its log.

Ask it something:

```console runnable
$ curl -sS -m 10 -i http://api.example.test:8480/
HTTP/1.1 404 Not Found
Content-Type: text/plain; charset=utf-8
X-Content-Type-Options: nosniff
Date: Wed, 18 Nov 2026 10:12:09 GMT
Content-Length: 19

404 page not found
```
<!-- capture: 404 with the body "404 page not found"; the date varies -->

No router exists yet, so every request gets Go's plain-text 404. nginx, with no matching `server_name`, would hand the request to the port's default server instead.

## The first route

Routing configuration goes into the watched folder. One router and one service, in YAML:

```sh runnable
cat > ~/lab/traefik/dynamic/api.yml <<'EOF'
http:
  routers:
    api:
      entryPoints:
        - web
      rule: "Host(`api.example.test`)"
      service: api
  services:
    api:
      loadBalancer:
        servers:
          - url: "http://127.0.0.1:8081"
          - url: "http://127.0.0.1:8082"
EOF
```

- **`http.routers.api`**: a router named `api`. Names are per provider: this one becomes `api@file`, and a router of the same name from Docker would be `api@docker`.
- **`entryPoints: [web]`**: listen for it on `web` only. A router that names none attaches to every default entry point, which here is all of them but `traefik`; naming them keeps a router from turning up where it was not meant to.
- **``rule: "Host(`api.example.test`)"``**: the match, in Traefik's rule language: matchers such as `Host`, `PathPrefix` or `Header` with their values in backticks, joined by `&&` and `||`. The whole rule is a YAML string, hence the double quotes around it.
- **`service: api`**: where matching requests go. Routers and services have separate name spaces, so the same name is fine.
- **`services.api.loadBalancer.servers`**: the back ends, each a `url`. Without `weight` they share requests equally, by weighted round robin.

There is nothing to reload. The file provider saw the new file, and after a short pause (`providers.providersThrottleDuration`, 2 s by default, which folds a burst of changes into one) the router is live. A check after a change therefore polls, as one does after an nginx reload:

```console runnable
$ i=0; until curl -sS -m 10 http://api.example.test:8480/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for i in 1 2 3 4; do curl -sS -m 10 -o /dev/null -D - http://api.example.test:8480/ | tr -d '\r' | sed -n 's/^X-App: //p'; done | tr '\n' ' '; echo
app1 app2 app1 app2
```
<!-- capture: both back ends answer, alternating -->

The loop asks every quarter of a second, ten seconds at most, until labapp's JSON comes back. `sed -n 's/^X-App: //p'` prints only the value of labapp's `X-App` header.

## What the back end receives

Put the same route on nginx, on port 80, to compare:

```sh runnable
sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
upstream api {
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}
server {
    listen 80;
    server_name api.example.test;

    location / {
        proxy_pass http://api;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

Then ask both, the second time with a forged `X-Forwarded-For`, and list what labapp received:

```console runnable
$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ curl -sS -m 10 -H 'X-Forwarded-For: 192.0.2.66' http://api.example.test:8480/ | jq -S '.headers'
{
  "Accept": "*/*",
  "Accept-Encoding": "gzip",
  "Host": "api.example.test:8480",
  "User-Agent": "curl/8.18.0",
  "X-Forwarded-For": "127.0.0.1",
  "X-Forwarded-Host": "api.example.test:8480",
  "X-Forwarded-Port": "8480",
  "X-Forwarded-Proto": "http",
  "X-Forwarded-Server": "lab",
  "X-Real-Ip": "127.0.0.1"
}
$ curl -sS -m 10 -H 'X-Forwarded-For: 192.0.2.66' http://api.example.test/ | jq -S '.headers'
{
  "Accept": "*/*",
  "Connection": "close",
  "Host": "api",
  "User-Agent": "curl/8.18.0",
  "X-Forwarded-For": "192.0.2.66"
}
```
<!-- capture: Traefik's X-Forwarded-For is 127.0.0.1 alone (the forged 192.0.2.66 dropped), Host keeps :8480; nginx sends Host api and passes the forged header unchanged; X-Forwarded-Server is the node's host name; Accept-Encoding: gzip on Traefik's side may be absent; the curl version varies -->

`jq -S` sorts the keys. What each sent:

- **`Host`**: Traefik passes the client's, port and all, because a load balancer's `passHostHeader` "is true" by default. nginx sends `$proxy_host`, the upstream's name `api`, unless `proxy_set_header Host $host;` says otherwise: the [proxy module](https://nginx.org/en/docs/http/ngx_http_proxy_module.html)'s defaults are `proxy_set_header Host $proxy_host;` and `proxy_set_header Connection close;`.
- **`X-Forwarded-For`, `-Host`, `-Port`, `-Proto`, `-Server` and `X-Real-Ip`**: Traefik sets all six on its own. `X-Forwarded-Server` is the host name of the machine Traefik runs on, `X-Real-Ip` the client's address. nginx sets none of them; [[reverse-proxy-basics]] added them by hand.
- **The forged `X-Forwarded-For: 192.0.2.66`**: Traefik deleted it. Its forwarded-headers code removes every incoming `X-Forwarded-*` header unless the client's address is listed in the entry point's `forwardedHeaders.trustedIPs` (or `forwardedHeaders.insecure` is set), then sets its own. nginx passed it on untouched here, and `$proxy_add_x_forwarded_for` would have appended to it; nginx trusts what the client sent unless the realip module, with `set_real_ip_from`, says whom to trust.
- **`Accept-Encoding: gzip`**, if it shows: curl asked for no compression, and Go's HTTP client asks for gzip on its own and unpacks the answer before Traefik passes it on.
- **`Connection: close`** is nginx's default to a back end with no `keepalive` cache; Traefik reuses its connections to back ends without being asked.

Traefik's defaults suit a back end that builds links from the request: the right `Host`, the scheme and the client, all there without configuration. nginx sends exactly what its configuration says.

## A change, and a mistake

Add a route for `www.example.test` in a file of its own, with a mistake in it, a middleware that does not exist:

```sh runnable
cat > ~/lab/traefik/dynamic/www.yml <<'EOF'
http:
  routers:
    www:
      entryPoints:
        - web
      rule: "Host(`www.example.test`)"
      middlewares:
        - nope
      service: www
  services:
    www:
      loadBalancer:
        servers:
          - url: "http://127.0.0.1:8082"
EOF
```

The API reports what Traefik built from all the files, routers with their status:

```console runnable
$ i=0; until curl -sS -m 10 http://127.0.0.1:8488/api/http/routers 2>/dev/null | grep -q 'www@file' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ curl -sS -m 10 http://127.0.0.1:8488/api/http/routers | jq -c '.[] | {name, status, using, error}'
{"name":"api@file","status":"enabled","using":["web"],"error":null}
{"name":"api@internal","status":"enabled","using":["traefik"],"error":null}
{"name":"dashboard@internal","status":"enabled","using":["traefik"],"error":null}
{"name":"www@file","status":"disabled","using":["web"],"error":["middleware \"nope@file\" does not exist"]}
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://www.example.test:8480/
404
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://api.example.test:8480/
200
```
<!-- capture: www@file is disabled with an error naming nope@file, the other routers are enabled, www answers 404 and api 200 -->

- **`api@file`** is ours. **`api@internal`** and **`dashboard@internal`** are Traefik's own routers for the API and dashboard, made by `api.insecure` and attached to the `traefik` entry point; `@internal` is the provider of everything Traefik builds itself.
- **`using`** lists the entry points the router actually serves.
- **`www@file`** is `disabled`, and `error` says why: the bare name `nope` was taken to mean `nope@file`, the router's own provider, and there is no such middleware. A router with an error is left out of the routing table, so `www.example.test` gets the 404 of no router at all, while `api@file` goes on working.

nginx treats a mistake the other way: `nginx -t` refuses the whole configuration, a reload with an error keeps every old worker and the old configuration, and nothing changes until the file is right. Traefik keeps the parts that are right and drops the part that is wrong, so a broken label on one container never takes down the routes of the others; the cost is that a mistake shows up in the API or the log, not as a refused command. Fix it by removing the two lines:

```console runnable
$ sed -i '/middlewares:/d; /- nope/d' ~/lab/traefik/dynamic/www.yml
$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test:8480/)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ curl -sS -m 10 http://www.example.test:8480/ | jq -r .app
app2
$ tail -n 1 ~/lab/traefik/access.log
127.0.0.1 - - [18/Nov/2026:10:14:31 +0000] "GET / HTTP/1.1" 200 397 "-" "curl/8.18.0" 14 "www@file" "http://127.0.0.1:8082" 1ms
```
<!-- capture: www answers from app2; the log line names www@file and http://127.0.0.1:8082; the size, the request count, the time and the duration vary -->

The access log line is Traefik's own Common Log Format: the client, `-`, the basic-auth user (`-` here), the time, the request line, the status and size, the referer and user agent as in nginx's `combined`, then four fields of its own: how many requests Traefik has received since it started, the router that matched, the server URL the request went to, and the duration in milliseconds. The fifth lesson of this module turns to its JSON format and its metrics.

## The API and the dashboard

The API answers on the `traefik` entry point, all with GET:

| Path | What it returns |
| --- | --- |
| `/api/http/routers`, `/api/http/services`, `/api/http/middlewares` | each object Traefik built, with `status`, errors and, for a service, `serverStatus` per server |
| `/api/http/routers/NAME@PROVIDER` | one of them |
| `/api/entrypoints` | the entry points and their addresses |
| `/api/overview` | counts of routers, services and middlewares by status, and the providers in use |
| `/api/rawdata` | everything at once, with "errors, status and dependency relations" |
| `/api/version` | the version |

```console runnable
$ curl -sS -m 10 http://127.0.0.1:8488/api/http/services/api@file | jq -c '{name, status, usedBy, serverStatus}'
{"name":"api@file","status":"enabled","usedBy":["api@file"],"serverStatus":{"http://127.0.0.1:8081":"UP","http://127.0.0.1:8082":"UP"}}
$ curl -sS -m 10 -o /dev/null -w '%{http_code} %{content_type}\n' http://127.0.0.1:8488/dashboard/
200 text/html; charset=utf-8
```
<!-- capture: the service lists both servers UP and is used by api@file; the dashboard answers 200 with HTML -->

`usedBy` names the routers that point at the service; `serverStatus` is UP for each server until a health check, in the next lesson, says otherwise. The dashboard is a web page over the same API, at `/dashboard/`; the docs insist on the trailing slash. In a browser on this machine it would draw every router, middleware and service with its status. nginx's nearest is `stub_status`, a handful of counters ([[observability]]); the running configuration of nginx is the files themselves, and `nginx -T` prints them.

## Providers that write the routes

The file provider is what the lab runs, and what Traefik in front of fixed servers uses. Its strength is elsewhere, in the providers that read routes from the platform. The [providers overview](https://doc.traefik.io/traefik/reference/install-configuration/providers/overview/) groups them by where the routes live:

- **Labels**: Docker, Swarm, Consul Catalog, Nomad, ECS. The Docker provider watches the Docker API (by default `unix:///var/run/docker.sock`) and builds routers and services from each container's labels, such as ``traefik.http.routers.shop.rule=Host(`shop.example.test`)`` and `traefik.http.services.shop.loadbalancer.server.port=8080`. With `exposedByDefault`, which is `true`, every container gets a router, by the `defaultRule` ``Host(`{{ normalize .Name }}`)`` when its labels name none; most setups set it to `false` and mark the containers to publish with `traefik.enable=true`. The container starts, Traefik routes to it; it stops, the route goes. The docs warn that "Accessing the Docker API without any restriction is a security concern": whoever reaches that socket controls the host, so it is mounted read-only or reached through a socket proxy. [[nginx-in-containers]] ran Traefik this way beside nginx.
- **Key-value stores**: Consul, etcd, ZooKeeper, Redis.
- **Kubernetes**: `kubernetesCRD` reads Traefik's own `IngressRoute` and `Middleware` resources, `kubernetesIngress` reads standard Ingress, `kubernetesIngressNGINX` (since 3.6) reads Ingress objects written for ingress-nginx with their annotations, and `kubernetesGateway` reads Gateway API resources. [[nginx-and-kubernetes]] used them for the move off ingress-nginx.
- **Files**, as here, and an **HTTP** provider that polls a URL for JSON or YAML.

Each object lives in its provider's namespace, `name@provider`: a router built from Docker labels uses the middleware from the file provider as `auth@file`. Several providers run at once, which is common: Docker for the containers, a file for TLS options and shared middlewares.

nginx has no providers. Tools build its configuration from outside and then reload it: docker-gen and consul-template write files from templates, and Kubernetes controllers such as NGINX Gateway Fabric render resources into nginx configuration. Each change still ends in a reload, with new workers, which is cheap for nginx but frequent when containers churn.

```mistakes
- **Changing `traefik.yml` and waiting.** Entry points, providers, the API, logs and resolvers are read once; run `nlab start traefik ~/lab/traefik/traefik.yml` again.
- **Testing a route right after writing the file.** The provider waits up to `providersThrottleDuration`; poll with a bound.
- **Leaving out `entryPoints` on a router.** It then attaches to every default entry point, which may be more than you meant.
- **Reading a 404 as "Traefik is down".** It is the answer for "no router matched", which also covers a router disabled by an error; read `/api/http/routers`.
- **`api.insecure: true` on a public address.** The API shows the whole configuration and has no authentication; keep its entry point on loopback, or route the API through a router with an auth middleware.
- **Expecting a client's `X-Forwarded-For` to reach the back end.** Traefik deletes forwarded headers from untrusted clients; list the proxy in front in `forwardedHeaders.trustedIPs`.
```

## Practice

```quiz
id: tc-two-configs
question: "Which of these changes does Traefik apply without a restart?"
options:
  - "A new entry point on port 8443"
  - "Turning on the API"
  - text: "A new router and service in a file inside the watched folder"
    correct: true
  - "A new certificate resolver"
explain: "Routers, services, middlewares and TLS certificates are the routing configuration, which providers feed while Traefik runs. Entry points, the API, providers and resolvers are the install configuration, read once at start."
```

```quiz
id: tc-nouns
question: "In Traefik's terms, what plays the part of nginx's `upstream` block with its `server` lines?"
options:
  - "An entry point"
  - "A router"
  - "A middleware"
  - text: "A service with a loadBalancer and its servers"
    correct: true
explain: "Entry points are listen ports, routers match requests like server_name and location, middlewares change requests like the directives in a location."
```

```quiz
id: tc-forged-xff
question: "A client sends `X-Forwarded-For: 192.0.2.66` to Traefik with its default entry point settings. What does the back end receive?"
options:
  - "192.0.2.66, 127.0.0.1"
  - "192.0.2.66"
  - text: "Only the client's real address: Traefik removed the incoming header because the client is not a trusted IP"
    correct: true
  - "No X-Forwarded-For at all"
explain: "Without forwardedHeaders.trustedIPs or insecure, Traefik deletes incoming X-Forwarded-* headers and sets its own. nginx's $proxy_add_x_forwarded_for appends to whatever the client sent."
```

```quiz
id: tc-broken-router
question: "One router in the watched folder names a middleware that does not exist. What happens?"
options:
  - "Traefik refuses the whole new configuration and keeps the old one, as nginx does"
  - "Traefik stops"
  - text: "That router is disabled with an error in the API, and every other router keeps working"
    correct: true
  - "The router works without the middleware"
explain: "Requests that only that router would match get Traefik's 404. nginx -t would refuse the whole configuration instead."
```

```quiz
id: tc-host-header
question: "With no header settings at all, what Host header does a back end receive from Traefik, and from nginx's `proxy_pass http://api;`?"
options:
  - "Both send the client's Host"
  - text: "Traefik the client's Host (passHostHeader is true); nginx the upstream name, api ($proxy_host)"
    correct: true
  - "Traefik the server's address; nginx the client's Host"
  - "Neither sends a Host header"
explain: "nginx needs proxy_set_header Host $host; Traefik needs passHostHeader: false to send the server's own address."
```

```task
id: tc-two-hosts
title: Two hosts on Traefik, without a restart
goal: |
  The setup started Traefik with the lesson's install configuration (`~/lab/traefik/traefik.yml`: `web` on 8480, `websecure` on 8443, the API on 127.0.0.1:8488, the file provider watching `~/lab/traefik/dynamic`, which it emptied), and three back ends, `app1` to `app3` on 127.0.0.1:8081 to 8083.

  Without restarting Traefik, write routing configuration into `~/lab/traefik/dynamic` so that, on the `web` entry point:

  - `shop.example.test` goes to `app3` only;
  - `api.example.test` is balanced over `app1` and `app2`;
  - any other host still gets Traefik's 404.
hints:
  - "Two routers, each with `entryPoints: [web]`, a rule such as ``\"Host(`shop.example.test`)\"`` and a `service`."
  - "Two services, each a `loadBalancer` with `servers:` and one `- url: \"http://127.0.0.1:8083\"` line per back end."
  - "Poll `curl -sS -m 10 http://127.0.0.1:8488/api/http/routers | jq -c '.[] | {name, status, error}'` until your routers are `enabled`."
setup: |
  nlab backends 3 > /dev/null
  @include shared/traefik-on-8480.sh
checks:
  - name: shop.example.test reaches app3 only
    run: |
      for i in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null -D - http://shop.example.test:8480/ 2>&1 | tr -d '\r' | sed -n 's/^X-App: //p'; done | sort -u | tr '\n' ' '
    expect: app3
    within: 30
  - name: api.example.test is balanced over app1 and app2
    run: |
      for i in 1 2 3 4 5 6 7 8; do curl -sS -m 10 -o /dev/null -D - http://api.example.test:8480/ 2>&1 | tr -d '\r' | sed -n 's/^X-App: //p'; done | sort -u | tr '\n' ' '
    expect: app1 app2
    within: 30
  - name: Another host still gets a 404
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test:8480/ 2>&1
    expect: "404"
  - name: The routers come from the file provider and none is in error
    run: |
      curl -sS -m 10 http://127.0.0.1:8488/api/http/routers 2>&1 | jq -r '[.[] | select(.provider == "file") | .status] | (length >= 2 and all(. == "enabled"))' 2>&1
    expect: "true"
    within: 30
solution: |
  cat > ~/lab/traefik/dynamic/hosts.yml <<'EOF'
  http:
    routers:
      shop:
        entryPoints:
          - web
        rule: "Host(`shop.example.test`)"
        service: shop
      api:
        entryPoints:
          - web
        rule: "Host(`api.example.test`)"
        service: api
    services:
      shop:
        loadBalancer:
          servers:
            - url: "http://127.0.0.1:8083"
      api:
        loadBalancer:
          servers:
            - url: "http://127.0.0.1:8081"
            - url: "http://127.0.0.1:8082"
  EOF
```
