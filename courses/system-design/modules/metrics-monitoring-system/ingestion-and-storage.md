---
id: ingestion-and-storage
title: "Ingestion and storage"
summary: "A metrics monitoring system is four stages wearing one name: ingest the numbers, store them, query them, and alert on them. This capstone builds all four and this lesson builds the first two. You write a tiny time-series database in Rust that accepts samples over HTTP and appends them to a per-series, time-ordered, fixed-width layout on disk, then you ingest tens of thousands of samples at rate and read a time window back with a bounded sequential scan. The payoff is proving, on captured evidence, that every sample you sent is stored and scannable and that the on-disk layout is exactly what you think it is -- the foundation the query and alert stages in the next lesson stand on."
minutes: 34
objectives:
  - "Name the four stages of a metrics monitoring system and say which two this lesson builds"
  - "Explain why metrics are stored per-series and time-ordered, and why that makes a range query a bounded scan"
  - "Build an ingestion endpoint that appends samples to a fixed-width time-series layout on disk"
  - "Ingest samples at rate and measure the throughput without asserting a machine-specific number"
  - "Scan a time window back and prove every ingested sample is stored, on captured evidence"
sources:
  - title: "System Design Interview, vol 2 -- Design a Metrics Monitoring and Alerting System"
    url: https://bytebytego.com/
  - title: "Designing Data-Intensive Applications, 2nd ed -- Operability and monitoring"
    url: https://dataintensive.net/
resources:
  - title: "Gorilla: A Fast, Scalable, In-Memory Time Series Database (Facebook, VLDB 2015)"
    url: https://www.vldb.org/pvldb/vol8/p1816-teller.pdf
    kind: reference
    note: "The delta-of-delta and XOR encoding a production TSDB uses to shrink the fixed-width layout this lab keeps for clarity."
  - title: "Prometheus: local storage (the TSDB on disk)"
    url: https://prometheus.io/docs/prometheus/latest/storage/
    kind: reference
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

Every metrics monitoring system you have ever used -- Prometheus, Datadog, the graphs on your cloud
console -- is the same four stages in a trench coat. Something **ingests** the numbers as they are
produced. Something **stores** them so they survive and can be read in order. Something **queries**
them to turn raw samples into a rate or a percentile or a ratio. And something **alerts** when a
query crosses a line. The earlier observability part taught you to read these systems from the
outside -- you ran a real Prometheus and wrote PromQL against it. This capstone turns the telescope
around and has you build one, because the only way to be sure you understand the four stages is to
make them yourself and watch them carry real load.

This lesson builds the first two: ingestion and storage. They are the foundation, and they are where
the one decision that defines a time-series database gets made -- how the data is laid out on disk.
Get the layout right and a query over a time window is a short, bounded, sequential read. Get it
wrong and every query is a full scan of everything you ever collected. The next lesson adds the query
and alert stages on top of what you build here.

```mermaid
flowchart LR
  P["producers<br/>(services emitting samples)"] --> IN["ingest<br/>POST /ingest"]
  IN --> ST["store<br/>per-series files"]
  ST --> QY["query<br/>range scan"]
  QY --> AL["alert<br/>rule over a query"]
  AL --> PG["page / notify"]
  style IN fill:#2d6
  style ST fill:#2d6
  style QY fill:#777
  style AL fill:#777
```

## Push, and why the layout is everything

There are two directions the samples can travel. In a **pull** system the store reaches out and
scrapes an endpoint on a schedule it owns -- that is Prometheus, and you built a service for it to
scrape in the observability part. In a **push** system the producers send their samples to the
ingestion endpoint themselves. Real systems use both, and the choice has the trade-offs you already
know: pull gives you a reachability check for free and owns the clock, push handles short-lived jobs
and clients behind a firewall that the store cannot reach. This capstone builds the **push** side,
because it makes the ingestion endpoint explicit -- a door that samples arrive at -- which is the
thing you need to see to understand storage.

Whatever the direction, the samples all have the same shape: a **series name**, a **timestamp**, and
a **value**. `cpu_usage` at `t=1699900000123` was `0.42`. A metrics store is nothing but an enormous
pile of these triples, and the entire art is arranging them so the questions you will ask are cheap.

