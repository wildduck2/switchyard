---
id: angie-beside-nginx
title: "Angie beside nginx"
summary: "Angie says an nginx configuration runs on it unchanged. Test the claim: read Angie's layout next to nginx's, let Angie check nginx's own nginx.conf, then copy an nginx site with an upstream, static files, a deny and a return into a lab Angie on port 8680, changing only the port, and prove both give the same answers. Reload both and poll. Then find the edges: the newer nginx directives Angie does not have, a module built for nginx that Angie refuses to load, and the tools that need to be told about other paths and another binary."
minutes: 40
objectives:
  - "Map Angie's binary, configuration, modules, logs, PID file and cache to nginx's"
  - "Test nginx's own configuration with `angie -t -c`"
  - "Write a lab Angie configuration that includes absolute paths, and say why relative ones point elsewhere"
  - "Copy an nginx site to Angie with only the port changed, start it with nlab, and show both give the same answers"
  - "Reload Angie with `angie -s reload -c` and poll for the change, as with nginx"
  - "Find what does not carry over: directives nginx added after Angie's base, modules built for another binary, tools that assume nginx's paths"
sources:
  - title: "Angie: migrating from nginx"
    url: https://en.angie.software/angie/docs/configuration/migration/
  - title: "Angie: nginx directives Angie does not support"
    url: https://en.angie.software/angie/docs/configuration/nginx-unsupported-directives/
  - title: "Angie: open-source packages"
    url: https://en.angie.software/angie/docs/installation/oss_packages/
  - title: "Angie: http_upstream"
    url: https://en.angie.software/angie/docs/configuration/modules/http/http_upstream/
  - title: "nginx: keepalive_min_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#keepalive_min_timeout
  - title: "nginx: add_header_inherit and add_trailer_inherit"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html
  - title: "nginx: ssl_ech_file"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_ech_file
  - title: "nginx: command-line parameters"
    url: https://nginx.org/en/docs/switches.html
---

## Two installations side by side

Angie's packages install it beside nginx, never over it: another binary, other folders, other names. The [migration guide](https://en.angie.software/angie/docs/configuration/migration/) lists them, and the binaries confirm them. `-V` prints the build, including the `configure` arguments that fixed the default paths:

```console runnable
$ angie -V 2>&1 | tr ' ' '\n' | grep -E '^--(prefix|sbin-path|modules-path|conf-path|error-log-path|pid-path)='
--prefix=/etc/angie
--sbin-path=/usr/sbin/angie
--modules-path=/usr/lib/angie/modules
--conf-path=/etc/angie/angie.conf
--error-log-path=/var/log/angie/error.log
--pid-path=/run/angie.pid

$ nginx -V 2>&1 | tr ' ' '\n' | grep -E '^--(prefix|sbin-path|modules-path|conf-path|error-log-path|pid-path)='
--prefix=/etc/nginx
--sbin-path=/usr/sbin/nginx
--modules-path=/usr/lib/nginx/modules
--conf-path=/etc/nginx/nginx.conf
--error-log-path=/var/log/nginx/error.log
--pid-path=/run/nginx.pid
```
<!-- capture: the same six options in both builds, each with angie or nginx in the path; check the pid paths -->

- **`-V`** prints the version, the compiler, the TLS library and the `configure arguments` line, to standard error, hence `2>&1`. `tr ' ' '\n'` puts one argument per line so `grep` can pick some.
- **`--prefix`** is the folder relative paths start from; **`--conf-path`** the configuration file read when there is no `-c`; **`--pid-path`** where the master writes its process ID, which `-s` reads; **`--error-log-path`** the log used before the configuration is read; **`--modules-path`** where `load_module modules/...` looks.

The whole map:

