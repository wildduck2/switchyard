---
id: the-decision-by-job
title: "The decision by job"
summary: "Seven modules compared nginx with one product each. This lesson puts their findings side by side and asks the question the right way round: not which server is best, but which one fits a given job. Nine jobs, from static files to the edge in front of everything, each with the products that fit, what decides between them and a recommendation with its reasons. Then one job on the node, a layer 4 balancer for three TCP services, built on nginx's stream module and on HAProxy, to see the difference that usually decides it."
minutes: 45
objectives:
  - "Summarise what modules 38 to 44 found about Apache httpd, HAProxy, Caddy, Traefik, Envoy, the nginx family and the CDNs and cloud load balancers"
  - "For each of nine jobs, name the products that fit, what decides between them, and the one you would pick, with reasons"
  - "Show that open-source nginx learns about a dead TCP back end from a client's failed connection, and that HAProxy learns from its own checks"
  - "Build a layer 4 balancer in HAProxy's mode tcp with active checks, and read its state from the runtime API"
sources:
  - title: "nginx: Module ngx_stream_upstream_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_upstream_module.html
  - title: "nginx: Module ngx_stream_proxy_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_proxy_module.html
  - title: "HAProxy 3.2: Configuration manual"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy 3.2: Management guide (show stat)"
    url: https://docs.haproxy.org/3.2/management.html
  - title: "HAProxy Enterprise: UDP load balancing module"
    url: https://www.haproxy.com/documentation/haproxy-enterprise/enterprise-modules/udp-load-balancing/overview/
  - title: "Caddy: reverse_proxy directive"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
  - title: "CNCF blog: Ingress NGINX retirement, experience from end users (2026-04-02)"
    url: https://www.cncf.io/blog/2026/04/02/ingress-nginx-retirement-experience-from-end-users/
  - title: "Vinyl Cache: On Vinyl Cache and Varnish Cache"
    url: https://vinyl-cache.org/organization/on_vinyl_cache_and_varnish_cache.html
resources:
  - title: "Apache APISIX: architecture"
    url: https://apisix.apache.org/docs/apisix/architecture-design/apisix/
    kind: docs
    note: "An API gateway built on OpenResty, with its routes in etcd: what a gateway adds on top of a proxy."
  - title: "Istio: ambient mode overview"
    url: https://istio.io/latest/docs/ambient/overview/
    kind: docs
    note: "A mesh that splits the data plane in two: a per-node layer 4 proxy and Envoy waypoints for layer 7."
---

Seven modules each put one product beside nginx: Apache httpd, HAProxy, Caddy, Traefik, Envoy, the nginx family, and the CDNs and cloud load balancers. Each ended with "when you would pick it". This module puts those answers together and adds what the single comparisons could not: the same measurement on several products, what the usage surveys say, and how to move from one to another without a big bang.

"Which web server is best?" has no answer. "Which server for this job, run by this team, on this platform?" usually has a short one. So this lesson goes job by job. For each: the products that fit, what decides between them, and a recommendation with its reasons. The reasons matter more than the pick. When your situation differs from the one assumed here, the reasons tell you which way to go.

## What the last seven modules found

The versions are the ones on the node in November 2026.

| Module | Product | Built around | Where it beats open-source nginx | Where nginx is ahead |
| --- | --- | --- | --- | --- |
| [[apache-httpd-compared]] | Apache httpd 2.4.66 | MPMs, loadable modules, `.htaccess` | per-directory configuration a site owner can edit; active checks in open source (`mod_proxy_hcheck`); ACME in `mod_md` | one fixed location match, no per-request file lookups, memory per connection, HTTP/3 (Apache has none) |
| [[haproxy-compared]] | HAProxy 3.2.25 | one process with threads; frontends and backends | active checks, a runtime API that changes servers without a reload, stick tables, per-server queues | serving files, a real cache (HAProxy's is in RAM, at most 4095 MB), a mature ACME client (3.2's is experimental) |
| [[caddy-compared]] | Caddy 2.11.9 | a Go binary, configuration in memory behind an admin API | automatic HTTPS by default, active checks, a short configuration, memory-safe code | memory and behaviour under heavy load in published tests, the module ecosystem, plugins without a rebuild |
| [[traefik-compared]] | Traefik 3.7 | providers that feed routes; no reload | routes built from Docker labels and Kubernetes resources, ACME, weighted canaries and mirroring | serving files, caching, FastCGI, configuration you can read in one file |
| [[envoy-compared]] | Envoy 1.40 | listeners, filter chains and clusters, fed by xDS | a control plane drives it; outlier detection, circuit breakers and retry budgets built in; the data plane of most meshes | files, caching, a hand-written configuration about a third as long (22 lines against 64 for the same proxy) |
| [[forks-and-relatives]] | Angie 1.12.4, OpenResty 1.31.8.1, NGINX Plus | nginx's own code | Angie: a status API, sticky sessions and ACME in open source; OpenResty: Lua everywhere; Plus: active checks, an API and support | mainline nginx gets its fixes first; forks follow it late |
| [[cdns-and-cloud-load-balancers]] | Cloudflare, AWS CloudFront, ALB, NLB, Google Cloud Load Balancing, Azure Front Door, Azure Application Gateway | someone else's servers, everywhere | presence near every user, absorbing attacks, certificates managed for you | you control every byte of the configuration; no bill per request; no lock-in |

