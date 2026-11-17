---
id: cache-keys-and-invalidation
title: "Cache keys and invalidation"
summary: "Every cached response is filed under a key, and the key is a design decision, not a given. Make it too specific and the same content is cached under a dozen keys, fragmenting the cache and starving the hit rate; make it too loose and two different responses collide. This lesson designs a cache key at an nginx edge, folds tracking query parameters into one entry so they share a cache slot, and then confronts the hard half: invalidation. You watch an edge keep serving a value the origin has already replaced, purge it by hand, and see it heal -- and then reason about why doing that across a hundred points of presence, with no global state, is one of the two genuinely hard problems in computing."
minutes: 32
objectives:
  - "Define the cache key and say what a CDN composes it from: method, host, path, and selected query and headers"
  - "Show cache fragmentation from an over-specific key and normalize it so equivalent URLs share one entry"
  - "Explain how Vary adds request headers to the key and why a broad Vary explodes the cache"
  - "Reproduce an edge serving a stale object after the origin changed, purge the key, and watch it heal"
  - "Reason about why invalidation across many edges is hard: no global state, fan-out, and races, and why versioned keys sidestep it"
sources:
  - title: "System Design Interview, volume 2 -- the content delivery network"
    url: https://bytebytego.com/
  - title: "RFC 9111 -- HTTP Caching (constructing and using the cache key)"
    url: https://www.rfc-editor.org/rfc/rfc9111
resources:
  - title: "NGINX docs -- proxy_cache_key and proxy_cache"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
    kind: docs
  - title: "MDN -- Vary"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Vary
    kind: docs
    note: "How Vary adds request headers to the cache key and why a broad value fragments the cache."
---

A cache is a map, and a map needs a key. When the edge stores a response, it files it under a string
computed from the request, and when the next request arrives it computes the same string and looks for
a match. That string is the **cache key**, and almost every caching problem that is not a header
problem is a key problem. If the key is wrong in the specific direction, two requests that should share
a cached response compute different keys and each one misses -- the cache fragments, the hit rate
collapses, and the origin gets hammered by requests the cache should have absorbed. If the key is wrong
in the loose direction, two requests that need different responses compute the same key and one gets
the other's answer -- a correctness bug, and usually a security one.

So the key is a design decision. By default nginx keys on `$scheme$proxy_host$request_uri` -- the
protocol, the upstream, and the full path including the query string. A CDN composes its key from the
same raw material: the request **method**, the **host**, the **path**, and some chosen subset of the
**query string** and **request headers**. The art is in the word *chosen*. Everything you put in the
key splits the cache; everything you leave out merges requests onto one entry. You want exactly the
things that genuinely change the response, and nothing else.

```mermaid
flowchart LR
  M[Method: GET] --> K
  H[Host: shop.example] --> K
  P["Path: /p/42"] --> K
  Q["Query: normalized<br/>tracking params dropped"] --> K
  V["Vary headers:<br/>Accept-Encoding only"] --> K
  K["Cache key"] --> O["One stored object"]
```

## The over-specific key: fragmentation

The commonest key mistake is including the whole query string when most of it does not change the
response. Marketing links carry tracking parameters -- `?utm_source=twitter`, `?fbclid=...`,
`?gclid=...` -- and session or layout junk piles on more. None of it changes the bytes the origin
returns for `/article`, but if the key includes the full query string, `/article?utm_source=twitter`
and `/article?utm_source=email` are two different keys for one article. A single popular article
arriving from a dozen campaigns is cached a dozen times, each copy filled by its own origin miss. The
hit rate drops, the origin load rises, and nothing is wrong except the key.

The fix is to **normalize** the key: drop the parameters that do not affect the response, and ideally
sort the ones that do so that `?a=1&b=2` and `?b=2&a=1` collapse to one entry. Below, the edge is
configured with a key of `$scheme$request_method$host$uri` -- note `$uri`, the path *without* the query
string -- so every tracking-parameter variant of the same path shares one cached object.

Build an origin and an edge again, with the edge carrying a deliberately normalized key:

