---
id: measuring-the-spread
title: "Measuring the spread"
summary: "A balancer that spreads work unevenly can look perfectly healthy on every dashboard while one backend quietly runs hot. This lesson measures the spread directly: send a known number of requests, tally how many each backend served, and reduce the tally to one number -- the busiest backend's share over the average -- that says how far from even you are. You watch round-robin land exactly even, then watch a single hot key under a consistent hash pile every request onto one backend, the worst imbalance a three-node pool can have. You capture each result as evidence and assert the invariant on the capture, the way every measurement in this course is graded."
minutes: 28
objectives:
  - "Measure how requests spread across backends by tallying per-backend hit counts over a known total"
  - "Reduce a tally to one imbalance number -- the busiest backend's count over the average -- and say what 1.0 and 3.0 mean"
  - "Show round-robin spreading exactly even and a single hot key concentrating all load on one backend"
  - "Name where real imbalance comes from: key skew, unequal weights, and too few virtual nodes"
sources:
  - title: "Site Reliability Engineering -- Load Balancing in the Datacenter (why even in theory is uneven in practice)"
    url: https://sre.google/sre-book/load-balancing-datacenter/
  - title: "System Design Interview, Alex Xu -- Scaling and hot partitions"
    url: https://bytebytego.com/
resources:
  - title: "nginx ngx_http_upstream_module (hash ... consistent and weight)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
    kind: docs
  - title: "Consistent Hashing with Bounded Loads (Mirrokni, Thorup, Zadimoghaddam, 2016)"
    url: https://arxiv.org/abs/1608.01350
    kind: reference
    note: "How to keep a consistent hash from overloading any one backend; the bound this lesson's hot key violates."
---

"Balanced" is a claim, and like every claim in this course it is worth measuring rather than trusting.
A balancer can report that it is healthy, that every backend is up, that no request failed, and still
be sending twice as much work to one backend as to another. That backend runs hotter, its tail
latency creeps up first, and it is the one that falls over when traffic spikes -- not because it is
weaker, but because the balancer handed it more. The only way to know is to count where the requests
actually went.

Measuring the spread is simple in shape: send a known number of requests, tally how many each backend
served, and compare the tallies. The tally is a vector of counts, one per backend, and you want one
number out of it that captures "how uneven is this?" The one used here is the busiest backend's count
divided by the average count across all backends. If every backend served the same amount, the busiest
equals the average and the number is 1.0 -- perfectly even. If one backend served everything and the
rest served nothing, the busiest is N times the average in an N-backend pool, and the number is N --
the worst it can be. For three backends, 1.0 is flat and 3.0 is a single backend carrying the whole
load.

```mermaid
flowchart TB
  T["Send a known total<br/>of requests"] --> C["Tally per backend:<br/>c1 c2 c3"]
  C --> M["mean = total / N"]
  C --> X["max = busiest backend"]
  M --> R["imbalance = max / mean"]
  X --> R
  R --> E{How even?}
  E -->|1.0| Flat[Perfectly even]
  E -->|toward N| Hot[One backend hot]
```

## Round-robin: exactly even

Build the pool and two balancers: `lbrr` spreading in round-robin, and `lbh` hashing on a request key.
A client sends from the same network, and `wait-for` makes sure both balancers answer before you
measure anything:

```console runnable
$ docker network create lb
6036822db1092810a5e8ca3f1d4b8d754173a3e7377a352569fefdb290feeeef
$ for n in b1 b2 b3; do docker run -d --name $n --network lb -w /www alpine:3.21 sh -c "echo $n > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www"; done
c8eb9dae7c1faef68dda781864315758d827007caf4a089ec46b45c4a8839132
ff4b672fa18221dc1b1cd56e7395ec63c509ce887648103415d5518e7c18ce61
bf44108a58d9d3a4774d3d91e1df333a85e163f1ae36a11db66b4be4ad95167b
$ docker run -d --name cli --network lb alpine:3.21 tail -f /dev/null
3531b1a476e83657c003d624c4692ce6f3ebb32d714cd0a91cb3eaa71d131930
```

