---
id: what-decides
title: "What decides"
summary: "The factors behind every pick in the last lesson, laid out so you can apply them to a case of your own: which features each product has and whether they are open source, paid or a plugin; how each is configured, changed, checked and watched; the ecosystem and the skills a team already has; the security record; and the licences and the companies and foundations behind them. On the node, the factor that decides most often: a back end that reports itself sick, which open-source nginx keeps using and Caddy's active checks take out."
minutes: 40
objectives:
  - "Read a feature table across nginx, NGINX Plus, Apache httpd, HAProxy, Caddy, Traefik and Envoy, and say for each feature whether it is open source, paid or a plugin"
  - "Compare how the products are configured, changed, checked before a change and observed"
  - "Weigh ecosystem and the team's skills against a feature list"
  - "Describe the security record of nginx and its relatives with evidence from nginx.org's advisories, and what memory-safe languages change"
  - "Name the licence and the company or foundation behind each product, and what that means for a user"
  - "Show that open-source nginx keeps sending requests to a back end whose /health answers 503, and configure Caddy's active checks to take it out"
sources:
  - title: "nginx: security advisories"
    url: https://nginx.org/en/security_advisories.html
  - title: "nginx: Module ngx_http_upstream_hc_module (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_hc_module.html
  - title: "Caddy: reverse_proxy directive (active and passive health checks, lb_policy)"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
  - title: "Caddy on GitHub (README: ZeroSSL, trademark, support)"
    url: https://github.com/caddyserver/caddy
  - title: "Caddy: sponsor the project"
    url: https://caddyserver.com/sponsor
  - title: "HAProxy 3.2: Configuration manual"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "Traefik: HTTP services (healthCheck, weighted, sticky)"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/
  - title: "OpenResty 1.31.8.1 change log"
    url: https://openresty.org/en/changelog-1031008.html
resources:
  - title: "Envoy: arch overview, health checking"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/upstream/health_checking.rst
    kind: docs
    note: "Active checks, outlier detection and how Envoy combines them, in its own words."
  - title: "Apache httpd: mod_proxy_hcheck"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy_hcheck.html
    kind: reference
    note: "Active checks in open-source Apache since 2.4.21, with the methods and intervals it takes."
---

The last lesson's recommendations rested on a handful of factors. This lesson takes them one at a time, with the evidence from earlier modules, so you can apply them to your own case: the job, the platform, the team, the money and the risk.

The order matters. A feature you cannot do without rules products out at once. Among what is left, operations and skills usually decide, because they are paid for every day. Security and vendors are the long-term costs. Speed comes last, for reasons the next lesson measures.

## Features, and where they are open source

The question is rarely "does it have this?" but "does it have it in the edition I run, built in, or as a plugin?":

| Feature | nginx | NGINX Plus | Apache httpd | HAProxy | Caddy | Traefik | Envoy |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Active health checks | no, passive only | `health_check` | `mod_proxy_hcheck` | yes | yes | yes | yes |
| Change back ends without a reload | no | the API | balancer-manager | runtime API | admin API | providers | xDS |
| Sticky sessions by cookie | `sticky`, open source since 1.29.6 | yes | `stickysession` | `cookie` | `lb_policy cookie` | `sticky.cookie` | a hash policy on a cookie |
| ACME client | a separate module (2025) | the same | `mod_md` | experimental in 3.2 | built in, on by default | built in | none; certificates come from files or SDS |
| HTTP/3 to clients | yes | yes | no | yes | yes, on by default | yes | yes, "alpha" in its docs |
| Cache | on disk | on disk, with purge | `mod_cache` | small, in RAM | a plugin | none | a filter |
| TCP and UDP proxying | both | both | no | TCP; UDP in HAProxy Enterprise | a plugin (caddy-l4) | both | both |
| Static files | yes | yes | yes | no | yes | no | no |
| JWT checks | through `auth_request` or njs | `auth_jwt` | third-party modules | `jwt_verify` | plugins | `forwardAuth` to a service | `jwt_authn` |
| Scripting | njs | njs | `mod_lua` | Lua | Go modules, compiled in | plugins (Go, interpreted, or WebAssembly) | Lua, WebAssembly, external processing |
| Metrics | `stub_status`, seven numbers | a JSON API | `mod_status` | stats page, Prometheus | Prometheus | Prometheus, OpenTelemetry | Prometheus, stats |

Three things to read from it.

