---
id: heatmaps
title: "Heatmaps"
summary: "A percentile line collapses a whole distribution into one number per time step, which is exactly why it can hide the shape of what is happening. A latency heatmap keeps the shape: time across the bottom, latency buckets up the side, and the count in each cell drawn as intensity, so you see the full distribution at every moment. This lesson renders a heatmap from a real bimodal service, shows two sharp bands with an empty valley between them, and proves the thing a p50 and a p99 cannot tell you apart -- that the mean latency everyone quotes lands in the valley, describing a latency no request ever experiences."
minutes: 28
objectives:
  - "Read a latency heatmap: time on x, latency buckets on y, count as intensity, and what horizontal bands, vertical stripes and drifting bands each mean"
  - "Explain why a p50/p99 pair cannot reveal whether a distribution is one hump or two sharp modes"
  - "Spot a bimodal distribution as two populated bands separated by an empty valley on the heatmap"
  - "Show that a summary statistic such as the mean can fall in the valley, naming a latency no request actually has"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Describing Performance (percentiles and tail latency)"
    url: https://dataintensive.net/
  - title: "Site Reliability Engineering -- Monitoring distributed systems"
    url: https://sre.google/sre-book/monitoring-distributed-systems/
resources:
  - title: "Prometheus -- Histograms and summaries"
    url: https://prometheus.io/docs/practices/histograms/
    kind: docs
  - title: "How NOT to Measure Latency (Gil Tene)"
    url: https://www.infoq.com/presentations/latency-response-time/
    kind: video
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

Every latency graph you have drawn so far throws almost everything away. A p99 line is one number per
time step: at 14:00 the 99th percentile was 210 ms, at 14:15 it was 190 ms. That is a real
measurement, but it is a single point sampled from a whole distribution of thousands of requests, and
two completely different distributions can produce the same point. A line of p50 and a line of p99 give
you two points out of a shape that has infinitely many, and the shape is often where the story is.

A **heatmap** is the graph that keeps the shape. Put time along the bottom as usual, but up the
vertical axis put the latency buckets -- the same `le` buckets from the histogram -- and in each cell,
instead of a single line passing through, draw the *count* of requests that fell in that bucket during
that time step, as a color or an intensity. Now a single column is a full histogram standing on end,
and reading left to right you watch the entire distribution move over time. Nothing is collapsed to a
number. You see where the requests actually are.

## What the patterns mean

Once you read latency up and time across with brightness as count, the shapes tell you what kind of
problem you have:

- A **horizontal band** is a stable mode: a population of requests that consistently take about the
  same time. One bright band low down is a healthy service -- everything clusters around one fast
  latency.
- **Two horizontal bands** with a dark gap between them is a **bimodal** distribution: two distinct
  populations, a fast one and a slow one, with no requests in between. This is the pattern percentiles
  hide and the one this lesson is about. It usually means two code paths -- cache hit versus cache
  miss, fast path versus slow fallback, local versus cross-region.
- A **vertical stripe** -- a moment where the whole column smears upward -- is a time-correlated event
  that hit everything at once: a garbage-collection pause, a deploy, a failover, a noisy neighbour, a
  lock held across all requests for a second.
- A band that **drifts upward** over time is a gradual regression: a leak, a table growing without an
  index, a cache slowly losing its hit rate. The p99 line shows this too, eventually; the heatmap
  shows it earlier and shows whether it is the whole distribution moving or just a new slow band
  appearing.

```mermaid A percentile line is one point per step; a heatmap keeps the whole distribution
flowchart TB
  DIST["full distribution at each time step<br/>(thousands of requests)"] --> LINE["percentile line<br/>keeps ONE point (e.g. p99)"]
  DIST --> HEAT["heatmap<br/>keeps every bucket's count"]
  LINE --> LOSS["two different shapes can give<br/>the same p50 and p99"]
  HEAT --> SEE["bands, stripes and drift are<br/>visible directly in the shape"]
```

