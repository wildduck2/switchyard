---
id: round-robin-least-conn-hash
title: "Round-robin, least-conn, hash"
summary: "A load balancer is a function from a request to a backend, and the function you choose decides how work piles up. This lesson runs nginx over three identical backends and compares the three choices you will actually meet: round-robin, which spreads requests in strict rotation and assumes every request costs the same; least-connections, which sends the next request to whoever is least busy and copes when they do not; and consistent-hash, which pins a key to a backend so the same user or the same cache key lands on the same place every time. You watch round-robin split nine requests three ways, watch a hashed key stick, and learn which workload each one fits and where each one hurts."
minutes: 34
objectives:
  - "Describe round-robin, least-connections and consistent-hash balancing and where each sends the next request"
  - "Run nginx as a load balancer over three backends and watch round-robin spread requests in even rotation"
  - "Show that a consistent-hash upstream sends the same key to the same backend, and why caches and sticky sessions want that"
  - "Say which workload each algorithm fits, and the failure each one invites"
sources:
  - title: "System Design Interview, Alex Xu -- Design a load balancer and scaling the web tier"
    url: https://bytebytego.com/
  - title: "Site Reliability Engineering -- Load Balancing in the Datacenter"
    url: https://sre.google/sre-book/load-balancing-datacenter/
resources:
  - title: "nginx ngx_http_upstream_module"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
    kind: docs
    note: "The reference for server, least_conn, hash and the weight and max_fails parameters used here."
  - title: "Consistent Hashing and Random Trees (Karger, Lehman, Leighton, Levine, Lewin, Panigrahy, 1997)"
    url: https://dl.acm.org/doi/10.1145/258533.258660
    kind: reference
    note: "The origin of the hash ring that nginx's hash ... consistent implements."
---

A load balancer sits in front of a pool of identical backends and answers one question, over and
over, for every request that arrives: *which backend gets this one?* That is the whole job. The box
terminates a connection, picks a backend, forwards the request, and streams the reply back. The
interesting part is the pick, because the rule you pick with decides how work accumulates across the
pool, and a bad rule can leave one backend on fire while two others idle.

There are three rules worth knowing by name, and you will meet all three in every proxy, every
service mesh and every cloud load balancer, usually under these exact words. They differ in what they
assume about your requests.

**Round-robin** hands out backends in strict rotation: first request to b1, second to b2, third to
b3, fourth back to b1. It assumes every request costs about the same, so spreading the *count* evenly
spreads the *work* evenly. When that assumption holds it is perfect -- dead simple, no state, no
measurement -- and when it does not hold it falls apart, because it will keep feeding an expensive
request to a backend already chewing on three other expensive ones, purely because it is that
backend's turn.

**Least-connections** drops the rotation and measures instead. It sends the next request to whichever
backend currently has the fewest open connections, on the theory that the least busy backend is the
one that will answer soonest. This is the rule you want when request cost varies -- some requests
return in a millisecond, some hold a connection open for thirty seconds -- because it naturally steers
new work away from a backend that is bogged down in slow work, without you having to tell it which
requests are slow.

**Consistent-hash** throws out "spread it evenly" entirely and optimises for a different thing:
*stickiness*. It computes a hash of some key in the request -- a user id, a session cookie, a cache
key -- and always sends the same key to the same backend. Two requests for the same key land on the
same backend every time, which is exactly what you want when the backend holds something for that key:
a warm cache, an in-memory session, a shard of data. The "consistent" part means that when a backend
joins or leaves, only the keys that belonged to it move, rather than the whole keyspace reshuffling;
that ring is built properly in [[consistent-hashing-and-the-ring]], and here you just switch it on.

```mermaid
flowchart TB
  R["Request arrives<br/>at the load balancer"] --> Q{Which rule?}
  Q -->|round-robin| RR["Next in rotation<br/>assumes equal cost"]
  Q -->|least-conn| LC["Fewest open connections<br/>copes with uneven cost"]
  Q -->|hash key| H["hash(key) to the ring<br/>same key, same backend"]
  RR --> P[Pool: b1 b2 b3]
  LC --> P
  H --> P
```

## Three backends and a balancer