The question you always ask of metrics is *"what did this one series do between time A and time B."*
You never ask "show me every series at this instant" the way a row store serves a record. So the
layout that fits is the opposite of a row: group every sample by its **series**, and within a series
keep them **in time order**. Then "`cpu_usage` from A to B" is: open one file, seek to A, read
forward until B, stop. A bounded sequential read of one file, not a scan of the whole database. That
single idea -- **per-series, time-ordered** -- is what makes a time-series database a distinct thing
rather than a table with a timestamp column.

```mermaid
flowchart LR
  I["POST /ingest<br/>lines of: series value"] --> AP["append (ts, value)<br/>ts = arrival time"]
  AP --> F["one file per series<br/>cpu_usage.tsd, mem_used.tsd, ..."]
  Q["GET /query?series=cpu_usage<br/>&from=A&to=B"] --> SC["sequential scan<br/>of one file, A..B"]
  SC --> F
  F --> R["16 bytes per record:<br/>i64 timestamp | f64 value"]
```

Our lab keeps each record **fixed width**: an 8-byte timestamp followed by an 8-byte value, 16 bytes,
appended in arrival order. Fixed width is the simplest layout that is still honest, and it has a
property worth the price -- the file size tells you the record count exactly, which you will use to
prove the store lost nothing. A production TSDB does not stop here: it delta-encodes the timestamps
(they arrive at a near-constant interval, so the gaps compress to almost nothing) and XOR-encodes the
values (consecutive readings are usually close), which is the Gorilla scheme Facebook published and
Prometheus adopted. We keep fixed width because you can inspect it with `ls -l` and reason about it
in your head; the compression is an optimization over the same per-series, time-ordered idea, not a
different idea.

## Build the TSDB

Here is the store. It is one Rust file with no dependencies beyond the standard library: an HTTP
server with an `/ingest` endpoint that appends samples, a `/query` and `/count` that scan one
series's file over a time window, a `/stats` that reports how many samples it has taken, and a
`load` subcommand that drives samples at it so you can measure the ingestion rate. Build it.

