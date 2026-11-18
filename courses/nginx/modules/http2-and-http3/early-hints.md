---
id: early-hints
title: "Early hints instead of server push"
summary: "HTTP/2 server push sent files the browser had not asked for, often ones it already had, and nginx removed it in 1.25.1. Its replacement is 103 Early Hints: while the application builds a page, it tells the browser which files to start fetching, and the browser decides. nginx 1.29.0 passes a back end's 103 with the early_hints directive; send it only to HTTP/2 and HTTP/3 navigations with the documented map, see what HTTP/1.1 clients get, and compare HTTP/2, HTTP/3, Alt-Svc, 0-RTT and early hints across Apache httpd, HAProxy, Caddy, Traefik, Envoy and the CDNs."
minutes: 35
objectives:
  - "Say what HTTP/2 server push did, why browsers and nginx (1.25.1) dropped it, and what `http2_push`, `http2_push_preload` and `http2_max_concurrent_pushes` do now"
  - "Explain 103 Early Hints and what a browser does with its Link headers"
  - "Pass a back end's 103 with `early_hints` (1.29.0), with the documented map on `Sec-Fetch-Mode` and `$http2$http3`"
  - "See the 103 arrive before the page with curl, and what HTTP/1.1 clients and other requests get"
  - "Compare HTTP/2, HTTP/3, Alt-Svc, 0-RTT and early hints in Apache httpd, HAProxy, Caddy, Traefik, Envoy, Cloudflare and CloudFront"
sources:
  - title: "nginx: early_hints"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#early_hints
  - title: "nginx: http2_push (obsolete since 1.25.1)"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html#http2_push
  - title: "nginx: http2_push_preload"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html#http2_push_preload
  - title: "nginx: http2_max_concurrent_pushes"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html#http2_max_concurrent_pushes
  - title: "nginx: CHANGES (push removed in 1.25.1, early_hints in 1.29.0)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: src/http/ngx_http_upstream.c (passing early hints)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
  - title: "nginx source: src/http/ngx_http_header_filter_module.c (the 103 status line)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_header_filter_module.c
  - title: "RFC 8297: An HTTP Status Code for Indicating Hints"
    url: https://www.rfc-editor.org/rfc/rfc8297.html
  - title: "Chrome for Developers: Removing HTTP/2 Server Push from Chrome"
    url: https://developer.chrome.com/blog/removing-push
  - title: "Chrome for Developers: Faster page loads using server think-time with Early Hints"
    url: https://developer.chrome.com/docs/web-platform/early-hints
  - title: "Python: http.server"
    url: https://docs.python.org/3/library/http.server.html
  - title: "Apache httpd: mod_http2"
    url: https://httpd.apache.org/docs/2.4/mod/mod_http2.html
  - title: "HAProxy 3.2 configuration manual (alpn, allow-0rtt, quic-force-retry, early-hint)"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy: HTTP/2 and HTTP/3 support"
    url: https://www.haproxy.com/documentation/haproxy-configuration-tutorials/protocol-support/http/
  - title: "HAProxy: Announcing HAProxy 2.6 (HTTP/3 over QUIC)"
    url: https://www.haproxy.com/blog/announcing-haproxy-2-6
  - title: "Caddy: global options (servers, protocols, 0rtt)"
    url: https://caddyserver.com/docs/caddyfile/options
  - title: "Caddy source: modules/caddyhttp/server.go (the Alt-Svc header)"
    url: https://github.com/caddyserver/caddy/blob/master/modules/caddyhttp/server.go
  - title: "Traefik: EntryPoints (http2 and http3)"
    url: https://doc.traefik.io/traefik/reference/install-configuration/entrypoints/
  - title: "Envoy: HTTP/3 overview"
    url: https://github.com/envoyproxy/envoy/blob/main/docs/root/intro/arch_overview/http/http3.rst
  - title: "Cloudflare: HTTP/3 (with QUIC)"
    url: https://developers.cloudflare.com/speed/optimization/protocol/http3/
  - title: "Cloudflare: HTTP/2 to origin"
    url: https://developers.cloudflare.com/speed/optimization/protocol/http2-to-origin/
  - title: "Cloudflare: Early Hints"
    url: https://developers.cloudflare.com/cache/advanced-configuration/early-hints/
  - title: "Amazon CloudFront: distribution settings (supported HTTP versions)"
    url: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/DownloadDistValuesGeneral.html
