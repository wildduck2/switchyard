---
id: webdav-and-the-db-module
title: "WebDAV, and the db module"
summary: "The dav module turns a location into a writable store: dav_methods lets PUT, DELETE, MKCOL, COPY and MOVE through, create_full_put_path makes missing parent directories, dav_access sets the mode of new files, min_delete_depth and limit_except guard it, and curl -X PUT, DELETE and MKCOL drive it. Then the db module, an NGINX Plus module (1.31.6) that reads a key from Redis and returns the value as the body: named and explained in one table, never run, because it needs a subscription. The module closes with how Apache httpd, HAProxy, Caddy, Traefik and Envoy serve FastCGI back ends, WebDAV and protected downloads, and where some of them simply do not."
minutes: 40
objectives:
  - "Allow write methods on a location with `dav_methods PUT DELETE MKCOL COPY MOVE`, and drive them with curl"
  - "Create missing parent directories with `create_full_put_path`, and set the mode of new files with `dav_access`"
  - "Guard the store with `limit_except` and `min_delete_depth`"
  - "Explain NGINX Plus's db module from its directive table (`db_pass`, `db_get`, `db_type` and the rest), without running it"
  - "Compare FastCGI, uwsgi, WebDAV and protected downloads in Apache httpd, HAProxy, Caddy, Traefik and Envoy"
sources:
  - title: "nginx: Module ngx_http_dav_module"
    url: https://nginx.org/en/docs/http/ngx_http_dav_module.html
  - title: "nginx: dav_methods"
    url: https://nginx.org/en/docs/http/ngx_http_dav_module.html#dav_methods
  - title: "nginx: create_full_put_path"
    url: https://nginx.org/en/docs/http/ngx_http_dav_module.html#create_full_put_path
  - title: "nginx: dav_access"
    url: https://nginx.org/en/docs/http/ngx_http_dav_module.html#dav_access
  - title: "nginx: min_delete_depth"
    url: https://nginx.org/en/docs/http/ngx_http_dav_module.html#min_delete_depth
  - title: "nginx: limit_except"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#limit_except
  - title: "nginx: Module ngx_http_db_module (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_db_module.html
  - title: "Apache httpd: mod_proxy_fcgi, mod_proxy_uwsgi, mod_proxy_scgi, mod_dav"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy_fcgi.html
  - title: "HAProxy 3.2: FastCGI applications (fcgi-app, use-fcgi-app)"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "Caddy: the php_fastcgi directive"
    url: https://caddyserver.com/docs/caddyfile/directives/php_fastcgi
  - title: "Caddy: reverse_proxy (handle_response, X-Accel-Redirect)"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
---

## A writable location

Everything so far read from a back end. The **dav module** writes: it turns a location into a store that HTTP and WebDAV methods can change. WebDAV ("Web-based Distributed Authoring and Versioning") is the protocol behind "map network drive to a URL". nginx supports the file-management part of it, "the HTTP and WebDAV methods PUT, DELETE, MKCOL, COPY, and MOVE", and the docs are clear about the limit: "WebDAV clients that require additional WebDAV methods to operate will not work with this module", because nginx has no `PROPFIND` or `LOCK`. It is for scripted uploads and programmatic stores, not for mounting as a drive.

The module is compiled into the nginx.org package (`nginx -V` shows `--with-http_dav_module`; [[installing-and-running]] read that line).

| Syntax | Default | Context |
| --- | --- | --- |
| `dav_methods off \| method ...;` | `dav_methods off;` | `http`, `server`, `location` |
| `create_full_put_path on \| off;` | `create_full_put_path off;` | `http`, `server`, `location` |
| `dav_access users:permissions ...;` | `dav_access user:rw;` | `http`, `server`, `location` |
| `min_delete_depth number;` | `min_delete_depth 0;` | `http`, `server`, `location` |

