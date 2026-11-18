---
id: instrumenting-with-prometheus
title: "Instrumenting with Prometheus"
summary: "The previous lesson read instruments by hand off a /metrics endpoint; a counter by itself cannot tell you a rate. Prometheus closes that gap. It is a pull-based system: it scrapes your /metrics on an interval, timestamps each reading, and stores the series, so the time dimension that a counter is missing becomes something you can query. This lesson runs a real Prometheus against the instrumented service from the last lesson, reads the exposition format it scrapes, and writes the PromQL that turns raw instruments into the RED and USE signals -- rate() over a counter, histogram_quantile() over the duration buckets, a gauge divided by a gauge for utilization. It ends by asserting the two things that must be true for any of this to mean anything: Prometheus is actually scraping the target, and the counters are climbing."
minutes: 36
objectives:
  - "Explain Prometheus's pull model and why scraping on a timestamped interval is what turns a counter into a rate"
  - "Write a scrape config that targets a service and confirm the target is up"
  - "Read the exposition format and tell counter, gauge and histogram apart by their lines"
  - "Query RED with rate() and histogram_quantile(), and USE with a gauge ratio, over the scraped series"
  - "Assert the invariant that the target is being scraped and its counters are increasing, not a point value"
sources:
  - title: "Site Reliability Engineering -- Monitoring Distributed Systems"
    url: https://sre.google/sre-book/monitoring-distributed-systems/
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Operability and monitoring"
    url: https://dataintensive.net/
resources:
  - title: "Prometheus: querying basics (PromQL)"
    url: https://prometheus.io/docs/prometheus/latest/querying/basics/
    kind: reference
    note: "rate(), histogram_quantile(), aggregation operators -- the functions this lesson uses to read RED and USE."
  - title: "Prometheus: metric types and exposition format"
    url: https://prometheus.io/docs/instrumenting/exposition_formats/
    kind: reference
    note: "The text format a /metrics endpoint serves and that Prometheus scrapes."
  - title: "Prometheus HTTP API"
    url: https://prometheus.io/docs/prometheus/latest/querying/api/
    kind: reference
    note: "The /api/v1/query endpoint behind every dashboard and every promtool query."
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

A counter only climbs, and the last lesson ran straight into the wall that puts up: from a single
reading of `http_requests_total` you can compute an error *ratio*, but never a *rate*, because a rate
is how fast the number is changing and one reading has no time in it. You could script a loop that
reads the counter, sleeps, reads it again and subtracts -- and if you did, you would be reinventing
Prometheus badly. Prometheus is that loop done properly: it scrapes your `/metrics` endpoint on a
fixed interval, stamps every reading with the time it took it, and keeps the series, so the difference
between any two points -- the rate -- is a query away. This lesson wires a real Prometheus to the
service you instrumented and writes the queries that read RED and USE off it.

## Pull, not push

The first thing to understand about Prometheus is the direction of the arrow. Many monitoring systems
are *push*: the application sends its metrics out to a collector. Prometheus is **pull**: the
application does nothing but expose a `/metrics` page, and Prometheus reaches in and scrapes it on a
schedule it controls. That choice has consequences you feel immediately.

- **The scrape itself is a health check.** If Prometheus cannot scrape a target, it records `up == 0`
  for it -- so "is the service even reachable" is answered by the same mechanism that collects the
  metrics, for free.
- **The target is dumb and stateless.** Your service holds counters in memory and renders a text page;
  it does not know Prometheus exists, does not buffer, does not retry, does not care if nobody is
  scraping. That is why the last lesson's server could be read with plain `curl`.
- **Prometheus owns the clock.** Because *it* decides when to scrape and stamps the reading, every
  series has a consistent, regular time axis, which is exactly what `rate()` needs. A pushing client
  with a drifting clock cannot give you that.

```mermaid
sequenceDiagram
  participant P as Prometheus
  participant S as Service /metrics
  loop every scrape_interval
    P->>S: GET /metrics
    S-->>P: counter values (a text page)
    Note over P: stamp with scrape time,<br/>append to the series
  end
  Note over P: rate = (v2 - v1) / (t2 - t1)<br/>the time axis is Prometheus's own
```

## Point Prometheus at the service

Rebuild and start the instrumented server from the last lesson (the same `metrics-server.rs`, pool
capacity 20), then write a one-target scrape config. A short `scrape_interval` of two seconds gives
quick feedback in the lab; in production fifteen seconds is typical.

```sh runnable
mkdir -p ~/lab/prom && cd ~/lab/prom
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
cat > prometheus.yml <<'EOF'
global:
  scrape_interval: 2s
  evaluation_interval: 2s
scrape_configs:
  - job_name: app
    static_configs:
      - targets: ['host.docker.internal:8080']
EOF
```