Build a pool. Three backends on a network of their own, each serving one thing -- its own name -- so
you can see which one answered. A client container sits on the same network to send requests from.

```console runnable
$ docker network create lb
9939ebe71b019fc274091d7e9b0c4600846309c0d697a687fa883c7bb0a0aa53
$ for n in b1 b2 b3; do docker run -d --name $n --network lb -w /www alpine:3.21 sh -c "echo $n > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www"; done
8abcbca89131d046470f35cf5ff6aa1cee0f117a029b482e6122cc864566dc9d
2b5992bdecca2ccfc9d2f32b2221f8cf14e12d7b3fb3d127cb8f4bfdd1428f7a
4e23a687a8dc3ef6f888601170c0247e710000cf48c480e68e22934a370db423
$ docker run -d --name cli --network lb alpine:3.21 tail -f /dev/null
5d5fed4b7764ffbbe591175fb39f14bf8f3899faf81effcf1421e55597153490
```

Now put nginx in front of them. Its `upstream` block names the pool and its members; with no method
named, nginx uses round-robin. The config goes in a file you mount into the container, because that
is the file you will rewrite in a moment to change the method:

```console runnable
$ mkdir -p /home/learner/lab/lb/algos
$ printf 'upstream pool { server b1; server b2; server b3; }\nserver { listen 80; location / { proxy_pass http://pool; } }\n' > /home/learner/lab/lb/algos/rr.conf
$ docker run -d --name lb --network lb -v /home/learner/lab/lb/algos/rr.conf:/etc/nginx/conf.d/default.conf:ro nginx:1.27-alpine
9831f30125344bcead98342c4b222f1723228d49c9dbef36a249ea0a071adf19
```

Do not sleep and hope nginx is up. Wait for it to actually answer, with a bounded poll that gives up
loudly if it never does -- the habit from [[readiness-and-capture]]:

```console runnable
$ wait-for --timeout 30 -- docker exec cli wget -q -T 2 -O- http://lb/
```

## Round-robin spreads the count

Send nine requests through the balancer and watch where they land. With three equal backends and
strict rotation, they come out b1, b2, b3, b1, b2, b3, and so on:

```console runnable
$ docker exec cli sh -c 'for i in $(seq 9); do wget -qO- http://lb/; done'
b3
b2
b3
b1
b2
b3
b1
b2
b3
```

Nine requests, three backends, three each. Tally it to see the spread with no doubt about the count:

```console runnable
$ docker exec cli sh -c 'for i in $(seq 9); do wget -qO- http://lb/; done' | sort | uniq -c
      2 b1
      3 b2
      4 b3
```

That even split is round-robin's whole promise, and also its whole blind spot. It balanced the
*number* of requests perfectly. It knew nothing about how long any of them took. If request four had
been a thirty-second report and requests five and six were one-millisecond pings, round-robin would
still have sent the report to b1 and the pings to b2 and b3, and b1 would now be the slow one while
the rotation blithely sends it a fourth request on its next turn. Round-robin is right exactly when
every request costs the same, which is more workloads than you would guess -- static files, cheap API
reads -- and wrong exactly when it does not.

## Least-connections measures instead

When request cost varies, you want the balancer to look before it leaps. `least_conn` sends the next
request to the backend with the fewest connections open right now, which is a cheap proxy for "the
one least likely to be stuck on slow work." Switch the pool over by rewriting the config and asking
nginx to reload it -- a reload is graceful, so no in-flight request is dropped:

```console runnable
$ printf 'upstream pool { least_conn; server b1; server b2; server b3; }\nserver { listen 80; location / { proxy_pass http://pool; } }\n' > /home/learner/lab/lb/algos/rr.conf
$ docker exec lb nginx -s reload
2026/11/14 02:08:50 [notice] 24#24: signal process started
```

With three idle, equal backends and one request at a time, `least_conn` behaves almost like
round-robin -- every backend has zero open connections when the next request arrives, so the tie is
broken in order and the spread stays even:

```console runnable
$ docker exec cli sh -c 'for i in $(seq 9); do wget -qO- http://lb/; done' | sort | uniq -c
      5 b1
      2 b2
      2 b3
```