Two lessons run through all seven. First, most of the differences are not about speed. They are about where a feature lives (open source, paid edition, or a plugin), how the configuration changes (a file and a reload, an API, a control plane), and who maintains the thing. Second, the products are not rivals as often as they seem. A typical production site runs two or three of them in a chain: a CDN, then a cloud load balancer, then nginx or Envoy, then the application.

## The jobs

### Static files

**Fits:** nginx, Angie, Apache httpd, Caddy, LiteSpeed; at scale, object storage with a CDN in front.
**Does not fit:** HAProxy, Traefik and Envoy serve no folders. HAProxy's `http-request return` can send one small file, and Envoy's `direct_response` a small fixed body, which is enough for an error page and nothing more.

**What decides:** almost nothing on one machine. Any of the four web servers fills a network link with small files. What matters is `sendfile`, caching headers, precompressed files and range requests ([[serving-static-content]]), which they all have in some form. The real decision is whether files should come from your server at all: a CDN serves them from near the user, and your server only refills its cache.

**Pick:** nginx, which also does whatever else the site needs. Caddy is as good for a small site whose main wish is HTTPS without effort. Apache httpd when site owners need to change behaviour per directory with `.htaccess`. For heavy traffic, a CDN in front of either.

### A reverse proxy in front of an application

**Fits:** all of them.

**What decides:** what else the proxy does. nginx buffers a slow client's upload and the application's answer, so a thread-per-request back end is busy for milliseconds, not for the client's whole download ([[buffering-timeouts-and-errors]]). It serves the static files beside the API, speaks FastCGI to PHP-FPM, and caches. Caddy does the TLS part with no configuration. Traefik builds the routes itself from container labels. Apache httpd keeps an old application that relies on `.htaccess` or `mod_php` working.

**Pick:** nginx for a fixed set of applications on servers you manage. Caddy when the team is small and certificates are the main chore. Traefik when the applications are containers that come and go, and you want routes to follow them without anyone editing a file.

### A load balancer at layer 4 and layer 7

**Fits at layer 4 (TCP and UDP):** nginx's `stream` module, HAProxy in `mode tcp`, Envoy's `tcp_proxy`, Traefik's TCP and UDP routers, and the cloud's NLB, Google's Network Load Balancers and Azure Load Balancer.
**Fits at layer 7 (HTTP):** all of the above in their HTTP modes, Caddy and Apache's `mod_proxy_balancer`, and the cloud's ALB, Google's Application Load Balancers and Azure Application Gateway.

**What decides:**

