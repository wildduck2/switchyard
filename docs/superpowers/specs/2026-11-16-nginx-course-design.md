# nginx course: design

**Status:** approved 2026-11-16 (the user took my picks: nginx about 80%, a comparison thread, writers in parallel)
**Kind:** a new Switchyard course, `courses/nginx`, on branch `feat/nginx-course` (worktree `.claude/worktrees/nginx-course`)
**Research notes:** `courses/nginx/.outline/research-core.md`, `research-ecosystem.md`, `research-compared.md`
(untracked; three crawls of nginx.org and the best outside sources, every fact with its URL)

## Intent and why

The user asked for an nginx course at the level of the Kafka and Redis courses: beginner to expert, built on the
official documentation end to end and the best sources a crawl finds. Like the Kafka course, it also teaches the
alternatives all along (Apache httpd, HAProxy, Caddy, Traefik, Envoy, the forks, the CDNs and cloud load
balancers), so a learner knows what nginx is good at, where something else fits better, and why. About 80% is nginx.

Someone who finishes it can serve sites, run nginx as a reverse proxy, load balancer, cache and TLS terminator in
front of real applications, secure and rate-limit it, script it with njs, build modules, tune, observe, upgrade and
debug it in production, and choose between nginx and the alternatives for a given job, with reasons.

How it gets made (the user's call): many writing agents in parallel, each writing only its own module folder in one
shared worktree, while the lead alone owns `course.yaml`, the add-ons, the kit and web changes, and every commit. The
Arch agent captures every output and validates every task later, on its own machine.

## Goals

- Cover 100% of the nginx documentation at nginx.org/en/docs/: every module reference page (core, http, stream,
  mail), every guide and how-to, the njs pages, and every directive in the directive index. `courses/nginx/coverage.md`
  maps each page and each directive to the lesson that owns it (or says why not); the plan is not done while one is
  unmapped. NGINX Plus-only modules and directives are named as such where they appear, with the open-source way to
  get the same result.
- Teach nginx as it is now: mainline 1.31 from nginx.org's own packages, HTTP/2 and HTTP/3, the 1.29.7 proxy
  defaults (HTTP/1.1 and upstream keepalive on), `resolve`, `sticky` and `least_time` in open-source upstreams,
  predicate locations and the json module (1.31.5), the tunnel module (1.31.0), the ACME module, the OpenTelemetry
  module, njs 1.0 on QuickJS. Every feature newer than 1.26 names the version that added it.
- **The comparison thread.** Every module from Part 2 on ends its last lesson with `## How others do it`: the same job
  in Apache httpd, HAProxy, Caddy, Traefik, Envoy and the managed services, as relevant, with a short table and a
  "when you would pick it" line, from each project's own docs. Part 8 runs the alternatives hands-on beside nginx,
  the same scenario on each.
- The house standard: every command, field and output line explained with real captured output; every task
  verified in a node; every module an exam (about 20 theory questions and 3 practical tasks); checks that assert
  invariants and wait for readiness.

## Non-goals

- Not NGINX Plus hands-on (it needs a subscription). Its features are explained where open-source nginx lacks them.
- Not a Kubernetes cluster in the lab. The Kubernetes module teaches ingress-nginx's retirement, F5's NGINX Ingress
  Controller and NGINX Gateway Fabric, and the Gateway API from their manifests and docs.
- Not NGINX Unit (archived 2025-10-08), nginx for Windows, Adobe HDS or HLS (Plus), or the Plus-only modules beyond
  saying what they do.
- Not PHP, Python or Node application development: the lab's back ends are small ready-made programs.
- Not Pingora hands-on: it is a Rust library, not a server; the forks module explains what it is for.
- Not a repeat of the Linux course's `web-servers-and-proxies` module: Part 1 goes faster and further and says where
  that module covered the basics.

## Anti-goals

- Copy-paste configs from blog posts. Every directive is shown doing what it does on the lab's node.
- Benchmarks taken at face value. Vendor benchmarks are named as vendor sources; the course measures what it claims
  and says what its own measurement cannot show (one 2-CPU node, loopback).
- Flaky grading: reloads, caches, rate limits and failover are timing-sensitive; checks wait for state.
- Freezing the user's Mac (see Resource limits).

## Decisions (my calls)

- **Version: nginx 1.31.8 mainline** (2026-10-21) from nginx.org's mainline apt repository, pinned to the exact
  package version, on Ubuntu 26.04 ("resolute", amd64 and arm64 both packaged). Reason: nginx.org's docs describe
  mainline, so covering them needs it; nginx itself recommends mainline; the pin keeps captures reproducible.
  Stable 1.30.6 and Ubuntu's 1.28.3 ("legacy") are explained in the install lessons, with what each lacks.
- **Module packages** from the same repository, pinned: `nginx-module-njs` (njs 1.0, QuickJS), `nginx-module-otel`,
  `nginx-module-acme`, `nginx-module-image-filter`, `nginx-module-xslt`, `nginx-module-geoip`. The packages carry
  `nginx-debug` for the debug-log lessons.
- **The `nginx` add-on** (Linux profile): nginx and the modules above, nginx.org's layout (`/etc/nginx/nginx.conf`,
  `/etc/nginx/conf.d/`, `/usr/share/nginx/html`, `/var/log/nginx`, `/var/cache/nginx`, user `nginx`); curl, openssl,
  jq, h2load (`nghttp2-client`), wrk, hey, `apache2-utils` (htpasswd, ab), `testssl.sh`,
  `prometheus-nginx-exporter`, Pebble and pebble-challtestsrv (checksummed release binaries), gixy-ng (pinned, in a
  venv), crossplane (pinned, in a venv); the lab back end `labapp` and the helper `nlab`. nginx starts from a
  `start.d` hook (the node has no systemd). The install keeps a copy of `/etc/nginx` and the web root; the reset
  stops everything `nlab` started, stops nginx by its pid file (never `pkill -f`, never `pgrep -x nginx`: a script
  named after the daemon matches its own name), restores the copies, and empties the logs and the cache.
