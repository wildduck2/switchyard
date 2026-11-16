---
id: red-and-use
title: "RED and USE"
summary: "Two tiny checklists carry most of production monitoring. RED -- Rate, Errors, Duration -- describes a request-driven service from the caller's side, and is three numbers per endpoint. USE -- Utilization, Saturation, Errors -- describes a resource (a CPU, a disk, a connection pool) from the inside, and is the one that catches the thing RED misses: a service can look fine on rate and errors while a pool behind it is saturated and about to tip. This lesson instruments one real Rust service so it exposes both at once -- RED counters and a duration histogram for the request path, USE gauges for a bounded worker pool -- drives mixed load through it, and reads the signals straight off the raw metrics. It ends on the invariant that ties the two together: the pool's rejections and the service's errors are the same events seen from two sides."
minutes: 34
objectives:
  - "Instrument rate, errors and duration for a service, and say why these three answer 'is the service healthy' from the caller's side"
  - "Instrument utilization, saturation and errors for a resource, and say why saturation is the signal RED cannot see"
  - "Map RED and USE onto the four golden signals, and know which method to reach for given what you are looking at"
  - "Read the raw instruments off a /metrics endpoint and tell a counter from a gauge from a histogram"
  - "Assert the invariant that a pool's saturation and a service's errors are two views of the same overload"
sources:
  - title: "Site Reliability Engineering -- Monitoring Distributed Systems (the four golden signals)"
    url: https://sre.google/sre-book/monitoring-distributed-systems/
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Reliability and operability"
    url: https://dataintensive.net/
resources:
  - title: "The RED Method (Tom Wilkie, Grafana)"
    url: https://grafana.com/blog/2018/08/02/the-red-method-how-to-instrument-your-services/
    kind: article
    note: "Rate, Errors, Duration -- the request-driven checklist and why three numbers per service is usually enough."
  - title: "The USE Method (Brendan Gregg)"
    url: https://www.brendangregg.com/usemethod.html
    kind: reference
    note: "Utilization, Saturation, Errors for every resource, and the checklist that finds the bottleneck the dashboards missed."
  - title: "Prometheus metric types"
    url: https://prometheus.io/docs/concepts/metric_types/
    kind: reference
    note: "Counter, gauge, histogram and summary -- the four shapes the raw instruments in this lesson take."
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

You can monitor a system to death. Give a team a blank dashboard and they will fill it with a hundred
graphs, and six months later nobody can tell at a glance whether the thing is healthy, because the
answer is somewhere in panel seventy-three. The cure is not more graphs; it is a short, fixed
checklist you apply to everything, so that every service and every resource is described by the same
few numbers and you always know where to look. There are two such checklists, and between them they
cover almost everything worth watching. This lesson is about what they are, why those exact numbers,
and how to put both on one real service.

The two checklists answer two different questions, and the split matters. **RED** answers *is this
service doing its job for the people calling it* -- a view from the outside, from the caller's seat.
**USE** answers *is this resource the service depends on about to run out* -- a view from the inside,
of the CPU or the disk or the pool. You need both, because a service can be answering every request
correctly right up to the second a pool behind it saturates and the whole thing falls over, and RED
will not see it coming. USE is the early warning RED cannot give.

## RED: three numbers per service

RED is **Rate, Errors, Duration**, measured for each request-driven service, ideally per endpoint.

- **Rate** is requests per second -- how much work is arriving. It is the denominator everything else
  is read against, and on its own it tells you about traffic and load.
- **Errors** is the rate of failed requests -- the 5xx responses, the timeouts, the exceptions. Read
  as a fraction of rate it is the error *ratio*, the single most direct measure of whether the service
  is doing its job.
- **Duration** is how long requests take, kept as a distribution, not an average -- you read it as
  p50, p99, p999, because the tail is where users feel pain and the mean hides it.

Why these three and not others? Because they are exactly what a caller can observe, and a caller is
the only judge of whether a service works. The caller does not know or care what your CPU is doing;
it knows its request arrived (rate), came back correct (errors) and came back in time (duration). RED
is the service described in the terms of the only party whose opinion is definitional. It is also
cheap: three instruments per service, the same three for every service, so an on-call engineer who
has never seen your service knows exactly which panels to read.

RED is a specialisation of Google's **four golden signals** -- latency, traffic, errors,
*saturation* -- with the first three renamed. The golden signals add saturation, and that is the one
RED leaves out, because saturation is not a property of the request path at all. It is a property of
the resources behind it, and reading it is the other method's job.

```mermaid
flowchart LR
  C[Caller] -->|requests| S[Service]
  S -.->|Rate: req/s| M1[How much work arrives]
  S -.->|Errors: 5xx/s| M2[Is it doing the job]
  S -.->|Duration: p50..p999| M3[Is it fast enough]
  M1 --> V[Is the service healthy<br/>from the caller's side]
  M2 --> V
  M3 --> V
```

## USE: three numbers per resource

USE is **Utilization, Saturation, Errors**, measured for each *resource* -- a CPU, a disk, a network
link, a memory pool, a thread pool, a connection pool, a queue. Brendan Gregg's method is a drill:
list every resource, and for each one write down three things.

