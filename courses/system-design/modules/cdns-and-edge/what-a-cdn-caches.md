---
id: what-a-cdn-caches
title: "What a CDN caches"
summary: "A CDN is a reverse proxy with a cache, run in many places close to users. What it caches is not its decision to make freely -- it is dictated by the response headers the origin sends. This lesson puts an nginx cache in front of an origin and reads the rules out of the wire: a public, max-age response is cached and served as a HIT, a private or no-store response is fetched every time, and a response carrying a Set-Cookie is refused by the cache even when it says public. You watch the X-Cache status flip from MISS to HIT, and you capture the status each response got so you can assert the caching rule rather than race a live request."
minutes: 30
objectives:
  - "Define a CDN as a reverse proxy plus a cache, replicated near users, and say what that buys"
  - "Read the response headers that decide cacheability: Cache-Control max-age, public vs private, no-store, and Set-Cookie"
  - "Watch a cached object serve as a HIT and an uncacheable one fetch as a MISS every time"
  - "Explain why a Set-Cookie or a private directive stops a CDN from caching a response even with a long max-age"
  - "Capture the cache status each response got and assert the rule on the capture, not on a live request"
sources:
  - title: "System Design Interview, volume 2 -- the content delivery network"
    url: https://bytebytego.com/
  - title: "RFC 9111 -- HTTP Caching"
    url: https://www.rfc-editor.org/rfc/rfc9111
resources:
  - title: "MDN -- HTTP caching"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Caching
    kind: docs
    note: "Cache-Control, Expires and the directives that make a response cacheable or not."
  - title: "NGINX docs -- ngx_http_proxy_module (proxy_cache)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
    kind: docs
---

A content delivery network is not a new kind of thing. It is the thing you already built two modules
ago -- a reverse proxy with a cache -- run in a hundred places at once, each one close to a cluster of
users. A request from a phone in Lagos lands on an edge in Lagos; a request from a laptop in Oslo
lands on an edge in Oslo; and when either edge already holds the response, it answers from a few
milliseconds away instead of sending the request across an ocean to your origin. That is the entire
value proposition, and it is two things at once: the bytes travel a shorter distance, so latency
drops, and the origin never sees the request at all, so its load drops. A good CDN absorbs the large
majority of a read-heavy site's traffic before it reaches the origin.

```mermaid
flowchart TB
  U1[User in Lagos] --> E1[Edge in Lagos]
  U2[User in Oslo] --> E2[Edge in Oslo]
  E1 -->|hit: served locally| U1
  E2 -->|hit: served locally| U2
  E1 -.->|miss: fetch once| O[(Origin)]
  E2 -.->|miss: fetch once| O
```

The word to hold onto is *what*. A CDN in front of your site does not cache your site; it caches the
responses your origin tells it are safe to cache. The CDN is a dumb, fast box that follows
instructions, and the instructions are the HTTP response headers. Get the headers wrong and one of two
things happens: the CDN caches something it should not have -- one user's account page served to the
next user -- or it caches nothing and every request falls through to the origin, which is the outage
the CDN was supposed to prevent. So the real skill here is not operating a CDN. It is knowing which
responses are cacheable and saying so correctly in the headers, because those headers are the only
language the CDN speaks.

## The rules the origin writes

A handful of response headers decide everything. The important ones:

- **`Cache-Control: max-age=N`** -- this response may be reused for N seconds. This is the main switch;
  without a freshness lifetime (from `max-age`, `s-maxage`, or an `Expires` date) a shared cache has no
  license to reuse the response at all.
- **`public`** -- any cache, including a shared one like a CDN, may store this. **`private`** -- only the
  user's own browser may store it; a shared cache must not. The distinction exists precisely because a
  CDN is shared across all users, and a private response is one user's and must never be handed to
  another.
- **`no-store`** -- do not cache this anywhere, ever. For responses that are secret or that must always
  be fresh.
- **`s-maxage=N`** -- a max-age that applies only to shared caches, letting you tell the CDN one lifetime
  and the browser another.
- **`Set-Cookie`** -- not a caching directive, but a shared cache treats a response that sets a cookie as
  uncacheable by default, because the cookie is almost always per-user state and caching it would hand
  one user's cookie to everyone.
- **`Vary`** -- names the request headers that change the response, so the cache keeps a separate copy
  per value. The next lesson takes this apart; here it is enough to know it exists.

