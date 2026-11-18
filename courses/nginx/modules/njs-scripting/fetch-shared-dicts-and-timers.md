---
id: fetch-shared-dicts-and-timers
title: "ngx.fetch, shared dictionaries and timers"
summary: "Three things turn njs from a request filter into a small program: ngx.fetch calls any HTTP service, shared dictionaries keep counters and cached values in memory every worker sees, and js_periodic runs code on a timer. Call two back ends at once, watch fetch fail by name until it has a resolver and over HTTPS until it has a CA, count and cache in shared memory, compare NGINX Plus's keyval, and poll a back end's health every two seconds."
minutes: 45
objectives:
  - "Call services with `ngx.fetch`, in parallel with `Promise.all`, and read the Response object"
  - "Give fetch a `resolver` for host names (it never reads /etc/hosts) and `js_fetch_trusted_certificate` for HTTPS (it never uses the system store)"
  - "Read the `js_fetch_*` directives and the per-call options"
  - "Count and cache with `js_shared_dict_zone` and `ngx.shared`: types, timeouts, `evict`, `ttl()`, `state=` and SharedMemoryError"
  - "Say what NGINX Plus's `keyval` adds and how open source does the same"
  - "Run a health poller with `js_periodic` in a named location and read its result from a shared dictionary"
sources:
  - title: "nginx: Module ngx_http_js_module (js_fetch_*, js_shared_dict_zone, js_periodic)"
    url: https://nginx.org/en/docs/http/ngx_http_js_module.html
  - title: "nginx: njs reference (ngx.fetch, Response, ngx.shared, SharedDict)"
    url: https://nginx.org/en/docs/njs/reference.html
  - title: "nginx: Module ngx_http_keyval_module (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_keyval_module.html
  - title: "nginx: Module ngx_stream_keyval_module (NGINX Plus)"
    url: https://nginx.org/en/docs/stream/ngx_stream_keyval_module.html
  - title: "njs source: nginx/ngx_js_fetch.c (fetch errors)"
    url: https://github.com/nginx/njs/blob/master/nginx/ngx_js_fetch.c
  - title: "njs source: nginx/ngx_js_http.c (connect, TLS and size errors)"
    url: https://github.com/nginx/njs/blob/master/nginx/ngx_js_http.c
resources:
  - title: "njs examples: fetch_https, rate_limit_per_key, auth_remote_service"
    url: https://github.com/nginx/njs-examples
    kind: reference
    note: "Fetch over HTTPS with a resolver and trusted CA, a per-key rate limit on a shared dictionary, and js_access with fetch."
---

## Start from the stock configuration

```sh runnable
grep -q '^load_module modules/ngx_http_js_module.so;$' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_js_module.so;' /etc/nginx/nginx.conf
sudo mkdir -p /etc/nginx/njs
sudo tee /etc/nginx/conf.d/00-njs.conf > /dev/null <<'EOF'
js_engine qjs;
js_path /etc/nginx/njs/;
EOF
sudo nginx -t && sudo nginx -s reload
nlab backends 2
```

## ngx.fetch

`ngx.fetch(resource[, options])` makes an HTTP or HTTPS request from inside nginx and returns a Promise of a Response, in the style of the browser's Fetch API. Unlike `r.subrequest`, it goes to any address, not a location of this server, and it works where there is no request at all, as in `js_periodic`. It is allowed where code may wait: `js_content`, `js_access`, `js_periodic`, and stream callbacks. Under QuickJS it exists since 0.9.1.

