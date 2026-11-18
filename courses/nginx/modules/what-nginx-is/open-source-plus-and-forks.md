---
id: open-source-plus-and-forks
title: Open source, NGINX Plus and the forks
summary: "Who makes nginx and in what forms: the open-source project under the 2-clause BSD licence, Nginx, Inc. and its commercial NGINX Plus, F5 since 2019, the move to GitHub, and the forks and relatives (freenginx, Angie, OpenResty, Tengine) with NGINX Unit's end. Read the mainline and stable branches off the version number, tell a Plus-only directive from one that moved to open source, and prove it on the node with nginx -t."
minutes: 30
objectives:
  - Tell the story of nginx's ownership, from Igor Sysoev's project to F5, and the licence it has kept
  - Read a version number as mainline or stable, and say which the lab runs
  - Name what NGINX Plus adds, the open-source way to get each, and the features that moved from Plus to open source
  - Name the forks and relatives of nginx and what each is for
  - Recognise a Plus-only or unloaded directive from the error `nginx -t` gives
sources:
  - title: "nginx.org: Commercial support and F5"
    url: https://nginx.org/en/enterprise.html
  - title: "Celebrating 20 Years of NGINX"
    url: https://blog.nginx.org/blog/celebrating-20-years-of-nginx
  - title: "F5 acquires NGINX (press release, 11 March 2019)"
    url: https://www.f5.com/company/news/press-releases/f5-acquires-nginx-to-bridge-netops-devops
  - title: "NGINX Open Source moves to GitHub"
    url: https://blog.nginx.org/blog/nginx-open-source-moves-to-github
  - title: "nginx: download (mainline, stable and legacy)"
    url: https://nginx.org/en/download.html
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
  - title: "nginx: ngx_http_upstream_module"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
  - title: "nginx: ngx_http_upstream_hc_module (commercial)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_hc_module.html
  - title: "nginx: ngx_http_oidc_module (commercial)"
    url: https://nginx.org/en/docs/http/ngx_http_oidc_module.html
  - title: "nginx: CHANGES-1.30"
    url: https://nginx.org/en/CHANGES-1.30
  - title: "nginx: ngx_mgmt_module (NGINX Plus licensing)"
    url: https://nginx.org/en/docs/ngx_mgmt_module.html
  - title: "nginx FAQ: licence and copyright in a proprietary distribution"
    url: https://nginx.org/en/docs/faq/license_copyright.html
  - title: "nginx: Linux packages, dynamic modules"
    url: https://nginx.org/en/linux_packages.html
  - title: "F5 NGINX Plus"
    url: https://www.f5.com/products/nginx/nginx-plus
  - title: "freenginx"
    url: https://freenginx.org/en/
  - title: "Angie"
    url: https://en.angie.software/
  - title: "Angie documentation"
    url: https://en.angie.software/angie/docs/
  - title: "OpenResty"
    url: https://openresty.org/en/
  - title: "OpenResty on GitHub"
    url: https://github.com/openresty/openresty
  - title: "Tengine"
    url: https://github.com/alibaba/tengine
  - title: "NGINX Unit (archived)"
    url: https://github.com/nginx/unit
  - title: "Wikipedia: Nginx (history)"
    url: https://en.wikipedia.org/wiki/Nginx
resources:
  - title: "announcing freenginx.org (nginx-devel, 14 February 2024)"
    url: https://mailman.nginx.org/pipermail/nginx-devel/2024-February/YIFSHIYSKDFBYZ2QRA3WF6SRPGIBDBKI.html
    kind: article
    note: "Maxim Dounin's own words on why he left and forked."
  - title: "nginx on GitHub"
    url: https://github.com/nginx/nginx
    kind: docs
    note: "Where issues, pull requests and discussions have lived since September 2024."
---

## One project, several owners