```sh runnable
mkdir -p ~/lab/tsdb && cd ~/lab/tsdb
cat > tsdb.rs <<'EOF'
use std::collections::HashMap;
use std::fs::{self, OpenOptions};
use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Instant, SystemTime, UNIX_EPOCH};

static INGESTED: AtomicU64 = AtomicU64::new(0);

fn now_ms() -> i64 { SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_millis() as i64 }
fn tsd(dir: &str, s: &str) -> String { format!("{}/{}.tsd", dir, s) }

// Append (ts, value) records to one series file: 8-byte i64 ts, then 8-byte f64 value.
fn append(dir: &str, s: &str, recs: &[(i64, f64)]) {
    let mut buf = Vec::with_capacity(recs.len() * 16);
    for &(t, v) in recs {
        buf.extend_from_slice(&t.to_le_bytes());
        buf.extend_from_slice(&v.to_le_bytes());
    }
    if let Ok(mut f) = OpenOptions::new().create(true).append(true).open(tsd(dir, s)) {
        let _ = f.write_all(&buf);
    }
}

// Sequential scan of one series file, returning the records whose ts is in [from, to].
fn scan(dir: &str, s: &str, from: i64, to: i64) -> Vec<(i64, f64)> {
    let mut out = Vec::new();
    if let Ok(b) = fs::read(tsd(dir, s)) {
        let mut i = 0;
        while i + 16 <= b.len() {
            let mut a = [0u8; 8]; a.copy_from_slice(&b[i..i + 8]);
            let mut c = [0u8; 8]; c.copy_from_slice(&b[i + 8..i + 16]);
            let t = i64::from_le_bytes(a);
            let v = f64::from_le_bytes(c);
            if t >= from && t <= to { out.push((t, v)); }
            i += 16;
        }
    }
    out
}

fn param(q: &str, k: &str) -> Option<String> {
    for kv in q.split('&') {
        let mut it = kv.splitn(2, '=');
        if it.next() == Some(k) { return it.next().map(|v| v.to_string()); }
    }
    None
}
fn iparam(q: &str, k: &str, d: i64) -> i64 { param(q, k).and_then(|x| x.parse().ok()).unwrap_or(d) }

// Read a full HTTP request (headers then Content-Length bytes of body).
fn read_req(s: &mut TcpStream) -> (String, String) {
    let mut data = Vec::new();
    let mut tmp = [0u8; 16384];
    loop {
        match s.read(&mut tmp) {
            Ok(0) => break,
            Ok(n) => {
                data.extend_from_slice(&tmp[..n]);
                let mut hdr_end = None;
                if data.len() >= 4 {
                    for i in 0..=data.len() - 4 { if &data[i..i + 4] == b"\r\n\r\n" { hdr_end = Some(i); break; } }
                }
                if let Some(p) = hdr_end {
                    let head = String::from_utf8_lossy(&data[..p]).to_string();
                    let cl = head.lines().filter_map(|l| {
                        let lo = l.to_ascii_lowercase();
                        lo.strip_prefix("content-length:").map(|v| v.trim().parse::<usize>().unwrap_or(0))
                    }).next().unwrap_or(0);
                    let bs = p + 4;
                    while data.len() < bs + cl {
                        match s.read(&mut tmp) { Ok(0) => break, Ok(n) => data.extend_from_slice(&tmp[..n]), Err(_) => break }
                    }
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
    let _ = s.write_all(h.as_bytes());
    let _ = s.write_all(body.as_bytes());
}

fn serve(addr: &str, dir: &str) {
    fs::create_dir_all(dir).ok();
    let dir = Arc::new(dir.to_string());
    let lock = Arc::new(Mutex::new(()));
    let l = TcpListener::bind(addr).expect("bind");
    for inc in l.incoming() {
        let mut s = match inc { Ok(s) => s, Err(_) => continue };
        let dir = dir.clone();
        let lock = lock.clone();
        thread::spawn(move || {
            let (reqline, body) = read_req(&mut s);
            let mut p = reqline.split_whitespace();
            let _m = p.next();
            let target = p.next().unwrap_or("/");
            let (route, q) = match target.split_once('?') { Some(x) => x, None => (target, "") };
            match route {
                "/ingest" => {
                    let ts = now_ms();
                    let mut by: HashMap<String, Vec<(i64, f64)>> = HashMap::new();
                    let mut cnt = 0u64;
                    for line in body.lines() {
                        let mut it = line.split_whitespace();
                        if let (Some(se), Some(va)) = (it.next(), it.next()) {
                            if let Ok(v) = va.parse::<f64>() { by.entry(se.to_string()).or_default().push((ts, v)); cnt += 1; }
                        }
                    }
                    { let _g = lock.lock().unwrap(); for (se, r) in &by { append(&dir, se, r); } }
                    INGESTED.fetch_add(cnt, Ordering::Relaxed);
                    reply(&mut s, "ok\n");
                }
                "/stats" => reply(&mut s, &format!("ingested {}\n", INGESTED.load(Ordering::Relaxed))),
                "/count" => {
                    let se = param(q, "series").unwrap_or_default();
                    reply(&mut s, &format!("{}\n", scan(&dir, &se, iparam(q, "from", i64::MIN), iparam(q, "to", i64::MAX)).len()));
                }
                "/query" => {
                    let se = param(q, "series").unwrap_or_default();
                    let mut o = String::new();
                    for (t, v) in scan(&dir, &se, iparam(q, "from", i64::MIN), iparam(q, "to", i64::MAX)) {
                        o.push_str(&format!("{} {}\n", t, v));
                    }
                    reply(&mut s, &o);
                }
                _ => reply(&mut s, "\n"),
            }
        });
    }
}

fn post(hp: &str, pq: &str, body: &str) {
    if let Ok(mut s) = TcpStream::connect(hp) {
        let req = format!("POST {} HTTP/1.1\r\nHost: x\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}", pq, body.len(), body);
        let _ = s.write_all(req.as_bytes());
        let mut sink = Vec::new();
        let _ = s.read_to_end(&mut sink);
    }
}

// Drive `total` samples of one series at the store, `conc` threads, batched 500 to a POST.
fn load(hp: &str, total: u64, conc: u64, series: &str) {
    let per = total / conc;
    let start = Instant::now();
    let mut hs = Vec::new();
    for _ in 0..conc {
        let hp = hp.to_string();
        let series = series.to_string();
        hs.push(thread::spawn(move || {
            let mut body = String::new();
            let mut inb = 0u64;
            for _ in 0..per {
                body.push_str(&series); body.push_str(" 1\n");
                inb += 1;
                if inb >= 500 { post(&hp, "/ingest", &body); body.clear(); inb = 0; }
            }
            if !body.is_empty() { post(&hp, "/ingest", &body); }
        }));
    }
    for h in hs { h.join().ok(); }
    let secs = start.elapsed().as_secs_f64();
    let n = per * conc;
    println!("sent {} samples in {:.3}s = {:.0}/s", n, secs, n as f64 / secs);
}

fn main() {
    let a: Vec<String> = std::env::args().collect();
    match a.get(1).map(|s| s.as_str()) {
        Some("serve") => serve(a.get(2).map(|s| s.as_str()).unwrap_or("0.0.0.0:9100"), a.get(3).map(|s| s.as_str()).unwrap_or("data")),
        Some("load") => load(
            a.get(2).map(|s| s.as_str()).unwrap_or("127.0.0.1:9100"),
            a.get(3).and_then(|s| s.parse().ok()).unwrap_or(10000),
            a.get(4).and_then(|s| s.parse().ok()).unwrap_or(8),
            a.get(5).map(|s| s.as_str()).unwrap_or("cpu_usage"),
        ),
        _ => eprintln!("usage: tsdb serve ADDR DIR | tsdb load HOST:PORT TOTAL CONC SERIES"),
    }
}
EOF
rustc -O tsdb.rs -o tsdb
```

