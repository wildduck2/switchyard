---
id: queries-and-alerts
title: "Queries and alerts"
summary: "The store from the last lesson holds samples; by itself it pages nobody. This lesson adds the two stages that make it a monitoring system: a query that turns raw counter samples into an error ratio over a time window, and an alerter that evaluates a burn-rate rule against that query on a schedule and fires when the rate of error-budget spend crosses a line. You wire a service emitting request and error counters into the store, confirm the alert stays quiet under a healthy 1% error rate, then plant a regression -- a jump to a 40% error rate -- and prove on captured evidence that the alerter was silent before and fired after. That is the whole system, built and shown to work, not drawn."
minutes: 36
objectives:
  - "Query raw counter samples into a rate and an error ratio over a trailing time window"
  - "Explain burn rate as error ratio over error budget, and why it beats a raw error-count threshold"
  - "Build an alerter that evaluates a burn-rate rule on a schedule and exposes its firing state"
  - "Run a healthy baseline and confirm the alert stays quiet when the budget is spent at rate 1"
  - "Plant a regression and prove on captured evidence the alert was silent before and fired after"
sources:
  - title: "System Design Interview, vol 2 -- Design a Metrics Monitoring and Alerting System"
    url: https://bytebytego.com/
  - title: "The Site Reliability Workbook -- Alerting on SLOs"
    url: https://sre.google/workbook/alerting-on-slos/
resources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Operability and monitoring"
    url: https://dataintensive.net/
    kind: reference
  - title: "Prometheus: alerting rules"
    url: https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/
    kind: reference
    note: "How a production system expresses the rule this lab's alerter hard-codes: a PromQL expression evaluated on an interval."
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

The store you built last lesson is a careful pile of samples that pages no one. A monitoring system
earns its name in the last two stages: a **query** that reads raw samples into a number a human cares
about -- a rate, a percentile, an error ratio -- and an **alert** that watches that number and fires
when it crosses a line. This lesson adds both, and then does the only thing that proves an alert
works: breaks the system on purpose and watches the alert catch it.

The subject under test is a web service emitting two counters into the store -- one sample per
request, one per error -- the same `requests_total` and `errors_total` shape you met in the
observability part. The question the alert must answer is not "how many errors" but "are we burning
our error budget fast enough to care," and getting from the first question to the second is the whole
reason queries and alerts are separate stages.

```mermaid
flowchart LR
  SVC["service<br/>emits request + error samples"] --> ING["/ingest"]
  ING --> ST["store<br/>(per-series files)"]
  ST --> Q["query: ratio over window<br/>sum(errors)/sum(requests)"]
  Q --> AL["alerter<br/>burn = ratio / budget"]
  AL -->|burn > threshold| FIRE["firing"]
  AL -->|burn <= threshold| OK["ok"]
```

## From counter samples to a rate

A counter sample on its own says nothing about now -- it is just a `1` that landed at some instant.
The number that matters is how many landed **recently**, so every metrics query starts by choosing a
**trailing window** and summing (or rating) the samples inside it. Sum the `requests_total` samples
over the last ten seconds and divide by ten and you have requests per second; that is the Rate in
RED, and it is exactly the thing a single sample could never give you because a rate needs two points
in time. The store already scans a window efficiently -- that was the point of the time-ordered
layout -- so the query stage is a thin thing built on top of the scan: sum the values in `[now-W,
now]`.

The error signal is a ratio of two such sums. Over the same window, `sum(errors_total) /
sum(requests_total)` is the fraction of requests that failed -- the Errors in RED. A ratio, not a
count, because ten errors out of ten requests is an outage and ten errors out of ten million is a
Tuesday; the raw count cannot tell those apart and the ratio can.

## Burn rate: the right line to draw

You could alert when the error ratio crosses some fixed number -- say, fire at 5% errors. People do,
and it is a bad line, because it has no idea how much failure you have *promised* to tolerate. The
line that knows that is **burn rate**, and it comes straight from the SLO.

Say your SLO is 99% success. Then your **error budget** is 1% -- you have promised that no more than
one request in a hundred fails over the SLO window. Burn rate is the error ratio divided by that
budget:

```
burn_rate = observed_error_ratio / error_budget
```

A burn rate of **1** means you are spending the budget exactly as fast as it refills -- a 1% error
ratio against a 1% budget -- which is sustainable forever and should page no one. A burn rate of
**2** spends it twice as fast; left alone, you exhaust a window's budget in half the window. The SRE
workbook's fast-burn alert fires at a burn rate of **14.4**, the rate that would consume a 30-day
budget's worth in about two days -- fast enough that a human needs to know now. The beauty of the
line is that it is the *same* line for every service: it is always "burn rate above 14.4," whether
the service does ten requests a second or a million, because the budget scales with the traffic. That
is why burn rate beats both a raw error count (blind to volume) and a raw error ratio (blind to the
promise).

```mermaid
stateDiagram-v2
  [*] --> OK
  OK --> Firing: burn_rate > 14.4
  Firing --> OK: burn_rate <= 14.4
  note right of OK
    healthy: 1% errors vs 1% budget
    burn_rate = 1.0, budget spent sustainably
  end note
  note right of Firing
    regression: 40% errors vs 1% budget
    burn_rate = 40, budget gone in hours
  end note
```