Start the server on all interfaces so a container can reach it, and wait for it:

```console runnable
$ cd ~/lab/prom
$ pkill -x metrics-server 2>/dev/null; true
$ ./metrics-server 0.0.0.0:8080 10 20 &
[1] 25754
$ wait-for curl -sf -o /dev/null http://127.0.0.1:8080/ --timeout 20
```

Run Prometheus in a container. `--add-host=host.docker.internal:host-gateway` is what lets the
container reach the server running on the node's host at port 8080; the config scrapes exactly that
name.

```console runnable
$ docker rm -f prom 2>/dev/null; true
$ docker run -d --name prom \
    --add-host=host.docker.internal:host-gateway \
    -p 9090:9090 \
    -v ~/lab/prom/prometheus.yml:/etc/prometheus/prometheus.yml \
    prom/prometheus:v2.53.4
31992a3ee183cd132bc80a46854aad1ed59be7152505d3633c3cf27ee125d0e6
$ wait-for curl -sf -o /dev/null http://localhost:9090/-/ready --timeout 40
```

## Confirm the scrape before you trust a graph

The very first query is never a business metric. It is `up`: a series Prometheus writes for every
target, `1` when the last scrape succeeded and `0` when it failed. Before you read a single RED or USE
number, confirm Prometheus can actually see the target, because a green `up` is the difference between
"the error rate is zero" and "we have no idea what the error rate is." Wait for the first successful
scrape:

```console runnable
$ wait-for "docker exec prom promtool query instant http://localhost:9090 up | grep -q '=> 1'" --timeout 40
```

Two ways to ask Prometheus a question. The raw HTTP API returns JSON and is what every dashboard uses
under the hood:

```console runnable
$ curl -s 'http://localhost:9090/api/v1/query?query=up' 
{"status":"success","data":{"resultType":"vector","result":[{"metric":{"__name__":"up","instance":"host.docker.internal:8080","job":"app"},"value":[1794682857.956,"1"]}]}}
```

And `promtool`, which ships inside the Prometheus image, prints a clean one-line answer that is easy
to read and to script:

```console runnable
$ docker exec prom promtool query instant http://localhost:9090 'up'
up{instance="host.docker.internal:8080", job="app"} => 1 @[1794682858.208]
```

## The exposition format, line by line

What Prometheus scrapes is the text page you already read by hand. Now name its parts, because the
query language treats each shape differently. Scrape it once:

```console runnable
$ curl -s http://127.0.0.1:8080/metrics
# HELP http_requests_total Total HTTP requests by status.
# TYPE http_requests_total counter
http_requests_total{status="200"} 1
http_requests_total{status="500"} 1
http_requests_total{status="503"} 0
# HELP http_request_duration_seconds Request duration in seconds.
# TYPE http_request_duration_seconds histogram
http_request_duration_seconds_bucket{le="0.005"} 0
http_request_duration_seconds_bucket{le="0.01"} 2
http_request_duration_seconds_bucket{le="0.025"} 2
http_request_duration_seconds_bucket{le="0.05"} 2
http_request_duration_seconds_bucket{le="0.1"} 2
http_request_duration_seconds_bucket{le="0.25"} 2
http_request_duration_seconds_bucket{le="0.5"} 2
http_request_duration_seconds_bucket{le="1"} 2
http_request_duration_seconds_bucket{le="+Inf"} 2
http_request_duration_seconds_sum 0.010454
http_request_duration_seconds_count 2
# HELP inflight_requests In-flight requests (pool utilization numerator).
# TYPE inflight_requests gauge
inflight_requests 0
# HELP pool_capacity Worker pool capacity.
# TYPE pool_capacity gauge
pool_capacity 20
# HELP pool_rejected_total Requests rejected because the pool was saturated.
# TYPE pool_rejected_total counter
pool_rejected_total 0
```

- `http_requests_total{status="200"} ...` is a **counter**: monotonic, resets only on restart, and the
  `{status="..."}` is a *label* that splits one metric into a series per value. You never read a
  counter's absolute value; you read its `rate()`.
- `inflight_requests ...` and `pool_capacity ...` are **gauges**: a number that goes up and down,
  read as-is at the instant of the scrape.
- `http_request_duration_seconds_bucket{le="..."} ...`, with its `_sum` and `_count`, is a
  **histogram**: cumulative bucket counts (each `le` is "at most this many seconds"), a running total
  of observed seconds, and a count of observations. You read percentiles off it with a function built
  for exactly this shape.

## RED in PromQL