- **Conflict guard:** `nginx` refuses to install while `linux-services` is on (which installs Ubuntu's `nginx`,
  `apache2` and `haproxy` packages and their configuration), and `linux-services` refuses while `nginx` is on, with
  a message naming the add-on to turn off, as `kafka-cdc` and `sql` do.
- **Lab names:** `/etc/hosts` maps `example.test`, `www.example.test`, `api.example.test`, `static.example.test`,
  `shop.example.test` and `admin.example.test` to 127.0.0.1 (`.test` is reserved by RFC 6761). The install makes a lab
  CA in `/etc/nlab/ca` and adds it to the system trust store, so curl trusts lab certificates without `-k`.
- **The back end `labapp`** (one Python 3 program, standard library only), started by `nlab` on chosen ports, answers
  JSON naming itself and echoing the request, and has endpoints to be slow, fail with a status, stream (chunked and
  SSE), echo WebSocket frames, set Cache-Control and cookies, return N bytes, accept uploads, and report health from a
  flag `nlab sick|well` flips. So load balancing, failover, buffering, caching and timeouts are all visible.
- **`nlab`** (all commands wait until ready and print one line):
  `nlab backends [N]` (app1..appN on 127.0.0.1:8081..), `nlab kill|revive appK`, `nlab sick|well appK`,
  `nlab auth` (an auth_request service on 127.0.0.1:9001), `nlab tcp` (TCP echo servers on 9101..9103),
  `nlab udp` (UDP echo on 9201), `nlab acme` (Pebble on 14000 and its DNS on 8053, answering for `*.example.test`),
  `nlab cert NAME...` (a lab-CA certificate into `~/lab/certs`), `nlab client-cert NAME`, `nlab grpc` and `nlab php`
  (with `nginx-apps`), `nlab start|stop PRODUCT` (with `nginx-compare`), `nlab status`, `nlab stop`.