[`dav_methods`](https://nginx.org/en/docs/http/ngx_http_dav_module.html#dav_methods) "Allows the specified HTTP and WebDAV methods. The parameter off denies all methods processed by this module." [`create_full_put_path`](https://nginx.org/en/docs/http/ngx_http_dav_module.html#create_full_put_path): "The WebDAV specification only allows creating files in already existing directories. This directive allows creating all needed intermediate directories." [`dav_access`](https://nginx.org/en/docs/http/ngx_http_dav_module.html#dav_access) "Sets access permissions for newly created files and directories", a `chmod` for what DAV writes. [`min_delete_depth`](https://nginx.org/en/docs/http/ngx_http_dav_module.html#min_delete_depth) "Allows the DELETE method to remove files provided that the number of elements in a request path is not less than the specified number", a guard against deleting near the root.

The store needs a directory nginx's workers can write, so make one owned by the `nginx` user:

```console runnable
$ sudo install -d -o nginx -g nginx -m 755 ~/lab/dav; ls -ld ~/lab/dav
drwxr-xr-x 2 nginx nginx 4096 Nov 16 12:00 /home/learner/lab/dav
```
<!-- capture: the store directory, owned by nginx so its workers can write -->

```sh runnable
sudo tee /etc/nginx/conf.d/dav.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/dav;

    location / {
        dav_methods PUT DELETE MKCOL COPY MOVE;
        create_full_put_path on;
        dav_access user:rw group:rw all:r;

        limit_except GET {
            allow 127.0.0.1;
            deny all;
        }
    }
}
EOF
```

- **`dav_methods PUT DELETE MKCOL COPY MOVE;`** allows all five write methods.
- **`create_full_put_path on;`** lets a `PUT /a/b/c.txt` create `a/` and `b/` first.
- **`dav_access user:rw group:rw all:r;`** gives new files mode `664`.
- **`limit_except GET { allow 127.0.0.1; deny all; }`** is the guard: [`limit_except`](https://nginx.org/en/docs/http/ngx_http_core_module.html#limit_except) "Limits allowed HTTP methods inside a location", and "this will limit access to all methods **except** GET and HEAD." So anyone may read, but only localhost may write. Without a guard, a DAV location is an open door to upload and delete; always pair `dav_methods` with authentication or an address limit ([[access-control-and-auth]]).

## Driving it with curl

`curl -T` sends a PUT, `-X` names any method, `-H` sets the `Destination` that COPY and MOVE need.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ printf 'first draft\n' | curl -sS -m 10 -o /dev/null -w 'PUT new:   %{http_code}\n' -T - http://static.example.test/notes.txt
PUT new:   201
```
<!-- capture: a PUT of a new file returns 201 Created -->

```console runnable
$ curl -sS -m 10 http://static.example.test/notes.txt
first draft

$ printf 'second draft\n' | curl -sS -m 10 -o /dev/null -w 'PUT again: %{http_code}\n' -T - http://static.example.test/notes.txt
PUT again: 204
```
<!-- capture: GET reads it back; a PUT over an existing file returns 204 No Content -->

- **A new file** returns **`201 Created`** with a `Location` header; **an overwrite** returns **`204 No Content`**. A `GET` reads the file back through the same `root`.

```console runnable
$ curl -sS -m 10 -o /dev/null -w 'MKCOL:  %{http_code}\n' -X MKCOL http://static.example.test/archive/
MKCOL:  201

$ curl -sS -m 10 -o /dev/null -w 'COPY:   %{http_code}\n' -X COPY -H 'Destination: http://static.example.test/archive/notes.txt' http://static.example.test/notes.txt
COPY:   201

$ curl -sS -m 10 -o /dev/null -w 'DELETE: %{http_code}\n' -X DELETE http://static.example.test/notes.txt
DELETE: 204

$ ls -l ~/lab/dav ~/lab/dav/archive
```
<!-- capture: MKCOL made a collection (201); COPY duplicated the file into it (201 as the destination is new); DELETE removed the original (204). The ls shows archive/notes.txt mode 664 (dav_access), owned by nginx -->

- **`MKCOL /archive/`** makes a directory, **`201`**; it must end in a slash, or the module answers `409 Conflict`.
- **`COPY`** and **`MOVE`** need a `Destination` header with the full target URL. COPY to a path that did not exist returns **`201`**; overwriting an existing one returns `204`. MOVE is the same, and also removes the source. Since 1.31.0 the module refuses a COPY or MOVE "when the source and destination resources are the same or have a parent-child collection relationship."
- **`DELETE`** removes a file, **`204`**. The listing shows `archive/notes.txt` with mode `664`, from `dav_access`, owned by the `nginx` user that wrote it.

`min_delete_depth` guards the DELETE. With `min_delete_depth 2;`, a `DELETE /x` (one path element) is refused with `409 Conflict: insufficient URI depth`, while `DELETE /users/bob` (two) is allowed. It stops a bug or an attacker deleting the top of the tree.

A write across directories shows `create_full_put_path` at work:

```console runnable
$ printf 'nested\n' | curl -sS -m 10 -o /dev/null -w 'deep PUT: %{http_code}\n' -T - http://static.example.test/2026/11/report.txt; ls -R ~/lab/dav/2026
deep PUT: 201
/home/learner/lab/dav/2026:
11

/home/learner/lab/dav/2026/11:
report.txt
```
<!-- capture: PUT to a path with missing parents; create_full_put_path made 2026/ and 2026/11/ -->

Without `create_full_put_path on;`, that PUT would have failed with `409 Conflict`, because WebDAV only writes into directories that already exist. With it, nginx made `2026/` and `2026/11/` first.

The buffering, timeouts and temporary-file handling of a PUT body are the client-body ones from [[connections-and-limits]] and [[buffering-timeouts-and-errors]], not special to DAV; a PUT is written to `client_body_temp_path` and renamed into place, so keep the store and the temp path on one filesystem for a cheap rename.

```console runnable
$ sudo rm /etc/nginx/conf.d/dav.conf; sudo nginx -s reload
```

## The db module (NGINX Plus)

The last module of the family is **NGINX Plus only**, so it is explained here and never run. The [db module](https://nginx.org/en/docs/http/ngx_http_db_module.html) (1.31.6) "retrieves values for the specified key from a database and returns them as HTTP response bodies", and "Currently, the module supports single-key lookups using the GET command of Redis database over TCP or TLS." It is memcached's idea grown up: a keyed read in front of Redis, with authentication, database selection, result caching in a key-value zone, and the value usable in a variable. Its page ends with "This module is available as part of our commercial subscription."

The open-source ways to the same result: the memcached module of the last lesson for a cache read (memcached, not Redis); an `upstream` to Redis through the stream module ([[stream-tcp-and-udp]]) for raw access; or njs with `ngx.fetch` ([[njs-scripting]]) for a scripted lookup. None is a drop-in for the db module's `db_get` into a variable, which is Plus's own.

Its roughly thirty directives, named for completeness, split into three groups. None runs in open-source nginx.

| Group | Directives | What they do (Plus only) |
| --- | --- | --- |
| The lookup | `db_pass` (the Redis upstream), `db_type` (the protocol, `redis`, set in the `upstream` block), `db_name` (which Redis database), `db_auth` (the password), `db_get` (the key to fetch), `db_var` (put a subrequest's value in a variable), `db_cache` (cache results in a `keyval_zone`), `db_buffer_size` (the read buffer), `db_bind` (the source address) | Read one key from Redis and return or store the value |
| Timeouts and failover | `db_connect_timeout`, `db_read_timeout`, `db_send_timeout`, `db_socket_keepalive`, `db_next_upstream`, `db_next_upstream_timeout`, `db_next_upstream_tries` | The twins of every `_pass` module's connection and retry controls |
| TLS to Redis | `db_ssl`, `db_ssl_certificate`, `db_ssl_certificate_cache`, `db_ssl_certificate_key`, `db_ssl_ciphers`, `db_ssl_conf_command`, `db_ssl_crl`, `db_ssl_key_log`, `db_ssl_name`, `db_ssl_password_file`, `db_ssl_protocols`, `db_ssl_server_name`, `db_ssl_session_reuse`, `db_ssl_trusted_certificate`, `db_ssl_verify`, `db_ssl_verify_depth` | The same TLS-to-back end controls as `proxy_ssl_*` ([[mutual-tls-and-upstream-tls]]), for the Redis connection |

The docs' own pattern, for reference only:

```nginx
upstream redis_backend {
    server    127.0.0.1:6379;
    keepalive 4;
    db_type redis;
}

server {
    location = /lookup {
        db_pass redis_backend;
        db_name 3;
        db_auth "secret";
        db_get  $arg_key;
    }
}
```

`db_var` takes it further, filling a variable from an internal subrequest so a normal location can use the looked-up value: `db_var $owner /internal/db-get "key=$arg_id" default=unknown;`. All of it needs the subscription.

## How others do it

Serving a back end that does not speak HTTP, and writing files over HTTP, are jobs the other proxies split very differently. Some do FastCGI well, most do only FastCGI of the three CGI protocols, and WebDAV is a web-server job that the pure proxies leave alone.

| | FastCGI / PHP | uwsgi | SCGI | WebDAV | Protected download (X-Accel-Redirect) |
| --- | --- | --- | --- | --- | --- |
| **nginx** | `fastcgi_pass`, `fastcgi_params`, `SCRIPT_FILENAME` | `uwsgi_pass` | `scgi_pass` | the dav module (`dav_methods`) | `X-Accel-Redirect` to an `internal` location |
| **Apache httpd** | `mod_proxy_fcgi`: `SetHandler "proxy:unix:/run/php.sock\|fcgi://localhost/"` | `mod_proxy_uwsgi` (2.4.30+) | `mod_proxy_scgi` | `mod_dav` (`Dav On`, class 1 and 2, with `PROPFIND` and `LOCK`) | `X-Sendfile` via `mod_xsendfile`, or `mod_proxy_scgi`'s `ProxySCGISendfile` |
| **HAProxy** | an `fcgi-app` section and `use-fcgi-app`, with `server ... proto fcgi` | none | none | none (not a file server) | none |
| **Caddy** | `php_fastcgi`, or `reverse_proxy` with `transport fastcgi` | none | none | a community `webdav` module | `handle_response` matching `X-Accel-Redirect`, then `file_server` |
| **Traefik** | none (put nginx or Apache in front of PHP-FPM) | none | none | none | none |
| **Envoy** | none natively | none | none | none | none |

- **Apache httpd** is the one that matches nginx feature for feature here: `mod_proxy_fcgi` proxies to PHP-FPM, with a `SetHandler "proxy:unix:/path/app.sock|fcgi://localhost/"` inside a `<FilesMatch "\.php$">` that lets it "calculate the most accurate PATH_INFO" from the real filesystem; `mod_proxy_uwsgi` and `mod_proxy_scgi` cover the other two; and `mod_dav` is a fuller WebDAV than nginx's, with locking and `PROPFIND`, enabled by `Dav On` plus a `DavLockDB`. Its protected-download equivalent is the `X-Sendfile` header (via `mod_xsendfile`) or `ProxySCGISendfile`.
- **HAProxy** gained FastCGI in 2.0: an `fcgi-app` section defines the application (`docroot`, `index`, `path-info`, `pass-header`, `set-param`, `option keep-conn`), `use-fcgi-app` attaches it to a backend, and the `server` line adds `proto fcgi`. It is a *responder* FastCGI client only, with no uwsgi, SCGI or WebDAV, and its docs warn not to mix FastCGI and HTTP servers in one backend.
- **Caddy** has the most opinionated FastCGI: one `php_fastcgi localhost:9000` directive expands into the redirect, `try_files` and `reverse_proxy` a PHP site needs, with the path-info split and the httpoxy mitigation built in. It has no uwsgi or SCGI, WebDAV is a community module, and its `X-Accel-Redirect` equivalent is a `handle_response` block that matches the header and runs `file_server`.
- **Traefik** has no FastCGI, uwsgi, SCGI or WebDAV at all; its servers are HTTP (and `h2c`) URLs, so a PHP site behind Traefik needs nginx or Apache in front of PHP-FPM. The common pattern is Traefik to nginx to PHP-FPM.
- **Envoy** is an L7 proxy for HTTP, gRPC and TCP; none of its scores of filters is a FastCGI, uwsgi, SCGI, WebDAV or memcached one. It fronts applications that already speak HTTP or gRPC, and leaves CGI protocols to a web server behind it.

Sources: Apache's [mod_proxy_fcgi](https://httpd.apache.org/docs/2.4/mod/mod_proxy_fcgi.html), [mod_proxy_uwsgi](https://httpd.apache.org/docs/2.4/mod/mod_proxy_uwsgi.html), [mod_proxy_scgi](https://httpd.apache.org/docs/2.4/mod/mod_proxy_scgi.html) and [mod_dav](https://httpd.apache.org/docs/2.4/mod/mod_dav.html); HAProxy's [configuration manual, section 10](https://docs.haproxy.org/3.2/configuration.html); Caddy's [php_fastcgi](https://caddyserver.com/docs/caddyfile/directives/php_fastcgi) and [reverse_proxy](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy); Traefik's [services reference](https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/); Envoy's [HTTP filters list](https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/http_filters). Part 8 runs Apache httpd, HAProxy, Caddy, Traefik and Envoy beside nginx.

When you would pick each, for a back end that does not speak HTTP:

- **nginx**: a PHP, Python or Ruby site over FastCGI, uwsgi or SCGI, with the protected-download and WebDAV pieces in the same server.
- **Apache httpd**: a PHP site where `mod_php` or the most faithful `PATH_INFO` matters, or a real WebDAV store with locking.
- **HAProxy**: a FastCGI application you already balance with HAProxy, kept in one place rather than adding a web server.
- **Caddy**: a PHP site that wants the whole front door, TLS included, from one `php_fastcgi` line.
- **Traefik or Envoy**: when the back ends already speak HTTP or gRPC; put nginx or Apache in front for anything FastCGI.

```mistakes
- **A `dav_methods` location with no auth or address limit.** It is an open upload-and-delete endpoint; guard it with `limit_except` and authentication.
- **A store directory the `nginx` user cannot write.** PUT then fails; own the directory by `nginx` or a shared group.
- **Expecting `PROPFIND` or `LOCK`.** nginx's dav module has only PUT, DELETE, MKCOL, COPY and MOVE; a mounting client needs Apache's mod_dav.
- **Running the db module on open-source nginx.** It is Plus only; use the memcached module, the stream module, or njs instead.
- **Assuming Traefik or Envoy can front PHP-FPM.** They speak HTTP and gRPC; put nginx or Apache between them and FastCGI.
```

## Practice

```quiz
id: dav-methods
question: "Which methods does nginx's dav module handle?"
options:
  - "PROPFIND, LOCK, UNLOCK"
  - text: "PUT, DELETE, MKCOL, COPY, MOVE"
    correct: true
  - "GET, POST, PATCH"
  - "All WebDAV methods"
explain: "It is the file-management subset; a client needing PROPFIND or LOCK needs Apache's mod_dav."
```

```quiz
id: dav-fullpath
question: "`PUT /2026/11/report.txt` to a store that has neither directory. What does `create_full_put_path off` (the default) do?"
options:
  - "Creates the directories and the file"
  - text: "Fails with 409 Conflict, because WebDAV writes only into existing directories"
    correct: true
  - "Writes report.txt in the root"
  - "Returns 201 anyway"
explain: "`create_full_put_path on;` makes the missing parents first."
```

```quiz
id: dav-guard
question: "Why pair `dav_methods` with `limit_except GET { allow ...; deny all; }`?"
options:
  - "To speed up GET"
  - text: "Write methods are otherwise open to anyone; limit_except restricts everything but GET/HEAD"
    correct: true
  - "To enable COPY"
  - "To set file permissions"
explain: "Without a guard a DAV location is an open upload and delete endpoint."
```

```quiz
id: dav-db
question: "What is NGINX Plus's db module for, and how do you reach the same result in open-source nginx?"
options:
  - "Writing files; use the dav module"
  - text: "Reading a key from Redis into the response or a variable; use the memcached module, the stream module, or njs"
    correct: true
  - "Load balancing databases; use upstream"
  - "Caching; use proxy_cache"
explain: "db_get reads a Redis key; it is Plus only, with open-source stand-ins but no exact drop-in."
```

```quiz
id: dav-others
question: "A PHP site must sit behind Traefik. What does Traefik need?"
options:
  - "Its built-in FastCGI provider"
  - text: "nginx or Apache in front of PHP-FPM, since Traefik has no FastCGI"
    correct: true
  - "A uwsgi middleware"
  - "The php_fastcgi directive"
explain: "Traefik's servers are HTTP/h2c URLs; Caddy's php_fastcgi and HAProxy's fcgi-app are the ones with FastCGI of the alternatives, besides Apache."
```

```task
id: dav-store
title: A guarded WebDAV store
goal: |
  The directory `/home/learner/lab/dav` is owned by the `nginx` user (the setup made it). Write `/etc/nginx/conf.d/store.conf` with a server for `static.example.test` on port 80 whose `root` is that directory, where a `PUT` writes a file, a `GET` reads it, a `DELETE` removes it, and missing parent directories are created on a PUT. Only localhost may use the write methods; anyone may GET. Reload.
hints:
  - "`dav_methods PUT DELETE MKCOL COPY MOVE;` and `create_full_put_path on;`"
  - "`limit_except GET { allow 127.0.0.1; deny all; }`"
setup: |
  sudo install -d -o nginx -g nginx -m 755 /home/learner/lab/dav
checks:
  - name: PUT then GET round-trips a file
    run: printf 'hello dav\n' | curl -sS -m 10 -T - http://static.example.test/t1.txt >/dev/null 2>&1; curl -sS -m 10 http://static.example.test/t1.txt 2>&1
    expect: hello dav
    within: 30
  - name: DELETE removes the file
    run: printf 'x\n' | curl -sS -m 10 -T - http://static.example.test/t2.txt >/dev/null 2>&1; curl -sS -m 10 -X DELETE http://static.example.test/t2.txt >/dev/null 2>&1; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://static.example.test/t2.txt 2>&1
    expect: "404"
  - name: A PUT to a missing directory creates the parents
    run: printf 'deep\n' | curl -sS -m 10 -T - http://static.example.test/a/b/c.txt >/dev/null 2>&1; curl -sS -m 10 http://static.example.test/a/b/c.txt 2>&1
    expect: deep
solution: |
  sudo tee /etc/nginx/conf.d/store.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/dav;

      location / {
          dav_methods PUT DELETE MKCOL COPY MOVE;
          create_full_put_path on;
          dav_access user:rw group:rw all:r;

          limit_except GET {
              allow 127.0.0.1;
              deny all;
          }
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