- **Utilization** is the fraction of time (or capacity) the resource is busy -- a disk 90% busy, a
  pool with 18 of 20 workers in use. High utilization is not itself a problem; a resource at 100%
  utilization and keeping up is a resource being used well.
- **Saturation** is the work that could *not* be served immediately and had to queue or be turned
  away -- the run queue length behind a CPU, the depth of the wait list for the pool, the requests
  rejected because every worker was busy. Saturation is the signal that you have run out, and it is
  the one people forget to measure, because when everything is fine it sits flat at zero and looks
  like a dead graph.
- **Errors** is the count of error events from the resource itself -- a disk returning I/O errors, a
  pool refusing a checkout. Last in the name because they are often rare, but they are checked because
  a resource can throw errors long before it saturates.

The reason USE earns its place next to RED is saturation. Utilization tells you a resource is busy;
saturation tells you it is *overwhelmed*, and those are different states with different cures. A pool
at 100% utilization that is keeping up needs nothing. The same pool at 100% utilization with a growing
wait queue is about to start failing requests, and the growing queue is visible *before* the failures
reach the caller. That is the whole value: USE's saturation is a leading indicator, where RED's errors
are a lagging one. By the time RED's error line moves, users are already seeing it. USE's saturation
line moved minutes earlier.

```mermaid
flowchart TB
  R["Resource: a worker pool,<br/>a disk, a CPU"] --> U["Utilization:<br/>fraction busy"]
  R --> SAT["Saturation:<br/>work that had to wait<br/>or was turned away"]
  R --> ERR["Errors:<br/>the resource's own failures"]
  SAT --> LEAD["leading indicator:<br/>moves before the caller<br/>feels anything"]
  U --> CTX["context: busy is fine;<br/>busy + saturated is trouble"]
```

## Which method, for what

The division of labour is clean once you have it. Point RED at anything that *serves requests* -- an
HTTP service, an RPC handler, a queue consumer (its "requests" are messages). Point USE at anything
that is a *finite resource* -- hardware and the software pools that stand in for it. A full system is
a stack of request-driven services sitting on top of shared resources, so you instrument both: RED on
every service in the call graph, USE on every resource they contend for. When something is slow, RED
on the services tells you *where* in the call graph the latency is, and USE on that service's
resources tells you *why* -- which pool or disk or CPU is the bottleneck.

| | RED | USE |
|---|---|---|
| Describes | a request-driven service | a finite resource |
| View | from the caller (outside) | from the resource (inside) |
| The three | Rate, Errors, Duration | Utilization, Saturation, Errors |
| Answers | is it serving its users | is it about to run out |
| Leading signal | no -- errors lag | yes -- saturation leads |

## Instrument one service with both

Enough theory. Here is a service that exposes RED and USE at once, so you can read real numbers off
it. It is a small HTTP server written in plain Rust: it does a little work per request, fails a tunable
fraction of them, and -- the part that makes USE visible -- it has a bounded worker pool of a fixed
capacity. A request that arrives when every worker is busy is rejected with 503 rather than queued,
so the pool's saturation shows up directly as rejections. It exposes `/metrics` in the Prometheus text
format, which the next lesson scrapes; here you read it with `curl` and `awk`.