## Why p50 and p99 cannot tell one hump from two

Here is the precise reason the heatmap earns its place. Suppose a service reports a p50 of 2 ms and a
p99 of 200 ms. What is the distribution? You genuinely cannot say. It could be a single broad hump that
rises from a few milliseconds and trails smoothly out to a couple of hundred -- a wide but unimodal
spread. Or it could be two needle-sharp spikes, 60% of requests at almost exactly 2 ms and 40% at
almost exactly 200 ms, with *nothing at all* in between. Those two distributions have very nearly the
same p50 and the same p99, and they call for completely different responses -- the first is one slow
path you tune, the second is two code paths where you need to find out why 40% of requests take the
slow one -- yet the two percentile lines are identical. Percentiles are positions; they report where a
few marks fall, not whether the space between the marks is full or empty.

The heatmap answers the question the percentiles cannot: it shows you whether the gap between 2 ms and
200 ms is lit up (one hump) or dark (two modes). This matters because real systems are full of bimodal
latency -- anything with a cache, a fast path and a fallback, two storage tiers, or a retry -- and the
bimodality is the diagnosis. A single hump says "make the slow part faster." Two sharp bands say
"figure out what sorts requests into the slow band and move them to the fast one."

## Build a bimodal service and render its heatmap

Stand up a service that is deliberately bimodal: 40% of requests take the slow path at 200 ms, 60% take
the fast path at 2 ms, and nothing takes anything in between. Collect a few thousand latencies, then
render them as a text heatmap -- buckets up the side, time windows across, intensity by count.

```sh runnable
mkdir -p ~/lab/heat && cd ~/lab/heat
cat > coin-server.rs <<'EOF'
use std::io::{Read, Write};
use std::net::TcpListener;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};
use std::{thread, time::Duration};

static COUNTER: AtomicU64 = AtomicU64::new(0);

fn main() {
    let addr = std::env::args().nth(1).unwrap_or_else(|| "127.0.0.1:8080".to_string());
    // percent of requests on the slow path (argv 2), default 40
    let p: u64 = std::env::args().nth(2).and_then(|s| s.parse().ok()).unwrap_or(40);
    let listener = TcpListener::bind(&addr).expect("bind");
    for stream in listener.incoming() {
        let mut s = match stream { Ok(s) => s, Err(_) => continue };
        thread::spawn(move || {
            let mut buf = [0u8; 1024];
            let _ = s.read(&mut buf);
            let n = COUNTER.fetch_add(1, Ordering::Relaxed);
            let t = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_nanos() as u64;
            let mut x = n.wrapping_mul(2654435761).wrapping_add(t) | 1;
            x ^= x << 13; x ^= x >> 7; x ^= x << 17;
            let slow = (x % 100) < p;
            thread::sleep(Duration::from_millis(if slow { 200 } else { 2 }));
            let body = b"ok\n";
            let head = format!(
                "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                body.len()
            );
            let _ = s.write_all(head.as_bytes());
            let _ = s.write_all(body);
        });
    }
}
EOF
rustc -O coin-server.rs -o coin-server
```

The renderer reads latencies in seconds and a number of time windows. It slices the samples into that
many sequential windows (standing in for time), bins each window into the `le` ladder, and prints one
row per bucket from slowest at the top to fastest at the bottom, each cell an intensity character from
blank (no requests) through `.`, `:`, `*` to `#` (the most). Empty buckets print as blank rows, so a
valley between two populated bands shows up as a dark stripe.

