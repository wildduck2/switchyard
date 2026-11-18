---
id: uwsgi-and-scgi
title: "uWSGI and SCGI"
summary: "Two more back end protocols, both near-twins of FastCGI. uwsgi is the native protocol of the uWSGI server, a compact binary packet with a four-byte header whose modifier fields pick the application type; uwsgi_pass speaks it, and uwsgi_params carries the request. SCGI is a simpler text protocol, a netstring of CONTENT_LENGTH-first headers, so simple that a few lines of python3 standard library serve it; scgi_pass speaks it. Both families mirror the FastCGI directives one for one, down to the same Plus-only trio. The lesson passes to the lab's uWSGI and to an SCGI app you write in ~/lab."
minutes: 36
objectives:
  - "Pass a request to uWSGI with `uwsgi_pass` and the `uwsgi_params` file, and read the uwsgi packet's `uwsgi_modifier1` and `uwsgi_modifier2`"
  - "Write a small python3 SCGI app in `~/lab` and pass to it with `scgi_pass` and the `scgi_params` file"
  - "Map every uwsgi_ and scgi_ header, body and bind directive to its FastCGI twin"
  - "Name the Plus-only `uwsgi_allow_upstream`, `scgi_allow_upstream` and their `_bind_dynamic` and `_request_dynamic` siblings"
sources:
  - title: "nginx: Module ngx_http_uwsgi_module"
    url: https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html
  - title: "nginx: uwsgi_pass"
    url: https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html#uwsgi_pass
  - title: "nginx: uwsgi_modifier1 and uwsgi_modifier2"
    url: https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html#uwsgi_modifier1
  - title: "nginx: Module ngx_http_scgi_module"
    url: https://nginx.org/en/docs/http/ngx_http_scgi_module.html
  - title: "nginx: scgi_pass"
    url: https://nginx.org/en/docs/http/ngx_http_scgi_module.html#scgi_pass
  - title: "The uwsgi protocol (modifier1/modifier2, packet header)"
    url: https://uwsgi-docs.readthedocs.io/en/latest/Protocol.html
  - title: "uWSGI: the nginx support docs"
    url: https://uwsgi-docs.readthedocs.io/en/latest/Nginx.html
  - title: "The SCGI protocol specification"
    url: https://python.ca/scgi/protocol.txt
---

## uwsgi