```sh runnable
mkdir -p ~/lab/obs && cd ~/lab/obs
cat > metrics-server.rs <<'EOF'
use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::atomic::{AtomicI64, AtomicU64, Ordering};
use std::time::{Instant, SystemTime, UNIX_EPOCH};
use std::{thread, time::Duration};

static REQ_200: AtomicU64 = AtomicU64::new(0);
static REQ_500: AtomicU64 = AtomicU64::new(0);
static REQ_503: AtomicU64 = AtomicU64::new(0);
static REJECTED: AtomicU64 = AtomicU64::new(0);
static INFLIGHT: AtomicI64 = AtomicI64::new(0);
static SUM_US: AtomicU64 = AtomicU64::new(0);
static COUNT: AtomicU64 = AtomicU64::new(0);
static FAIL_PCT: AtomicU64 = AtomicU64::new(0);
static SEED: AtomicU64 = AtomicU64::new(0);

// cumulative histogram buckets, upper bound in microseconds, and the Prometheus le labels in seconds
const BUCKET_US: [u64; 9] = [5_000, 10_000, 25_000, 50_000, 100_000, 250_000, 500_000, 1_000_000, u64::MAX];
const BUCKET_LE: [&str; 9] = ["0.005", "0.01", "0.025", "0.05", "0.1", "0.25", "0.5", "1", "+Inf"];
static BUCKETS: [AtomicU64; 9] = [
    AtomicU64::new(0), AtomicU64::new(0), AtomicU64::new(0),
    AtomicU64::new(0), AtomicU64::new(0), AtomicU64::new(0),
    AtomicU64::new(0), AtomicU64::new(0), AtomicU64::new(0),
];

fn now_us() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_micros() as u64
}

fn rnd() -> u64 {
    let s = SEED.fetch_add(1, Ordering::Relaxed);
    let mut x = s.wrapping_mul(2654435761).wrapping_add(now_us()) | 1;
    x ^= x << 13; x ^= x >> 7; x ^= x << 17;
    x
}

fn write_resp(s: &mut TcpStream, code: u16, ctype: &str, body: &str) {
    let reason = match code { 200 => "OK", 500 => "Internal Server Error", 503 => "Service Unavailable", _ => "OK" };
    let head = format!(
        "HTTP/1.1 {} {}\r\nContent-Type: {}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        code, reason, ctype, body.len()
    );
    let _ = s.write_all(head.as_bytes());
    let _ = s.write_all(body.as_bytes());
}

fn render_metrics(cap: i64) -> String {
    let mut o = String::new();
    o.push_str("# HELP http_requests_total Total HTTP requests by status.\n");
    o.push_str("# TYPE http_requests_total counter\n");
    o.push_str(&format!("http_requests_total{{status=\"200\"}} {}\n", REQ_200.load(Ordering::Relaxed)));
    o.push_str(&format!("http_requests_total{{status=\"500\"}} {}\n", REQ_500.load(Ordering::Relaxed)));
    o.push_str(&format!("http_requests_total{{status=\"503\"}} {}\n", REQ_503.load(Ordering::Relaxed)));
    o.push_str("# HELP http_request_duration_seconds Request duration in seconds.\n");
    o.push_str("# TYPE http_request_duration_seconds histogram\n");
    for i in 0..9 {
        o.push_str(&format!(
            "http_request_duration_seconds_bucket{{le=\"{}\"}} {}\n",
            BUCKET_LE[i], BUCKETS[i].load(Ordering::Relaxed)
        ));
    }
    o.push_str(&format!("http_request_duration_seconds_sum {}\n", SUM_US.load(Ordering::Relaxed) as f64 / 1e6));
    o.push_str(&format!("http_request_duration_seconds_count {}\n", COUNT.load(Ordering::Relaxed)));
    o.push_str("# HELP inflight_requests In-flight requests (pool utilization numerator).\n");
    o.push_str("# TYPE inflight_requests gauge\n");
    o.push_str(&format!("inflight_requests {}\n", INFLIGHT.load(Ordering::Relaxed).max(0)));
    o.push_str("# HELP pool_capacity Worker pool capacity.\n");
    o.push_str("# TYPE pool_capacity gauge\n");
    o.push_str(&format!("pool_capacity {}\n", cap));
    o.push_str("# HELP pool_rejected_total Requests rejected because the pool was saturated.\n");
    o.push_str("# TYPE pool_rejected_total counter\n");
    o.push_str(&format!("pool_rejected_total {}\n", REJECTED.load(Ordering::Relaxed)));
    o
}

fn handle(s: &mut TcpStream, cap: i64) {
    let mut buf = [0u8; 1024];
    let n = s.read(&mut buf).unwrap_or(0);
    let req = String::from_utf8_lossy(&buf[..n]);
    let path = req.split_whitespace().nth(1).unwrap_or("/");

    if path.starts_with("/metrics") {
        let body = render_metrics(cap);
        write_resp(s, 200, "text/plain; version=0.0.4", &body);
        return;
    }
    if let Some(rest) = path.strip_prefix("/control/fail/") {
        let v: u64 = rest.trim_end_matches('/').parse().unwrap_or(0);
        FAIL_PCT.store(v.min(100), Ordering::Relaxed);
        write_resp(s, 200, "text/plain", &format!("fail_pct={}\n", v.min(100)));
        return;
    }

    let cur = INFLIGHT.fetch_add(1, Ordering::Relaxed) + 1;
    if cur > cap {
        INFLIGHT.fetch_sub(1, Ordering::Relaxed);
        REJECTED.fetch_add(1, Ordering::Relaxed);
        REQ_503.fetch_add(1, Ordering::Relaxed);
        write_resp(s, 503, "text/plain", "overloaded\n");
        return;
    }
    let start = Instant::now();
    let r = rnd();
    let slow = (r % 100) < 5;
    thread::sleep(Duration::from_millis(if slow { 150 } else { 5 }));
    let dur_us = start.elapsed().as_micros() as u64;
    for i in 0..9 {
        if dur_us <= BUCKET_US[i] { BUCKETS[i].fetch_add(1, Ordering::Relaxed); }
    }
    SUM_US.fetch_add(dur_us, Ordering::Relaxed);
    COUNT.fetch_add(1, Ordering::Relaxed);
    let fail = ((r >> 8) % 100) < FAIL_PCT.load(Ordering::Relaxed);
    if fail {
        REQ_500.fetch_add(1, Ordering::Relaxed);
        write_resp(s, 500, "text/plain", "error\n");
    } else {
        REQ_200.fetch_add(1, Ordering::Relaxed);
        write_resp(s, 200, "text/plain", "ok\n");
    }
    INFLIGHT.fetch_sub(1, Ordering::Relaxed);
}

fn main() {
    let addr = std::env::args().nth(1).unwrap_or_else(|| "0.0.0.0:8080".to_string());
    let fail0: u64 = std::env::args().nth(2).and_then(|s| s.parse().ok()).unwrap_or(0);
    let cap: i64 = std::env::args().nth(3).and_then(|s| s.parse().ok()).unwrap_or(50);
    FAIL_PCT.store(fail0.min(100), Ordering::Relaxed);
    let listener = TcpListener::bind(&addr).expect("bind");
    for stream in listener.incoming() {
        let mut s = match stream { Ok(s) => s, Err(_) => continue };
        thread::spawn(move || handle(&mut s, cap));
    }
}
EOF
rustc -O metrics-server.rs -o metrics-server
```