resources:
  - title: "MDN: 103 Early Hints"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Status/103
    kind: reference
    note: "Browser support and examples of Link headers in a 103."
---

## Server push, and why it went

HTTP/2 let a server send a response nobody asked for. With a page's HEADERS, the server could send a PUSH_PROMISE frame, "here is `/style.css` too", and the stylesheet on a stream of its own, saving the round trip in which the browser would have read the page and asked. nginx had it from 1.13.9: `http2_push /static/css/main.css;` pushed a file with every response of a location, and `http2_push_preload on;` turned the back end's `Link: <...>; rel=preload` headers into pushes.

It mostly did not pay. The server cannot know what the browser already has, so it pushed files that were in the cache, using the bandwidth the page needed. [Removing HTTP/2 Server Push from Chrome](https://developer.chrome.com/blog/removing-push): only "1.25% of HTTP/2 sites" used it, measurements showed no clear gain and often losses, and Chrome 106 turned it off by default; many HTTP/3 clients and servers never implemented it. The [CHANGES](https://nginx.org/en/CHANGES) entry for 1.25.1: "Change: HTTP/2 server push support has been removed."

The three directives are still accepted, and do nothing:

| Directive | Was | Now |
| --- | --- | --- |
| `http2_push uri \| off;` (1.13.9) | push `uri` with the response | "obsolete since version 1.25.1. The early_hints directive can be used instead." |
| `http2_push_preload on \| off;` (1.13.9) | turn preload `Link` headers into pushes | obsolete since 1.25.1 |
| `http2_max_concurrent_pushes number;` (1.13.9) | at most 10 pushes at once per connection | obsolete since 1.25.1 |

```console runnable
$ printf 'http2_push_preload on;\nhttp2_max_concurrent_pushes 10;\nhttp2_push /style.css;\n' | sudo tee /etc/nginx/conf.d/push.conf > /dev/null; sudo nginx -t 2>&1 | grep warn; sudo rm /etc/nginx/conf.d/push.conf
nginx: [warn] the "http2_push_preload" directive is obsolete, ignored in /etc/nginx/conf.d/push.conf:1
nginx: [warn] the "http2_max_concurrent_pushes" directive is obsolete, ignored in /etc/nginx/conf.d/push.conf:2
nginx: [warn] the "http2_push" directive is obsolete, ignored in /etc/nginx/conf.d/push.conf:3
```

"Obsolete, ignored": unlike the timeouts of the previous lesson, they have no replacement to name in the warning. A configuration copied from 2018 keeps loading and pushes nothing.

## 103 Early Hints

[RFC 8297](https://www.rfc-editor.org/rfc/rfc8297.html) does the useful half of push without the guessing. An application that needs time to build a page, say 300 milliseconds of database queries, knows at once which stylesheet and scripts the page will use. It sends an informational response first, status 103, with `Link` headers naming them, then the real response when it is ready:

```
HTTP/1.1 103 Early Hints
Link: </style.css>; rel=preload; as=style

HTTP/1.1 200 OK
Content-Type: text/html
...
```

The browser starts fetching `/style.css` during those 300 milliseconds, or does nothing if it has it cached: the browser decides, which is what push got wrong. [Chrome's guide](https://developer.chrome.com/docs/web-platform/early-hints) adds the limits that shape the configuration below: Chrome supports early hints since version 103, honours only `preload` and `preconnect`, uses them only for navigations (a page being opened, not the files it loads), and the guide recommends sending them only over HTTP/2 and HTTP/3, as some HTTP/1.1 clients do not handle an informational response before the real one. If the final response is a redirect to another origin, the hinted files are thrown away.

## early_hints

nginx does not write 103s of its own: it does not know what a page will need. It passes the back end's. CHANGES for 1.29.0: "Feature: support for response code 103 from proxy and gRPC backends; the "early_hints" directive."

[`early_hints`](https://nginx.org/en/docs/http/ngx_http_core_module.html#early_hints) "Defines conditions under which the 103 (Early Hints) response will be passed to a client. If at least one value of the string parameters is not empty and is not equal to "0" then the response will be passed":

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `early_hints string ...;` | none | `http`, `server`, `location` | 1.29.0 |

The page's example:

```nginx
map $http_sec_fetch_mode $early_hints {
    navigate $http2$http3;
}

server {
    ...
    location / {
        early_hints $early_hints;
        proxy_pass http://example.com;
    }
}
```

- **`$http_sec_fetch_mode`**: the `Sec-Fetch-Mode` request header, which browsers send with every request: `navigate` for a page being opened, `no-cors` or `cors` for the files a page loads.
- **`navigate $http2$http3;`**: for navigations, the map's value is the two variables run together: `h2` over HTTP/2, `h3` over HTTP/3, and empty over HTTP/1.x. Every other request gets the map's default, empty, since there is none.
- **`early_hints $early_hints;`**: so a 103 is passed for a navigation over HTTP/2 or HTTP/3, the two conditions of Chrome's guide, and dropped otherwise.

And: "103 (Early Hints) responses received from an upstream server are passed to a client as is, without interpretation." From nginx's source:

- **No `early_hints`, no 103**: without the directive, nginx reads the back end's 103 and drops it ([ngx_http_upstream.c](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c)).
- **The headers of a 103** go to the client except those `proxy_hide_header` hides, and all the 103s of one response together may be at most `proxy_buffer_size`; more is "upstream sent too big early hints", at `info`.
- **HTTP/1.0 clients never get one**, whatever the condition says, and an HTTP/1.1 client gets the status line `HTTP/1.1 103 Early Hints` ([ngx_http_header_filter_module.c](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_header_filter_module.c)).
- **gRPC back ends** count too, through `grpc_pass` ([[grpc-and-http2-backends]]).
- Bugs fixed since: a 103 that could be held in a buffer over HTTP/2 (1.29.1), and the processing of 103s from a proxied back end (1.29.8).

## A back end that hints

Python's `http.server` can send a 103 with `send_response_only`, which writes a status line without the `Server` and `Date` headers `send_response` adds:

```sh runnable
cat > ~/lab/hints.py <<'EOF'
import http.server, sys, time

LINK = "</style.css>; rel=preload; as=style"
PAGE = b"<!doctype html>\n<link rel=stylesheet href=/style.css>\n<h1>shop</h1>\n"

class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        self.send_response_only(103)
        self.send_header("Link", LINK)
        self.end_headers()
        time.sleep(0.3)
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(PAGE)))
        self.send_header("Link", LINK)
        self.end_headers()
        self.wfile.write(PAGE)

    def log_message(self, *args):
        pass

http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
EOF
```

- **`protocol_version = "HTTP/1.1"`**: informational responses exist only from HTTP/1.1 on, and nginx talks HTTP/1.1 to back ends.
- **`send_response_only(103)`** and **`end_headers()`**: the 103 with one `Link` header, sent at once.
- **`time.sleep(0.3)`** stands for the time an application takes to build the page.
- **The 200** carries the same `Link` header, for clients that ignored the hint.
- **`log_message`** returning nothing keeps the server quiet.

Start it in the background, on a port nothing else in the lab uses, and look at it directly:

```console runnable
$ setsid python3 ~/lab/hints.py 8070 > ~/lab/hints.log 2>&1 < /dev/null & i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8070/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - -o /dev/null http://127.0.0.1:8070/ | tr -d '\r'
HTTP/1.1 103 Early Hints
Link: </style.css>; rel=preload; as=style

HTTP/1.1 200 OK
Server: BaseHTTP/0.6 Python/3.13.7
Date: Mon, 16 Nov 2026 12:00:00 GMT
Content-Type: text/html
Content-Length: 68
Link: </style.css>; rel=preload; as=style

```
<!-- capture: the 103 and the 200; Python's version in Server and the date vary -->

- **`setsid ... &`** starts it in a session of its own, detached from the terminal, with its output in `~/lab/hints.log`; the reset between lessons ends it.
- **`-D -`** writes every response head curl receives to standard output, the 103 included, and **`tr -d '\r'`** drops the carriage returns.

## nginx in front

```console runnable
$ nlab cert shop.example.test
/home/learner/lab/certs/shop.example.test.crt and shop.example.test.key for shop.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

```sh runnable
sudo tee /etc/nginx/conf.d/hints.conf > /dev/null <<'EOF'
map $http_sec_fetch_mode $early_hints {
    navigate $http2$http3;
}

server {
    listen 443 ssl;
    server_name shop.example.test;
    ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;
    http2 on;

    location / {
        early_hints $early_hints;
        proxy_pass http://127.0.0.1:8070;
    }

    location /any/ {
        early_hints 1;
        proxy_pass http://127.0.0.1:8070;
    }
}
EOF
```

- **`location /`** follows the docs: hints for HTTP/2 and HTTP/3 navigations only.
- **`location /any/`**, with the constant `1`, passes them to every request, to see what an HTTP/1.1 client gets. The back end answers any path the same way.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://shop.example.test/ 2>/dev/null | grep -q '<h1>shop' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in --http2 --http1.1; do echo "== $p, navigate"; curl -sS -m 10 $p -H 'Sec-Fetch-Mode: navigate' -D - -o /dev/null https://shop.example.test/ | tr -d '\r' | grep -i -E '^(HTTP|link)'; done; echo "== --http2, a stylesheet"; curl -sS -m 10 -H 'Sec-Fetch-Mode: no-cors' -D - -o /dev/null https://shop.example.test/ | tr -d '\r' | grep -E '^HTTP'
== --http2, navigate
HTTP/2 103
link: </style.css>; rel=preload; as=style
HTTP/2 200
link: </style.css>; rel=preload; as=style
== --http1.1, navigate
HTTP/1.1 200 OK
Link: </style.css>; rel=preload; as=style
== --http2, a stylesheet
HTTP/2 200
```
<!-- capture: the 103 only for the HTTP/2 navigation -->

- **`-H 'Sec-Fetch-Mode: navigate'`**: curl sends no such header by itself; this makes it look like a browser opening the page.
- **HTTP/2 and navigate**: the 103, with the back end's `Link` header in HTTP/2's lower case, then the 200.
- **HTTP/1.1 and navigate**: `$http2$http3` is empty, so nginx dropped the 103; the `Link` on the 200 is still there.
- **`no-cors`**, as a browser sends for a stylesheet: not a navigation, no 103.

Does the hint really come early? `--trace-time` puts a clock on curl's verbose lines:

```console runnable
$ curl -sS -m 10 --trace-time -v -H 'Sec-Fetch-Mode: navigate' -o /dev/null https://shop.example.test/ 2>&1 | grep -E '< HTTP/2 (103|200)'
12:00:00.104381 < HTTP/2 103
12:00:00.405112 < HTTP/2 200
```
<!-- capture: the 103 about 0.3 s before the 200 -->

Three tenths of a second, the back end's thinking time, in which a browser fetches the stylesheet. And what an HTTP/1.1 client meets when the condition is always true:

```console runnable
$ curl -sS -m 10 --http1.1 -D - -o /dev/null https://shop.example.test/any/ | tr -d '\r' | grep -i -E '^(HTTP|link)'; tail -n 1 /var/log/nginx/access.log | cut -d '"' -f 2,3
HTTP/1.1 103 Early Hints
Link: </style.css>; rel=preload; as=style
HTTP/1.1 200 OK
Link: </style.css>; rel=preload; as=style
GET /any/ HTTP/1.1" 200 68
```
<!-- capture: nginx's own 103 status line over HTTP/1.1, and the access log line with the final status -->

- **`HTTP/1.1 103 Early Hints`**: nginx's status line; curl handles it, an old client might take it for the response.
- **The access log** records the final response, `200` and its 68 bytes: the 103 is not a response of its own there.

Where early hints come from in service: an application or framework that can send a 103, or a CDN that sends them for you (below). nginx's job is to let them through to the clients that use them.

```mistakes
- **Keeping `http2_push` and expecting pushes.** It is ignored since 1.25.1; send 103s from the application and pass them with `early_hints`.
- **Expecting nginx to make the 103.** It passes the back end's; with nothing from the back end there is nothing to pass.
- **Forgetting `early_hints`.** Without it nginx drops the back end's 103.
- **`early_hints 1;` for every request.** HTTP/1.1 clients get informational responses some cannot handle, and stylesheets and images get hints nobody uses; the documented map limits them to HTTP/2 and HTTP/3 navigations.
- **Hinting files that cannot be cached.** The browser fetches them twice.
- **Hiding the header you hint with.** A `proxy_hide_header Link;` removes it from the 103 as well.
```

## How others do it

| | HTTP/2 | HTTP/3 | Advertising HTTP/3 | 0-RTT | 103 Early Hints |
| --- | --- | --- | --- | --- | --- |
| **nginx** | `http2 on;` per server (1.25.1); h2c by prior knowledge | `listen 443 quic reuseport;` since 1.25.0, the module still marked experimental | `add_header Alt-Svc ...` by hand | `ssl_early_data on;`, off by default; replay is the application's: `$ssl_early_data`, 425 | passes a back end's with `early_hints` (1.29.0); makes none |
| **Apache httpd** | mod_http2: `Protocols h2 http/1.1`; `h2c` for cleartext, with `H2Direct` for prior knowledge | none: httpd 2.4's docs have no HTTP/3 | n/a | n/a | makes them from configuration: `H2EarlyHints on` and `H2EarlyHint Link "..."` (2.4.58); `H2Push` is still documented |
| **HAProxy** | `alpn h2,http/1.1` on the bind line, the default on recent versions; `proto h2` for h2c | `bind quic4@:443 ssl crt ... alpn h3`; QUIC since 2.6, experimental there | `http-response set-header alt-svc "h3=\":443\";ma=900;"` | `allow-0rtt` on the bind, off by default; `wait-for-handshake` for unsafe requests | makes them from rules: `http-request early-hint Link "..."` |
| **Caddy** | on by default | on by default: `protocols h1 h2 h3` | sends Alt-Svc itself | on by default for QUIC listeners; `0rtt off` | n/a |
| **Traefik** | on; `http2.maxConcurrentStreams` 250 | `http3` on a TLS entryPoint, the same port in UDP | itself; `http3.advertisedPort` sets the port it names | n/a | n/a |
| **Envoy** | the HTTP connection manager's HTTP/2 codec | a UDP listener with `quic_options`, `QuicDownstreamTransport` and the HTTP/3 codec; BPF routing by default with several worker threads | an `alt-svc` header added on the TCP listener's responses | n/a | n/a |
| **Cloudflare** | to visitors; to the origin HTTP/2 by default, HTTP/1.1 if the origin lacks it | a toggle per zone, at the edge only: "HTTP/3 connection to the origin is not yet supported" | itself | n/a | makes them: caches the origin's preload and preconnect `Link` headers and sends a 103 on later requests, over HTTP/2 and HTTP/3 only |
| **CloudFront** | for viewers with TLS 1.2 and SNI | for viewers with TLS 1.3 and SNI, with connection migration | itself, or an HTTPS DNS record through Route 53 | n/a | n/a |

A dash means the documents read for this lesson say nothing about it. Sources: Apache's [mod_http2](https://httpd.apache.org/docs/2.4/mod/mod_http2.html); HAProxy's [configuration manual](https://docs.haproxy.org/3.2/configuration.html), its [HTTP/2 and HTTP/3 tutorial](https://www.haproxy.com/documentation/haproxy-configuration-tutorials/protocol-support/http/) and the [2.6 announcement](https://www.haproxy.com/blog/announcing-haproxy-2-6), a vendor's own blog; Caddy's [global options](https://caddyserver.com/docs/caddyfile/options) and its [server.go](https://github.com/caddyserver/caddy/blob/master/modules/caddyhttp/server.go) for Alt-Svc; Traefik's [EntryPoints](https://doc.traefik.io/traefik/reference/install-configuration/entrypoints/); Envoy's [HTTP/3 overview](https://github.com/envoyproxy/envoy/blob/main/docs/root/intro/arch_overview/http/http3.rst); Cloudflare's [HTTP/3](https://developers.cloudflare.com/speed/optimization/protocol/http3/), [HTTP/2 to origin](https://developers.cloudflare.com/speed/optimization/protocol/http2-to-origin/) and [Early Hints](https://developers.cloudflare.com/cache/advanced-configuration/early-hints/) pages; CloudFront's [distribution settings](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/DownloadDistValuesGeneral.html).

What stands out:

- **Who makes the 103.** nginx only passes a back end's. Apache and HAProxy write it from their own configuration, and Cloudflare learns it from the origin's earlier responses, so a site whose application sends no 103 can still hint.
- **Retry policy.** nginx's `quic_retry` is on or off. HAProxy has `quic-force-retry` for always, and `tune.quic.retry-threshold`, which switches Retry on by itself once that many handshakes are half open, 100 by default, keeping the round trip off ordinary days. Both depend on a secret shared across machines: HAProxy's `cluster-secret`, without which the threshold "will be silently ignored", and nginx's `quic_host_key`.
- **0-RTT by default.** Caddy accepts it unless told otherwise; nginx and HAProxy refuse it unless told, and HAProxy's `wait-for-handshake` and nginx's `$ssl_early_data` with 425 are the same idea.
- **HTTP/3 at the edge only.** Cloudflare speaks HTTP/3 to browsers and HTTP/2 or HTTP/1.1 to the origin, which is what most sites do with nginx too: HTTP/3 where the clients are, HTTP/1.1 to the back ends ([[reverse-proxy-basics]]).
- **Several workers and QUIC.** nginx needs `reuseport`, and `quic_bpf` for migration; Envoy uses BPF by default when it runs several worker threads.

When you would pick each, for this job:

- **nginx**: HTTP/3 on your own edge, per server, with every limit in reach, when you keep up with its releases and the application sends its own 103s.
- **Apache httpd**: HTTP/2 with early hints written in its configuration; HTTP/3 then comes from something in front of it.
- **HAProxy**: a load-balancing edge with QUIC, a Retry that turns on under load, 0-RTT judged per request, and 103s built from rules.
- **Caddy**: HTTP/3, Alt-Svc and 0-RTT with no configuration at all.
- **Traefik**: HTTP/3 for routes that come from containers or Kubernetes, with one option on the entryPoint.
- **Envoy**: QUIC in a fleet configured over xDS, with BPF spreading packets across worker threads.
- **A CDN**: HTTP/3 and early hints for browsers worldwide, while the origin, nginx or another, keeps speaking HTTP/1.1 or HTTP/2 to it. [[cdns-and-cloud-load-balancers]] compares them, and Part 8 runs the servers beside nginx.

## Practice

```quiz
id: eh-push
question: "A configuration has `http2_push /app.css;` in a location, on nginx 1.31.8. What happens?"
options:
  - "nginx pushes /app.css with each response"
  - text: "nginx warns that the directive is obsolete and ignores it"
    correct: true
  - "nginx refuses to start"
  - "nginx sends a 103 for /app.css instead"
explain: "Server push was removed in 1.25.1; early_hints passes 103s, it does not make them."
```

```quiz
id: eh-why
question: "Why did browsers and servers drop HTTP/2 server push?"
options:
  - "It was insecure"
  - text: "The server could not know what the browser had cached, so pushes often wasted bandwidth, and measurements showed no clear gain"
    correct: true
  - "HTTP/3 forbids it"
  - "It needed TLS 1.3"
explain: "Chrome 106 turned it off; 103 Early Hints lets the browser decide."
```

```quiz
id: eh-condition
question: "`early_hints $a $b;` with `$a` empty and `$b` equal to `0`. Is a back end's 103 passed?"
options:
  - "Yes, because the directive is set"
  - text: "No: a value must be non-empty and not 0"
    correct: true
  - "Yes, over HTTP/2 only"
  - "Only the Link headers are passed, in the 200"
explain: "At least one parameter must be non-empty and not 0."
```

```quiz
id: eh-map
question: "With the documented map `map $http_sec_fetch_mode $early_hints { navigate $http2$http3; }`, which request gets the 103?"
options:
  - "An HTTP/1.1 navigation"
  - text: "A navigation over HTTP/2"
    correct: true
  - "A stylesheet over HTTP/2"
  - "Every request over HTTP/3"
explain: "Navigation only, and $http2$http3 is empty over HTTP/1.x."
```

```quiz
id: eh-maker
question: "nginx serves a static `index.html` itself, with `early_hints 1;` set. What does the browser get?"
options:
  - "A 103 listing the page's stylesheets"
  - text: "No 103: nginx only passes 103s that a proxied or gRPC back end sends"
    correct: true
  - "A PUSH_PROMISE"
  - "A 103 with no headers"
explain: "nginx does not read the page to find its files; the application does."
```

```quiz
id: eh-others
question: "Which of these can build a 103 Early Hints from their own configuration, with no 103 from the back end?"
options:
  - text: "Apache httpd, with H2EarlyHints and H2EarlyHint"
    correct: true
  - text: "HAProxy, with http-request early-hint"
    correct: true
  - "nginx, with early_hints"
  - "Traefik, with http3"
explain: "Cloudflare can too, from Link headers it cached from the origin."
```

```quiz
id: eh-edge
question: "A site sits behind Cloudflare with HTTP/3 on. Which protocol does Cloudflare use to reach the nginx origin?"
options:
  - "HTTP/3"
  - text: "HTTP/2 by default, HTTP/1.1 if the origin lacks it"
    correct: true
  - "QUIC without HTTP"
  - "Whatever the visitor used"
explain: "Cloudflare's docs: HTTP/3 to the origin is not yet supported."
```

```task
id: eh-shop
title: Hints for page loads only
goal: |
  A back end on 127.0.0.1:8070 answers every request with a 103 Early Hints, then the page; the certificate `/home/learner/lab/certs/shop.example.test.crt` (and its `.key`) is ready, and the setup removed this lesson's `hints.conf`, whose server has the same name. Write `/etc/nginx/conf.d/shop.conf` with an HTTPS server for `shop.example.test` on port 443 with HTTP/2 that passes every request to that back end, and passes its 103 to navigations (`Sec-Fetch-Mode: navigate`) over HTTP/2 or HTTP/3, and to nothing else. Reload.
hints:
  - "The map from the docs: `map $http_sec_fetch_mode $early_hints { navigate $http2$http3; }`, at the top of the file."
  - "`early_hints $early_hints;` and `proxy_pass http://127.0.0.1:8070;` in `location /`."
setup: |
  nlab cert shop.example.test > /dev/null
  mkdir -p /home/learner/lab/hints
  cat > /home/learner/lab/hints/hints.py <<'EOF'
  import http.server, sys, time

  LINK = "</style.css>; rel=preload; as=style"
  PAGE = b"<!doctype html>\n<link rel=stylesheet href=/style.css>\n<h1>shop</h1>\n"

  class Handler(http.server.BaseHTTPRequestHandler):
      protocol_version = "HTTP/1.1"

      def do_GET(self):
          self.send_response_only(103)
          self.send_header("Link", LINK)
          self.end_headers()
          time.sleep(0.3)
          self.send_response(200)
          self.send_header("Content-Type", "text/html")
          self.send_header("Content-Length", str(len(PAGE)))
          self.send_header("Link", LINK)
          self.end_headers()
          self.wfile.write(PAGE)

      def log_message(self, *args):
          pass

  http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
  EOF
  if ! curl -s -m 2 -o /dev/null http://127.0.0.1:8070/; then
    p=/home/learner/lab/hints/hints.py
    setsid python3 "$p" 8070 > /home/learner/lab/hints/log 2>&1 < /dev/null &
  fi
  i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8070/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  if [ -e /etc/nginx/conf.d/hints.conf ]; then sudo rm -f /etc/nginx/conf.d/hints.conf; sudo nginx -s reload; fi
checks:
  - name: An HTTP/2 navigation gets the 103, then the page
    run: |
      curl -sS -m 10 --http2 -H 'Sec-Fetch-Mode: navigate' -D - -o /dev/null https://shop.example.test/ 2>&1 | tr -d '\r' | grep -E '^HTTP'
    expect: |
      HTTP/2 103
      HTTP/2 200
    within: 30
  - name: The 103 carries the preload Link
    run: |
      curl -sS -m 10 --http2 -H 'Sec-Fetch-Mode: navigate' -D - -o /dev/null https://shop.example.test/ 2>&1 | tr -d '\r' | grep -i '^link:' | head -n 1
    expect: "link: </style.css>; rel=preload; as=style"
  - name: A stylesheet request over HTTP/2 gets no 103
    run: |
      curl -sS -m 10 --http2 -H 'Sec-Fetch-Mode: no-cors' -D - -o /dev/null https://shop.example.test/ 2>&1 | tr -d '\r' | grep -E '^HTTP'
    expect: "HTTP/2 200"
  - name: An HTTP/1.1 navigation gets no 103
    run: |
      curl -sS -m 10 --http1.1 -H 'Sec-Fetch-Mode: navigate' -D - -o /dev/null https://shop.example.test/ 2>&1 | tr -d '\r' | grep -E '^HTTP'
    expect: "HTTP/1.1 200 OK"
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  map $http_sec_fetch_mode $early_hints {
      navigate $http2$http3;
  }

  server {
      listen 443 ssl;
      server_name shop.example.test;
      ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;
      http2 on;

      location / {
          early_hints $early_hints;
          proxy_pass http://127.0.0.1:8070;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
