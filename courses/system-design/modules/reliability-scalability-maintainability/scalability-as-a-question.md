---
id: scalability-as-a-question
title: "Scalability as a question"
summary: "\"Does it scale?\" has no answer, because scalability is not a property a system has or lacks. It is a question with two blanks that must be filled before it means anything: scaled along which axis, under which load. This lesson replaces the slogan with the discipline DDIA teaches -- describe load with the right parameters, then measure response time and throughput as that load grows -- and makes it concrete by driving real traffic at a service and watching latency climb as concurrency rises. You end able to say what someone is actually asking when they ask whether a system scales."
minutes: 36
objectives:
  - Reframe "does it scale?" as "scaled along which axis, under which load, with what response-time goal"
  - Describe a load with the parameters that matter for it, and show why the right parameters depend on the system
  - Separate response time from throughput, and explain why load raises response time even before throughput saturates
  - Measure a service's response time at two load levels and show the monotonic relationship between load and latency
  - Tell vertical from horizontal scaling and name the axis each one moves
sources:
  - title: "Designing Data-Intensive Applications, Chapter 1: Reliable, Scalable, and Maintainable Applications"
    url: https://dataintensive.net/
resources:
  - title: "Universal Scalability Law (Neil Gunther)"
    url: https://www.perfdynamics.com/Manifesto/USLscalability.html
    kind: reference
    note: "A model for why throughput does not just plateau under load but can go down, from contention and crosstalk between workers."
  - title: "The Tail at Scale (Dean & Barroso, 2013)"
    url: https://research.google/pubs/the-tail-at-scale/
    kind: reference
    note: "Read later in the course; the reason response time at scale is a distribution, not a number."
---

Someone asks whether your system scales. The honest first answer is a question back, because "does
it scale?" is not a question that has a truth value yet. It has two blanks in it, and until they are
filled it means nothing:

> Scaled along **which axis**, under **which load**?

A system scales wonderfully along one axis and falls over along another. A database that serves ten
times the read traffic by adding read replicas does not thereby serve ten times the write traffic,
because every replica still applies every write. A service that handles ten times the request rate
when the requests are small handles a tenth of that when each request drags a megabyte of payload.
"Scalable" with the blanks unfilled is marketing. "Serves 10x the read rate at the same p99 by
adding replicas, and does not help write throughput at all" is engineering. The whole job of this
lesson is to teach you to hear the second sentence inside the first.

## Describe the load before you argue about the system

You cannot reason about how a system behaves as load grows until you have said what *load* means for
this system, and that is not obvious -- it is a modelling decision. DDIA calls the quantities you
pick **load parameters**, and the art is choosing the few that actually drive the cost.

For a web service it might be requests per second. For a database it might be the ratio of reads to
writes. For a cache it is the hit rate, because a cache at 99% hit rate and the same cache at 90%
hit rate are, from the backing store's point of view, two systems whose load differs by a factor of
ten. For a service that fans out -- one incoming request becoming a hundred downstream calls -- the
load parameter that matters is the fan-out, not the incoming rate. Pick the wrong parameter and
every capacity number you compute afterward is answering a question nobody asked.

```mermaid
flowchart LR
  L["Load parameters<br/>(rate, read/write mix,<br/>fan-out, payload, hit rate)"] --> S["System"]
  S --> RT["Response time<br/>(a distribution)"]
  S --> TP["Throughput<br/>(work done per second)"]
```

DDIA's worked example is Twitter's home timeline, and it is worth carrying because it shows the load
parameter hiding behind the obvious one. The obvious parameter is tweets posted per second and
timeline reads per second. But the parameter that actually sizes the system is the **fan-out**: how
many followers a posted tweet must reach. You can build the timeline two ways. Fan-out on read:
store each tweet once, and when someone loads their timeline, go gather the tweets of everyone they
follow. Cheap writes, expensive reads. Fan-out on write: when someone tweets, push a copy into a
precomputed timeline for each follower, so a read is one lookup. Cheap reads, expensive writes.

```mermaid
flowchart TB
  subgraph read["Fan-out on read"]
    W1["tweet: 1 write"] --> DB1[("tweets")]
    R1["read timeline"] --> J1["join across<br/>N followees"]
  end
  subgraph write["Fan-out on write"]
    W2["tweet: N writes<br/>one per follower"] --> DB2[("per-user<br/>timelines")]
    R2["read timeline"] --> L2["1 lookup"]
  end
```