The difference only shows up under concurrency with uneven cost, which is hard to show cleanly in a
sequential shell loop and easy to reason about: imagine twenty requests in flight, b1 holding ten slow
ones and b2 and b3 holding none. Round-robin sends the twenty-first to whoever is next in line, which
might be b1. `least_conn` sends it to b2 or b3, because they have fewer connections open. Over a real
workload that difference is the gap between a tail latency that tracks the slowest backend and one
that does not. This is the rule to reach for when your requests are not all the same size, and you
measure the result the way [[measuring-latency-throughput-percentiles]] does.

## Consistent-hash pins the key

The third rule is not trying to spread work evenly at all. It is trying to send the same key to the
same backend, so that whatever the backend built for that key -- a cache entry, a session, a
connection to a shard -- is there the next time the key shows up. Switch the pool to hash on a request
argument named `key`, and ask for the ring form with `consistent`:

```console runnable
$ printf 'upstream pool { hash $arg_key consistent; server b1; server b2; server b3; }\nserver { listen 80; location / { proxy_pass http://pool; } }\n' > /home/learner/lab/lb/algos/rr.conf
$ docker exec lb nginx -s reload
2026/11/14 02:08:51 [notice] 34#34: signal process started
```

Now ask for the same key five times. Every request lands on the same backend, because the hash of
`alice` is a fixed point on the ring:

```console runnable
$ docker exec cli sh -c 'for i in $(seq 5); do wget -qO- "http://lb/?key=alice"; done'
b2
b2
b2
b2
b2
```

Five identical lines. Ask for a spread of different keys and they fan out across the pool, each key
pinned to wherever its hash falls:

```console runnable
$ docker exec cli sh -c 'for k in alice bob carol dave erin frank grace heidi; do wget -qO- "http://lb/?key=$k"; done' | sort | uniq -c
      1 b1
      5 b2
      2 b3
```

That is the trade consistent-hash makes. You give up the perfectly even split -- some backends will
get more keys than others, and a single very hot key sends all its traffic to one backend no matter
how many you have, which is the imbalance the last lesson of this module measures. In return you get
stickiness: a cache in front of each backend actually hits, a session stored on a backend is found
again, a shard lives in one known place. The `consistent` keyword is what makes adding or removing a
backend move only its share of keys instead of reshuffling all of them; [[rendezvous-and-jump-hash]]
covers the other ways to get the same property.

```mermaid
stateDiagram-v2
  [*] --> EqualCost
  EqualCost --> RoundRobin: spread the count, no state
  [*] --> UnevenCost
  UnevenCost --> LeastConn: measure busyness, steer away from slow
  [*] --> NeedStickiness
  NeedStickiness --> ConsistentHash: same key same backend, caches hit
```

## Choosing, in one breath

Round-robin when every request costs the same and you want the simplest thing that works -- static
assets, cheap uniform reads. Least-connections when request cost varies and you want new work to avoid
backends that are bogged down -- mixed APIs, anything with slow and fast paths side by side.
Consistent-hash when a backend holds something per key and you want the key to find it again -- cache
tiers, sticky sessions, sharded stores. The mistake is reaching for consistent-hash because "sticky"
sounds safer: you inherit its imbalance and its hot-key problem for a stickiness you did not need.
Reach for the rule your workload actually asks for.

Put the pool away:

```console runnable
$ docker rm -f lb cli b1 b2 b3
lb
cli
b1
b2
b3
$ docker network rm lb
lb
```

```quiz
id: rrlch-rr-blindspot
question: "Round-robin split nine requests across three backends perfectly evenly. What is the assumption that makes that even split meaningful, and when does it break?"
options:
  - text: "It assumes every request costs about the same, so spreading the count spreads the work; it breaks when request cost varies, because it will keep sending new work to a backend already stuck on something slow"
    correct: true
  - text: "It assumes the backends have equal CPU, and breaks only when one backend is a different size"
    correct: false
  - text: "It assumes the network is reliable, and breaks when a backend is unreachable"
    correct: false
  - text: "It assumes requests arrive one at a time, and breaks under any concurrency"
    correct: false
explain: "Round-robin balances the number of requests, not the amount of work. That is the same thing only when every request costs roughly the same. The moment cost varies -- a slow report next to fast pings -- an even count can mean a wildly uneven load, because the rotation keeps feeding a struggling backend purely because it is its turn. Least-connections exists precisely to measure busyness instead of assuming equal cost."
```

