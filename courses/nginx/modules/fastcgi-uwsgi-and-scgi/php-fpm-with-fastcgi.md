---
id: php-fpm-with-fastcgi
title: "PHP-FPM over FastCGI"
summary: "FastCGI is not HTTP: nginx packs the request into named parameters and a body and sends them to an application server that stays running between requests. PHP-FPM is the classic one. fastcgi_pass names its socket, the fastcgi_params file carries the request, and one line you add yourself, SCRIPT_FILENAME, tells PHP which file to run. Then fastcgi_index for a bare directory, fastcgi_keep_conn for a pooled connection, fastcgi_catch_stderr to turn an application error into a failover, fastcgi_hide_header and fastcgi_pass_header for which fields cross, fastcgi_pass_request_body and fastcgi_pass_request_headers for whether the request even goes, fastcgi_bind for the source address, and the three Plus-only directives this family grew in 1.29.3."
minutes: 42
objectives:
  - "Start PHP-FPM with `nlab php` and pass a request to it with `fastcgi_pass` over its Unix socket"
  - "Read the `fastcgi_params` file and set `SCRIPT_FILENAME` from `$document_root$fastcgi_script_name`"
  - "Know the built-in `HTTP_HOST` default and how a request header becomes an `HTTP_` parameter"
  - "Default a directory request to a script with `fastcgi_index`"
  - "Pool connections with `fastcgi_keep_conn`, and turn an application error into a retry with `fastcgi_catch_stderr`"
  - "Choose which response fields cross with `fastcgi_hide_header` and `fastcgi_pass_header`, and whether the body and headers go with `fastcgi_pass_request_body` and `fastcgi_pass_request_headers`"
  - "Pin the source address with `fastcgi_bind`, and name the Plus-only `fastcgi_allow_upstream`, `fastcgi_bind_dynamic` and `fastcgi_request_dynamic`"
sources:
  - title: "nginx: Module ngx_http_fastcgi_module"
    url: https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html
  - title: "nginx: fastcgi_pass"
    url: https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_pass
  - title: "nginx: fastcgi_param"
    url: https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_param
  - title: "nginx: fastcgi_index"
    url: https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_index
  - title: "nginx: fastcgi_keep_conn"
    url: https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_keep_conn
  - title: "nginx: fastcgi_catch_stderr"
    url: https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_catch_stderr
  - title: "nginx: fastcgi_hide_header and fastcgi_pass_header"
    url: https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_hide_header
  - title: "nginx: fastcgi_bind"
    url: https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_bind
  - title: "nginx: CHANGES (HTTP_HOST default, 1.29.5; fastcgi socket buffers, 1.31.3; the dynamic directives, 1.29.3)"
    url: https://nginx.org/en/CHANGES
  - title: "PHP-FPM: configuration (listen, pm, security.limit_extensions, access.format)"
    url: https://www.php.net/manual/en/install.fpm.configuration.php
  - title: "nginx: the fastcgi_params file (source tree)"
    url: https://github.com/nginx/nginx/blob/master/conf/fastcgi_params
---

## Not HTTP

Everything so far in this part proxied HTTP: nginx spoke the same protocol to the back end that the client spoke to nginx. Application servers often speak something else. **FastCGI** is the oldest of them. Instead of an HTTP request, nginx sends the back end a set of named **parameters**, `REQUEST_METHOD`, `QUERY_STRING`, `SCRIPT_FILENAME` and the rest, followed by the request body, over a long-lived connection. The back end is a pool of processes that stay running and answer request after request, so there is no per-request process start as plain CGI had. That is what the "FastCGI" name means, and it is how nearly every PHP site in the world is served.

The directive family is a near-exact twin of the proxy one: `fastcgi_pass` instead of `proxy_pass`, `fastcgi_buffering` instead of `proxy_buffering`, `fastcgi_read_timeout` instead of `proxy_read_timeout`. The buffering, the temporary files, the timeouts and the retries all work as [[buffering-timeouts-and-errors]] showed for `proxy_`, with the same defaults, and the FastCGI cache is the FastCGI twin of the proxy cache from [[proxy-caching]] and [[caching-in-depth]]. This module teaches what is new: how the request is turned into parameters, and the few directives with no proxy twin.