## Build the query and the alerter

The store grows three things. A `/sum` endpoint sums one series over a trailing window. A `/ratio`
endpoint divides two such sums -- the error-ratio query. And a background **alerter** thread that,
once a second, runs the ratio query for the configured error and request series, divides by the
budget to get a burn rate, compares it to the threshold, and records a firing verdict both in memory
(served at `/alerts`) and appended to an `alerts.log`. The rule is hard-coded here; a production
system reads it from a config file as a PromQL expression and an interval, which is the only
difference that matters. Build the extended store:

```sh runnable
mkdir -p ~/lab/mon && cd ~/lab/mon
cat > tsdb.rs <<'EOF'
use std::collections::HashMap;
use std::fs::{self, OpenOptions};
use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

static INGESTED: AtomicU64 = AtomicU64::new(0);

fn now_ms() -> i64 { SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_millis() as i64 }
fn tsd(dir: &str, s: &str) -> String { format!("{}/{}.tsd", dir, s) }

fn append(dir: &str, s: &str, recs: &[(i64, f64)]) {
    let mut buf = Vec::with_capacity(recs.len() * 16);
    for &(t, v) in recs { buf.extend_from_slice(&t.to_le_bytes()); buf.extend_from_slice(&v.to_le_bytes()); }
    if let Ok(mut f) = OpenOptions::new().create(true).append(true).open(tsd(dir, s)) { let _ = f.write_all(&buf); }
}
fn scan(dir: &str, s: &str, from: i64, to: i64) -> Vec<(i64, f64)> {
    let mut out = Vec::new();
    if let Ok(b) = fs::read(tsd(dir, s)) {
        let mut i = 0;
        while i + 16 <= b.len() {
            let mut a = [0u8; 8]; a.copy_from_slice(&b[i..i + 8]);
            let mut c = [0u8; 8]; c.copy_from_slice(&b[i + 8..i + 16]);
            let t = i64::from_le_bytes(a); let v = f64::from_le_bytes(c);
            if t >= from && t <= to { out.push((t, v)); }
            i += 16;
        }
    }
    out
}
// Sum the values of one series over the trailing window (seconds).
fn sumw(dir: &str, s: &str, win_s: i64) -> f64 {
    let to = now_ms(); let from = to - win_s * 1000;
    scan(dir, s, from, to).iter().map(|x| x.1).sum()
}

fn param(q: &str, k: &str) -> Option<String> {
    for kv in q.split('&') { let mut it = kv.splitn(2, '='); if it.next() == Some(k) { return it.next().map(|v| v.to_string()); } }
    None
}
fn iparam(q: &str, k: &str, d: i64) -> i64 { param(q, k).and_then(|x| x.parse().ok()).unwrap_or(d) }

fn read_req(s: &mut TcpStream) -> (String, String) {
    let mut data = Vec::new(); let mut tmp = [0u8; 16384];
    loop {
        match s.read(&mut tmp) {
            Ok(0) => break,
            Ok(n) => {
                data.extend_from_slice(&tmp[..n]);
                let mut hdr_end = None;
                if data.len() >= 4 { for i in 0..=data.len() - 4 { if &data[i..i + 4] == b"\r\n\r\n" { hdr_end = Some(i); break; } } }
                if let Some(p) = hdr_end {
                    let head = String::from_utf8_lossy(&data[..p]).to_string();
                    let cl = head.lines().filter_map(|l| { let lo = l.to_ascii_lowercase(); lo.strip_prefix("content-length:").map(|v| v.trim().parse::<usize>().unwrap_or(0)) }).next().unwrap_or(0);
                    let bs = p + 4;
                    while data.len() < bs + cl { match s.read(&mut tmp) { Ok(0) => break, Ok(n) => data.extend_from_slice(&tmp[..n]), Err(_) => break } }
                    let reqline = head.lines().next().unwrap_or("").to_string();
                    let end = (bs + cl).min(data.len());
                    return (reqline, String::from_utf8_lossy(&data[bs..end]).to_string());
                }
            }
            Err(_) => break,
        }
    }
    (String::new(), String::new())
}
fn reply(s: &mut TcpStream, body: &str) {
    let h = format!("HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", body.len());
    let _ = s.write_all(h.as_bytes()); let _ = s.write_all(body.as_bytes());
}

struct Cfg { num: String, den: String, window_s: i64, budget: f64, threshold: f64, eval_ms: u64 }

// The alerter: once per eval interval, run the ratio query, divide by budget to get a burn rate,
// and record a firing verdict. den > 0 guards against firing on an empty window.
fn alerter(dir: Arc<String>, c: Cfg, st: Arc<Mutex<(f64, bool)>>) {
    let logp = format!("{}/alerts.log", dir);
    loop {
        thread::sleep(Duration::from_millis(c.eval_ms));
        let den = sumw(&dir, &c.den, c.window_s);
        let num = sumw(&dir, &c.num, c.window_s);
        let ratio = if den > 0.0 { num / den } else { 0.0 };
        let burn = if c.budget > 0.0 { ratio / c.budget } else { 0.0 };
        let firing = den > 0.0 && burn > c.threshold;
        *st.lock().unwrap() = (burn, firing);
        if let Ok(mut f) = OpenOptions::new().create(true).append(true).open(&logp) {
            let _ = writeln!(f, "{{\"ts\":{},\"burn_rate\":{:.3},\"firing\":{}}}", now_ms(), burn, if firing { 1 } else { 0 });
        }
    }
}

fn serve(addr: &str, dir: &str) {
    fs::create_dir_all(dir).ok();
    let dir = Arc::new(dir.to_string());
    let lock = Arc::new(Mutex::new(()));
    let st = Arc::new(Mutex::new((0.0f64, false)));
    let env = |k: &str, d: &str| std::env::var(k).unwrap_or_else(|_| d.to_string());
    let cfg = Cfg {
        num: env("NUM", "api_errors_total"),
        den: env("DEN", "api_requests_total"),
        window_s: env("WINDOW_S", "10").parse().unwrap_or(10),
        budget: env("BUDGET", "0.01").parse().unwrap_or(0.01),
        threshold: env("THRESHOLD", "14.4").parse().unwrap_or(14.4),
        eval_ms: env("EVAL_MS", "1000").parse().unwrap_or(1000),
    };
    { let d = dir.clone(); let s2 = st.clone(); thread::spawn(move || alerter(d, cfg, s2)); }
    let l = TcpListener::bind(addr).expect("bind");
    for inc in l.incoming() {
        let mut s = match inc { Ok(s) => s, Err(_) => continue };
        let dir = dir.clone(); let lock = lock.clone(); let st = st.clone();
        thread::spawn(move || {
            let (reqline, body) = read_req(&mut s);
            let mut p = reqline.split_whitespace(); let _m = p.next(); let target = p.next().unwrap_or("/");
            let (route, q) = match target.split_once('?') { Some(x) => x, None => (target, "") };
            match route {
                "/ingest" => {
                    let ts = now_ms(); let mut by: HashMap<String, Vec<(i64, f64)>> = HashMap::new(); let mut cnt = 0u64;
                    for line in body.lines() { let mut it = line.split_whitespace(); if let (Some(se), Some(va)) = (it.next(), it.next()) { if let Ok(v) = va.parse::<f64>() { by.entry(se.to_string()).or_default().push((ts, v)); cnt += 1; } } }
                    { let _g = lock.lock().unwrap(); for (se, r) in &by { append(&dir, se, r); } }
                    INGESTED.fetch_add(cnt, Ordering::Relaxed); reply(&mut s, "ok\n");
                }
                "/stats" => reply(&mut s, &format!("ingested {}\n", INGESTED.load(Ordering::Relaxed))),
                "/count" => { let se = param(q, "series").unwrap_or_default(); reply(&mut s, &format!("{}\n", scan(&dir, &se, iparam(q, "from", i64::MIN), iparam(q, "to", i64::MAX)).len())); }
                "/query" => { let se = param(q, "series").unwrap_or_default(); let mut o = String::new(); for (t, v) in scan(&dir, &se, iparam(q, "from", i64::MIN), iparam(q, "to", i64::MAX)) { o.push_str(&format!("{} {}\n", t, v)); } reply(&mut s, &o); }
                "/sum" => { let se = param(q, "series").unwrap_or_default(); reply(&mut s, &format!("{:.3}\n", sumw(&dir, &se, iparam(q, "window", 10)))); }
                "/ratio" => { let nu = sumw(&dir, &param(q, "num").unwrap_or_default(), iparam(q, "window", 10)); let de = sumw(&dir, &param(q, "den").unwrap_or_default(), iparam(q, "window", 10)); reply(&mut s, &format!("{:.4}\n", if de > 0.0 { nu / de } else { 0.0 })); }
                "/alerts" => { let (b, f) = *st.lock().unwrap(); reply(&mut s, &format!("burn_rate={:.3} firing={}\n", b, if f { 1 } else { 0 })); }
                _ => reply(&mut s, "\n"),
            }
        });
    }
}

fn post(hp: &str, pq: &str, body: &str) {
    if let Ok(mut s) = TcpStream::connect(hp) { let req = format!("POST {} HTTP/1.1\r\nHost: x\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}", pq, body.len(), body); let _ = s.write_all(req.as_bytes()); let mut sink = Vec::new(); let _ = s.read_to_end(&mut sink); }
}

// A service under test: emits `req` once per request and `err` for errpct% of them.
fn load(hp: &str, total: u64, conc: u64, errpct: u64, req: &str, err: &str) {
    let per = total / conc; let start = Instant::now(); let mut hs = Vec::new();
    for _ in 0..conc {
        let hp = hp.to_string(); let req = req.to_string(); let err = err.to_string();
        hs.push(thread::spawn(move || {
            let mut body = String::new(); let mut inb = 0u64;
            for i in 0..per {
                body.push_str(&req); body.push_str(" 1\n");
                if (i % 100) < errpct { body.push_str(&err); body.push_str(" 1\n"); }
                inb += 1;
                if inb >= 500 { post(&hp, "/ingest", &body); body.clear(); inb = 0; }
            }
            if !body.is_empty() { post(&hp, "/ingest", &body); }
        }));
    }
    for h in hs { h.join().ok(); }
    let secs = start.elapsed().as_secs_f64(); let n = per * conc;
    println!("sent {} requests ({}% errors) in {:.3}s = {:.0}/s", n, errpct, secs, n as f64 / secs);
}

fn main() {
    let a: Vec<String> = std::env::args().collect();
    match a.get(1).map(|s| s.as_str()) {
        Some("serve") => serve(a.get(2).map(|s| s.as_str()).unwrap_or("0.0.0.0:9100"), a.get(3).map(|s| s.as_str()).unwrap_or("data")),
        Some("load") => load(
            a.get(2).map(|s| s.as_str()).unwrap_or("127.0.0.1:9100"),
            a.get(3).and_then(|s| s.parse().ok()).unwrap_or(10000),
            a.get(4).and_then(|s| s.parse().ok()).unwrap_or(8),
            a.get(5).and_then(|s| s.parse().ok()).unwrap_or(0),
            a.get(6).map(|s| s.as_str()).unwrap_or("api_requests_total"),
            a.get(7).map(|s| s.as_str()).unwrap_or("api_errors_total"),
        ),
        _ => eprintln!("usage: tsdb serve ADDR DIR | tsdb load HOST:PORT TOTAL CONC ERRPCT REQ ERR"),
    }
}
EOF
rustc -O tsdb.rs -o tsdb
```