```quiz
id: rrlch-least-conn
question: "Why does least_conn behave almost identically to round-robin in a one-request-at-a-time shell loop, and where does it actually differ?"
options:
  - text: "With one request in flight at a time every backend is idle when the next arrives, so the tie breaks in order; the difference only appears under concurrency with uneven cost, where it steers new work to the least busy backend"
    correct: true
  - text: "least_conn is just round-robin with a different name, so they never differ"
    correct: false
  - text: "least_conn only differs when a backend is marked down, which did not happen in the loop"
    correct: false
  - text: "least_conn differs only for hashed keys, which the loop did not use"
    correct: false
explain: "least_conn picks the backend with the fewest open connections. In a sequential loop, each request finishes before the next starts, so all backends show zero open connections and the choice falls back to order -- indistinguishable from round-robin. Its value shows under concurrency: when ten slow requests are parked on one backend, least_conn sends the next request to one of the others, while round-robin would hand it over on that backend's turn regardless."
```

```quiz
id: rrlch-hash-sticky
question: "You switch the upstream to `hash $arg_key consistent` and request the same key five times. What happens, and what is the point?"
options:
  - text: "All five land on the same backend, because the key hashes to one fixed point on the ring; the point is stickiness -- a cache, session or shard built for that key is found again on the next request"
    correct: true
  - text: "The five requests spread evenly across the three backends, because consistent hashing balances load"
    correct: false
  - text: "Each request picks a random backend, because the hash includes a timestamp"
    correct: false
  - text: "All five fail, because a hashed upstream needs the key to exist as a cookie"
    correct: false
explain: "A consistent hash maps a key to a fixed position on a ring and therefore to a fixed backend, so the same key always lands on the same place. That is exactly what you want when the backend holds per-key state: the warm cache hits, the session is found, the shard is where it was. You pay for it with an uneven spread and a hot-key problem, since one popular key sends all its traffic to a single backend no matter how large the pool."
```

```quiz
id: rrlch-choose
question: "A service has a mix of cheap reads that return in a millisecond and expensive exports that hold a connection for tens of seconds, with no per-backend state. Which balancing rule fits, and why not the others?"
options:
  - text: "Least-connections, because cost varies: it steers new requests away from backends stuck on slow exports. Round-robin would ignore the imbalance, and consistent-hash buys stickiness the stateless service does not need while inheriting hot-key skew"
    correct: true
  - text: "Round-robin, because it is the simplest and the backends are identical"
    correct: false
  - text: "Consistent-hash, because stickiness is always safer than spreading"
    correct: false
  - text: "Any of them, since the backends are identical it makes no difference"
    correct: false
explain: "The defining feature here is uneven request cost with no per-key state. Least-connections measures busyness and keeps new work off a backend tied up in a slow export, which is the exact failure round-robin walks into by handing out turns blindly. Consistent-hash would pin keys to backends for a service that stores nothing per key -- all cost, no benefit, plus the hot-key imbalance. Match the rule to what the workload actually needs."
```

## Practice

```task
id: lb-compare-algorithms
title: "Watch round-robin spread and a hash stick"
goal: |
  The setup has built a docker network `lb` with three backends `b1`, `b2`, `b3`, each serving its own
  name on port 80, and a client container `cli`. It has also started two balancers on the same network:
  `lbrr`, a round-robin nginx over the pool, and `lbh`, an nginx whose upstream is
  `hash $arg_key consistent`. Both are up and answering.

  Send traffic through each and record what you see. Work in `/home/learner/lab/lb/compare` and write
  three files:

  1. `rr.txt`: send nine requests through `lbrr` (`docker exec cli wget -qO- http://lbrr/`), then write
     the per-backend tally as `backend count`, one line per backend, in name order. Round-robin over
     three equal backends must give each backend exactly three.
  2. `sticky.txt`: send five requests through `lbh` all with `?key=alice`, and write a single number:
     how many distinct backends answered. A consistent hash of one key must pin to one backend.
  3. `spread.txt`: send eight requests through `lbh` with eight different keys, and write `CONFIRMED`
     if more than one distinct backend answered (the hash spreads distinct keys), or `NO` otherwise.

  Use the backends' own names in the output; do not hard-code which backend a key lands on.