- **Open-source nginx's gaps are exactly NGINX Plus's features.** Active checks, an API that changes servers, `auth_jwt`, cache purging and detailed metrics are what F5 sells. Each has an open-source way, covered in its own module: a health script ([[health-failover-and-affinity]]), a reload, `auth_request` ([[access-control-and-auth]]), a cache key you can delete ([[caching-in-depth]]), and logs and the exporter ([[observability]]). Some Plus features have moved to open source over the years: `resolve` on upstream servers in 1.27.3, `sticky` and `drain` in 1.29.6, `least_time` in 1.31.0.
- **Angie and OpenResty change the line.** Open-source Angie has a status API, sticky sessions and its own ACME client; its active checks are Angie PRO's. OpenResty adds Lua, with which anything in the table can be written, at the price of maintaining the code ([[forks-and-relatives]]).
- **"A plugin" is a cost.** Caddy's plugins are compiled into the binary with `xcaddy`, so every upgrade is a build. nginx's third-party dynamic modules must be built for the exact nginx version ([[modules-and-building-from-source]]).

## Operations

How a product is run every day matters more than what it can do once.

| | nginx | Apache httpd | HAProxy | Caddy | Traefik | Envoy |
| --- | --- | --- | --- | --- | --- | --- |
| Configuration | files | files, and `.htaccess` per directory | one file | a Caddyfile adapted to JSON, or JSON through the API | a static file, and routes from providers | a bootstrap file, and the rest over xDS |
| Check a change | `nginx -t` | `apache2ctl configtest` | `haproxy -c` | `caddy validate` | the provider applies it; errors go to the log | `envoy --mode validate` |
| Apply it | `nginx -s reload`: new workers, old ones finish | graceful restart | a new worker under the master (`USR2`) | `caddy reload`, or one API call | at once, when the provider sees it | xDS, or a hot restart |
| Process model | worker processes, one event loop each | MPM: processes, threads or both | one process, threads | one process, goroutines | one process, goroutines | one process, worker threads |

**What decides here:** the platform. Files and a reload suit servers managed with Ansible or a Git repository and a pipeline ([[config-management-and-testing]]). Routes that follow containers suit Traefik's providers. Thousands of proxies driven from one place suit Envoy's control plane. An API you can call suits a platform that generates configuration. None is better in general; each is better where its model matches how the rest of the system changes.

**Observability:** every product logs requests and exposes metrics, but the defaults differ. Open-source nginx gives seven numbers without a module or an exporter; HAProxy's stats page and Envoy's admin interface show every back end and every counter. When a team needs to see per-back-end state without NGINX Plus, that alone can decide.

## Ecosystem and skills

- **Knowledge.** Most of what is written about web servers, from distribution documentation to forum answers and configuration generators, is about nginx and Apache httpd. That has a cost the feature tables do not show: an engineer with a problem at night finds an answer faster.
- **Tools.** nginx has a parser (crossplane), a static analyser (gixy), and roles and charts for every configuration tool ([[config-management-and-testing]]). Kubernetes has made the Gateway API the common language for its front doors, which narrows the gap there.
- **The team.** A team that knows nginx well runs it with fewer mistakes than a product with a better feature list that nobody knows. Changing product costs training, new runbooks, new monitoring and a period of surprises. It is worth it when a feature you need is missing or paid, or when the platform requires another product; it is rarely worth it for a few percent of speed.

## Security record

Every product has bugs; what matters is how many reach you, how fast fixes come, and how much of the code you expose.

