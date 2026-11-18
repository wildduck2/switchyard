---
id: connection-limits
title: "Connection limits with limit_conn"
summary: "limit_conn counts what a client has in progress, not how often it asks. Cap slow requests per client and watch the extra ones refused while sequential ones all pass, read the limiting connections line, see HTTP/2 streams on one connection counted one by one with h2load, stack a per-client and a per-server cap, tell limit_conn from upstream max_conns and worker_connections, and meet the stream module's limit_conn and the long-removed limit_zone."
minutes: 40
objectives:
  - "Limit requests in progress with `limit_conn_zone` and `limit_conn`, and say exactly which connections count"
  - "Prove the limit with parallel requests and `hey`, and read the `limiting connections` line"
  - "Set `limit_conn_status` and `limit_conn_log_level`"
  - "See with `h2load` that each HTTP/2 stream counts as a connection"
  - "Cap a whole server, and tell `limit_conn` from upstream `max_conns` and `worker_connections`"
  - "Know the stream module's `limit_conn` and the removed `limit_zone`"
sources:
  - title: "nginx: ngx_http_limit_conn_module"
    url: https://nginx.org/en/docs/http/ngx_http_limit_conn_module.html
  - title: "nginx: ngx_stream_limit_conn_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_limit_conn_module.html
  - title: "nginx: ngx_http_upstream_module, max_conns"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#max_conns
  - title: "nginx source: src/http/modules/ngx_http_limit_conn_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_limit_conn_module.c
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
  - title: "h2load, an HTTP/2 benchmarking tool"
    url: https://nghttp2.org/documentation/h2load.1.html
---

## What limit_conn counts