Which is better? The question is malformed until you name the load. For a normal user with two
hundred followers, fan-out on write is clearly right: two hundred cheap writes buys every follower a
free read. For a celebrity with thirty million followers, a single tweet becomes thirty million
writes, and fan-out on write is a catastrophe. Twitter's real answer is a hybrid: fan-out on write
for ordinary users, fan-out on read for the handful of accounts whose follower count makes the write
side explode. There is no "scalable timeline"; there is a design that is right for one region of the
load space and wrong for another, and an engineer who knows which region each user is in.

## Response time and throughput are two different questions

Once load is described, "how does the system behave as it grows" splits into two measurements that
people constantly conflate.

**Throughput** is how much work the system completes per unit time -- requests per second, rows per
second, bytes per second. It is a property of the system under a given load.

**Response time** is how long one request takes, measured from the client, including the time the
request spent waiting in a queue before anything worked on it. It is not a number; it is a
distribution, which is a whole lesson of its own later. For now hold onto the part that surprises
people: response time gets worse as load rises *long before* throughput saturates.

The reason is queueing, and it is not a bug you can tune away -- it is arithmetic. A server with
some service time per request, receiving requests at random, develops a queue as it gets busier, and
the time a request spends waiting in that queue grows faster and faster as utilisation climbs toward
one. At 50% utilisation the wait is small. At 90% it is large. At 99% it is enormous, and the system
is still not "full" -- throughput is still below its maximum. This is why a system can be nowhere
near its throughput ceiling and already feel slow, and why "it's only at 70% CPU" is not the
reassurance it sounds like. The following lesson module on Little's law makes this quantitative; here
you only need the shape: **more load, more response time, monotonically, well before saturation.**

That shape is also the invariant you can measure without inventing a number. You do not know what
your machine's absolute latency will be today -- it depends on what else is running on the box. But
you know, with certainty, that a loaded system is never faster than an idle one. Measure the
response time at low load and at high load, and the second must be at least as large as the first.
If it is not, you measured wrong.

## Measuring load against response time

Stand up a single backend and put real concurrent traffic through it. You will measure the response
time at low concurrency (one request at a time, the system near idle) and at high concurrency (many
in flight at once, a queue forming), and show the monotonic climb.

```console runnable
$ docker network create loadnet
43bdb355a3ec742dacd1c0a116cacda6eed00b649c160c887d64da3e0639d034
$ docker run -d --name app --network loadnet traefik/whoami
b008e4a72beaba249213aedce26f75433e7589238144c419774005a1c5bb38a4
```

Put nginx in front of the single backend so the client talks to one stable port, and give it a
readiness endpoint:

```console runnable
$ cat > /tmp/load.conf <<'EOF'
events {}
http {
  upstream app { server app:80; }
  server {
    listen 80;
    location /healthz { return 200 "ready\n"; }
    location / { proxy_pass http://app; }
  }
}
EOF
$ docker run -d --name lb --network loadnet -p 8080:80 \
    -v /tmp/load.conf:/etc/nginx/nginx.conf:ro nginx
33a9b0f8764ec526bfa7d895635d397d88531f2b24c5e14e269a9879c82797a3
$ wait-for --timeout 30 "curl -fsS http://localhost:8080/healthz"
```

Measure one request at a time first. `curl -w '%{time_total}'` reports the whole round trip in
seconds; capture each as evidence so you can take a median afterward. A single request at a time
means no queue: this is the system at rest.

```console runnable
$ for i in $(seq 1 30); do t=$(curl -s -o /dev/null -w '%{time_total}' http://localhost:8080/); cap request phase=baseline seconds=$t; done
```

Now raise the load. `xargs -P` runs requests in parallel, so many are in flight at once and a queue
forms at the single backend. Same measurement, new phase:

```console runnable
$ seq 1 400 | xargs -P 50 -I{} sh -c \
    't=$(curl -s -o /dev/null -w "%{time_total}" http://localhost:8080/); cap request phase=loaded seconds=$t'
```

The invariant is monotonicity: the median response time under load is at least the median at rest.
This check reads the captured seconds out of `/tmp/evidence.jsonl`, takes the median of each phase,
and prints a fixed token only when loaded is not faster than baseline -- so it asserts the
relationship, never a particular millisecond count that would drift from run to run.

```console runnable
$ median() { jq -r "select(.event==\"request\" and .phase==\"$1\")|.seconds" /tmp/evidence.jsonl \
    | sort -n | awk '{a[NR]=$1} END{print a[int((NR+1)/2)]}'; }
$ b=$(median baseline); l=$(median loaded); \
    awk -v b="$b" -v l="$l" 'BEGIN{print (l+0 >= b+0) ? "latency-rose-under-load" : "unexpected"}'
latency-rose-under-load
```