Drive some load so the counters move, then read the three RED signals. Each query is run as an instant
query through `promtool`.

```console runnable
$ seq 1 4000 | xargs -P 20 -I{} curl -s -o /dev/null http://127.0.0.1:8080/
```

**Rate** -- requests per second across all statuses -- is `rate()` over the counter, summed over the
status label. `rate()` takes a range (`[1m]`), fits the per-second slope across the samples in that
window, and handles counter resets for you. This is the number a single scrape could not give:

```console runnable
$ docker exec prom promtool query instant http://localhost:9090 'sum(rate(http_requests_total[1m]))'
{} => 69.02148333333332 @[1794682869.838]
```

**Errors** -- the error ratio -- is the rate of 5xx over the rate of everything:

```console runnable
$ docker exec prom promtool query instant http://localhost:9090 'sum(rate(http_requests_total{status=~"5.."}[1m])) / sum(rate(http_requests_total[1m]))'
{} => 0.10016382644971912 @[1794682870.048]
```

**Duration** -- the p99 -- is `histogram_quantile()` over the per-`le` bucket rates. You must take the
`rate()` of the buckets first (so the quantile reflects recent traffic, not all history), sum by `le`,
then ask for the quantile:

```console runnable
$ docker exec prom promtool query instant http://localhost:9090 'histogram_quantile(0.99, sum(rate(http_request_duration_seconds_bucket[1m])) by (le))'
{} => 0.22029076457729996 @[1794682870.237]
```

## USE in PromQL

The resource signals come straight off the gauges and the rejection counter. **Utilization** is a
gauge over a gauge:

```console runnable
$ docker exec prom promtool query instant http://localhost:9090 'inflight_requests / pool_capacity'
{instance="host.docker.internal:8080", job="app"} => 0.15 @[1794682870.443]
```

**Saturation** is the `rate()` of the rejection counter -- rejections per second, which is non-zero
only while the pool is actually overwhelmed:

```console runnable
$ docker exec prom promtool query instant http://localhost:9090 'rate(pool_rejected_total[1m])'
{instance="host.docker.internal:8080", job="app"} => 0 @[1794682870.635]
```

That is the whole method, now live: RED and USE are not special metrics, they are a handful of PromQL
expressions over the counters, gauges and histogram your service already exposes.

```mermaid
flowchart LR
  subgraph raw["scraped series"]
    C["http_requests_total<br/>(counter)"]
    H["..._duration_seconds_bucket<br/>(histogram)"]
    G["inflight_requests, pool_capacity<br/>(gauges)"]
    J["pool_rejected_total<br/>(counter)"]
  end
  C -->|rate, sum| RATE["Rate + Errors"]
  H -->|histogram_quantile| DUR["Duration p99"]
  G -->|ratio| UTIL["Utilization"]
  J -->|rate| SATU["Saturation"]
```

```quiz
id: ip-pull
question: "Prometheus pulls metrics by scraping a /metrics endpoint rather than having services push them. What does the pull model give you that matters most here?"
options:
  - text: "A built-in reachability check (up == 0 when a scrape fails) and a consistent, Prometheus-owned time axis, which is exactly what rate() needs to turn a counter into a rate"
    correct: true
  - text: "Lower network traffic, because pulling is always cheaper than pushing"
    correct: false
  - text: "The ability to collect metrics from services that are offline"
    correct: false
  - text: "Automatic encryption of all metric data in transit"
    correct: false
explain: "Because Prometheus initiates the scrape, the same act that collects the metrics also tells you whether the target was reachable -- that is the up series, 1 or 0 per target, for free. And because Prometheus stamps each reading with its own clock on a fixed interval, every series has a regular time axis, so the slope between two points -- the rate -- is well defined. A pushing client with its own drifting clock cannot guarantee that regularity, which is why the pull model and rate() fit together."
```

```quiz
id: ip-up-first
question: "Before reading the error rate off a new target, why check the up series first?"
options:
  - text: "If Prometheus cannot scrape the target, up is 0 and the error rate reads as zero not because things are healthy but because no data is arriving -- a silent blind spot"
    correct: true
  - text: "up resets the counters, so it must run before any other query"
    correct: false
  - text: "The error rate query fails to parse unless up has been queried first"
    correct: false
  - text: "up is the only query that works before the first scrape completes"
    correct: false
explain: "A failed scrape does not make the dashboards red; it makes them empty, which looks exactly like 'zero errors' if you are not careful. up is the series that distinguishes 'the service is healthy' from 'we are blind to the service', and it is the first thing any dashboard or alert should assert. 'Is the error rate zero' is only a meaningful question once up is 1."
```