```sh runnable
sudo tee /etc/nginx/njs/fetch.js > /dev/null <<'EOF'
async function both(r) {
    const urls = ['http://127.0.0.1:8081/hello', 'http://127.0.0.1:8082/hello'];
    const replies = await Promise.all(urls.map((u) => ngx.fetch(u)));
    const out = [];
    for (const res of replies) {
        const body = await res.json();
        out.push({ status: res.status, ok: res.ok, type: res.headers.get('Content-Type'), app: body.app });
    }
    r.headersOut['Content-Type'] = 'application/json';
    r.return(200, JSON.stringify(out) + '\n');
}

async function byname(r) {
    try {
        const res = await ngx.fetch('http://api.example.test:8081/hello');
        const body = await res.json();
        r.return(200, `${res.status} from ${body.app}\n`);
    } catch (e) {
        r.return(502, `fetch failed: ${e.message}\n`);
    }
}

async function tls(r) {
    try {
        const res = await ngx.fetch('https://backend.test:8081/hello');
        const body = await res.json();
        r.return(200, `${res.status} from ${body.app} over TLS\n`);
    } catch (e) {
        r.return(502, `fetch failed: ${e.message}\n`);
    }
}

export default { both, byname, tls };
EOF
sudo tee /etc/nginx/conf.d/fetch.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name www.example.test;
    default_type text/plain;

    js_import fetch.js;

    location = /both   { js_content fetch.both; }
    location = /byname { js_content fetch.byname; }
    location = /tls    { js_content fetch.tls; }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

- **`Promise.all(urls.map((u) => ngx.fetch(u)))`** starts both requests at once and waits for both; the handler takes as long as the slower one, not the sum. `await` one by one would run them in turn.
- **The Response**: `res.status` (200), `res.ok` (true for 200 to 299), `res.statusText`, `res.headers` with `get(name)`, `getAll(name)`, `has(name)` and `forEach()`, `res.url`, `res.type`, `res.redirected`, and three ways to read the body, each once (`res.bodyUsed` says whether it was read): `res.text()`, `res.json()` and `res.arrayBuffer()`.

```console runnable
$ i=0; until curl -sS -m 10 http://www.example.test/both 2>/dev/null | grep -q app2 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://www.example.test/both
[{"status":200,"ok":true,"type":"application/json","app":"app1"},{"status":200,"ok":true,"type":"application/json","app":"app2"}]
```

One client request, two back-end calls, one merged answer: the kind of aggregation `proxy_pass` cannot do. <!-- capture: both entries, app1 and app2 -->

### By name: fetch needs a resolver

`/etc/hosts` maps `api.example.test` to 127.0.0.1, and curl uses it. Fetch does not:

```console runnable
$ curl -sS -m 10 http://www.example.test/byname
fetch failed: no resolver defined
```

`ngx.fetch` resolves names at run time with nginx's own resolver, the one `proxy_pass` with variables uses, and that resolver asks a DNS server; it never reads `/etc/hosts` ([[reverse-proxy-basics]]). With no `resolver` in the location's configuration, the fetch fails with "no resolver defined", the exact text in njs's source. Start the lab's DNS, which answers 127.0.0.1 for every name, and point the server at it: <!-- capture: fetch failed: no resolver defined -->

```console runnable
$ nlab dns
challtestsrv: DNS on 127.0.0.1:8053 answers 127.0.0.1 for every name, its API on http://127.0.0.1:8055
$ sudo sed -i 's|    js_import fetch.js;|    js_import fetch.js;\n    resolver 127.0.0.1:8053;|' /etc/nginx/conf.d/fetch.conf; grep -c resolver /etc/nginx/conf.d/fetch.conf
1
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
$ i=0; until curl -sS -m 10 http://www.example.test/byname 2>/dev/null | grep -q '^200' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://www.example.test/byname
200 from app1
```

`resolver 127.0.0.1:8053;` names the DNS server; `resolver_timeout` (30s by default) bounds a lookup. Answers are cached for their TTL, or for the time a `valid=` parameter sets. A name the DNS server does not know fails with a message of the form `"NAME" could not be resolved (3: Host not found)`. <!-- capture: 200 from app1 -->

### HTTPS: fetch needs a CA

Restart the back ends with TLS. Their certificate is signed by the lab CA, for the names `localhost` and `backend.test` and the address 127.0.0.1:

```console runnable
$ nlab backends --tls 2
app1..app2 on https://127.0.0.1:8081-8082
$ curl -sS -m 10 https://backend.test:8081/hello --resolve backend.test:8081:127.0.0.1 | jq -r .app
app1
$ curl -sS -m 10 http://www.example.test/tls
fetch failed: connect failed
$ grep 'js http SSL' /var/log/nginx/error.log | tail -n 1
2026/11/17 10:00:00 [error] 2345#2345: *30 js http SSL certificate verify error: (20:unable to get local issuer certificate), client: 127.0.0.1, server: www.example.test, request: "GET /tls HTTP/1.1", host: "www.example.test"
```

curl trusts the certificate, because the lab CA is in the system trust store (`--resolve` stands in for DNS, since `backend.test` is not in `/etc/hosts`). Fetch refuses it. nginx's TLS client code never loads the system's default CA paths, so a fetch to HTTPS trusts **no** certificate until a file is named. The fetch error itself is a bare "connect failed" (njs tries the next address after a failed handshake and gives up when none is left); the reason is in the error log, from the line njs writes when the certificate does not verify. <!-- capture: curl app1; fetch failed: connect failed; the verify error line and its code -->

```console runnable
$ sudo sed -i 's|    resolver 127.0.0.1:8053;|    resolver 127.0.0.1:8053;\n    js_fetch_trusted_certificate /etc/nlab/ca/ca.crt;|' /etc/nginx/conf.d/fetch.conf; grep -c js_fetch_trusted_certificate /etc/nginx/conf.d/fetch.conf
1
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
$ i=0; until curl -sS -m 10 http://www.example.test/tls 2>/dev/null | grep -q '^200' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://www.example.test/tls
200 from app1 over TLS
```

`js_fetch_trusted_certificate file;` (since 0.7.0) names a PEM file of CAs to trust: the lab CA here, the public CAs' bundle (`/etc/ssl/certs/ca-certificates.crt` on Ubuntu) for internet services. Fetch also checks that the certificate is for the name in the URL, `backend.test` (a mismatch logs `js http SSL certificate does not match "NAME"`), and sends that name as SNI; it sends none for an IP address, which RFC 6066 forbids, so use names for HTTPS. <!-- capture: 200 from app1 over TLS -->

The tempting shortcut is `js_fetch_verify off;`, or `verify: false` in the call's options. It makes the error go away by accepting any certificate, including an attacker's, so the "TLS" protects against nothing. Name the CA instead.

### The js_fetch_* directives

All take `http`, `server` and `location` (and the same in stream's `stream` and `server`):

| Directive | Default | Since | What it does |
| --- | --- | --- | --- |
| `js_fetch_trusted_certificate file` | none | 0.7.0 | CAs that fetch trusts for HTTPS |
| `js_fetch_verify on \| off` | on | 0.7.4 | verify the server's certificate |
| `js_fetch_verify_depth number` | 100 | 0.7.0 | longest certificate chain accepted |
| `js_fetch_protocols ...` | TLSv1 TLSv1.1 TLSv1.2 | 0.7.0 | TLS versions offered; TLSv1.3 is not in the default, add it |
| `js_fetch_ciphers ciphers` | `HIGH:!aNULL:!MD5` | 0.7.0 | OpenSSL cipher list |
| `js_fetch_timeout time` | 60s | 0.7.4 | between two reads or writes, not for the whole response |
| `js_fetch_buffer_size size` | 16k | 0.7.4 | buffer for reading the response |
| `js_fetch_max_response_buffer_size size` | 1m | 0.7.4 | the most a response may hold |
| `js_fetch_proxy url` | none | 0.9.4 | send fetches through an HTTP proxy, `http://user:pass@host:port`; variables allowed, empty turns it off |
| `js_fetch_keepalive connections` | 0 | 0.9.2 | idle connections kept per worker and location; 0 means a new connection per fetch |
| `js_fetch_keepalive_requests number` | 1000 | 0.9.2 | requests per kept connection |
| `js_fetch_keepalive_time time` | 1h | 0.9.2 | lifetime of a kept connection |
| `js_fetch_keepalive_timeout time` | 60s | 0.9.2 | how long an idle connection is kept |

