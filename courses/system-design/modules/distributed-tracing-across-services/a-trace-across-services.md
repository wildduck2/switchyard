---
id: a-trace-across-services
title: "A trace across services"
summary: "A metric tells you the checkout is slow and a log tells you one request failed, but neither tells you which of the five services in the path spent the time. A trace does. This lesson builds the trace data model from the ground up -- a trace id, a tree of spans, a parent pointer, and the header that carries the id from one service to the next -- then runs one request through three real services, injects latency on a single hop with netsim, and reads the latency breakdown to localize the cost. You capture each span as evidence and assert the invariant that the breakdown points at the slow hop, not at the service doing the work."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Explain what a trace, a span and a parent span id are, and how they form a tree for one request"
  - "Describe how a trace id is propagated between services with a W3C traceparent header"
  - "Follow one request across three services and reconstruct its span tree from the recorded spans"
  - "Read a latency breakdown as self-time per span and localize the slow hop rather than the slow service"
  - "Capture each span as evidence and assert the breakdown invariant instead of racing the live timing"
sources:
  - title: "Dapper, a Large-Scale Distributed Systems Tracing Infrastructure (Google, 2010)"
    url: https://research.google/pubs/dapper-a-large-scale-distributed-systems-tracing-infrastructure/
  - title: "W3C Trace Context"
    url: https://www.w3.org/TR/trace-context/
  - title: "OpenTelemetry -- Traces"
    url: https://opentelemetry.io/docs/concepts/signals/traces/
resources:
  - title: "Site Reliability Engineering -- Monitoring Distributed Systems"
    url: https://sre.google/sre-book/monitoring-distributed-systems/
    kind: book
    note: "Why a single request's path across services is the unit you want to see, not per-service averages."
---

You have a metric that says the 99th percentile of `POST /checkout` is 1.2 seconds, and a log line
that says a particular checkout returned a 500. Neither one answers the question your pager is really
asking: *where did the time go?* The checkout path touches a frontend, an order service, a payment
service, an inventory service and two databases, and the metric is an average over all of them while
the log is a single event from one of them. Between "the whole path is slow" and "this one line
failed" there is a gap, and that gap is exactly the thing a distributed trace fills.

A **trace** is the record of one request as it moves through a system, assembled from the little
records each service writes as it does its part. On a single machine you already have this for free:
a stack trace, or a profiler's flame graph, shows you which function spent the time, because it all
happened in one process you could instrument from the outside. The moment the call crosses a network
to another process on another machine, that shared vantage point is gone. No single profiler sees the
whole path. A trace rebuilds the flame graph for a request that was scattered across machines, and the
only way to do that is to make every service write down its own piece and tag each piece with an id
that says *these pieces belong to the same request*.

## The data model: a trace is a tree of spans

A **span** is one unit of work with a start time and an end time: a service handling a request, a call
out to a dependency, a database query. Each span carries a few fields, and three of them do all the
structural work:

- A **trace id** -- the same value on every span in the request. This is what joins them.
- A **span id** -- unique to this span.
- A **parent span id** -- the span id of the work that caused this one. The root span, the first one,
  has no parent.

Those three fields turn a pile of independent records into a tree. The root is the request as the
first service saw it; its children are the calls that service made; their children are the calls
*those* services made, and so on. A span's duration contains all of its children's durations, the way
a function's running time contains the time of everything it calls. That containment is the whole
point: it lets you ask, of any span, how much time was spent *inside it directly* versus *waiting on
the things below it*.

```mermaid
flowchart TB
  R["span: POST /checkout<br/>service=frontend  (root, no parent)"]
  A["span: GET /order<br/>service=api  parent=frontend"]
  D["span: SELECT ...<br/>service=db  parent=api"]
  R --> A
  A --> D
```

Read that tree as time, not just structure. The root span lasted as long as the whole request. The
`api` span is a child, so its duration is a slice of the root's. The `db` span is a slice of the
`api` span. The time the root spent *not* inside `api` -- setting up the call, waiting on the network,
parsing the reply -- is the root's **self-time**, and self-time is the number you actually chase. A
service with a huge total but tiny self-time is innocent; it was just waiting on something below it.
The guilty span is the one whose self-time is large.