```quiz
id: ip-rate-counter
question: "Why do you wrap http_requests_total in rate(...[1m]) instead of querying the counter directly?"
options:
  - text: "The counter is a monotonic running total; rate() computes its per-second slope over the window and corrects for restarts, giving the requests-per-second a raw counter value cannot"
    correct: true
  - text: "rate() converts the counter into a gauge so it can be graphed"
    correct: false
  - text: "Querying a counter directly is forbidden in PromQL"
    correct: false
  - text: "rate() makes the query run faster by reading fewer samples"
    correct: false
explain: "A counter's absolute value is almost never interesting -- 48210 requests since the process started tells you nothing about now. rate() takes the samples in the range window, fits the per-second rate of increase, and transparently handles the counter dropping to zero on a restart. That per-second number is the Rate in RED. The same reasoning is why you rate() the histogram buckets before taking a quantile: you want the distribution of recent traffic, not of all time."
```

```quiz
id: ip-histogram-quantile
question: "To read the p99 latency you write histogram_quantile(0.99, sum(rate(..._bucket[1m])) by (le)). Why the rate() and the by (le) inside?"
options:
  - text: "rate() turns the cumulative bucket counters into recent per-second bucket rates, and by (le) keeps the bucket boundaries as the dimension the quantile is computed across"
    correct: true
  - text: "They are cosmetic; histogram_quantile(0.99, ..._bucket) alone gives the same answer"
    correct: false
  - text: "rate() is needed only for counters, and buckets are gauges, so it is a mistake here"
    correct: false
  - text: "by (le) sorts the output alphabetically for display"
    correct: false
explain: "The _bucket series are counters, so you rate() them to get the recent arrival rate into each bucket rather than the all-time totals -- otherwise the quantile reflects the whole history of the process. histogram_quantile needs the per-bucket values keyed by their le boundary to interpolate the percentile, so you aggregate with by (le), which preserves the le label and sums away everything else (like per-instance labels when you have many servers). Drop either piece and you get a wrong or empty answer."
```

## Prove the invariant

Grade that the pipeline works, not a specific number. The specific rate depends on how fast the lab
machine ran the load, but two invariants hold on any machine: the target is being scraped (`up` for
the job is 1), and under load the request rate Prometheus computes is greater than zero (the counter
is climbing, so `rate()` is positive). Capture both verdicts from Prometheus and assert them.

```task
id: ip-scrape-and-rate
title: "Prometheus scrapes the service and computes a positive rate"
goal: |
  The setup compiles and starts the instrumented server on `0.0.0.0:8080` (10% failures, pool
  capacity 20), writes `prometheus.yml` scraping `host.docker.internal:8080` every 2s, runs Prometheus
  in a container named `prom` on port 9090, waits for Prometheus to be ready, and truncates
  `/tmp/evidence.jsonl`.

  Confirm the pipeline end to end:

  1. Wait until Prometheus reports the target up: the query `up` returns a series with value 1. Capture
     it with `cap scrape up=1` once it is true.
  2. Drive at least 4000 requests at concurrency 20 through `http://127.0.0.1:8080/`.
  3. Wait until the request rate Prometheus computes is greater than zero -- query
     `sum(rate(http_requests_total[1m]))` and read its value. When it exceeds 0, capture it with
     `cap reqrate positive=1`.

  Query Prometheus with `docker exec prom promtool query instant http://localhost:9090 '<promql>'`; the
  value is the second-to-last field of its output line.
hints:
  - "Wait for the scrape: wait-for \"docker exec prom promtool query instant http://localhost:9090 up | grep -q '=> 1'\" --timeout 40, then cap scrape up=1."
  - "A promtool line looks like '{} => 7.5 @[...]'; read the value with awk '{print $(NF-1)}'."
  - "Wait for a positive rate after driving load: wait-for \"docker exec prom promtool query instant http://localhost:9090 'sum(rate(http_requests_total[1m]))' | awk '{exit !($(NF-1)+0 > 0)}'\" --timeout 40, then cap reqrate positive=1."
  - "Give rate() at least two scrapes to work with -- that is why you wait rather than query once immediately after the load."
checks:
  - name: "Prometheus reported the target as up"
    run: assert-evidence scrape --where up=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "Prometheus computed a positive request rate under load"
    run: assert-evidence reqrate --where positive=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the target is still up at the end (scrape is live, not a one-off)"
    run: docker exec prom promtool query instant http://localhost:9090 'up' | grep -q '=> 1' && echo PASS
    expect: "PASS"
    within: 20