The lab's FastCGI back end is **PHP-FPM** (FastCGI Process Manager), PHP's own pool. The `nginx-apps` add-on installed it; `nlab php` starts it.

```console runnable
$ nlab php
php-fpm on unix:/run/php/php-fpm.sock, as the learner, scripts in /srv/php
```
<!-- capture: nlab's line for php-fpm; the socket path is /run/php/php-fpm.sock -->

PHP-FPM listens on the Unix socket `/run/php/php-fpm.sock` and runs the scripts in `/srv/php`. One script is there to start, `index.php`, which answers JSON naming the parameters it received, so you can see exactly what nginx sent:

```console runnable
$ cat /srv/php/index.php
<?php
header('Content-Type: application/json');
header('X-App: php');
$out = ['app' => 'php', 'php' => PHP_VERSION];
foreach (['SCRIPT_FILENAME', 'SCRIPT_NAME', 'PATH_INFO', 'REQUEST_URI', 'QUERY_STRING', 'REQUEST_METHOD',
          'DOCUMENT_ROOT', 'SERVER_PROTOCOL', 'HTTPS', 'REMOTE_ADDR'] as $k) {
    $out[strtolower($k)] = $_SERVER[$k] ?? null;
}
$out['headers'] = function_exists('getallheaders') ? getallheaders() : [];
echo json_encode($out, JSON_UNESCAPED_SLASHES), "\n";
```

## fastcgi_pass and fastcgi_param

Two directives do the core of the work.

| Syntax | Default | Context |
| --- | --- | --- |
| `fastcgi_pass address;` | n/a | `location`, `if in location` |
| `fastcgi_param parameter value [if_not_empty];` | `fastcgi_param HTTP_HOST $host$is_request_port$request_port;` | `http`, `server`, `location` |

[`fastcgi_pass`](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_pass) "Sets the address of a FastCGI server", as a host and port, `fastcgi_pass localhost:9000;`, or "a UNIX-domain socket path", `fastcgi_pass unix:/tmp/fastcgi.socket;`. As with `proxy_pass`, the address "can be specified as a server group" or hold variables. Unlike `proxy_pass`, there is no URI after the address: a FastCGI back end is told the script to run through a parameter, not through the request line.

[`fastcgi_param`](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_param) "Sets a parameter that should be passed to the FastCGI server", one per line. The value "can contain text, variables, and their combination". Rather than write the twenty-odd standard parameters in every site, nginx ships them in a file to include. It is in `/etc/nginx`, beside `nginx.conf`:

```console runnable
$ cat /etc/nginx/fastcgi_params
fastcgi_param  QUERY_STRING       $query_string;
fastcgi_param  REQUEST_METHOD     $request_method;
fastcgi_param  CONTENT_TYPE       $content_type;
fastcgi_param  CONTENT_LENGTH     $content_length;

fastcgi_param  SCRIPT_NAME        $fastcgi_script_name;
fastcgi_param  REQUEST_URI        $request_uri;
fastcgi_param  DOCUMENT_URI       $document_uri;
fastcgi_param  DOCUMENT_ROOT      $document_root;
fastcgi_param  SERVER_PROTOCOL    $server_protocol;
fastcgi_param  REQUEST_SCHEME     $scheme;
fastcgi_param  HTTPS              $https if_not_empty;

fastcgi_param  GATEWAY_INTERFACE  CGI/1.1;
fastcgi_param  SERVER_SOFTWARE    nginx/$nginx_version;

fastcgi_param  REMOTE_ADDR        $remote_addr;
fastcgi_param  REMOTE_PORT        $remote_port;
fastcgi_param  SERVER_ADDR        $server_addr;
fastcgi_param  SERVER_PORT        $server_port;
fastcgi_param  SERVER_NAME        $server_name;

# PHP only, required if PHP was built with --enable-force-cgi-redirect
fastcgi_param  REDIRECT_STATUS    200;
```

