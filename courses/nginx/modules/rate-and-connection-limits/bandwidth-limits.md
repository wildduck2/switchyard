---
id: bandwidth-limits
title: "Bandwidth with limit_rate"
summary: "The last kind of limit is how fast. Slow responses with limit_rate and limit_rate_after and predict a download's time from the formula in the write filter, give clients different rates through a variable from a map, meet the $limit_rate variable and the X-Accel-Limit-Rate header, see that the rate is per request and pair it with limit_conn, tell limit_rate from proxy_limit_rate in the access log, and compare how Apache httpd, HAProxy, Caddy, Traefik, Envoy and the CDNs limit rates, concurrency and bandwidth."
minutes: 40
objectives:
  - "Slow responses with `limit_rate` and `limit_rate_after`, and predict how long a download takes"
  - "Give clients different rates through a variable from a map (1.17.0)"
  - "Know the `$limit_rate` variable and the `X-Accel-Limit-Rate` header, and how to switch the header off"
  - "See that the rate is per request, and pair it with `limit_conn`"
  - "Tell `limit_rate` from `proxy_limit_rate` with `$request_time` and `$upstream_response_time`"
  - "Compare rate, concurrency and bandwidth limits in Apache httpd, HAProxy, Caddy, Traefik, Envoy and the CDNs"
sources:
  - title: "nginx: ngx_http_core_module, limit_rate"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#limit_rate
  - title: "nginx: ngx_http_core_module, limit_rate_after"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#limit_rate_after
  - title: "nginx: ngx_http_proxy_module, proxy_limit_rate"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_limit_rate
  - title: "nginx source: src/http/ngx_http_write_filter_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_write_filter_module.c
  - title: "nginx source: src/http/ngx_http_upstream.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
  - title: "Apache httpd: mod_ratelimit"
    url: https://httpd.apache.org/docs/2.4/mod/mod_ratelimit.html
  - title: "mod_qos"
    url: https://mod-qos.sourceforge.net/
  - title: "mod_evasive"
    url: https://github.com/jzdziarski/mod_evasive
  - title: "HAProxy 3.2 configuration manual"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy: four examples of HAProxy rate limiting"
    url: https://www.haproxy.com/blog/four-examples-of-haproxy-rate-limiting
  - title: "caddy-ratelimit (third-party Caddy module)"
    url: https://github.com/mholt/caddy-ratelimit
  - title: "Traefik: RateLimit middleware"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/ratelimit/
  - title: "Traefik: InFlightReq middleware"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/inflightreq/
  - title: "Envoy: local rate limit filter"
    url: https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/local_rate_limit_filter
  - title: "Envoy: global rate limiting"
    url: https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/other_features/global_rate_limiting
  - title: "Envoy: circuit breaking"
    url: https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/circuit_breaking
  - title: "Envoy: bandwidth limit filter"
    url: https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/bandwidth_limit_filter
  - title: "Cloudflare: rate limiting rules"
    url: https://developers.cloudflare.com/waf/rate-limiting-rules/
  - title: "Cloudflare: rate limiting parameters"
    url: https://developers.cloudflare.com/waf/rate-limiting-rules/parameters/
  - title: "Cloudflare: bot solutions"
    url: https://developers.cloudflare.com/bots/
  - title: "AWS WAF: rate-based rule statement"
    url: https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-type-rate-based.html
---

## How fast, not how often

`limit_req` limits how often and `limit_conn` how many at once. Neither stops one client from pulling a large file at the full speed of the link while everyone else's pages crawl. `limit_rate` limits how fast: the bytes per second nginx sends in one response.

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `limit_rate rate;` | `limit_rate 0;` | `http`, `server`, `location`, `if in location` | variables 1.17.0 |
| `limit_rate_after size;` | `limit_rate_after 0;` | `http`, `server`, `location`, `if in location` | 0.8.0; variables 1.17.0 |

- **`limit_rate`** "Limits the rate of response transmission to a client. The rate is specified in bytes per second. The zero value disables rate limiting." Sizes take nginx's suffixes, so `200k` is 204,800 bytes a second.
- **`limit_rate_after`** "Sets the initial amount after which the further transmission of a response to a client will be rate limited." The docs' example is video: the first 500k at full speed so playback starts at once, then 50k a second, about what the video needs.