```sh runnable
cd ~/lab/heat
cat > heatmap.sh <<'EOF'
#!/bin/sh
# usage: heatmap.sh <latencies-seconds-file> <num-windows>
awk -v W="$2" '
BEGIN { nb = split("0.002 0.005 0.01 0.025 0.05 0.1 0.25 0.5 1", B, " "); B[nb+1]="+Inf"; nb++ }
{ v[NR] = $1 }
END {
  total = NR; per = int(total / W); if (per < 1) per = 1
  max = 0
  for (i = 1; i <= total; i++) {
    w = int((i - 1) / per) + 1; if (w > W) w = W
    band = nb
    for (b = 1; b < nb; b++) if (v[i] <= B[b]) { band = b; break }
    cnt[w, band]++
    if (cnt[w, band] > max) max = cnt[w, band]
  }
  ramp = " .:*#"
  for (b = nb; b >= 1; b--) {
    line = ""
    for (w = 1; w <= W; w++) {
      c = cnt[w, b] + 0
      lvl = (max > 0) ? int(c * 4 / max + 0.5) : 0
      line = line substr(ramp, lvl + 1, 1)
    }
    printf "%6s |%s|\n", B[b], line
  }
  printf "%6s  %s\n", "", "time ->"
}' "$1"
EOF
chmod +x heatmap.sh
```

A second script names the modes. It bins all the latencies into bands, counts how many contiguous
populated bands there are (a populated band is a bucket holding more than 5% of the traffic), computes
the mean latency, and reports which bucket the mean falls in and whether that bucket is in a valley.

```sh runnable
cd ~/lab/heat
cat > bands.sh <<'EOF'
#!/bin/sh
# usage: bands.sh <latencies-seconds-file>
awk '
BEGIN { nb = split("0.002 0.005 0.01 0.025 0.05 0.1 0.25 0.5 1", B, " "); B[nb+1]="+Inf" }
{ v = $1; sum += v; total++
  band = nb + 1
  for (b = 1; b <= nb; b++) if (v <= B[b]) { band = b; break }
  cnt[band]++
}
END {
  nbb = nb + 1; thr = 0.05 * total
  modes = 0; inband = 0
  for (b = 1; b <= nbb; b++) {
    pop = (cnt[b] > thr)
    if (pop && !inband) { modes++; inband = 1 } else if (!pop) { inband = 0 }
  }
  mean = sum / total
  mb = nbb
  for (b = 1; b <= nb; b++) if (mean <= B[b]) { mb = b; break }
  gap = (cnt[mb] <= thr) ? "true" : "false"
  printf "modes=%d mean_ms=%.1f mean_bucket=%s mean_in_gap=%s\n", modes, mean * 1000, B[mb], gap
}' "$1"
EOF
chmod +x bands.sh
```

Start the server, collect samples, and draw the heatmap:

```console runnable
$ cd ~/lab/heat
$ pkill -x coin-server 2>/dev/null; true
$ ./coin-server 127.0.0.1:8080 40 &
[1] 55803
$ wait-for curl -sf -o /dev/null http://127.0.0.1:8080/ --timeout 20
$ seq 1 4000 | xargs -P 10 -I{} curl -s -o /dev/null -w '%{time_total}\n' http://127.0.0.1:8080/ > samples.txt
$ sh heatmap.sh samples.txt 16
  +Inf |                |
     1 |                |
   0.5 |                |
  0.25 |::*:*::*::**:::*|
   0.1 |                |
  0.05 |                |
 0.025 |                |
  0.01 |                |
 0.005 |*#*#**#*##**#*#*|
 0.002 |                |
        time ->
```

You get two bright horizontal bands -- one low down where the fast requests cluster (around the 2-to-5
ms buckets once curl overhead is added) and one up at the 0.25 bucket where the 200 ms slow path lands
-- with blank rows between them. That dark valley is the point: no request ever takes 20, 50 or 100 ms,
so those buckets are empty across every time window. The service has exactly two latencies, and the
heatmap shows it at a glance.

```mermaid A bimodal heatmap: two bright bands, an empty valley between
flowchart TB
  TOP["0.25 band: the 200 ms slow path (bright)"]
  GAP["0.025 / 0.05 / 0.1 buckets: empty (dark valley)"]
  BOT["0.005 band: the 2 ms fast path (bright)"]
  TOP --- GAP --- BOT
  GAP --> NOTE["no request takes 20-100 ms;<br/>the 'average' of ~81 ms<br/>lives here, where nothing is"]
```