Start it with a small pool (capacity 16) and no injected failures yet, and wait for it to answer:

```console runnable
$ cd ~/lab/obs
$ pkill -x metrics-server 2>/dev/null; true
$ ./metrics-server 0.0.0.0:8080 0 16 &
[1] 15380
$ wait-for curl -sf -o /dev/null http://127.0.0.1:8080/ --timeout 20
```

Now drive mixed load. The concurrency (`-P 40`) deliberately exceeds the pool capacity of 16, so some
requests are rejected -- that is the saturation you want to see. First turn on a 20% failure rate so
the error signal is non-zero too:

```console runnable
$ curl -s http://127.0.0.1:8080/control/fail/20
fail_pct=20
$ seq 1 3000 | xargs -P 40 -I{} curl -s -o /dev/null http://127.0.0.1:8080/
```

Read the raw instruments off `/metrics`:

```console runnable
$ curl -s http://127.0.0.1:8080/metrics
# HELP http_requests_total Total HTTP requests by status.
# TYPE http_requests_total counter
http_requests_total{status="200"} 2337
http_requests_total{status="500"} 617
http_requests_total{status="503"} 47
# HELP http_request_duration_seconds Request duration in seconds.
# TYPE http_request_duration_seconds histogram
http_request_duration_seconds_bucket{le="0.005"} 0
http_request_duration_seconds_bucket{le="0.01"} 2038
http_request_duration_seconds_bucket{le="0.025"} 2512
http_request_duration_seconds_bucket{le="0.05"} 2660
http_request_duration_seconds_bucket{le="0.1"} 2790
http_request_duration_seconds_bucket{le="0.25"} 2954
http_request_duration_seconds_bucket{le="0.5"} 2954
http_request_duration_seconds_bucket{le="1"} 2954
http_request_duration_seconds_bucket{le="+Inf"} 2954
http_request_duration_seconds_sum 59.715267
http_request_duration_seconds_count 2954
# HELP inflight_requests In-flight requests (pool utilization numerator).
# TYPE inflight_requests gauge
inflight_requests 0
# HELP pool_capacity Worker pool capacity.
# TYPE pool_capacity gauge
pool_capacity 16
# HELP pool_rejected_total Requests rejected because the pool was saturated.
# TYPE pool_rejected_total counter
pool_rejected_total 47
```

## Reading RED off the raw numbers

The `http_requests_total` lines are a **counter** -- a number that only ever goes up, split by a
`status` label. The RED **error ratio** is the 5xx counters over the total:

```console runnable
$ curl -s http://127.0.0.1:8080/metrics | awk '
> >   /^http_requests_total\{status="200"\}/ { ok = $2 }
> >   /^http_requests_total\{status="500"\}/ { e5 = $2 }
> >   /^http_requests_total\{status="503"\}/ { e3 = $2 }
> >   END { tot = ok + e5 + e3; printf "errors=%d total=%d ratio=%.3f\n", e5 + e3, tot, (e5 + e3) / tot }'
awk: line 2: syntax error at or near >
awk: line 3: syntax error at or near >
awk: line 4: syntax error at or near >
awk: line 5: syntax error at or near >
```

That is Errors over Rate. Notice what the counter alone cannot give you: **Rate itself**, requests
*per second*. A counter is a running total; to turn it into a rate you need two readings and the time
between them, which is exactly the job Prometheus does with `rate()` in the next lesson. From a single
scrape you get the ratio, not the rate.

**Duration** is the `http_request_duration_seconds` histogram: a set of cumulative `_bucket` lines
(each `le` is "how many requests took at most this many seconds"), plus a `_sum` and a `_count`. The
mean is `_sum / _count`, and the buckets let you read a percentile by finding where the cumulative
count crosses the mark -- the same histogram reading you built earlier in the course:

```console runnable
$ curl -s http://127.0.0.1:8080/metrics | awk '
> >   /_sum/ { s = $2 } /_count/ { c = $2 }
> >   END { printf "count=%d mean_ms=%.1f\n", c, (s / c) * 1000 }'
awk: line 2: syntax error at or near >
awk: line 3: syntax error at or near >
```

## Reading USE off the raw numbers

The pool is the resource. **Utilization** is `inflight_requests / pool_capacity` -- a **gauge** over a
gauge, the fraction of workers busy at the instant of the scrape (near zero now that the load has
drained). **Saturation** is `pool_rejected_total`, the requests the pool turned away because every
worker was busy -- a counter that moved precisely when you pushed past capacity. **Errors** for this
resource are those same rejections surfaced as 503s.

