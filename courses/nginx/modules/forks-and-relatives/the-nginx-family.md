---
id: the-nginx-family
title: "The nginx family today"
summary: "nginx's BSD licence lets anyone take the code, and several projects have: F5's own nginx and its commercial NGINX Plus, freenginx from a core developer who left F5, Angie from former nginx developers, OpenResty with Lua and the gateways built on it, Alibaba's Tengine. Learn what each adds, who makes it, how it follows nginx.org's releases and why their version numbers cannot be compared, what happened to NGINX Unit and what NGINX One manages. Then meet the two members installed in the lab, nginx 1.31.8 and Angie 1.12.4, and tell them apart by binary, build and Server header."
minutes: 35
objectives:
  - "Say what F5's open-source nginx and NGINX Plus offer today, and what NGINX One and the archived NGINX Unit are"
  - "Explain why freenginx split off in February 2024, how it releases, and why freenginx 1.31.5 is not nginx 1.31.5"
  - "Say what Angie and Angie PRO add, who makes them and which nginx release Angie 1.12 carries"
  - "Describe OpenResty, and Kong Gateway and Apache APISIX built with Lua inside nginx"
  - "Place Tengine, and read a fork's version as its own number with an nginx base"
  - "Tell nginx and Angie apart in the lab by binary, variables, Server header and error page, and hide the versions on both with server_tokens"
sources:
  - title: "nginx: server_tokens"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#server_tokens
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
  - title: "F5 NGINX One documentation"
    url: https://docs.nginx.com/nginx-one/
  - title: "NGINX Unit on GitHub (archived)"
    url: https://github.com/nginx/unit
  - title: "freenginx.org"
    url: https://freenginx.org/en/
  - title: "freenginx: download"
    url: https://freenginx.org/en/download.html
  - title: "announcing freenginx.org (nginx-devel, 14 February 2024)"
    url: https://mailman.nginx.org/pipermail/nginx-devel/2024-February/YIFSHIYSKDFBYZ2QRA3WF6SRPGIBDBKI.html
  - title: "Angie"
    url: https://en.angie.software/
  - title: "Angie documentation"
    url: https://en.angie.software/angie/docs/
  - title: "Angie: server_tokens and the core variables"
    url: https://en.angie.software/angie/docs/configuration/modules/http/
  - title: "OpenResty"
    url: https://openresty.org/en/
  - title: "OpenResty: changes for 1.31.8.1"
    url: https://openresty.org/en/changelog-1031008.html
  - title: "OpenResty: Linux packages"
    url: https://openresty.org/en/linux-packages.html
  - title: "Kong: custom plugin reference"
    url: https://developer.konghq.com/custom-plugins/reference/
  - title: "Apache APISIX on GitHub"
    url: https://github.com/apache/apisix
  - title: "Tengine on GitHub"
    url: https://github.com/alibaba/tengine
  - title: "Tengine releases"
    url: https://github.com/alibaba/tengine/releases
resources:
  - title: "W3Techs: usage of web servers"
    url: https://w3techs.com/technologies/overview/web_server
    kind: reference
    note: "Market shares by the Server header, updated daily; read them as a rough picture, not a census."
  - title: "Apache APISIX architecture"
    url: https://apisix.apache.org/docs/apisix/architecture-design/apisix/
    kind: docs
    note: "How APISIX sits on nginx and ngx_lua, with etcd for its configuration."
---

## A family, because of the licence

Everything this course has taught ran on one product: nginx from nginx.org, version 1.31.8. [[what-nginx-is]] told its history, from Igor Sysoev's first release to F5, and listed what NGINX Plus adds and which Plus features have since moved to open source. This module is about the other branches of the family.

They exist because of the licence. nginx is under the 2-clause BSD licence: anyone may take the code, change it, rename it and sell it, as long as the copyright notice and the licence text go with it. Several groups have done exactly that, for different reasons: to add what F5 keeps for its paid product, to keep developing nginx outside a company, or to turn nginx into a platform for code. This lesson goes through them one at a time, each with what it adds, who makes it, its licence and how it follows nginx.org's releases. The next four lessons run the most complete fork, Angie, beside nginx in the lab, and the last one looks at the relatives outside the family and at choosing.