Start it on a fresh data directory and wait for it to answer:

```console runnable
$ cd ~/lab/tsdb
$ rm -rf data && mkdir data
$ pkill -x tsdb 2>/dev/null; true
$ ./tsdb serve 0.0.0.0:9100 ~/lab/tsdb/data &
[1] 63777
$ wait-for "curl -sf -o /dev/null http://127.0.0.1:9100/stats" --timeout 20
```

## Ingest at rate

The store is empty. Drive forty thousand samples of one series at it, eight writers at once, and let
the load generator report how fast they landed:

```console runnable
$ ./tsdb load 127.0.0.1:9100 40000 8 cpu_usage
sent 40000 samples in 0.007s = 5351618/s
```

The number it prints is a rate, and it is **not** something to assert in a check -- it depends
entirely on how fast this particular machine ran the loop. What you can assert is the invariant
behind it: the store took every sample. Ask it how many it has ingested:

```console runnable
$ curl -s http://127.0.0.1:9100/stats
ingested 40000
```

Forty thousand. The counter the server bumps on every accepted sample agrees with the forty thousand
the load generator says it sent, which is the first half of "stored nothing wrong": the door counted
everything that came through it.

## Scan a window back

The other half is that the samples are actually on disk and actually scannable. Ask for a count of
the series over an unbounded window -- which makes the server open the file and walk it, record by
record:

```console runnable
$ curl -s "http://127.0.0.1:9100/count?series=cpu_usage"
40000
```

Forty thousand again, this time counted by scanning the stored bytes rather than by the ingest
counter. The two numbers coming from two completely different code paths -- one that counted on the
way in, one that reads the file on the way out -- is the evidence that ingestion and storage agree.
A narrower window returns a slice, which is the whole point of the time-ordered layout; here is the
last two seconds of it:

```console runnable
$ NOW=$(date +%s%3N)
$ curl -s "http://127.0.0.1:9100/count?series=cpu_usage&from=$((NOW-2000))&to=$NOW"
40000
```

## The layout is exactly what you think

The claim was fixed-width, 16 bytes a record. That is a claim you can check with `ls`, because fixed
width means the file size is the record count times sixteen and nothing else -- no index, no padding,
no per-record header:

```console runnable
$ ls -l ~/lab/tsdb/data/cpu_usage.tsd
-rw-r--r-- 1 learner learner 640000 Nov 14 18:24 /home/learner/lab/tsdb/data/cpu_usage.tsd
$ echo "records implied by size: $(( $(stat -c %s ~/lab/tsdb/data/cpu_usage.tsd) / 16 ))"
records implied by size: 40000
```

Forty thousand records implied by the file size, forty thousand counted by the scan, forty thousand
counted at ingest. Three independent numbers, one truth: the store holds exactly what you gave it, in
a layout whose size you can predict to the byte. That predictability is not a toy property -- it is
why capacity planning for a metrics store is arithmetic (`series * samples_per_day * bytes_per_sample`)
rather than guesswork, and it is the thing the Gorilla compression trades away for space once you
have more series than a lab has.