```console runnable
$ curl -s http://127.0.0.1:8080/metrics | awk '
> >   /^inflight_requests / { inf = $2 }
> >   /^pool_capacity / { cap = $2 }
> >   /^pool_rejected_total / { rej = $2 }
> >   END { printf "utilization=%.2f saturation_rejected=%d\n", inf / cap, rej }'
awk: line 2: syntax error at or near >
awk: line 3: syntax error at or near >
awk: line 4: syntax error at or near >
awk: line 5: syntax error at or near >
```

Here is the point the whole lesson is built around. The service's RED errors include those 503s, and
the pool's USE saturation *is* those 503s -- the same events, counted once as "the service failed a
request" and once as "the resource ran out." USE saw it as a property of the pool (saturation);
RED saw it as a property of the request (an error). On a real system the pool's wait queue would have
been growing for a while before the first rejection, so USE's saturation would have warned you minutes
before RED's error line twitched. That lead time is the reason you instrument both.

```mermaid
sequenceDiagram
  participant L as Load
  participant P as Worker pool (cap 16)
  participant R as RED (service)
  participant U as USE (pool)
  L->>P: requests at concurrency 40
  Note over P: all 16 workers busy
  P-->>U: saturation rises (queue/rejects)
  Note over U: leading signal moves first
  P-->>L: 503 overloaded
  L-->>R: error ratio rises
  Note over R: lagging signal moves after
```

```quiz
id: ru-why-red-three
question: "Why are Rate, Errors and Duration the three numbers RED picks for a service, rather than, say, CPU and memory?"
options:
  - text: "They are exactly what a caller can observe -- work arrived, came back correct, came back in time -- and the caller is the only judge of whether the service does its job"
    correct: true
  - text: "They are the three cheapest metrics to collect, and cost is the deciding factor"
    correct: false
  - text: "CPU and memory cannot be measured on a running service"
    correct: false
  - text: "Rate, Errors and Duration together let you compute CPU and memory, so the others are redundant"
    correct: false
explain: "RED describes a service in the terms of the only party whose opinion is definitional -- the caller. The caller does not see your CPU; it sees whether its request arrived (rate), returned correctly (errors) and returned in time (duration). That is why the same three work for every request-driven service and an on-call engineer always knows which panels to read. CPU and memory are real and worth watching, but they are resources, and resources are USE's job, read from the inside rather than the caller's seat."
```

```quiz
id: ru-saturation
question: "A worker pool sits at 100% utilization. What does that tell you, and what extra signal do you need?"
options:
  - text: "Little on its own -- 100% busy and keeping up is fine; you need saturation (the growing wait queue or rejections) to know whether it has actually run out"
    correct: true
  - text: "The pool has failed; 100% utilization always means the resource is down"
    correct: false
  - text: "Nothing more is needed; utilization at 100% is the complete picture of an overloaded pool"
    correct: false
  - text: "You need the error ratio from RED, which is the only way to see pool trouble"
    correct: false
explain: "Utilization is just 'fraction busy', and a resource pinned at 100% while keeping up is a resource being used well, not a problem. The signal that distinguishes 'busy' from 'overwhelmed' is saturation -- the work that could not be served immediately and had to queue or be turned away. Saturation is the signal people forget because it sits flat at zero when things are fine, and it is the one that moves before the failures reach the caller, which is why USE puts it next to utilization."
```

```quiz
id: ru-leading-lagging
question: "Why is USE's saturation called a leading indicator while RED's errors are a lagging one?"
options:
  - text: "The wait queue behind a resource grows before requests start being rejected, so saturation moves minutes before the errors reach the caller and RED's error line twitches"
    correct: true
  - text: "Saturation is measured more frequently than errors, so it is simply sampled sooner"
    correct: false
  - text: "Errors are predicted from saturation by a model, so they always arrive later in the pipeline"
    correct: false
  - text: "There is no real difference; both move at the same moment and the names are a convention"
    correct: false
explain: "By the time RED's error ratio moves, users are already seeing failures -- the error is the event they feel, so it lags. Saturation is the backlog building up inside the resource: the pool's wait queue lengthens, or it starts turning work away, while the caller still mostly succeeds. That backlog is visible before it overflows into user-facing errors, so a saturation alert buys you lead time a pure error alert cannot. That lead time is the entire argument for instrumenting resources with USE on top of services with RED."
```

```quiz
id: ru-counter-rate
question: "You scrape http_requests_total once and get 48210. Why can you compute the error ratio but not the request rate from that single reading?"
options:
  - text: "A counter is a running total; the ratio is total-over-total at one instant, but a rate is change-over-time, which needs two readings and the interval between them"
    correct: true
  - text: "The counter is reset on every scrape, so a single reading is always zero"
    correct: false
  - text: "Rate is stored in a separate gauge the scrape did not read"
    correct: false
  - text: "You can compute both; the rate is just the counter value divided by the uptime"
    correct: false
explain: "A counter only ever increases, so one reading is a cumulative total. The error ratio is two totals from the same instant divided by each other, so one scrape suffices. A rate -- requests per second -- is how fast the counter is climbing, which you cannot know from a single value: you need this reading, a previous reading, and the seconds between them. That is precisely what rate() does over a counter in Prometheus, and why the raw /metrics endpoint gives you instruments, not rates."
```