setup: |
  mkdir -p /home/learner/lab/prom/task
  cd /home/learner/lab/prom/task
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
  cat > prometheus.yml <<'EOF'
  global:
    scrape_interval: 2s
    evaluation_interval: 2s
  scrape_configs:
    - job_name: app
      static_configs:
        - targets: ['host.docker.internal:8080']
  EOF
  pkill -x metrics-server 2>/dev/null || true
  docker rm -f prom >/dev/null 2>&1 || true
  : > /tmp/evidence.jsonl
  ./metrics-server 0.0.0.0:8080 10 20 >/dev/null 2>&1 &
  wait-for curl -sf -o /dev/null http://127.0.0.1:8080/ --timeout 20
  docker run -d --name prom --add-host=host.docker.internal:host-gateway -p 9090:9090 \
    -v /home/learner/lab/prom/task/prometheus.yml:/etc/prometheus/prometheus.yml \
    prom/prometheus:v2.53.4 >/dev/null
  wait-for curl -sf -o /dev/null http://localhost:9090/-/ready --timeout 40
solution: |
  cd /home/learner/lab/prom/task
  wait-for "docker exec prom promtool query instant http://localhost:9090 up | grep -q '=> 1'" --timeout 40
  cap scrape up=1 >/dev/null 2>&1
  seq 1 4000 | xargs -P 20 -I{} curl -s -o /dev/null http://127.0.0.1:8080/
  wait-for "docker exec prom promtool query instant http://localhost:9090 'sum(rate(http_requests_total[1m]))' | awk '{exit !(\$(NF-1)+0 > 0)}'" --timeout 40
  cap reqrate positive=1 >/dev/null 2>&1
```

## Cleaning up

```console runnable
$ docker rm -f prom 2>/dev/null; true
prom
$ pkill -x metrics-server 2>/dev/null; true
[1]+  Terminated                 ./metrics-server 0.0.0.0:8080 10 20
```

## What to carry away

Prometheus is the loop you would otherwise write by hand, done right: it pulls your `/metrics` on a
fixed interval, owns the clock that stamps each reading, and keeps the series, so the time dimension a
counter is missing becomes a query. The pull model throws in a reachability check for free -- the `up`
series, which you check before trusting any other number, because a failed scrape reads as zero, not
as red. The exposition format carries three shapes, and PromQL reads each its own way: `rate()` turns
a counter into the Rate and, over the 5xx split, the Errors; `histogram_quantile()` turns the duration
buckets into the p99; a gauge ratio gives Utilization and `rate()` of the rejection counter gives
Saturation. RED and USE are not special metrics -- they are a handful of expressions over instruments
your service already exposes. The last lesson of the module takes these expressions and builds the one
thing a tired on-call engineer actually needs at 3am: a dashboard that answers "is it healthy" in a
single glance.

```mistakes
- mistake: "Reading a dashboard without checking the up series, so a dead scrape looks like perfect health"
  fix: "A failed scrape does not turn graphs red; it empties them, which is indistinguishable from 'zero errors, zero traffic' at a glance. Assert up == 1 for the job first -- it is the series the pull model gives you for free -- and only then read the error rate. 'The error rate is zero' and 'we are blind to this target' must never look the same."
- mistake: "Querying a counter's raw value and treating it as a rate"
  fix: "http_requests_total is a monotonic total since process start; its absolute value says nothing about current load and drops to zero on restart. Wrap it in rate(...[window]) to get requests per second, which fits the slope over the window and corrects for resets. The same applies to histogram buckets: rate() them before histogram_quantile so the percentile reflects recent traffic."
- mistake: "Taking histogram_quantile over raw _bucket counts instead of their rate, aggregated by le"
  fix: "The _bucket series are counters, so the quantile over their raw totals describes the whole life of the process, not now. Write histogram_quantile(0.99, sum(rate(..._bucket[1m])) by (le)): rate() for recency, sum by (le) to preserve the bucket boundaries while collapsing instance labels. Drop the by (le) and the function has no dimension to interpolate across and returns nothing useful."
- mistake: "Setting a very short scrape_interval everywhere to make graphs feel live"
  fix: "A 2s interval is fine for a lab but multiplies storage and scrape load in production, where 15s is the usual default. The interval also bounds rate()'s shortest sensible window -- a [1m] rate needs several scrapes inside the minute. Choose the interval for the resolution you need and the cost you can pay, not for how snappy the demo feels."
- mistake: "Asserting a specific rate value in a check"
  fix: "The requests-per-second depends on how fast the machine ran the load that second, so a check expecting '> 200 rps' is flaky by construction. Assert the invariant instead: the target is up, and under load the computed rate is greater than zero. Grade that the pipeline works, never the number it happened to produce."
```