## Propagation: how the id crosses the wire

For every span to share a trace id, the id has to travel with the request from one service to the
next. It rides in a request header. The standard, which almost everything now speaks, is **W3C Trace
Context**, and the header is `traceparent`:

```
traceparent: 00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01
             ^^ ^------------------------------^ ^--------------^ ^^
             |  trace id (16 bytes, 32 hex)      parent span id   flags
             version                              (8 bytes)        (sampled?)
```

When a service receives a request, it reads `traceparent`, starts a span whose parent is the span id
in the header and whose trace id is the trace id in the header, and when it calls the next service it
sends a *new* `traceparent` with the same trace id and its own span id as the parent. The trace id is
constant down the whole chain; the parent pointer shifts at every hop. That is the entire propagation
protocol, and it is deliberately tiny so that a proxy, a message queue or a language you have never
heard of can implement it in an afternoon.

```mermaid
sequenceDiagram
  participant C as client
  participant F as frontend
  participant A as api
  participant D as db
  C->>F: POST /checkout (no traceparent, so F starts a new trace)
  Note over F: trace=T, span=F1, parent=none
  F->>A: GET /order  traceparent: 00-T-F1-01
  Note over A: trace=T, span=A1, parent=F1
  A->>D: SELECT ...  traceparent: 00-T-A1-01
  Note over D: trace=T, span=D1, parent=A1
  D-->>A: rows
  A-->>F: order
  F-->>C: 200 OK
```

If the first service generates the trace id when none arrives, and every service forwards it, then a
backend that collects all the spans can group them by trace id and rebuild the tree from the parent
pointers, with no service ever having known about the shape of the whole path. That is the elegance of
the design: entirely local behavior, one header, and a global picture falls out.

## Three services, one request

Enough drawing. Build the path and watch a real request move through it. This lesson's sandbox adds
`netsim` so you can make one hop slow on command. You will stand up three small services -- a
`frontend` that calls an `api` that calls a `db` -- where each one measures the time it spends calling
the next and reports it, so the request comes back carrying its own breakdown. In production each
service would record its own span to a tracing backend; here each service measures its slice and hands
it up the chain so the mechanism is visible in one place, and crucially the timings are real
measurements of real calls across the real (shaped) network.

Each service is a busybox `httpd` with a tiny CGI script. The leaf (`db`) does a little work; the
middle (`api`) times its call to `db`; the front (`frontend`) times its call to `api`. The trace id
rides along as a query parameter here (a stand-in for the `traceparent` header, so the lab stays
robust), and every tier echoes the id it saw, which is how you will prove the id propagated.

```console runnable
$ mkdir -p ~/trace-lab/cgi-bin
$ cat > ~/trace-lab/cgi-bin/f <<'SH'
#!/bin/sh
printf 'Content-Type: text/plain\r\n\r\n'
now(){ awk '{printf "%d", $1*1000}' /proc/uptime; }
s=$(now); child=$(wget -q -O- "http://api/cgi-bin/a?$QUERY_STRING"); e=$(now)
echo "frontend $QUERY_STRING $((e-s))"
echo "$child"
SH
$ cat > ~/trace-lab/cgi-bin/a <<'SH'
#!/bin/sh
printf 'Content-Type: text/plain\r\n\r\n'
now(){ awk '{printf "%d", $1*1000}' /proc/uptime; }
s=$(now); child=$(wget -q -O- "http://db/cgi-bin/w?$QUERY_STRING"); e=$(now)
echo "api $QUERY_STRING $((e-s))"
echo "$child"
SH
$ cat > ~/trace-lab/cgi-bin/w <<'SH'
#!/bin/sh
printf 'Content-Type: text/plain\r\n\r\n'
now(){ awk '{printf "%d", $1*1000}' /proc/uptime; }
s=$(now); sleep 0.05; e=$(now)
echo "db $QUERY_STRING $((e-s))"
SH
$ chmod +x ~/trace-lab/cgi-bin/*
```