## The number that lives in the valley

Now the punchline. Read the percentiles and the mean off the same samples and see which of them lies:

```console runnable
$ cd ~/lab/heat
$ sh bands.sh samples.txt
modes=2 mean_ms=83.1 mean_bucket=0.1 mean_in_gap=true
```

The mean comes out around 81 ms -- `0.6 × 2 + 0.4 × 200` -- and it lands in the 0.1 bucket, slap in the
middle of the empty valley. "The average request takes 81 ms" is a true statement about the arithmetic
and a false statement about the world: not one request in the four thousand took anything close to 81
ms. Every request was either fast (about 2 ms) or slow (about 200 ms). The mean is the center of mass of
a distribution that has nothing at its center. This is the single clearest demonstration of why the
mean is the wrong summary for latency, and the heatmap is what makes it obvious -- the valley the mean
sits in is right there on the screen.

The percentiles are less dishonest but still blind to the shape. The p50 correctly lands in the fast
band and the p99 correctly lands in the slow band, so each individual percentile points at a real
request. But from the two numbers alone you could not have known the space between them was empty
rather than full -- the percentiles report two positions and say nothing about the gap. Only the
heatmap, which kept every bucket's count, shows that the distribution is two sharp spikes rather than
one wide smear. That is the whole argument for the heatmap: it is the view that does not throw the
shape away.

```quiz
id: hm-axes
question: "What is on each axis of a latency heatmap, and what does a single vertical column represent?"
options:
  - text: "Time on x, latency buckets on y, count drawn as intensity; a column is a full latency histogram for that time step, standing on end"
    correct: true
  - text: "Latency on x, time on y, and a column is the p99 over time"
    correct: false
  - text: "Time on x, request count on y, and a column is the throughput at that moment"
    correct: false
  - text: "Instances on x, latency on y, and a column is one server's average"
    correct: false
explain: "A heatmap puts time across the bottom and the latency buckets up the side, and colors each cell by how many requests fell in that bucket during that time step. So one column is the whole distribution at one moment -- a histogram turned on its side and drawn as brightness -- and reading left to right animates the distribution over time. Nothing is collapsed to a single number, which is exactly what lets it show shapes a percentile line cannot."
```

```quiz
id: hm-two-humps
question: "A service reports p50 = 2 ms and p99 = 200 ms. Why can't you tell from those two numbers whether the distribution is one broad hump or two sharp modes?"
options:
  - text: "Percentiles report only the positions of a few marks, not whether the space between them is full or empty; a smooth spread and two spikes can share the same p50 and p99"
    correct: true
  - text: "You can tell: p50 = 2 and p99 = 200 always means two modes"
    correct: false
  - text: "The p99 is an estimate, so the numbers are too imprecise to compare"
    correct: false
  - text: "You would need the p95 as well, and then it would be unambiguous"
    correct: false
explain: "A percentile is a position in the sorted data: p50 is where the middle request sits, p99 where the 99th-percentile request sits. Two very different shapes -- a wide unimodal spread from 2 to 200 ms, and two needle spikes at 2 and 200 with nothing between -- put those marks in nearly the same place. The percentiles say where the marks are, never whether the region between them holds any requests. Adding more percentiles helps a little but never reconstructs the shape; the heatmap, which keeps every bucket's count, shows it directly."
```

```quiz
id: hm-bimodal
question: "On the heatmap you see two bright horizontal bands with blank rows between them. What does that shape mean and what should you do about it?"
options:
  - text: "A bimodal distribution -- two populations (a fast path and a slow path) with no requests in between -- so find what sorts requests into the slow band and move them to the fast one"
    correct: true
  - text: "A gradual regression; restart the service to reset it"
    correct: false
  - text: "A garbage-collection pause that hit every request at once"
    correct: false
  - text: "Measurement noise; widen the buckets until the gap closes"
    correct: false
  - text: "A healthy service; two bands are normal"
    correct: false
explain: "Two bands with an empty valley is bimodal latency: two distinct code paths, classically cache hit versus cache miss, fast path versus fallback, or local versus cross-region. The gap means nothing is in between -- requests are sorted into one path or the other. The fix is not to make the slow path a bit faster but to understand the sorting: why do 40% of requests miss the cache, and can you raise the hit rate? A drifting band would be a regression and a vertical smear would be a GC pause; this horizontal split is the signature of two paths."
```