Two of these deserve a habit. `js_fetch_protocols TLSv1.2 TLSv1.3;` drops the old versions and adds 1.3, which the default leaves out. And `js_fetch_keepalive 16;` (or so) saves a TCP and TLS handshake per call to a service you call often; by default each fetch opens a connection and closes it. `js_fetch_proxy` had a heap overflow, fixed in 0.9.9, when its value used variables taken from the client request; the security page lists it, with a crash in `ngx.fetch()` fixed in 1.0.1. The lab's 1.0.2 has both fixes.

Per call, the options object takes `method` (`GET` by default), `headers`, `body` (empty by default), and `buffer_size`, `max_response_body_size` and `verify` (`true` by default), the per-call twins of `js_fetch_buffer_size`, `js_fetch_max_response_buffer_size` and `js_fetch_verify`. "Redirects are not handled", the reference says: a 301 comes back as a 301 for your code to handle, with its `Location` in `res.headers`.

Put the back ends back on plain HTTP for the rest of the lesson:

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

## Shared dictionaries

[The first lesson](njs-and-quickjs) showed that module variables are not shared state. **Shared dictionaries** are: key-value stores in shared memory, which every worker of this nginx reads and writes, and which outlive any one request.

```nginx
js_shared_dict_zone zone=name:size [timeout=time] [type=string|number] [evict] [state=file];
```