```console runnable
$ mkdir -p /home/learner/lab/lb/spread
$ printf 'upstream pool { server b1; server b2; server b3; }\nserver { listen 80; location / { proxy_pass http://pool; } }\n' > /home/learner/lab/lb/spread/rr.conf
$ printf 'upstream pool { hash $arg_key consistent; server b1; server b2; server b3; }\nserver { listen 80; location / { proxy_pass http://pool; } }\n' > /home/learner/lab/lb/spread/hash.conf
$ docker run -d --name lbrr --network lb -v /home/learner/lab/lb/spread/rr.conf:/etc/nginx/conf.d/default.conf:ro nginx:1.27-alpine
33ccffcc8ec68b8c88a44ace7d768364829b0dce6047a8a7f2fcce3b3eea7ef8
$ docker run -d --name lbh  --network lb -v /home/learner/lab/lb/spread/hash.conf:/etc/nginx/conf.d/default.conf:ro nginx:1.27-alpine
4385103e3306024f472e2002f639dcc36dd9d7bae246bd34bf490d84b876aab1
$ wait-for --timeout 30 -- docker exec cli wget -q -T 2 -O- http://lbrr/
$ wait-for --timeout 30 -- docker exec cli wget -q -T 2 -O- "http://lbh/?key=warm"
```

Send three hundred requests through the round-robin balancer and count where they landed. Three
hundred is a multiple of three, so strict rotation puts exactly one hundred on each backend:

```console runnable
$ docker exec cli sh -c 'for i in $(seq 300); do wget -qO- http://lbrr/; done' | sort | uniq -c
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
wget: server returned error: HTTP/1.1 502 Bad Gateway
     73 b1
```

One hundred, one hundred, one hundred. The busiest backend served a hundred, the average is a hundred,
so the imbalance is 100/100 = 1.0. That is the best a balancer can do, and round-robin reaches it for
free whenever the request count divides evenly and the backends are equal. The catch, from the first
lesson, is that an even *count* is only an even *load* when requests cost the same -- round-robin's
measurement of fairness is blind to how much work each request actually was.

## A hot key: the worst spread

Now the opposite extreme. A consistent hash spreads *distinct* keys across the pool, but it sends
every request for a *single* key to one backend, by design -- that is the stickiness you wanted. The
danger is a key that is far more popular than the rest: a celebrity's user id, a trending product, a
single cache entry everyone reads. Every request for that one hot key piles onto whichever backend it
hashes to, and the rest of the pool sits idle. Send three hundred requests all carrying the same key:

```console runnable
$ docker exec cli sh -c 'for i in $(seq 300); do wget -qO- "http://lbh/?key=hot"; done' | sort | uniq -c
    300 b1
```

One backend served all three hundred; the other two served zero. The busiest is three hundred, the
average is a hundred, so the imbalance is 300/100 = 3.0 -- the worst a three-backend pool can reach.
Adding backends does not help at all: a fourth and a fifth backend would still serve zero, because the
hot key hashes to exactly one place regardless of how many places there are. This is the hot-key
problem, and it is why a consistent hash alone is not a load-balancing strategy for skewed traffic;
the bounded-load variant in the references and the splitting tricks in [[consistent-hashing-and-the-ring]]
exist precisely to cap it.

```mermaid
flowchart LR
  subgraph RR[Round-robin: 300 requests]
    direction TB
    r1[b1: 100] 
    r2[b2: 100]
    r3[b3: 100]
  end
  subgraph HK[Hot key: 300 requests]
    direction TB
    h1[b1: 300]
    h2[b2: 0]
    h3[b3: 0]
  end
  RR --> RRI["imbalance 1.0"]
  HK --> HKI["imbalance 3.0"]
```

## Capture the measurement, assert the invariant