## F5's nginx and NGINX Plus

**nginx** itself, the open-source project, is developed by F5 on [GitHub](https://github.com/nginx/nginx) and released on nginx.org: mainline 1.31.8 and stable 1.30 in November 2026. Its [CHANGES](https://nginx.org/en/CHANGES) file is the record of every feature and fix, and since 1.27 the open-source side has grown fast: `resolve` on upstream servers, `sticky` sessions, `least_time`, HTTP/2 to back ends, an ACME module.

**NGINX Plus** is F5's commercial build of the same code with modules F5 does not publish. [[what-nginx-is]] has the full table. In short, Plus is what you buy when you want, on top of open source:

- **Active health checks** (`health_check`), which test servers on their own instead of waiting for client requests to fail ([[health-failover-and-affinity]]).
- **The REST API** (`api`): JSON statistics for every server zone, cache and upstream peer, and changes to upstream servers without a reload.
- **Shared state between instances** (`zone_sync`), a key-value store (`keyval`), `slow_start` and `queue` in upstreams.
- **Authentication** with JSON Web Tokens (`auth_jwt`) and OpenID Connect.
- **Support** from F5, and a licence that every Plus instance checks and reports, since 1.27.2 (Plus R33).

Two more F5 products carry the name, and neither is a fork:

- **NGINX One** is a management service. In F5's words, "F5 NGINX One Console makes it easy to manage NGINX instances across locations and environments" ([docs](https://docs.nginx.com/nginx-one/)): an agent on each machine (NGINX Agent) reports the instance to a console that keeps configuration in sync across groups of instances, flags known vulnerabilities (CVEs) in the versions you run and watches certificates for expiry. NGINX Instance Manager is the same idea run on your own servers. Nothing in this course needs them; they matter when you run dozens of nginx instances.
- **NGINX Unit** was a different program: an application server that served static files and ran application code in eight languages, configured through a JSON API instead of nginx's configuration language. It is over. Its repository says "This repository was archived by the owner on Oct 8, 2025. It is now read-only.", and the README warns: "There will likely be no further development at this repo, and security vulnerabilities may be unaddressed." ([github.com/nginx/unit](https://github.com/nginx/unit)). If you find Unit in production, plan to move the applications to their own servers behind nginx ([[fastcgi-uwsgi-and-scgi]] has the usual ways).

## freenginx

**freenginx** is the fork of Maxim Dounin, one of nginx's longest-serving core developers, who announced it on the nginx-devel list on 14 February 2024 ([announcement](https://mailman.nginx.org/pipermail/nginx-devel/2024-February/YIFSHIYSKDFBYZ2QRA3WF6SRPGIBDBKI.html)). The trigger was a dispute over two bugs in nginx's HTTP/3 code, which was experimental at the time: the developers meant to fix them as normal bugs, F5's management decided to publish security advisories, and Dounin wrote that management "decided that they know better how to run open source projects" and that they were "no longer able to control which changes are made in nginx within F5". The new project's stated goal is to "keep nginx development free from arbitrary corporate actions", "run by developers, and not corporate entities".

What it is today ([freenginx.org](https://freenginx.org/en/)):

- **A separate line of development.** The first release, freenginx 1.25.4 on 20 February 2024, had one visible change: "now the 'freenginx' name is used in responses". Since then it has its own changes, its own fixes and its own security advisories. In late October 2026 the mainline is **1.31.5** (27 October) and the stable branch 1.30.2.
- **Its own numbers.** freenginx kept nginx's numbering scheme, odd minor for mainline and even for stable, but the counters run separately. **freenginx 1.31.5 is not nginx 1.31.5**: they share the code up to February 2024 and differ after it. Never take an nginx advisory's "fixed in 1.31.x" to mean a freenginx 1.31.x has the fix, or the other way round; read that project's own page.
- **Source, not packages.** The [download page](https://freenginx.org/en/download.html) offers source tarballs and Windows builds; there are no Linux packages from the project, so you build it yourself, the way [[modules-and-building-from-source]] builds nginx. The code lives in a Mercurial repository at freenginx.org, with a mirror on GitHub.
- **The same licence**, a 2-clause BSD-like licence, and nginx's configuration language unchanged.

freenginx is for people who want nginx as its long-time developers make it, outside any company, and who are ready to build and patch their own binaries.

## Angie

**Angie** is a fork made in 2022 by a company, Web Server LLC (Angie Software), whose site says it was "conceived by ex-devs from the original team" ([en.angie.software](https://en.angie.software/)). It is BSD-licensed, configured in nginx's language, and calls itself a drop-in replacement: an nginx configuration should run on it unchanged. Its business is a commercial edition, **Angie PRO**, with support.

How it follows nginx.org: Angie merges nginx's releases into its own, a few times a year. Angie **1.12.4** and Angie PRO 1.12.4 were released on 16 October 2026, and the release notes say: "Includes most capabilities of nginx 1.31.2" ([docs](https://en.angie.software/angie/docs/)). So in November 2026 Angie trails nginx's mainline by six releases, and its own version number, 1.12, says nothing about nginx's.

What open-source Angie adds to nginx, the parts the next lessons run:

- **A JSON status API** (`api`) with server zones, caches, limits, upstream peers and their health, and **Prometheus output** of the same tree, where open-source nginx has the seven numbers of `stub_status` and NGINX Plus has its `api`.
- **More in upstreams**: `slow_start` and readable peer states, `sticky` sessions with `drain` (nginx open source has both since 1.29.6), response-time balancing, and upstream servers filled from Docker or Podman containers.
- **An ACME client built in**, with HTTP, TLS-ALPN and DNS challenges and so wildcard certificates.
- **HTTP/3 to back ends** as well as to clients, packaged modules for njs, Perl, XSLT, image filtering and WebAssembly, and a small web console, Console Light, that reads the API.

Angie PRO adds active health probes (`upstream_probe`), changing the configuration through the API without a reload, request queues, a custom Server header and support. Those are, almost one for one, what NGINX Plus sells; Angie's line between free and paid is drawn lower.

Angie publishes packages for the common distributions, Ubuntu 26.04 among them, from its own repository. The lab's `nginx-compare` add-on installed one: `angie` 1.12.4, nothing else.

## OpenResty, and what is built on it

**OpenResty** is not quite a fork. It calls itself "an open-source web platform that integrates an enhanced Nginx core with LuaJIT" ([openresty.org](https://openresty.org/en/)): nginx's core with patches, LuaJIT (a fast Lua compiler), the `lua-nginx-module` that lets Lua code run in nginx's request phases, and a set of `lua-resty-*` libraries for talking to Redis, MySQL, PostgreSQL and HTTP services from inside a request, all released as one bundle by OpenResty Inc. under the 2-clause BSD licence.

A taste of what that means, as configuration (the lab has no OpenResty to run it):

```nginx
location /hello {
    default_type text/plain;
    content_by_lua_block {
        ngx.say("hello from ", ngx.var.host)
    }
}
```

- **`content_by_lua_block { ... }`** runs Lua code as the location's content handler: the code writes the response.
- **`ngx.say(...)`** writes its arguments and a newline to the response body; **`ngx.var.host`** reads the nginx variable `$host`.

There are blocks for nearly every phase, `access_by_lua_block`, `balancer_by_lua_block` to pick an upstream server in code, `ssl_certificate_by_lua_block` to choose or fetch a certificate during the handshake, and more; [[njs-scripting]] compares them with njs, and that comparison is not repeated here.

OpenResty's version is nginx's with a fourth number. **1.31.8.1**, released on 26 October 2026, "upgraded from nginx 1.31.1 to 1.31.8" and "incorporates 12 CVE fixes from Nginx 1.31.2 through 1.31.8" ([changes](https://openresty.org/en/changelog-1031008.html)). Read that sentence again: for the months between, an OpenResty user ran an nginx core without those twelve fixes. That is the price of a bundle that moves when its maintainers move. Its [packages](https://openresty.org/en/linux-packages.html) cover Ubuntu up to 24.04 at the time of writing; Ubuntu 26.04 is not on the list yet.

Two well-known API gateways are Lua applications running inside nginx this way:

- **Kong Gateway**: Kong's plugin reference describes it as a Lua application that loads and runs Lua modules, its plugins, inside nginx through the lua-nginx-module ([Kong docs](https://developer.konghq.com/custom-plugins/reference/)). Apache-2.0 licence.
- **Apache APISIX**: "built on top of NGINX and etcd" ([README](https://github.com/apache/apisix)), on nginx and ngx_lua with LuaJIT, keeping its routes in etcd so they change without reloads. Apache-2.0 licence.

So is the Ingress controller that [[nginx-and-kubernetes]] retired: ingress-nginx kept its back-end lists in Lua so that pod changes needed no reload. When someone says their gateway "runs on nginx", it is often OpenResty under the hood, with OpenResty's release timing.

## Tengine

**Tengine** is Alibaba's nginx, from its Taobao shopping site, open source since 2011 under the BSD-2-Clause licence and described as "100% compatible with nginx" ([GitHub](https://github.com/alibaba/tengine)). It added, years before nginx had them, active upstream health checks (its `ngx_http_upstream_check_module`, open source), dynamic modules and more; it now carries HTTP/3 through Alibaba's xquic library.

Its releases have slowed. The latest stable, 3.1.0, is from 27 October 2023; **3.2.0-rc5**, a release candidate on nginx 1.31.5, came on 4 September 2026 as "the first release since 3.1.0" ([releases](https://github.com/alibaba/tengine/releases)). W3Techs counts it on about 0.1% of websites. You meet Tengine on existing Chinese deployments; a new project would not start on it.

## Reading the family's version numbers

Each project counts on its own, and some carry nginx's number inside theirs:

| Project | Maker | Licence | Release in November 2026 | nginx base | How it follows nginx.org |
| --- | --- | --- | --- | --- | --- |
| **nginx** | F5 | 2-clause BSD | 1.31.8 mainline, 1.30 stable | itself | |
| **NGINX Plus** | F5 | commercial | numbered releases (R33, R34 ...) | an nginx mainline | built from it, with closed modules |
| **freenginx** | Maxim Dounin and contributors | 2-clause BSD-like | 1.31.5 mainline, 1.30.2 stable | split in February 2024 | not at all: its own development |
| **Angie** | Angie Software | BSD | 1.12.4 (PRO 1.12.4) | nginx 1.31.2 | merges nginx releases a few times a year |
| **OpenResty** | OpenResty Inc. | 2-clause BSD | 1.31.8.1 | nginx 1.31.8 | rebases its bundle on nginx releases, irregularly |
| **Tengine** | Alibaba | BSD-2-Clause | 3.1.0 stable, 3.2.0-rc5 | nginx 1.31.5 for 3.2.0 | rarely |

The rule this table teaches: a version number is only meaningful inside its own project. When an advisory names nginx versions, a fork's user has to find out from the fork which of its releases has the fix ([[hardening-nginx]] is about following advisories).

## Two of them in the lab

The lab has two members of the family installed: nginx 1.31.8 from nginx.org, running on ports 80 and 443 as always, and Angie 1.12.4 from Angie's repository, installed by the `nginx-compare` add-on and not running until you start it.

```console runnable
$ nginx -v; angie -v
nginx version: nginx/1.31.8
Angie version: Angie/1.12.4

$ ls -l /usr/sbin/nginx /usr/sbin/angie
-rwxr-xr-x 1 root root 1658248 Oct 21 15:32 /usr/sbin/angie
-rwxr-xr-x 1 root root 1612480 Oct 21 12:05 /usr/sbin/nginx

$ dpkg-query -W -f '${Package} ${Version}\n' nginx angie
angie 1.12.4-1~resolute
nginx 1.31.8-1~resolute
```
<!-- capture: both version lines; two separate binaries (sizes and dates vary); the package versions, Angie's from its own repository with the resolute suffix -->

- **`nginx -v`** and **`angie -v`** print the version and exit; both print to standard error, as nginx always has. Angie names itself: `Angie version: Angie/1.12.4`.
- **Two binaries**, `/usr/sbin/nginx` and `/usr/sbin/angie`. Angie never replaces the `nginx` command, so both can be installed at once; the next lesson reads its other paths.
- **`dpkg-query -W -f FORMAT`** shows installed packages in a format of your own: `${Package}` and `${Version}`. Both versions end in `-1~resolute`, the packaging revision and the Ubuntu 26.04 codename; the add-on holds Angie at this version as the lab holds nginx.

Angie is configured exactly like nginx. A first configuration, written to `~/lab/angie/hello.conf`, with one server on Angie's lab port 8680:

```sh runnable
mkdir -p ~/lab/angie
cat > ~/lab/angie/hello.conf <<'EOF'
worker_processes 1;
error_log /var/log/angie/error.log notice;

events {
    worker_connections 64;
}

http {
    server {
        listen 8680;

        location / {
            default_type text/plain;
            return 200 "Angie $angie_version, built on nginx $nginx_version\n";
        }

        location /missing/ {
            return 404;
        }
    }
}
EOF
```

- **`worker_processes 1;`**, **`events`**, **`http`**, **`server`**, **`listen`**, **`location`**, **`default_type`** and **`return`** mean what they mean in nginx. A configuration file of this size reads the same on both; nothing here is Angie's own except one variable.
- **`error_log /var/log/angie/error.log notice;`**: Angie's log folder, which the add-on gave to the learner, because the lab runs Angie as the learner, not as root.
- **`$angie_version`** is Angie's own variable, "the Angie version"; **`$nginx_version`**, the variable nginx has too, here gives the nginx version Angie is built on.
- **`location /missing/ { return 404; }`** gives an error page to look at.

`nlab start angie FILE` runs Angie in the background with that configuration as the learner, and returns once it listens on 8680:

```console runnable
$ nlab start angie ~/lab/angie/hello.conf
angie runs /home/learner/lab/angie/hello.conf, listening on 8680

$ curl -sS -m 10 http://127.0.0.1:8680/
Angie 1.12.4, built on nginx 1.31.2
```
<!-- capture: nlab's line, then the two versions from the variables; the nginx base is the one Angie's notes name -->

The two variables tell the story of the table above: Angie 1.12.4, carrying nginx 1.31.2.

### The Server header and the error page

Both servers sign their responses, in the `Server` header and at the bottom of their error pages:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%header{server}\n' http://127.0.0.1/; curl -sS -m 10 -o /dev/null -w '%header{server}\n' http://127.0.0.1:8680/
nginx/1.31.8
Angie/1.12.4

$ curl -sS -m 10 http://127.0.0.1/no-such-page | grep center; curl -sS -m 10 http://127.0.0.1:8680/missing/ | grep center
<center><h1>404 Not Found</h1></center>
<hr><center>nginx/1.31.8</center>
<center><h1>404 Not Found</h1></center>
<hr><center>Angie/1.12.4</center>
```
<!-- capture: Server is nginx/1.31.8 on port 80 and Angie/1.12.4 on 8680; each 404 page is signed with its product and version -->

- **`-w '%header{server}\n'`** makes curl print one response header after the transfer, here `Server`; `-o /dev/null` throws the body away.
- **The 404 pages** are the same built-in page, signed differently. The default server on port 80 is the stock `default.conf`, which has no `/no-such-page`.

A version in every answer helps an attacker pick an exploit. [`server_tokens`](https://nginx.org/en/docs/http/ngx_http_core_module.html#server_tokens) controls it on both, with the same syntax and default, `server_tokens on;`, in `http`, `server` or `location`:

| Value | nginx | Angie |
| --- | --- | --- |
| `on` (default) | `nginx/1.31.8` | `Angie/1.12.4` |
| `off` | `nginx` | `Angie` |
| `build` | the version and the build name set at `configure` | the same |
| a string, with variables | NGINX Plus only: "as part of our commercial subscription, starting from version 1.9.13", replaces the whole value, and an empty string drops the header | Angie PRO only, the same idea |

So neither open-source product can stop saying its own name: `off` hides the version, not the product. Where that matters, a proxy in front can drop the header, or a third-party module such as headers-more can change it ([[modules-and-building-from-source]] builds that one).

The same signals as nginx reload Angie. `angie -s reload -c FILE` reads the configuration, finds the master's process ID in `/run/angie.pid` (Angie's default, which the add-on gave to the learner) and sends it the reload signal; like `nginx -s reload`, it returns at once, so poll for the change:

```console runnable
$ sed -i 's|^http {$|http {\n    server_tokens off;|' ~/lab/angie/hello.conf
$ angie -t -c ~/lab/angie/hello.conf && angie -s reload -c ~/lab/angie/hello.conf
angie: the configuration file /home/learner/lab/angie/hello.conf syntax is ok
angie: configuration file /home/learner/lab/angie/hello.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%header{server}' http://127.0.0.1:8680/)" = Angie ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%header{server}\n' http://127.0.0.1:8680/
Angie
```
<!-- capture: the test passes as for nginx, with angie: in front; after the reload Server is Angie with no version -->

- **`sed -i 's|^http {$|http {\n    server_tokens off;|'`** puts a line after `http {`; GNU sed turns `\n` in the replacement into a newline.
- **`angie -t -c FILE`** tests the file named by `-c`, as `nginx -t` does; the messages are nginx's, with `angie:` in front.
- **The loop** asks for the Server header every quarter second, up to ten seconds, until it is just `Angie`.

```mistakes
- **Comparing version numbers across the family.** freenginx 1.31.5, Angie 1.12.4 and OpenResty 1.31.8.1 are three different codebases; only OpenResty's number contains nginx's.
- **Taking an nginx advisory's fixed versions for a fork's.** Each fork merges or writes fixes on its own schedule; read its own advisories.
- **Assuming a gateway "on nginx" follows nginx.org.** Kong and APISIX run on OpenResty's core, which can be months behind.
- **Expecting `server_tokens off` to hide the product.** It hides the version; changing the name is NGINX Plus or Angie PRO, or a module.
- **Starting new work on NGINX Unit.** It was archived in October 2025, with no promise of security fixes.
```

## Practice

```quiz
id: fam-freenginx-version
question: "An nginx advisory says a bug is fixed in nginx 1.31.5. You run freenginx 1.31.5. What do you know?"
options:
  - "You are safe: the version is the same"
  - text: "Nothing yet: freenginx numbers its own releases, and you have to read freenginx's own advisories"
    correct: true
  - "You are affected, because freenginx never takes nginx's fixes"
  - "freenginx cannot reach 1.31.5; the number must be wrong"
explain: "freenginx split off in February 2024 and keeps nginx's numbering scheme with its own counter, so the same number names different code."
```

```quiz
id: fam-angie-base
question: "Which nginx does Angie 1.12.4 carry, by its release notes?"
options:
  - "nginx 1.12.4"
  - "nginx 1.31.8, the current mainline"
  - text: "Most capabilities of nginx 1.31.2"
    correct: true
  - "None: Angie was written from scratch"
explain: "Angie merges nginx releases a few times a year; `$nginx_version` shows the base. Its own number, 1.12, says nothing about nginx's."
```

```quiz
id: fam-openresty
question: "What is OpenResty?"
options:
  - text: "nginx's core with LuaJIT, lua-nginx-module and Lua libraries, released as one bundle whose version is nginx's plus a fourth number"
    correct: true
  - "A fork of nginx rewritten in Lua"
  - "An nginx module you load into nginx.org's packages with load_module"
  - "F5's scripting product, replacing njs"
explain: "1.31.8.1 carries nginx 1.31.8. Kong Gateway and Apache APISIX are Lua applications on this kind of nginx."
```

```quiz
id: fam-unit
question: "What is the state of NGINX Unit?"
options:
  - "It became part of NGINX Plus"
  - "It was merged into nginx 1.30"
  - text: "Its repository was archived on 8 October 2025, and its README warns that vulnerabilities may be unaddressed"
    correct: true
  - "It is maintained by Angie Software"
explain: "Unit was a separate application server. Applications on it should move to their own servers behind nginx."
```

```quiz
id: fam-tokens
question: "With `server_tokens off;`, what Server header does open-source Angie send?"
options:
  - "None"
  - text: "`Angie`"
    correct: true
  - "`nginx`, for compatibility"
  - "`Angie/1.12.4`"
explain: "`off` hides the version only. Setting the header to a string of your own is Angie PRO only, as it is NGINX Plus only in nginx."
```

```task
id: fam-hide-versions
title: Hide the versions on both servers
goal: |
  Angie runs from `~/lab/angie/hello.conf` on port 8680, as in the lesson, and nginx runs with its stock configuration on port 80. Both put their version in the `Server` header and on their error pages.

  Make both stop showing their versions, everywhere: nginx's answers on port 80 must carry `Server: nginx` and error pages signed `nginx`, and Angie's answers on 8680 `Server: Angie` and error pages signed `Angie`. For nginx, put the directive in a new file `/etc/nginx/conf.d/tokens.conf`; for Angie, in `~/lab/angie/hello.conf`. Angie must keep answering `/` with 200.
hints:
  - "`server_tokens off;` alone in a file in `/etc/nginx/conf.d/` applies to the whole `http` block, because nginx.conf includes conf.d inside it."
  - "For Angie, add `server_tokens off;` inside `http { }` of hello.conf, then `angie -t -c ~/lab/angie/hello.conf && angie -s reload -c ~/lab/angie/hello.conf`."
setup: |
  sudo rm -f /etc/nginx/conf.d/tokens.conf
  sudo nginx -s reload
  mkdir -p /home/learner/lab/angie
  cat > /home/learner/lab/angie/hello.conf <<'EOF'
  worker_processes 1;
  error_log /var/log/angie/error.log notice;

  events {
      worker_connections 64;
  }

  http {
      server {
          listen 8680;

          location / {
              default_type text/plain;
              return 200 "Angie $angie_version, built on nginx $nginx_version\n";
          }

          location /missing/ {
              return 404;
          }
      }
  }
  EOF
  nlab start angie /home/learner/lab/angie/hello.conf > /dev/null
checks:
  - name: nginx sends Server nginx, without a version
    run: curl -sS -m 10 -o /dev/null -w '%header{server}\n' http://127.0.0.1/ 2>&1
    expect: nginx
    within: 30
  - name: nginx's error pages are signed nginx
    run: curl -sS -m 10 http://127.0.0.1/no-such-page 2>&1 | grep -o '<hr><center>[^<]*</center>' | head -n 1
    expect: "<hr><center>nginx</center>"
    within: 30
  - name: Angie sends Server Angie, without a version
    run: curl -sS -m 10 -o /dev/null -w '%header{server}\n' http://127.0.0.1:8680/ 2>&1
    expect: Angie
    within: 30
  - name: Angie's error pages are signed Angie
    run: curl -sS -m 10 http://127.0.0.1:8680/missing/ 2>&1 | grep -o '<hr><center>[^<]*</center>' | head -n 1
    expect: "<hr><center>Angie</center>"
    within: 30
  - name: Angie still answers / with 200
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8680/ 2>&1
    expect: "200"
solution: |
  echo 'server_tokens off;' | sudo tee /etc/nginx/conf.d/tokens.conf > /dev/null
  sudo nginx -t && sudo nginx -s reload
  sed -i 's|^http {$|http {\n    server_tokens off;|' ~/lab/angie/hello.conf
  angie -t -c ~/lab/angie/hello.conf && angie -s reload -c ~/lab/angie/hello.conf
```