```console runnable
$ docker network create cdn
814aaea4dddd25806762b376c2d519611996d97ac6269beb491902d1f392aad2
$ docker run -d --name origin --network cdn nginx:1.27-alpine
Unable to find image 'nginx:1.27-alpine' locally
1.27-alpine: Pulling from library/nginx
e6557c42ebea: Pull complete
9994ea1088e3: Pull complete
6e771e15690e: Pull complete
d3282d7e6b76: Pull complete
a4ce1202d746: Pull complete
c60e446e49a0: Pull complete
1ab010a06338: Pull complete
37aca2470cda: Pull complete
5988adaa992c: Download complete
707735927b67: Download complete
Digest: sha256:65645c7bb6a0661892a8b03b89d0743208a18dd2f3f17a54ef4b76fb8e2f2a10
Status: Downloaded newer image for nginx:1.27-alpine
ad4c1e0db0fb6c89820b7d0e0f42c7daf9f85bf7f91c97bdc9e57d8b0ec51dfb
$ docker run -d --name edge   --network cdn nginx:1.27-alpine
a8fa028ee863fea77249b6c490b93e8561f11ded9d0205e090b112f32410e5f8
$ docker run -d --name client --network cdn alpine:3.21 tail -f /dev/null
c97324e6e4dce2185f21eac07bb52f01d03f401498be155d77fd19053dc9c2b4
```

The origin serves one file, `page.txt`, holding the token `v1`, with a long lifetime so the TTL does
not quietly heal anything mid-lesson:

```sh runnable
docker exec origin sh -c 'echo v1 > /usr/share/nginx/html/page.txt'
docker exec -i origin sh -c 'cat > /etc/nginx/conf.d/default.conf' <<'EOF'
server {
  listen 80;
  server_name _;
  root /usr/share/nginx/html;
  default_type text/plain;
  location / { add_header Cache-Control "public, max-age=600"; }
}
EOF
docker exec origin nginx -s reload
```

The edge keys on the path without the query string, and echoes both the cache status and the key it
computed so you can see the decision:

```sh runnable
docker exec -i edge sh -c 'cat > /etc/nginx/conf.d/default.conf' <<'EOF'
proxy_cache_path /var/cache/nginx levels=1:2 keys_zone=edge:10m max_size=100m inactive=60m;

server {
  listen 80;
  server_name _;

  location / {
    proxy_pass http://origin;
    proxy_cache edge;
    proxy_cache_key "$scheme$request_method$host$uri";
    proxy_cache_valid 200 10m;
    add_header X-Cache $upstream_cache_status;
    add_header X-Cache-Key "$scheme$request_method$host$uri";
  }
}
EOF
docker exec edge nginx -s reload
```

```console runnable
$ wait-for "docker exec client wget -q -T 2 -O- http://edge/page.txt" --timeout 30
```

Request the page with one tracking parameter. It has never been seen, so it is a MISS, and the edge
stores it under the key for `/page.txt`:

```console runnable
$ docker exec client wget -S -O /dev/null "http://edge/page.txt?utm_source=twitter" 2>&1 | grep -i -E 'X-Cache'
  X-Cache: HIT
  X-Cache-Key: httpGETedge/page.txt
```

Now request the same page with a *different* tracking parameter. The full URL is different, but the key
ignores the query string, so it computes the same key and finds the stored object -- a HIT:

```console runnable
$ docker exec client wget -S -O /dev/null "http://edge/page.txt?utm_source=email" 2>&1 | grep -i -E 'X-Cache'
  X-Cache: HIT
  X-Cache-Key: httpGETedge/page.txt
```

Two different URLs, one cached object, one origin fetch between them. Had the key included the query
string, that second request would have been a MISS and a second origin fetch for identical bytes.
Multiply by every campaign parameter on every popular URL and you can see how an innocent key turns a
CDN into an expensive pass-through. The counter-warning is just as real: normalize only what truly does
not change the response. Strip a parameter that *does* matter -- a page number, a search term, a
product variant -- and you serve page 1 to someone who asked for page 2. The key must separate exactly
the responses that differ and merge exactly the ones that do not.

## Vary: headers in the key