| | nginx (nginx.org's package) | Angie (Angie's package) |
| --- | --- | --- |
| Binary | `/usr/sbin/nginx` | `/usr/sbin/angie` |
| Main configuration | `/etc/nginx/nginx.conf` | `/etc/angie/angie.conf` |
| Site files | `/etc/nginx/conf.d/*.conf` | `/etc/angie/http.d/*.conf`, and `/etc/angie/stream.d/` for `stream` |
| Dynamic modules | `/usr/lib/nginx/modules`, linked as `/etc/nginx/modules` | `/usr/lib/angie/modules`, linked as `/etc/angie/modules` |
| Logs | `/var/log/nginx` | `/var/log/angie` |
| PID file | `/run/nginx.pid` | `/run/angie.pid` |
| Cache and temporary files | `/var/cache/nginx` | `/var/cache/angie` |
| Messages | `nginx: [emerg] ...` | `angie: [emerg] ...` |

```console runnable
$ ls /etc/angie
angie.conf  fastcgi.conf  fastcgi_params  http.d  koi-utf  koi-win  mime.types  modules  prometheus_all.conf  scgi_params  stream.d  uwsgi_params  win-utf

$ grep -E '^[[:space:]]*(user|worker_processes|error_log|pid|include)[[:space:]]' /etc/angie/angie.conf
user  angie;
worker_processes  auto;
error_log  /var/log/angie/error.log notice;
pid        /run/angie.pid;
    include       /etc/angie/mime.types;
    include /etc/angie/http.d/*.conf;
```
<!-- capture: the files of /etc/angie, with http.d, stream.d, modules and prometheus_all.conf; the packaged angie.conf's user, worker_processes, error_log, pid and include lines (the user name and any further include lines may differ) -->

The packaged `angie.conf` is nginx.org's `nginx.conf` with the names changed: its own user, the same worker and log settings, `mime.types`, and every file in `http.d` included inside `http`. `prometheus_all.conf` is Angie's own, for the status lesson.

## nginx's configuration, read by Angie

The strongest form of "drop-in": hand Angie the configuration nginx is running right now. `-t` tests a configuration and exits; `-c` names the file:

```console runnable
$ sudo angie -t -c /etc/nginx/nginx.conf
angie: the configuration file /etc/nginx/nginx.conf syntax is ok
angie: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: Angie accepts nginx's stock configuration -->

Angie read `/etc/nginx/nginx.conf`, followed its `include` lines into `mime.types` and `conf.d/default.conf`, checked that the user `nginx` exists, and found nothing it does not know. `sudo` is there because a test opens the log files the configuration names, and nginx's belong to root.

A test does a little more than read, and it shows here. Run as root, it creates the server's temporary folders (Angie's are compiled in, under `/var/cache/angie`) and hands them to the user the configuration names, so that the workers could write there:

```console runnable
$ ls -l /var/cache/angie
total 20
drwx------ 2 nginx root 4096 Nov 18 10:00 client_temp
drwx------ 2 nginx root 4096 Nov 18 10:00 fastcgi_temp
drwx------ 2 nginx root 4096 Nov 18 10:00 proxy_temp
drwx------ 2 nginx root 4096 Nov 18 10:00 scgi_temp
drwx------ 2 nginx root 4096 Nov 18 10:00 uwsgi_temp

$ sudo chown -R learner:learner /var/cache/angie /var/log/angie
```
<!-- capture: the five temporary folders, mode 700, owned by nginx after the root test; the dates vary -->

nginx's own `user nginx;` decided the owner. The lab's Angie runs as the learner and could not write a request body or a large response into those folders, so `chown -R` gives the folder back. The log folder is in the command too: before reading any configuration, Angie opens its compiled-in error log, `/var/log/angie/error.log`, and if the root test was the first to do so, it created that file as root, which would stop the learner's Angie from starting. On a real server the same thing happens the other way round: test an Angie configuration as root with the `user` it will run as.

This was only a test. Running Angie on nginx's files would make it fight nginx for ports 80 and 443, and write nginx's PID file. The lab runs Angie on its own port with its own files instead.

## The lab's Angie

Angie runs as the learner here, started by `nlab`, so its configuration lives in `~/lab/angie`. The main file:

```sh runnable
mkdir -p ~/lab/angie/http.d
cat > ~/lab/angie/angie.conf <<'EOF'
worker_processes 2;
error_log /var/log/angie/error.log notice;

