---
id: dashboards-that-matter
title: "Dashboards that matter"
summary: "A dashboard is not a pile of graphs; it is an answer to a question, and the question on-call asks at 3am is always the same one -- is it healthy, and if not, where. This lesson builds a dashboard that answers exactly that, as a script that queries Prometheus for the RED signals and collapses them into a single verdict you can read in one glance. You watch the verdict flip from HEALTHY to DEGRADED the instant the error rate crosses the line, which is the whole job of the top panel. Then it draws the line between signal and noise: why the first screen is three aggregate numbers and not forty per-instance graphs, why you alert on the symptom the user feels and not on every cause, and where a real tool like Grafana fits the same logic."
minutes: 32
objectives:
  - "State the question a dashboard exists to answer and design its top panel to answer it at a glance"
  - "Build a health view over Prometheus that reduces the RED signals to a single HEALTHY/DEGRADED verdict"
  - "Watch the verdict flip as the error rate crosses a threshold, and grade that flip rather than a value"
  - "Separate signal from noise: aggregate over per-instance, symptom over cause, and the few numbers that belong on the first screen"
  - "Say where the same logic lives in a production tool such as Grafana, and what a panel is really encoding"
sources:
  - title: "Site Reliability Engineering -- Monitoring Distributed Systems (symptoms over causes)"
    url: https://sre.google/sre-book/monitoring-distributed-systems/
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Operability: making life easy for operations"
    url: https://dataintensive.net/
resources:
  - title: "The RED Method: how to instrument your services (Tom Wilkie)"
    url: https://grafana.com/blog/2018/08/02/the-red-method-how-to-instrument-your-services/
    kind: article
    note: "The three-panels-per-service dashboard pattern this lesson's verdict is built from."
  - title: "Grafana: dashboard best practices"
    url: https://grafana.com/docs/grafana/latest/dashboards/build-dashboards/best-practices/
    kind: guide
    note: "Where the health logic you script here lives as panels, thresholds and rows in the real tool."
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

Open a mature team's monitoring and you often find the same sad artefact: a dashboard with forty
graphs, every one of them technically true, and no way to tell in under a minute whether the system is
actually okay. It grew that way honestly -- each graph was added the day someone needed it to debug one
incident -- but the sum is a wall, and a wall does not answer a question. The on-call engineer woken at
3am has exactly one question at first: **is it healthy, and if not, roughly where.** A dashboard that
cannot answer that in one glance has failed at its only important job, however rich it is once you know
where to look.

So design the dashboard around the question, not around the metrics you happen to have. The top of the
screen is the answer: a tiny number of signals that say healthy or not. Everything else -- the forty
graphs -- is the *next* layer, the detail you drill into once the top has told you something is wrong.
This lesson builds that top panel for the service you instrumented, proves it flips the moment the
service goes bad, and then draws the rules that keep the first screen honest.

## The dashboard is one question

The RED signals are already the answer in miniature. For a request-driven service, "is it healthy"
decomposes into three sub-questions you now know how to query:

- Is it failing requests? -- the **error ratio**.
- Is it slow? -- the **p99 duration**.
- Is it even getting traffic? -- the **rate**, which is also how you tell "zero errors because healthy"
  from "zero errors because dead".

A good top panel shows those three and, above them, a single derived verdict: healthy when the error
ratio and the tail are both under their thresholds, degraded otherwise. That verdict is the thing a
tired human reads first; the three numbers are there to say *why* the moment it goes red.

Build it as a script that queries Prometheus and prints the verdict. A script is a legitimate dashboard
-- it is the exact logic a Grafana panel encodes, with the rendering stripped away so you can see the
thinking. Rebuild the service and Prometheus from the previous lesson, then write the health view.