Start it on a fresh directory. The SLO is 99% (budget 1%), the window is ten seconds, the alerter
evaluates every second, and fast-burn fires at 14.4 -- all the defaults, so no environment is needed:

```console runnable
$ cd ~/lab/mon
$ rm -rf data && mkdir data
$ pkill -x tsdb 2>/dev/null; true
$ ./tsdb serve 0.0.0.0:9100 ~/lab/mon/data &
[1] 64174
$ wait-for "curl -sf -o /dev/null http://127.0.0.1:9100/stats" --timeout 20
```

## Healthy: the alert stays quiet

Run the service at a healthy 1% error rate -- eight thousand requests, eighty of them errors:

```console runnable
$ ./tsdb load 127.0.0.1:9100 8000 8 1 api_requests_total api_errors_total
sent 8000 requests (1% errors) in 0.004s = 2176895/s
```

Query the error ratio the alerter is about to read. One percent, give or take the window's edges:

```console runnable
$ curl -s "http://127.0.0.1:9100/ratio?num=api_errors_total&den=api_requests_total&window=10"
0.0100
```

Now read the alerter's verdict. A 1% ratio against a 1% budget is a burn rate of about 1.0, which is
below 14.4, so the alert is quiet -- the service is spending its budget exactly as fast as it refills,
which is the definition of fine:

```console runnable
$ wait-for "curl -s http://127.0.0.1:9100/alerts | grep -q firing=0" --timeout 15
$ curl -s http://127.0.0.1:9100/alerts
burn_rate=0.000 firing=0
```

## Plant the regression and watch it fire

Now break it. Something ships a bad deploy and the error rate jumps to 40%. Drive forty thousand
requests at a 40% error rate into the same series, which floods the trailing window with failures:

```console runnable
$ ./tsdb load 127.0.0.1:9100 40000 8 40 api_requests_total api_errors_total
sent 40000 requests (40% errors) in 0.011s = 3726593/s
```

The error ratio over the window climbs toward 0.40 as the bad traffic dominates. Against a 1% budget
that is a burn rate near 40 -- far past 14.4 -- so within an evaluation cycle or two the alerter
flips to firing. Wait for it and read the verdict:

```console runnable
$ wait-for "curl -s http://127.0.0.1:9100/alerts | grep -q firing=1" --timeout 30
$ curl -s http://127.0.0.1:9100/alerts
burn_rate=33.500 firing=1
```

`firing=1`, with a burn rate in the tens. The alerter did exactly what a monitoring system exists to
do: it noticed, without anyone watching the graph, that the error budget was being spent fast enough
to matter, and it said so. The `alerts.log` keeps the whole history of verdicts, so you can see the
transition from quiet to firing after the regression landed:

```console runnable
$ tail -n 3 ~/lab/mon/data/alerts.log
{"ts":1794680698255,"burn_rate":1.000,"firing":0}
{"ts":1794680699257,"burn_rate":33.500,"firing":1}
```

## Why capture, not observe live

Whether a single `/alerts` read returns `firing=0` or `firing=1` depends on the exact instant you run
it relative to the regression and the ten-second window -- it is a moving target. So the same rule the
chaos labs use applies here: do not grade the live race. Capture each verdict as evidence at the
moment it is true -- `firing=0` seen during the healthy phase, `firing=1` seen after the regression --
and assert the stable invariant over the records: the alerter was quiet under a healthy budget spend
and fired under the planted regression. The record does not move even though the window does.