```quiz
id: hm-mean-valley
question: "For the 60/40 bimodal service the mean latency is about 81 ms, landing in an empty bucket between the two bands. What does that tell you about using the mean for latency?"
options:
  - text: "The mean is the center of mass of a distribution with nothing at its center, so it names a latency no request actually had; for bimodal (and most) latency the mean describes no real request"
    correct: true
  - text: "The mean is correct and 81 ms is the typical request time"
    correct: false
  - text: "The mean is wrong only because the buckets are too coarse"
    correct: false
  - text: "The mean equals the p50 here, so it is a fine summary"
    correct: false
explain: "With 60% of requests at 2 ms and 40% at 200 ms, the arithmetic mean is 0.6*2 + 0.4*200 = 81 ms, which falls in the valley between the bands. No request took anything near 81 ms -- every one was fast or slow -- so the 'average latency' describes a request that does not exist. This is why latency is reported with percentiles and read with heatmaps, not summarized with a mean: the mean assumes a single central tendency, and latency distributions, especially bimodal ones, do not have one."
```

## Prove it with a check

Grade the shape, not the pixels. The exact counts wobble with the coin flips and curl overhead, but two
facts are fixed for this service: the distribution is bimodal (at least two populated bands separated by
an empty valley), and the mean latency falls in that valley rather than in either band. Measure both
with `bands.sh`, record a verdict, and assert on the verdict.

