# Writing brief for nginx course modules

You write one module of the Switchyard nginx course. W = /Users/wildduck/Desktop/@duck/switchyard/.claude/worktrees/nginx-course.
Read, in this order:
1. The spec: W/docs/superpowers/specs/2026-11-16-nginx-course-design.md (your module's scope is its line in "The module map").
2. The research notes with URLs: W/courses/nginx/.outline/research-core.md, research-ecosystem.md, research-compared.md.
3. The authoring guide: W/docs/authoring.md.
4. A finished module from the Redis course as the model for depth, tone and format: W/courses/redis/modules/streams/
   (all files), and its outline entry in W/courses/redis/course.yaml (search "  - id: streams").
5. Your module's coverage checklist, W/courses/nginx/.helpers/owned/<your-module>.md: every docs page and directive
   it lists must be mentioned the way it says (a page by its full URL, a directive at the start of an inline code
   span), and every product it lists named. Then fetch and read those nginx.org pages: every directive you teach is
   checked against its page (syntax, default, context, the version that added it).

## Hard rules (the user's)
- Never run Docker, git, a package manager, bun, nginx or anything heavy. You only read files, fetch web pages and
  write files. The user's Mac is slow and shared.
- Write only inside `W/courses/nginx/modules/<your-module>/` and the one fragment file
  `W/courses/nginx/.outline/<your-module>.yaml`. Touch nothing else: other agents write the other modules at the
  same time.
- No Claude attribution anywhere. Use they/them for people. No real usernames, tokens, or 172.x addresses (use
  192.0.2.x and the lab's `.test` names).

## What to write
- `.outline/<module>.yaml`: the module's outline entry exactly in the Redis course.yaml shape, indented as a list item
  under `modules:` (`  - id`, `part`, `title`, `outcome`, `lessons:` with `id`, `title`, `objective`; plus
  `sandbox: { addons: [...] }` only when the module needs add-ons beyond `nginx`, e.g. `[nginx, nginx-apps]`).
  Part names: "Foundations", "HTTP in depth", "Reverse proxy and load balancing", "Caching", "TLS and security",
  "Beyond HTTP", "Operations", "nginx and the alternatives", "Capstone".
- One Markdown lesson per lesson id, `modules/<module>/<lesson-id>.md`, frontmatter like the Redis lessons (`id`,
  `title`, `summary`, `minutes`, `objectives`, `sources` with the nginx.org and other official URLs you actually
  read). 4 to 6 lessons per module, 25 to 45 minutes each.
- `exam.yaml` in the Redis exam shape: about 20 theory questions (two may be `kind: command`), then `practical:` with
  3 tasks.
- Every lesson: explain every directive, parameter, command, flag, header and output line shown; quizzes (one
  ```` ```quiz ```` block per question) and at least one graded ```` ```task ```` per lesson.
- Teach nginx 1.31.8 mainline. Every feature added after 1.26 names its version ("since 1.29.7"). Every NGINX Plus-only
  module or directive is named as Plus-only, with the open-source way to get the same result.
- From Part 2 on, end the module's last lesson with `## How others do it`: how Apache httpd, HAProxy, Caddy, Traefik,
  Envoy and, where relevant, the CDNs and cloud load balancers handle the same job, with a short table and a "when
  you would pick it" line, citing their official docs, naming vendor benchmarks as vendor sources.
- The Linux course's module `web-servers-and-proxies` (courses/linux-and-networking/modules/web-servers-and-proxies)
  already taught first-day nginx on Ubuntu's package. Part 1 may say so; never copy it.

## The lab (fixed by the spec; do not contradict)
- One node, Ubuntu 26.04, user `learner` with passwordless `sudo`, bash. No systemd: never `systemctl`.
- nginx 1.31.8 from nginx.org's mainline packages, nginx.org's layout: `/etc/nginx/nginx.conf` (stock: `user nginx;`,
  `worker_processes auto;`, `error_log /var/log/nginx/error.log notice;`, `pid /run/nginx.pid;`, `events {
  worker_connections 1024; }`, `http { include /etc/nginx/mime.types; default_type application/octet-stream;
  log_format main ...; access_log /var/log/nginx/access.log main; sendfile on; keepalive_timeout 65;
  include /etc/nginx/conf.d/*.conf; }`), `/etc/nginx/conf.d/default.conf` (a `listen 80; server_name localhost;`
  server serving `/usr/share/nginx/html`), no `sites-enabled`. Binaries `/usr/sbin/nginx` and `/usr/sbin/nginx-debug`.
  Every lesson starts with exactly that configuration, nginx running, and an EMPTY ~/lab.
- Lessons write configuration with `sudo tee /etc/nginx/conf.d/NAME.conf > /dev/null <<'EOF' ... EOF`, test it with
  `sudo nginx -t`, and apply it with `sudo nginx -s reload`. A lesson that replaces the default server removes it with
  `sudo rm /etc/nginx/conf.d/default.conf`. Never open an editor.
- A reload returns at once and the new workers take over a moment later: anything that checks the new behaviour
  right after a reload polls for it with a bound.
- Module packages are installed but NOT loaded: njs, otel, acme, image-filter, xslt, geoip. A lesson that uses one
  adds its line at the top of nginx.conf, e.g. `sudo sed -i '1i load_module modules/ngx_http_js_module.so;'
  /etc/nginx/nginx.conf`, and says why.
- The learner is in group `adm`, so `/var/log/nginx/*.log` are readable without sudo. `/var/cache/nginx` is nginx's.
- Names: `example.test`, `www.example.test`, `api.example.test`, `static.example.test`, `shop.example.test` and
  `admin.example.test` resolve to 127.0.0.1. A lab CA in `/etc/nlab/ca` is in the system trust store, so curl trusts
  certificates it signs without `-k`.
- Tools: curl, openssl, jq, h2load, wrk, hey, ab and htpasswd (apache2-utils), testssl.sh, prometheus-nginx-exporter,
  gixy (gixy-ng) and crossplane, python3. Not installed: oha, k6, wrk2, grpcurl.
- `nlab` (each command waits until ready, prints one line, and its services stop at the next reset):
  - `nlab backends [N]`: N copies of `labapp` (default 3), app1..appN on 127.0.0.1:8081...
  - `nlab kill appK` / `nlab revive appK`: stop or restart one; `nlab sick appK` / `nlab well appK`: its /health
    answers 503 or 200.
  - `nlab auth`: an auth service for auth_request on 127.0.0.1:9001: `GET /auth` answers 200 with `X-User: alice`
    when the request has `Authorization: Bearer lab-token` (or cookie `session=lab-token`), else 401.
  - `nlab tcp`: TCP echo servers on 127.0.0.1:9101-9103 (each prefixes replies with `tcp1: `, `tcp2: `, `tcp3: `);
    `nlab udp`: a UDP echo on 127.0.0.1:9201.
  - `nlab acme`: Pebble (an ACME test server) with directory `https://localhost:14000/dir`, its API certificate's
    root in `/etc/nlab/pebble/pebble.minica.pem`, its DNS answering 127.0.0.1 for `*.example.test`; issued
    certificates chain to the root at `https://localhost:15000/roots/0`.
  - `nlab cert NAME...`: a lab-CA server certificate for the names into `~/lab/certs/NAME.crt` and `NAME.key`;
    `nlab client-cert NAME`: a client certificate `~/lab/certs/client-NAME.crt`/`.key`; the CA is
    `/etc/nlab/ca/ca.crt`.
  - With add-on `nginx-apps`: `nlab grpc` (gRPC Greeter on 127.0.0.1:50051, `lab-grpc-client HOST:PORT NAME` calls it),
    `nlab php` (PHP-FPM on `/run/php/php-fpm.sock`, scripts in `/srv/php`), `nlab uwsgi` (uWSGI on 127.0.0.1:3031).
  - With add-on `nginx-compare`: `nlab start PRODUCT CONFIG` runs apache, haproxy, caddy, traefik, envoy or angie in
    the background with that config file and waits until it listens; `nlab stop PRODUCT`. Their lab ports: Apache
    8180, HAProxy 8280, Caddy 8380, Traefik 8480, Envoy 8580, Angie 8680.
  - `nlab status` lists what runs; `nlab stop` stops everything nlab started.
- `labapp` endpoints (every response carries `X-App: appK`):
  `GET /` JSON `{"app","port","method","path","query","headers","client"}`; `/slow?s=N` answers after N seconds;
  `/status/N` answers status N; `/bytes/N` N bytes of text; `/stream?n=N&every=S` N chunked lines; `/sse?n=N&every=S`
  N server-sent events; `/ws` a WebSocket echo; `/cache?max_age=N` sets `Cache-Control: max-age=N`; `/count` how
  many requests this app has served since it started; `/cookie?NAME=VALUE` sets a cookie; `/headers?NAME=VALUE` sets
  response headers; `POST /upload` answers `{"bytes":N}`; `/health` 200 or 503.
- Ports: nginx 80 and 443 (tcp and udp). 8090 and 8091 are taken (the VS Code gate and openvscode-server). A lesson
  that needs a second, private nginx runs it as the learner with `nginx -p ~/lab/X -e logs/error.log -c nginx.conf`
  on a port from 8092 to 8099, and stops it with `nginx -p ~/lab/X -c nginx.conf -e logs/error.log -s quit` (or
  `stop`): without `-c`, nginx reads the system `/etc/nginx/nginx.conf` and signals the system master. Such a config
  must set `pid`, `error_log`, `access_log`, and `client_body_temp_path`, `proxy_temp_path`, `fastcgi_temp_path`,
  `uwsgi_temp_path`, `scgi_temp_path` under its prefix (the compiled-in ones belong to root and the nginx user).
  Module 2 (installing-and-running) teaches this; later modules may say "a private nginx, as in module 2".
- `worker_processes auto` starts one worker per CPU the node sees, and that is the HOST's count (the node's CPU
  limit is a quota, not a CPU set): 2 on one machine, 16 on another. Never assume a worker count in prose, output or
  checks; when a lesson needs a known count, it sets `worker_processes` itself.
- A block that writes a file with a heredoc (`sudo tee ... <<'EOF'`) goes in a ```` ```sh runnable ```` block, as
  docs/authoring.md says, so it gets a Run button; ```` ```console runnable ```` blocks are for `$` commands and their
  output.
- Facts settled in review: an implicit upstream (a bare `proxy_pass http://ADDR`) gets no keepalive cache; only
  `upstream {}` groups do (nginx source, "skip implicit upstreams"). nginx never sends 431: an oversized header gets
  494, which goes out as 400. nginx.org's packages are built with `--with-http_json_module`, HTTP/2, HTTP/3 and stream.
  The node's curl and h2load have no HTTP/3; use `openssl s_client -quic` for QUIC.
  Since 1.29.7 nginx speaks HTTP/1.1 to back ends by default, so back-end logs show `HTTP/1.1`, not 1.0. The
  default proxy cache key is `http://127.0.0.1:8081/uri` (its scheme part carries `://`), but an explicit
  `proxy_cache_key $scheme$host$request_uri` builds `httpwww.example.test/uri` with no `://`: write
  `$scheme://$host$request_uri` when a lesson hashes or greps keys.
  `return` (and `rewrite ... last`) runs in the rewrite phase, before `allow`, `deny`, `auth_basic`,
  `auth_request` and `limit_req` (access and preaccess phases): a location that pairs them with `return` answers
  everyone. Give the answer from a named location that `try_files /nothing-here @name;` passes to.
- Close every fenced block, the last task of a lesson too (the kit refuses an unclosed fence), and never add a
  stray extra fence (it swallows the blocks after it).
- Quiz ids and task ids share one namespace per lesson: a quiz and a task must never have the same `id`.
- A `[[ref]]` must name a module id from course.yaml, never a lesson; the kit refuses a lesson name. Point at a
  lesson of your own module in plain words ("the stick tables lesson"). Resource `kind` is one of docs, reference,
  guide, article, video, lab, spec, tool, book (not paper, tutorial or repo).
- The kit refuses an unquoted `: ` inside a frontmatter or YAML value: quote every `title`, `summary` and
  `objectives` entry that contains `: `.
- How the lab installed nginx (read W/sandboxes/linux/addons/nginx/addon.yaml when your module touches it): key
  `/etc/apt/keyrings/nginx.asc`, deb822 source `/etc/apt/sources.list.d/nginx.sources`, pin
  `/etc/apt/preferences.d/99nginx`, versions held with `apt-mark hold`, started by
  `/usr/local/lib/sandbox/start.d/nlab-web`.

## Facts from the add-on author (the add-ons as written; the first build confirms them)
- nginx's own `resolver` never reads `/etc/hosts`. Anything nginx resolves at run time (`resolve` on upstream
  servers, `proxy_pass` with variables, the ACME module, OCSP) needs `resolver 127.0.0.1:8053;` and `nlab dns`
  running (a lab DNS answering 127.0.0.1 for every name, IPv4 only; `nlab acme` starts it too). Names in plain
  `proxy_pass`/`server` lines are resolved once at start-up from `/etc/hosts`, as usual.
- `~/lab` is readable by nginx's workers (the home directory is 751), so `root /home/learner/lab/site;` works.
- `nlab cert` keys are mode 600, owned by the learner: fine for `ssl_certificate` lines (the master reads them as
  root at start), not for certificates loaded per handshake through variables.
- Pebble's API certificate root `/etc/nlab/pebble/pebble.minica.pem` is NOT in the trust store: curl to Pebble needs
  `--cacert` with it, and the ACME module's `acme_issuer` needs `ssl_trusted_certificate` with it.
- `testssl.sh` is a link to Ubuntu's `testssl`. `nlab status` prints one line per running service.
- More nlab: `nlab backends --tls [N]` (back ends on TLS with lab-CA certificates), `nlab tcp [N]`, `nlab udp [N]`,
  `nlab dns`, `nlab grpc [--tls] [N]`.
- labapp's exact shapes: JSON with a space after `:` and `,` (`{"bytes": 5}`); `client` is `"IP:port"`; `query` is
  the raw query string; the `Server` header is `labapp`; `/count` does not count requests to `/count` or `/health`;
  `/cache` answers `{"app", "max_age", "count"}`; `/ws` replies to a text frame with `appK: <message>`; `/stream`
  sends its first line at once, as `app1 line 1/5`; any other path echoes like `/`.
- gRPC (`nginx-apps`): the Greeter replies `Hello, NAME, from grpc1`; the name `sleep:N` delays the reply N seconds and
  `fail:CODE` fails with that gRPC status; it answers the standard gRPC health check, which `nlab sick grpcK` turns
  to NOT_SERVING; `lab-grpc-client` prints a failure on stdout (`status UNAVAILABLE (14): ...`) and exits 1.
- PHP-FPM (`nginx-apps`) runs as the learner; its socket `/run/php/php-fpm.sock` is mode 0666; `/srv/php` is the
  learner's.
- Comparison servers (`nginx-compare`) run as the learner: Apache configs listen on 8180 and use
  `${APACHE_PID_FILE}`, `${APACHE_RUN_DIR}`, `${APACHE_LOCK_DIR}`, `${APACHE_LOG_DIR}` (nlab sets them); HAProxy
  configs must not use `chroot`, `user`, `group` or `/run/haproxy`; Angie runs with `-g 'daemon off;'`, so its
  configs never set `daemon`; Caddy cannot bind 80 or 443, so its sites name explicit ports (no automatic HTTPS on
  a bare domain, and it cannot add its local CA to the trust store).
- The reset also removes `/etc/hosts` lines a lesson added for `.test` names, CAs a lesson added to the trust store,
  and module files a lesson added, and puts back `/usr/sbin/nginx` and `nginx-debug` (for the upgrade lessons).

## Output in console blocks
You cannot run anything, so write each ```` ```console runnable ```` block with the exact commands and the output
the docs show or you expect. The Arch agent re-runs every block on a real node and replaces the output. Wherever a
sentence depends on a value in an output, add `<!-- capture: what to check -->` right after it. Use `curl -sS` with
`-m 10` (a bound) in every block and check; `-i` or `-D -` when headers matter.

## Tasks (graded)
- Fields: `id`, `title`, `goal`, `hints`, `checks` (each `name`, `run`, `expect` or `match`, optional `within`),
  `solution`, optional `setup`, `folder`, `node`, `optional`. No other keys.
- Checks compare stdout only, need no internet, assert invariants (never a time, a size that varies, a PID, a port of
  an ephemeral client, or a count that varies), wait for readiness with a bound and never `sleep` a fixed time, and
  print what they saw when they give up. Every curl in a check has `-m`.
- Checks and setups run as `sh -c TEXT` under dash: never `pkill -f`/`pgrep -f` a pattern that also appears in the
  script's text, and use `printf` octal escapes, not `\x`. A bracketed pattern (`[m]emc.py`) still matches when the
  same script also starts `python3 .../memc.py`. To know whether a helper you start is already running, test its
  port: `ss -Hltn '( sport = :PORT )' | grep -q . || (setsid python3 ... &)`.
- Solutions are typed into a terminal: never open an editor or a pager, never `export`, never wait at a prompt, never
  put `!` inside a heredoc, never end with `exit`, never run anything that does not return (no `tail -f`, no nginx in
  the foreground, no `nc -l` without a bound).
- Setups must be safe to run twice and leave the same files.
- Every wait loop has a bound: `i=0; until ... || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done`.

## Report back
A short list: files written, lessons and their minutes, every fact you could not verify, and any place a capture may
contradict the text.