| When | What |
| --- | --- |
| 2002 | Igor Sysoev writes the first lines of nginx, to solve the C10K problem; it soon serves Rambler, a Russian search engine and portal |
| 4 October 2004 | First public release, under the 2-clause BSD licence |
| 12 April 2011 | nginx 1.0.0 |
| July 2011 | Sysoev and Maxim Konovalov found **Nginx, Inc.**, with its first office in Moscow |
| August 2013 | **NGINX Plus**, the company's first commercial product |
| 2015 | HTTP/2 (September 22), and njs, nginx's own JavaScript, announced |
| 2017 | NGINX Unit, an application server |
| March to May 2019 | **F5** announces it will buy Nginx, Inc. for about $670 million, and completes the purchase in May |
| December 2019 | Moscow police raid the office over a copyright claim by Rambler, which "asserts that it owns all rights to the code" |
| 18 January 2022 | F5 announces that Sysoev is leaving Nginx, Inc. and F5 |
| Late 2022 | **Angie**, a fork by former nginx developers |
| 23 May 2023 | HTTP/3 in nginx 1.25.0 |
| 14 February 2024 | **freenginx**, a fork by Maxim Dounin, a long-time core developer |
| 6 September 2024 | Development moves from Mercurial to **GitHub** |
| 8 October 2025 | NGINX Unit's repository is archived |
| 2026 | 1.30 becomes the stable branch (14 April); mainline 1.31.8 on 21 October |