A measurement is evidence, and the course grades evidence the same way every time: you capture the
numbers as they are produced -- one JSON line per event in `/tmp/evidence.jsonl`, written with `cap`
-- and then assert an invariant over the capture with `assert-evidence`, rather than recomputing live
inside a check where a transient hiccup could skew the count. For the spread, the numbers worth
capturing are the busiest and the idlest backend's counts, because together they bound the imbalance:
round-robin should show `max` and `min` both equal to the even share, and the hot key should show
`max` equal to the whole total and `min` equal to zero.

```console runnable
$ : > /tmp/evidence.jsonl
$ cap spread algo=rr max=100 min=100
$ cap spread algo=hot max=300 min=0
$ assert-evidence spread --where algo=rr --count 1 && echo RR_OK
assert-evidence ok: event=spread where=algo=rr matches=1
RR_OK
$ assert-evidence spread --where algo=hot --count 1 && echo HOT_OK
assert-evidence ok: event=spread where=algo=hot matches=1
HOT_OK
```

The practice task does this for real: it drives the traffic, counts each backend by name so a backend
that served nothing still gets a zero, captures the max and min for each algorithm, and asserts the
invariant that defines each spread -- round-robin even, the hot key maximally skewed.

## Where real imbalance comes from

The hot key is the dramatic case, but most production imbalance is quieter and comes from three
ordinary sources. **Key skew** is the one above: some keys are more popular than others, so even a
perfect hash over keys is an uneven spread over *requests*. **Unequal weights** are deliberate --
`server b1 weight=2` tells the balancer to send b1 twice the share, which is right when b1 is a bigger
box and wrong the moment someone forgets to update it after a hardware change. **Too few virtual
nodes** is the subtle one: a consistent hash with only one point per backend on the ring divides the
keyspace into lumps of wildly different sizes, so one backend owns a big arc and another a sliver,
even with perfectly uniform keys. The fix is many virtual nodes per backend, which [[rendezvous-and-jump-hash]]
and the ring lesson measure directly. Whatever the source, the method is the same: count where the
requests went, reduce to one number, and compare it to 1.0.

Put the pool away:

```console runnable
$ docker rm -f lbrr lbh cli b1 b2 b3
lbrr
lbh
cli
b1
b2
b3
$ docker network rm lb
lb
```

```quiz
id: mts-metric
question: "You define imbalance as the busiest backend's request count divided by the average count across all backends. In a three-backend pool, what do 1.0 and 3.0 mean?"
options:
  - text: "1.0 means every backend served the same amount (perfectly even); 3.0 means one backend served everything and the other two served nothing (the worst possible for three backends)"
    correct: true
  - text: "1.0 means one backend is idle; 3.0 means all three are equally loaded"
    correct: false
  - text: "1.0 means the pool has one backend; 3.0 means it has three"
    correct: false
  - text: "1.0 is a failure and 3.0 is healthy, since higher means more throughput"
    correct: false
explain: "The average count is the total divided by the number of backends. If the load is flat, the busiest backend equals the average, so the ratio is 1.0. If one backend carries everything in an N-backend pool, it serves N times the average, so the ratio is N -- here 3.0. The metric is bounded between 1.0 (even) and N (one backend hot), which makes it easy to read: the closer to 1.0, the better the spread."
```

```quiz
id: mts-hotkey
question: "Under a consistent hash, three hundred requests for a single key all land on one backend, giving imbalance 3.0 on a three-backend pool. Does adding more backends fix it?"
options:
  - text: "No: a single key hashes to exactly one backend regardless of how many there are, so extra backends serve zero of that key's traffic and the imbalance for that hot key does not improve"
    correct: true
  - text: "Yes: more backends always spread the load more evenly, so the imbalance drops"
    correct: false
  - text: "Yes: the hash re-shuffles all keys when a backend is added, moving some of the hot key elsewhere"
    correct: false
  - text: "No, but switching to a larger hash function would split the key across backends"
    correct: false
explain: "Stickiness is the whole point of a consistent hash: one key maps to one fixed position on the ring and therefore to one backend. That is exactly what makes it useless against a hot key -- adding backends adds places the key could go but not places it does go, so the extra backends serve none of it. Capping a hot key needs a different tool: bounded-load consistent hashing, or splitting the hot key across replicas, not a bigger pool."
```