```quiz
id: is-four-stages
question: "A metrics monitoring system is often described as four stages. What are they, and which two does this lesson build?"
options:
  - text: "Ingest, store, query, alert -- and this lesson builds ingest and store"
    correct: true
  - text: "Collect, compress, encrypt, display -- and this lesson builds collect and compress"
    correct: false
  - text: "Scrape, index, join, visualize -- and this lesson builds scrape and index"
    correct: false
  - text: "Produce, consume, acknowledge, commit -- and this lesson builds produce and consume"
    correct: false
explain: "Ingest takes the samples in, store keeps them in a layout that survives and reads in order, query turns raw samples into rates and percentiles, and alert fires a rule over a query. This lesson builds the first two -- the ingestion endpoint and the per-series, time-ordered store -- and the next lesson adds query and alert on top. Compression and visualization are refinements of store and query, not separate stages."
```

```quiz
id: is-per-series-layout
question: "Why does a time-series store group samples per-series and keep them time-ordered within a series, rather than storing them like rows in a table with a timestamp column?"
options:
  - text: "The question you ask of metrics is always 'what did this one series do between A and B', so per-series time-ordered layout turns that into a bounded sequential read of one file instead of a scan of everything"
    correct: true
  - text: "It saves disk space, because timestamps do not need to be stored at all once the data is ordered"
    correct: false
  - text: "Tables cannot store floating-point values, so a custom layout is required"
    correct: false
  - text: "It lets the store answer 'show me every series at this instant' in constant time, which is the common query"
    correct: false
explain: "Metrics queries are almost always one series over a time range, never a cross-section of all series at one instant, so the layout is built for the range read: group by series, order by time, and a query becomes open-one-file, seek-to-A, read-until-B. A row store with a timestamp column mixes all series together and would scan or index far more than the one series you asked about. The timestamps are still stored -- a production store merely delta-encodes them because the gaps are regular."
```

```quiz
id: is-fixed-width
question: "The lab stores each sample as a fixed 16-byte record (8-byte timestamp, 8-byte value). What property does fixed width give you that the lesson uses as evidence?"
options:
  - text: "The file size equals the record count times sixteen exactly, so size/16 is an independent check that the store holds as many samples as were ingested"
    correct: true
  - text: "Fixed width makes queries O(1) regardless of time range"
    correct: false
  - text: "It encrypts the data, since fixed-width records cannot be read without the schema"
    correct: false
  - text: "It is how a production TSDB stores data, because compression would corrupt the timestamps"
    correct: false
explain: "With no index, padding, or per-record header, a fixed-width file's size is purely record_count * 16, so dividing the size by 16 recovers the count -- a third number to set against the ingest counter and the scan count. A production TSDB deliberately gives this up: Gorilla delta-of-delta encodes timestamps and XOR encodes values to shrink the file, trading the simple arithmetic for a large space saving. The lab keeps fixed width precisely so the layout is inspectable with ls."
```

```quiz
id: is-rate-not-asserted
question: "The load generator prints an ingestion rate like '48000 samples in 0.9s = 53000/s'. Why does the lab not assert that rate in a check?"
options:
  - text: "The rate depends on how fast this particular machine ran the loop, so a threshold would be flaky; the lab asserts the invariant instead -- every sample sent was stored and is scannable"
    correct: true
  - text: "The rate is always zero in the sandbox, so there is nothing to assert"
    correct: false
  - text: "Asserting a rate would heal the store automatically, which the check does not want"
    correct: false
  - text: "Rates cannot be compared with numbers in a shell check"
    correct: false
explain: "Throughput is a property of the hardware and the moment, not of the design -- the same correct store will report a different number on a laptop and a server, and a check expecting '> 50000/s' would fail on a slow runner for no real reason. The design claim worth grading is that ingestion and storage agree: the ingest counter, the scan count, and size/16 all equal the number of samples sent. That invariant holds on any machine, which is the rule every lab in this course follows."
```

## The practice: prove the store lost nothing