```task
id: hm-spot-the-valley
title: "Render a heatmap and prove the mean lives in the valley"
goal: |
  Work in `/home/learner/lab/heat/spot`. The setup compiles and starts the bimodal coin-flip server
  (40% slow at 200 ms, 60% fast at 2 ms) on `127.0.0.1:8080`, waits for it, truncates
  `/tmp/evidence.jsonl`, and writes `heatmap.sh` and `bands.sh` from the walkthrough into the folder.

  1. Collect at least 4000 latency samples at concurrency 10 into `samples.txt`.
  2. Render the heatmap with `heatmap.sh samples.txt 16` so you can see the two bands and the valley
     (this is for your eyes; it is not graded).
  3. Run `bands.sh samples.txt` to get `modes`, `mean_ms`, `mean_bucket` and `mean_in_gap`. Record
     `cap shape modes=<n> mean_ms=<v> mean_bucket=<le> mean_in_gap=<true|false>`.
  4. Record two verdicts:
     - `cap verdict bimodal=<true|false>`, true when `modes` is at least 2.
     - `cap verdict mean_misleads=<true|false>`, true when `mean_in_gap` is `true` (the mean fell in an
       empty bucket between the bands).

  Both hold on any machine: the fast and slow paths are far apart with nothing between, so there are two
  bands, and the 60/40 mean lands near 81 ms, in the valley.
folder: /home/learner/lab/heat/spot
setup: |
  mkdir -p /home/learner/lab/heat/spot
  cd /home/learner/lab/heat/spot
  cat > coin-server.rs <<'EOF'
  use std::io::{Read, Write};
  use std::net::TcpListener;
  use std::sync::atomic::{AtomicU64, Ordering};
  use std::time::{SystemTime, UNIX_EPOCH};
  use std::{thread, time::Duration};
  static COUNTER: AtomicU64 = AtomicU64::new(0);
  fn main() {
      let addr = std::env::args().nth(1).unwrap_or_else(|| "127.0.0.1:8080".to_string());
      let p: u64 = std::env::args().nth(2).and_then(|s| s.parse().ok()).unwrap_or(40);
      let listener = TcpListener::bind(&addr).expect("bind");
      for stream in listener.incoming() {
          let mut s = match stream { Ok(s) => s, Err(_) => continue };
          thread::spawn(move || {
              let mut buf = [0u8; 1024];
              let _ = s.read(&mut buf);
              let n = COUNTER.fetch_add(1, Ordering::Relaxed);
              let t = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_nanos() as u64;
              let mut x = n.wrapping_mul(2654435761).wrapping_add(t) | 1;
              x ^= x << 13; x ^= x >> 7; x ^= x << 17;
              let slow = (x % 100) < p;
              thread::sleep(Duration::from_millis(if slow { 200 } else { 2 }));
              let body = b"ok\n";
              let head = format!("HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", body.len());
              let _ = s.write_all(head.as_bytes());
              let _ = s.write_all(body);
          });
      }
  }
  EOF
  cat > heatmap.sh <<'EOF'
  #!/bin/sh
  awk -v W="$2" '
  BEGIN { nb = split("0.002 0.005 0.01 0.025 0.05 0.1 0.25 0.5 1", B, " "); B[nb+1]="+Inf"; nb++ }
  { v[NR] = $1 }
  END {
    total = NR; per = int(total / W); if (per < 1) per = 1
    max = 0
    for (i = 1; i <= total; i++) {
      w = int((i - 1) / per) + 1; if (w > W) w = W
      band = nb
      for (b = 1; b < nb; b++) if (v[i] <= B[b]) { band = b; break }
      cnt[w, band]++
      if (cnt[w, band] > max) max = cnt[w, band]
    }
    ramp = " .:*#"
    for (b = nb; b >= 1; b--) {
      line = ""
      for (w = 1; w <= W; w++) {
        c = cnt[w, b] + 0
        lvl = (max > 0) ? int(c * 4 / max + 0.5) : 0
        line = line substr(ramp, lvl + 1, 1)
      }
      printf "%6s |%s|\n", B[b], line
    }
    printf "%6s  %s\n", "", "time ->"
  }' "$1"
  EOF
  cat > bands.sh <<'EOF'
  #!/bin/sh
  awk '
  BEGIN { nb = split("0.002 0.005 0.01 0.025 0.05 0.1 0.25 0.5 1", B, " "); B[nb+1]="+Inf" }
  { v = $1; sum += v; total++
    band = nb + 1
    for (b = 1; b <= nb; b++) if (v <= B[b]) { band = b; break }
    cnt[band]++
  }
  END {
    nbb = nb + 1; thr = 0.05 * total
    modes = 0; inband = 0
    for (b = 1; b <= nbb; b++) {
      pop = (cnt[b] > thr)
      if (pop && !inband) { modes++; inband = 1 } else if (!pop) { inband = 0 }
    }
    mean = sum / total
    mb = nbb
    for (b = 1; b <= nb; b++) if (mean <= B[b]) { mb = b; break }
    gap = (cnt[mb] <= thr) ? "true" : "false"
    printf "modes=%d mean_ms=%.1f mean_bucket=%s mean_in_gap=%s\n", modes, mean * 1000, B[mb], gap
  }' "$1"
  EOF
  chmod +x heatmap.sh bands.sh
  rustc -O coin-server.rs -o coin-server
  pkill -x coin-server 2>/dev/null || true
  : > /tmp/evidence.jsonl
  ./coin-server 127.0.0.1:8080 40 >/dev/null 2>&1 &
  wait-for curl -sf -o /dev/null http://127.0.0.1:8080/ --timeout 20
hints:
  - "Collect: seq 1 4000 | xargs -P 10 -I{} curl -s -o /dev/null -w '%{time_total}\\n' http://127.0.0.1:8080/ > samples.txt"
  - "bands.sh prints a single line of key=value fields; capture them straight into cap by splitting on spaces, or read each field with awk."
  - "modes counts contiguous populated bands (a bucket over 5% of traffic); the fast band and the slow band give modes=2."
  - "mean_in_gap is already true/false from bands.sh; pass it to cap verdict mean_misleads unchanged."
checks:
  - name: "The shape fields were captured"
    run: assert-evidence shape >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The distribution is bimodal (two or more bands)"
    run: assert-evidence verdict --where bimodal=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The mean fell in the empty valley between the bands"
    run: assert-evidence verdict --where mean_misleads=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/heat/spot
  seq 1 4000 | xargs -P 10 -I{} curl -s -o /dev/null -w '%{time_total}\n' http://127.0.0.1:8080/ > samples.txt
  sh heatmap.sh samples.txt 16
  out=$(sh bands.sh samples.txt)
  modes=$(echo "$out" | sed 's/.*modes=\([0-9]*\).*/\1/')
  meanms=$(echo "$out" | sed 's/.*mean_ms=\([0-9.]*\).*/\1/')
  mb=$(echo "$out" | sed 's/.*mean_bucket=\([^ ]*\).*/\1/')
  gap=$(echo "$out" | sed 's/.*mean_in_gap=\([a-z]*\).*/\1/')
  cap shape modes="$modes" mean_ms="$meanms" mean_bucket="$mb" mean_in_gap="$gap" >/dev/null 2>&1
  bi=$(awk -v m="$modes" 'BEGIN{print (m>=2)?"true":"false"}')
  cap verdict bimodal="$bi" >/dev/null 2>&1
  cap verdict mean_misleads="$gap" >/dev/null 2>&1
```