## Prove the invariant

The exact counts depend on timing, so grade the relationship, not the numbers. Two invariants hold on
any machine for this service. First, every request that was *served* (not rejected) recorded a
duration, so `http_request_duration_seconds_count` equals the 200s plus the 500s -- the histogram and
the status counters agree on how many requests got through. Second, the pool's saturation and the
service's 503 errors are the same events: `pool_rejected_total` equals `http_requests_total{status="503"}`.
Capture the numbers and assert the two equalities.

```task
id: ru-two-views-of-overload
title: "RED and USE on one service, and the invariant that ties them"
goal: |
  The setup compiles and starts the instrumented server on `127.0.0.1:8080` with a pool capacity of
  12 and no failures, waits for it to answer, and truncates `/tmp/evidence.jsonl`.

  Drive the service into saturation and errors, then prove RED and USE are consistent:

  1. Turn on a failure rate with `curl -s http://127.0.0.1:8080/control/fail/30`.
  2. Drive at least 3000 requests at concurrency 40 (well above the pool capacity of 12) so some are
     rejected: `seq 1 3000 | xargs -P 40 -I{} curl -s -o /dev/null http://127.0.0.1:8080/`.
  3. Scrape `/metrics` once into a file.
  4. From that scrape, read the four counters and capture them with
     `cap red2xx n=<200s>`, `cap red5xx n=<500s>`, `cap red503 n=<503s>`,
     `cap durcount n=<histogram _count>`, and `cap usereject n=<pool_rejected_total>`.
  5. Compute two booleans and record them with
     `cap verdict served_match=<true|false> overload_match=<true|false>`:
     - `served_match` is true when the histogram `_count` equals the 200 counter plus the 500 counter.
     - `overload_match` is true when `pool_rejected_total` equals the 503 counter.

  Both are true on any machine: served requests all recorded a duration, and the pool's rejections are
  exactly the service's 503s.