Read it as the CGI environment the back end expects, each value a variable you already know from earlier modules. Two things are **not** there:

- **`HTTP_HOST`** is not in the file, because nginx has a built-in default for it: `fastcgi_param HTTP_HOST $host$is_request_port$request_port;`. `$request_port` and `$is_request_port` (a `:` when there is a port, else empty) are from 1.29.3; before, the default was plain `$host`, and the 1.29.5 release fixed a bug in how it was set. Every request header also becomes a parameter on its own: nginx upper-cases the name, turns `-` into `_`, and prefixes `HTTP_`, so `Accept-Language` arrives as `HTTP_ACCEPT_LANGUAGE`. A header whose `HTTP_` name collides with a `fastcgi_param` you set does not overwrite it; your parameter wins.
- **`SCRIPT_FILENAME`** is not there either, and it is the one PHP needs most. It is the absolute path of the file to run, and it depends on where your files live, so nginx cannot guess it. You add it yourself.

## The first PHP site

```sh runnable
sudo tee /etc/nginx/conf.d/php.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;
    root /srv/php;

    location / {
        try_files $uri $uri/ /index.php;
    }

    location ~ \.php$ {
        include fastcgi_params;
        fastcgi_pass unix:/run/php/php-fpm.sock;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
    }
}
EOF
```

- **`root /srv/php;`** is where the scripts are. nginx's workers (user `nginx`) read it to test `try_files`, and PHP-FPM reads the file it is told to run; `/srv/php` is world-readable, so both can.
- **`location /`** serves static files if they exist, else hands the request to `/index.php`, the usual front controller. [[serving-static-content]] covered `try_files`; the next lesson leans on it for safety.
- **`location ~ \.php$`** is where PHP happens. `include fastcgi_params;` pastes the file above. `fastcgi_pass` names the socket. `SCRIPT_FILENAME` is built from **`$document_root`** (the `root` value, `/srv/php`) and **`$fastcgi_script_name`** (the request path, `/index.php`), giving `/srv/php/index.php`: the file PHP runs.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://shop.example.test/index.php 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://shop.example.test/index.php | jq '{app, script_filename, script_name, document_root, server_protocol, host: .headers.Host}'
{
  "app": "php",
  "script_filename": "/srv/php/index.php",
  "script_name": "/index.php",
  "document_root": "/srv/php",
  "server_protocol": "HTTP/1.1",
  "host": "shop.example.test"
}
```
<!-- capture: PHP ran; SCRIPT_FILENAME is /srv/php/index.php and the Host header came through as HTTP_HOST -->

PHP ran the file at `SCRIPT_FILENAME` and answered. `script_name` is the URL path; `document_root` is the `root`; `host` is the request's `Host`, carried by the built-in `HTTP_HOST` default. That one `fastcgi_param SCRIPT_FILENAME` line is the single most important thing in a PHP config: get it wrong and PHP runs the wrong file, or none.

## fastcgi_index

A request for a directory, `/`, has no file name to run. [`fastcgi_index`](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_index) fills it in.

| Syntax | Default | Context |
| --- | --- | --- |
| `fastcgi_index name;` | n/a | `http`, `server`, `location` |

It "Sets a file name that will be appended after a URI that ends with a slash, in the value of the `$fastcgi_script_name` variable." With `fastcgi_index index.php;`, a request for `/` makes `$fastcgi_script_name` equal `/index.php`, and so `SCRIPT_FILENAME` ends in `/index.php`. In this lab the `try_files ... /index.php` in `location /` already rewrites `/` to `/index.php`, so `fastcgi_index` never fires here; it matters when a request reaches the `.php` location with a trailing slash, such as `/admin/` mapped straight to FastCGI. Add it and watch `$fastcgi_script_name`:

```console runnable
$ sudo sed -i 's|fastcgi_pass unix:/run/php/php-fpm.sock;|fastcgi_index index.php;\n        &|' /etc/nginx/conf.d/php.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