```task
id: xma-catch-the-regression
title: "Fire a burn-rate alert and prove it catches a planted regression"
goal: |
  The setup builds the `tsdb` binary (query + alerter), starts it on `0.0.0.0:9100` with a fresh data
  directory `/home/learner/lab/mon/data` and the defaults (SLO 99%, budget 1%, 10s window, fast-burn
  threshold 14.4, evaluation every second), waits for it to answer, and truncates `/tmp/evidence.jsonl`.

  Show the alerter is quiet when healthy and fires on a regression:

  1. Run a healthy baseline: `./tsdb load 127.0.0.1:9100 8000 8 1 api_requests_total api_errors_total`
     (1% errors).
  2. Wait until `GET /alerts` reports `firing=0` with a non-zero burn rate (the alerter has seen real
     traffic and is not firing), then capture it: `cap phase stage=healthy fired=0`.
  3. Plant the regression: `./tsdb load 127.0.0.1:9100 40000 8 40 api_requests_total api_errors_total`
     (40% errors).
  4. Wait until `GET /alerts` reports `firing=1`, then capture it: `cap phase stage=regression fired=1`.

  Each verdict is transient, so capture it with `cap` and let the checks assert the invariant over the
  evidence rather than racing the live alerter.
folder: /home/learner/lab/mon
setup: |
  mkdir -p /home/learner/lab/mon
  cd /home/learner/lab/mon
  cat > tsdb.rs <<'EOF'
  use std::collections::HashMap;
  use std::fs::{self, OpenOptions};
  use std::io::{Read, Write};
  use std::net::{TcpListener, TcpStream};
  use std::sync::atomic::{AtomicU64, Ordering};
  use std::sync::{Arc, Mutex};
  use std::thread;
  use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
  static INGESTED: AtomicU64 = AtomicU64::new(0);
  fn now_ms() -> i64 { SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_millis() as i64 }
  fn tsd(dir: &str, s: &str) -> String { format!("{}/{}.tsd", dir, s) }
  fn append(dir: &str, s: &str, recs: &[(i64, f64)]) {
      let mut buf = Vec::with_capacity(recs.len() * 16);
      for &(t, v) in recs { buf.extend_from_slice(&t.to_le_bytes()); buf.extend_from_slice(&v.to_le_bytes()); }
      if let Ok(mut f) = OpenOptions::new().create(true).append(true).open(tsd(dir, s)) { let _ = f.write_all(&buf); }
  }
  fn scan(dir: &str, s: &str, from: i64, to: i64) -> Vec<(i64, f64)> {
      let mut out = Vec::new();
      if let Ok(b) = fs::read(tsd(dir, s)) {
          let mut i = 0;
          while i + 16 <= b.len() {
              let mut a = [0u8; 8]; a.copy_from_slice(&b[i..i + 8]);
              let mut c = [0u8; 8]; c.copy_from_slice(&b[i + 8..i + 16]);
              let t = i64::from_le_bytes(a); let v = f64::from_le_bytes(c);
              if t >= from && t <= to { out.push((t, v)); }
              i += 16;
          }
      }
      out
  }
  fn sumw(dir: &str, s: &str, win_s: i64) -> f64 { let to = now_ms(); let from = to - win_s * 1000; scan(dir, s, from, to).iter().map(|x| x.1).sum() }
  fn param(q: &str, k: &str) -> Option<String> { for kv in q.split('&') { let mut it = kv.splitn(2, '='); if it.next() == Some(k) { return it.next().map(|v| v.to_string()); } } None }
  fn iparam(q: &str, k: &str, d: i64) -> i64 { param(q, k).and_then(|x| x.parse().ok()).unwrap_or(d) }
  fn read_req(s: &mut TcpStream) -> (String, String) {
      let mut data = Vec::new(); let mut tmp = [0u8; 16384];
      loop {
          match s.read(&mut tmp) {
              Ok(0) => break,
              Ok(n) => {
                  data.extend_from_slice(&tmp[..n]);
                  let mut hdr_end = None;
                  if data.len() >= 4 { for i in 0..=data.len() - 4 { if &data[i..i + 4] == b"\r\n\r\n" { hdr_end = Some(i); break; } } }
                  if let Some(p) = hdr_end {
                      let head = String::from_utf8_lossy(&data[..p]).to_string();
                      let cl = head.lines().filter_map(|l| { let lo = l.to_ascii_lowercase(); lo.strip_prefix("content-length:").map(|v| v.trim().parse::<usize>().unwrap_or(0)) }).next().unwrap_or(0);
                      let bs = p + 4;
                      while data.len() < bs + cl { match s.read(&mut tmp) { Ok(0) => break, Ok(n) => data.extend_from_slice(&tmp[..n]), Err(_) => break } }
                      let reqline = head.lines().next().unwrap_or("").to_string();
                      let end = (bs + cl).min(data.len());
                      return (reqline, String::from_utf8_lossy(&data[bs..end]).to_string());
                  }
              }
              Err(_) => break,
          }
      }
      (String::new(), String::new())
  }
  fn reply(s: &mut TcpStream, body: &str) { let h = format!("HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", body.len()); let _ = s.write_all(h.as_bytes()); let _ = s.write_all(body.as_bytes()); }
  struct Cfg { num: String, den: String, window_s: i64, budget: f64, threshold: f64, eval_ms: u64 }
  fn alerter(dir: Arc<String>, c: Cfg, st: Arc<Mutex<(f64, bool)>>) {
      let logp = format!("{}/alerts.log", dir);
      loop {
          thread::sleep(Duration::from_millis(c.eval_ms));
          let den = sumw(&dir, &c.den, c.window_s);
          let num = sumw(&dir, &c.num, c.window_s);
          let ratio = if den > 0.0 { num / den } else { 0.0 };
          let burn = if c.budget > 0.0 { ratio / c.budget } else { 0.0 };
          let firing = den > 0.0 && burn > c.threshold;
          *st.lock().unwrap() = (burn, firing);
          if let Ok(mut f) = OpenOptions::new().create(true).append(true).open(&logp) { let _ = writeln!(f, "{{\"ts\":{},\"burn_rate\":{:.3},\"firing\":{}}}", now_ms(), burn, if firing { 1 } else { 0 }); }
      }
  }
  fn serve(addr: &str, dir: &str) {
      fs::create_dir_all(dir).ok();
      let dir = Arc::new(dir.to_string()); let lock = Arc::new(Mutex::new(())); let st = Arc::new(Mutex::new((0.0f64, false)));
      let env = |k: &str, d: &str| std::env::var(k).unwrap_or_else(|_| d.to_string());
      let cfg = Cfg { num: env("NUM", "api_errors_total"), den: env("DEN", "api_requests_total"), window_s: env("WINDOW_S", "10").parse().unwrap_or(10), budget: env("BUDGET", "0.01").parse().unwrap_or(0.01), threshold: env("THRESHOLD", "14.4").parse().unwrap_or(14.4), eval_ms: env("EVAL_MS", "1000").parse().unwrap_or(1000) };
      { let d = dir.clone(); let s2 = st.clone(); thread::spawn(move || alerter(d, cfg, s2)); }
      let l = TcpListener::bind(addr).expect("bind");
      for inc in l.incoming() {
          let mut s = match inc { Ok(s) => s, Err(_) => continue };
          let dir = dir.clone(); let lock = lock.clone(); let st = st.clone();
          thread::spawn(move || {
              let (reqline, body) = read_req(&mut s);
              let mut p = reqline.split_whitespace(); let _m = p.next(); let target = p.next().unwrap_or("/");
              let (route, q) = match target.split_once('?') { Some(x) => x, None => (target, "") };
              match route {
                  "/ingest" => {
                      let ts = now_ms(); let mut by: HashMap<String, Vec<(i64, f64)>> = HashMap::new(); let mut cnt = 0u64;
                      for line in body.lines() { let mut it = line.split_whitespace(); if let (Some(se), Some(va)) = (it.next(), it.next()) { if let Ok(v) = va.parse::<f64>() { by.entry(se.to_string()).or_default().push((ts, v)); cnt += 1; } } }
                      { let _g = lock.lock().unwrap(); for (se, r) in &by { append(&dir, se, r); } }
                      INGESTED.fetch_add(cnt, Ordering::Relaxed); reply(&mut s, "ok\n");
                  }
                  "/stats" => reply(&mut s, &format!("ingested {}\n", INGESTED.load(Ordering::Relaxed))),
                  "/count" => { let se = param(q, "series").unwrap_or_default(); reply(&mut s, &format!("{}\n", scan(&dir, &se, iparam(q, "from", i64::MIN), iparam(q, "to", i64::MAX)).len())); }
                  "/query" => { let se = param(q, "series").unwrap_or_default(); let mut o = String::new(); for (t, v) in scan(&dir, &se, iparam(q, "from", i64::MIN), iparam(q, "to", i64::MAX)) { o.push_str(&format!("{} {}\n", t, v)); } reply(&mut s, &o); }
                  "/sum" => { let se = param(q, "series").unwrap_or_default(); reply(&mut s, &format!("{:.3}\n", sumw(&dir, &se, iparam(q, "window", 10)))); }
                  "/ratio" => { let nu = sumw(&dir, &param(q, "num").unwrap_or_default(), iparam(q, "window", 10)); let de = sumw(&dir, &param(q, "den").unwrap_or_default(), iparam(q, "window", 10)); reply(&mut s, &format!("{:.4}\n", if de > 0.0 { nu / de } else { 0.0 })); }
                  "/alerts" => { let (b, f) = *st.lock().unwrap(); reply(&mut s, &format!("burn_rate={:.3} firing={}\n", b, if f { 1 } else { 0 })); }
                  _ => reply(&mut s, "\n"),
              }
          });
      }
  }
  fn post(hp: &str, pq: &str, body: &str) { if let Ok(mut s) = TcpStream::connect(hp) { let req = format!("POST {} HTTP/1.1\r\nHost: x\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}", pq, body.len(), body); let _ = s.write_all(req.as_bytes()); let mut sink = Vec::new(); let _ = s.read_to_end(&mut sink); } }
  fn load(hp: &str, total: u64, conc: u64, errpct: u64, req: &str, err: &str) {
      let per = total / conc; let start = Instant::now(); let mut hs = Vec::new();
      for _ in 0..conc {
          let hp = hp.to_string(); let req = req.to_string(); let err = err.to_string();
          hs.push(thread::spawn(move || {
              let mut body = String::new(); let mut inb = 0u64;
              for i in 0..per { body.push_str(&req); body.push_str(" 1\n"); if (i % 100) < errpct { body.push_str(&err); body.push_str(" 1\n"); } inb += 1; if inb >= 500 { post(&hp, "/ingest", &body); body.clear(); inb = 0; } }
              if !body.is_empty() { post(&hp, "/ingest", &body); }
          }));
      }
      for h in hs { h.join().ok(); }
      let secs = start.elapsed().as_secs_f64(); let n = per * conc;
      println!("sent {} requests ({}% errors) in {:.3}s = {:.0}/s", n, errpct, secs, n as f64 / secs);
  }
  fn main() {
      let a: Vec<String> = std::env::args().collect();
      match a.get(1).map(|s| s.as_str()) {
          Some("serve") => serve(a.get(2).map(|s| s.as_str()).unwrap_or("0.0.0.0:9100"), a.get(3).map(|s| s.as_str()).unwrap_or("data")),
          Some("load") => load(a.get(2).map(|s| s.as_str()).unwrap_or("127.0.0.1:9100"), a.get(3).and_then(|s| s.parse().ok()).unwrap_or(10000), a.get(4).and_then(|s| s.parse().ok()).unwrap_or(8), a.get(5).and_then(|s| s.parse().ok()).unwrap_or(0), a.get(6).map(|s| s.as_str()).unwrap_or("api_requests_total"), a.get(7).map(|s| s.as_str()).unwrap_or("api_errors_total")),
          _ => eprintln!("usage"),
      }
  }
  EOF
  rustc -O tsdb.rs -o tsdb
  pkill -x tsdb 2>/dev/null || true
  rm -rf /home/learner/lab/mon/data && mkdir -p /home/learner/lab/mon/data
  : > /tmp/evidence.jsonl
  ./tsdb serve 0.0.0.0:9100 /home/learner/lab/mon/data &
  wait-for "curl -sf -o /dev/null http://127.0.0.1:9100/stats" --timeout 20
hints:
  - "Run the healthy load first and let it finish: ./tsdb load 127.0.0.1:9100 8000 8 1 api_requests_total api_errors_total."
  - "Wait for a healthy verdict before capturing: wait-for \"curl -s http://127.0.0.1:9100/alerts | awk -F'[ =]' '{exit !(\\$2>0 && \\$4==0)}'\" --timeout 15, then cap phase stage=healthy fired=0."
  - "Plant the regression: ./tsdb load 127.0.0.1:9100 40000 8 40 api_requests_total api_errors_total."
  - "Wait for firing then capture: wait-for \"curl -s http://127.0.0.1:9100/alerts | grep -q firing=1\" --timeout 30, then cap phase stage=regression fired=1."
checks:
  - name: "the alerter was quiet during the healthy baseline"
    run: assert-evidence phase --where stage=healthy >/dev/null 2>&1 && assert-evidence phase --where fired=0 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the alerter fired on the planted regression"
    run: assert-evidence phase --where stage=regression >/dev/null 2>&1 && assert-evidence phase --where fired=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the alert is still firing on the live store at the end"
    run: curl -s http://127.0.0.1:9100/alerts | grep -q firing=1 && echo PASS
    expect: "PASS"
    within: 30
  - name: "the request series is queryable and non-empty"
    run: test "$(curl -s 'http://127.0.0.1:9100/count?series=api_requests_total' | tr -d '[:space:]')" -gt 0 && echo PASS
    expect: "PASS"
    within: 15
solution: |
  cd /home/learner/lab/mon
  ./tsdb load 127.0.0.1:9100 8000 8 1 api_requests_total api_errors_total
  wait-for "curl -s http://127.0.0.1:9100/alerts | awk -F'[ =]' '{exit !(\$2>0 && \$4==0)}'" --timeout 15
  cap phase stage=healthy fired=0
  ./tsdb load 127.0.0.1:9100 40000 8 40 api_requests_total api_errors_total
  wait-for "curl -s http://127.0.0.1:9100/alerts | grep -q firing=1" --timeout 30
  cap phase stage=regression fired=1
```