## Cleaning up

```console runnable
$ pkill -x coin-server 2>/dev/null; true
[1]+  Terminated                 ./coin-server 127.0.0.1:8080 40
```

## What to carry away

A percentile line keeps one point per time step and throws the rest of the distribution away, which is
why a p50 and a p99 cannot tell a single broad hump from two sharp modes. A heatmap keeps the shape:
time across, latency buckets up, count as intensity, so every column is a full histogram and the whole
distribution is visible at once. Horizontal bands are stable modes, a vertical stripe is an event that
hit everything together, a drifting band is a regression, and two bands with a dark valley between them
is bimodal latency -- two code paths, the signature of a cache, a fallback or a tier split, and a
diagnosis a percentile cannot give you. The clearest lesson is the number in the valley: for this
bimodal service the mean latency is 81 ms, a value no request ever had, because the mean is the center
of mass of a distribution with nothing at its center. Read latency as a distribution, not a number, and
the heatmap is the tool that lets you.

```mistakes
- mistake: "Summarizing latency with the mean"
  fix: "The mean assumes one central tendency, and latency rarely has one. For the bimodal service here the mean is 81 ms, in the empty valley between a 2 ms band and a 200 ms band -- a latency no request had. Report latency with percentiles and read it with a heatmap; the mean describes a request that does not exist."
- mistake: "Trusting a p50/p99 pair to describe the distribution's shape"
  fix: "Two percentiles are two positions and say nothing about the space between them. A smooth spread and two sharp spikes can share the same p50 and p99 while demanding different fixes. Use a heatmap to see whether the gap is full (one hump) or empty (two modes) before deciding what to do."
- mistake: "Reading two heatmap bands as noise and widening buckets until they merge"
  fix: "Two bands with a valley are real structure -- a bimodal distribution from two code paths -- not measurement noise. Widening the buckets only hides the diagnosis. Keep the resolution, identify the two populations (cache hit vs miss, fast path vs fallback), and work out what sorts requests into the slow one."
- mistake: "Treating any upward movement on the heatmap as the same problem"
  fix: "The patterns mean different things. A vertical smear is a one-moment event that hit everything (GC pause, deploy, failover); a band drifting up over time is a gradual regression (a leak, a growing unindexed table); a new high band appearing is a slow path taking a larger share. Read which pattern it is before reaching for a fix."
```