A direct request for a `.php` path still names its own file; `fastcgi_index` only supplies one when the path ends in a slash. The docs' own example: with `fastcgi_index index.php;` and `SCRIPT_FILENAME /home/www/scripts/php$fastcgi_script_name;`, a `/page.php` request gives `/home/www/scripts/php/page.php`, and a `/` request gives `/home/www/scripts/php/index.php`.

## Keeping the connection: fastcgi_keep_conn

By default a FastCGI back end "will close a connection right after sending the response." To pool connections to it, as [[upstreams-and-load-balancing]] does with `keepalive`, nginx has to ask the back end to hold the connection open.

| Syntax | Default | Context |
| --- | --- | --- |
| `fastcgi_keep_conn on \| off;` | `off` | `http`, `server`, `location` |

[`fastcgi_keep_conn on;`](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_keep_conn) sets a flag in each request that tells the back end to keep the connection; nginx sets it from 1.1.4. "This is necessary, in particular, for keepalive connections to FastCGI servers to function": an `upstream` group with `keepalive` pools FastCGI connections only when `fastcgi_keep_conn on;` is also set, or the back end closes each one and the pool is empty.

```sh runnable
sudo tee /etc/nginx/conf.d/php-pool.conf > /dev/null <<'EOF'
upstream php {
    server unix:/run/php/php-fpm.sock;
    keepalive 8;
}

server {
    listen 80;
    server_name admin.example.test;
    root /srv/php;

    location / {
        try_files $uri /index.php;
    }

    location ~ \.php$ {
        include fastcgi_params;
        fastcgi_pass php;
        fastcgi_keep_conn on;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

The `upstream php` group holds the socket and a `keepalive 8;` pool; `fastcgi_keep_conn on;` in the location lets the pool actually keep connections. PHP-FPM's pool here is small (`pm.max_children 2`), so keep the number modest, as [[upstreams-and-load-balancing]] worked out for any pool.

## Catching an application error: fastcgi_catch_stderr

A FastCGI response has two streams: the output (`stdout`), which becomes the client's response, and an error stream (`stderr`), where the application writes diagnostics. nginx logs anything on `stderr` as `FastCGI sent in stderr: "..."` at the `error` level. [`fastcgi_catch_stderr`](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_catch_stderr) goes further and treats a matching line as a failed response.

| Syntax | Default | Context |
| --- | --- | --- |
| `fastcgi_catch_stderr string;` | n/a | `http`, `server`, `location` |

It "Sets a string to search for in the error stream of a response"; if the string is found "then it is considered that the FastCGI server has returned an invalid response", which `fastcgi_next_upstream` can then retry. The docs' example catches a fatal PHP error and fails over:

```nginx
location /php/ {
    fastcgi_pass backend:9000;
    fastcgi_catch_stderr "PHP Fatal error";
    fastcgi_next_upstream error timeout invalid_header;
}
```

`invalid_header` is the case a caught `stderr` line counts as; [[buffering-timeouts-and-errors]] listed every `fastcgi_next_upstream` case and its twins. The use is narrow: a back end that prints a known fatal string but still returns a 200 body can be caught and retried instead of serving a broken page.

## Which fields cross: hide, pass, request body

By default nginx does not pass a FastCGI response's `Status` or any `X-Accel-...` field to the client; `Status` becomes the response's status code, and `X-Accel-*` are instructions nginx carries out (a later lesson in this module builds protected downloads on `X-Accel-Redirect`). Two directives change the set.

| Syntax | Default | Context |
| --- | --- | --- |
| `fastcgi_hide_header field;` | n/a | `http`, `server`, `location` |
| `fastcgi_pass_header field;` | n/a | `http`, `server`, `location` |

[`fastcgi_hide_header`](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_hide_header) "sets additional fields that will not be passed", on top of the built-in hidden ones; [`fastcgi_pass_header`](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_pass_header) does the opposite, letting an otherwise-hidden field through. They are the FastCGI twins of `proxy_hide_header` and `proxy_pass_header` from [[headers-and-cors]]. Two more decide whether the request even reaches the back end:

| Syntax | Default | Context |
| --- | --- | --- |
| `fastcgi_pass_request_body on \| off;` | `on` | `http`, `server`, `location` |
| `fastcgi_pass_request_headers on \| off;` | `on` | `http`, `server`, `location` |

[`fastcgi_pass_request_body`](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_pass_request_body) "Indicates whether the original request body is passed to the FastCGI server", and [`fastcgi_pass_request_headers`](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_pass_request_headers) the same for the request's header fields (the `HTTP_` parameters). Both are `on`; turning one `off` is for a back end meant to act only on the parameters you set, never on what the client sent, such as an internal fetch location.

Send a POST and see the header count and body in PHP's view:

```console runnable
$ curl -sS -m 10 -X POST -H 'X-Trace: lab-7' -d 'name=duck&qty=2' http://shop.example.test/index.php | jq '{method: .request_method, trace: .headers["X-Trace"], ct: .headers["Content-Type"]}'
{
  "method": "POST",
  "trace": "lab-7",
  "ct": "application/x-www-form-urlencoded"
}
```
<!-- capture: POST reached PHP with its X-Trace header (as HTTP_X_TRACE) and its body -->

The method, the custom header (as `HTTP_X_TRACE`) and the body's content type all crossed. With `fastcgi_pass_request_headers off;` the `X-Trace` would vanish; with `fastcgi_pass_request_body off;` PHP would see `CONTENT_LENGTH` but read an empty body.

## The source address: fastcgi_bind

| Syntax | Default | Context |
| --- | --- | --- |
| `fastcgi_bind address [transparent] \| off;` | n/a | `http`, `server`, `location` |

[`fastcgi_bind`](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_bind) "Makes outgoing connections to a FastCGI server originate from the specified local IP address", the twin of `proxy_bind` from the proxy module. It matters only for a FastCGI back end over TCP on a host with several addresses; over a Unix socket, as here, there is no source address to pin, so it is a directive you will meet far more often for `proxy_pass` than for `fastcgi_pass`. `off` cancels an inherited `fastcgi_bind`, and `transparent` lets the connection use a non-local address such as the client's, which needs elevated privileges.

## The Plus-only three

FastCGI, uwsgi, SCGI, memcached and the proxy module all grew the same three directives in 1.29.3, and all three are **NGINX Plus only**:

| Directive | What it does (Plus only) | The open-source way |
| --- | --- | --- |
| `fastcgi_allow_upstream string ...;` | Allows or denies the connection to the back end per request, from variables that can read `$upstream_last_addr` | Choose the back end before the request reaches the location, with a `map` or split `upstream` groups ([[variables-and-maps]]) |
| `fastcgi_bind_dynamic on \| off;` | Re-does the `fastcgi_bind` at every connection attempt | A fixed `fastcgi_bind`, which covers all but per-attempt rebinding |
| `fastcgi_request_dynamic on \| off;` | Builds a separate FastCGI request per back end, for per-server parameters | Set the parameters per location or per group |

[`fastcgi_allow_upstream`](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_allow_upstream) "Defines conditions under which access to a FastCGI server is allowed or denied", evaluated before each connection; [`fastcgi_bind_dynamic`](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_bind_dynamic) and [`fastcgi_request_dynamic`](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_request_dynamic) go with Plus's dynamic reconfiguration. Each page ends with "This directive is available as part of our commercial subscription", and every protocol in this module has the same trio with the same note. None runs in this lab, which is open-source nginx.

One more pair, the FastCGI socket buffers `fastcgi_socket_sndbuf` and `fastcgi_socket_rcvbuf`, arrived in 1.31.3 beside the proxy ones; [[buffering-timeouts-and-errors]] mapped the whole socket-option family.

```console runnable
$ sudo rm /etc/nginx/conf.d/php.conf /etc/nginx/conf.d/php-pool.conf; sudo nginx -s reload
```

```mistakes
- **Leaving out `SCRIPT_FILENAME`.** It is not in `fastcgi_params`; without it PHP has no file to run and answers "No input file specified" or a 404.
- **Hardcoding the path in `SCRIPT_FILENAME`.** Build it from `$document_root$fastcgi_script_name`, not `/var/www/site$fastcgi_script_name`, so it follows the `root`.
- **One `fastcgi_param` in the location without re-including the file.** The params are an array directive: a single `fastcgi_param` on a level drops every inherited line, so keep `include fastcgi_params;` in the same block ([[the-configuration-language]]).
- **A `keepalive` pool with no `fastcgi_keep_conn on;`.** The back end closes each connection and the pool stays empty.
- **Expecting the back end's `Status` header to reach the client.** It is hidden by default and becomes the response's status code.
```

## Practice

```quiz
id: fp-script-filename
question: "Why is `SCRIPT_FILENAME` not in the `fastcgi_params` file?"
options:
  - "It is deprecated"
  - text: "Its value depends on where the site's files live, which nginx cannot know, so each site sets it"
    correct: true
  - "PHP sets it itself"
  - "It is sent automatically like CONTENT_LENGTH"