## Cleaning up

```console runnable
$ pkill -x tsdb 2>/dev/null; true
[1]+  Terminated                 ./tsdb serve 0.0.0.0:9100 ~/lab/mon/data
$ rm -rf ~/lab/mon/data
```

## What you built, end to end

That closes the capstone. You built a metrics monitoring system from its four stages: an ingestion
endpoint that takes samples over HTTP, a per-series time-ordered store you proved loses nothing, a
query stage that sums a trailing window into a rate and an error ratio, and an alerter that turns that
ratio into a burn rate against an SLO and fires when the budget is spent too fast. Burn rate is the
line worth drawing because it is the same line for every service -- error ratio over error budget,
fire above 14.4 -- blind to neither the traffic volume nor the promise. And you did not stop at
building it: you ran it healthy and watched it stay quiet, planted a 40% regression and watched it
fire, and captured both verdicts so the proof is an invariant over stable evidence rather than a race
against a moving window. A monitoring system you have seen stay silent when it should and page when it
must is the only kind you can trust at 3am, which is the only claim this course lets you make about a
design: not that it is drawn well, but that it ran, took a hit, and told you.

```quiz
id: qa-rate-needs-window
question: "Why does every metrics query begin by choosing a trailing time window, rather than reading the latest sample?"
options:
  - text: "A single counter sample has no time in it; a rate or ratio needs the samples that landed inside a window, so the window is what turns raw samples into requests-per-second or an error fraction"
    correct: true
  - text: "The window encrypts older samples so they cannot be read"
    correct: false
  - text: "Without a window the store returns samples in random order"
    correct: false
  - text: "The latest sample is always wrong because of clock skew, so a window averages it out"
    correct: false
explain: "A rate is a change over time, so it needs at least two points -- one sample tells you nothing about how fast the number is moving. The window names the recent span you care about, and summing or rating the samples inside it gives requests-per-second (a sum over the window divided by its length) or an error ratio (one window-sum over another). The time-ordered store makes the window read cheap, which is why storage and query are designed together."
```