- **The `nginx-apps` add-on** (Part 3's gRPC and FastCGI modules, the capstone): PHP-FPM on a Unix socket, uWSGI with
  its Python plugin, and a gRPC hello service (python3-grpcio).
- **The `nginx-compare` add-on** (Part 8): Apache httpd 2.4.66 (Ubuntu), HAProxy 3.2 LTS (Ubuntu), Caddy 2.11.9,
  Traefik 3.7.19, Envoy 1.40.2 (release binaries with checksums), Angie (its apt repository). None starts by default;
  `nlab start PRODUCT` runs it in the foreground under the helper on its own port. It also refuses `linux-services`.
- **Ports:** nginx 80 and 443 (tcp and udp), back ends 8081-8089, auth 9001, stream echo 9101-9103 and 9201, Pebble
  14000, gRPC 50051, uWSGI 3031, comparison servers 8180 (Apache), 8280 (HAProxy), 8380 (Caddy), 8480 (Traefik),
  8580 (Envoy), 8680 (Angie). Lessons that need a second nginx run it with `nginx -p ~/lab/X -c nginx.conf` on 8xxx.
- **Who edits what:** lessons configure the system nginx in `/etc/nginx/conf.d/*.conf` with `sudo tee`, test with
  `sudo nginx -t`, and reload with `sudo nginx -s reload`; nothing opens an editor.
- **Containers module:** the existing `docker` add-on and the official `nginx` image. Docker Hub's anonymous pull limit
  applies; the module pulls two images at most.
- **Where the course stands:** `status: draft` until the Arch agent's whole-course verify is green.

## Resource limits (from the user)

The Mac is slow and shared, its Docker VM has about 2 GB, and the user works on other things at the same time. So:

- Writing agents run at most 3 at once and only read and write files: no Docker, git, package managers or bun.
- The lead runs no captures on this course; the Arch agent captures and validates on its own machine.
- nginx and every comparison server are small; no lesson needs more than the default 2 GB node.

## The module map

46 modules in 9 parts, about 220 lessons (4 to 6 each). The writers fix the lesson lists; the plan holds the
module order.

**Part 1 - Foundations**
1. what-nginx-is: the C10K problem, the event-driven design (master, workers, cache manager and loader), open
   source and NGINX Plus, F5, the forks, the first comparison map (Apache's process model, HAProxy, Caddy, Envoy)
2. installing-and-running: nginx.org's packages and Ubuntu's, mainline, stable and legacy, `nginx -v -V -t -T`,
   command-line switches, the files on disk, signals and `-s`, running without systemd, the pid file
3. the-configuration-language: directives, blocks and contexts, `include`, measurement units, hashes, inheritance
   and the array-directive trap, regex captures, reading `nginx -T`
4. serving-static-content: root and alias, index, random_index, try_files, autoindex, MIME types and charset,
   error_page, sendfile, open_file_cache, ETag and conditional requests, expires, empty_gif
5. servers-and-locations: listen and default_server, server_name matching (exact, wildcard, regex), how nginx
   processes a request, location modifiers and their order, nested and named locations, predicate locations (1.31.5)
6. rewrites-and-redirects: return, rewrite and its flags, regex captures, internal redirects, `if` and its pitfalls,
   map instead of if, converting Apache rules

**Part 2 - HTTP in depth**
7. variables-and-maps: the variable index, set, map, geo, split_clients, the json module (1.31.5), userid, browser,
   lazy evaluation
8. logging: access_log and log_format, escape=json, buffering and conditional logging, error_log levels, syslog,
   reopening logs, the debug log
9. connections-and-limits: keepalive and keepalive_min_timeout, timeouts, client body and header buffers,
   max_headers (1.29.8), the 4xx codes nginx sends (400, 408, 413, 414, 431, 494, 499), lingering close, multipath
10. headers-and-cors: add_header, always and add_header_inherit (1.29.3), security headers, CORS and preflight,
    server_tokens, hiding upstream headers, trailers
11. compression-and-response-filters: gzip, gzip_static, gunzip, sub_filter, addition, SSI, charset, range requests,
    image_filter, xslt, mp4 and flv
12. http2-and-http3: ALPN and `http2 on`, server push's removal, HTTP/3 over QUIC, `listen ... quic reuseport`, Alt-Svc,
    retry, 0-RTT, early hints (1.29.0)

**Part 3 - Reverse proxy and load balancing**
13. reverse-proxy-basics: proxy_pass and the URI rule, Host and X-Forwarded-*, realip, proxy_redirect, the 1.29.7
    defaults (HTTP/1.1, keepalive), the 1.31.4 Host and :authority change
14. buffering-timeouts-and-errors: proxy buffering and temp files, request buffering, client_body_early_read, the
    timeouts, 502 and 504 and their causes, proxy_next_upstream, intercepting errors
15. upstreams-and-load-balancing: round robin and weights, least_conn, least_time (1.31.0), ip_hash, hash and
    consistent hashing, random two, backup and down, keepalive pools, zone, resolve and resolver (1.27.3)
16. health-failover-and-affinity: passive health checks (max_fails, fail_timeout), retries and their limits, sticky,
    route and drain (1.29.6), what Plus's active checks add and the open-source ways round it
17. websockets-and-streaming: Upgrade and Connection, SSE and X-Accel-Buffering, long polling, mirror, the tunnel
    module and CONNECT forward proxying (1.31.0)
18. grpc-and-http2-backends: grpc_pass, proxy_http_version 2 (1.29.4), TLS to gRPC back ends, errors, timeouts and
    health
19. fastcgi-uwsgi-and-scgi: PHP-FPM, fastcgi_params and SCRIPT_FILENAME, the try_files security rule, uwsgi_pass,
    scgi_pass, memcached_pass, X-Accel-Redirect, WebDAV

**Part 4 - Caching**
20. proxy-caching: proxy_cache_path, keys, valid and Cache-Control, bypass and no_cache, $upstream_cache_status, cache
    lock, use_stale and background updates, microcaching
21. caching-in-depth: the cache manager and loader, Vary and cookies, slice for large files, fastcgi, uwsgi and scgi
    caches, invalidation without Plus's purge, a CDN in front

**Part 5 - TLS and security**
22. tls-in-nginx: certificates and keys, protocols and ciphers (TLSv1 and 1.1 off since 1.27.3), groups and
    post-quantum hybrids, session cache and tickets, SNI and several certificates, ssl_reject_handshake, certificate
    caching (1.27.4), certificate compression, testing with openssl and testssl.sh
23. certificates-and-acme: a lab CA, Pebble, nginx's ACME module (http-01 and tls-alpn-01, no wildcards), certbot
    and acme.sh, renewal, Let's Encrypt's changes (OCSP off in 2025, shorter lifetimes, no client-auth certificates)
24. mutual-tls-and-upstream-tls: client certificates, ssl_verify_client, the $ssl_client_* variables, proxy_ssl_verify
    and mTLS to back ends, verifying back ends by IP (1.31.7), OCSP for client certificates, ECH (1.29.4)
25. access-control-and-auth: allow and deny, satisfy, auth_basic and htpasswd, auth_delay, auth_request to an auth
    service, secure_link, referer, what Plus's JWT and OIDC add
26. rate-and-connection-limits: limit_req (burst, nodelay, delay, dry run, status), limit_conn, limit_rate and
    limit_rate_after, keys and zones, proving each with a load tool
27. hardening-nginx: least privilege, the alias traversal and other classic misconfigurations, request smuggling
    defences, gixy, the CVE history (2024-2026) and patching, a WAF (ModSecurity v3 with the Core Rule Set, Coraza)

**Part 6 - Beyond HTTP**
28. stream-tcp-and-udp: how nginx processes a TCP/UDP session, TCP and UDP proxying and balancing, ssl_preread and
    SNI routing, PROXY protocol v1 and v2, TLS termination for TCP, pass and virtual servers (1.25.5), the mail proxy
29. njs-scripting: `js_engine qjs`, js_import, js_content, js_set, filters, fetch, shared dictionaries, njs in stream,
    the njs CLI, testing njs code
30. modules-and-building-from-source: static and dynamic modules, load_module, `nginx -V`, building from source with
    configure, --with-compat, a third-party dynamic module, the development guide's module anatomy

**Part 7 - Operations**
31. performance-tuning: connection processing methods, worker_processes and worker_connections, rlimit, reuseport,
    accept_mutex, sendfile and thread pools, buffers, upstream keepalive, measuring with h2load and wrk honestly
32. observability: stub_status, metrics from logs, prometheus-nginx-exporter, the OpenTelemetry module, request and
    upstream timing variables
33. reloads-and-upgrades: what a reload does, graceful shutdown and worker_shutdown_timeout, binary upgrade with USR2
    and WINCH, rolling back, QUIC and quic_bpf
34. troubleshooting: reading the error log, the debug log and nginx-debug, 502, 504, 499 and 413 in practice, strace
    and ss, `nginx -T`, a catalogue of misconfigurations, DTrace and perf at a glance
35. config-management-and-testing: layout (conf.d, snippets, includes), templates with envsubst, crossplane, linting,
    HTTP tests in CI, nginxconfig.io read critically
36. nginx-in-containers: the official image and its variants, templates, the unprivileged image, a read-only root,
    logs to stdout, PID 1 and signals (the `docker` add-on)
37. nginx-and-kubernetes: ingress-nginx's retirement (announced 2025-11-11, archived 2026-03-24), F5's NGINX Ingress
    Controller, the Gateway API and NGINX Gateway Fabric, ingress2gateway, the other Gateway API implementations

**Part 8 - nginx and the alternatives** (the `nginx-compare` add-on)
38. apache-httpd-compared: MPMs, .htaccess, modules, the same site and proxy on both
39. haproxy-compared: threads, health checks, stick tables, the runtime API, the same balancer on both
40. caddy-compared: automatic HTTPS, the Caddyfile and the JSON API, the same front door on both
41. traefik-compared: providers and dynamic configuration, middlewares, the same routes on both
42. envoy-compared: listeners, clusters, xDS, retries and circuit breaking, the same proxy on both
43. forks-and-relatives: Angie (hands-on), freenginx, OpenResty and Lua, Tengine, Pingora, NGINX Unit's end
44. cdns-and-cloud-load-balancers: Cloudflare, CloudFront, AWS ALB and NLB, Google Cloud Load Balancing, Azure Front
    Door and Application Gateway, what each replaces nginx for and what it cannot do
45. choosing-a-web-server-or-proxy: the decision by job, with the course's own measurements and usage-share data

**Part 9 - Capstone**
46. capstone: a production front door: TLS by ACME, HTTP/3, static and API routes, load balancing with failover,
    caching, rate limits, logs and metrics, a zero-downtime upgrade, then a failure drill

## Coverage

`courses/nginx/coverage.md` has three tables: every docs page under nginx.org/en/docs/ (module pages, guides,
how-tos, njs pages), every directive in nginx.org/en/docs/dirindex.html, and every product the course compares with
nginx and the lessons that name it. Each row names its owning lesson as `module/lesson`, or `out of scope: reason`
(Windows, Plus-only). `courses/nginx/tools/coverage.ts` (adapted from the Kafka course's) checks a module's lessons
mention what they own and lints its tasks (unbounded waits, checks that sleep, typed solutions that would hang).

## Constraints from the house rules

- One commit per module, by the lead, listing paths explicitly; no Claude attribution; never stage
  `*.sync-conflict-*` or other sessions' files; never bare `git stash`.
- The compiler refuses unknown keys. Quiz options take `text`, `correct`, `why`; tasks take `id`, `title`, `goal`,
  `hints`, `checks`, `solution`, `setup`, `folder`, `node`, `optional`; `within` only on a check. One quiz per
  ```` ```quiz ```` block. Every block is closed, the last task too; never add a stray extra fence.
- Checks need no internet, compare stdout only, assert invariants, wait for readiness with a bound, never sleep a
  fixed time, and print what they saw on give-up. Typed solutions never open an editor or pager, never `export`,
  never wait at a prompt, never put `!` in a typed heredoc, never end with `exit`, never run anything that does not
  return.
- Setup, check and reset scripts run as `sh -c TEXT` (dash): a `pkill -f`/`pgrep -f` pattern must not match its own
  script text (start servers through a variable, or bracket the pattern), and a script named after a daemon matches
  `pgrep -x` of that daemon.
- Every lesson starts from a reset node: nginx running with the add-on's default configuration and an empty `~/lab`,
  so each lesson writes the files it needs.
- No 172.x addresses (192.0.2.x and the `.test` names in examples). They/them for people.

## Findings (research, 2026-11-16)

- nginx.org: mainline 1.31.8 (2026-10-21), stable 1.30.6 (2026-10-14), legacy 1.28. Ubuntu 26.04's archive ships
  1.28.3 and njs 0.9.4. nginx.org packages Ubuntu 26.04 for amd64 and arm64 with module packages geoip, image-filter,
  njs, perl, xslt, otel (1.25.3) and acme (1.29.1). Its layout has `conf.d` only, no `sites-enabled`.
- Moved from Plus to open source: upstream `resolve` and `resolver` (1.27.3), `sticky`, `route`, `drain` (1.29.6),
  `least_time` (1.31.0). Still Plus: active health checks, the API, key-value store, JWT, OIDC, cache purge,
  `slow_start`, `queue`, `ntlm`, sticky `learn ... sync`.
- Defaults changed: TLSv1 and TLSv1.1 off (1.27.3); upstream keepalive on, `proxy_http_version` 1.1, no Connection
  header sent (1.29.7); HTTP/2 and HTTP/3 requests with connection-specific headers rejected (1.31.0).
- Mainline-only (not in 1.30): the tunnel module (1.31.0), the control API, predicate locations and the json module
  (1.31.5), MMDB in geoip (1.31.7). The control API's docs page returned 404: the writer of module 33 checks it.
- njs 1.0.0 (2026-06-23) deprecated its own engine; teach `js_engine qjs`.
- The ACME module (`nginx-module-acme` 0.4.x, Rust, Apache-2.0): http-01 and tls-alpn-01, ARI and profiles, no DNS-01
  and no wildcards. Angie's built-in ACME has DNS-01 and wildcards.
- ingress-nginx: retirement announced 2025-11-11, repository archived 2026-03-24; F5's controller and NGINX Gateway
  Fabric are unaffected; ingress2gateway 1.0 shipped 2026-03-20.
- Let's Encrypt switched its OCSP responders off on 2025-08-06 and stopped issuing client-auth certificates in 2026;
  the mTLS labs use the lab CA.
- In Ubuntu 26.04's archive: apache2 2.4.66, haproxy 3.2.25 LTS, wrk, hey, h2load, acme.sh, certbot 4.0.0,
  prometheus-nginx-exporter 1.5.1, libmodsecurity 3.0.14 with CRS 3.3 (end of life). Not in it: oha, wrk2, k6, gixy.
  Caddy 2.11.9, Traefik 3.7.19 and Envoy 1.40.2 come as release binaries with checksums (Envoy's apt repo is
  unmaintained; its binary on 26.04's glibc is to be confirmed by the first capture).
- W3Techs (2026-11-16): Cloudflare 34.5%, nginx 29.8%, Apache 20.5%.
- About 25 nginx CVEs in 2026, many in HTTP/3, regex in rewrite and map, and OCSP.

## Left to the builder

- Exact lesson lists per module (the writers), within the module scopes above.
- Exact package pins (the add-on author, from the repository index at build time) and `labapp`'s endpoint names.
- Whether `nginx-compare` needs splitting if its install is slow (the Arch agent's first build decides).