explain: "The usual line is `fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;`, built from the location's root."
```

```quiz
id: fp-http-host
question: "A request arrives with `Host: shop.example.test`. How does PHP see it, with the stock config?"
options:
  - "It does not; Host is dropped"
  - text: "As the `HTTP_HOST` parameter, from the built-in default `$host$is_request_port$request_port`"
    correct: true
  - "As `SERVER_NAME` only"
  - "As `DOCUMENT_ROOT`"
explain: "nginx has a built-in `fastcgi_param HTTP_HOST` default; every request header also becomes an HTTP_ parameter."
```

```quiz
id: fp-keep-conn
question: "An `upstream` group for PHP-FPM has `keepalive 8;`, but connections are never reused. What is missing?"
options:
  - "proxy_http_version 1.1"
  - text: "`fastcgi_keep_conn on;` in the location"
    correct: true
  - "A second server in the group"
  - "fastcgi_buffering on"
explain: "A FastCGI back end closes each connection unless nginx asks it to keep it, which `fastcgi_keep_conn on;` does."
```

```quiz
id: fp-plus
question: "Which of these is NGINX Plus only?"
options:
  - "fastcgi_pass"
  - "fastcgi_keep_conn"
  - text: "fastcgi_allow_upstream"
    correct: true
  - "fastcgi_param"