folder: /home/learner/lab/obs/task
setup: |
  mkdir -p /home/learner/lab/obs/task
  cd /home/learner/lab/obs/task
  cat > metrics-server.rs <<'EOF'
  use std::io::{Read, Write};
  use std::net::{TcpListener, TcpStream};
  use std::sync::atomic::{AtomicI64, AtomicU64, Ordering};
  use std::time::{Instant, SystemTime, UNIX_EPOCH};
  use std::{thread, time::Duration};
  static REQ_200: AtomicU64 = AtomicU64::new(0);
  static REQ_500: AtomicU64 = AtomicU64::new(0);
  static REQ_503: AtomicU64 = AtomicU64::new(0);
  static REJECTED: AtomicU64 = AtomicU64::new(0);
  static INFLIGHT: AtomicI64 = AtomicI64::new(0);
  static SUM_US: AtomicU64 = AtomicU64::new(0);
  static COUNT: AtomicU64 = AtomicU64::new(0);
  static FAIL_PCT: AtomicU64 = AtomicU64::new(0);
  static SEED: AtomicU64 = AtomicU64::new(0);
  const BUCKET_US: [u64; 9] = [5_000, 10_000, 25_000, 50_000, 100_000, 250_000, 500_000, 1_000_000, u64::MAX];
  const BUCKET_LE: [&str; 9] = ["0.005", "0.01", "0.025", "0.05", "0.1", "0.25", "0.5", "1", "+Inf"];
  static BUCKETS: [AtomicU64; 9] = [
      AtomicU64::new(0), AtomicU64::new(0), AtomicU64::new(0),
      AtomicU64::new(0), AtomicU64::new(0), AtomicU64::new(0),
      AtomicU64::new(0), AtomicU64::new(0), AtomicU64::new(0),
  ];
  fn now_us() -> u64 { SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_micros() as u64 }
  fn rnd() -> u64 {
      let s = SEED.fetch_add(1, Ordering::Relaxed);
      let mut x = s.wrapping_mul(2654435761).wrapping_add(now_us()) | 1;
      x ^= x << 13; x ^= x >> 7; x ^= x << 17; x
  }
  fn write_resp(s: &mut TcpStream, code: u16, ctype: &str, body: &str) {
      let reason = match code { 200 => "OK", 500 => "Internal Server Error", 503 => "Service Unavailable", _ => "OK" };
      let head = format!("HTTP/1.1 {} {}\r\nContent-Type: {}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", code, reason, ctype, body.len());
      let _ = s.write_all(head.as_bytes());
      let _ = s.write_all(body.as_bytes());
  }
  fn render_metrics(cap: i64) -> String {
      let mut o = String::new();
      o.push_str("# HELP http_requests_total Total HTTP requests by status.\n# TYPE http_requests_total counter\n");
      o.push_str(&format!("http_requests_total{{status=\"200\"}} {}\n", REQ_200.load(Ordering::Relaxed)));
      o.push_str(&format!("http_requests_total{{status=\"500\"}} {}\n", REQ_500.load(Ordering::Relaxed)));
      o.push_str(&format!("http_requests_total{{status=\"503\"}} {}\n", REQ_503.load(Ordering::Relaxed)));
      o.push_str("# HELP http_request_duration_seconds Request duration in seconds.\n# TYPE http_request_duration_seconds histogram\n");
      for i in 0..9 {
          o.push_str(&format!("http_request_duration_seconds_bucket{{le=\"{}\"}} {}\n", BUCKET_LE[i], BUCKETS[i].load(Ordering::Relaxed)));
      }
      o.push_str(&format!("http_request_duration_seconds_sum {}\n", SUM_US.load(Ordering::Relaxed) as f64 / 1e6));
      o.push_str(&format!("http_request_duration_seconds_count {}\n", COUNT.load(Ordering::Relaxed)));
      o.push_str("# HELP inflight_requests In-flight requests (pool utilization numerator).\n# TYPE inflight_requests gauge\n");
      o.push_str(&format!("inflight_requests {}\n", INFLIGHT.load(Ordering::Relaxed).max(0)));
      o.push_str("# HELP pool_capacity Worker pool capacity.\n# TYPE pool_capacity gauge\n");
      o.push_str(&format!("pool_capacity {}\n", cap));
      o.push_str("# HELP pool_rejected_total Requests rejected because the pool was saturated.\n# TYPE pool_rejected_total counter\n");
      o.push_str(&format!("pool_rejected_total {}\n", REJECTED.load(Ordering::Relaxed)));
      o
  }
  fn handle(s: &mut TcpStream, cap: i64) {
      let mut buf = [0u8; 1024];
      let n = s.read(&mut buf).unwrap_or(0);
      let req = String::from_utf8_lossy(&buf[..n]);
      let path = req.split_whitespace().nth(1).unwrap_or("/");
      if path.starts_with("/metrics") { write_resp(s, 200, "text/plain; version=0.0.4", &render_metrics(cap)); return; }
      if let Some(rest) = path.strip_prefix("/control/fail/") {
          let v: u64 = rest.trim_end_matches('/').parse().unwrap_or(0);
          FAIL_PCT.store(v.min(100), Ordering::Relaxed);
          write_resp(s, 200, "text/plain", &format!("fail_pct={}\n", v.min(100))); return;
      }
      let cur = INFLIGHT.fetch_add(1, Ordering::Relaxed) + 1;
      if cur > cap {
          INFLIGHT.fetch_sub(1, Ordering::Relaxed);
          REJECTED.fetch_add(1, Ordering::Relaxed);
          REQ_503.fetch_add(1, Ordering::Relaxed);
          write_resp(s, 503, "text/plain", "overloaded\n"); return;
      }
      let start = Instant::now();
      let r = rnd();
      let slow = (r % 100) < 5;
      thread::sleep(Duration::from_millis(if slow { 150 } else { 5 }));
      let dur_us = start.elapsed().as_micros() as u64;
      for i in 0..9 { if dur_us <= BUCKET_US[i] { BUCKETS[i].fetch_add(1, Ordering::Relaxed); } }
      SUM_US.fetch_add(dur_us, Ordering::Relaxed);
      COUNT.fetch_add(1, Ordering::Relaxed);
      let fail = ((r >> 8) % 100) < FAIL_PCT.load(Ordering::Relaxed);
      if fail { REQ_500.fetch_add(1, Ordering::Relaxed); write_resp(s, 500, "text/plain", "error\n"); }
      else { REQ_200.fetch_add(1, Ordering::Relaxed); write_resp(s, 200, "text/plain", "ok\n"); }
      INFLIGHT.fetch_sub(1, Ordering::Relaxed);
  }
  fn main() {
      let addr = std::env::args().nth(1).unwrap_or_else(|| "0.0.0.0:8080".to_string());
      let fail0: u64 = std::env::args().nth(2).and_then(|s| s.parse().ok()).unwrap_or(0);
      let cap: i64 = std::env::args().nth(3).and_then(|s| s.parse().ok()).unwrap_or(50);
      FAIL_PCT.store(fail0.min(100), Ordering::Relaxed);
      let listener = TcpListener::bind(&addr).expect("bind");
      for stream in listener.incoming() {
          let mut s = match stream { Ok(s) => s, Err(_) => continue };
          thread::spawn(move || handle(&mut s, cap));
      }
  }
  EOF
  rustc -O metrics-server.rs -o metrics-server
  pkill -x metrics-server 2>/dev/null || true
  : > /tmp/evidence.jsonl
  ./metrics-server 0.0.0.0:8080 0 12 >/dev/null 2>&1 &
  wait-for curl -sf -o /dev/null http://127.0.0.1:8080/ --timeout 20