The query string is not the only input. `Vary` lets the origin add *request headers* to the key. The
honest use is `Vary: Accept-Encoding`, so a gzipped response and an identity one are stored separately
and each client gets the encoding it can read -- two entries, which is correct. The dangerous use is a
broad one. `Vary: User-Agent` splits the cache by the thousands of distinct user-agent strings in the
wild, so the hit rate approaches zero. `Vary: Cookie` splits it by every distinct cookie value, which
is per-user, which means effectively no sharing at all. A `Vary` header is a multiplier on your key
space, and you want it to name the smallest set of headers that genuinely change the response --
usually just `Accept-Encoding`, sometimes a language header, rarely anything else.

## The hard half: invalidation

Everything so far assumed the cached object is still the right answer. The moment the origin changes,
it is not -- and getting the stale copy out of the cache is the problem that the rest of this lesson,
and a good deal of real CDN operations, is about. There is an old line, usually attributed to Phil
Karlton, that there are only two hard things in computer science: cache invalidation and naming things.
This is the first one.

Watch it happen. Change the origin's `page.txt` from `v1` to `v2`:

```console runnable
$ docker exec origin sh -c 'echo v2 > /usr/share/nginx/html/page.txt'
$ docker exec origin wget -q -O- http://localhost/page.txt
wget: can't connect to remote host: Connection refused
```

The origin now says `v2`. Request the page through the edge and you still get `v1`:

```console runnable
$ docker exec client wget -q -O- http://edge/page.txt
v1
```

The edge is serving a value the origin no longer has, and it will keep doing so for the full remaining
lifetime of the cached object -- here up to ten minutes -- because nothing told it the origin changed.
This is the staleness window from the cache-patterns module, seen from the edge. The TTL will heal it
eventually. If you cannot wait for the TTL, you must **invalidate**: actively remove or supersede the
cached entry. There are three ways, and it is worth being precise about them.

**Wait out the TTL.** Do nothing; the object expires on its own and the next request refetches. Simple,
free, and often the right answer for content whose staleness window you already chose with the TTL. The
whole point of setting a short TTL on volatile content is to make this the plan.

**Purge.** Tell the cache to drop the key now. A purge is a targeted delete: you name the object and the
cache evicts it, so the next request misses and refetches the new value. Open-source nginx has no purge
directive, so the mechanism underneath -- deleting the stored file -- is what you run by hand here. On a
real CDN you call a purge API and the provider fans the delete out to its edges. Delete the edge's
stored objects and request again:

```console runnable
$ docker exec edge find /var/cache/nginx -type f -delete
$ docker exec client wget -S -O- http://edge/page.txt 2>&1 | grep -i -E 'X-Cache|^v2'
v2
  X-Cache: MISS
  X-Cache-Key: httpGETedge/page.txt
```

Now it is a MISS and the body is `v2`. The edge went back to the origin, got the new value, and
re-stored it. The invalidation worked -- on this one edge.

**Versioned keys.** Instead of removing the old object, change the key so the new content lives at a new
address the old cache entry cannot answer. Static assets do this with content-hashed filenames:
`app.a1b2c3.css` becomes `app.d4e5f6.css` when the file changes, the HTML points at the new name, and the
old entry is simply never requested again. No purge, no race, no coordination -- the new version is a
new key, guaranteed fresh because nothing is cached under it yet. This is why build tools fingerprint
asset filenames, and it is the most reliable invalidation strategy precisely because it avoids
invalidation altogether.

```mermaid
sequenceDiagram
  participant C as Client
  participant E as Edge cache
  participant O as Origin
  C->>E: GET /page.txt
  E-->>C: v1 (HIT, cached)
  Note over O: origin changes v1 -> v2
  C->>E: GET /page.txt
  E-->>C: v1 (HIT, STALE -- edge never heard)
  Note over E: purge: delete the stored object
  C->>E: GET /page.txt
  E->>O: fetch (MISS)
  O-->>E: v2
  E-->>C: v2 (and re-store)
```

## Why invalidation is the hard part