explain: "fastcgi_allow_upstream, fastcgi_bind_dynamic and fastcgi_request_dynamic (all 1.29.3) carry the commercial-subscription note."
```

```task
id: fp-serve-php
title: Serve PHP-FPM
goal: |
  Start PHP-FPM, then write `/etc/nginx/conf.d/site.conf` with a server for `shop.example.test` on port 80 whose `root` is `/srv/php`. A request for `/index.php` must run PHP-FPM over its Unix socket `/run/php/php-fpm.sock`, with `SCRIPT_FILENAME` set so the script at `/srv/php/index.php` runs. Reload.
hints:
  - "`location ~ \\.php$ { include fastcgi_params; fastcgi_pass unix:/run/php/php-fpm.sock; ... }`"
  - "`fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;`"
setup: |
  nlab php >/dev/null 2>&1 || true
checks:
  - name: PHP ran the right file
    run: curl -sS -m 10 http://shop.example.test/index.php 2>&1 | jq -r '.script_filename // "none"' 2>&1
    expect: /srv/php/index.php
    within: 30
  - name: The app identifies as php
    run: curl -sS -m 10 http://shop.example.test/index.php 2>&1 | jq -r '.app // "none"' 2>&1
    expect: php
solution: |
  nlab php
  sudo tee /etc/nginx/conf.d/site.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      root /srv/php;

      location / {
          try_files $uri $uri/ /index.php;
      }

      location ~ \.php$ {
          include fastcgi_params;
          fastcgi_pass unix:/run/php/php-fpm.sock;
          fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