- **nginx.** From 2024 to November 2026, nginx.org's [security advisories](https://nginx.org/en/security_advisories.html) list 35 entries: 7 from 2024, 2 from 2025 and 26 from 2026, and HTTP/3 has been the busiest area. Many need a module or feature that most servers never enable. [[hardening-nginx]] grouped them by what a server must use to be exposed. Fixes come in mainline and stable releases on the same day.
- **Forks follow late.** Each fork publishes its own advisories under its own version numbers. OpenResty 1.31.8.1 "incorporates 12 CVE fixes from Nginx 1.31.2 through 1.31.8" at once ([change log](https://openresty.org/en/changelog-1031008.html)), so its users waited months for some of them.
- **Memory-safe languages.** Caddy and Traefik are written in Go, which rules out buffer overflows and use-after-free bugs, the class behind most of nginx's serious advisories. They still have logic bugs, and a vulnerability in Go's standard library (its HTTP or TLS code) needs a new build of the product.
- **The surface you add.** IngressNightmare in 2025 was not a bug in nginx but in the controller around it, which let anyone who could reach its admission webhook run code ([[nginx-and-kubernetes]]). Every API, dashboard and plugin is surface: Traefik's dashboard, Caddy's admin API on port 2019 and HAProxy's runtime socket must never be reachable from outside.

The practical rule is the same for all of them: know where the product publishes advisories, subscribe, and be able to deploy a fixed version within days.

## Licences and vendors

| Product | Licence | Who is behind it | What is sold |
| --- | --- | --- | --- |
| nginx | 2-clause BSD | F5 | NGINX Plus, support, the NGINX One console |
| Angie | BSD | Angie Software | Angie PRO |
| OpenResty | 2-clause BSD | OpenResty Inc. | commercial products built on it |
| Apache httpd | Apache 2.0 | the Apache Software Foundation, with volunteer developers | nothing |
| HAProxy | GPL version 2 | HAProxy Technologies employs most of its core developers | HAProxy Enterprise and management products |
| Caddy | Apache 2.0 | "a project of ZeroSSL, an HID Global company", in its [README](https://github.com/caddyserver/caddy); its original author "operates Dyanim, LLC to maintain the project", funded by [sponsors](https://caddyserver.com/sponsor) at $25 to $11,900 a month | support contracts, through a partner the README names |
| Traefik | MIT | Traefik Labs | Traefik Hub, its API gateway and management product |
| Envoy | Apache 2.0 | a CNCF project, graduated in 2018, with maintainers from many companies | nothing itself; other companies sell gateways and meshes built on it |

What this means for a user:

- **All of them are free to run.** None of these licences asks anything of you for running the software as a service. HAProxy's GPL attaches conditions to distributing a modified HAProxy, not to running it.
- **Open core.** nginx, HAProxy and Traefik are each led by one company that sells a richer edition. That pays for the work, and it also means some features stay in the paid edition: active checks in nginx being the example this course keeps meeting.
- **One company's decisions reach you.** F5's decisions led to freenginx in 2024 and to NGINX Unit being archived in October 2025; the shortage of maintainers retired ingress-nginx in 2026 ([[forks-and-relatives]], [[nginx-and-kubernetes]]). A foundation project (Apache httpd, Envoy) has no paid edition to protect, and depends on volunteers and member companies instead.
- **Support.** If the organisation needs a contract, each has one on offer: from F5, HAProxy Technologies, Traefik Labs, Angie Software, Caddy's partner, or the companies around Envoy.

## A feature that decides, on the node

The most common deciding feature is the first row of the table. Start two back ends and put nginx in front of them:

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

```sh runnable
sudo tee /etc/nginx/conf.d/pair.conf > /dev/null <<'EOF'
upstream pair {
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}

server {
    listen 80;
    server_name www.example.test;

    location / {
        proxy_pass http://pair;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for i in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '%header{x-app} ' http://www.example.test/; done; echo
app1 app2 app1 app2
```
<!-- capture: the four answers alternate between app1 and app2 -->

`-w '%header{x-app} '` prints the response's `X-App` header, which says which back end answered. Now make `app2` report itself sick. Its `/health` answers 503, as an application does when it has lost its database, while everything else still answers:

```console runnable
$ nlab sick app2
app2: /health answers 503

$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8082/health; for i in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '%header{x-app} ' http://www.example.test/; done; echo
503
app1 app2 app1 app2
```
<!-- capture: 503 from app2's /health, and the four answers still alternate -->

nginx still sends `app2` half the requests. It never asks `/health`: open-source nginx judges a server only by the requests it proxies, and these succeed. A real application in this state would answer with errors or stale data, and half the users would get them.

The ways out, from the table: NGINX Plus's `health_check uri=/health`; Angie PRO's `upstream_probe`; an open-source health script that marks the server `down` and reloads ([[health-failover-and-affinity]]); or a product with active checks in its open-source edition. The task builds the last one with Caddy: its `reverse_proxy` asks each back end's `health_uri` every `health_interval`, and an answer other than `health_status` (2xx by default) takes the back end out until it passes again.

```mistakes
- **Comparing products by feature lists alone.** Check the edition: a feature in NGINX Plus, Angie PRO or HAProxy Enterprise is not in the open-source server you run.
- **Treating "there is a plugin" as "it has it".** A plugin is a build step on every upgrade and code someone else maintains.
- **Choosing by licence fear.** None of these licences restricts running the software; read what the licence attaches conditions to.
- **Leaving an admin API on the network.** Caddy's admin endpoint, Traefik's dashboard and HAProxy's runtime socket control the server; keep them on localhost or a socket.
- **Assuming a fork has a fix because nginx has it.** Read the fork's own advisories and versions.
```

## Practice

```quiz
id: wd-plus-gap
question: "Which feature is NGINX Plus only in the nginx world, but in the open-source editions of HAProxy, Caddy, Traefik and Envoy?"
options:
  - "Weighted round robin"
  - text: "Active health checks"
    correct: true
  - "TLS termination"
  - "HTTP/2 to clients"
explain: "Open-source nginx and Angie check passively; NGINX Plus has health_check and Angie PRO upstream_probe."
```

```quiz
id: wd-gpl
question: "A company runs an unmodified HAProxy in front of its own web service. What does HAProxy's GPL require of it?"
options:
  - "Publishing the web service's source code"
  - "Buying HAProxy Enterprise"
  - text: "Nothing in particular: the GPL's conditions attach to distributing HAProxy, especially a modified one"
    correct: true
  - "Showing a notice on every response"
explain: "Running GPL software as a service is not distribution."
```

```quiz
id: wd-go
question: "Caddy and Traefik are written in Go. What does that change about their security? Choose all that apply."
options:
  - text: "Buffer overflows and use-after-free bugs, the class behind most of nginx's serious advisories, are ruled out"
    correct: true
  - text: "A vulnerability in Go's standard library needs a new build of the product"
    correct: true
  - "They cannot have security bugs"
  - "They need no updates"
explain: "Memory safety removes one class of bugs, not logic bugs, and the standard library is part of the binary."
```

```quiz
id: wd-foundation
question: "Which of these products is led by a foundation and has no paid edition of its own? Choose all that apply."
options:
  - text: "Apache httpd"
    correct: true
  - text: "Envoy"
    correct: true
  - "Traefik"
  - "HAProxy"
explain: "Apache httpd is an Apache Software Foundation project and Envoy a graduated CNCF project. Traefik Labs sells Traefik Hub; HAProxy Technologies sells HAProxy Enterprise."
```

```quiz
id: wd-sick
question: "app2's /health answers 503 but `/` still answers 200. What does open-source nginx do with requests for `/`?"
options:
  - "Sends them all to app1 after the first 503"
  - text: "Keeps sending app2 its share: it never asks /health, and the requests it proxies succeed"
    correct: true
  - "Retries each request on app1 after app2's answer"
  - "Refuses to reload until app2 is well"
explain: "Passive checks count failed requests; a back end that answers 200 to real requests is healthy as far as nginx knows."
```

```quiz
id: wd-change
question: "Your team knows nginx well and needs one thing it lacks: back ends taken out by an active check. Which choices keep most of what the team knows? Choose all that apply."
options:
  - text: "NGINX Plus, with health_check"
    correct: true
  - text: "A health script that marks servers down and reloads open-source nginx"
    correct: true
  - "Rewriting the whole configuration for Envoy"
  - "Waiting for a reload to notice"
explain: "Both keep nginx. Putting HAProxy in front for the balancing alone is the third common answer."
```

```task
id: wd-caddy-checks
title: Active checks in Caddy
goal: |
  `app1` and `app2` run on 127.0.0.1:8081 and 8082 (the setup started them, both well). Write `/home/learner/lab/Caddyfile` and start Caddy with it, so that on port **8380**:

  - requests are proxied to `app1` and `app2` in turn;
  - Caddy asks each back end's `/health` itself, **every second**, so that a back end whose `/health` answers 503 gets no requests after a few seconds, and gets them again once it is well.

  The checks make `app2` sick and well again.
hints:
  - "A site address `:8380` is plain HTTP on that port, with no automatic HTTPS."
  - "`reverse_proxy 127.0.0.1:8081 127.0.0.1:8082 { ... }` with `lb_policy round_robin`, `health_uri /health` and `health_interval 1s`, one per line."
  - "Start it with `nlab start caddy ~/lab/Caddyfile`, and try `nlab sick app2` and `nlab well app2` yourself."
setup: |
  nlab backends 2 > /dev/null
  nlab well app1 > /dev/null
  nlab well app2 > /dev/null
checks:
  - name: Caddy proxies port 8380 to both back ends
    run: |
      for n in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://127.0.0.1:8380/ 2>&1; done | sort -u | xargs
    expect: app1 app2
    within: 30
  - name: A sick back end is taken out, and comes back when it is well
    run: |
      seen() { for n in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://127.0.0.1:8380/ 2>/dev/null; done | sort -u | xargs; }
      nlab sick app2 > /dev/null 2>&1
      i=0; until [ "$(seen)" = "app1" ] || [ $i -ge 10 ]; do i=$((i+1)); sleep 1; done
      sick=$(seen)
      nlab well app2 > /dev/null 2>&1
      i=0; until [ "$(seen)" = "app1 app2" ] || [ $i -ge 10 ]; do i=$((i+1)); sleep 1; done
      echo "while app2 is sick: ${sick:-nothing}; once it is well: $(seen)"
    expect: "while app2 is sick: app1; once it is well: app1 app2"
    within: 60
solution: |
  tee ~/lab/Caddyfile > /dev/null <<'EOF'
  :8380 {
      reverse_proxy 127.0.0.1:8081 127.0.0.1:8082 {
          lb_policy round_robin
          health_uri /health
          health_interval 1s
      }
  }
  EOF
  nlab start caddy ~/lab/Caddyfile
```