```quiz
id: qa-burn-rate
question: "A service has a 99% SLO (1% error budget). Why alert on burn rate = error_ratio / budget crossing 14.4, instead of alerting when the raw error ratio crosses, say, 5%?"
options:
  - text: "Burn rate expresses failure relative to the promise, so the same threshold works for any service and any traffic level; it fires when the budget is being spent fast enough to exhaust it well before the SLO window, which a fixed error-percentage line cannot express"
    correct: true
  - text: "14.4 is the maximum error ratio a service can physically reach, so it is a safe ceiling"
    correct: false
  - text: "A raw error ratio cannot be computed from counters, only burn rate can"
    correct: false
  - text: "Burn rate ignores the SLO, which makes it simpler to configure"
    correct: false
explain: "Burn rate divides the observed error ratio by the budget you promised, so a burn rate of 1 spends the budget sustainably and 14.4 would consume a 30-day budget in about two days -- fast enough to page. Because the budget scales with the SLO, the same 'above 14.4' line is correct for a tiny service and a huge one, where a fixed '5% errors' line is arbitrary: 5% might be catastrophic against a 99.9% SLO and fine against a 90% one. The burn rate carries the promise into the threshold."
```

```quiz
id: qa-den-guard
question: "The alerter computes firing = (den > 0) && (burn > threshold), where den is sum(requests) over the window. Why the den > 0 guard?"
options:
  - text: "With no requests in the window the error ratio is undefined (0/0); the guard prevents a meaningless or divide-by-zero verdict from firing when there is simply no traffic to judge"
    correct: true
  - text: "It makes the alerter fire faster by skipping the division"
    correct: false
  - text: "den > 0 is how the alerter detects that the store has crashed"
    correct: false
  - text: "Without it the burn rate would always be exactly 14.4"
    correct: false
explain: "If no requests landed in the window, sum(requests) is zero and the error ratio is 0/0 -- undefined, and certainly not a reason to page. The guard says 'only judge the service when there is traffic to judge,' so an idle service does not trip the alert and a transient empty window does not produce a spurious verdict. It is the same discipline as checking the up series before trusting an error rate: make sure there is data before you act on what it says."
```