**uWSGI** is an application server, most used for Python but able to run many languages, and it has its own wire protocol, also called **uwsgi** (lower case, to the project's endless frustration). It is a compact binary packet: a four-byte header, then the request variables as length-prefixed key/value pairs. The header's first byte is `modifier1`, which picks the kind of application, and nginx sets it with directives rather than you encoding bytes.

`uwsgi_pass` and the rest are the FastCGI family with the prefix changed. The lab's uWSGI, from the `nginx-apps` add-on, runs a small Python WSGI app on a TCP port:

```console runnable
$ nlab uwsgi
uwsgi on 127.0.0.1:3031 (the uwsgi protocol), the app /usr/local/lib/nlab/lab-wsgi.py
```
<!-- capture: nlab's line for uWSGI; it listens on 127.0.0.1:3031 -->

| Syntax | Default | Context |
| --- | --- | --- |
| `uwsgi_pass [protocol://]address;` | n/a | `location`, `if in location` |
| `uwsgi_param parameter value [if_not_empty];` | `uwsgi_param HTTP_HOST $host$is_request_port$request_port;` | `http`, `server`, `location` |

[`uwsgi_pass`](https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html#uwsgi_pass) "Sets the protocol and address of a uwsgi server." The protocol is `uwsgi` by default, or `suwsgi` (since 1.5.8) for uwsgi over TLS, so `uwsgi_pass 127.0.0.1:3031;` and `uwsgi_pass uwsgi://127.0.0.1:3031;` are the same, and `uwsgi_pass suwsgi://host:3031;` adds TLS. [`uwsgi_param`](https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html#uwsgi_param) has the same built-in `HTTP_HOST` default as FastCGI. The distribution ships `uwsgi_params` to include:

```console runnable
$ cat /etc/nginx/uwsgi_params
uwsgi_param  QUERY_STRING       $query_string;
uwsgi_param  REQUEST_METHOD     $request_method;
uwsgi_param  CONTENT_TYPE       $content_type;
uwsgi_param  CONTENT_LENGTH     $content_length;

uwsgi_param  REQUEST_URI        $request_uri;
uwsgi_param  PATH_INFO          $document_uri;
uwsgi_param  DOCUMENT_ROOT      $document_root;
uwsgi_param  SERVER_PROTOCOL    $server_protocol;
uwsgi_param  REQUEST_SCHEME     $scheme;
uwsgi_param  HTTPS              $https if_not_empty;

uwsgi_param  REMOTE_ADDR        $remote_addr;
uwsgi_param  REMOTE_PORT        $remote_port;
uwsgi_param  SERVER_PORT        $server_port;
uwsgi_param  SERVER_NAME        $server_name;
```

Unlike the FastCGI file, this one maps `PATH_INFO` to `$document_uri` and sets no `SCRIPT_FILENAME`, because a WSGI app selects its code from `SCRIPT_NAME`/`PATH_INFO`, not a file path. Pass a request:

```sh runnable
sudo tee /etc/nginx/conf.d/uwsgi.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;

    location / {
        include uwsgi_params;
        uwsgi_pass 127.0.0.1:3031;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 'http://api.example.test/hello?x=1' 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 'http://api.example.test/hello?x=1' | jq '{app, method, path, query, host: .headers.Host}'
{
  "app": "uwsgi",
  "method": "GET",
  "path": "/hello",
  "query": "x=1",
  "host": "api.example.test"
}
```
<!-- capture: the WSGI app's JSON; path from PATH_INFO ($document_uri), query from QUERY_STRING, Host from HTTP_HOST -->

The app saw `PATH_INFO` of `/hello` (from `$document_uri`), the query string, and the `Host`. The `X-App: uwsgi` header the app sets marks the response as coming from uWSGI.

### The modifiers

| Syntax | Default | Context |
| --- | --- | --- |
| `uwsgi_modifier1 number;` | `0` | `http`, `server`, `location` |
| `uwsgi_modifier2 number;` | `0` | `http`, `server`, `location` |

[`uwsgi_modifier1`](https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html#uwsgi_modifier1) "Sets the value of the modifier1 field in the uwsgi packet header", and [`uwsgi_modifier2`](https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html#uwsgi_modifier2) the modifier2 field. In the [uwsgi protocol](https://uwsgi-docs.readthedocs.io/en/latest/Protocol.html), `modifier1` chooses the application type: `0` is a WSGI request, `5` PSGI (Perl), `7` Rack (Ruby), `14` CGI, and so on. The default `0` is what a Python WSGI app expects, which is why the lab needs no modifier set. You change it only for a non-WSGI uWSGI plugin; the project's own nginx docs call the old `uwsgi_modifier1 30` dynamic-app trick "a really ugly hack" and steer you to `SCRIPT_NAME`-based mounts instead. Set it explicitly to see the directive take the default:

```sh runnable
sudo tee /etc/nginx/conf.d/uwsgi.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;

    location / {
        include uwsgi_params;
        uwsgi_pass 127.0.0.1:3031;
        uwsgi_modifier1 0;
        uwsgi_modifier2 0;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

## SCGI

**SCGI** (Simple Common Gateway Interface) is the plainest of the three. The [specification](https://python.ca/scgi/protocol.txt) is one page: the request headers are sent as a **netstring** (a length, a colon, the bytes, a comma), the first header must be `CONTENT_LENGTH`, and there must be a header `SCGI` with the value `1`; names and values are separated by null bytes. It is so simple that a handful of Python standard-library lines serve it, which is how this lesson gets an SCGI back end with no extra package. Write one in `~/lab`:

```sh runnable
cat > ~/lab/scgi_app.py <<'PY'
import json
import socketserver
import sys


def read_netstring(rf):
    length = b""
    while True:
        c = rf.read(1)
        if not c:
            return None
        if c == b":":
            break
        length += c
    data = rf.read(int(length))
    rf.read(1)  # the trailing comma
    return data


class Handler(socketserver.StreamRequestHandler):
    def handle(self):
        blob = read_netstring(self.rfile)
        if blob is None:
            return
        fields = blob.split(b"\x00")
        env = {}
        i = 0
        while i + 1 < len(fields):
            env[fields[i].decode("latin1")] = fields[i + 1].decode("latin1")
            i += 2
        n = int(env.get("CONTENT_LENGTH") or 0)
        body = self.rfile.read(n) if n else b""
        out = {
            "app": "scgi",
            "method": env.get("REQUEST_METHOD", ""),
            "path": env.get("DOCUMENT_URI", ""),
            "query": env.get("QUERY_STRING", ""),
            "scgi": env.get("SCGI", ""),
            "server_protocol": env.get("SERVER_PROTOCOL", ""),
            "host": env.get("HTTP_HOST", ""),
            "body_bytes": len(body),
        }
        payload = (json.dumps(out) + "\n").encode()
        self.wfile.write(b"Status: 200 OK\r\n")
        self.wfile.write(b"Content-Type: application/json\r\n")
        self.wfile.write(b"X-App: scgi\r\n\r\n")
        self.wfile.write(payload)


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 4000
    Server(("127.0.0.1", port), Handler).serve_forever()
PY
echo wrote ~/lab/scgi_app.py
```

- **`read_netstring`** reads the length up to the colon, then that many bytes, then the trailing comma: the netstring the SCGI module sends.
- **`fields = blob.split(b"\x00")`** splits the null-separated header block into alternating names and values.
- **`CONTENT_LENGTH`** is read to know the body size; the SCGI module always sends it first, even for a GET (as `0`).
- **The response** is a `Status:` header, a `Content-Type`, an `X-App` and the JSON. The SCGI module reads the `Status` header for the response code, exactly as it would from a CGI script.

Start it on port 4000 in the background and point nginx at it:

```console runnable
$ (python3 ~/lab/scgi_app.py 4000 > ~/lab/scgi.log 2>&1 &); i=0; until ss -Hltn '( sport = :4000 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ss -Hltn '( sport = :4000 )'
LISTEN 0      0          127.0.0.1:4000      0.0.0.0:*
```
<!-- capture: the SCGI app listening on 127.0.0.1:4000 -->

```sh runnable
sudo tee /etc/nginx/conf.d/scgi.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;

    location / {
        include scgi_params;
        scgi_pass 127.0.0.1:4000;
    }
}
EOF
```

| Syntax | Default | Context |
| --- | --- | --- |
| `scgi_pass address;` | n/a | `location`, `if in location` |
| `scgi_param parameter value [if_not_empty];` | `scgi_param HTTP_HOST $host$is_request_port$request_port;` | `http`, `server`, `location` |

[`scgi_pass`](https://nginx.org/en/docs/http/ngx_http_scgi_module.html#scgi_pass) "Sets the address of an SCGI server", a host and port or a `unix:` socket, exactly as `fastcgi_pass` does. [`scgi_param`](https://nginx.org/en/docs/http/ngx_http_scgi_module.html#scgi_param) has the same `HTTP_HOST` default, and `scgi_params` is the file to include; it sets `SCGI 1`, which the protocol requires, and the module adds `CONTENT_LENGTH` itself.

```console runnable
$ cat /etc/nginx/scgi_params
scgi_param  REQUEST_METHOD     $request_method;
scgi_param  REQUEST_URI        $request_uri;
scgi_param  QUERY_STRING       $query_string;
scgi_param  CONTENT_TYPE       $content_type;

scgi_param  DOCUMENT_URI       $document_uri;
scgi_param  DOCUMENT_ROOT      $document_root;
scgi_param  SCGI               1;

scgi_param  SERVER_PROTOCOL    $server_protocol;
scgi_param  REQUEST_SCHEME     $scheme;
scgi_param  HTTPS              $https if_not_empty;

scgi_param  REMOTE_ADDR        $remote_addr;
scgi_param  REMOTE_PORT        $remote_port;
scgi_param  SERVER_PORT        $server_port;
scgi_param  SERVER_NAME        $server_name;
```
<!-- capture: the scgi_params file as the nginx.org package ships it; SCGI is set to 1 -->

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 'http://static.example.test/page?n=2' 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 'http://static.example.test/page?n=2' | jq '{app, path, query, scgi, host}'
{
  "app": "scgi",
  "path": "/page",
  "query": "n=2",
  "scgi": "1",
  "host": "static.example.test"
}
```
<!-- capture: the python SCGI app answered; SCGI=1 came from scgi_params, path from DOCUMENT_URI -->

Thirty lines of standard library, and nginx proxies to it like any back end. The `scgi` field, `1`, is the protocol marker the module sent; `path` is `DOCUMENT_URI`; `host` is the `HTTP_HOST` default.

## The twins

Everything else in both modules is the FastCGI family under a new prefix, same syntax, same defaults, same meaning:

| FastCGI | uwsgi | SCGI | What it does |
| --- | --- | --- | --- |
| `fastcgi_hide_header` | `uwsgi_hide_header` | `scgi_hide_header` | Hide more response fields; `Status` and `X-Accel-*` are hidden already |
| `fastcgi_pass_header` | `uwsgi_pass_header` | `scgi_pass_header` | Let an otherwise-hidden field through |
| `fastcgi_pass_request_body` | `uwsgi_pass_request_body` | `scgi_pass_request_body` | Whether the request body is sent (`on`) |
| `fastcgi_pass_request_headers` | `uwsgi_pass_request_headers` | `scgi_pass_request_headers` | Whether the request's headers are sent (`on`) |
| `fastcgi_bind` | `uwsgi_bind` | `scgi_bind` | Pin the source address of the connection |

[`uwsgi_hide_header`](https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html#uwsgi_hide_header) and [`scgi_hide_header`](https://nginx.org/en/docs/http/ngx_http_scgi_module.html#scgi_hide_header), [`uwsgi_pass_header`](https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html#uwsgi_pass_header) and [`scgi_pass_header`](https://nginx.org/en/docs/http/ngx_http_scgi_module.html#scgi_pass_header), [`uwsgi_pass_request_body`](https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html#uwsgi_pass_request_body)/[`scgi_pass_request_body`](https://nginx.org/en/docs/http/ngx_http_scgi_module.html#scgi_pass_request_body), [`uwsgi_pass_request_headers`](https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html#uwsgi_pass_request_headers)/[`scgi_pass_request_headers`](https://nginx.org/en/docs/http/ngx_http_scgi_module.html#scgi_pass_request_headers), and [`uwsgi_bind`](https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html#uwsgi_bind)/[`scgi_bind`](https://nginx.org/en/docs/http/ngx_http_scgi_module.html#scgi_bind) each read word for word like their FastCGI twin. The buffering, timeout, temporary-file and retry twins, `uwsgi_read_timeout`, `scgi_buffering`, `uwsgi_next_upstream` and the rest, are all in [[buffering-timeouts-and-errors]]'s map, and the uwsgi, SCGI and FastCGI caches are the twins of the proxy cache in [[caching-in-depth]].

And the same Plus-only trio, each added in 1.29.3 with the commercial-subscription note:

| FastCGI | uwsgi | SCGI |
| --- | --- | --- |
| `fastcgi_allow_upstream` | `uwsgi_allow_upstream` | `scgi_allow_upstream` |
| `fastcgi_bind_dynamic` | `uwsgi_bind_dynamic` | `scgi_bind_dynamic` |
| `fastcgi_request_dynamic` | `uwsgi_request_dynamic` | `scgi_request_dynamic` |

[`uwsgi_allow_upstream`](https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html#uwsgi_allow_upstream) and [`scgi_allow_upstream`](https://nginx.org/en/docs/http/ngx_http_scgi_module.html#scgi_allow_upstream), [`uwsgi_bind_dynamic`](https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html#uwsgi_bind_dynamic)/[`scgi_bind_dynamic`](https://nginx.org/en/docs/http/ngx_http_scgi_module.html#scgi_bind_dynamic) and [`uwsgi_request_dynamic`](https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html#uwsgi_request_dynamic)/[`scgi_request_dynamic`](https://nginx.org/en/docs/http/ngx_http_scgi_module.html#scgi_request_dynamic) are NGINX Plus only, with the same open-source ways round them as the FastCGI three in the first lesson.

```console runnable
$ sudo rm /etc/nginx/conf.d/uwsgi.conf /etc/nginx/conf.d/scgi.conf; sudo nginx -s reload; pkill -f '[s]cgi_app.py'; echo stopped
stopped
```

```mistakes
- **Setting `uwsgi_modifier1` to a non-zero value for a WSGI app.** `0` is WSGI; a wrong modifier makes uWSGI mis-read the packet.
- **Forgetting `include uwsgi_params;` or `include scgi_params;`.** Without the file, the back end gets only `HTTP_HOST` and misses `REQUEST_METHOD`, `QUERY_STRING` and the rest.
- **An SCGI back end that does not send `CONTENT_LENGTH` first.** The protocol requires it; nginx's module always sends it, but a hand-written app must read it.
- **Expecting `scgi_pass` to take a protocol scheme.** Only `uwsgi_pass` does (`uwsgi://`, `suwsgi://`); `scgi_pass` and `fastcgi_pass` take a bare address.
```

## Practice

```quiz
id: us-uwsgi-pass
question: "What is the difference between `uwsgi_pass uwsgi://host:3031;` and `uwsgi_pass suwsgi://host:3031;`?"
options:
  - "suwsgi uses UDP"
  - text: "suwsgi is uwsgi over TLS"
    correct: true
  - "suwsgi is for Python 2"
  - "There is none"
explain: "The suwsgi scheme (since 1.5.8) wraps the uwsgi protocol in TLS."
```

```quiz
id: us-modifier
question: "A Python WSGI app behind nginx. What should `uwsgi_modifier1` be?"
options:
  - text: "0, the WSGI value, which is also the default"
    correct: true
  - "5, the PSGI value"
  - "14, the CGI value"
  - "30"
explain: "modifier1 picks the application type; 0 is WSGI, so the default needs no change."
```

```quiz
id: us-scgi-first
question: "Which header must come first in an SCGI request, and which fixed header must be present?"
options:
  - "HTTP_HOST first, SERVER_NAME present"
  - text: "CONTENT_LENGTH first, and SCGI with value 1 present"
    correct: true
  - "SCGI first, CONTENT_TYPE present"
  - "REQUEST_METHOD first, HTTPS present"
explain: "The SCGI spec requires CONTENT_LENGTH first and an SCGI=1 header; nginx sends CONTENT_LENGTH, scgi_params sets SCGI."
```

```quiz
id: us-twins
question: "Which directive stops nginx sending the request's own headers to an SCGI back end?"
options:
  - "scgi_hide_header"
  - text: "scgi_pass_request_headers off"
    correct: true
  - "scgi_param"
  - "scgi_bind"
explain: "scgi_pass_request_headers is the SCGI twin of fastcgi_pass_request_headers, default on."
```

```task
id: us-scgi-serve
title: Proxy to a hand-written SCGI app
goal: |
  A small SCGI app is already running on `127.0.0.1:4000` (the setup started it). Write `/etc/nginx/conf.d/scgi.conf` with a server for `static.example.test` on port 80 that passes every request to it with `scgi_pass` and the `scgi_params` file, so a request answers with the app's JSON (`"app": "scgi"`). Reload.
hints:
  - "`location / { include scgi_params; scgi_pass 127.0.0.1:4000; }`"
  - "`scgi_params` is in `/etc/nginx`, beside `nginx.conf`."
setup: |
  cat > /home/learner/lab/scgi_app.py <<'PY'
  import json
  import socketserver
  import sys


  def read_netstring(rf):
      length = b""
      while True:
          c = rf.read(1)
          if not c:
              return None
          if c == b":":
              break
          length += c
      data = rf.read(int(length))
      rf.read(1)
      return data


  class Handler(socketserver.StreamRequestHandler):
      def handle(self):
          blob = read_netstring(self.rfile)
          if blob is None:
              return
          fields = blob.split(b"\x00")
          env = {}
          i = 0
          while i + 1 < len(fields):
              env[fields[i].decode("latin1")] = fields[i + 1].decode("latin1")
              i += 2
          n = int(env.get("CONTENT_LENGTH") or 0)
          if n:
              self.rfile.read(n)
          out = {"app": "scgi", "path": env.get("DOCUMENT_URI", ""), "scgi": env.get("SCGI", "")}
          payload = (json.dumps(out) + "\n").encode()
          self.wfile.write(b"Status: 200 OK\r\nContent-Type: application/json\r\nX-App: scgi\r\n\r\n")
          self.wfile.write(payload)


  class Server(socketserver.ThreadingTCPServer):
      allow_reuse_address = True
      daemon_threads = True


  if __name__ == "__main__":
      Server(("127.0.0.1", 4000), Handler).serve_forever()
  PY
  ss -Hltn '( sport = :4000 )' | grep -q . || (setsid python3 /home/learner/lab/scgi_app.py >/home/learner/lab/scgi.log 2>&1 &)
  i=0; until ss -Hltn '( sport = :4000 )' | grep -q . || [ $i -ge 60 ]; do i=$((i+1)); sleep 0.5; done
checks:
  - name: The SCGI app answered through nginx
    run: curl -sS -m 10 http://static.example.test/page 2>&1 | jq -r '.app // "none"' 2>&1
    expect: scgi
    within: 30
  - name: The SCGI marker is set
    run: curl -sS -m 10 http://static.example.test/page 2>&1 | jq -r '.scgi // "none"' 2>&1
    expect: "1"
solution: |
  sudo tee /etc/nginx/conf.d/scgi.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;

      location / {
          include scgi_params;
          scgi_pass 127.0.0.1:4000;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