```task
id: xms-store-nothing-lost
title: "Ingest at rate and prove every sample is stored"
goal: |
  The setup builds the `tsdb` binary, starts it on `0.0.0.0:9100` with a fresh data directory
  `/home/learner/lab/tsdb/data`, waits for it to answer, and truncates `/tmp/evidence.jsonl`.

  Ingest exactly 40000 samples of the series `cpu_usage` at concurrency 8, then prove the store kept
  all of them in a layout you can predict:

  1. Drive the load: `./tsdb load 127.0.0.1:9100 40000 8 cpu_usage`.
  2. Read the ingest counter from `GET /stats` (the number after `ingested`).
  3. Read the scan count from `GET /count?series=cpu_usage` (an unbounded-window scan of the file).
  4. Read the file size of `data/cpu_usage.tsd` and divide by 16 to get the records the layout implies.

  Capture one event `store` with the three numbers compared as flags: `ingest_match=1` if the ingest
  counter is 40000, `scan_match=1` if the scan count is 40000, and `size_match=1` if size/16 is 40000
  (each 0 otherwise). Let the checks assert the three invariants.
folder: /home/learner/lab/tsdb
setup: |
  mkdir -p /home/learner/lab/tsdb
  cd /home/learner/lab/tsdb
  cat > tsdb.rs <<'EOF'
  use std::collections::HashMap;
  use std::fs::{self, OpenOptions};
  use std::io::{Read, Write};
  use std::net::{TcpListener, TcpStream};
  use std::sync::atomic::{AtomicU64, Ordering};
  use std::sync::{Arc, Mutex};
  use std::thread;
  use std::time::{Instant, SystemTime, UNIX_EPOCH};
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
  fn serve(addr: &str, dir: &str) {
      fs::create_dir_all(dir).ok();
      let dir = Arc::new(dir.to_string()); let lock = Arc::new(Mutex::new(()));
      let l = TcpListener::bind(addr).expect("bind");
      for inc in l.incoming() {
          let mut s = match inc { Ok(s) => s, Err(_) => continue };
          let dir = dir.clone(); let lock = lock.clone();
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
                  _ => reply(&mut s, "\n"),
              }
          });
      }
  }
  fn post(hp: &str, pq: &str, body: &str) {
      if let Ok(mut s) = TcpStream::connect(hp) { let req = format!("POST {} HTTP/1.1\r\nHost: x\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}", pq, body.len(), body); let _ = s.write_all(req.as_bytes()); let mut sink = Vec::new(); let _ = s.read_to_end(&mut sink); }
  }
  fn load(hp: &str, total: u64, conc: u64, series: &str) {
      let per = total / conc; let start = Instant::now(); let mut hs = Vec::new();
      for _ in 0..conc {
          let hp = hp.to_string(); let series = series.to_string();
          hs.push(thread::spawn(move || {
              let mut body = String::new(); let mut inb = 0u64;
              for _ in 0..per { body.push_str(&series); body.push_str(" 1\n"); inb += 1; if inb >= 500 { post(&hp, "/ingest", &body); body.clear(); inb = 0; } }
              if !body.is_empty() { post(&hp, "/ingest", &body); }
          }));
      }
      for h in hs { h.join().ok(); }
      let secs = start.elapsed().as_secs_f64(); let n = per * conc;
      println!("sent {} samples in {:.3}s = {:.0}/s", n, secs, n as f64 / secs);
  }
  fn main() {
      let a: Vec<String> = std::env::args().collect();
      match a.get(1).map(|s| s.as_str()) {
          Some("serve") => serve(a.get(2).map(|s| s.as_str()).unwrap_or("0.0.0.0:9100"), a.get(3).map(|s| s.as_str()).unwrap_or("data")),
          Some("load") => load(a.get(2).map(|s| s.as_str()).unwrap_or("127.0.0.1:9100"), a.get(3).and_then(|s| s.parse().ok()).unwrap_or(10000), a.get(4).and_then(|s| s.parse().ok()).unwrap_or(8), a.get(5).map(|s| s.as_str()).unwrap_or("cpu_usage")),
          _ => eprintln!("usage"),
      }
  }
  EOF
  rustc -O tsdb.rs -o tsdb
  pkill -x tsdb 2>/dev/null || true
  rm -rf /home/learner/lab/tsdb/data && mkdir -p /home/learner/lab/tsdb/data
  : > /tmp/evidence.jsonl
  ./tsdb serve 0.0.0.0:9100 /home/learner/lab/tsdb/data &
  wait-for "curl -sf -o /dev/null http://127.0.0.1:9100/stats" --timeout 20
hints:
  - "Drive the load first: ./tsdb load 127.0.0.1:9100 40000 8 cpu_usage, and let it finish before you read any count."
  - "The ingest counter is the second field of GET /stats: ing=$(curl -s http://127.0.0.1:9100/stats | awk '{print $2}')."
  - "The scan count is the whole body of GET /count?series=cpu_usage; the implied records are $(stat -c %s data/cpu_usage.tsd)/16."
  - "Compute each flag in the shell ([ \"$ing\" = 40000 ] && im=1 || im=0) and cap store ingest_match=$im scan_match=$sm size_match=$zm."
checks:
  - name: "the ingest counter saw all 40000 samples"
    run: assert-evidence store --where ingest_match=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "a scan of the stored file returns all 40000 samples"
    run: assert-evidence store --where scan_match=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the fixed-width layout's size implies exactly 40000 records"
    run: assert-evidence store --where size_match=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the store is still serving scans at the end"
    run: curl -sf "http://127.0.0.1:9100/count?series=cpu_usage" >/dev/null && echo PASS
    expect: "PASS"
    within: 15
solution: |
  cd /home/learner/lab/tsdb
  ./tsdb load 127.0.0.1:9100 40000 8 cpu_usage
  ing=$(curl -s http://127.0.0.1:9100/stats | awk '{print $2}')
  scn=$(curl -s "http://127.0.0.1:9100/count?series=cpu_usage" | tr -d '[:space:]')
  sz=$(stat -c %s /home/learner/lab/tsdb/data/cpu_usage.tsd)
  imp=$(( sz / 16 ))
  [ "$ing" = "40000" ] && im=1 || im=0
  [ "$scn" = "40000" ] && sm=1 || sm=0
  [ "$imp" = "40000" ] && zm=1 || zm=0
  cap store ingest_match=$im scan_match=$sm size_match=$zm
```