Start the three tiers on a network of their own, plus a `client` to drive requests from. The
`frontend` and `api` are the pair you will shape, so they launch with `NET_ADMIN` and carry `tc` and
`iptables` (that is what `netsim` needs to put a delay on the link between them):

```console runnable
$ docker network create mesh
e7a455c48be567430b6c805fec5309ecad859dcce9ee981300803ede3282759c
$ docker run -d --name db --network mesh -v ~/trace-lab:/www alpine:3.21 \
    sh -c 'apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
8ed067d5e207fff652ca40b90915d6769d3f1881a261c62b14b73d2c6655c7a8
$ docker run -d --name api --network mesh --cap-add NET_ADMIN -v ~/trace-lab:/www alpine:3.21 \
    sh -c 'apk add --no-cache iproute2 iptables >/dev/null 2>&1; apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
251e3f29d1c6dcd481b508621faee1aca87868b2cc0e709f364295c138d8910e
$ docker run -d --name frontend --network mesh --cap-add NET_ADMIN -v ~/trace-lab:/www alpine:3.21 \
    sh -c 'apk add --no-cache iproute2 iptables >/dev/null 2>&1; apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
92882073bc1c921538b916b38f9e478d791de4b7a1d09f5e1101cf985a4ccc0e
$ docker run -d --name client --network mesh alpine:3.21 tail -f /dev/null
07e3e4554b949a3ab204632d3bf0481974840f004a9cf808019f0169afdf8991
```

Do not sleep and hope. Wait for the whole path to answer, with a bounded poll that fails loudly rather
than hanging:

```console runnable
$ wait-for "docker exec client wget -q -T 3 -O- http://frontend/cgi-bin/f?trace=warmup" --timeout 60
```

Now send one request with a fresh trace id and read what comes back. Each line is one span: the
service, the trace id it saw, and the milliseconds it measured:

```console runnable
$ TRACE=$(head -c16 /dev/urandom | od -An -tx1 | tr -d ' \n')
$ docker exec client wget -q -O- "http://frontend/cgi-bin/f?trace=$TRACE"
frontend trace=679d44cbe847495b0506d5953ee2c3d9 60
api trace=679d44cbe847495b0506d5953ee2c3d9 50
db trace=679d44cbe847495b0506d5953ee2c3d9 50
```

Three lines, three spans, one trace id on all of them. The `frontend` number is the largest because it
contains the `api` number, which contains the `db` number -- the tree, as durations. With the network
healthy the breakdown is boring: nearly all the time is the 50ms the `db` actually spends working, and
the two hops above it add almost nothing. That is the baseline you compare against.

## Make one hop slow and read the breakdown

Now inject the thing you are hunting for: latency on exactly one link, the hop between `frontend` and
`api`. `netsim link` puts a one-way delay on traffic between two named containers:

```console runnable
$ netsim link frontend api --delay 150
netsim: shaped frontend<->api delay 150ms
$ netsim show
== client ==
== frontend ==
qdisc prio 1: root refcnt 5 bands 3 priomap 1 2 2 2 1 2 0 0 1 1 1 1 1 1 1 1
qdisc netem 30: parent 1:3 limit 1000 delay 150ms seed 43476546226193181
== api ==
qdisc prio 1: root refcnt 5 bands 3 priomap 1 2 2 2 1 2 0 0 1 1 1 1 1 1 1 1
qdisc netem 30: parent 1:3 limit 1000 delay 150ms seed 2799200535643640355
== db ==
```

Send the same request again:

```console runnable
$ TRACE=$(head -c16 /dev/urandom | od -An -tx1 | tr -d ' \n')
$ docker exec client wget -q -O- "http://frontend/cgi-bin/f?trace=$TRACE"
frontend trace=26971b57d96051ceaa5ac250e8f4f6bc 660
api trace=26971b57d96051ceaa5ac250e8f4f6bc 50
db trace=26971b57d96051ceaa5ac250e8f4f6bc 50
```