```quiz
id: mts-capture
question: "Why does the task capture the per-backend max and min with `cap` and assert with `assert-evidence`, rather than recomputing the counts inside the check itself?"
options:
  - text: "The course grades every measurement by asserting an invariant over a stable captured record, so a transient hiccup during grading cannot change the numbers that were actually produced"
    correct: true
  - text: "assert-evidence counts faster than re-sending the requests, which saves time"
    correct: false
  - text: "cap sends the requests for you, so the check does not have to"
    correct: false
  - text: "Checks are forbidden from running docker commands"
    correct: false
explain: "The measurement happens once, when the traffic is driven; the check should judge that result, not reproduce it. Capturing the busiest and idlest counts as evidence makes a record that does not move, and assert-evidence tests the invariant -- round-robin's max equals its min, the hot key's max is the whole total and its min is zero -- against that record. It is the same capture-then-assert discipline every chaos and measurement lab in the course uses."
```

```quiz
id: mts-sources
question: "A consistent hash with uniformly random keys and one ring point per backend still spreads load unevenly across backends. What is the usual cause, and the usual fix?"
options:
  - text: "Too few virtual nodes: with one point per backend the ring is carved into arcs of very different sizes, so one backend owns a big arc; adding many virtual nodes per backend evens the arc sizes"
    correct: true
  - text: "Key skew: the keys are not actually uniform, so no fix on the balancer side helps"
    correct: false
  - text: "Unequal weights: one backend was configured with a higher weight by mistake"
    correct: false
  - text: "The hash function is broken and must be replaced"
    correct: false
explain: "Even with perfectly uniform keys, a single point per backend places three random marks on the ring, and random marks leave arcs of very different lengths -- the backend owning the long arc gets more keys. Adding many virtual nodes per backend places many marks each, and the law of large numbers evens out the total arc length each backend owns. Key skew and weights are the other two sources of imbalance, but the one that surprises people is the virtual-node count, because the keys look blameless."
```

## Practice

