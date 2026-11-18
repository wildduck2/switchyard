---
id: responses-from-memcached
title: "Responses from memcached"
summary: "The memcached module is the odd one of the family: it does not pass a request to an application, it fetches a value from a memcached server by a key you build in $memcached_key and sends it as the body. A hit is a response with no back end touched; a miss is a 404 you catch with error_page and fall back to the real back end, the cache-aside pattern. memcached_gzip_flag turns a stored flag into Content-Encoding, memcached_next_upstream has its own small list where not_found never counts as a failure, and the Plus-only memcached_allow_upstream and memcached_bind_dynamic round out the set. The lab has no memcached, so you run a tiny python3 stand-in that speaks the get command."
minutes: 32
objectives:
  - "Serve a value straight from a cache with `memcached_pass` and a `$memcached_key` you set"
  - "Fall back to a real back end on a miss with `error_page 404 = @name`"
  - "Set `Content-Encoding: gzip` from a stored flag with `memcached_gzip_flag`"
  - "Read `memcached_next_upstream`'s own list, where `not_found` never counts as a failed attempt"
  - "Pin the source with `memcached_bind`, and name the Plus-only `memcached_allow_upstream` and `memcached_bind_dynamic`"
sources:
  - title: "nginx: Module ngx_http_memcached_module"
    url: https://nginx.org/en/docs/http/ngx_http_memcached_module.html
  - title: "nginx: memcached_pass"
    url: https://nginx.org/en/docs/http/ngx_http_memcached_module.html#memcached_pass
  - title: "nginx: memcached_gzip_flag"
    url: https://nginx.org/en/docs/http/ngx_http_memcached_module.html#memcached_gzip_flag
  - title: "nginx: memcached_next_upstream"
    url: https://nginx.org/en/docs/http/ngx_http_memcached_module.html#memcached_next_upstream
  - title: "nginx: error_page"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#error_page
  - title: "memcached: the text protocol"
    url: https://github.com/memcached/memcached/blob/master/doc/protocol.txt
---

## Fetching, not proxying