```sh runnable
mkdir -p ~/lab/dash && cd ~/lab/dash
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
cat > health.sh <<'EOF'
#!/bin/sh
# A one-glance health view: query the RED signals and reduce them to one verdict.
PROM=${1:-http://localhost:9090}
q() { docker exec prom promtool query instant "$PROM" "$1" 2>/dev/null | awk 'NF{v=$(NF-1)} END{print v}'; }
rps=$(q 'sum(rate(http_requests_total[1m]))')
err=$(q 'sum(rate(http_requests_total{status=~"5.."}[1m])) / sum(rate(http_requests_total[1m]))')
p99=$(q 'histogram_quantile(0.99, sum(rate(http_request_duration_seconds_bucket[1m])) by (le))')
awk -v r="${rps:-0}" -v e="${err:-0}" -v p="${p99:-0}" 'BEGIN{
  rr=r+0; ee=e+0; pp=p+0;
  bad = (ee >= 0.05) || (pp >= 0.5);
  printf "verdict=%s  rps=%.1f  error_ratio=%.3f  p99_s=%.3f\n", (bad?"DEGRADED":"HEALTHY"), rr, ee, pp;
}'
EOF
chmod +x health.sh
```

Start the service healthy (no injected failures, pool capacity 20) and bring up Prometheus:

```console runnable
$ cd ~/lab/dash
$ pkill -x metrics-server 2>/dev/null; true
$ ./metrics-server 0.0.0.0:8080 0 20 &
[1] 89892
$ wait-for curl -sf -o /dev/null http://127.0.0.1:8080/ --timeout 20
$ docker rm -f prom 2>/dev/null; true
$ docker run -d --name prom --add-host=host.docker.internal:host-gateway -p 9090:9090 \
    -v ~/lab/dash/prometheus.yml:/etc/prometheus/prometheus.yml prom/prometheus:v2.53.4
0e7424657ff541b6f42515390e8123b32878fda54dffd0e5dc950d448c9348be
$ wait-for "docker exec prom promtool query instant http://localhost:9090 up | grep -q '=> 1'" --timeout 40
```

## Watch the verdict say HEALTHY

Drive clean traffic, wait for Prometheus to have a couple of scrapes to rate over, and read the
dashboard:

```console runnable
$ seq 1 4000 | xargs -P 20 -I{} curl -s -o /dev/null http://127.0.0.1:8080/
$ wait-for "docker exec prom promtool query instant http://localhost:9090 'sum(rate(http_requests_total[1m]))' | awk '{exit !(\$(NF-1)+0 > 0)}'" --timeout 40
$ sh health.sh
verdict=HEALTHY  rps=66.8  error_ratio=0.000  p99_s=0.218
```

One line, read in a glance: a verdict and the three numbers behind it. The error ratio is zero, the
p99 is well under the half-second line, so the verdict is HEALTHY. That is the entire top panel.

## Watch it flip to DEGRADED

Now break the service the way production breaks -- not by crashing, but by starting to fail a large
share of requests while still answering. Turn the failure rate up to 60%, drive load, and wait until
Prometheus's error ratio has actually crossed the 5% threshold before reading the dashboard (you are
waiting for the signal to reflect reality, not sleeping and hoping):

```console runnable
$ curl -s http://127.0.0.1:8080/control/fail/60
fail_pct=60
$ seq 1 8000 | xargs -P 20 -I{} curl -s -o /dev/null http://127.0.0.1:8080/
$ wait-for "docker exec prom promtool query instant http://localhost:9090 'sum(rate(http_requests_total{status=~\"5..\"}[1m])) / sum(rate(http_requests_total[1m]))' | awk '{exit !(\$(NF-1)+0 >= 0.05)}'" --timeout 60
$ sh health.sh
verdict=DEGRADED  rps=204.0  error_ratio=0.403  p99_s=0.219
```

Same script, same thresholds, and now it reads DEGRADED with an error ratio well above the line. The
dashboard did its one job: it changed its answer the moment the service's answer to its users changed.
Nobody had to know which of forty graphs to stare at.