## Cleaning up

```console runnable
$ pkill -x tsdb 2>/dev/null; true
[1]+  Terminated                 ./tsdb serve 0.0.0.0:9100 ~/lab/tsdb/data
$ rm -rf ~/lab/tsdb/data
```

## What to carry away

A metrics monitoring system is ingest, store, query, and alert, and the storage layout is the
decision everything else leans on. Samples are triples of series, timestamp, and value, and the
query you will always run is one series over a time range -- so you store per-series and time-ordered,
which turns that query into a bounded sequential read of one file instead of a scan of the whole
database. The lab keeps records fixed width so the file size is the record count times sixteen, which
lets three independent numbers -- the ingest counter, the scan count, and size divided by sixteen --
agree on exactly how many samples the store holds, and that agreement is the invariant worth grading,
not the machine-specific ingestion rate. A production store compresses the same layout with
delta-of-delta timestamps and XOR values, trading inspectability for space, but the shape is the one
you just built. The next lesson stands the query and alert stages on top of it, and finishes the
capstone by firing a burn-rate alert and proving it catches a regression you plant on purpose.

```mistakes
- mistake: "Storing metrics like table rows, with all series interleaved and a timestamp column"
  fix: "The query you always run is one series over a time range, so interleaving series forces every range query to scan or index past samples it does not want. Store per-series and time-ordered: one file (or segment) per series, records appended in time order, so a range query opens one file and reads a bounded run. That is what makes a time-series store different from a table with a timestamp."
- mistake: "Asserting an ingestion-rate threshold in a check, like '> 50000 samples/s'"
  fix: "Throughput is a property of the machine and the moment, not the design, so the same correct store reports wildly different rates on a laptop and a server and the check grades noise. Assert the invariant instead: the ingest counter, a scan of the stored file, and the file size divided by the record width all equal the number of samples sent. That holds on any hardware."
- mistake: "Trusting the ingest counter alone as proof that samples were stored"
  fix: "A counter bumped in the request handler proves the door counted the sample, not that it reached disk in a readable form. Read it back a different way -- scan the stored file and divide its size by the record width -- and require all three numbers to agree. Two independent read paths agreeing with the write path is the evidence; one counter is a claim."
- mistake: "Reaching for compression before the layout is correct"
  fix: "Gorilla-style delta-of-delta and XOR encoding is a large space win, but it is an optimization of the per-series, time-ordered layout, not a substitute for getting that layout right. Build the fixed-width version first, prove it stores and scans correctly, and only then compress -- otherwise you are debugging an encoder and a storage model at the same time, and the file size no longer tells you anything you can check by eye."
```