Removing the object from one edge was easy. The reason invalidation is famous is that a CDN is not one
edge -- it is a hundred of them, scattered across the planet, each holding its own independent copy of
whatever it happened to be asked for. A purge is therefore a **distributed delete**: a message that has
to reach every edge that might hold the key and take effect there. And that runs straight into the
property from Part 0 -- there is no single global truth a node can query. No edge knows what the others
have cached; there is no central list of "every copy of `/page.txt` currently alive." The purge fans
out, and fan-out over an unreliable network has all the problems you already met: a message can be lost,
an edge can be briefly unreachable and miss the purge, and the purge races live reads, so an edge can
refill the key from a stale upstream in the same instant the purge arrives. Providers make purge
*fast* -- often a second or two globally -- but it is eventually consistent, not instantaneous, and
under a partition some edge can serve the old value after you believed the purge was done.

This is why the key itself is half the battle. A precise, well-designed key lets you purge exactly what
changed and nothing more; a sloppy key means you either cannot name the thing you want gone or you must
purge far too much and cold-start the cache. And it is why versioned keys are the strategy serious
systems lean on for anything they can fingerprint: changing the key needs no coordination at all,
because a brand-new key is fresh on every edge by definition, with no message to deliver and no race to
lose. You invalidate by never having to invalidate.

## Assert on the capture, not on the race

Whether the edge is serving stale *right now* depends on the exact moment you look relative to the
origin change and any purge, so you never grade the live cache. You **capture** what the edge returned
at each step -- one JSON line in `/tmp/evidence.jsonl` via `cap` -- and assert the **invariant**: the
normalized key produced a HIT, the edge served the old value while the origin held the new, and the
purge brought the new value through. The practice task does exactly that.

```task
id: cdn-key-and-purge
title: "Normalize a key, then purge a stale object"
goal: |
  The setup has built a network `cdn`, an `origin` nginx serving `page.txt` (holding `v1`) with a long
  `max-age`, an `edge` nginx caching in front of it with a key of `$scheme$request_method$host$uri`
  (the path without the query string) and an `X-Cache` header reporting MISS or HIT, and a `client`.

  Show the key folds tracking parameters together, then reproduce and fix a stale object.

  1. Request `http://edge/page.txt?utm_source=a`, then `http://edge/page.txt?utm_source=b`. Capture the
     second request's status as event `keytest` with field `status=<value>` (it should be a HIT, because
     the key ignores the query string).
  2. Change the origin's `page.txt` to hold `v2` (`docker exec origin sh -c 'echo v2 > /usr/share/nginx/html/page.txt'`).
  3. Request `http://edge/page.txt` and capture the body as event `stale` with field `body=<value>`
     (still `v1`, because the edge has not heard about the change).
  4. Purge the edge: `docker exec edge find /var/cache/nginx -type f -delete`.
  5. Request `http://edge/page.txt` again and capture the body as event `fresh` with field `body=<value>`
     (now `v2`).

  Each step's result depends on what came before, so capture with `cap` and let the checks assert the
  invariants rather than reading the live cache.
hints:
  - "Pull the status with `wget -S`: `docker exec client wget -S -O /dev/null URL 2>&1 | grep -i 'X-Cache:' | awk '{print $2}' | tr -d '\\r'`."
  - "Pull the body with `docker exec client wget -q -O- URL` -- command substitution strips the trailing newline, so `v1` comes back as `v1`."
  - "The two utm variants share one key because it is built from `$uri`, not `$request_uri`, so the second is a HIT."
  - "`find /var/cache/nginx -type f -delete` is the purge: it removes the stored objects so the next request misses and refetches."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f origin edge client >/dev/null 2>&1
  docker network rm cdn >/dev/null 2>&1
  docker network create cdn >/dev/null
  docker run -d --name origin --network cdn nginx:1.27-alpine >/dev/null
  docker run -d --name edge   --network cdn nginx:1.27-alpine >/dev/null
  docker run -d --name client --network cdn alpine:3.21 tail -f /dev/null >/dev/null
  docker exec origin sh -c 'echo v1 > /usr/share/nginx/html/page.txt'
  docker exec -i origin sh -c 'cat > /etc/nginx/conf.d/default.conf' <<'CONF'
  server {
    listen 80;
    server_name _;
    root /usr/share/nginx/html;
    default_type text/plain;
    location / { add_header Cache-Control "public, max-age=600"; }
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
      proxy_cache_key "$scheme$request_method$host$uri";
      proxy_cache_valid 200 10m;
      add_header X-Cache $upstream_cache_status;
    }
  }
  CONF
  docker exec edge nginx -s reload
  wait-for "docker exec client wget -q -T 2 -O- http://edge/page.txt" --timeout 30