`limit_req` counts how often a client asks. Some clients ask rarely and hold on long: a download of a large file, a slow report, a long poll. Ten of those from one address can tie up as many back-end workers as a thousand quick requests. The [ngx_http_limit_conn_module](https://nginx.org/en/docs/http/ngx_http_limit_conn_module.html) "is used to limit the number of connections per the defined key, in particular, the number of connections from a single IP address."

The word "connections" needs the docs' next sentences: "Not all connections are counted. A connection is counted only if it has a request being processed by the server and the whole request header has already been read." And: "In HTTP/2 and HTTP/3, each concurrent request is considered a separate connection." So what `limit_conn` really counts is **requests in progress** per key. An idle keep-alive connection counts for nothing; so does a connection still sending its header. The source shows the lifetime: the count goes up in the preaccess phase, like `limit_req`, and down when the request is finished and its memory freed, which for a download is after the last byte is sent.

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `limit_conn_zone key zone=name:size;` | none | `http` | several variables in the key 1.7.6 |
| `limit_conn zone number;` | none | `http`, `server`, `location` | |
| `limit_conn_status code;` | `limit_conn_status 503;` | `http`, `server`, `location` | 1.3.15 |
| `limit_conn_log_level info \| notice \| warn \| error;` | `limit_conn_log_level error;` | `http`, `server`, `location` | 0.8.18 |

- **`limit_conn_zone`**: like `limit_req_zone` without a rate. "Requests with an empty key value are not accounted," so the third lesson's `geo` and `map` exemption works here too. A state takes 64 bytes on the node, about 16,000 per megabyte.
- **`limit_conn zone number`**: at most that many requests in progress per key, in this context. Like `limit_req`, it is inherited only by a level with no `limit_conn` of its own, and several may apply at once.
- **`limit_conn_status`** and **`limit_conn_log_level`**: as for `limit_req`, 400 to 599 and `error` by default. There are no delays here, so there is one level only.

## A cap on slow requests

A back end, and a server whose `/slow` requests are capped at two per client:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```
<!-- capture: nlab's one line -->

```sh runnable
sudo tee /etc/nginx/conf.d/limits.conf > /dev/null <<'EOF'
limit_conn_zone $binary_remote_addr zone=perip:10m;
limit_conn_zone $server_name        zone=perserver:10m;

server {
    listen 80;
    server_name example.test;

    location = /version {
        default_type text/plain;
        return 200 "v1\n";
    }

    location / {
        proxy_pass http://127.0.0.1:8081;
    }

    location /slow {
        limit_conn perip 2;
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

- **`limit_conn_zone $binary_remote_addr zone=perip:10m;`**: one counter per client address.
- **`limit_conn_zone $server_name zone=perserver:10m;`**: one counter for the whole server, used later.
- **`location = /version`**: an unlimited page whose answer changes with each version of the file, for the wait loops after a reload.
- **`location /slow`** passes to app1, whose `/slow?s=N` answers after N seconds, with at most two in progress per client. `proxy_pass` answers in the content phase, after the preaccess phase where the limit runs.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/version 2>/dev/null | grep -qx v1 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - -o /dev/null http://example.test/ | grep -i '^x-app'
X-App: app1
```

Four slow requests at once, then three one after another:

```console runnable
$ hey -n 4 -c 4 'http://example.test/slow?s=3' | grep -E 'Slowest|Fastest|^  \['
  Slowest:	3.0061 secs
  Fastest:	0.0013 secs
  [200]	2 responses
  [503]	2 responses

$ for i in 1 2 3; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' 'http://example.test/slow?s=1'; done; echo
200 200 200
```
<!-- capture: two 200s after about 3 s and two 503s at once; then three 200s in a row -->

- **Two 200s after three seconds, two 503s at once**: the first two requests were let in and held their places while app1 slept; the other two found two already in progress.
- **Three 200s one after another**: each finished before the next began, so there was never more than one in progress. A connection limit says nothing about how often.

```console runnable
$ grep 'limiting connections' /var/log/nginx/error.log | tail -n 1
2026/11/16 10:00:00 [error] 2412#2412: *71 limiting connections by zone "perip", client: 127.0.0.1, server: example.test, request: "GET /slow?s=3 HTTP/1.1", host: "example.test"
```
<!-- capture: the limiting connections line -->

**`limiting connections by zone "perip"`** at `error`, and the usual context. Unlike the `limit_req` line, there is no excess to report: the request found the count at its limit.

## HTTP/2: every stream counts

An HTTP/2 client sends many requests over one TCP connection, as streams. If `limit_conn` counted TCP connections, one HTTP/2 connection could run a hundred slow requests past a limit of two. It does not: "each concurrent request is considered a separate connection." An HTTPS server with HTTP/2, as in [[http2-and-http3]]:

```console runnable
$ nlab cert www.example.test
/home/learner/lab/certs/www.example.test.crt and www.example.test.key for www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

```sh runnable
sudo tee /etc/nginx/conf.d/h2.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    http2 on;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;

    location / {
        proxy_pass http://127.0.0.1:8081;
    }

    location /slow {
        limit_conn perip 2;
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

The zone `perip` is the one `limits.conf` declared; a zone is shared by every server that names it, so a client's count is the same whichever server it uses.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null https://www.example.test/ 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; h2load -n 10 -c 1 -m 10 'https://www.example.test/slow?s=2' | grep -E '^(Application protocol|requests:|status codes:)'
Application protocol: h2
requests: 10 total, 10 started, 10 done, 2 succeeded, 8 failed, 0 errored, 0 timeout
status codes: 2 2xx, 0 3xx, 0 4xx, 8 5xx
```
<!-- capture: h2, 2 succeeded and 8 failed, 2 2xx and 8 5xx -->

- **`-n 10 -c 1 -m 10`**: ten requests over one client connection, with up to ten streams in flight at once.
- **`Application protocol: h2`**: the connection negotiated HTTP/2.
- **`2 succeeded, 8 failed`**, **`2 2xx ... 8 5xx`**: one TCP connection, two streams let in, eight refused with 503, which h2load counts as failed.

## Status and log level

Many requests in progress from one client is "too many requests" as much as a fast stream of them, so 429 suits `limit_conn_status` too, and the same reasons as in the first lesson apply. The log level is a single setting, since there are no delays to log:

```nginx
limit_conn_status    429;
limit_conn_log_level warn;
```

For a download area, the refusal line is not an error anyone needs to wake up for; `warn` or `notice` keeps it out of the `error` lines.

## A ceiling for the whole server

The docs' second example limits each client and, at the same time, the whole server:

```nginx
limit_conn_zone $binary_remote_addr zone=perip:10m;
limit_conn_zone $server_name zone=perserver:10m;

server {
    ...
    limit_conn perip 10;
    limit_conn perserver 100;
}
```

At most ten requests in progress per client, and a hundred in all, whoever they come from: a back end that can work on a hundred things at once is never asked for more by this server. Add a server-wide cap of three to `/slow`:

```sh runnable
sudo tee /etc/nginx/conf.d/limits.conf > /dev/null <<'EOF'
limit_conn_zone $binary_remote_addr zone=perip:10m;
limit_conn_zone $server_name        zone=perserver:10m;

server {
    listen 80;
    server_name example.test;

    location = /version {
        default_type text/plain;
        return 200 "v2\n";
    }

    location / {
        proxy_pass http://127.0.0.1:8081;
    }

    location /slow {
        limit_conn perip 2;
        limit_conn perserver 3;
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

Then two requests each from two clients, four in all:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/version 2>/dev/null | grep -qx v2 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; (for ip in 127.0.0.2 127.0.0.2 127.0.0.3 127.0.0.3; do curl -sS -m 10 -o /dev/null -w "$ip %{http_code}\n" --interface $ip 'http://example.test/slow?s=3' & done; wait) | sort; grep 'limiting connections' /var/log/nginx/error.log | tail -n 1 | grep -o 'by zone "[a-z]*", client: [0-9.]*'
127.0.0.2 200
127.0.0.2 200
127.0.0.3 200
127.0.0.3 503
by zone "perserver", client: 127.0.0.3
```
<!-- capture: three 200s and one 503 refused by perserver; which address gets the 503 varies -->

- **`(for ...; done; wait) | sort`**: four curls in the background of a subshell, which prints no job messages, waited for, their lines sorted.
- **Three 200s**: neither client went over its own two. **One 503, by zone `perserver`**: the fourth request found three in progress on the server.

A reload reuses a `limit_conn` zone with the same name and size, as the third lesson showed for `limit_req`, so requests in progress through a reload stay counted.

`limit_conn` has neighbours that limit similar things in other places, and the three are easy to confuse:

| Directive | Counts | When over |
| --- | --- | --- |
| `limit_conn` | requests in progress per key, at the front | the request gets `limit_conn_status` |
| `max_conns` on an upstream `server` | active connections to that one back end, per worker unless the group has a `zone` | open source: the request goes to another server, or gets 502 if all are full; NGINX Plus can hold it with `queue` |
| `worker_connections` | every connection a worker has open, clients and back ends | the worker accepts no more ([[performance-tuning]]) |

[[upstreams-and-load-balancing]] covered `max_conns`. A per-server `limit_conn` and a `max_conns` on each back end often go together: the first refuses quickly at the front with a clear status, the second keeps any one back end from being overloaded.

## Not a TCP connection limit

Because only requests in progress count, `limit_conn` is no defence against a client that opens a thousand idle connections, or opens them and sends its headers a byte at a time: none of those has a whole header yet. Those are handled by `client_header_timeout` and `keepalive_timeout` ([[connections-and-limits]]), by `worker_connections`, and, for a real cap on TCP connections per address, by the firewall in front of nginx. For proxied TCP and UDP there is the stream module's version, next.

## In stream

The [ngx_stream_limit_conn_module](https://nginx.org/en/docs/stream/ngx_stream_limit_conn_module.html) (1.9.3) brings the same directives to TCP and UDP proxying, where there are no requests and a connection is simply a connection: `limit_conn_zone` (at `stream` level, keys with several variables since 1.11.2, empty keys not counted), `limit_conn` (`stream`, `server`), `limit_conn_log_level` and `limit_conn_dry_run` (1.17.6). There is no status code to choose, because there is no HTTP to answer in: "When this limit is exceeded, the server will close the connection." The page's example:

```nginx
stream {
    limit_conn_zone $binary_remote_addr zone=addr:10m;
    ...
    server {
        ...
        limit_conn           addr 1;
        limit_conn_log_level error;
    }
}
```

`limit_conn` in the stream module counts a TCP session from its accept to its close, so this is the per-address connection cap that HTTP's `limit_conn` is not. [[stream-tcp-and-udp]] builds stream servers.

## limit_zone, removed

Old guides show a different first line:

```nginx
limit_zone perip $binary_remote_addr 10m;
```

`limit_zone name $variable size;` "was made obsolete in version 1.1.8 and was removed in version 1.7.6". Its replacement is the directive used above, with the parameters in a new order: `limit_conn_zone $binary_remote_addr zone=perip:10m;`. Today's nginx stops at the old line with `unknown directive "limit_zone"`.

```mistakes
- **Reading `limit_conn` as a TCP connection limit.** It counts requests whose header has been read and that are still in progress; idle and half-open connections are not counted.
- **Forgetting HTTP/2 streams.** Each stream is counted; a page with forty images over one HTTP/2 connection can hit a limit of ten.
- **A tight limit on downloads with no `limit_rate` thought.** A download holds its place until its last byte; at a slow client's speed that is minutes.
- **Expecting `limit_conn` to slow anyone down.** It refuses at once; nothing is queued.
- **Confusing it with `max_conns`.** `max_conns` limits nginx's connections to one back end, not a client's requests.
- **`limit_zone` from an old guide.** Removed in 1.7.6; write `limit_conn_zone`.
```

## Practice

```quiz
id: cl-counted
question: "Which of these does `limit_conn perip 2;` count for a client? Choose all that apply."
options:
  - text: "An HTTP/1.1 request whose header has been read and whose response is still being sent"
    correct: true
  - text: "Each of three HTTP/2 streams in progress on one connection"
    correct: true
  - "An idle keep-alive connection waiting for its next request"
  - "A connection that has sent half of its request header"
explain: "A connection counts only while it has a request in progress whose whole header has been read, and in HTTP/2 and HTTP/3 each concurrent request counts on its own."
```

```quiz
id: cl-sequential
question: "A location has `limit_conn perip 1;`. A client sends 100 short requests one after another, each finishing before the next starts. How many are refused?"
options:
  - text: "None: there is never more than one in progress"
    correct: true
  - "99"
  - "All but one per second"
  - "Half of them"
explain: "`limit_conn` limits how many at once, not how often. A rate needs `limit_req`."
```

```quiz
id: cl-h2
question: "A server has `http2 on;` and `limit_conn perip 3;`. `h2load -n 10 -c 1 -m 10` asks for a slow URL. What does h2load report?"
options:
  - text: "3 succeeded and 7 failed: each stream counts as a connection"
    correct: true
  - "10 succeeded: it is one TCP connection"
  - "0 succeeded: ten streams are over the limit, so the whole connection is refused"
  - "1 succeeded: HTTP/2 counts the connection, and the other streams queue"
explain: "\"In HTTP/2 and HTTP/3, each concurrent request is considered a separate connection.\""
```

```quiz
id: cl-max-conns
question: "What is the difference between `limit_conn perserver 100;` and `max_conns=100` on an upstream server?"
options:
  - text: "`limit_conn` counts client requests in progress at the front and refuses the extra with its status code; `max_conns` counts nginx's connections to that one back end"
    correct: true
  - "None; `max_conns` is the old name"
  - "`limit_conn` counts TCP connections; `max_conns` counts requests"
  - "`max_conns` is NGINX Plus only"
explain: "`max_conns` is open source since 1.11.5; holding the excess in a `queue` is the NGINX Plus part."
```

```quiz
id: cl-stream
question: "What happens when a TCP client goes over `limit_conn addr 1;` in a `stream` server?"
options:
  - text: "nginx closes the connection"
    correct: true
  - "nginx answers 503"
  - "nginx answers with `limit_conn_status`"
  - "The connection waits until the first one closes"
explain: "The stream module has no HTTP to answer in, and no `limit_conn_status` directive."
```

```quiz
id: cl-limit-zone
question: "An old guide says `limit_zone one $binary_remote_addr 10m;`. What is today's line?"
options:
  - text: "`limit_conn_zone $binary_remote_addr zone=one:10m;`"
    correct: true
  - "`limit_req_zone $binary_remote_addr zone=one:10m;`"
  - "`limit_zone one $binary_remote_addr 10m;` still works"
  - "`limit_conn one 10m;`"
explain: "`limit_zone` was removed in 1.7.6; `limit_conn_zone` replaced it with the key first and the zone as a parameter."
```

```task
id: cl-one-task
title: One slow request at a time per client
goal: |
  The setup started app1 and wrote `/etc/nginx/conf.d/static.conf`, a server for `static.example.test` that passes everything to app1. Allow each client address one request in progress at a time and refuse any second one with 429. Requests one after another must all pass, and two different clients must not limit each other. Reload when done.
hints:
  - "A `limit_conn_zone` keyed by `$binary_remote_addr`, and `limit_conn` with a number of 1."
  - "`limit_conn_status 429;`"
  - "Try two at once from one address: `for i in 1 2; do curl -sS -m 10 -o /dev/null -w '%{http_code}\\n' --interface 127.0.0.9 'http://static.example.test/slow?s=3' & done; wait`."
setup: |
  ss -Hltn '( sport = :8081 )' | grep -q . || nlab backends 1 > /dev/null
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: Two at once from one client get 200 and 429; another client is not affected
    run: |
      a=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      b=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      u='http://static.example.test/slow?s=3'
      { curl -sS -m 10 -o /dev/null -w 'one %{http_code}\n' --interface $a $u & curl -sS -m 10 -o /dev/null -w 'one %{http_code}\n' --interface $a $u & curl -sS -m 10 -o /dev/null -w 'two %{http_code}\n' --interface $b $u & wait; } 2>&1 | sort | tr '\n' ' '
    expect: "one 200 one 429 two 200"
    within: 60
  - name: Requests one after another all pass
    run: |
      a=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      for i in 1 2 3; do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --interface $a http://static.example.test/ 2>&1; done | sort | uniq -c | awk '{print $2"x"$1}' | tr '\n' ' '
    expect: "200x3"
  - name: The answers come from app1
    run: curl -sS -m 10 -D - -o /dev/null http://static.example.test/ 2>&1 | grep -i '^x-app' | tr -d '\r'
    expect: "X-App: app1"
solution: |
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  limit_conn_zone $binary_remote_addr zone=static_perip:10m;

  server {
      listen 80;
      server_name static.example.test;
      limit_conn static_perip 1;
      limit_conn_status 429;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: cl-h2-task
title: Count the streams
goal: |
  The setup started app1, made a lab certificate for `www.example.test` and wrote `/etc/nginx/conf.d/h2.conf`, an HTTPS server with HTTP/2 that passes everything to app1. Allow each client address four requests in progress at once, whether they come over separate connections or as streams of one HTTP/2 connection, and refuse the rest with 429. Reload when done.
hints:
  - "`limit_conn` already counts HTTP/2 streams one by one; nothing special is needed for them."
  - "Test with `h2load -n 10 -c 1 -m 10 'https://www.example.test/slow?s=2'`."
setup: |
  ss -Hltn '( sport = :8081 )' | grep -q . || nlab backends 1 > /dev/null
  [ -s /home/learner/lab/certs/www.example.test.crt ] || nlab cert www.example.test > /dev/null
  sudo tee /etc/nginx/conf.d/h2.conf > /dev/null <<'EOF'
  server {
      listen 443 ssl;
      http2 on;
      server_name www.example.test;
      ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/www.example.test.key;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: Ten streams on one connection get four 200s and six 429s
    run: |
      h2load -n 10 -c 1 -m 10 'https://www.example.test/slow?s=2' 2>&1 | grep -E '^(Application protocol|status codes):' | tr '\n' ' '
    expect: "Application protocol: h2 status codes: 4 2xx, 0 3xx, 6 4xx, 0 5xx"
    within: 60
  - name: One request at a time still passes
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' https://www.example.test/ 2>&1
    expect: "200"
solution: |
  sudo tee /etc/nginx/conf.d/h2.conf > /dev/null <<'EOF'
  limit_conn_zone $binary_remote_addr zone=h2_perip:10m;

  server {
      listen 443 ssl;
      http2 on;
      server_name www.example.test;
      ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
      limit_conn h2_perip 4;
      limit_conn_status 429;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