The `frontend` span is now about 300ms larger than before while the `api` and `db` spans are
unchanged. Read that as self-time. The `db` span's self-time is still ~50ms: the real work did not get
slower. The `api` span's self-time is still tiny: it is just waiting on `db`. But the `frontend`
span's self-time -- its total minus the `api` total it contains -- jumped by ~300ms, which is the
round trip across the delayed link. The breakdown points straight at the `frontend`-to-`api` hop and
exonerates every service's actual work. This is the move traces exist for: without the trace you would
see "checkout got slower" and might go profile the database, which is innocent; with it you see the
time is in a network hop and go look at the network.

```mermaid
flowchart LR
  subgraph before["healthy"]
    B1["frontend self ~5ms"] --> B2["api self ~5ms"] --> B3["db self ~50ms"]
  end
  subgraph after["delay on frontend to api"]
    A1["frontend self ~305ms"] --> A2["api self ~5ms"] --> A3["db self ~50ms"]
  end
```

## Capture the spans, assert the breakdown

The timings are transient -- the exact numbers shift run to run, and whether the delay is in place
depends on when you look -- so you do not grade the live request. You follow the course's evidence
contract: capture each span as it comes back, one JSON line per span in `/tmp/evidence.jsonl`, then
assert an **invariant** over the records. The invariant that defines this lesson is not a value; it is
a shape: all spans share one trace id, and the `frontend` span's measured time exceeds the `api`
span's by at least the hop delay you injected. That is true on every run even though the millisecond
counts are not.

```console runnable
$ : > /tmp/evidence.jsonl
$ TRACE=$(head -c16 /dev/urandom | od -An -tx1 | tr -d ' \n')
$ docker exec client wget -q -O- "http://frontend/cgi-bin/f?trace=$TRACE" | \
    while read svc tp dur; do cap span service="$svc" trace="${tp#trace=}" dur_ms="$dur"; done
$ cat /tmp/evidence.jsonl
{"t":1794620505340,"event":"span","service":"frontend","trace":"ace43265f24506c14bb324826b6b7bd1","dur_ms":670}
{"t":1794620505347,"event":"span","service":"api","trace":"ace43265f24506c14bb324826b6b7bd1","dur_ms":50}
{"t":1794620505354,"event":"span","service":"db","trace":"ace43265f24506c14bb324826b6b7bd1","dur_ms":50}
```

Clean up the lab before moving on, delay and all:

```console runnable
$ netsim reset
netsim: reset
$ docker rm -f frontend api db client
frontend
api
db
client
$ docker network rm mesh
mesh
```

The task puts the whole thing together: shape the hop, drive one traced request, capture the three
spans, and prove from the capture that the breakdown blames the slow hop.

```task
id: trace-localize-the-hop
title: "Follow a request and localize the slow hop"
goal: |
  The setup has built a network `mesh` with three tiered services -- `frontend` calls `api` calls
  `db` -- and a `client` container to drive requests from. Each service measures the time it spends
  calling the next and reports it as one line: `<service> trace=<id> <ms>`.

  A `netsim` delay of 150ms is already on the link between `frontend` and `api`. Your job is to send
  one traced request and prove, from captured evidence, that the breakdown points at that hop.

  1. Generate a trace id (16 random bytes as 32 hex characters is the convention; any unique token
     works for the grader).
  2. From `client`, request `http://frontend/cgi-bin/f?trace=<id>`. Three lines come back, one per
     tier, each carrying the trace id it saw.
  3. Capture each line as the event `span` with fields `service`, `trace` and `dur_ms`, using `cap`.

  The timings are transient, so capture them rather than leaving the checks to race the request.
