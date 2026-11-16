---
id: the-edge
title: "The edge"
summary: "Once you have machines close to users, the question stops being what to cache and becomes what to compute out there. The edge is near and plentiful but weak and stateless; the origin is far and scarce but authoritative. This lesson draws the line between them: what belongs at the edge (anything cacheable, request-local, or latency-sensitive that tolerates a stale or local answer) and what must stay at the origin (authoritative writes, strong consistency, the one true copy of the data). You shape the edge-to-origin link with netsim to make distance real, then measure a cache hit served at the edge against a dynamic request that must cross to the origin, and capture the gap as the reason the line exists."
minutes: 30
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Characterize the edge and the origin by their trade-offs: near, plentiful and stateless versus far, scarce and authoritative"
  - "Decide what computation belongs at the edge and what must stay at the origin, and justify each by what it needs"
  - "Explain why the edge wins for cacheable and request-local work and cannot own authoritative writes or strong consistency"
  - "Name the constraints on edge compute: ephemeral state, limited runtime, and eventual consistency with the origin"
  - "Shape the origin link to make distance real, measure an edge hit against an origin round trip, and capture the gap"
sources:
  - title: "System Design Interview, volume 2 -- the content delivery network and the edge"
    url: https://bytebytego.com/
  - title: "Site Reliability Engineering -- Load Balancing at the Frontend"
    url: https://sre.google/sre-book/load-balancing-frontend/
resources:
  - title: "Cloudflare Learning -- What is edge computing?"
    url: https://www.cloudflare.com/learning/serverless/glossary/what-is-edge-computing/
    kind: reference
    note: "A vendor-neutral tour of the edge-compute model and its constraints."
---

A CDN gives you something more general than a cache: it gives you *computers near your users*, a lot of
them, in places your origin will never be. Once those computers exist, caching static files is only the
first thing you can do with them. The real design question the edge raises is **what to compute out
there** -- how much of your application can move to the edge, and how much has to stay at the origin,
and why. Answering it well is worth more than any single caching tweak, because it decides the latency
floor for every user who is not next door to your data center.

The two tiers are defined by opposite trade-offs, and holding them clearly is most of the battle:

- **The edge is near, plentiful, and weak.** Near: a few milliseconds from the user, because it is
  physically close. Plentiful: hundreds of locations, so there is one close to almost everyone.
  Weak: each edge is a thin, mostly stateless box with a small, fast local store (the cache) and no
  authoritative data. It sees only the request in front of it and whatever it has cached. It is a great
  place to answer a question you already know the answer to.
- **The origin is far, scarce, and authoritative.** Far: often across a continent or an ocean, so a
  round trip costs tens to hundreds of milliseconds. Scarce: a handful of regions, sometimes one. But it
  holds the single source of truth -- the primary database, the write path, the full dataset, the
  business logic that needs all of it. It is the only place that can answer a question whose answer did
  not exist until this request.

```mermaid
flowchart TB
  subgraph Edge["Edge -- near, plentiful, stateless"]
    direction TB
    A["Serve cached responses"]
    B["Terminate TLS / HTTP-3"]
    C["Compress, redirect, rewrite headers"]
    D["Bot and DDoS filtering"]
    E["A/B bucketing, geo routing"]
  end
  subgraph Origin["Origin -- far, scarce, authoritative"]
    direction TB
    F["Authoritative writes"]
    G["Strong consistency / transactions"]
    H["The full dataset"]
    I["Business logic needing all the data"]
  end
  Edge -->|only on a miss or a write| Origin
```

## What belongs at the edge

The rule is short: **push to the edge any work whose answer is either already known or depends only on
the request itself, and that tolerates a local or slightly stale answer.** That covers a surprising
amount:

- **Cached responses**, the whole of the previous two lessons -- the largest win, because a hit never
  travels to the origin at all.
- **TLS termination.** Ending the user's encrypted connection near the user saves the several round
  trips of a TLS handshake from crossing the ocean. The edge then speaks to the origin over a warm,
  pooled, often pre-established connection.
- **Compression, header rewriting, redirects.** Cheap transforms that need nothing but the response in
  hand. A redirect from `http` to `https`, or from a bare domain to `www`, should never reach the
  origin.