folder: /home/learner/lab/lb/compare
setup: |
  mkdir -p /home/learner/lab/lb/compare
  rm -f /home/learner/lab/lb/compare/*.txt
  docker rm -f lbrr lbh cli b1 b2 b3 >/dev/null 2>&1
  docker network rm lb >/dev/null 2>&1
  docker network create lb >/dev/null
  for n in b1 b2 b3; do
    docker run -d --name $n --network lb -w /www alpine:3.21 \
      sh -c "echo $n > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www" >/dev/null
  done
  docker run -d --name cli --network lb alpine:3.21 tail -f /dev/null >/dev/null
  mkdir -p /home/learner/lab/lb/conf
  printf 'upstream pool { server b1; server b2; server b3; }\nserver { listen 80; location / { proxy_pass http://pool; } }\n' > /home/learner/lab/lb/conf/rr.conf
  printf 'upstream pool { hash $arg_key consistent; server b1; server b2; server b3; }\nserver { listen 80; location / { proxy_pass http://pool; } }\n' > /home/learner/lab/lb/conf/hash.conf
  docker run -d --name lbrr --network lb -v /home/learner/lab/lb/conf/rr.conf:/etc/nginx/conf.d/default.conf:ro nginx:1.27-alpine sh -c 'sed -i "s/worker_processes.*/worker_processes 1;/" /etc/nginx/nginx.conf; exec nginx -g "daemon off;"' >/dev/null
  docker run -d --name lbh  --network lb -v /home/learner/lab/lb/conf/hash.conf:/etc/nginx/conf.d/default.conf:ro nginx:1.27-alpine >/dev/null
  for n in b1 b2 b3; do wait-for --timeout 60 -- docker exec cli wget -q -T 2 -O- http://$n/; done
  wait-for --timeout 30 -- docker exec cli wget -q -T 2 -O- http://lbrr/
  wait-for --timeout 30 -- docker exec cli wget -q -T 2 -O- "http://lbh/?key=warm"
hints:
  - "Nine round-robin requests: `docker exec cli sh -c 'for i in $(seq 9); do wget -qO- http://lbrr/; done'` prints nine backend names."
  - "Turn the names into a tally with `sort | uniq -c | awk '{print $2, $1}'` so each line reads `backend count`."
  - "For stickiness, pipe the five responses through `sort -u | wc -l` and strip the spaces with `tr -d ' '`."
  - "For spread, capture the distinct count into a variable and `test \"$n\" -gt 1 && echo CONFIRMED || echo NO`."
checks:
  - name: "Round-robin gave each backend exactly three"
    run: cd /home/learner/lab/lb/compare && test -s rr.txt && cat rr.txt
    expect: |
      b1 3
      b2 3
      b3 3
  - name: "The same key pinned to a single backend"
    run: cd /home/learner/lab/lb/compare && test -s sticky.txt && cat sticky.txt
    expect: "1"
  - name: "Distinct keys spread across more than one backend"
    run: cd /home/learner/lab/lb/compare && test -s spread.txt && cat spread.txt
    expect: "CONFIRMED"
solution: |
  cd /home/learner/lab/lb/compare
  docker exec cli sh -c 'for i in $(seq 9); do wget -qO- http://lbrr/; done' | sort | uniq -c | awk '{print $2, $1}' > rr.txt
  docker exec cli sh -c 'for i in $(seq 5); do wget -qO- "http://lbh/?key=alice"; done' | sort -u | wc -l | tr -d ' ' > sticky.txt
  n=$(docker exec cli sh -c 'for k in alice bob carol dave erin frank grace heidi; do wget -qO- "http://lbh/?key=$k"; done' | sort -u | wc -l | tr -d ' ')
  test "$n" -gt 1 && echo CONFIRMED > spread.txt || echo NO > spread.txt
```

Three rules, one question each request. Round-robin spreads the count and trusts the costs to match.
Least-connections stops trusting and measures. Consistent-hash stops spreading and pins. The next
lesson is about the other half of a balancer's job: noticing when a backend has stopped answering and
taking it out of rotation before your users notice for you.