Sources: [20 years of NGINX](https://blog.nginx.org/blog/celebrating-20-years-of-nginx), [F5's press release](https://www.f5.com/company/news/press-releases/f5-acquires-nginx-to-bridge-netops-devops), [the GitHub move](https://blog.nginx.org/blog/nginx-open-source-moves-to-github), [CHANGES](https://nginx.org/en/CHANGES), and [Wikipedia](https://en.wikipedia.org/wiki/Nginx) for the company's founding, the raid and the departures.

Today "F5, Inc. is the primary maintainer, sponsor, and steward of NGINX", "NGINX® is a registered trademark of F5, Inc.", and commercial support comes as "Open Source Subscription Bundles" from F5 ([nginx.org](https://nginx.org/en/enterprise.html)). The code is still the 2-clause BSD licence: anyone may use, change, ship and sell it, which is also what makes the forks possible. The licence asks only that the copyright notice and the licence text go with the code. nginx's [licence FAQ](https://nginx.org/en/docs/faq/license_copyright.html) gives the line to add to a proprietary product that ships nginx, "This product contains software provided by Nginx, Inc. and its contributors.", followed by the BSD licence text, and suggests the acknowledgements of zlib, PCRE and OpenSSL too when the build includes them. Since 2024 [github.com/nginx/nginx](https://github.com/nginx/nginx) is "the NGINX Open Source project's official repository": issues, pull requests, and discussions in place of the old mailing lists and forum.

## Mainline and stable

nginx.org publishes two branches at once ([download](https://nginx.org/en/download.html)):

| Branch | Version now | What goes in it |
| --- | --- | --- |
| **Mainline** | 1.31.8, an **odd** second number | New features, and every fix |
| **Stable** | 1.30.6, an **even** second number | Fixes only, mostly security; once a year the mainline's features become the next stable |
| **Legacy** | 1.28.3, 1.26.3 and older | Earlier stable branches, no longer updated |

```console runnable
$ nginx -v
nginx version: nginx/1.31.8
```

`nginx -v` prints to standard error; the lab runs **mainline**. nginx's documentation describes mainline, and the features this course teaches that are newer than the 1.30 stable branch, such as the tunnel module (1.31.0) or `least_time` in open source (1.31.0), say so where they appear. Ubuntu 26.04's own `nginx` package is 1.28.3, a legacy branch. [[installing-and-running]] goes through the packages, `nginx -V` and the choice between them.

## What NGINX Plus adds

NGINX Plus is F5's commercial build: the open-source code plus modules it does not publish. nginx.org documents those modules too, each with one line: "This module is available as part of our commercial subscription" ([ngx_http_upstream_hc_module](https://nginx.org/en/docs/http/ngx_http_upstream_hc_module.html)). F5 sells it with "active health checks, failover, and state synchronization", "API-driven configuration enables dynamic traffic updates without reloads" and "real-time monitoring with 200+ metrics" ([F5](https://www.f5.com/products/nginx/nginx-plus)). What that means in directives, and how open-source nginx gets close:

| Plus-only | What it does | In open source | Where |
| --- | --- | --- | --- |
| `health_check` (ngx_http_upstream_hc_module) | Probes back ends on a timer, with or without traffic | Passive checks: `max_fails` and `fail_timeout` take a failing server out on real requests | [[health-failover-and-affinity]] |
| `api` (ngx_http_api_module) | Status in JSON, and changes to upstream servers without a reload | `stub_status`, logs and an exporter for metrics; a reload for changes | [[observability]], [[reloads-and-upgrades]] |
| `keyval` | A key-value store in shared memory, set over the API | `map`, or njs with a shared dictionary | [[variables-and-maps]], [[njs-scripting]] |
| `auth_jwt`, `oidc` (1.27.4) | Checks JSON Web Tokens; acts as an OpenID Connect client | `auth_request` to an auth service, or njs | [[access-control-and-auth]] |
| `proxy_cache_purge` | Removes cached items on request | Short lifetimes and cache bypass, or delete files by key | [[caching-in-depth]] |
| `slow_start` | Ramps a recovered server's weight up gradually | Weights by hand | [[upstreams-and-load-balancing]] |

### Licensing NGINX Plus: ngx_mgmt_module

Since 1.27.2, NGINX Plus R33, every Plus instance must check its licence and report its usage to F5: the [`ngx_mgmt_module`](https://nginx.org/en/docs/ngx_mgmt_module.html) "enables NGINX Plus license verification and usage reporting. This is mandatory for each NGINX Plus instance". Its directives live in a `mgmt { ... }` block in the `main` context, and none of them exists in open-source nginx, which checks no licence at all. You will meet them in a Plus configuration; this course names them and never runs them:

| Directive | Default | What it sets |
| --- | --- | --- |
| `mgmt { ... }` | none | The block, in `main`, that holds the others |
| `license_token file;` | `license.jwt`, in `/etc/nginx/` on Linux | The JWT licence file F5 issues (1.27.2) |
| `license_pending_token file \| off;` | none | Whether a renewed token from F5's licensing endpoint is applied at once, saved for later, or discarded (1.31.3) |
| `enforce_initial_report on \| off;` | `on` | The 180-day grace period for sending the first usage report (1.27.2) |
| `usage_report [endpoint=address] [interval=time];` | `endpoint=product.connect.nginx.com interval=1h` | Where usage reports go, F5 or an NGINX Instance Manager, and how often; before 1.27.2 the defaults were `nginx-mgmt.local` and `30m` |
| `state_path path;` | `/var/lib/nginx/state` on Linux | Where the `nginx-mgmt-*` state files are kept (1.27.2) |
| `resolver address ...;` | the system resolver | The name servers used to find the reporting endpoint |
| `proxy host:port;` | none | An HTTP CONNECT proxy to send the report through (1.27.4) |
| `proxy_username string;`, `proxy_password string;` | none | Credentials for that proxy; the password is sent unencrypted by default (1.27.4) |
| `ssl_verify on \| off;` | `on` (it was `off` before 1.27.2) | Whether the endpoint's certificate is verified |
| `ssl_trusted_certificate file;` | the system CA bundle | The CA certificates the endpoint's certificate is verified against |
| `ssl_crl file;` | none | Revoked certificates, to check the endpoint's certificate against |

A Plus server with no direct route to F5's endpoint needs `proxy`, `resolver` or an NGINX Instance Manager to report through. An open-source server has nothing to report.

The boundary moves, and mostly towards open source. These were Plus-only and are now in every nginx ([upstream module](https://nginx.org/en/docs/http/ngx_http_upstream_module.html), [CHANGES](https://nginx.org/en/CHANGES), [packages](https://nginx.org/en/linux_packages.html)):

| Feature | Open source since |
| --- | --- |
| `resolve` on upstream servers, and `resolver` in `upstream`: follow a name's DNS changes without a reload | 1.27.3 |
| `sticky` session affinity, and the `route` and `drain` server parameters | 1.29.6 |
| `least_time`: send to the server with the lowest average response time | 1.31.0 |
| The OpenTelemetry module, as the `nginx-module-otel` package | 1.25.3 |
| The ACME module for automatic certificates, as `nginx-module-acme` | 1.29.1 |

## The forks and relatives

| Project | What it is | Who | Licence | Where in the course |
| --- | --- | --- | --- | --- |
| **freenginx** | "an effort to preserve free and open development of nginx". Dounin left after F5's management pushed a security advisory for a bug the developers meant to fix as a normal one, saying he was "no longer able to control which changes are made in nginx within F5" | Maxim Dounin | 2-clause BSD-like | [[forks-and-relatives]] |
| **Angie** | "created as a fork of nginx", "conceived by ex-devs from the original team", adding what nginx keeps for Plus or lacks: a JSON API with Prometheus export, a built-in ACME client with DNS validation and so wildcard certificates, upstreams updated from Docker labels without a reload. Angie PRO, its commercial edition, adds health probes and a configuration API | Angie Software | BSD | [[forks-and-relatives]], hands-on |
| **OpenResty** | "a full-fledged web platform that integrates our enhanced version of the Nginx core" with LuaJIT and Lua libraries; it calls itself not a fork but a platform using nginx as a component. Its version follows nginx's: 1.31.8.1 | OpenResty Inc. | 2-clause BSD | [[forks-and-relatives]] |
| **Tengine** | "a high-performance web server and reverse proxy, 100% compatible with nginx", from Taobao, open source "since December 2011" | Alibaba's Tengine team | BSD-2-Clause | [[forks-and-relatives]] |
| **NGINX Unit** | F5's application server, separate code. "This repository was archived by the owner on Oct 8, 2025", and its README warns "security vulnerabilities may be unaddressed" | F5, until 2025 | | Not taught |

Cloudflare's **Pingora** is often named with these; it is a Rust library for building a proxy, not a fork, and [[forks-and-relatives]] explains what it is for.

## What this binary knows

The packages install modules beside nginx, in `/usr/lib/nginx/modules`, and the stock configuration loads none of them:

```console runnable
$ ls -1 /usr/lib/nginx/modules
ngx_http_acme_module-debug.so
ngx_http_acme_module.so
ngx_http_geoip_module-debug.so
ngx_http_geoip_module.so
ngx_http_image_filter_module-debug.so
ngx_http_image_filter_module.so
ngx_http_js_module-debug.so
ngx_http_js_module.so
ngx_http_xslt_filter_module-debug.so
ngx_http_xslt_filter_module.so
ngx_otel_module-debug.so
ngx_otel_module.so
ngx_stream_geoip_module-debug.so
ngx_stream_geoip_module.so
ngx_stream_js_module-debug.so
ngx_stream_js_module.so
```
<!-- capture: the list of module files the lab's packages installed (acme, geoip, image-filter, js, otel, xslt, and whether each has a -debug variant) -->

`ls -1` lists one name per line. Each `.so` is a **dynamic module**; the `-debug` ones go with the `nginx-debug` binary. A `load_module` line at the top of `nginx.conf` loads one ([[modules-and-building-from-source]]).

`nginx -t` tells you what this build accepts. A directive no compiled-in or loaded module defines is an `unknown directive`, whether it is Plus-only or in a module that is not loaded. A probe, with `least_time`, Plus-only until 1.31.0, and `health_check`, still Plus-only:

```console runnable
$ sudo tee /etc/nginx/conf.d/probe.conf > /dev/null <<'EOF'
> upstream probe {
>     zone probe 64k;
>     least_time header;
>     server 127.0.0.1:8081;
>     server 127.0.0.1:8082;
> }
> EOF

$ sudo nginx -t
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ echo 'health_check;' | sudo tee /etc/nginx/conf.d/plus.conf > /dev/null; sudo nginx -t; echo "exit $?"
nginx: [emerg] unknown directive "health_check" in /etc/nginx/conf.d/plus.conf:1
nginx: configuration file /etc/nginx/nginx.conf test failed
exit 1

$ sudo rm /etc/nginx/conf.d/plus.conf /etc/nginx/conf.d/probe.conf; sudo nginx -t -q; echo "exit $?"
exit 0
```

- **`upstream probe { ... }`** names a group of back-end servers, in the `http` context; [[upstreams-and-load-balancing]] is about nothing else. **`zone probe 64k`** keeps the group's state in shared memory, so every worker sees the same numbers. **`server 127.0.0.1:8081`** is one member.
- **`least_time header`** sends each request to the server with the least average time to the response header, and was accepted: "Prior to version 1.31.0, this directive was available only as part of our commercial subscription."
- **`health_check`** stopped the test at **`[emerg]`**: this binary has no module that knows it. `nginx -t` exits **1**, and a reload would be refused.
- **`-q`** prints only errors, so a passing test prints nothing and exits 0.

The same `unknown directive` comes from a module that is installed but not loaded: `js_content` fails until `load_module modules/ngx_http_js_module.so;` loads njs. Before reaching for a directive, find its page on nginx.org and read the line under its syntax: a commercial-subscription note, or the module's own page saying it is "not built by default".

```mistakes
- **Taking a directive from a blog post about NGINX Plus.** `nginx -t` will refuse it; check the docs page for the commercial-subscription line.
- **Assuming an old Plus-only list is still right.** `resolve`, `sticky` and `least_time` are open source now; read the version notes.
- **Running a legacy branch for stability.** Legacy branches get no fixes; stable is the conservative choice, mainline the current one.
- **Building on NGINX Unit.** Its repository is archived and unmaintained.
```

## Practice

```quiz
id: op-branch
question: "Which of these is a mainline nginx release?"
options:
  - 1.30.6
  - text: 1.31.8
    correct: true
  - 1.28.3
  - 1.26.3
explain: An odd second number is mainline; even is stable, and older stable branches are legacy.
```

```quiz
id: op-mgmt
question: A configuration you inherited has a mgmt block with license_token and usage_report. What is it, and what happens on open-source nginx?
options:
  - text: NGINX Plus's licence check and usage reporting (ngx_mgmt_module); open-source nginx refuses it as an unknown directive and needs none of it
    correct: true
  - The OpenTelemetry module's exporter; it needs a load_module line
  - The ACME module's account settings
  - A third-party module from Angie
explain: Since 1.27.2 (Plus R33) every Plus instance must have it; open source checks no licence.
```

```quiz
id: op-unknown
question: 'nginx -t says: unknown directive "health_check". What is the likely cause on this open-source nginx?'
options:
  - A typo in the file
  - text: health_check belongs to NGINX Plus's ngx_http_upstream_hc_module, which open-source nginx does not have
    correct: true
  - health_check must be inside an upstream block
  - The module needs a load_module line from /usr/lib/nginx/modules
explain: Open source checks back ends passively, with max_fails and fail_timeout.
```

```quiz
id: op-moved
question: "Which of these were Plus-only and are now in open-source nginx?"
options:
  - text: sticky session affinity (1.29.6)
    correct: true
  - text: least_time (1.31.0)
    correct: true
  - Active health checks
  - The API module
explain: resolve on upstream servers (1.27.3) moved too; active checks and the API are still Plus-only.
```

```quiz
id: op-forks
question: Which project describes itself as a platform that integrates an enhanced nginx core with LuaJIT, rather than as a fork?
options:
  - freenginx
  - Angie
  - text: OpenResty
    correct: true
  - Tengine
explain: freenginx and Angie are forks of nginx; Tengine is Taobao's nginx-compatible server.
```

```task
id: op-sticky
title: A formerly Plus feature, and a Plus one
goal: |
  Two back ends run on 127.0.0.1:8081 and 8082. In `/etc/nginx/conf.d/sticky.conf`, put them in an upstream named `shop` with a 64k `zone` and `sticky cookie srv_id`, and a server for `shop.example.test` on port 80 that proxies every request to it (`proxy_pass http://shop;`). Reload, so that the answers set the `srv_id` cookie.

  Then show that `health_check` is not in this nginx: put it alone in `/etc/nginx/conf.d/plus.conf`, run `sudo nginx -t`, and save everything it prints (standard error included) in `~/lab/plus.txt`. Remove `plus.conf` again.
setup: |
  mkdir -p /home/learner/lab
  nlab backends 2
hints:
  - "`upstream shop { zone shop 64k; sticky cookie srv_id; server 127.0.0.1:8081; server 127.0.0.1:8082; }`"
  - "`server { listen 80; server_name shop.example.test; location / { proxy_pass http://shop; } }`"
  - "`sudo nginx -t 2>&1 | tee ~/lab/plus.txt`"
checks:
  - name: The answers set the srv_id cookie
    run: |
      curl -sS -m 10 -D - -o /dev/null http://shop.example.test/ | tr -d '\r' | grep -ci '^set-cookie: srv_id='
    expect: "1"
    within: 30
  - name: The answers come from the back ends
    run: curl -sS -m 10 -D - -o /dev/null http://shop.example.test/ | tr -d '\r' | grep -i '^x-app:' | cut -d' ' -f2 | sed 's/[0-9]*$//'
    expect: app
    within: 30
  - name: plus.txt has nginx's refusal of health_check
    run: grep -o 'unknown directive "health_check"' /home/learner/lab/plus.txt 2>&1 | head -n 1
    expect: 'unknown directive "health_check"'
  - name: plus.conf is gone and the configuration tests clean
    run: |
      [ -e /etc/nginx/conf.d/plus.conf ] && echo "plus.conf is still there" || sudo nginx -t 2>&1 | tail -n 1
    expect: "nginx: configuration file /etc/nginx/nginx.conf test is successful"
solution: |
  sudo tee /etc/nginx/conf.d/sticky.conf > /dev/null <<'EOF'
  upstream shop {
      zone shop 64k;
      sticky cookie srv_id;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
  }

  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_pass http://shop;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
  echo 'health_check;' | sudo tee /etc/nginx/conf.d/plus.conf > /dev/null
  sudo nginx -t 2>&1 | tee ~/lab/plus.txt
  sudo rm /etc/nginx/conf.d/plus.conf
```