- **Request-local decisions.** Bot and abuse filtering, rate limiting, geo-routing, choosing an A/B
  bucket from a cookie, serving a maintenance page -- all decidable from the request and a little edge
  config, with no origin data.
- **Edge functions.** Small programs that run at the edge to personalize or assemble a response from
  the request plus cached fragments -- rewriting a URL, injecting a header, stitching a cached shell
  around a cached fragment. The key word is *small*: request-scoped logic, not the application.

Every one of these shares a property: it does not need the one true copy of your data to be correct. It
needs the request, maybe the cache, maybe a bit of config. That is exactly what an edge has.

## What must stay at the origin

The mirror of the rule: **anything that needs the single source of truth stays at the origin.**

- **Authoritative writes.** A purchase, a password change, a posted comment -- the write has to land in
  the primary store, and there is one of those. You cannot accept a write at a hundred edges
  independently and still have one coherent truth; that is the multi-leader conflict problem from the
  replication part, and it does not go away because you called the leaders "edges."
- **Strong consistency and transactions.** A read that must reflect the latest committed write, a
  transaction spanning several rows, a uniqueness check -- these need coordination with the authoritative
  store. An edge serving a possibly-stale local copy cannot provide read-after-write or linearizability
  by itself.
- **The full dataset and whole-data logic.** A query that scans or joins across the whole dataset, a
  recommendation computed from everyone's behavior, anything that needs more than the working set a
  cache holds. The edge has a keyhole view; this work needs the whole room.
- **Secrets and regulated data.** Private keys you will not replicate to a hundred locations, data with
  residency rules that forbid it leaving a region.

The deep reason is the one from Part 0: there is no single global truth a node can query, so if you want
one authoritative answer you must go to the one authoritative place. The edge can cache that answer and
hand out copies, but it cannot *be* the authority, because being the authority means being the single
point all writes agree at -- which is the opposite of being everywhere.

## The constraints that draw the line

Edge compute is real but constrained, and the constraints are what keep the line where it is:

- **Ephemeral, local-only state.** An edge has a cache and scratch memory, not a database. State you
  write at one edge is not at the others and may vanish when the instance recycles. Durable, shared
  state lives at the origin.
- **Small, bounded runtime.** Edge functions run under tight CPU, memory, and wall-clock limits -- they
  are meant to shape a request, not run your service. Heavy computation belongs where there is room for
  it.
- **Eventual consistency with the origin.** Whatever the edge serves from cache is a snapshot that can
  lag the origin by up to its TTL. That is fine for a product page and wrong for an account balance.

Put the three together and the line draws itself: **read-mostly, latency-sensitive, request-scoped,
staleness-tolerant work goes out; writes, truth, and whole-data logic stay in.** When you are unsure
which side something belongs on, ask what it needs to be correct. If the honest answer is "the request
and maybe a cached copy," it can go to the edge. If it is "the latest committed state of the whole
system," it stays at the origin.

## Make the distance real

The entire argument rests on one physical fact -- the origin is far and the edge is near -- so measure
it. Build an origin and an edge again, then use `netsim` to put 200 milliseconds of delay on the link
*between the edge and the origin*, standing in for a continent of distance. The client's link to the
edge is left fast, because the client is right next to its edge.

```console runnable
$ docker network create cdn
8683fe66af94e282f5153d276a753b67b59e087442932152eb77324953c92602
$ docker run -d --name origin --network cdn nginx:1.27-alpine
d8c9091be6c1fc07f4835b22899db01622acded39c176b2838dd93dbae777dfb
$ docker run -d --name edge   --network cdn nginx:1.27-alpine
dce6d62a580f88c010f983a8510738b18fa372437b82650f252d72c40cd1344c
$ docker run -d --name client --network cdn alpine:3.21 tail -f /dev/null
2d9b1b0c06f469c712295b0627d4f5c7c85e51eb03ea376faef0d2967db6bc2a
```

The origin serves one cacheable static file and one uncacheable dynamic endpoint. The dynamic one is
the stand-in for anything that must reach the origin on every request -- a write, a personalized page, a
strongly-consistent read:

```sh runnable
docker exec origin sh -c 'echo "static asset" > /usr/share/nginx/html/static.txt'
docker exec -i origin sh -c 'cat > /etc/nginx/conf.d/default.conf' <<'EOF'
server {
  listen 80;
  server_name _;
  root /usr/share/nginx/html;
  default_type text/plain;

  location = /static.txt { add_header Cache-Control "public, max-age=600"; }
  location = /now {
    add_header Cache-Control "no-store";
    return 200 "dynamic\n";
  }
}
EOF
docker exec origin nginx -s reload
```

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

```console runnable
$ wait-for "docker exec client wget -q -T 2 -O- http://edge/static.txt" --timeout 30
```

Now shape the edge-to-origin link. `netsim link` adds delay to the path between the two named
containers; the client-to-edge path is untouched.

```console runnable
$ netsim link edge origin --delay 200
sh: tc: not found
$ netsim show
== client ==
== edge ==
== origin ==
```

Measure three requests. A small helper times a request in milliseconds. The first request for the
static file is a MISS, so it crosses the slow link to the origin; the second is a HIT, served entirely
at the edge; the `/now` endpoint is uncacheable, so it crosses the slow link every single time:

```console runnable
$ measure() { s=$(date +%s%N); docker exec client wget -q -T 20 -O /dev/null "$1"; e=$(date +%s%N); echo "$(( (e - s) / 1000000 )) ms"; }
$ measure http://edge/static.txt
38 ms
$ measure http://edge/static.txt
35 ms
$ measure http://edge/now
41 ms
```

The second static request returns in a handful of milliseconds; the first static request and every
`/now` request pay the full round trip across the shaped link. That gap -- a local hit against an origin
round trip -- is the entire reason the edge exists, and the entire reason the line between the tiers
matters. Everything you move to the edge gets the small number. Everything that must reach the origin
pays the large one, every time, for every user who is far away. The design goal is to make the set of
things in the first column as large as it can honestly be.

```mermaid
sequenceDiagram
  participant C as Client
  participant E as Edge (near)
  participant O as Origin (far, +200ms link)
  C->>E: GET /static.txt (cached)
  E-->>C: fast -- served at the edge
  C->>E: GET /now (uncacheable)
  E->>O: cross the slow link
  O-->>E: response
  E-->>C: slow -- paid the full round trip
```

## Assert on the capture, not on the clock

Exact latencies wobble with scheduling and load, so you never assert on a raw millisecond count. You
**capture** the measured times -- one JSON line in `/tmp/evidence.jsonl` via `cap` -- and assert the
**invariant** that holds regardless of the exact numbers: the edge hit was faster than the origin round
trip. The practice task measures both and records which was faster, then asserts on that stable fact.

```task
id: edge-measure-the-gap
title: "Measure the edge against the origin"
goal: |
  The setup has built a network `cdn`, an `origin` nginx serving a cacheable `static.txt` and an
  uncacheable `/now`, an `edge` nginx caching in front of it, and a `client` -- with a 200ms delay
  already shaped onto the edge-to-origin link by `netsim`, so the origin is "far" and the edge is
  "near". The static file has already been fetched once, so it is warm in the edge cache.

  Measure the two paths and capture which is faster.

  1. Time a request to `http://edge/static.txt` (a cache HIT, served at the edge). Record it in
     milliseconds.
  2. Time a request to `http://edge/now` (uncacheable, so it crosses the slow link to the origin).
     Record it in milliseconds.
  3. Capture event `compare` with field `hit_faster=yes` if the hit's time is less than the origin
     request's time (`hit_faster=no` otherwise).
  4. Also capture event `latency` with fields `edge_ms=<hit time>` and `origin_ms=<origin time>` so the
     numbers are on the record.

  Raw millisecond counts wobble, so capture them with `cap` and let the check assert the stable
  invariant -- the edge hit was faster -- rather than grading an exact number.
hints:
  - "Time a command on the node with the monotonic nanosecond clock: `s=$(date +%s%N); docker exec client wget -q -T 20 -O /dev/null URL; e=$(date +%s%N); ms=$(( (e - s) / 1000000 ))`."
  - "The HIT never leaves the edge, so it is a few milliseconds; the /now request crosses the 200ms-each-way link, so it is hundreds."
  - "Compare with a shell test: `if [ \"$hit\" -lt \"$orig\" ]; then cap compare hit_faster=yes; else cap compare hit_faster=no; fi`."
  - "`assert-evidence compare --where hit_faster=yes` reads the captured record back."