hints:
  - "Set the failure rate first: curl -s http://127.0.0.1:8080/control/fail/30 ; then drive the load."
  - "Scrape once into a file: curl -s http://127.0.0.1:8080/metrics > m.txt, and read every field out of that one file so the numbers are consistent."
  - "Pull a labelled counter with awk: awk -F' ' '/^http_requests_total\\{status=\"503\"\\}/ {print $2}' m.txt."
  - "Compare integers in awk and cap the words: served=$(awk -v a=$c -v b=$ok -v c5=$e5 'BEGIN{print (a==ok+e5)?\"true\":\"false\"}') -- build the booleans then cap verdict."
checks:
  - name: "the RED status counters were captured"
    run: assert-evidence red2xx >/dev/null 2>&1 && assert-evidence red5xx >/dev/null 2>&1 && assert-evidence red503 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the USE rejection counter was captured"
    run: assert-evidence usereject >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "served requests all recorded a duration (histogram count == 200s + 500s)"
    run: assert-evidence verdict --where served_match=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the pool's saturation is the service's 503 errors (same events)"
    run: assert-evidence verdict --where overload_match=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/obs/task
  curl -s http://127.0.0.1:8080/control/fail/30 >/dev/null
  seq 1 3000 | xargs -P 40 -I{} curl -s -o /dev/null http://127.0.0.1:8080/
  curl -s http://127.0.0.1:8080/metrics > m.txt
  ok=$(awk '/^http_requests_total\{status="200"\}/ {print $2}' m.txt)
  e5=$(awk '/^http_requests_total\{status="500"\}/ {print $2}' m.txt)
  e3=$(awk '/^http_requests_total\{status="503"\}/ {print $2}' m.txt)
  dc=$(awk '/^http_request_duration_seconds_count/ {print $2}' m.txt)
  rej=$(awk '/^pool_rejected_total/ {print $2}' m.txt)
  cap red2xx n="$ok" >/dev/null 2>&1
  cap red5xx n="$e5" >/dev/null 2>&1
  cap red503 n="$e3" >/dev/null 2>&1
  cap durcount n="$dc" >/dev/null 2>&1
  cap usereject n="$rej" >/dev/null 2>&1
  served=$(awk -v d="$dc" -v a="$ok" -v b="$e5" 'BEGIN{print (d==a+b)?"true":"false"}')
  overload=$(awk -v r="$rej" -v e="$e3" 'BEGIN{print (r==e)?"true":"false"}')
  cap verdict served_match="$served" overload_match="$overload" >/dev/null 2>&1
```

## Cleaning up

```console runnable
$ pkill -x metrics-server 2>/dev/null; true
[1]+  Terminated                 ./metrics-server 0.0.0.0:8080 0 16
```

## What to carry away

Two checklists, applied the same way to everything, keep a system legible. RED -- Rate, Errors,
Duration -- describes a request-driven service from the caller's seat, and is the three numbers that
define whether the service does its job. USE -- Utilization, Saturation, Errors -- describes a finite
resource from the inside, and earns its place beside RED because of saturation: the backlog building
inside a resource that moves before the errors reach the user, the leading indicator RED cannot give.
Together they map onto the four golden signals -- latency, traffic, errors, saturation -- and they
divide the work cleanly: RED on every service tells you *where* a problem is in the call graph, USE on
the resources behind that service tells you *why*. You instrumented one service with both and saw the
join between them directly: a pool's saturation and a service's errors are the same overload counted
from two sides. The next lesson stops reading these by hand and hands the job to Prometheus, which
scrapes the counter and finally turns it into a rate.

```mistakes
- mistake: "Filling a dashboard with every metric you can collect instead of a fixed checklist"
  fix: "A hundred graphs means nobody can tell at a glance whether the system is healthy. Apply the same short checklist to everything: RED (Rate, Errors, Duration) on every service, USE (Utilization, Saturation, Errors) on every resource. Uniformity is the point -- an engineer who has never seen the service still knows which three panels to read."
- mistake: "Watching utilization and calling it done"
  fix: "Utilization tells you a resource is busy, not that it has run out; a pool at 100% that is keeping up is fine. The signal that separates 'busy' from 'overwhelmed' is saturation -- the queue depth or the rejections -- and it is the one people omit because it sits at zero when things are well. Saturation is also the leading indicator, so dropping it means you lose your early warning."
- mistake: "Pointing RED at a resource or USE at a service"
  fix: "RED is for things that serve requests, read from the caller's side; USE is for finite resources, read from the inside. A CPU has no 'error ratio of requests' and an HTTP endpoint has no 'saturation of its hardware' in the same sense. Match the method to the thing: services get RED, resources get USE, and a full system gets both stacked."
- mistake: "Trying to read a request rate from a single scrape of a counter"
  fix: "A counter is a running total and only ever climbs; one reading gives you a ratio (total over total) but never a rate (change over time). A rate needs two readings and the interval between them, which is what rate() computes in Prometheus. From raw /metrics you get instruments; the rate comes from the time dimension the scraper adds."
- mistake: "Averaging the duration instead of keeping a distribution"
  fix: "A mean latency hides the tail where users actually hurt -- a p99 of two seconds vanishes into a mean of 40 ms. Record duration as a histogram and read p50, p99, p999 from the buckets. The histogram costs a fixed, tiny amount of memory and is the only way to recover the percentiles that matter."
```