When someone now asks "is this service fast?", you have the correct reply ready: at what load? It
has one answer near idle and a worse answer under concurrency, and both are true. That is not
evasion -- it is the only accurate thing you can say.

```task
id: sq-load-vs-latency
title: "Show that load raises response time"
goal: |
  Work in `/home/learner/lab/scalability/load`. The setup has built a single backend behind nginx on
  port 8080 and waited for it to be ready.

  Measure the service's response time at two load levels and capture the evidence:

  1. Low load: 30 requests, one at a time, each captured as `cap request phase=baseline seconds=<t>`
     where `<t>` is `curl`'s `%{time_total}`.
  2. High load: 400 requests at concurrency 50 (use `xargs -P 50`), each captured as
     `cap request phase=loaded seconds=<t>`.

  The checks assert the invariant that a loaded system is not faster than an idle one -- the median
  loaded response time is at least the median baseline response time. They do not check any absolute
  latency, because that depends on what else the box is doing.
folder: /home/learner/lab/scalability/load
setup: |
  mkdir -p /home/learner/lab/scalability/load
  : > /tmp/evidence.jsonl
  docker rm -f app lb >/dev/null 2>&1 || true
  docker network rm loadnet >/dev/null 2>&1 || true
  docker network create loadnet >/dev/null
  docker run -d --name app --network loadnet traefik/whoami >/dev/null
  cat > /tmp/load.conf <<'EOF'
  events {}
  http {
    upstream app { server app:80; }
    server {
      listen 80;
      location /healthz { return 200 "ready\n"; }
      location / { proxy_pass http://app; }
    }
  }
  EOF
  docker run -d --name lb --network loadnet -p 8080:80 -v /tmp/load.conf:/etc/nginx/nginx.conf:ro nginx >/dev/null
  wait-for --timeout 30 "curl -fsS http://localhost:8080/healthz"
hints:
  - "curl -s -o /dev/null -w '%{time_total}' prints just the round-trip time in seconds."
  - "xargs -P 50 -I{} sh -c '...' runs the command 50 at a time; put the curl and the cap inside the sh -c so each parallel worker records its own result."
  - "A median over captured values beats a mean here because one slow outlier does not drag it, and the invariant you are proving is about the typical request."
checks:
  - name: "Both load levels were measured"
    run: assert-evidence request --where phase=baseline && assert-evidence request --where phase=loaded && echo measured
    expect: measured
  - name: "Load did not make the service faster"
    run: |
      median() { jq -r "select(.event==\"request\" and .phase==\"$1\")|.seconds" /tmp/evidence.jsonl | sort -n | awk '{a[NR]=$1} END{print a[int((NR+1)/2)]}'; }
      b=$(median baseline); l=$(median loaded)
      awk -v b="$b" -v l="$l" 'BEGIN{print (l+0 >= b+0) ? "latency-rose-under-load" : "unexpected"}'
    expect: latency-rose-under-load
solution: |
  cd /home/learner/lab/scalability/load
  for i in $(seq 1 30); do
    t=$(curl -s -o /dev/null -w '%{time_total}' http://localhost:8080/)
    cap request phase=baseline seconds=$t
  done
  seq 1 400 | xargs -P 50 -I{} sh -c 't=$(curl -s -o /dev/null -w "%{time_total}" http://localhost:8080/); cap request phase=loaded seconds=$t'
```

## Vertical and horizontal: the two axes you can actually move

When the measurement says you are out of headroom, there are two directions to grow, and they are
genuinely different, not two flavours of the same move.

**Vertical scaling** -- scaling up -- is making the one machine bigger: more cores, more RAM, faster
disk. Its virtue is that nothing in your code changes; a bigger box runs the same program faster,
and you keep the simplicity of one machine, one copy of the data, no coordination. Its limit is that
the biggest box is only so big, it costs superlinearly at the top end, and it is a single point of
failure no matter how large. Vertical scaling is the right first move far more often than fashion
admits, because it buys time without buying distributed-systems problems.

**Horizontal scaling** -- scaling out, the shared-nothing architecture -- is adding more machines
and spreading the load across them. Its virtue is that it has no ceiling in principle and each
machine is cheap and replaceable. Its cost is everything this course is about: the moment the work
is split across machines, you inherit partial failure, you inherit the question of which machine
holds which data, and you inherit coordination, which the earlier lesson showed is never free. "Just
add a node" is only a slogan; whether adding a node adds throughput depends entirely on whether the
axis you are loaded on is one that more nodes relieve.