hints:
  - "`TRACE=$(head -c16 /dev/urandom | od -An -tx1 | tr -d ' \\n')` gives you 32 hex characters."
  - "Pipe the response into a `while read svc tp dur` loop and call `cap span service=\"$svc\" trace=\"${tp#trace=}\" dur_ms=\"$dur\"` for each line."
  - "`cap` writes numbers unquoted, so `dur_ms` stays a number you can compare with shell arithmetic in the checks."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f frontend api db client >/dev/null 2>&1
  docker network rm mesh >/dev/null 2>&1
  netsim reset >/dev/null 2>&1
  mkdir -p /home/learner/trace-lab/cgi-bin
  cat > /home/learner/trace-lab/cgi-bin/f <<'SH'
  #!/bin/sh
  printf 'Content-Type: text/plain\r\n\r\n'
  now(){ awk '{printf "%d", $1*1000}' /proc/uptime; }
  s=$(now); child=$(wget -q -O- "http://api/cgi-bin/a?$QUERY_STRING"); e=$(now)
  echo "frontend $QUERY_STRING $((e-s))"
  echo "$child"
  SH
  cat > /home/learner/trace-lab/cgi-bin/a <<'SH'
  #!/bin/sh
  printf 'Content-Type: text/plain\r\n\r\n'
  now(){ awk '{printf "%d", $1*1000}' /proc/uptime; }
  s=$(now); child=$(wget -q -O- "http://db/cgi-bin/w?$QUERY_STRING"); e=$(now)
  echo "api $QUERY_STRING $((e-s))"
  echo "$child"
  SH
  cat > /home/learner/trace-lab/cgi-bin/w <<'SH'
  #!/bin/sh
  printf 'Content-Type: text/plain\r\n\r\n'
  now(){ awk '{printf "%d", $1*1000}' /proc/uptime; }
  s=$(now); sleep 0.05; e=$(now)
  echo "db $QUERY_STRING $((e-s))"
  SH
  chmod +x /home/learner/trace-lab/cgi-bin/*
  docker network create mesh >/dev/null
  docker run -d --name db --network mesh -v /home/learner/trace-lab:/www alpine:3.21 \
    sh -c 'apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
  docker run -d --name api --network mesh --cap-add NET_ADMIN -v /home/learner/trace-lab:/www alpine:3.21 \
    sh -c 'apk add --no-cache iproute2 iptables >/dev/null 2>&1; apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
  docker run -d --name frontend --network mesh --cap-add NET_ADMIN -v /home/learner/trace-lab:/www alpine:3.21 \
    sh -c 'apk add --no-cache iproute2 iptables >/dev/null 2>&1; apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
  docker run -d --name client --network mesh alpine:3.21 tail -f /dev/null >/dev/null
  wait-for "docker exec client sh -c 'wget -q -T 3 -O- http://frontend/cgi-bin/f?trace=warmup | grep -q \"^db \"'" --timeout 60
  netsim link frontend api --delay 150
checks:
  - name: "three spans were captured"
    run: assert-evidence span --min 3 >/dev/null && echo OK
    expect: OK
  - name: "every span carries the same trace id"
    run: test "$(grep -o '\"trace\":\"[^\"]*\"' /tmp/evidence.jsonl | sort -u | wc -l)" -eq 1 && echo OK
    expect: OK
  - name: "the breakdown blames the frontend-to-api hop"
    run: f=$(grep '"service":"frontend"' /tmp/evidence.jsonl | grep -oE '"dur_ms":[0-9]+' | grep -oE '[0-9]+'); a=$(grep '"service":"api"' /tmp/evidence.jsonl | grep -oE '"dur_ms":[0-9]+' | grep -oE '[0-9]+'); test $((f-a)) -ge 150 && echo OK
    expect: OK
solution: |
  TRACE=$(head -c16 /dev/urandom | od -An -tx1 | tr -d ' \n')
  docker exec client wget -q -O- "http://frontend/cgi-bin/f?trace=$TRACE" | \
    while read svc tp dur; do cap span service="$svc" trace="${tp#trace=}" dur_ms="$dur"; done
```

A trace is a tree of spans glued together by a trace id that one small header carries from service to
service, and its payoff is the latency breakdown: self-time per span, which turns "the path is slow"
into "this hop is slow." The next lesson stops hand-rolling the spans and uses OpenTelemetry to emit
them properly, through one collector that also carries the metrics and logs.

```quiz
id: trace-what-joins-spans
question: "A backend receives thousands of spans from a dozen services, each a separate record. What lets it rebuild the tree for one request?"
options:
  - text: "The shared trace id groups the spans for one request, and the parent span id on each links it to the work that caused it, so the tree falls out"
    correct: true
  - text: "The wall-clock start times, sorted, reconstruct the call order"
    correct: false
  - text: "The service names, since each service appears once per request"
    correct: false
  - text: "The backend asks each service for its view of the request and merges them"
    correct: false
explain: "The trace id is the join key: every span in one request carries the same value, so grouping by it collects the request's spans. Within that group the parent span id on each span points at the span that caused it, and those pointers are the tree's edges. No service knows the shape of the whole path; each writes only its own span with its own id and its parent's id, and the global tree is reconstructed from those local facts. Start times cannot do this -- two services can start work at the same instant -- and a service can appear many times in one request."
```

```quiz
id: trace-selftime
question: "A span for the `order` service has a total duration of 900ms, but it contains a child span to `inventory` that took 870ms. What does that tell you?"
options:
  - text: "The order service is almost innocent: its self-time is ~30ms, and the 870ms was spent waiting on inventory, which is where to look next"
    correct: true
  - text: "The order service is the bottleneck, because its span is the longest at 900ms"
    correct: false
  - text: "Nothing, because durations of parent and child spans are unrelated"
    correct: false
  - text: "The inventory service is fine, because its span is shorter than the order span"
    correct: false
explain: "A span's duration contains its children's durations, the way a function's running time contains everything it calls. So the number that accuses a service is its self-time -- total minus the time inside its children -- not its total. Here the order span's self-time is about 30ms; the other 870ms is time it sat waiting on inventory. Chasing the longest total would send you to profile the order service, which is barely doing anything. The breakdown redirects you to inventory, one level down."
```

```quiz
id: trace-propagation
question: "How does the trace id get from the frontend's span to the database's span, given they run in different processes on different machines?"
options:
  - text: "Each service reads the incoming traceparent header, starts its span with that trace id and the header's span id as parent, and sends a new traceparent (same trace id, its own span id) on the call it makes next"
    correct: true
  - text: "A central tracing server assigns ids and every service queries it before handling a request"
    correct: false
  - text: "The id is derived from the request URL, so every service computes the same one independently"
    correct: false
  - text: "The database reads the frontend's logs to find the trace id"
    correct: false
explain: "Propagation is entirely local and carried in one header. A service reads traceparent, continues the trace by reusing its trace id and setting its parent to the header's span id, and when it calls the next service it writes a fresh traceparent with the same trace id and its own span id. The trace id is constant all the way down; only the parent pointer shifts per hop. This is why a proxy or a queue in a language nobody on your team knows can still participate: forward one header, optionally start a span, done. No central assigner, and the URL has nothing to do with it -- two requests to the same URL must get different trace ids."
```

```quiz
id: trace-assert-invariant
question: "Why does the task capture each span with `cap` and then assert `frontend_ms - api_ms >= 150`, rather than asserting the frontend span took, say, 355ms?"
options:
  - text: "The absolute millisecond counts vary run to run with scheduling and load, but the relationship -- the delayed hop adds its round trip to the frontend's self-time -- holds every time, so the invariant is stable while the value is not"
    correct: true
  - text: "assert-evidence cannot compare numbers, only check for a fixed string"
    correct: false
  - text: "355ms is wrong; the frontend span is always exactly 300ms"
    correct: false
  - text: "Capturing is only needed because the network might heal before the check runs"
    correct: false
explain: "A check that hard-coded 355ms would fail the first time the box was busy and the span took 340 or 380. The thing that is actually true on every run is structural: you injected a 150ms delay on one link, so the frontend's measured time must exceed the api's by at least that hop's cost, regardless of the exact numbers. Capturing each span to evidence makes a stable record; asserting the inequality over it grades the invariant -- the breakdown localizes the slow hop -- rather than a value that drifts."
```