No worker waits while a response is held back. The write filter works out how much may go now, sends that, and sets a timer on the connection for the rest; the worker serves other clients meanwhile. A slow download costs one connection and its buffers, not a process.

## A lab of downloads

One file of 1,000,000 bytes in four directories, and a back end:

```console runnable
$ for d in rate after tiered single; do mkdir -p ~/lab/site/$d; done; head -c 1000000 /dev/urandom > ~/lab/site/rate/big.bin; for d in after tiered single; do cp ~/lab/site/rate/big.bin ~/lab/site/$d/; done; wc -c ~/lab/site/*/big.bin
1000000 /home/learner/lab/site/after/big.bin
1000000 /home/learner/lab/site/rate/big.bin
1000000 /home/learner/lab/site/single/big.bin
1000000 /home/learner/lab/site/tiered/big.bin
4000000 total

$ nlab backends 1
app1 on http://127.0.0.1:8081
```

- **`head -c 1000000 /dev/urandom`**: a million random bytes, which no compression can shrink.
- **`wc -c`**: the size of each, in bytes.

One server, with a location for each idea in this lesson:

```sh runnable
sudo tee /etc/nginx/conf.d/limits.conf > /dev/null <<'EOF'
limit_conn_zone $binary_remote_addr zone=downloads:10m;

map $remote_addr $download_rate {
    127.0.0.1  0;
    default    200k;
}

log_format rates '$remote_addr $status $body_bytes_sent rt=$request_time urt=$upstream_response_time';

server {
    listen 80;
    server_name example.test;
    root /home/learner/lab/site;
    access_log /var/log/nginx/rates.log rates;

    location = /version {
        default_type text/plain;
        return 200 "v1\n";
    }

    location /rate/ {
        limit_rate 200k;
    }

    location /after/ {
        limit_rate_after 500k;
        limit_rate       200k;
    }

    location /tiered/ {
        limit_rate_after 500k;
        limit_rate       $download_rate;
    }

    location /single/ {
        limit_conn        downloads 1;
        limit_conn_status 429;
        limit_rate        200k;
    }

    location /app/ {
        limit_rate 200k;
        proxy_pass http://127.0.0.1:8081/;
    }
}
EOF
```

Each location is explained where it is used. The log format records the body bytes sent, the request's whole time (`$request_time`) and the time spent with the back end (`$upstream_response_time`), which the last demo needs.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/version 2>/dev/null | grep -qx v1 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_code} %{size_download}\n' http://example.test/version
200 3
```

## Predicting the time

`/rate/` limits to 200k, with nothing at full speed:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code} %{size_download} %{time_total}\n' --interface 127.0.0.2 http://example.test/rate/big.bin
200 1000000 4.004211

$ curl -sS -m 0.5 -o /dev/null -w '%{http_code} %{size_download}' --interface 127.0.0.2 http://example.test/rate/big.bin 2>/dev/null; echo " $?"
200 204539 28
```
<!-- capture: about 4 s for the whole file; about 204,500 bytes in the first half second, exit 28 -->

- **`%{size_download}`** and **`%{time_total}`**: curl's count of body bytes and the seconds the transfer took.
- **About four seconds**, not the 4.9 that 1,000,000 / 204,800 would suggest.
- **`-m 0.5`** stops curl after half a second; **`28`** is curl's exit code for a timeout. By then it had about 204,800 bytes, less the response header: a whole second's worth, at once.

The write filter's arithmetic explains both. Each time it sends, it allows

```text
rate × (seconds since the request started + 1) − (bytes sent − limit_rate_after)
```

counting whole seconds. At the start that is one second's worth plus `limit_rate_after`, sent at once; then a timer waits as long as those bytes "cost" at the rate, and the next second's worth goes. For a response of S bytes the last bytes leave after about `(S − limit_rate_after) / rate − 1` seconds, rounded up to a whole number: (1,000,000 − 0) / 204,800 is 4.9, less one, rounded up, four seconds. The bytes counted include the response header, a few hundred more.