events {
    worker_connections 1024;
}

http {
    include /etc/angie/mime.types;
    default_type application/octet-stream;
    access_log /var/log/angie/access.log;
    sendfile on;
    keepalive_timeout 65;

    include /home/learner/lab/angie/http.d/*.conf;
}
EOF
```

- **No `user`**: a master that is not root cannot switch users, and would only warn that the directive "makes sense only if the master process runs with super-user privileges".
- **No `daemon`**: `nlab start angie` adds `-g 'daemon off;'` so that it keeps hold of the master, and a second `daemon` line would be a duplicate.
- **No `pid`**: the default, `/run/angie.pid`, is a file the add-on gave to the learner, and `angie -s` reads it from there.
- **`worker_processes 2;`**: a known number, because `auto` would start one per CPU of the host.
- **`/var/log/angie/...`**: the add-on gave the log folder, and `/var/cache/angie` for temporary files, to the learner.
- **Absolute `include` paths.** A relative path in `include` is resolved against the folder of the file `-c` named: `include mime.types;` here would look for `~/lab/angie/mime.types`. With no `-c`, that folder is the prefix, `/etc/angie`, which is why the packaged file can write short paths. nginx resolves them the same way.

## One site, two servers

The site on nginx: two back ends behind an upstream, static files, a health answer and a private folder.

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

```sh runnable
mkdir -p ~/lab/site
printf '<h1>Shop</h1>\n' > ~/lab/site/index.html
sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
upstream shop_app {
    zone shop_app 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}

server {
    listen 80;
    server_name shop.example.test;
    root /home/learner/lab/site;

    location / {
        try_files $uri $uri/ =404;
    }

    location /api/ {
        proxy_pass http://shop_app;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
    }

    location = /healthz {
        default_type text/plain;
        return 200 "ok\n";
    }

    location /private/ {
        deny all;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

Every line here is from earlier modules: the upstream with its shared-memory `zone` ([[upstreams-and-load-balancing]]), `root` and `try_files` ([[serving-static-content]]), `proxy_pass` with the two headers ([[reverse-proxy-basics]]), `return` ([[rewrites-and-redirects]]) and `deny` ([[access-control-and-auth]]). The workers can read `~/lab/site`, because the home folder is 751.

Now the copy. `sed` changes the one line that must differ, the port, and writes the result into Angie's `http.d`:

```console runnable
$ sed 's/listen 80;/listen 8680;/' /etc/nginx/conf.d/shop.conf > ~/lab/angie/http.d/shop.conf
$ diff /etc/nginx/conf.d/shop.conf ~/lab/angie/http.d/shop.conf
8c8
<     listen 80;
---
>     listen 8680;

$ angie -t -c ~/lab/angie/angie.conf
angie: the configuration file /home/learner/lab/angie/angie.conf syntax is ok
angie: configuration file /home/learner/lab/angie/angie.conf test is successful

$ nlab start angie ~/lab/angie/angie.conf
angie runs /home/learner/lab/angie/angie.conf, listening on 8680
```
<!-- capture: diff shows only line 8, the listen line; the test passes without sudo; nlab reports 8680 -->

- **`diff A B`** prints what changes A into B: `8c8` means line 8 of the first file is changed into line 8 of the second, then the old line after `<`, a `---` separator and the new line after `>`. Nothing else differs.
- **`angie -t`** runs as the learner this time: every file this configuration names belongs to the learner or can be read by anyone.

### The same answers

Six requests to each server, comparing the status code and the content type:

```console runnable
$ for p in / /index.html '/api/orders?id=7' /healthz /private/x /nope; do printf '%-18s' "$p"; for port in 80 8680; do curl -sS -m 10 -o /dev/null -w '%{http_code} %{content_type}   ' "http://shop.example.test:$port$p"; done; echo; done
/                 200 text/html   200 text/html
/index.html       200 text/html   200 text/html
/api/orders?id=7  200 application/json   200 application/json
/healthz          200 text/plain   200 text/plain
/private/x        403 text/html   403 text/html
/nope             404 text/html   404 text/html
```
<!-- capture: every row has the same code and type on 80 and 8680 -->

- **`printf '%-18s' "$p"`** prints the path padded to 18 characters, without a newline, so the two answers line up after it.
- **`-w '%{http_code} %{content_type}   '`** prints the status code and the `Content-Type` of each answer. `-o /dev/null` drops the bodies; the next commands compare those.

Then the bodies: the static page byte for byte, and what the back end received from each proxy:

```console runnable
$ for port in 80 8680; do curl -sS -m 10 "http://shop.example.test:$port/" | md5sum; done
2b0b6e8cf4d8d2e8f1e5f1a7c5b0d3a1  -
2b0b6e8cf4d8d2e8f1e5f1a7c5b0d3a1  -

$ for port in 80 8680; do curl -sS -m 10 "http://shop.example.test:$port/api/orders?id=7" | jq -c '{path, query, host: .headers.Host, real_ip: .headers["X-Real-IP"]}'; done
{"path":"/api/orders","query":"id=7","host":"shop.example.test","real_ip":"127.0.0.1"}
{"path":"/api/orders","query":"id=7","host":"shop.example.test","real_ip":"127.0.0.1"}

$ for port in 80 8680; do for i in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '%header{x-app} ' "http://shop.example.test:$port/api/"; done; echo; done
app1 app2 app1 app2
app1 app2 app1 app2
```
<!-- capture: the same checksum twice; the back end sees the same path, query, Host and X-Real-IP from both; both alternate between app1 and app2 (where each starts may vary) -->

- **`md5sum`** prints a checksum of its input and `-` for standard input. Equal sums, equal pages.
- **The `jq` filter** picks four fields of labapp's echo: the path and query the back end got, and the `Host` and `X-Real-IP` headers the two `proxy_set_header` lines set. `$host` has no port in it, so the request to `:8680` passes the same Host.
- **`%header{x-app}`**: the back end that answered. Both proxies balance round robin over the same two servers.

What does differ is the signature: `Server: nginx/1.31.8` and `Server: Angie/1.12.4`, and the line at the bottom of the 403 and 404 pages, as the last lesson showed.

### Reloading both

A change to both copies, applied without a restart. `sed`'s `a` command appends a line after the one that matches:

```console runnable
$ sudo sed -i '/server_name shop.example.test;/a\    add_header X-Version v2 always;' /etc/nginx/conf.d/shop.conf
$ sed -i '/server_name shop.example.test;/a\    add_header X-Version v2 always;' ~/lab/angie/http.d/shop.conf

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ angie -t -c ~/lab/angie/angie.conf && angie -s reload -c ~/lab/angie/angie.conf
angie: the configuration file /home/learner/lab/angie/angie.conf syntax is ok
angie: configuration file /home/learner/lab/angie/angie.conf test is successful

$ for port in 80 8680; do i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%header{x-version}' "http://shop.example.test:$port/healthz")" = v2 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w "$port %header{x-version}\n" "http://shop.example.test:$port/healthz"; done
80 v2
8680 v2
```
<!-- capture: both tests pass; after polling, both servers send X-Version v2 -->

- **`add_header X-Version v2 always;`** at server level is inherited by every location that has no `add_header` of its own; `always` adds it to error answers too.
- **`angie -s reload -c FILE`** works as `nginx -s reload` does ([command-line parameters](https://nginx.org/en/docs/switches.html)): it reads the configuration named by `-c`, takes the master's process ID from the `pid` file and sends it `SIGHUP`. The master starts new workers with the new configuration and tells the old ones to finish their requests and exit; a configuration that fails to load leaves the old one running. Without `-c`, Angie would read `/etc/angie/angie.conf`.
- **The loop** asks each server until it sends `X-Version: v2`, at most ten seconds each, because both reloads return before the new workers take over.

## Where they part

### Directives Angie does not have

Angie 1.12 carries nginx 1.31.2, and it does not take everything even from that. Its page of [unsupported nginx directives](https://en.angie.software/angie/docs/configuration/nginx-unsupported-directives/) starts "Most nginx directives work in Angie unchanged" and lists the exceptions:

| nginx directive | nginx since | In Angie |
| --- | --- | --- |
| `keepalive_min_timeout` | 1.27.4 | "Omitted; delete it." |
| `add_header_inherit`, `add_trailer_inherit` | 1.29.3 | omitted |
| `ssl_ech_file`, with `$ssl_ech_status` and `$ssl_ech_outer_server_name` | 1.29.4 | omitted; Angie has its own Encrypted Client Hello directive, `ssl_encrypted_hello_key` |

And anything nginx added after 1.31.2 waits for Angie's next merge. One of them, tried on both:

```console runnable
$ printf 'keepalive_min_timeout 5s;\n' | sudo tee /etc/nginx/conf.d/newer.conf > /dev/null; sudo nginx -t
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ cp /etc/nginx/conf.d/newer.conf ~/lab/angie/http.d/; angie -t -c ~/lab/angie/angie.conf
angie: [emerg] unknown directive "keepalive_min_timeout" in /home/learner/lab/angie/http.d/newer.conf:1
angie: configuration file /home/learner/lab/angie/angie.conf test failed

$ sudo rm /etc/nginx/conf.d/newer.conf; rm ~/lab/angie/http.d/newer.conf
```
<!-- capture: nginx accepts keepalive_min_timeout, Angie calls it an unknown directive in newer.conf line 1 -->

- **`keepalive_min_timeout`** (nginx 1.27.4) "sets a timeout during which a keep-alive client connection will not be closed on the server side for connection reuse or on graceful shutdown of worker processes". nginx accepts it at `http` level; Angie stops at it.
- **Only a test was run**: neither server was reloaded, and both files are removed again.

So "drop-in" holds for configurations written for the nginx Angie carries, not for the newest nginx. Run `angie -t` on a copy before every switch, and again before every nginx upgrade you would like Angie to follow.

### Modules are built for one binary

A dynamic module is compiled against one server's source and records the version it was built for ([[modules-and-building-from-source]]). nginx's packaged njs module, tried in Angie:

```console runnable
$ sed -i '1i load_module /usr/lib/nginx/modules/ngx_http_js_module.so;' ~/lab/angie/angie.conf; angie -t -c ~/lab/angie/angie.conf
angie: [emerg] module "/usr/lib/nginx/modules/ngx_http_js_module.so" version 1031008 instead of 1031002 in /home/learner/lab/angie/angie.conf:1
angie: configuration file /home/learner/lab/angie/angie.conf test failed

$ sed -i '1d' ~/lab/angie/angie.conf
```
<!-- capture: Angie refuses nginx's module (the message may name the version numbers or say the module is not binary compatible); sed 1d removes the line again -->

- **`sed -i '1i TEXT'`** inserts a line before line 1, where `load_module` must be: in the main context, before the blocks.
- **The refusal** compares the version recorded in the module, nginx 1.31.8 as 1031008, with the nginx version Angie is built on. The check exists because a module reaches into the server's structures, and a mismatch would crash it instead.
- **`sed -i '1d'`** deletes line 1 again.

Angie's answer is its own packages, built for each Angie release: `angie-module-njs`, `angie-module-perl`, `angie-module-xslt`, `angie-module-image-filter`, and WebAssembly in `angie-module-wasm`, `-wamr` and `-wasmtime` ([packages](https://en.angie.software/angie/docs/installation/oss_packages/)), loaded the nginx way, `load_module modules/ngx_http_js_module.so;`, from `/etc/angie/modules`. It also builds many third-party modules as `angie-module-NAME` packages (and `angie-pro-module-NAME` for PRO). The lab has none of them installed. The same holds for any module you compile yourself: build it against Angie's source, for the exact Angie version you run.

### Tools that know nginx's names

Anything that calls `nginx`, reads `/etc/nginx` or `/run/nginx.pid` needs telling:

- **Scripts and deploy tools** that run `nginx -t` and `nginx -s reload` must run `angie -t` and `angie -s reload`.
- **certbot's nginx plugin** takes the other folder and command: the migration guide gives `--nginx-server-root=/etc/angie --nginx-ctl=angie`. Angie's own ACME client, in a later lesson, may replace certbot altogether.
- **Log shippers and log rotation** look in `/var/log/nginx`; Angie writes to `/var/log/angie`.
- **Monitoring** that scrapes `stub_status` keeps working; Angie's API, the next lesson, gives far more.

### The production move

On a real server, the migration guide's order is: install Angie; copy the configuration with `rsync -a /etc/nginx/ /etc/angie/`; rename `nginx.conf` to `angie.conf`; point the `include` lines, the `pid` and the log paths at Angie's folders, and keep any relative `load_module` lines pointing at modules built for Angie; run `sudo angie -t`, which "loads the dynamic modules and parses every included file"; then stop nginx and start Angie, so that the ports change hands. The way back is the same steps reversed, and it is short, which is the main argument for trying a fork at all.

```mistakes
- **Writing relative `include` paths in a configuration started with `-c`.** They resolve against that file's folder, not `/etc/angie`.
- **Forgetting `-c` on `angie -t` or `angie -s reload`.** Angie then tests or signals with `/etc/angie/angie.conf`, not the lab's file.
- **Setting `daemon` in a configuration nlab runs.** nlab passes `daemon off;` itself; Angie refuses the duplicate.
- **Assuming the newest nginx directives work.** Angie 1.12 carries nginx 1.31.2 and omits a few even from that; `angie -t` finds them.
- **Loading nginx's `.so` files into Angie.** Modules are built for one binary and version; use Angie's packages or build against Angie.
- **Checking right after `angie -s reload`.** It returns before the new workers serve; poll, as with nginx.
```

## Practice

```quiz
id: ab-relative-include
question: "Angie runs with `-c /home/learner/lab/angie/angie.conf`, which contains `include mime.types;`. Which file does it read?"
options:
  - "/etc/angie/mime.types"
  - text: "/home/learner/lab/angie/mime.types"
    correct: true
  - "/etc/nginx/mime.types"
  - "mime.types in the current folder of the shell"
explain: "Relative include paths start from the folder of the file -c named; without -c that is the prefix, /etc/angie. The lab's file uses absolute paths for that reason."
```

```quiz
id: ab-unknown
question: "`angie -t` stops at `keepalive_min_timeout` in a file copied from nginx 1.31.8. Why?"
options:
  - "Angie spells it differently"
  - text: "Angie omits that directive, which nginx added in 1.27.4; its page of unsupported directives says to delete it"
    correct: true
  - "It needs a module Angie has not loaded"
  - "Angie only reads directives at server level"
explain: "Angie 1.12 carries most of nginx 1.31.2, with a short list of omissions, and nothing nginx added after 1.31.2."
```

```quiz
id: ab-module
question: "Why does Angie refuse `load_module /usr/lib/nginx/modules/ngx_http_js_module.so;`?"
options:
  - "Angie has no njs support at all"
  - "The file is owned by root"
  - text: "The module was built for nginx 1.31.8, and a module only loads into the server and version it was built for"
    correct: true
  - "load_module takes only relative paths in Angie"
explain: "Angie packages njs as angie-module-njs, built for each Angie release."
```

```quiz
id: ab-reload
question: "What does `angie -s reload -c ~/lab/angie/angie.conf` do?"
options:
  - text: "Reads that configuration, takes the master's PID from the pid file and sends it SIGHUP; new workers take over a moment later"
    correct: true
  - "Starts a second Angie with that configuration"
  - "Waits until every worker runs the new configuration, then returns"
  - "Only tests the file"
explain: "It is nginx's -s, unchanged. Poll for the change after it, and test with -t before it."
```

```task
id: ab-same-site
title: Serve nginx's site from Angie, unchanged
goal: |
  nginx serves `shop.example.test` from `/etc/nginx/conf.d/shop.conf`: static files from `~/lab/site`, `/api/` proxied to `app1` and `app2`, a `return` on `/healthz` and a `deny` on `/private/`. The back ends run. `~/lab/angie/angie.conf` is the lesson's main file, which includes `~/lab/angie/http.d/*.conf`, and Angie is not running.

  Copy the site into `~/lab/angie/http.d/shop.conf` with only the `listen` line changed to port 8680, and start Angie with `~/lab/angie/angie.conf`. Both servers must then give the same status codes for `/`, `/api/orders?id=7`, `/healthz`, `/private/x` and `/nope`, the same page for `/`, and the back end must see the same request from both.
hints:
  - "`sed 's/listen 80;/listen 8680;/' /etc/nginx/conf.d/shop.conf > ~/lab/angie/http.d/shop.conf`"
  - "`angie -t -c ~/lab/angie/angie.conf`, then `nlab start angie ~/lab/angie/angie.conf`."
setup: |
  nlab backends 2 > /dev/null
  nlab stop angie > /dev/null 2>&1
  @include shared/site.sh
  @include shared/nginx-shop.sh
  @include shared/angie-main.sh
  rm -f /home/learner/lab/angie/http.d/*.conf
checks:
  - name: Angie's configuration is valid
    run: |
      c=/home/learner/lab/angie/angie.conf
      angie -t -q -c $c > /dev/null 2>&1 && echo valid || angie -t -c $c 2>&1 | tail -n 3
    expect: valid
  - name: Angie's copy differs from nginx's only in the port
    run: |
      f=/home/learner/lab/angie/http.d/shop.conf
      [ -f $f ] || { echo "no $f"; exit 0; }
      sed 's/listen 8680;/listen 80;/' $f | cmp -s - /etc/nginx/conf.d/shop.conf && echo same-but-port || diff /etc/nginx/conf.d/shop.conf $f | head -n 6
    expect: same-but-port
  - name: Both answer every path with the same status
    run: |
      for p in / '/api/orders?id=7' /healthz /private/x /nope; do
        a=$(curl -sS -m 10 -o /dev/null -w '%{http_code}' "http://shop.example.test$p" 2>&1)
        b=$(curl -sS -m 10 -o /dev/null -w '%{http_code}' "http://shop.example.test:8680$p" 2>&1)
        [ "$a" = "$b" ] && echo "$p $a" || echo "$p nginx=$a angie=$b"
      done
    expect: |
      / 200
      /api/orders?id=7 200
      /healthz 200
      /private/x 403
      /nope 404
    within: 30
  - name: The static page is the same on both
    run: |
      a=$(curl -sS -m 10 http://shop.example.test/ 2>&1 | md5sum)
      b=$(curl -sS -m 10 http://shop.example.test:8680/ 2>&1 | md5sum)
      [ "$a" = "$b" ] && echo same || echo "nginx $a, angie $b"
    expect: same
    within: 30
  - name: The back end sees the same request from both
    run: |
      for port in 80 8680; do
        curl -sS -m 10 "http://shop.example.test:$port/api/orders?id=7" 2>&1 | jq -c '{path, query, host: .headers.Host, real_ip: .headers["X-Real-IP"]}' 2>&1
      done | uniq
    expect: '{"path":"/api/orders","query":"id=7","host":"shop.example.test","real_ip":"127.0.0.1"}'
    within: 30
solution: |
  sed 's/listen 80;/listen 8680;/' /etc/nginx/conf.d/shop.conf > ~/lab/angie/http.d/shop.conf
  diff /etc/nginx/conf.d/shop.conf ~/lab/angie/http.d/shop.conf
  angie -t -c ~/lab/angie/angie.conf
  nlab start angie ~/lab/angie/angie.conf
```