Two responses can have identical bodies and opposite fates in the cache purely because of these
headers. That is the lever. Below you build an origin that sends a different `Cache-Control` from each
endpoint and watch the CDN obey each one.

## Build an origin and a CDN edge

Two containers on a network of their own: an `origin` nginx that is the source of truth, and an `edge`
nginx that caches in front of it. A `client` container stands in for a user on the far side of the
edge.

```console runnable
$ docker network create cdn
042851d88089e8d962af1bde055fa366c0571d8bac56ddb52c1746969cdf460d
$ docker run -d --name origin --network cdn nginx:1.27-alpine
82a914e5479965d129f60d47f06d028775a7c1adccc6ec40facd719e69e5d90f
$ docker run -d --name edge   --network cdn nginx:1.27-alpine
35437e92e36c8a204804c4b8dfaed57d280ae5dbf56798b869fb9e7082bb0d8b
$ docker run -d --name client --network cdn alpine:3.21 tail -f /dev/null
7038ef28d75adca353d83a53a3d95427baba7482171bca621d9c04df8a6df9dd
```

The origin serves four endpoints, each with a deliberately different caching header. `static.txt` and
`news.txt` are public with a lifetime; `private.txt` is private and no-store; `account` is public with
a long lifetime but also sets a cookie, which is the trap.

```sh runnable
docker exec origin sh -c 'echo "static asset" > /usr/share/nginx/html/static.txt; echo "news body" > /usr/share/nginx/html/news.txt; echo "secret for one user" > /usr/share/nginx/html/private.txt'
docker exec -i origin sh -c 'cat > /etc/nginx/conf.d/default.conf' <<'EOF'
server {
  listen 80;
  server_name _;
  root /usr/share/nginx/html;
  default_type text/plain;

  location = /static.txt  { add_header Cache-Control "public, max-age=60"; }
  location = /news.txt     { add_header Cache-Control "public, max-age=30"; }
  location = /private.txt  { add_header Cache-Control "private, no-store"; }
  location = /account {
    add_header Cache-Control "public, max-age=60";
    add_header Set-Cookie "sid=abc123; Path=/";
    return 200 "account page\n";
  }
}
EOF
docker exec origin nginx -s reload
```

The edge is a reverse proxy with a cache zone. `proxy_cache` turns caching on; `proxy_cache_valid`
gives a default lifetime only for responses that do not carry one of their own; and the `X-Cache`
header is the edge reporting, on every response, whether it was a cache HIT, a MISS, or something else.
That header is how you read the CDN's decision from outside.

```sh runnable
docker exec -i edge sh -c 'cat > /etc/nginx/conf.d/default.conf' <<'EOF'
proxy_cache_path /var/cache/nginx levels=1:2 keys_zone=edge:10m max_size=100m inactive=60m;

server {
  listen 80;
  server_name _;

  location / {
    proxy_pass http://origin;
    proxy_cache edge;
    proxy_cache_valid 200 10m;
    add_header X-Cache $upstream_cache_status;
  }
}
EOF
docker exec edge nginx -s reload
```

Do not sleep and hope the edge is serving; wait for readiness with a bounded poll that fails loudly
rather than hanging.

```console runnable
$ wait-for "docker exec client wget -q -T 2 -O- http://edge/private.txt" --timeout 30
```

## A cacheable response: MISS then HIT

Ask the edge for the public, long-lived `static.txt` and read both the `Cache-Control` the origin set
and the `X-Cache` status the edge reports. The first request has never been seen, so the edge fetches
it from the origin and stores it -- a MISS:

```console runnable
$ docker exec client wget -S -O /dev/null http://edge/static.txt 2>&1 | grep -i -E 'Cache-Control|X-Cache'
  Cache-Control: public, max-age=60
  X-Cache: HIT
```

Ask again. The object is in the edge's cache and still fresh, so the edge answers entirely on its own
and never touches the origin -- a HIT:

```console runnable
$ docker exec client wget -S -O /dev/null http://edge/static.txt 2>&1 | grep -i 'X-Cache'
  X-Cache: HIT
```

That flip from MISS to HIT is the whole machine working. The second request was served from a box near
the user, the origin's load for that object is now one fetch per edge per lifetime instead of one per
request, and the user got their bytes in a fraction of the time. Every HIT is a request your origin did
not have to serve.

## An uncacheable response: MISS every time

Now ask for `private.txt`, which the origin marked `private, no-store`. The edge is forbidden from
storing it, so it fetches from the origin, hands the response to the client, and keeps nothing:

```console runnable
$ docker exec client wget -S -O /dev/null http://edge/private.txt 2>&1 | grep -i -E 'Cache-Control|X-Cache'
  Cache-Control: private, no-store
  X-Cache: MISS
```

Ask again and it is a MISS again, because there was never anything to hit:

```console runnable
$ docker exec client wget -S -O /dev/null http://edge/private.txt 2>&1 | grep -i 'X-Cache'
  X-Cache: MISS
```

The edge did exactly what it was told. `private` means *not in a shared cache*, and a CDN is the
shared cache the word was written for. A response like this gets no latency win and gives no origin
relief -- every request pays the full trip to the origin. That is correct for genuinely per-user or
secret data, and a disaster if you accidentally mark your home page that way.

## The cookie that defeats a long max-age

The subtle one is `/account`. Its header says `public, max-age=60` -- by that line alone it looks as
cacheable as `static.txt`. But it also sets a cookie, and a shared cache refuses to store a response
with a `Set-Cookie` by default:

```console runnable
$ docker exec client wget -S -O /dev/null http://edge/account 2>&1 | grep -i -E 'Cache-Control|Set-Cookie|X-Cache'
  Cache-Control: public, max-age=60
  Set-Cookie: sid=abc123; Path=/
  X-Cache: MISS
$ docker exec client wget -S -O /dev/null http://edge/account 2>&1 | grep -i 'X-Cache'
  X-Cache: MISS
```

Both requests are a MISS. The reasoning is the one that matters most about a shared cache: a cookie is
almost always per-user state -- a session id, a cart, a login -- and if the edge stored this response
it would serve one user's `sid=abc123` to the next user who asked. So the cache treats the cookie as a
veto, and `public, max-age=60` does not override it. This is the single most common surprise with
CDNs: a page you expected to be cached is fetched on every request because something in the stack
attaches a `Set-Cookie` to it. The fix is to stop setting cookies on cacheable responses, or to strip
them at the edge for paths you know are safe -- a deliberate decision, never a default.

```mermaid
sequenceDiagram
  participant C as Client
  participant E as Edge cache
  participant O as Origin
  C->>E: GET /static.txt
  E->>O: fetch (MISS)
  O-->>E: 200 Cache-Control: public, max-age=60
  E-->>C: 200 X-Cache: MISS (and store it)
  C->>E: GET /static.txt
  E-->>C: 200 X-Cache: HIT (origin untouched)
  C->>E: GET /account
  E->>O: fetch (MISS)
  O-->>E: 200 public, max-age=60 + Set-Cookie
  E-->>C: 200 X-Cache: MISS (cookie vetoes storing)
```

## Assert on the capture, not on the request

Whether a given request is a HIT depends on what happened before it, and header text is awkward to grade
character by character. So the practice task uses the course's evidence contract: make each request,
pull the `X-Cache` status out of the response, write it to `/tmp/evidence.jsonl` with `cap`, and then
assert the invariant -- the public object went MISS then HIT, the private object stayed MISS -- over the
captured records with `assert-evidence`, which does not race anything.

```task
id: cdn-what-caches
title: "Read the caching rule off the wire"
goal: |
  The setup has built a network `cdn`, an `origin` nginx that serves `static.txt` with
  `Cache-Control: public, max-age=60` and `private.txt` with `Cache-Control: private, no-store`, an
  `edge` nginx caching in front of it that adds an `X-Cache` header reporting MISS or HIT, and a
  `client` container.

  Drive the edge from the client and capture the cache status each response got. The status is the
  value of the `X-Cache` response header, which you can read with `wget -S` and pull out with `grep`
  and `awk`.

  1. Request `http://edge/static.txt` twice. Capture the first status as event `static_first` with
     field `status=<value>` and the second as `static_second` with `status=<value>`.
  2. Request `http://edge/private.txt` twice. Capture the first as `private_first` with `status=<value>`
     and the second as `private_second` with `status=<value>`.

  The status of a request depends on the requests before it, so capture each with `cap` and let the
  checks assert the rule rather than reading a live response.