`js_shared_dict_zone` (since 0.8.0, context `http`; stream has its own) creates one:

- **`zone=name:size`**: the name scripts use, `ngx.shared.name`, and the memory it may use, at least a few pages (`64k` or more in practice).
- **`type=string`** (the default) stores strings; **`type=number`** stores numbers and allows `incr()`.
- **`timeout=time`**: entries expire this long after they were set. Without it they live until deleted or until nginx stops.
- **`evict`**: when the zone is full, remove the oldest entries to make room. Without it, adding to a full zone throws a `SharedMemoryError`.
- **`state=file`** (0.9.1): keep the dictionary in a JSON file so it survives a restart of nginx.

The docs' examples are `zone=foo:1M timeout=60s`, `zone=bar:512K timeout=30s evict`, `zone=num:32k type=number` and `zone=persistent:1M state=/tmp/dict.json`. Make a counter and a cache:

```sh runnable
sudo tee /etc/nginx/njs/dict.js > /dev/null <<'EOF'
function hit(r) {
    const user = typeof r.args.user === 'string' ? r.args.user : 'anonymous';
    const n = ngx.shared.hits.incr(user, 1);
    r.return(200, `${user} ${n}\n`);
}

async function page(r) {
    const cache = ngx.shared.pages;
    const cached = cache.get('hello');
    if (cached === undefined) {
        const res = await ngx.fetch('http://127.0.0.1:8081/hello');
        const body = await res.text();
        cache.set('hello', body);
        r.headersOut['X-Cache'] = 'MISS';
        r.return(200, body);
        return;
    }
    r.headersOut['X-Cache'] = 'HIT';
    r.return(200, cached);
}

export default { hit, page };
EOF
sudo tee /etc/nginx/conf.d/dict.conf > /dev/null <<'EOF'
js_shared_dict_zone zone=hits:64k type=number;
js_shared_dict_zone zone=pages:1m timeout=30s evict;

server {
    listen 80;
    server_name api.example.test;
    default_type text/plain;

    js_import dict.js;

    location = /hit  { js_content dict.hit; }
    location = /page { js_content dict.page; }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

- **`ngx.shared.hits.incr(user, 1)`** adds 1 to the key and returns the new value, atomically: two workers incrementing at the same moment both count. A missing key starts from the `init` argument, 0 by default; the full form is `incr(key, delta[, init[, timeout]])`, and it works only in a `type=number` zone.
- **`cache.get(key)`** returns the value, or `undefined` if the key is missing or expired; **`cache.set(key, value)`** stores it, for the zone's `timeout`, 30 seconds here.

```console runnable
$ i=0; until curl -sS -m 10 'http://api.example.test/hit?user=probe' 2>/dev/null | grep -q '^probe' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for i in 1 2 3 4 5; do curl -sS -m 10 'http://api.example.test/hit?user=alice'; done
alice 1
alice 2
alice 3
alice 4
alice 5
```

Five requests on five connections, very likely served by different workers, and the count goes up by one each time with no gaps or repeats: one number in shared memory, not one per worker or per context. A second run continues from 6. <!-- capture: alice 1 to 5 in order -->

The cache, watched from the back end's side with labapp's `/count` (which does not count itself):

```console runnable
$ curl -sS -m 10 http://127.0.0.1:8081/count
{"app": "app1", "count": 0}
$ for i in 1 2 3; do curl -sS -m 10 -o /dev/null -D - http://api.example.test/page | grep -i '^x-cache'; done
X-Cache: MISS
X-Cache: HIT
X-Cache: HIT
$ curl -sS -m 10 http://127.0.0.1:8081/count
{"app": "app1", "count": 1}
```

Three answers, one back-end request. After 30 seconds the entry expires and the next request is a MISS again. <!-- capture: count goes up by exactly one; the first is MISS unless the entry is still fresh -->

Two things this simple cache gets wrong, and `proxy_cache` gets right ([[proxy-caching]]): it ignores the back end's `Cache-Control`, and when the entry expires under load, every request that arrives before the first fetch finishes fetches too (a stampede). `cache.add(key, value[, timeout])` helps with the second: it stores only if the key is absent and returns `true` or `false`, so it works as a lock (`add('lock:hello', '1', 5000)`). For HTTP responses, prefer `proxy_cache`; a dictionary cache fits values your code computes or fetches for itself, such as a token, a feature flag or a configuration document.

The rest of a SharedDict's methods: `has(key)`, `delete(key)`, `pop(key)` (get and delete), `replace(key, value)` (only if present), `clear()`, `keys([max])` and `items([max])` (1024 entries at most by default), `size()` (number of entries), `freeSpace()` and `capacity` (bytes), `name` and `type`. Per-call timeouts are in milliseconds (0.8.5): `set('k', 'v', 5000)` keeps that entry five seconds. `ttl(key)` (0.9.7) returns the milliseconds an entry has left, and throws a TypeError in a zone without `timeout`. Since 0.9.7, `incr()` without a timeout keeps the entry's remaining time instead of resetting it.

### NGINX Plus keyval, and the open-source way

NGINX Plus has its own key-value store, [ngx_http_keyval_module](https://nginx.org/en/docs/http/ngx_http_keyval_module.html), with a stream twin, [ngx_stream_keyval_module](https://nginx.org/en/docs/stream/ngx_stream_keyval_module.html); both are Plus-only. `keyval_zone zone=name:size [state=file] [timeout=time] [type=string|ip|prefix] [sync];` creates the store, and `keyval key $variable zone=name;` makes `$variable` the value stored under `key`, a variable such as `$remote_addr` or `$arg_text`. Entries are added and changed through the Plus REST API (`api write=on;`), not configuration, and `sync` shares them across a cluster. The classic use is a blocklist: an operator `POST`s an address, and `if ($blocked)` refuses it at once. `type=ip` and `type=prefix` match a key by network or prefix.

In open source, a shared dictionary does the same job: a small `js_content` endpoint (protected, internal or on a private port) writes entries, and a `js_set` variable reads them, with `state=` for persistence. There is no cluster sync.

## js_periodic: code on a timer

```nginx
js_periodic module.function [interval=time] [jitter=number] [worker_affinity=mask];
```

`js_periodic` (since 0.8.1, context `location`) runs a function every `interval` (5 seconds by default), whether or not requests arrive. The docs' example puts it in a named location, `location @periodics`, since no request is ever routed there; the location only provides configuration, such as a `resolver` or `js_fetch_trusted_certificate` for the fetches the timer makes. The function gets a session object, not a request: it has `s.variables` and `s.rawVariables`, and globals such as `ngx` work as usual. It may be `async`.

By default it runs on **worker 0 only**, once per interval for the whole server. `worker_affinity=all` runs it in every worker, and a mask such as `0101` in the workers whose bits are set. `jitter=number` delays each run randomly by up to that much, so many servers do not all fire at once. A poller that keeps its result in a shared dictionary lets every worker read what worker 0 found:

```sh runnable
sudo tee /etc/nginx/njs/health.js > /dev/null <<'EOF'
async function poll(s) {
    let state;
    try {
        const res = await ngx.fetch('http://127.0.0.1:8081/health');
        state = String(res.status);
    } catch (e) {
        state = 'down';
    }
    ngx.shared.health.set('app1', state);
}