`/after/` adds `limit_rate_after 500k`, 512,000 bytes at full speed first:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code} %{size_download} %{time_total}\n' --interface 127.0.0.2 http://example.test/after/big.bin
200 1000000 2.003870
```
<!-- capture: about 2 s -->

**About two seconds**: 716,800 bytes at once (500k and the first second's 200k), 204,800 a second later, the last 78,000 or so a second after that. (1,000,000 − 512,000) / 204,800 is 2.4, less one, rounded up: two.

## A rate from a variable

Since 1.17.0 both directives take variables, so the rate can depend on who is asking. `/tiered/` uses the map at the top of the file:

```nginx
map $remote_addr $download_rate {
    127.0.0.1  0;
    default    200k;
}
```

- **`127.0.0.1 0`**: the zero value disables the limit, here for the local machine.
- **`default 200k`**: everyone else.

A map compares whole strings, which suits single addresses; for ranges, `geo` from the third lesson does the same with CIDR blocks. A map can key on anything nginx knows: a plan from a header your own auth layer sets, `$ssl_client_verify` from [[mutual-tls-and-upstream-tls]], or the file type.

```console runnable
$ for ip in 127.0.0.1 127.0.0.2; do curl -sS -m 10 -o /dev/null -w "$ip %{http_code} %{size_download} %{time_total}\n" --interface $ip http://example.test/tiered/big.bin; done
127.0.0.1 200 1000000 0.004817
127.0.0.2 200 1000000 2.004022
```
<!-- capture: a few milliseconds for 127.0.0.1, about 2 s for 127.0.0.2 -->

Before 1.17.0 the way was the variable `$limit_rate`, which "setting this variable enables response rate limiting":

```nginx
server {
    if ($slow) {
        set $limit_rate 4k;
    }
    ...
}
```

The docs now say "since version 1.17.0, this method is not recommended": it needs `if` and `set` in the rewrite phase, where a `map` and `limit_rate $rate;` say the same thing in one place. Old configurations still work.

A back end can choose the rate too. When a proxied response carries an **`X-Accel-Limit-Rate`** header, nginx uses its value as the rate for that response, in bytes per second as a plain number (the source reads it as an integer, with no `k`). nginx does not pass the header on to the client. A back end you do not fully trust should not get to choose: `proxy_ignore_headers X-Accel-Limit-Rate;` switches it off, and `fastcgi_ignore_headers`, `uwsgi_ignore_headers` and `scgi_ignore_headers` do the same for the other protocols.

## Per request, so pair it with limit_conn

"The limit is set per a request, and so if a client simultaneously opens two connections, the overall rate will be twice as much as the specified limit." Two downloads at once from one address:

```console runnable
$ (for i in 1 2; do curl -sS -m 10 -o /dev/null -w '%{http_code} %{size_download} %{time_total}\n' --interface 127.0.0.3 http://example.test/rate/big.bin & done; wait)
200 1000000 4.003928
200 1000000 4.004416
```
<!-- capture: both about 4 s -->

Two megabytes in four seconds, twice the rate. A download manager that opens eight connections gets eight times. HTTP/2 does the same with streams: each stream is a request with its own rate.

So a download area usually pairs `limit_rate` with `limit_conn`, as the docs' own example does with `limit_conn addr 1;` on `/download/`. `/single/` allows one download per address at a time:

```console runnable
$ (for i in 1 2; do curl -sS -m 10 -o /dev/null -w '%{http_code} %{size_download} %{time_total}\n' --interface 127.0.0.4 http://example.test/single/big.bin & done; wait)
429 169 0.001312
200 1000000 4.004501
```
<!-- capture: one 429 of 169 bytes at once, one 200 in about 4 s; the order of the two lines can vary -->

- **`429 169`**: the second download was refused at once with the 169-byte default page.
- **`200 1000000 4.0`**: the first got the whole rate.

`limit_conn` counts HTTP/2 streams one by one, as the fourth lesson showed, so the pair holds there too: one stream at 200k, the rest refused.

## limit_rate and proxy_limit_rate

`/app/` passes to app1 and limits the response to the client. labapp's `/bytes/N` answers N bytes of text:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code} %{size_download} %{time_total}\n' --interface 127.0.0.2 http://example.test/app/bytes/1000000; tail -n 1 /var/log/nginx/rates.log; grep 'buffered to a temporary file' /var/log/nginx/error.log | tail -n 1 | grep -o '\[warn\].*temporary file'
200 1000000 4.004732
127.0.0.2 200 1000000 rt=4.005 urt=0.012
[warn] 2412#2412: *118 an upstream response is buffered to a temporary file
```
<!-- capture: about 4 s; rt about 4, urt a few hundredths; the warn line -->

- **`rt=4.005`**: the client took four seconds, as for the static file.
- **`urt=0.012`**: nginx had the whole response from app1 in a fraction of a second. With buffering on, the default, nginx reads the back end as fast as it answers, keeps what it cannot send yet, and frees the back end.
- **`an upstream response is buffered to a temporary file`**: a megabyte does not fit the in-memory proxy buffers, so the rest went to a file under `/var/cache/nginx/proxy_temp`, which [[buffering-timeouts-and-errors]] covered.

That is what you want from `limit_rate` in front of an application: slow clients cost nginx a little memory and disk, not a back-end worker. With `proxy_buffering off;`, nginx reads from the back end only as fast as it sends, so a rate-limited client holds a back-end worker for the whole four seconds.

[[buffering-timeouts-and-errors]] showed the other directive, `proxy_limit_rate` (1.7.7, variables since 1.27.0): it "Limits the speed of reading the response from the proxied server", per request, and "works only if buffering of responses from the proxied server is enabled". There, `urt` grew to match `rt`. The two answer different questions:

| | Limits | Protects |
| --- | --- | --- |
| `limit_rate`, `limit_rate_after` | nginx's sending to the client | the link out and other clients' share of it |
| `proxy_limit_rate` | nginx's reading from the back end | the back end or the network to it, for example a storage service that charges by the burst |

The stream module has its own pair for TCP and UDP proxying, `proxy_download_rate` and `proxy_upload_rate`, also in bytes per second per connection ([[stream-tcp-and-udp]]).

## How others do it

Every server here limits one or more of three things: how often a client asks, how many requests it has in progress, and how fast responses go. They differ in which are built in, the algorithm and where the state lives.

| | Request rate | In progress | Bandwidth | Refusal |
| --- | --- | --- | --- | --- |
| **nginx** | `limit_req`: leaky bucket per key in a shared zone, one machine (NGINX Plus `sync` across a cluster) | `limit_conn` | `limit_rate` per request; `proxy_limit_rate` | 503 by default, any 400 to 599; `Retry-After` through a map |
| **Apache httpd** | not built in; mod_qos and mod_evasive are third-party modules | mod_qos | mod_ratelimit, per response | mod_evasive answers 403 |
| **HAProxy** | stick tables with `http_req_rate`, sliding window | `conn_cur`, and `maxconn` with a queue | `bwlim-in` and `bwlim-out` filters, per stream or shared per key | `http-request deny deny_status 429` |
| **Caddy** | third-party caddy-ratelimit module, sliding window | not in the standard build | not in the standard build | 429 with `Retry-After` |
| **Traefik** | RateLimit middleware, token bucket, Redis for several instances | InFlightReq middleware | none | 429 |
| **Envoy** | local rate limit filter (token bucket); global rate limit service | circuit breakers, towards back ends | bandwidth limit filter | 429 with `x-envoy-ratelimited` |
| **CDNs** | rate limiting rules at the edge, bot management | none | none | the rule's action, 429 by default on Cloudflare |

**Apache httpd.** The bundled [mod_ratelimit](https://httpd.apache.org/docs/2.4/mod/mod_ratelimit.html) is bandwidth only: "Provides a filter named RATE_LIMIT to limit client bandwidth. The throttling is applied to each HTTP response while it is transferred to the client, and not aggregated at IP/client level." The rate is the environment variable `rate-limit` in KiB/s, with `rate-initial-burst` (2.4.24) as `limit_rate_after`. Its docs warn of the cost nginx avoids with timers: it works "by sleeping between writes to the client, so each rate-limited response occupies a server thread (or process) for the entire, deliberately prolonged, duration of the transfer." Request rates and concurrency come from third-party modules: [mod_qos](https://mod-qos.sourceforge.net/) has `QS_LocRequestPerSecLimit` per location, `QS_LocRequestLimit` for requests in progress and `QS_SrvMaxConnPerIP` for connections per address; [mod_evasive](https://github.com/jzdziarski/mod_evasive) blocks an address that asks for the same page too often (`DOSPageCount`) with 403 for a while.

**HAProxy.** Rates live in stick tables ([3.2 manual](https://docs.haproxy.org/3.2/configuration.html)), the HAProxy blog's [four examples](https://www.haproxy.com/blog/four-examples-of-haproxy-rate-limiting) build on this shape:

```haproxy
frontend web
    bind :80
    stick-table type ip size 100k expire 30s store http_req_rate(10s)
    http-request track-sc0 src
    http-request deny deny_status 429 if { sc_http_req_rate(0) gt 20 }
```

The table counts each address's requests over a sliding ten seconds, and the rule refuses past twenty. `conn_cur` and `sc_conn_cur` count connections the same way. Where nginx refuses, HAProxy's `maxconn` on a server queues: requests over the limit wait for a free slot, up to `timeout queue`. Bandwidth comes from the `bwlim-in` and `bwlim-out` filters, per stream like `limit_rate`, or shared by a key: in the manual's example, "the stream will share the download limit of 10m/s with all other streams with the same source address", which nginx cannot do. Stick tables can be shared between peers.

**Caddy.** The standard build has no rate limiting. [caddy-ratelimit](https://github.com/mholt/caddy-ratelimit), by Caddy's author but "not an official repository of the Caddy Web Server organization", is built in with `xcaddy build --with github.com/mholt/caddy-ratelimit`. Its `rate_limit` handler has zones with a key, `window` and `max_events`, a sliding window rather than a bucket, and "Automatically sets Retry-After header" on its 429. It can share state across a cluster through Caddy's storage, approximately. Its README contrasts itself with nginx's fixed-size zones: it needs no memory bound and expires old limiters instead.

**Traefik.** The [RateLimit](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/ratelimit/) middleware "is based on a token bucket implementation": `average` and `period` set the refill rate and `burst` the bucket's size. `sourceCriterion` picks the key: the address, with `ipStrategy` to read it from `X-Forwarded-For`, a request header, or the host. A Redis option shares the counts between instances. Its source answers 429 with `Retry-After`. [InFlightReq](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/inflightreq/) is `limit_conn`: "The amount option defines the maximum number of allowed simultaneous in-flight requests."

**Envoy.** The [local rate limit filter](https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/local_rate_limit_filter) applies a token bucket (`max_tokens`, `tokens_per_fill`, `fill_interval`) per Envoy process or per connection; "a 429 response is returned" with the `x-envoy-ratelimited` header, and `enable_retry_after_header` adds `Retry-After`. Its `filter_enabled` and `filter_enforced` percentages give a dry run: a request the filter checks but does not enforce is counted in its statistics and passed, which "can be used to test what would happen before fully enforcing the outcome". For one limit across a fleet, Envoy calls a [global rate limit service](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/other_features/global_rate_limiting) over gRPC, with "a reference implementation written in Go which uses a Redis backend". [Circuit breakers](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/circuit_breaking) cap connections, pending requests and requests towards each back-end cluster, "1024 connections per cluster" by default, closer to `max_conns` than to `limit_conn`. The [bandwidth limit filter](https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/bandwidth_limit_filter) limits bytes per second with `limit_kbps`.

**CDNs and cloud firewalls.** The edge sees every client before your servers do, so its limits hold across all your machines. [Cloudflare's rate limiting rules](https://developers.cloudflare.com/waf/rate-limiting-rules/) "allow you to define rate limits for requests matching an expression, and the action to perform when those rate limits are reached"; the [parameters](https://developers.cloudflare.com/waf/rate-limiting-rules/parameters/) include the characteristics to count by (address, headers, cookies and more, depending on the plan) and a Block action whose response code defaults to 429. [Bot management](https://developers.cloudflare.com/bots/) scores clients instead of counting them. [AWS WAF's rate-based rules](https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-type-rate-based.html) do the same for CloudFront distributions, Application Load Balancers and other AWS front doors. The origin then sees one CDN address for many clients, so nginx's own limits must use realip, as the third lesson said.

When you would pick each for this job:

- **nginx**, when per-machine limits on rate, concurrency and bandwidth should be built in and cheap, with dry runs and a status variable for logs.
- **Apache httpd**, when it already serves the site; bandwidth comes built in, request limits from mod_qos.
- **HAProxy**, when limits belong at the load balancer, need sliding windows on any key, should queue rather than refuse, or need bandwidth shared per address.
- **Caddy**, when a single Caddy server needs a simple per-key limit and a custom build is fine.
- **Traefik**, when limits are middleware labels on containers, with Redis to share them.
- **Envoy**, when a mesh needs local and global limits from a control plane, and circuit breakers towards each service.
- **A CDN or cloud firewall**, when the traffic is too much to reach your machines at all, or one limit must cover many origins.

```mistakes
- **Expecting `limit_rate` to cap a client.** It is per request; two downloads get twice the rate. Pair it with `limit_conn`.
- **Writing `limit_rate 200` for 200 kilobytes a second.** The unit is bytes; write `200k`.
- **Forgetting the first second.** One second's worth and `limit_rate_after` go at once, so small files are never slowed.
- **`limit_rate` with `proxy_buffering off;`.** The back end is then held for as long as the client is slowed.
- **Using `proxy_limit_rate` to slow clients.** It slows nginx's reading from the back end; the client gets what nginx has.
- **Trusting a back end's `X-Accel-Limit-Rate` you do not control.** Switch it off with `proxy_ignore_headers`.
- **`set $limit_rate` in new configuration.** Since 1.17.0, put a variable in `limit_rate` instead.
```

## Practice

```quiz
id: bw-time
question: "`limit_rate 100k;` and no `limit_rate_after`. About how long does a 1,000,000-byte file take?"
options:
  - text: "About 9 seconds"
    correct: true
  - "About 10 seconds"
  - "About 1 second"
  - "About 98 seconds"
explain: "100k is 102,400 bytes a second. The first second's worth goes at once: 1,000,000 / 102,400 is 9.8, less one, rounded up, nine."
```

```quiz
id: bw-after
question: "What does `limit_rate_after 1m; limit_rate 50k;` do to a 600 KB image?"
options:
  - text: "Nothing: it is sent in full before the limit starts"
    correct: true
  - "It is sent at 50k a second"
  - "The first 50k is fast, the rest slow"
  - "It is refused, being under 1m"
explain: "Only what comes after the first megabyte, plus the first second's worth, is slowed."
```

```quiz
id: bw-per-request
question: "A client opens four connections to a location with `limit_rate 100k;` and downloads a part of the file on each. What total rate does it get?"
options:
  - text: "About 400k a second"
    correct: true
  - "100k a second, shared"
  - "25k a second on each"
  - "Only one connection is served"
explain: "The limit is per request. `limit_conn` with a limit of 1 stops the other three."
```

```quiz
id: bw-proxy
question: "A proxied location has `limit_rate 50k;` and buffering on. The log shows `rt=20.1 urt=0.03`. What does it mean?"
options:
  - text: "nginx read the response from the back end at once and spent twenty seconds sending it to the client"
    correct: true
  - "The back end was slow and nginx waited twenty seconds for it"
  - "proxy_limit_rate is also set"
  - "The response was cached"
explain: "`$upstream_response_time` is the time with the back end. `limit_rate` slows only the client side; `proxy_limit_rate` would have made urt grow."
```

```quiz
id: bw-variable
question: "Which is the recommended way, since 1.17.0, to give one group of clients 4k a second and the rest 1m?"
options:
  - text: "A `map` (or `geo`) that sets a variable to `4k` or `1m`, and `limit_rate $rate;`"
    correct: true
  - "`if ($group) { set $limit_rate 4k; }`"
  - "Two `limit_rate` lines in the same location"
  - "`limit_rate 4k-1m;`"
explain: "`set $limit_rate` still works but \"since version 1.17.0, this method is not recommended\"."
```

```quiz
id: ot-queue
question: "Which of these hold requests over the limit in a queue instead of refusing them? Choose all that apply."
options:
  - text: "HAProxy's `maxconn` on a server"
    correct: true
  - text: "nginx's `limit_req` with a `burst` and no `nodelay`"
    correct: true
  - "nginx's `limit_conn`"
  - "Traefik's InFlightReq middleware"
explain: "`limit_conn` and InFlightReq refuse at once. HAProxy queues for a free slot, and `limit_req` delays requests within the burst."
```

```quiz
id: ot-bandwidth-shared
question: "Which can limit the total bandwidth of all of one address's downloads, rather than each response on its own?"
options:
  - text: "HAProxy's `bwlim-out` filter with a key and a table"
    correct: true
  - "nginx's `limit_rate`"
  - "Apache httpd's mod_ratelimit"
  - "nginx's `proxy_limit_rate`"
explain: "nginx and mod_ratelimit limit each response; mod_ratelimit says so: \"not aggregated at IP/client level\". In nginx, `limit_conn` plus `limit_rate` gets close."
```

```quiz
id: ot-shadow
question: "Which of these let you count what a new limit would refuse without refusing anything? Choose all that apply."
options:
  - text: "nginx's `limit_req_dry_run on;`"
    correct: true
  - text: "Envoy's local rate limit filter, enabled but not enforced"
    correct: true
  - "Apache httpd's mod_ratelimit"
  - "nginx's `limit_rate 0;`"
explain: "`limit_rate 0` turns bandwidth limiting off; mod_ratelimit limits bandwidth only and has no such mode."
```

```task
id: bw-download-task
title: A fair download area
goal: |
  The setup wrote `/etc/nginx/conf.d/static.conf`, a server for `static.example.test` serving `/home/learner/lab/task-bw/site`, with a 3,000,000-byte file at `/files/big.bin`. Make everything under `/files/` send the first megabyte (`1m`) at full speed and the rest at 50k a second, and allow each client address one download at a time, refusing a second one with 429. Reload when done.
hints:
  - "`limit_rate_after 1m;` and `limit_rate 50k;` in `location /files/`."
  - "A `limit_conn_zone` on `$binary_remote_addr` with a name not used elsewhere, `limit_conn NAME 1;` and `limit_conn_status 429;`."
  - "Check the slow part: `curl -sS -m 3 -o /dev/null -w '%{size_download}\\n' http://static.example.test/files/big.bin` should stop near 1.1 million bytes."
setup: |
  mkdir -p /home/learner/lab/task-bw/site/files
  [ "$(wc -c < /home/learner/lab/task-bw/site/files/big.bin 2>/dev/null)" = 3000000 ] || head -c 3000000 /dev/urandom > /home/learner/lab/task-bw/site/files/big.bin
  printf 'downloads\n' > /home/learner/lab/task-bw/site/index.html
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/task-bw/site;
  }
  EOF
  sudo nginx -s reload
checks:
  - name: The first 900,000 bytes arrive at full speed
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      curl -sS -m 5 -r 0-899999 -o /dev/null -w '%{http_code} %{size_download}' --interface $ip http://static.example.test/files/big.bin 2>&1
    expect: "206 900000"
  - name: After the first megabyte the rest is slowed
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      r=$(curl -sS -m 3 -o /dev/null -w '%{http_code} %{size_download}' --interface $ip http://static.example.test/files/big.bin 2>/dev/null; echo " $?")
      echo "$r" | awk '{ if ($2 >= 1000000 && $2 < 2000000) s = "partial"; else s = $2; print $1, s, $3 }'
    expect: "200 partial 28"
    within: 60
  - name: A second download at the same time is refused with 429
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      u=http://static.example.test/files/big.bin
      { curl -sS -m 3 -o /dev/null -w '%{http_code}\n' --interface $ip $u 2>/dev/null & curl -sS -m 3 -o /dev/null -w '%{http_code}\n' --interface $ip $u 2>/dev/null & wait; } | sort | tr '\n' ' '
    expect: "200 429"
    within: 60
  - name: The home page is not limited
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      for i in 1 2 3; do curl -sS -m 10 --interface $ip http://static.example.test/ 2>&1; done | sort | uniq -c | awk '{print $2"x"$1}'
    expect: "downloadsx3"
solution: |
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  limit_conn_zone $binary_remote_addr zone=bw_downloads:10m;

  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/task-bw/site;

      location /files/ {
          limit_conn        bw_downloads 1;
          limit_conn_status 429;
          limit_rate_after  1m;
          limit_rate        50k;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