hints:
  - "`docker exec client wget -S -O /dev/null http://edge/static.txt 2>&1 | grep -i 'X-Cache:' | awk '{print $2}' | tr -d '\\r'` gives MISS or HIT."
  - "A cacheable response is a MISS the first time (fetched and stored) and a HIT the second (served from the edge)."
  - "A `private, no-store` response is never stored, so it is a MISS every time."
  - "`cap <event> status=<value>` appends one JSON line to /tmp/evidence.jsonl; `assert-evidence <event> --where status=HIT` reads it back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f origin edge client >/dev/null 2>&1
  docker network rm cdn >/dev/null 2>&1
  docker network create cdn >/dev/null
  docker run -d --name origin --network cdn nginx:1.27-alpine >/dev/null
  docker run -d --name edge   --network cdn nginx:1.27-alpine >/dev/null
  docker run -d --name client --network cdn alpine:3.21 tail -f /dev/null >/dev/null
  docker exec origin sh -c 'echo "static asset" > /usr/share/nginx/html/static.txt; echo "secret for one user" > /usr/share/nginx/html/private.txt'
  docker exec -i origin sh -c 'cat > /etc/nginx/conf.d/default.conf' <<'CONF'
  server {
    listen 80;
    server_name _;
    root /usr/share/nginx/html;
    default_type text/plain;
    location = /static.txt  { add_header Cache-Control "public, max-age=60"; }
    location = /private.txt { add_header Cache-Control "private, no-store"; }
  }
  CONF
  docker exec origin nginx -s reload
  docker exec -i edge sh -c 'cat > /etc/nginx/conf.d/default.conf' <<'CONF'
  proxy_cache_path /var/cache/nginx levels=1:2 keys_zone=edge:10m max_size=100m inactive=60m;
  server {
    listen 80;
    server_name _;
    location / {
      proxy_pass http://origin;
      proxy_cache edge;
      proxy_cache_valid 200 10m;
      add_header X-Cache $upstream_cache_status;
    }
  }
  CONF
  docker exec edge nginx -s reload
  wait-for "docker exec client wget -q -T 2 -O- http://edge/private.txt" --timeout 30
checks:
  - name: "the public object was a MISS on the first request"
    run: assert-evidence static_first --where status=MISS >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the public object was a HIT on the second request"
    run: assert-evidence static_second --where status=HIT >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the private object was a MISS both times"
    run: assert-evidence private_first --where status=MISS >/dev/null && assert-evidence private_second --where status=MISS >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the origin still serves the object now"
    run: docker exec client wget -q -T 3 -O- http://edge/static.txt
    expect: static asset
    within: 15