```mermaid
flowchart TB
  P["Out of headroom"] --> V["Vertical: bigger box<br/>same code, single point of failure,<br/>hard ceiling"]
  P --> H["Horizontal: more boxes<br/>no ceiling, but partial failure<br/>and coordination arrive"]
```

The two axes map straight back to the kinds of fault from the previous lesson. One big box is one
thing to fail; many boxes are many independent things to fail, which is better for fault tolerance
and worse for coordination. Scalability and reliability are not separate conversations -- the axis
you scale along decides which faults you now have to tolerate.

## Putting it away

```console runnable
$ docker rm -f app lb
app
lb
$ docker network rm loadnet
loadnet
$ rm -f /tmp/load.conf
```

Scalability is a question with two blanks: which axis, under which load. You fill the second blank
by choosing load parameters that drive the real cost -- and the Twitter timeline shows the parameter
can hide behind the obvious one. You fill understanding of the first blank by measuring response time
and throughput separately, remembering that load raises response time well before throughput
saturates, and that a loaded system is never faster than an idle one. Vertical and horizontal are
the two axes you can move, and the choice of axis decides which faults you inherit next. The coming
module makes the queueing intuition exact with Little's law.

```quiz
id: sq-two-blanks
question: "A vendor says their database 'scales to any workload.' What is the most useful thing to ask in reply?"
options:
  - text: "Along which axis, and under what load -- read rate, write rate, data size, or something else -- and with what response-time goal?"
    correct: true
  - text: "How many CPUs does the largest supported machine have?"
    correct: false
  - text: "What is the highest requests-per-second number you have ever measured?"
    correct: false
  - text: "Is it horizontally or vertically scalable?"
    correct: false
explain: "'Scales to any workload' has the two blanks unfilled, so it is a slogan, not a claim. A system can scale brilliantly on read rate and not at all on write rate, or on small requests and not large ones. The useful reply forces the axis and the load into the open, which turns an unfalsifiable boast into a claim you can test. A single peak RPS number, a CPU count, or the vertical/horizontal label each answer only a fragment of the real question."
```

```quiz
id: sq-load-parameter
question: "For a read-through cache in front of a slow database, which single load parameter most changes the load the database sees?"
options:
  - text: "The cache hit rate"
    correct: true
  - text: "The number of requests per second arriving at the cache"
    correct: false
  - text: "The total size of the cached dataset"
    correct: false
  - text: "The average size of a cached value"
    correct: false
explain: "The database only sees the requests the cache misses. At a 99% hit rate it sees 1% of traffic; at a 90% hit rate it sees 10% -- the same incoming rate produces ten times the database load. The request rate at the cache, the dataset size and the value size all matter for other things, but the hit rate is the parameter that multiplies or divides the load reaching the backing store, which is usually the component you are worried about."
```

```quiz
id: sq-latency-before-saturation
question: "A service is at 70% CPU and users report it feels slow, though throughput is still climbing as you add traffic. How can response time be bad when the system is not saturated?"
options:
  - text: "Queueing: as utilisation rises toward 100%, the time a request waits in the queue grows steeply, long before throughput hits its ceiling"
    correct: true
  - text: "It cannot; at 70% CPU the response time must still be near its idle value"
    correct: false
  - text: "The CPU measurement is wrong; a slow service is always at 100% CPU"
    correct: false
  - text: "Throughput and response time are the same measurement, so one cannot be bad while the other is fine"
    correct: false
explain: "Response time includes time spent waiting in a queue, and queueing time grows sharply as utilisation approaches one -- this is arithmetic, not a tuning failure. A system can be well short of its maximum throughput and already have long queues, which is why 'only 70% CPU' is not the reassurance it sounds like. Throughput (work per second) and response time (how long one request takes, including the wait) are genuinely different measurements, and the next module makes the relationship exact."
```

```quiz
id: sq-axes
question: "Your single-box service is out of headroom. What does choosing horizontal over vertical scaling buy you, and what does it cost?"
options:
  - text: "It removes the hard ceiling of one machine, at the cost of inheriting partial failure and coordination between machines"
    correct: true
  - text: "It makes each request faster, at the cost of more expensive hardware"
    correct: false
  - text: "It removes all single points of failure for free, with no new problems"
    correct: false
  - text: "It is always the correct choice once a service is popular"
    correct: false
explain: "Vertical scaling keeps one machine -- simple, no coordination -- but the biggest box is finite and is a single point of failure. Horizontal scaling has no ceiling in principle and makes machines cheap and replaceable, but the moment work spans machines you inherit partial failure and the cost of coordination, which is never free. It is not automatically correct; whether more nodes add throughput depends on whether the axis you are loaded on is one that more nodes relieve."
```