function show(r) {
    r.return(200, `app1 ${ngx.shared.health.get('app1')}\n`);
}

export default { poll, show };
EOF
sudo tee /etc/nginx/conf.d/health.conf > /dev/null <<'EOF'
js_shared_dict_zone zone=health:64k;

server {
    listen 80;
    server_name static.example.test;
    default_type text/plain;

    js_import health.js;

    location @periodics {
        js_periodic health.poll interval=2s;
    }

    location = /health {
        js_content health.show;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

Wait for the first poll, then make app1 sick, then kill it, and bring it back. Each `until` loop asks every half second, for at most 15 seconds, until the poller has noticed:

```console runnable
$ i=0; until curl -sS -m 10 http://static.example.test/health 2>/dev/null | grep -q 'app1 200' || [ $i -ge 30 ]; do i=$((i+1)); sleep 0.5; done; curl -sS -m 10 http://static.example.test/health
app1 200
$ nlab sick app1
app1: /health answers 503
$ i=0; until curl -sS -m 10 http://static.example.test/health 2>/dev/null | grep -q 'app1 503' || [ $i -ge 30 ]; do i=$((i+1)); sleep 0.5; done; curl -sS -m 10 http://static.example.test/health
app1 503
$ nlab kill app1
app1 stopped
$ i=0; until curl -sS -m 10 http://static.example.test/health 2>/dev/null | grep -q 'app1 down' || [ $i -ge 30 ]; do i=$((i+1)); sleep 0.5; done; curl -sS -m 10 http://static.example.test/health
app1 down
$ nlab revive app1; nlab well app1
app1 on http://127.0.0.1:8081
app1: /health answers 200
```

The poller saw each change within one interval. "down" is the `catch`: with nothing listening, the fetch failed with "connect failed". This is not active health checking for an upstream group, which is the NGINX Plus `health_check` directive ([[health-failover-and-affinity]]): nginx's balancer does not read the dictionary. But a `js_set` variable that reads it can steer `proxy_pass` to a fallback group, and an endpoint like `/health` can feed monitoring. <!-- capture: the four states in order -->

A timer that does slow work delays nothing else, as long as it awaits rather than computes. A timer that runs in every worker multiplies its calls by the worker count, which `worker_processes auto` makes depend on the machine; keep it on worker 0 unless each worker needs its own copy of something.

## Common mistakes

```mistakes
- **Fetching a name without `resolver`**: "no resolver defined". `/etc/hosts` does not count.
- **Fetching HTTPS without `js_fetch_trusted_certificate`**: fetch trusts nothing by default; the failure is "connect failed" and the reason is in the error log.
- **`js_fetch_verify off` to make it work**: then it works for an attacker too.
- **Counting in module variables or in a `type=string` zone**: use a `type=number` zone and `incr()`.
- **A zone without `evict` or `timeout` that only grows**: it fills up and `set` throws SharedMemoryError.
- **Expecting `js_periodic` in every worker**: it runs in worker 0 unless `worker_affinity` says otherwise.
- **Treating a dictionary cache as an HTTP cache**: it knows nothing of Cache-Control or stampedes; use `proxy_cache` for responses.
```

## Practice

```quiz
id: fd-resolver
question: "`ngx.fetch('http://api.example.test/')` fails with \"no resolver defined\", although `/etc/hosts` has the name. Why?"
options:
  - text: "Fetch resolves names with nginx's resolver, which asks a DNS server named by `resolver` and never reads /etc/hosts"
    correct: true
  - "Fetch only accepts IP addresses"
  - "The name needs a trailing dot"
  - "js_fetch_proxy is not set"
explain: "Add `resolver ADDRESS;` where the fetch runs. The lab's DNS is `nlab dns` on 127.0.0.1:8053."
```

```quiz
id: fd-tls
question: "A fetch to an HTTPS service whose certificate is from a public CA fails with \"connect failed\". The system trust store has the CA. What fixes it properly?"
options:
  - text: "`js_fetch_trusted_certificate /etc/ssl/certs/ca-certificates.crt;`"
    correct: true
  - "`js_fetch_verify off;`"
  - "`proxy_ssl_trusted_certificate` in the location"
  - "`resolver 1.1.1.1;`"
explain: "nginx's TLS client never loads the system's default CA paths; fetch trusts only the file you name. proxy_ssl_* configure proxy_pass, not fetch."
```

```quiz
id: fd-incr
question: "Which zone and call count requests per user correctly across workers?"
options:
  - text: "`js_shared_dict_zone zone=hits:64k type=number;` and `ngx.shared.hits.incr(user, 1)`"
    correct: true
  - "`js_shared_dict_zone zone=hits:64k;` and `set(user, get(user) + 1)`"
  - "A module variable `const hits = {};`"
  - "`js_var $hits;`"
explain: "incr is atomic and needs a number zone. get then set can lose updates between workers, a module variable is per context, and js_var is per request."
```

```quiz
id: fd-full
question: "A zone without `evict` is full. What does `set()` of a new key do?"
options:
  - text: "Throws a SharedMemoryError"
    correct: true
  - "Silently drops the oldest entry"
  - "Grows the zone"
  - "Writes to the state file instead"
explain: "With evict, the oldest entries make room instead."
```

```quiz
id: fd-periodic
question: "`js_periodic main.poll interval=10s;` is in a server with four workers. How often does `poll` run?"
options:
  - text: "Every 10 seconds, in worker 0 only"
    correct: true
  - "Every 10 seconds in each of the four workers"
  - "Only when a request reaches the location"
  - "Once, after each reload"
explain: "worker_affinity=all or a mask changes that."
```

```quiz
id: fd-keyval
question: "Which are true of `keyval_zone` and `keyval`? Choose all that apply."
options:
  - text: "They are NGINX Plus only"
    correct: true
  - text: "Their entries are changed through the Plus API"
    correct: true
  - "They are the open-source name of js_shared_dict_zone"
  - "They need njs"
explain: "In open source, a shared dictionary with a small njs endpoint does the same job, without cluster sync."
```

```task
id: fd-visits-task
title: Visits per user
goal: |
  Make `http://admin.example.test/visits?user=NAME` answer with the number of times that user has asked, as a bare number and a newline (1 the first time, then 2, and so on), counted in a shared dictionary zone named `visits` of type `number`, so that every worker counts the same way. Write the handler in `/etc/nginx/njs/visits.js` and the zone and server in `/etc/nginx/conf.d/visits.conf`. Reload.
hints:
  - "`js_shared_dict_zone zone=visits:64k type=number;` at the top of the file, outside the server."
  - "``r.return(200, `${ngx.shared.visits.incr(r.args.user, 1)}\\n`);``, with a check that `r.args.user` is a string."
setup: |
  @include shared/njs-base.sh
  @include shared/reload.sh
checks:
  - name: Each request adds one
    run: |
      a=$(curl -sS -m 10 'http://admin.example.test/visits?user=checker' 2>&1); b=$(curl -sS -m 10 'http://admin.example.test/visits?user=checker' 2>&1)
      echo "$a|$b" | awk -F'|' '{ print ($1 ~ /^[0-9]+$/ && $2 == $1 + 1) ? "plus one" : "got " $1 " then " $2 }'
    expect: "plus one"
    within: 30
  - name: Users are counted apart
    run: |
      a=$(curl -sS -m 10 'http://admin.example.test/visits?user=other' 2>&1); for i in 1 2 3; do curl -sS -m 10 -o /dev/null 'http://admin.example.test/visits?user=checker'; done; b=$(curl -sS -m 10 'http://admin.example.test/visits?user=other' 2>&1)
      echo "$a|$b" | awk -F'|' '{ print ($1 ~ /^[0-9]+$/ && $2 == $1 + 1) ? "apart" : "got " $1 " then " $2 }'
    expect: "apart"
  - name: The zone is a number zone named visits
    run: sudo nginx -T 2>/dev/null | grep -Eq '^[[:space:]]*js_shared_dict_zone[[:space:]]+zone=visits:[^ ;]+.*type=number' && echo zone || echo "no js_shared_dict_zone zone=visits:... type=number"
    expect: "zone"
solution: |
  sudo tee /etc/nginx/njs/visits.js > /dev/null <<'EOF'
  function visits(r) {
      if (typeof r.args.user === 'string') {
          r.return(200, `${ngx.shared.visits.incr(r.args.user, 1)}\n`);
          return;
      }
      r.return(400, 'user is required\n');
  }

  export default { visits };
  EOF
  sudo tee /etc/nginx/conf.d/visits.conf > /dev/null <<'EOF'
  js_shared_dict_zone zone=visits:64k type=number;

  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;

      js_import visits.js;

      location = /visits {
          js_content visits.visits;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: fd-cache-task
title: A cached page
goal: |
  Make `http://shop.example.test/cached` answer with app1's `/` (fetched with `ngx.fetch` from `http://127.0.0.1:8081/`), keeping the body in a shared dictionary zone named `shopcache` for 60 seconds, so that app1 is asked at most once a minute. Add `X-Cache: MISS` when it fetched and `X-Cache: HIT` when it answered from the zone. Write `/etc/nginx/njs/shopcache.js` and `/etc/nginx/conf.d/shopcache.conf`, and reload.
hints:
  - "`js_shared_dict_zone zone=shopcache:1m timeout=60s evict;`"
  - "`get()` returns `undefined` for a missing or expired key; then `await ngx.fetch(...)`, `await res.text()`, `set()`."
setup: |
  @include shared/njs-base.sh
  nlab backends 2 > /dev/null
  @include shared/reload.sh
checks:
  - name: A second request is a HIT with the same body
    run: |
      t=$(mktemp); x=$(curl -sS -m 10 http://shop.example.test/cached 2>&1); y=$(curl -sS -m 10 -D "$t" http://shop.example.test/cached 2>&1); h=$(tr -d '\r' < "$t" | grep -i '^x-cache:' | cut -d' ' -f2); rm -f "$t"
      if [ "$x" = "$y" ] && [ "$h" = HIT ] && echo "$y" | grep -q '"app": "app1"'; then echo "hit"; else echo "X-Cache $h, first $x, second $y"; fi
    expect: "hit"
    within: 30
  - name: Three requests reach app1 at most once
    run: |
      a=$(curl -sS -m 10 http://127.0.0.1:8081/count 2>&1 | jq -r .count 2>&1); for i in 1 2 3; do curl -sS -m 10 -o /dev/null http://shop.example.test/cached; done; b=$(curl -sS -m 10 http://127.0.0.1:8081/count 2>&1 | jq -r .count 2>&1)
      echo "$a $b" | awk '{ print ($1 ~ /^[0-9]+$/ && $2 - $1 <= 1) ? "cached" : "app1 count went from " $1 " to " $2 }'
    expect: "cached"
  - name: The zone is shopcache with a 60 second timeout
    run: sudo nginx -T 2>/dev/null | grep -Eq '^[[:space:]]*js_shared_dict_zone[[:space:]]+zone=shopcache:[^ ;]+.*timeout=(60s|1m)' && echo zone || echo "no js_shared_dict_zone zone=shopcache:... timeout=60s"
    expect: "zone"
solution: |
  sudo tee /etc/nginx/njs/shopcache.js > /dev/null <<'EOF'
  async function cached(r) {
      const cache = ngx.shared.shopcache;
      const hit = cache.get('home');
      if (hit === undefined) {
          const res = await ngx.fetch('http://127.0.0.1:8081/');
          const body = await res.text();
          cache.set('home', body);
          r.headersOut['X-Cache'] = 'MISS';
          r.return(200, body);
          return;
      }
      r.headersOut['X-Cache'] = 'HIT';
      r.return(200, hit);
  }

  export default { cached };
  EOF
  sudo tee /etc/nginx/conf.d/shopcache.conf > /dev/null <<'EOF'
  js_shared_dict_zone zone=shopcache:1m timeout=60s evict;

  server {
      listen 80;
      server_name shop.example.test;
      default_type application/json;

      js_import shopcache.js;

      location = /cached {
          js_content shopcache.cached;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