The other modules pass a request to an application and return its answer. The **memcached** module does something narrower: it reads one value from a [memcached](https://memcached.org/) server, by a key you give it, and sends that value as the response body. nginx does not put anything into memcached; something else, your application, has to have stored it first. So the module is a fast read path in front of a cache your app populates: a hit skips the application entirely.

The docs are blunt about the division of labour: "The key is set in the `$memcached_key` variable. A response should be put in memcached in advance by means external to nginx."

| Syntax | Default | Context |
| --- | --- | --- |
| `memcached_pass address;` | n/a | `location`, `if in location` |

[`memcached_pass`](https://nginx.org/en/docs/http/ngx_http_memcached_module.html#memcached_pass) sets the memcached server, a host and port, a `unix:` socket, or a server group, as the other `_pass` directives do. The key comes from `$memcached_key`, which you set yourself, usually from the URI.

The lab has no memcached server. Rather than install one, write a stand-in: memcached's text protocol is simple enough that a page of Python answers the one command nginx uses, `get`. On `get KEY`, the server replies `VALUE KEY FLAGS BYTES`, the data, and `END`, or just `END` for a miss.

```sh runnable
cat > ~/lab/memc.py <<'PY'
import gzip
import socketserver
import sys

STORE = {
    b"/greeting": (0, b"hello from the cache\n"),
    b"/page/home": (0, b"<h1>Home</h1>\n"),
    b"/gz/report": (2, gzip.compress(b"a gzipped report, straight from the cache\n")),
}


class Handler(socketserver.StreamRequestHandler):
    def handle(self):
        for raw in self.rfile:
            parts = raw.split()
            if not parts:
                continue
            if parts[0] == b"get":
                for key in parts[1:]:
                    item = STORE.get(key)
                    if item is not None:
                        flags, val = item
                        self.wfile.write(b"VALUE %s %d %d\r\n" % (key, flags, len(val)))
                        self.wfile.write(val + b"\r\n")
                self.wfile.write(b"END\r\n")
            elif parts[0] == b"quit":
                return
            else:
                self.wfile.write(b"ERROR\r\n")


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 11211
    Server(("127.0.0.1", port), Handler).serve_forever()
PY
echo wrote ~/lab/memc.py
```

- **`STORE`** holds three keyed values, each a `(flags, bytes)` pair. The keys are full URI paths, so nginx can key on `$uri`. `/gz/report` is stored gzip-compressed with the flag `2`.
- **`VALUE %s %d %d`** is the memcached reply line: the key, the flags, the byte count. nginx reads the byte count as the response's length.
- **`END`** ends the reply; a key not in `STORE` sends `END` with no `VALUE`, which nginx reads as a miss.

Start it and front it with nginx. A real deployment pairs the lookup with a back end for the misses, so start a back end too:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081

$ (python3 ~/lab/memc.py 11211 > ~/lab/memc.log 2>&1 &); i=0; until ss -Hltn '( sport = :11211 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ss -Hltn '( sport = :11211 )'
LISTEN 0      0          127.0.0.1:11211     0.0.0.0:*
```
<!-- capture: the memcached stand-in listening on 127.0.0.1:11211 -->

```sh runnable
sudo tee /etc/nginx/conf.d/memc.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;

    location / {
        set $memcached_key $uri;
        memcached_pass 127.0.0.1:11211;
        error_page 404 502 504 = @fallback;
    }

    location @fallback {
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

- **`set $memcached_key $uri;`** builds the lookup key from the request path. A common key for a cache populated by query is `set $memcached_key "$uri?$args";`.
- **`memcached_pass 127.0.0.1:11211;`** looks the key up.
- **`error_page 404 502 504 = @fallback;`** turns a miss (404) or a memcached failure (502/504) into an internal redirect to `@fallback`. The `=` makes the fallback's status replace the 404, so the client sees the back end's 200, not a 404 ([[serving-static-content]]).
- **`location @fallback`** is the real back end, reached only when the cache does not have the value.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://shop.example.test/greeting 2>/dev/null | grep -q cache || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo "== hit"; curl -sS -m 10 http://shop.example.test/greeting; echo "== miss"; curl -sS -m 10 http://shop.example.test/orders | jq -r '.app + " " + .path'
== hit
hello from the cache
== miss
app1 /orders
```
<!-- capture: /greeting is a cache hit from memcached; /orders is a miss that fell back to app1 -->

A request for `/greeting` found the value in the cache and returned it, never touching the back end. A request for `/orders` was not in the cache, so memcached answered a miss, nginx caught the 404 and sent the request to `@fallback`, and app1 answered. That is **cache-aside** reading: the cache serves what it has, the back end serves the rest (and, in a real app, would store it for next time).

## The gzip flag

memcached stores a small integer of **flags** beside each value, for the application's own use. nginx can read one bit of it to mark a value as gzip-compressed.

| Syntax | Default | Context |
| --- | --- | --- |
| `memcached_gzip_flag flag;` | n/a | `http`, `server`, `location` |

[`memcached_gzip_flag`](https://nginx.org/en/docs/http/ngx_http_memcached_module.html#memcached_gzip_flag) (since 1.3.6) "Enables the test for the flag presence in the memcached server response and sets the `Content-Encoding` response header field to `gzip` if the flag is set." The stored `/gz/report` has flag `2` and holds already-gzipped bytes; set `memcached_gzip_flag 2;` and nginx labels the response `Content-Encoding: gzip`:

```console runnable
$ sudo sed -i 's|set $memcached_key $uri;|&\n        memcached_gzip_flag 2;|' /etc/nginx/conf.d/memc.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ curl -sS -m 10 -D - -o /dev/null http://shop.example.test/gz/report | tr -d '\r' | grep -i '^content-encoding'; curl -sS -m 10 --compressed http://shop.example.test/gz/report
Content-Encoding: gzip
a gzipped report, straight from the cache
```
<!-- capture: the flag set Content-Encoding: gzip; curl --compressed decodes the stored gzip bytes -->

The value was stored compressed, the flag `2` told nginx so, and `Content-Encoding: gzip` let the client decompress it. nginx sent the bytes as they were, unchanged: it does not compress or decompress here (the `gunzip` module would, for a client that cannot; [[compression-and-response-filters]] covers that), it only labels what the flag says.

## memcached_next_upstream, and the rest

The memcached module keeps only the directives its narrow job needs. It has no response or request buffering, no temporary files, no `_param` to set; the value is the whole response. What it does share is a small set with the proxy twins:

| Syntax | Default | Context |
| --- | --- | --- |
| `memcached_next_upstream error \| timeout \| invalid_response \| not_found \| off ...;` | `error timeout` | `http`, `server`, `location` |
| `memcached_bind address [transparent] \| off;` | n/a | `http`, `server`, `location` |

[`memcached_next_upstream`](https://nginx.org/en/docs/http/ngx_http_memcached_module.html#memcached_next_upstream) decides when to try the next server of a group, with its own list, not the proxy one: `error`, `timeout`, `invalid_response`, `not_found` and `off`. The docs' key line: "`error`, `timeout` and `invalid_response` are always considered unsuccessful attempts, even if they are not specified in the directive. `not_found` is never considered an unsuccessful attempt." So a miss on one memcached node does not mark it down, which is right: a value simply is not there, and asking another node will not change that. [`memcached_bind`](https://nginx.org/en/docs/http/ngx_http_memcached_module.html#memcached_bind) is the usual source-address twin.

And the same Plus-only pair as the other modules, both from 1.29.3:

| Directive | What it does (Plus only) | The open-source way |
| --- | --- | --- |
| `memcached_allow_upstream string ...;` | Allows or denies the memcached connection per request | Pick the server before the request with a `map` or split groups |
| `memcached_bind_dynamic on \| off;` | Re-does the `memcached_bind` at each connection attempt | A fixed `memcached_bind` |

[`memcached_allow_upstream`](https://nginx.org/en/docs/http/ngx_http_memcached_module.html#memcached_allow_upstream) and [`memcached_bind_dynamic`](https://nginx.org/en/docs/http/ngx_http_memcached_module.html#memcached_bind_dynamic) carry the commercial-subscription note; memcached has no `_request_dynamic`.

One rule bites beginners: if `$memcached_key` is empty, nginx logs `the "$memcached_key" variable is not set` and errors. Always set it before `memcached_pass`.

```console runnable
$ sudo rm /etc/nginx/conf.d/memc.conf; sudo nginx -s reload; pkill -f '[m]emc.py'; echo stopped
stopped
```

```mistakes
- **Forgetting `set $memcached_key ...;`.** An empty key makes nginx log `the "$memcached_key" variable is not set` and return 500.
- **Expecting nginx to write to memcached.** The module only reads; the application must store the value first.
- **No `error_page` for a miss.** Without it, a cache miss is a bare 404 to the client instead of a fall-through to the back end.
- **`memcached_gzip_flag` on values that are not gzip.** It only labels the response; the stored bytes must actually be gzip, or the client gets a decode error.
- **Treating `not_found` as a server fault.** It never marks a node down; only `error`, `timeout` and `invalid_response` do.
```

## Practice

```quiz
id: mc-key
question: "What sets the key the memcached module looks up?"
options:
  - "The Host header"
  - text: "The `$memcached_key` variable, which you set, usually from `$uri`"
    correct: true
  - "memcached_pass"
  - "The request line automatically"
explain: "`set $memcached_key $uri;` is the usual line; an empty key is an error."
```

```quiz
id: mc-miss
question: "The key is not in memcached. What does the module return, and how do you fall back to the back end?"
options:
  - "500; there is no fallback"
  - text: "404, caught with `error_page 404 = @name;` that proxies to the back end"
    correct: true
  - "An empty 200"
  - "502, retried automatically"
explain: "A miss is a 404; error_page with `=` turns it into an internal redirect to a fallback, the cache-aside pattern."
```

```quiz
id: mc-notfound
question: "In `memcached_next_upstream`, how is `not_found` treated?"
options:
  - "Like an error: the node is marked down"
  - text: "It is never counted as an unsuccessful attempt"
    correct: true
  - "It retries every server"
  - "It returns 502"
explain: "A value simply is not there; error, timeout and invalid_response are the failures, always, even if unlisted."
```

```quiz
id: mc-gzip
question: "`memcached_gzip_flag 2;` and a value stored with flag 2. What does nginx do?"
options:
  - "Compresses the value before sending"
  - text: "Sets `Content-Encoding: gzip`, sending the stored bytes unchanged"
    correct: true
  - "Decompresses the value"
  - "Rejects the value"
explain: "The flag only labels the response; the stored value must already be gzip bytes."
```

```task
id: mc-cache-aside
title: Cache in front of a back end
goal: |
  A memcached stand-in is running on `127.0.0.1:11211` and back end `app1` on `127.0.0.1:8081` (the setup started both). Write `/etc/nginx/conf.d/cache.conf` with a server for `shop.example.test` on port 80 that looks each request path up in memcached with `memcached_pass`, keyed on the URI, and on a miss (or a memcached error) falls back to `app1` through a named location. A request for `/greeting` must return the cached body `hello from the cache`; a request for `/orders` (not cached) must be answered by `app1`. Reload.
hints:
  - "`set $memcached_key $uri;` then `memcached_pass 127.0.0.1:11211;`"
  - "`error_page 404 502 504 = @fallback;` and a `location @fallback { proxy_pass http://127.0.0.1:8081; }`"
setup: |
  nlab backends 1 >/dev/null 2>&1 || true
  cat > /home/learner/lab/memc.py <<'PY'
  import socketserver
  import sys

  STORE = {b"/greeting": (0, b"hello from the cache\n")}


  class Handler(socketserver.StreamRequestHandler):
      def handle(self):
          for raw in self.rfile:
              parts = raw.split()
              if not parts:
                  continue
              if parts[0] == b"get":
                  for key in parts[1:]:
                      item = STORE.get(key)
                      if item is not None:
                          flags, val = item
                          self.wfile.write(b"VALUE %s %d %d\r\n" % (key, flags, len(val)))
                          self.wfile.write(val + b"\r\n")
                  self.wfile.write(b"END\r\n")
              else:
                  self.wfile.write(b"END\r\n")


  class Server(socketserver.ThreadingTCPServer):
      allow_reuse_address = True
      daemon_threads = True


  if __name__ == "__main__":
      Server(("127.0.0.1", 11211), Handler).serve_forever()
  PY
  ss -Hltn '( sport = :11211 )' | grep -q . || (setsid python3 /home/learner/lab/memc.py >/home/learner/lab/memc.log 2>&1 &)
  i=0; until ss -Hltn '( sport = :11211 )' | grep -q . || [ $i -ge 60 ]; do i=$((i+1)); sleep 0.5; done
checks:
  - name: A cache hit returns the stored body
    run: curl -sS -m 10 http://shop.example.test/greeting 2>&1
    expect: hello from the cache
    within: 30
  - name: A miss falls back to app1
    run: curl -sS -m 10 http://shop.example.test/orders 2>&1 | jq -r '.app // "none"' 2>&1
    expect: app1
solution: |
  sudo tee /etc/nginx/conf.d/cache.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      location / {
          set $memcached_key $uri;
          memcached_pass 127.0.0.1:11211;
          error_page 404 502 504 = @fallback;
      }

      location @fallback {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