```mermaid
stateDiagram-v2
  [*] --> HEALTHY
  HEALTHY --> DEGRADED: error_ratio >= 5%\nor p99 >= 0.5s
  DEGRADED --> HEALTHY: both back under threshold
  note right of HEALTHY
    top panel: one verdict
    + rate, errors, p99
  end note
```

## Signal and noise

The reason the panel works is restraint, and restraint is a set of rules you apply against the natural
pull toward more graphs.

**Aggregate first, per-instance second.** The top panel sums across every instance of the service,
because "is the service healthy" is a question about the service, not about `pod-7`. Forty per-instance
latency lines on the first screen is forty questions nobody asked; one aggregated p99 with a threshold
is the answer. The per-instance breakdown is a drill-down for *after* the verdict goes red and you want
to know whether it is one bad node or all of them.

**Alert on the symptom, not the cause.** The SRE rule of thumb: page a human for the thing the *user*
feels -- high error ratio, slow p99 -- not for every internal cause that might lead there. A spike in
CPU or a pool at 90% utilization is a cause; it may or may not hurt anyone. If you page on every cause
you drown in alerts that did not matter and the real one gets lost. Causes belong on the dashboard as
drill-down (this is where USE's utilization and saturation live), symptoms belong on the pager. The
next module turns this instinct into the formal machinery of SLOs and error budgets.

**Every panel earns its place or leaves.** A graph that nobody has looked at during an incident in six
months is noise with a legend. The discipline is to keep the first screen to the handful of signals
that answer the question and move everything else behind a click.

```mermaid
flowchart TB
  subgraph screen1["First screen: the answer"]
    V["VERDICT: healthy / degraded"]
    RED3["aggregate rate, error ratio, p99"]
  end
  subgraph drill["Drill-down: the why (after it goes red)"]
    PI["per-instance breakdown"]
    USE["USE: utilization, saturation per resource"]
    DEP["dependency latencies"]
  end
  V --> RED3
  RED3 -->|something is red| drill
```

Where does Grafana come in? Exactly here. Everything `health.sh` does, a Grafana dashboard does with
rendering: the PromQL expressions become panel queries, the `>= 0.05` and `>= 0.5` become panel
thresholds that turn a stat panel red, the verdict becomes a stat or state-timeline panel, and the
drill-down graphs sit in a collapsed row below. The thinking is identical; the tool adds colour,
history and a shared URL. Building it as a script first means you understand what every panel is really
asserting, instead of dragging boxes until something looks busy.

```quiz
id: dm-one-question
question: "What is the primary job of the top of a service dashboard?"
options:
  - text: "Answer 'is it healthy, and if not roughly where' in a single glance, with a small number of aggregate signals and a derived verdict"
    correct: true
  - text: "Show every metric the service exposes, so nothing is ever missing when you need it"
    correct: false
  - text: "Display per-instance graphs for all pods so you can see each one's behaviour"
    correct: false
  - text: "Render the raw /metrics text so you can read the exact counter values"
    correct: false
explain: "The on-call engineer's first question is binary and urgent: healthy or not, and roughly where. A top panel that answers it is a tiny number of aggregate signals -- the RED three -- reduced to a verdict, readable without hunting. Everything else (per-instance lines, raw counters, every exposed metric) is the next layer, the drill-down you reach for once the top has told you something is wrong. A dashboard that shows everything answers nothing, because the answer is buried among the forty graphs that were each added for one old incident."
```

```quiz
id: dm-aggregate
question: "Why does the health panel sum the error rate across all instances instead of drawing one line per instance?"
options:
  - text: "'Is the service healthy' is a question about the service as a whole; the aggregate answers it in one number, and the per-instance breakdown is a drill-down for after you know something is wrong"
    correct: true
  - text: "Per-instance data is inaccurate, so it must always be summed before display"
    correct: false
  - text: "Summing uses less storage in Prometheus than keeping per-instance series"
    correct: false
  - text: "Instances are identical, so the per-instance lines would all be the same"
    correct: false
explain: "The first-screen question is about the service, and forty per-instance lines is forty questions nobody asked yet -- noise that hides the one number you came for. One aggregated error ratio with a threshold is the answer. The per-instance view absolutely matters, but later: once the verdict is red, you drill in to ask whether it is one bad node or the whole fleet. Signal on the first screen, detail a click away -- that ordering is what keeps the panel legible under stress."
```

```quiz
id: dm-symptom
question: "The SRE guidance is to alert (page a human) on symptoms, not causes. A pool sitting at 92% utilization -- page on it or not?"
options:
  - text: "Not directly: utilization is a cause that may or may not hurt users, so it belongs on the dashboard as drill-down; page on the symptom (rising error ratio or p99) that means users are actually affected"
    correct: true
  - text: "Yes, page immediately: any resource above 90% is an emergency by definition"
    correct: false
  - text: "Yes, page, because utilization is the only leading indicator available"
    correct: false
  - text: "Never show utilization anywhere; it is pure noise"
    correct: false
explain: "High utilization is a cause, and a resource at 92% that is keeping up is hurting no one -- paging on it trains the on-call to ignore the pager. Page on what the user feels: the error ratio and the tail latency, the symptoms. Causes like utilization and saturation are invaluable as drill-down to explain a symptom once it fires, which is exactly where USE lives on the dashboard. (Saturation, the leading signal, can justify a gentler warning, not a page.) The next module formalises this as alerting on SLO burn rather than on raw thresholds."
```

```quiz
id: dm-grafana
question: "You built the health view as a shell script. What does moving it to Grafana actually change?"
options:
  - text: "Only the rendering: the PromQL becomes panel queries, the numeric thresholds become panel colour thresholds, and the drill-down becomes a collapsed row -- the logic being asserted is identical"
    correct: true
  - text: "Grafana computes the metrics itself, so Prometheus is no longer needed"
    correct: false
  - text: "Grafana makes the verdict more accurate by using a better algorithm"
    correct: false
  - text: "Nothing meaningful; a script and a Grafana dashboard are unrelated"
    correct: false
explain: "A Grafana dashboard is the same queries and the same thresholds with colour, history and a shareable URL added. The error-ratio expression becomes a panel query; the >= 0.05 becomes a threshold that turns a stat panel red; the verdict becomes a stat or state panel; the per-instance and USE graphs sit in a collapsed drill-down row. Building it as a script first forces you to decide what each panel asserts, which is the part that makes a dashboard answer a question instead of just being busy. Prometheus still stores and computes everything; Grafana only reads and draws."
```

## Prove the flip

The dashboard's job is to change its answer when the service's health changes, so that is the invariant
to grade -- not a specific error ratio. The exact numbers depend on timing, but on any machine the same
`health.sh`, with the same thresholds, reports HEALTHY while the service is clean and DEGRADED once the
error rate has crossed the line. Capture the verdict in each regime and assert both.

```task
id: dm-verdict-flips
title: "A health dashboard that flips when the service goes bad"
goal: |
  The setup compiles and starts the instrumented server on `0.0.0.0:8080` (clean, pool capacity 20),
  runs Prometheus in a container `prom` scraping it every 2s, writes the `health.sh` dashboard script
  from the walkthrough into `/home/learner/lab/dash/task`, waits for the first successful scrape, and
  truncates `/tmp/evidence.jsonl`.

  Show the dashboard answering correctly in both states:

  1. While the service is clean, drive at least 4000 requests at concurrency 20, wait until the request
     rate Prometheus computes is greater than zero, run `sh health.sh`, read the verdict word, and
     capture it with `cap health phase=healthy verdict=<HEALTHY|DEGRADED>`.
  2. Turn the failure rate up with `curl -s http://127.0.0.1:8080/control/fail/60`, drive at least 8000
     requests, wait until Prometheus's error ratio is at least 0.05, run `sh health.sh` again, and
     capture the verdict with `cap health phase=degraded verdict=<HEALTHY|DEGRADED>`.

  The verdict word is the value after `verdict=` in the one line `health.sh` prints.
hints:
  - "Read the verdict out of the line: v=$(sh health.sh | sed -n 's/^verdict=\\([A-Z]*\\).*/\\1/p')."
  - "Wait for a positive rate before the healthy read: wait-for \"docker exec prom promtool query instant http://localhost:9090 'sum(rate(http_requests_total[1m]))' | awk '{exit !(\\$(NF-1)+0 > 0)}'\" --timeout 40."
  - "Wait for the error ratio to cross the line before the degraded read: the same wait-for over 'sum(rate(http_requests_total{status=~\"5..\"}[1m])) / sum(rate(http_requests_total[1m]))' with the test '>= 0.05', timeout 60."
  - "Drive the degraded phase with more requests (8000+) so the 60% failures dominate the one-minute rate window and push the ratio past the threshold."
checks:
  - name: "the dashboard reported HEALTHY while the service was clean"
    run: assert-evidence health --where phase=healthy >/dev/null 2>&1 && assert-evidence health --where verdict=HEALTHY >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the dashboard reported DEGRADED once the error rate crossed the threshold"
    run: assert-evidence health --where phase=degraded >/dev/null 2>&1 && assert-evidence health --where verdict=DEGRADED >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "exactly one healthy and one degraded verdict were captured (the flip, not a flap)"
    run: assert-evidence health --where verdict=HEALTHY --count 1 >/dev/null 2>&1 && assert-evidence health --where verdict=DEGRADED --count 1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
setup: |
  mkdir -p /home/learner/lab/dash/task
  cd /home/learner/lab/dash/task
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
  cat > health.sh <<'EOF'
  #!/bin/sh
  PROM=${1:-http://localhost:9090}
  q() { docker exec prom promtool query instant "$PROM" "$1" 2>/dev/null | awk 'NF{v=$(NF-1)} END{print v}'; }
  rps=$(q 'sum(rate(http_requests_total[1m]))')
  err=$(q 'sum(rate(http_requests_total{status=~"5.."}[1m])) / sum(rate(http_requests_total[1m]))')
  p99=$(q 'histogram_quantile(0.99, sum(rate(http_request_duration_seconds_bucket[1m])) by (le))')
  awk -v r="${rps:-0}" -v e="${err:-0}" -v p="${p99:-0}" 'BEGIN{
    rr=r+0; ee=e+0; pp=p+0;
    bad = (ee >= 0.05) || (pp >= 0.5);
    printf "verdict=%s  rps=%.1f  error_ratio=%.3f  p99_s=%.3f\n", (bad?"DEGRADED":"HEALTHY"), rr, ee, pp;
  }'
  EOF
  chmod +x health.sh
  pkill -x metrics-server 2>/dev/null || true
  docker rm -f prom >/dev/null 2>&1 || true
  : > /tmp/evidence.jsonl
  ./metrics-server 0.0.0.0:8080 0 20 >/dev/null 2>&1 &
  wait-for curl -sf -o /dev/null http://127.0.0.1:8080/ --timeout 20
  docker run -d --name prom --add-host=host.docker.internal:host-gateway -p 9090:9090 \
    -v /home/learner/lab/dash/task/prometheus.yml:/etc/prometheus/prometheus.yml \
    prom/prometheus:v2.53.4 >/dev/null
  wait-for "docker exec prom promtool query instant http://localhost:9090 up | grep -q '=> 1'" --timeout 40
solution: |
  cd /home/learner/lab/dash/task
  seq 1 4000 | xargs -P 20 -I{} curl -s -o /dev/null http://127.0.0.1:8080/
  wait-for "docker exec prom promtool query instant http://localhost:9090 'sum(rate(http_requests_total[1m]))' | awk '{exit !(\$(NF-1)+0 > 0)}'" --timeout 40
  vh=$(sh health.sh | sed -n 's/^verdict=\([A-Z]*\).*/\1/p')
  cap health phase=healthy verdict="$vh" >/dev/null 2>&1
  curl -s http://127.0.0.1:8080/control/fail/60 >/dev/null
  seq 1 8000 | xargs -P 20 -I{} curl -s -o /dev/null http://127.0.0.1:8080/
  wait-for "docker exec prom promtool query instant http://localhost:9090 'sum(rate(http_requests_total{status=~\"5..\"}[1m])) / sum(rate(http_requests_total[1m]))' | awk '{exit !(\$(NF-1)+0 >= 0.05)}'" --timeout 60
  vd=$(sh health.sh | sed -n 's/^verdict=\([A-Z]*\).*/\1/p')
  cap health phase=degraded verdict="$vd" >/dev/null 2>&1
```

## Cleaning up

```console runnable
$ docker rm -f prom 2>/dev/null; true
prom
$ pkill -x metrics-server 2>/dev/null; true
[1]+  Terminated                 ./metrics-server 0.0.0.0:8080 0 20
```

## What to carry away

A dashboard is an answer to a question, and the question is always the same: is it healthy, and if not,
where. Build the top panel to answer it -- the RED signals reduced to a single verdict you read in a
glance -- and you saw it do its whole job, flipping from HEALTHY to DEGRADED the instant the service
began failing its users, with no graph-hunting required. The restraint that makes it work is a few
rules held against the pull toward more: aggregate before per-instance, symptom before cause, and every
panel earns the first screen or moves behind a click. The same logic drawn in Grafana is the same
queries and the same thresholds with colour and history added. You have now instrumented RED and USE,
scraped them with Prometheus, queried them, and built the one view that turns them into a decision --
which is the whole of this module, and the foundation the next one builds on when it replaces a
hand-picked threshold with an SLO and an error budget.

```mistakes
- mistake: "Building the dashboard around the metrics you have instead of the question you need answered"
  fix: "Metrics-first gives you a wall of true-but-useless graphs that answer no single question. Start from the question on-call asks -- healthy or not, and where -- and make the top panel answer exactly that with a few aggregate signals and a verdict. Everything else is drill-down behind a click. The question drives the layout, not the other way round."
- mistake: "Putting per-instance graphs on the first screen"
  fix: "Forty per-instance latency lines is forty questions nobody asked and the one number you came for is lost among them. The first-screen question is about the service, so aggregate: one summed error ratio, one p99 across instances, with thresholds. Keep the per-instance breakdown as a drill-down for after the verdict goes red and you need to know if it is one node or all of them."
- mistake: "Paging on causes -- CPU, utilization, queue depth -- instead of on user-facing symptoms"
  fix: "A resource at 92% that is keeping up hurts nobody; paging on it trains on-call to ignore the pager, and the real alert drowns. Page on the symptom the user feels -- error ratio, tail latency -- and keep causes as drill-down to explain a symptom once it fires. Saturation, being a leading signal, can justify a softer warning, but the page is for what users actually experience."
- mistake: "Reading the verdict the instant you inject a fault, before the rate window reflects it"
  fix: "rate() over a one-minute window blends in the healthy traffic from before the fault, so the ratio crosses the threshold only after enough bad traffic accumulates. Drive enough degraded load and wait-for the error ratio to actually reach the threshold before reading the dashboard -- otherwise you are racing the signal and the verdict flaps. Wait for the state to be real, never sleep and assume."
- mistake: "Treating a Grafana dashboard as fundamentally different from the query logic underneath"
  fix: "A Grafana panel is a PromQL query plus a threshold plus a way to draw it. If you cannot write the expression and state the threshold that makes it red, dragging panels only produces something busy. Decide what each panel asserts -- as you did in the script -- and Grafana becomes rendering over logic you already understand, with history and a shareable URL thrown in."
```