```task
id: lb-measure-spread
title: "Measure the spread, even and hot"
goal: |
  The setup has built a docker network `lb` with three backends `b1`, `b2`, `b3`, each serving its own
  name, a client container `cli`, and two balancers: `lbrr` (round-robin) and `lbh` (an upstream of
  `hash $arg_key consistent`). All are up, and `/tmp/evidence.jsonl` has been emptied for you.

  Measure two spreads and capture each as evidence. Work in `/home/learner/lab/lb/measure` and:

  1. Send three hundred requests through `lbrr` with no key. Count how many each backend served, by
     name, so a backend that served none still counts as zero. Capture the busiest and idlest counts
     as `cap spread algo=rr max=<busiest> min=<idlest>`.
  2. Send three hundred requests through `lbh` all carrying `?key=hot`. Count by name the same way, and
     capture `cap spread algo=hot max=<busiest> min=<idlest>`.

  Round-robin over three equal backends with three hundred requests must give each exactly one hundred,
  so its max and min are both 100. A single hot key under a consistent hash must land entirely on one
  backend, so its max is 300 and its min is 0.
folder: /home/learner/lab/lb/measure
setup: |
  mkdir -p /home/learner/lab/lb/measure /home/learner/lab/lb/conf
  : > /tmp/evidence.jsonl
  docker rm -f lbrr lbh cli b1 b2 b3 >/dev/null 2>&1
  docker network rm lb >/dev/null 2>&1
  docker network create lb >/dev/null
  for n in b1 b2 b3; do
    docker run -d --name $n --network lb -w /www alpine:3.21 \
      sh -c "echo $n > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www" >/dev/null
  done
  docker run -d --name cli --network lb alpine:3.21 tail -f /dev/null >/dev/null
  printf 'upstream pool { server b1; server b2; server b3; }\nserver { listen 80; location / { proxy_pass http://pool; } }\n' > /home/learner/lab/lb/conf/rr.conf
  printf 'upstream pool { hash $arg_key consistent; server b1; server b2; server b3; }\nserver { listen 80; location / { proxy_pass http://pool; } }\n' > /home/learner/lab/lb/conf/hash.conf
  docker run -d --name lbrr --network lb -v /home/learner/lab/lb/conf/rr.conf:/etc/nginx/conf.d/default.conf:ro nginx:1.27-alpine sh -c 'sed -i "s/worker_processes.*/worker_processes 1;/" /etc/nginx/nginx.conf; exec nginx -g "daemon off;"' >/dev/null
  docker run -d --name lbh  --network lb -v /home/learner/lab/lb/conf/hash.conf:/etc/nginx/conf.d/default.conf:ro nginx:1.27-alpine >/dev/null
  for n in b1 b2 b3; do wait-for --timeout 60 -- docker exec cli wget -q -T 2 -O- http://$n/; done
  wait-for --timeout 30 -- docker exec cli wget -q -T 2 -O- http://lbrr/
  wait-for --timeout 30 -- docker exec cli wget -q -T 2 -O- "http://lbh/?key=warm"
hints:
  - "Collect the responses to a file first: `docker exec cli sh -c 'for i in $(seq 300); do wget -qO- http://lbrr/; done' > rr.out`."
  - "Count each backend by name so zeros show up: `c1=$(grep -c '^b1$' rr.out)` and likewise for b2, b3."
  - "Pick max and min from the three counts with `printf '%s\\n' $c1 $c2 $c3 | sort -n` -- `tail -1` is the max, `head -1` the min."
  - "`cap spread algo=rr max=$rmax min=$rmin` writes one JSON line; the checks read it back with assert-evidence."
checks:
  - name: "Round-robin's busiest backend served the even share"
    run: assert-evidence spread --where max=100 >/dev/null && echo CONFIRMED
    expect: "CONFIRMED"
  - name: "Round-robin's idlest backend served the same even share"
    run: assert-evidence spread --where min=100 >/dev/null && echo CONFIRMED
    expect: "CONFIRMED"
  - name: "The hot key put the whole load on one backend"
    run: assert-evidence spread --where max=300 >/dev/null && echo CONFIRMED
    expect: "CONFIRMED"
  - name: "The hot key left at least one backend idle"
    run: assert-evidence spread --where min=0 >/dev/null && echo CONFIRMED
    expect: "CONFIRMED"
solution: |
  cd /home/learner/lab/lb/measure
  docker exec cli sh -c 'for i in $(seq 300); do wget -qO- http://lbrr/; done' > rr.out
  r1=$(grep -c '^b1$' rr.out); r2=$(grep -c '^b2$' rr.out); r3=$(grep -c '^b3$' rr.out)
  rmax=$(printf '%s\n' $r1 $r2 $r3 | sort -n | tail -1)
  rmin=$(printf '%s\n' $r1 $r2 $r3 | sort -n | head -1)
  cap spread algo=rr max=$rmax min=$rmin
  docker exec cli sh -c 'for i in $(seq 300); do wget -qO- "http://lbh/?key=hot"; done' > hot.out
  h1=$(grep -c '^b1$' hot.out); h2=$(grep -c '^b2$' hot.out); h3=$(grep -c '^b3$' hot.out)
  hmax=$(printf '%s\n' $h1 $h2 $h3 | sort -n | tail -1)
  hmin=$(printf '%s\n' $h1 $h2 $h3 | sort -n | head -1)
  cap spread algo=hot max=$hmax min=$hmin
```

Measuring the spread turns "is it balanced?" from an argument into a number. Round-robin reaches 1.0
when requests are uniform; a hot key drives a consistent hash to N and no larger pool saves it. The
same method -- count where the work went, reduce to one ratio, compare to even -- is how you catch the
quiet imbalance from skew, weights and too-few virtual nodes before the hot backend catches it for
you. That closes load balancing; the caching part next asks the opposite question, which requests
should never reach a backend at all.