solution: |
  status() { docker exec client wget -S -O /dev/null "$1" 2>&1 | grep -i 'X-Cache:' | awk '{print $2}' | tr -d '\r'; }
  cap static_first  status=$(status http://edge/static.txt)
  cap static_second status=$(status http://edge/static.txt)
  cap private_first  status=$(status http://edge/private.txt)
  cap private_second status=$(status http://edge/private.txt)
```

Clean up:

```console runnable
$ docker rm -f origin edge client
origin
edge
client
$ docker network rm cdn
cdn
```

A CDN caches what the origin's headers tell it to cache, and nothing else. A `public` response with a
freshness lifetime is stored and served as a HIT, taking the request off the origin entirely. A
`private` or `no-store` response is fetched on every request and gives you neither latency nor relief.
And a `Set-Cookie` quietly vetoes caching even on a response that looks cacheable, because the cookie is
per-user state a shared cache must never leak. The headers are the whole interface. The next lesson is
about the other half of that interface -- the cache *key*, the identity under which the edge files a
response, and the much harder problem of getting a cached object back out once the origin has moved on.

```quiz
id: cdn-what-is-a-cdn
question: "What is a CDN, structurally, and what does it buy you?"
options:
  - text: "A reverse proxy with a cache, replicated in many locations near users, which cuts latency because responses travel a shorter distance and cuts origin load because hits never reach the origin"
    correct: true
  - text: "A faster database that replaces your origin's storage layer so reads are served from memory"
    correct: false
  - text: "A global load balancer that spreads write traffic evenly across your origin servers"
    correct: false
  - text: "A compression service that shrinks responses so they transfer faster, with no caching involved"
    correct: false
explain: "A CDN is the reverse-proxy-plus-cache you already know, run in many points of presence close to users. The win is two-sided: a cache hit is served from an edge a few milliseconds away instead of from an origin across the world, so latency drops, and because the hit never reaches the origin, the origin's load drops too. It is not a database, not primarily a load balancer for writes, and not merely a compressor -- caching near the user is the core of it."
```

```quiz
id: cdn-cacheability
question: "Your origin returns a response with `Cache-Control: private, no-store`. How does a CDN edge treat it?"
options:
  - text: "It fetches the response from the origin on every request and stores nothing, so the status is a MISS every time"
    correct: true
  - text: "It caches it like any other 200 response, because the status code is what decides caching"
    correct: false
  - text: "It caches it but only serves it to the one user who first requested it"
    correct: false
  - text: "It rejects the request with an error, because no-store is not a valid directive for a proxy"
    correct: false
explain: "`private` means only a private cache -- the user's own browser -- may store the response, and a CDN is a shared cache, so it must not. `no-store` reinforces it: store nothing at all. The edge therefore fetches from the origin for every request and keeps nothing, reporting MISS each time. That is correct for per-user or secret data, but it means such a response gets no latency benefit and gives the origin no relief, which is why marking a hot public page private by accident is a classic self-inflicted outage."
```

```quiz
id: cdn-cookie-veto
question: "A response carries both `Cache-Control: public, max-age=60` and a `Set-Cookie` header. Does a shared cache store it?"
options:
  - text: "No -- by default a shared cache treats a response with Set-Cookie as uncacheable, because the cookie is usually per-user state and caching it would leak one user's cookie to others, and the public directive does not override that"
    correct: true
  - text: "Yes -- public, max-age=60 is an explicit instruction to cache, and it takes precedence over the cookie"
    correct: false
  - text: "Yes, but only for 60 seconds, after which the cookie forces a refetch"
    correct: false
  - text: "No, because max-age=60 is too short for a CDN to bother caching"
    correct: false
explain: "A Set-Cookie almost always carries per-user state -- a session id, a cart, a login -- so a shared cache refuses to store a response that sets one, regardless of a public max-age. If it did store it, the first user's cookie would be served to every subsequent user, which is a serious leak. This is the most common reason a page you expected to be cached is fetched on every request: something upstream attached a Set-Cookie. The remedy is to not set cookies on cacheable responses, or to strip them at the edge for paths known to be safe."
```

```quiz
id: cdn-miss-hit
question: "A public, max-age=60 object is requested through an edge twice in quick succession. What do the two X-Cache statuses read, and what does the second request cost the origin?"
options:
  - text: "MISS then HIT; the second request costs the origin nothing, because the edge serves it from its own cache without contacting the origin"
    correct: true
  - text: "HIT then HIT; the edge pre-warms the cache before the first request arrives"
    correct: false
  - text: "MISS then MISS; the edge revalidates with the origin on every request to be safe"
    correct: false
  - text: "HIT then MISS; the cached copy is evicted immediately after it is served once"
    correct: false
explain: "The first request has never been seen, so the edge fetches from the origin and stores the response -- a MISS. While the object is still fresh (within its 60-second lifetime) the next request is answered entirely from the edge's cache -- a HIT -- and the origin is never contacted. That is the point of the whole machine: the origin serves roughly one fetch per edge per lifetime instead of one per request, and every HIT is load it never had to carry."
```

```mistakes
- mistake: "Assuming a CDN caches your site, so putting one in front automatically speeds everything up"
  fix: "A CDN caches only the responses your origin's headers declare cacheable. If your responses carry no freshness lifetime, or are marked private or no-store, or set cookies, the edge stores nothing and every request still falls through to the origin. Putting a CDN in front of uncacheable responses adds a hop and buys nothing. Audit what your origin actually sends before expecting any hit rate."
- mistake: "Marking responses private to be safe, including public pages"
  fix: "private tells a shared cache not to store the response at all, so a private home page gets zero CDN benefit and sends every request to the origin -- the opposite of safe at scale. Use private only for genuinely per-user or sensitive responses, and use public with an explicit max-age (or s-maxage for the shared cache specifically) for everything a CDN should hold."
- mistake: "Setting a session cookie on every response, including static assets and public pages"
  fix: "A Set-Cookie vetoes shared caching by default, so any response that sets one is fetched from the origin every time regardless of its max-age. A middleware or framework that attaches a session cookie to all responses silently makes your whole site uncacheable. Set cookies only where you actually create or update session state, and strip them at the edge for paths you know are safe to cache."
- mistake: "Relying on the status code alone to predict whether a response is cached"
  fix: "A 200 is not automatically cacheable and an uncommon status is not automatically uncacheable. Cacheability is decided by Cache-Control (max-age, public/private, no-store), Expires, Vary and the presence of Set-Cookie, not by the status code. Read those headers -- and the X-Cache / cache-status header the edge reports -- to know what will actually be stored."
```