```quiz
id: qa-capture-not-live
question: "Why does the lab capture 'firing=0 during healthy' and 'firing=1 during regression' with cap, then assert over the evidence, instead of having a check read /alerts live?"
options:
  - text: "The firing verdict is transient -- it depends on the exact instant you read it relative to the regression and the trailing window -- so a live check races the alerter and grades at random; capturing each verdict when it is true makes a stable record to assert the invariant against"
    correct: true
  - text: "cap resets the alerter between phases, which the check depends on"
    correct: false
  - text: "assert-evidence can read the alerter's memory directly, which curl cannot"
    correct: false
  - text: "Live reads are blocked in the sandbox for security reasons"
    correct: false
explain: "Right after the regression the window still holds healthy samples, so the burn rate climbs over a second or two; whether a given /alerts read catches firing=0 or firing=1 depends on when you run it. Observing that live is a race. The evidence contract separates capturing the transient moment (firing=0 while healthy, firing=1 once the regression dominates the window) from asserting the stable invariant (quiet when healthy, firing on the regression), which is the methodology every chaos and capstone lab in the course uses."
```

```mistakes
- mistake: "Alerting on a raw error count or a fixed error percentage instead of a burn rate"
  fix: "A raw count is blind to volume (ten errors is an outage at ten requests, nothing at ten million) and a fixed percentage is blind to the promise (5% is fine against a 90% SLO, catastrophic against 99.9%). Burn rate = error ratio / error budget carries both: it scales with traffic and with the SLO, so the same threshold (fire above 14.4 for fast burn) is correct for every service."
- mistake: "Evaluating the alert rule once, by hand, instead of on a schedule"
  fix: "An alert that is only checked when someone looks is not an alert. The evaluator must run on an interval (every second in the lab, often 15-30s in production), recompute the query, and record a firing verdict each time, so the transition from quiet to firing happens without a human in the loop. That scheduled loop is the alerting stage; the query it runs is just one of the stages below it."
- mistake: "Firing on an empty window, where sum(requests) is zero"
  fix: "With no traffic the error ratio is 0/0, undefined, and not a reason to page. Guard the rule with den > 0 so an idle service or a transient empty window produces no verdict. The same discipline as confirming there is data -- a green up series, a non-zero denominator -- before trusting what a metric says about health."
- mistake: "Grading the alert by reading /alerts live in the check"
  fix: "The firing verdict moves as the trailing window fills with regression traffic, so a live read races the alerter and passes or fails by timing. Capture firing=0 while healthy and firing=1 after the regression as evidence, then assert the stable invariant over the records. Prove the transition happened, not that a single well-timed read caught it."
```