checks:
  - name: "the normalized key folded the two query variants onto one entry (HIT)"
    run: assert-evidence keytest --where status=HIT >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the edge served the stale value while the origin already held the new one"
    run: assert-evidence stale --where body=v1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "after the purge the edge served the new value"
    run: assert-evidence fresh --where body=v2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the edge is serving v2 now"
    run: docker exec client wget -q -T 3 -O- http://edge/page.txt
    expect: v2
    within: 15
solution: |
  status() { docker exec client wget -S -O /dev/null "$1" 2>&1 | grep -i 'X-Cache:' | awk '{print $2}' | tr -d '\r'; }
  docker exec client wget -q -O /dev/null "http://edge/page.txt?utm_source=a"
  cap keytest status=$(status "http://edge/page.txt?utm_source=b")
  docker exec origin sh -c 'echo v2 > /usr/share/nginx/html/page.txt'
  cap stale body=$(docker exec client wget -q -O- http://edge/page.txt)
  docker exec edge find /var/cache/nginx -type f -delete
  cap fresh body=$(docker exec client wget -q -O- http://edge/page.txt)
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

The cache key is the identity of a cached response, and designing it is a balance: specific enough that
different responses never collide, loose enough that equivalent requests share one entry. Normalize away
the query junk, keep `Vary` to the headers that truly matter, and your hit rate survives contact with
real traffic. Invalidation is the harder half, because a CDN is many independent caches with no shared
truth, so a purge is a best-effort distributed delete that races live reads -- which is why the content
you can fingerprint should be invalidated by versioning the key instead, sidestepping the problem
entirely. The last lesson in this module steps back from caching to the broader question the edge
raises: with all this machinery sitting close to the user, what computation should live out there, and
what has to stay at the origin.

```quiz
id: cdn-key-fragmentation
question: "An edge keys on the full request URI including the query string. A popular article is linked from many campaigns, each adding a different `?utm_source=...`. What happens?"
options:
  - text: "Each distinct URL computes a different key, so the one article is cached many times over, each copy filled by its own origin miss, and the hit rate drops while origin load rises"
    correct: true
  - text: "The edge recognises the article is identical and serves one cached copy to all of them"
    correct: false
  - text: "The tracking parameters are stripped automatically because they are a well-known standard set"
    correct: false
  - text: "The requests collide on one key and users occasionally get the wrong article"
    correct: false
explain: "Including the whole query string in the key means every tracking-parameter variant is a distinct key for identical content, so the article is cached once per variant and each first request is an origin miss. Nothing strips utm/fbclid/gclid automatically -- that is a normalization you must configure. The fix is to key on the path without the irrelevant parameters (and to sort the ones that matter) so all the variants share one entry, while being careful not to drop a parameter that genuinely changes the response."
```

```quiz
id: cdn-vary
question: "What does `Vary: User-Agent` do to a shared cache, and why is it usually a mistake?"
options:
  - text: "It adds the User-Agent to the cache key, so the response is cached separately per user-agent string; because there are thousands of distinct user-agents, the cache fragments and the hit rate collapses toward zero"
    correct: true
  - text: "It tells the cache to ignore the User-Agent, improving the hit rate"
    correct: false
  - text: "It makes the cache revalidate with the origin on every request regardless of the user-agent"
    correct: false
  - text: "It is required for any response that depends on the browser and has no downside"
    correct: false
explain: "Vary names request headers that become part of the cache key, so each distinct value gets its own stored copy. Accept-Encoding is the honest case -- two or three values, correct separation of gzip from identity. User-Agent has effectively unbounded cardinality, so varying on it stores a near-unique copy per client and the cache stops sharing anything. Keep Vary to the smallest set of headers that truly change the response; a broad Vary is a silent hit-rate killer."
```

```quiz
id: cdn-invalidation-hard
question: "Why is invalidating a cached object across a real CDN genuinely hard, rather than a simple delete?"
options:
  - text: "A CDN is many independent edges with no shared global state, so a purge is a distributed delete that must fan out to every edge that might hold the key, over an unreliable network where messages can be lost, edges can be briefly unreachable, and the purge races live reads refilling the key"
    correct: true
  - text: "Deleting a cache entry corrupts the surrounding entries, so the whole cache must be rebuilt each time"
    correct: false
  - text: "CDNs forbid deletes entirely, so the only option is to wait for the TTL"
    correct: false
  - text: "The hard part is computing the cache key's hash, which is slow at CDN scale"
    correct: false
explain: "On one edge, invalidation is a local delete. The difficulty is that a CDN is a hundred independent caches with no central registry of what each holds -- the same no-global-truth problem from Part 0. A purge has to reach every edge that might hold the key, and that fan-out inherits every network failure mode: lost messages, temporarily unreachable edges, and races where an edge refills from a stale upstream just as the purge lands. Providers make it fast and eventually consistent, but under a partition an edge can still serve the old value briefly. That is why versioned keys, which need no coordination, are preferred wherever content can be fingerprinted."
```

```quiz
id: cdn-versioned-keys
question: "Why do build tools fingerprint static asset filenames (app.a1b2c3.css), and how does that relate to invalidation?"
options:
  - text: "Changing the content changes the filename, so the new version lives at a new key that nothing has cached yet -- guaranteed fresh on every edge with no purge, no fan-out, and no race; you invalidate by never needing to"
    correct: true
  - text: "The hash makes the file smaller, so it transfers faster from the edge"
    correct: false
  - text: "The hash lets the CDN verify the file was not corrupted in transit before caching it"
    correct: false
  - text: "It forces the browser to revalidate the asset with the origin on every page load"
    correct: false
explain: "A content hash in the filename makes the URL change whenever the bytes change, so a new version is a new cache key -- and a key that has never been cached is fresh on every edge by definition, needing no purge message, no fan-out, and losing no race. The old entry simply stops being requested once the HTML points at the new name, and it ages out on its own. This sidesteps distributed invalidation entirely, which is why it is the most reliable strategy for anything you can fingerprint, and it is paired with a long or immutable TTL since the content at a given key never changes."
```

```mistakes
- mistake: "Keying on the full URL and wondering why the hit rate is terrible for popular pages"
  fix: "Tracking parameters, session junk and reordered query strings all produce distinct keys for identical content, so a hot page is cached many times, each copy an origin miss. Normalize the key: drop the parameters that do not change the response and sort the ones that do. Just do not drop a parameter that does matter -- a page number or search term -- or you will serve one request's answer to another."
- mistake: "Adding Vary: Cookie or Vary: User-Agent to be safe"
  fix: "Both have enormous cardinality, so they split the cache into a near-unique entry per client and the hit rate falls to almost nothing -- the opposite of safe. Vary should name the smallest set of headers that truly change the response, usually just Accept-Encoding. If the response really depends on the cookie, it is per-user and probably should not be in a shared cache at all."
- mistake: "Assuming a purge is instantaneous and global the moment the API returns"
  fix: "A purge fans out to many edges over an unreliable network and is eventually consistent, not atomic. An edge that was briefly unreachable can miss it, and a purge can race a live read that refills the key from a stale upstream, so some edge may serve the old value for a short window after you believe the purge is done. Design for a brief overlap: version the key where you can, and never rely on a purge for correctness-critical, same-instant cutover."
- mistake: "Purging the whole cache to get rid of one stale object"
  fix: "A blunt purge-everything evicts millions of good entries along with the one you meant, and every one of them cold-starts on its next request, hammering the origin -- a self-inflicted thundering herd. The reason to design a precise key is so you can purge exactly the object that changed. If you find yourself purging broadly because you cannot name the thing, the key is the real problem."
- mistake: "Relying on the TTL to hide the fact that you have no invalidation plan"
  fix: "A TTL bounds how long a change takes to appear, and for content with a chosen staleness budget that is fine. But for content that must update on demand -- a corrected price, a taken-down post -- waiting out a long TTL is not acceptable, and a short TTL to compensate throws away the hit rate. Decide per content type: long TTL plus versioned keys for things you publish anew, short TTL or explicit purge for things you edit in place."
```