- **Health checks in open source.** Open-source nginx checks passively: a server is marked down after real requests to it failed ([[health-failover-and-affinity]]). HAProxy, Envoy, Traefik, Caddy and Apache's `mod_proxy_hcheck` send their own checks for free; nginx needs NGINX Plus's `health_check` for that, Angie needs Angie PRO's `upstream_probe`. The lab below shows what the difference costs.
- **Changing servers without a reload.** HAProxy's runtime API, Envoy's EDS, Traefik's providers and Caddy's admin API add and remove servers in place. Open-source nginx re-reads its files on a reload; its control API of 1.31.5 can reload and list processes but does not change servers. NGINX Plus's API does.
- **UDP.** nginx's `stream` proxies UDP (DNS, syslog, QUIC to a back end) in open source ([[stream-tcp-and-udp]]). HAProxy's UDP load balancing is a module of the paid HAProxy Enterprise ([its docs](https://www.haproxy.com/documentation/haproxy-enterprise/enterprise-modules/udp-load-balancing/overview/)).
- **Queues and per-client state.** HAProxy holds requests in a queue per server (`maxconn`) and keeps counters per client in stick tables ([[haproxy-compared]]).

**Pick:** HAProxy when load balancing is the whole job, especially at layer 4 and when back ends come and go. nginx when the balancer also terminates TLS, serves files or caches, and passive checks are acceptable. Envoy when a control plane already manages the endpoints. In a cloud, the provider's load balancer in front, and one of these behind it if you need more than it offers.

### An API gateway

A gateway is a reverse proxy plus policy per API and per consumer: authentication (API keys, JWT, OpenID Connect), rate limits per key, request and response changes, versions, metrics per consumer, and often a developer portal.

**Fits:** Kong and Apache APISIX (both built on OpenResty, [[forks-and-relatives]]), Envoy-based gateways such as Envoy Gateway, Traefik with its middlewares (Traefik Labs sells API management as Traefik Hub), NGINX Plus, and the clouds' managed gateways.

**What decides:** whether the policies are in the open-source edition. Open-source nginx checks a JWT only through `auth_request` to a service or njs code ([[access-control-and-auth]], [[njs-scripting]]); `auth_jwt` and OpenID Connect are NGINX Plus. Envoy's `jwt_authn` filter is open source. Then: where consumers and keys live (a database, a Kubernetes resource), and who edits them.

**Pick:** a gateway product when there are many APIs, many consumers and a team that manages them. nginx with `auth_request`, `limit_req` and `map` when the "gateway" is a dozen rules in front of a few services, which is more common than vendors suggest ([[rate-and-connection-limits]]).

### A caching layer

**Fits:** nginx's `proxy_cache` ([[proxy-caching]], [[caching-in-depth]]), Varnish, whose open-source project has been called Vinyl Cache since 2025 ([the project's note](https://vinyl-cache.org/organization/on_vinyl_cache_and_varnish_cache.html)), Apache's `mod_cache`, and a CDN. HAProxy's cache is small and in RAM. Traefik has none; Caddy and Envoy have cache plugins or filters that are not their focus.

**What decides:** how much logic the cache needs. nginx caches on disk with keys in shared memory, serves stale content while it refreshes, and locks so one request refills a key. Varnish's VCL is a language for cache rules, with bans and purges by expression and grace periods; caching is the whole product.

**Pick:** nginx when caching is one of the proxy's jobs. Varnish (Vinyl Cache) when caching is the job, the rules are complicated, or the content must be purged by tag. A CDN when the users are spread around the world.

### TLS termination with automatic certificates

**Fits:** Caddy (by default, with on-demand certificates for names it learns at run time), Traefik (certificate resolvers), nginx's ACME module (a separate package since August 2025, for nginx 1.29.1 and later, [[certificates-and-acme]]), Angie's built-in ACME client in open source, Apache's `mod_md`, HAProxy 3.2's experimental ACME (HTTP-01 only, the first certificate asked for through the runtime API), certbot or acme.sh with any of them, and certificates managed by a CDN or cloud load balancer.

**What decides:** how many names and who adds them. A few names on a server you configure by hand: any of them. Thousands of customer domains added at run time: Caddy's on-demand TLS was built for that. Behind a CDN: the CDN holds the public certificate, and your server needs only one the CDN trusts.

**Pick:** Caddy when automatic HTTPS is the main reason for the server. nginx with its ACME module when nginx is already there. The edge's managed certificates when a CDN or cloud load balancer is in front.

### Kubernetes ingress and gateways

**Fits:** Gateway API implementations: NGINX Gateway Fabric (F5), Envoy Gateway, Istio, Cilium, Traefik, Kong and others; the F5 NGINX Ingress Controller for the older Ingress API. ingress-nginx, the community controller, was archived on 24 March 2026 ([[nginx-and-kubernetes]]).

**What decides:** what the platform already runs. A cluster with a mesh uses its gateway. A team leaving ingress-nginx weighs how much of its annotations each target understands. In the CNCF's collection of end-user reports of April 2026, CERN wrote that "As of the end of 2025 ~60% of deployments rely on ingress-nginx" in its own clusters and pointed its users to the Gateway API with Cilium, or to Traefik; one large company chose Envoy Gateway, and some of its teams chose Traefik for "configuration compatibility" ([CNCF](https://www.cncf.io/blog/2026/04/02/ingress-nginx-retirement-experience-from-end-users/)).

**Pick:** a Gateway API implementation, not a new Ingress controller. NGINX Gateway Fabric when the team knows nginx and wants its behaviour; Envoy Gateway or the mesh's gateway when Envoy is already in the cluster; Traefik for a small cluster where an easy move from Ingress matters most.

### A service-mesh data plane

**Fits:** Envoy, as the sidecar of Istio and Consul and the layer 7 waypoint of Istio's ambient mode; Linkerd's own proxy, written in Rust; Cilium, with eBPF and Envoy.

**What decides:** the mesh, not you. Meshes program their proxies over xDS ([[envoy-compared]]), which Envoy speaks natively. You choose a mesh for its control plane, security model and operations; the data plane comes with it.

**Pick:** the mesh's own proxy. nginx is not a mesh data plane today.

### The edge in front of everything

**Fits:** CDNs (Cloudflare, AWS CloudFront, Fastly, Akamai, Azure Front Door, Google Cloud CDN) and cloud load balancers (ALB and NLB, Google Cloud Load Balancing, Azure Application Gateway and Azure Load Balancer); for the very large, their own servers on anycast addresses.

**What decides:** attacks, distance and money. A CDN absorbs floods of traffic no single server survives and puts content close to users, and it bills per request and per gigabyte. A cloud load balancer spreads traffic over instances and zones and comes with the cloud. Both hide the client's address, own the public certificate and set timeouts nginx must respect ([[cdns-and-cloud-load-balancers]]).

**Pick:** a CDN or cloud load balancer in front of any public site that could be attacked or has users far away, with nginx as the origin behind it, locked so that only the edge can reach it.

## One job on two servers

The layer 4 job shows the difference that most often decides between nginx and HAProxy. Three TCP echo servers, `tcp1` to `tcp3`, play a service such as a database proxy or a message broker. Each answers a line with its name in front:

```console runnable
$ nlab tcp
tcp1..tcp3 on tcp://127.0.0.1:9101-9103
```

nginx's `stream` block lives in its own file, included at the end of `nginx.conf`, outside `http`, as in [[stream-tcp-and-udp]]:

```console runnable
$ grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
```

```sh runnable
sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
stream {
    upstream echo {
        zone echo 64k;
        server 127.0.0.1:9101;
        server 127.0.0.1:9102;
        server 127.0.0.1:9103;
    }

    server {
        listen 127.0.0.1:8095;
        proxy_pass echo;
        proxy_connect_timeout 3s;
    }
}
EOF
```

- **`upstream echo`** with **`zone echo 64k`**: the group and its state in shared memory, so every worker sees which server failed.
- **`listen 127.0.0.1:8095`** and **`proxy_pass echo`**: each TCP connection to 8095 goes to the next server in round robin.
- **`proxy_connect_timeout 3s`**: how long nginx waits for a back end to accept before counting the attempt as failed; the default is 60 seconds.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until ss -Hltn '( sport = :8095 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for i in 1 2 3 4 5 6; do printf 'hi\n' | nc -q 1 -w 5 127.0.0.1 8095; done
tcp1: hi
tcp2: hi
tcp3: hi
tcp1: hi
tcp2: hi
tcp3: hi
```
<!-- capture: six connections rotate through all three; the first server may differ -->

The loop waits for the new listener on 8095; `nc -q 1 -w 5` sends the line, waits a second after its input ends and gives up after five seconds of silence. Now stop `tcp2` and connect again:

```console runnable
$ nlab stop tcp2
stopped: tcp2

$ for i in 1 2 3 4 5 6; do printf 'hi\n' | nc -q 1 -w 5 127.0.0.1 8095; done; grep 'upstream: "127.0.0.1:9102"' /var/log/nginx/error.log | tail -n 2
tcp1: hi
tcp3: hi
tcp1: hi
tcp3: hi
tcp1: hi
tcp3: hi
2026/11/18 10:12:31 [error] 2210#2210: *14 connect() failed (111: Connection refused) while connecting to upstream, client: 127.0.0.1, server: 127.0.0.1:8095, upstream: "127.0.0.1:9102", bytes from/to client:0/0, bytes from/to upstream:0/0
2026/11/18 10:12:31 [warn] 2210#2210: *14 upstream server temporarily disabled while connecting to upstream, client: 127.0.0.1, server: 127.0.0.1:8095, upstream: "127.0.0.1:9102", bytes from/to client:0/0, bytes from/to upstream:0/0
```
<!-- capture: every connection answered by tcp1 or tcp3; the last two error-log lines are the error and the warn for 9102 on one connection number; times, PIDs and connection numbers vary -->

Every client got an answer, so this looks fine. Look at how nginx found out. The two log lines carry the same client connection number (`*14` here): `connect() failed (111: Connection refused)` and `upstream server temporarily disabled`. A **client's connection** was sent to 9102, was refused, and was passed on to the next server (`proxy_next_upstream`, on by default). nginx then keeps 9102 out for `fail_timeout`, 10 seconds, after which the next client's connection tries it again. Open-source nginx has no other way to learn: the clients are the probes.

Here that costs little, because a stopped process on the same machine refuses at once. A server that vanished from the network does not refuse; its connection attempts go unanswered, and each probing client waits the whole `proxy_connect_timeout`, 3 seconds here and 60 by default, every 10 seconds, for as long as the server is gone.

HAProxy sends its own checks, a TCP connection every `inter` (2 seconds by default), and takes a server out after `fall` failures in a row (3) and back after `rise` successes (2). No client's connection is ever the one that finds out. The task below builds that balancer. That one difference, active checks in the open-source edition, is why many sites put HAProxy in front for layer 4 even when they run nginx everywhere else. NGINX Plus has the same with `health_check` in a stream `server`.

Start `tcp2` again before the task:

```console runnable
$ nlab tcp
tcp1..tcp3 on tcp://127.0.0.1:9101-9103
```

```mistakes
- **Asking which server is fastest.** For most jobs every candidate is fast enough; features, operations and the team decide.
- **Planning to serve files from HAProxy, Traefik or Envoy.** None of them serves a folder. Put a web server or object storage behind them.
- **Building an API gateway from scratch on nginx for many teams and consumers.** A few rules are fine; consumer management, portals and per-key policies are what gateway products are for.
- **Choosing a mesh data plane.** The mesh chooses it; compare meshes instead.
- **Reading "the clients still got answers" as "the balancer noticed".** With passive checks, clients find the dead server; read the error log.
```

## Practice

```quiz
id: dj-files
question: "Which of these can serve a folder of static files on its own?"
options:
  - text: "nginx"
    correct: true
  - text: "Caddy"
    correct: true
  - text: "Apache httpd"
    correct: true
  - "HAProxy"
  - "Traefik"
  - "Envoy"
explain: "HAProxy's `http-request return` and Envoy's `direct_response` answer with one small fixed body; Traefik serves no files at all."
```

```quiz
id: dj-passive
question: "In the lab, after `nlab stop tcp2`, how did open-source nginx learn that 9102 was gone?"
options:
  - "Its health check thread connected to 9102 every 5 seconds"
  - text: "A client's connection was sent there and refused; nginx passed it to the next server and kept 9102 out for 10 seconds"
    correct: true
  - "nlab told nginx through its control API"
  - "It never learned; tcp2's share of the clients failed"
explain: "Passive checks: real connections are the probes. NGINX Plus's health_check, or HAProxy's check, would have found out without a client."
```

```quiz
id: dj-mesh
question: "A platform team runs Istio. Which proxy is the data plane for its layer 7 traffic?"
options:
  - "Whichever proxy the team prefers"
  - text: "Envoy, which the mesh programs over xDS"
    correct: true
  - "nginx with the ngx_mesh module"
  - "HAProxy with the runtime API"
explain: "You choose the mesh; the mesh comes with its data plane."
```

```quiz
id: dj-cache
question: "A news site needs its cache purged by tag when an article changes, with rules that depend on cookies and devices. Caching is the whole job. What fits best?"
options:
  - "HAProxy's cache section"
  - text: "Varnish (Vinyl Cache), with its rules in VCL"
    correct: true
  - "Traefik's cache middleware"
  - "Caddy's file_server"
explain: "nginx can cache too, but purging by tag and rules this involved are what VCL is for. HAProxy's cache is small and in RAM; Traefik has none."
```

```quiz
id: dj-small-team
question: "One small server, five small sites, a team of two who never want to think about certificates again, and no special features. What is a sound pick?"
options:
  - "Envoy with a control plane"
  - "HAProxy with its experimental ACME"
  - text: "Caddy, or nginx with its ACME module; Caddy needs the least configuration"
    correct: true
  - "Varnish in front of Apache httpd"
explain: "Automatic HTTPS is Caddy's default. nginx's ACME module gets there with a few lines if nginx is already known."
```

```task
id: dj-hap-tcp
title: A layer 4 balancer with active checks
goal: |
  `tcp1` to `tcp3` run on 127.0.0.1:9101-9103 (the setup started them). Write `/home/learner/lab/hap/tcp.cfg` and run it with `nlab start haproxy ~/lab/hap/tcp.cfg`, so that HAProxy:

  - listens on port **8280** in TCP mode, in a frontend named `echo`, and balances the connections round robin over a backend named `be_echo` with the servers `tcp1`, `tcp2` and `tcp3`;
  - checks each server itself, **every second**;
  - has its runtime API on the socket `/home/learner/lab/hap/admin.sock` with level admin.

  The checks will stop `tcp2`, expect HAProxy to mark it DOWN, and start it again.
hints:
  - "The `global` section: `stats socket /home/learner/lab/hap/admin.sock mode 600 level admin`. No `chroot`, `user` or `daemon`: nlab runs HAProxy as you."
  - "`defaults` with `mode tcp` and the three timeouts: `timeout connect 5s`, `timeout client 30s`, `timeout server 30s`."
  - "Each server line: `server tcp1 127.0.0.1:9101 check inter 1s`."
  - "Test with `printf 'x\\n' | nc -q 1 -w 5 127.0.0.1 8280` and `echo 'show stat be_echo 4 -1' | nc -w 5 -U ~/lab/hap/admin.sock | cut -d, -f2,18,37`."
setup: |
  nlab tcp > /dev/null
  mkdir -p /home/learner/lab/hap
checks:
  - name: The configuration is valid
    run: |
      f=/home/learner/lab/hap/tcp.cfg
      if [ ! -f $f ]; then echo "no $f"; else haproxy -c -q -f $f > /dev/null 2>&1 && echo valid || haproxy -c -f $f 2>&1 | tail -n 3; fi
    expect: valid
  - name: Raw TCP on 8280 reaches all three servers in turn
    run: |
      for i in 1 2 3 4 5 6; do printf 'x\n' | nc -q 1 -w 5 127.0.0.1 8280 2>&1 | cut -d: -f1; done | sort -u | xargs
    expect: tcp1 tcp2 tcp3
    within: 30
  - name: HAProxy's own checks pass at layer 4 for all three
    run: |
      echo 'show stat be_echo 4 -1' | nc -w 5 -U /home/learner/lab/hap/admin.sock 2>&1 | awk -F, 'NR > 1 && $2 != "" {c = $37; sub(/^\* /, "", c); printf "%s %s ", $2, c} END {print ""}'
    expect: tcp1 L4OK tcp2 L4OK tcp3 L4OK
    within: 30
  - name: A stopped server is marked DOWN without a client, and comes back
    run: |
      st() { echo 'show stat be_echo 4 -1' | nc -w 5 -U /home/learner/lab/hap/admin.sock 2>/dev/null | awk -F, '$2 == "tcp2" {print $18}'; }
      nlab stop tcp2 > /dev/null 2>&1
      i=0; until [ "$(st)" = "DOWN" ] || [ $i -ge 8 ]; do i=$((i+1)); sleep 1; done
      down=$(st)
      seen=$(for n in 1 2 3 4; do printf 'x\n' | nc -q 1 -w 5 127.0.0.1 8280 2>/dev/null | cut -d: -f1; done | sort -u | xargs)
      nlab tcp > /dev/null 2>&1
      i=0; until [ "$(st)" = "UP" ] || [ $i -ge 8 ]; do i=$((i+1)); sleep 1; done
      echo "tcp2 ${down:-unknown} when stopped, answers from ${seen:-nobody}, tcp2 $(st) after nlab tcp"
    expect: tcp2 DOWN when stopped, answers from tcp1 tcp3, tcp2 UP after nlab tcp
    within: 60
solution: |
  mkdir -p ~/lab/hap
  tee ~/lab/hap/tcp.cfg > /dev/null <<'EOF'
  global
      stats socket /home/learner/lab/hap/admin.sock mode 600 level admin

  defaults
      mode tcp
      timeout connect 5s
      timeout client 30s
      timeout server 30s

  frontend echo
      bind :8280
      default_backend be_echo

  backend be_echo
      balance roundrobin
      server tcp1 127.0.0.1:9101 check inter 1s
      server tcp2 127.0.0.1:9102 check inter 1s
      server tcp3 127.0.0.1:9103 check inter 1s
  EOF
  haproxy -c -f ~/lab/hap/tcp.cfg && nlab start haproxy ~/lab/hap/tcp.cfg
```