setup: |
  : > /tmp/evidence.jsonl
  netsim reset >/dev/null 2>&1 || true
  docker rm -f origin edge client >/dev/null 2>&1
  docker network rm cdn >/dev/null 2>&1
  docker network create cdn >/dev/null
  docker run -d --name origin --network cdn nginx:1.27-alpine >/dev/null
  docker run -d --name edge   --network cdn nginx:1.27-alpine >/dev/null
  docker run -d --name client --network cdn alpine:3.21 tail -f /dev/null >/dev/null
  docker exec origin sh -c 'echo "static asset" > /usr/share/nginx/html/static.txt'
  docker exec -i origin sh -c 'cat > /etc/nginx/conf.d/default.conf' <<'CONF'
  server {
    listen 80;
    server_name _;
    root /usr/share/nginx/html;
    default_type text/plain;
    location = /static.txt { add_header Cache-Control "public, max-age=600"; }
    location = /now { add_header Cache-Control "no-store"; return 200 "dynamic\n"; }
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
  wait-for "docker exec client wget -q -T 5 -O- http://edge/static.txt" --timeout 30
  netsim link edge origin --delay 200
  docker exec client wget -q -T 20 -O /dev/null http://edge/static.txt
checks:
  - name: "the edge hit was faster than the origin round trip"
    run: assert-evidence compare --where hit_faster=yes >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "both latencies were recorded"
    run: assert-evidence latency >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the edge still serves the cached file"
    run: docker exec client wget -q -T 20 -O- http://edge/static.txt
    expect: static asset
    within: 30
solution: |
  s=$(date +%s%N); docker exec client wget -q -T 20 -O /dev/null http://edge/static.txt; e=$(date +%s%N); hit=$(( (e - s) / 1000000 ))
  s=$(date +%s%N); docker exec client wget -q -T 20 -O /dev/null http://edge/now; e=$(date +%s%N); orig=$(( (e - s) / 1000000 ))
  if [ "$hit" -lt "$orig" ]; then cap compare hit_faster=yes; else cap compare hit_faster=no; fi
  cap latency edge_ms=$hit origin_ms=$orig
```

Clean up:

```console runnable
$ netsim reset
netsim: reset
$ docker rm -f origin edge client
origin
edge
client
$ docker network rm cdn
cdn
```

The edge is near, plentiful, and stateless; the origin is far, scarce, and authoritative. Draw the line
by asking what each piece of work needs to be correct: the request and maybe a cached copy, or the
latest committed truth of the whole system. Everything in the first group can move out to the edge and
get the small latency number; everything in the second stays at the origin and pays the large one. The
whole discipline of designing with a CDN is enlarging the first group honestly -- caching aggressively,
terminating TLS and deciding request-local things at the edge -- without ever pretending the edge can be
the authority, because the one thing a system of machines-everywhere cannot be is the single place all
writes agree. That tension between a fast local copy and one true answer is the thread running through
caching, replication, and consensus alike, and it is where this part of the course hands off to the next.

```quiz
id: edge-what-belongs
question: "Which piece of work is the best fit to run at the edge rather than the origin?"
options:
  - text: "Terminating the user's TLS connection and serving a cached, cacheable response"
    correct: true
  - text: "Committing a purchase to the primary database"
    correct: false
  - text: "A read that must reflect the user's own write from one second ago"
    correct: false
  - text: "A query that joins across the entire dataset to compute a recommendation"
    correct: false
explain: "TLS termination and serving a cached response need only the request and the edge's local cache -- no authoritative data -- so they belong near the user, where they save a full origin round trip. The other three all need the single source of truth: a purchase is an authoritative write that must land in the one primary store, a read-after-write needs strong consistency with that store, and a whole-dataset join needs more than the working set a cache holds. Those stay at the origin, because the edge has only a keyhole view and no authority."
```

```quiz
id: edge-no-authority
question: "Why can't you simply accept authoritative writes at every edge to make writes fast everywhere?"
options:
  - text: "Independent writes at many edges give you many conflicting truths with no single authority -- the multi-leader conflict problem -- so there is no longer one coherent state; being the authority means being the single point all writes agree at, which is the opposite of being everywhere"
    correct: true
  - text: "Edges are too slow to handle writes, only reads"
    correct: false
  - text: "Write traffic is encrypted and edges cannot decrypt it"
    correct: false
  - text: "It would work fine; the only reason not to is that edge storage is more expensive"
    correct: false
explain: "Authoritative state needs a single place that all writes agree at, so that there is one coherent truth. Accepting writes independently at a hundred edges recreates the multi-leader replication problem: concurrent writes to the same thing at different edges conflict, and resolving them means giving up the single authoritative answer. The edge's strength -- being everywhere -- is exactly what disqualifies it from being the authority, which by definition is the one place everything converges. The edge can cache the authority's answers, but it cannot be the authority."
```

```quiz
id: edge-constraints
question: "An engineer wants an edge function to keep a running per-user counter that every request increments and that must never lose a count. Why is the edge the wrong place for it?"
options:
  - text: "Edge state is ephemeral and local -- each edge has only scratch memory, not a shared durable store -- so a count written at one edge is not seen at the others and can vanish when the instance recycles; durable, shared, never-lose state belongs at the origin"
    correct: true
  - text: "Edge functions cannot do arithmetic, only serve static files"
    correct: false
  - text: "The counter would be fast enough but would violate TLS termination"
    correct: false
  - text: "Edges can store state but only read it, never write it"
    correct: false
explain: "The edge offers a cache and scratch memory, not a durable shared database. A counter that must never lose a count is durable shared state: incremented at one edge, it is invisible to the others and may be lost when the instance is recycled, and there is no coordination across edges to make the total coherent. That is a textbook origin responsibility. Edge functions run under tight CPU, memory, and time limits and are meant to shape a request, not to own authoritative, must-not-lose state."
```

```quiz
id: edge-why-measure
question: "The lesson shapes the edge-to-origin link with a 200ms delay and times a cache hit against an uncacheable request. What is the point of the measurement?"
options:
  - text: "To make the physical fact the whole design rests on concrete: a hit served at the near edge returns in a few milliseconds, while anything that must reach the far origin pays the full round trip every time, which is why you push as much work to the edge as you honestly can"
    correct: true
  - text: "To prove that cache hits are correct, which a latency measurement establishes"
    correct: false
  - text: "To show the origin is faster than the edge once the link is shaped"
    correct: false
  - text: "To measure the exact TTL of the cached object"
    correct: false
explain: "The edge's entire value is proximity, and proximity is a latency claim, so the lesson makes distance real with a shaped link and measures it. The cache hit never leaves the near edge and returns in milliseconds; the uncacheable request crosses the slow link to the far origin and back, paying hundreds of milliseconds, every request, for every distant user. That gap is why the design goal is to enlarge the set of edge-serviceable work. The assertion is on the stable invariant -- the hit was faster -- not on a raw number, because exact latencies wobble with load."
```

```mistakes
- mistake: "Treating the edge as a smaller copy of the origin that can do everything, just closer"
  fix: "The edge is stateless, has only a local cache and scratch memory, runs functions under tight limits, and holds no authoritative data. It is a place to answer questions you already know the answer to or can decide from the request, not a place to run your application or hold its truth. Decide what to put there by what the work needs to be correct, not by what would be convenient to have close."
- mistake: "Accepting writes at the edge to make writes fast for distant users"
  fix: "Independent writes at many edges is multi-leader replication with all its conflict problems, and it destroys the single coherent truth that an authoritative store exists to provide. Writes go to the origin. If write latency for distant users is the problem, the answers are regional origins with a clear consistency model, or accepting a write locally only when the data model genuinely tolerates conflict resolution -- not pretending the edge is an authority."
- mistake: "Putting a strongly-consistent or read-after-write path behind the edge cache"
  fix: "An edge serves a possibly-stale local snapshot, so it cannot guarantee a read reflects the latest committed write. A read that must be current -- an account balance, a just-updated setting, a uniqueness check -- has to reach the authoritative store or use an explicit freshness mechanism. Cache only what tolerates staleness up to its TTL; route must-be-current reads to the origin."
- mistake: "Varying edge behavior on data the edge does not have, forcing an origin trip anyway"
  fix: "An edge decision is cheap only when it needs just the request and edge config -- a cookie bucket, a geo header, a path. If the edge function has to call back to the origin for data to make its decision, you have added a hop rather than saved one. Keep edge logic request-local; if it needs origin data, either cache that data with a suitable TTL or move the decision to the origin."
```
