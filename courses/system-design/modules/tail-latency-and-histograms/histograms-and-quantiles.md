---
id: histograms-and-quantiles
title: "Histograms and quantiles"
summary: "A production metrics pipeline does not keep your latencies; it keeps a histogram -- a set of cumulative bucket counters with an le label, plus a sum and a count -- and reads quantiles out of it with a formula that interpolates inside a bucket. This lesson builds a real Prometheus-style exposition from a live service, computes histogram_quantile the way Prometheus does, and then proves the one rule everyone breaks: you cannot average quantiles across instances. You recover a fleet quantile by summing the histograms by le and reading the quantile off the sum, never by averaging the per-instance p99s, and the lesson measures how far that mistake throws you off."
minutes: 32
objectives:
  - "Read a Prometheus histogram exposition: cumulative _bucket{le} counters, _sum and _count, and why the buckets are cumulative"
  - "Compute histogram_quantile the way Prometheus does, with linear interpolation inside the crossing bucket, and name where the interpolation and the +Inf bucket cost you accuracy"
  - "Write the PromQL that turns a counter histogram into a live quantile: histogram_quantile over rate() of the buckets"
  - "Explain why averaging per-instance quantiles is wrong, and recover a fleet quantile by summing histograms by le"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Describing Performance (percentiles and tail latency)"
    url: https://dataintensive.net/
  - title: "Site Reliability Engineering -- Monitoring distributed systems"
    url: https://sre.google/sre-book/monitoring-distributed-systems/
resources:
  - title: "Prometheus -- Histograms and summaries"
    url: https://prometheus.io/docs/practices/histograms/
    kind: docs
    note: "The histogram_quantile function, the le label, and why a histogram is the mergeable form."
  - title: "Prometheus -- Metric types: histogram"
    url: https://prometheus.io/docs/concepts/metric_types/#histogram
    kind: docs
  - title: "How NOT to Measure Latency (Gil Tene)"
    url: https://www.infoq.com/presentations/latency-response-time/
    kind: video
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

The previous part taught what a histogram is: a set of bucket counts you read a percentile out of by
walking the cumulative total until it crosses the mark. This lesson is about the form that idea takes
the moment it leaves your laptop and becomes a metric a monitoring system scrapes, aggregates across a
fleet, and graphs. That form is specific, it has sharp edges, and almost everyone who uses it gets one
thing wrong. The goal here is that you never get that thing wrong.

A production metrics system -- Prometheus is the one we will speak in, because it set the conventions
everyone else copied -- does not store your request latencies. It stores a **histogram**: a handful of
counters, one per bucket, each counting how many requests were *at or below* a boundary, plus a
running sum of all the latencies and a running count of all the requests. Those counters are scraped
every few seconds and that is all the monitoring system ever sees. Every latency graph, every p99
alert, every dashboard is computed from those counters. So the first job is to read them exactly.

## The exposition format

A Prometheus histogram named `http_request_duration_seconds` shows up on a service's `/metrics` page
as a family of lines:

```
http_request_duration_seconds_bucket{le="0.005"} 9120
http_request_duration_seconds_bucket{le="0.01"}  9400
http_request_duration_seconds_bucket{le="0.025"} 9800
http_request_duration_seconds_bucket{le="0.1"}   9900
http_request_duration_seconds_bucket{le="0.25"}  9990
http_request_duration_seconds_bucket{le="+Inf"}  10000
http_request_duration_seconds_sum   143.7
http_request_duration_seconds_count 10000
```

Three things make this different from the raw bucket counts of the previous part, and each one matters.

**The counts are cumulative.** The `le` label means *less than or equal to*. The line
`le="0.025"} 9800` does not say 9800 requests were between 0.01 and 0.025 seconds; it says 9800
requests were at or below 0.025 seconds, including every request already counted in the smaller
buckets. Each bucket is a counter of everything that far and faster. The number in any single bucket
between two boundaries is a subtraction: `9800 - 9400 = 400` requests fell in the 0.01-to-0.025 band.
Buckets are cumulative because it makes the quantile a single pass and makes the metric mergeable,
which is the whole point of the lesson.

**There is always a `+Inf` bucket, and it equals the count.** The last bucket catches everything,
however slow, so its value is the total number of observations -- the same number the `_count` line
carries. A request that took ten seconds still lands in `+Inf`; nothing is ever dropped. That also
means the slowest finite boundary you configured is the finest the histogram can ever resolve the tail
to. If your largest finite bucket is `le="0.25"` and a flood of requests takes two seconds, the
histogram knows only *more than 0.25s*, and no quantile can tell you more than that.

**The sum and count are their own counters.** `_sum` is every latency added up, `_count` is how many
there were, and `_sum / _count` is the mean. You get the mean for free, and you should mostly ignore
it -- the mean is exactly the number that hides the tail these buckets exist to show.

```mermaid A Prometheus histogram is cumulative counters plus a sum and a count
flowchart LR
  REQ["each request's latency"] --> OBS["observe()"]
  OBS --> B["every _bucket{le>=latency}<br/>counter += 1"]
  OBS --> S["_sum += latency"]
  OBS --> C["_count += 1"]
  B --> SCRAPE["/metrics scrape<br/>every ~15s"]
  S --> SCRAPE
  C --> SCRAPE
  SCRAPE --> TSDB["monitoring stores the<br/>counters, never your samples"]
```

## histogram_quantile, exactly

To read a quantile off those cumulative counters, Prometheus uses the function `histogram_quantile(φ,
buckets)`. It does what you did by hand in the last part -- find the bucket where the cumulative count
crosses φ of the total -- and then does one thing more: it **interpolates linearly inside that
bucket** instead of reporting the bucket boundary. That extra step is worth understanding, because it
is both why the number looks precise and where its error comes from.

The rule is: let the target rank be `φ × total`. Walk the buckets by ascending `le` to the first one
whose cumulative count reaches that rank. Call that bucket's boundary `upper` and its cumulative count
`count_upper`; call the previous bucket's boundary `lower` (0 if there is none) and its cumulative
count `count_lower`. Then

```
quantile = lower + (upper - lower) × (rank - count_lower) / (count_upper - count_lower)
```

It is assuming the samples inside the crossing bucket are spread evenly between `lower` and `upper`
and picking the point that fraction of the way across. That assumption is usually wrong -- latencies
clump -- so the interpolated value is an estimate whose error is the width of the bucket, exactly the
imprecision the previous part warned about, now with a decimal point that makes it look exact. The
narrower your buckets where the quantile lands, the smaller the lie.

There is one more edge, and it bites people during incidents: if the crossing bucket is `+Inf`, there
is no finite `upper` to interpolate to, so Prometheus returns the largest finite boundary instead. A
p99 reported as exactly your biggest bucket boundary -- `0.25` on the dot, pinned there across a whole
outage -- is not a precise p99; it is the histogram telling you the real p99 is somewhere past the top
of the scale and it cannot see where. When you see a quantile sitting flat on a round bucket number,
distrust it and add a higher bucket.

```mermaid The quantile lands in the bucket where the cumulative count first crosses the rank
flowchart TB
  R["rank = phi * total"] --> W["walk buckets by ascending le"]
  W --> X["first bucket with cum count >= rank"]
  X --> I["interpolate: lower + (upper-lower)*(rank-count_lower)/(count_upper-count_lower)"]
  X --> INF{"is that bucket +Inf?"}
  INF -->|yes| CLAMP["return the largest finite le<br/>(true quantile is off the top of the scale)"]
  INF -->|no| I
```

## Build one from a live service and read it

Enough prose. Stand up a service with a known bimodal latency -- 2% of requests slow at 200 ms, the
rest fast at 2 ms -- collect real latencies, turn them into a Prometheus exposition, and read the
quantiles off it with a faithful reimplementation of `histogram_quantile`.

```sh runnable
mkdir -p ~/lab/hq && cd ~/lab/hq
cat > coin-server.rs <<'EOF'
use std::io::{Read, Write};
use std::net::TcpListener;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};
use std::{thread, time::Duration};

static COUNTER: AtomicU64 = AtomicU64::new(0);

fn main() {
    let addr = std::env::args().nth(1).unwrap_or_else(|| "127.0.0.1:8080".to_string());
    let p: u64 = std::env::args().nth(2).and_then(|s| s.parse().ok()).unwrap_or(2);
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

Two small scripts. `prom-hist.sh` reads latencies in seconds and prints a Prometheus histogram
exposition with a fixed ladder of `le` boundaries, counting cumulatively. `hq.sh` reads such an
exposition and a quantile φ and applies the `histogram_quantile` formula above, printing the result in
milliseconds.

```sh runnable
cd ~/lab/hq
cat > prom-hist.sh <<'EOF'
#!/bin/sh
# usage: prom-hist.sh <file-of-latencies-in-seconds>  -> Prometheus histogram exposition
awk '
BEGIN { n = split("0.002 0.005 0.01 0.025 0.05 0.1 0.25 0.5 1", B, " ") }
{ v = $1; sum += v; total++; for (i = 1; i <= n; i++) if (v <= B[i]) cum[i]++ }
END {
  for (i = 1; i <= n; i++) printf "http_request_duration_seconds_bucket{le=\"%s\"} %d\n", B[i], cum[i]+0
  printf "http_request_duration_seconds_bucket{le=\"+Inf\"} %d\n", total
  printf "http_request_duration_seconds_sum %.4f\n", sum
  printf "http_request_duration_seconds_count %d\n", total
}' "$1"
EOF
cat > hq.sh <<'EOF'
#!/bin/sh
# usage: hq.sh <exposition-file> <phi>  -> histogram_quantile in ms (Prometheus interpolation)
awk -v phi="$2" '
/_bucket\{le=/ {
  le = $1; sub(/.*le="/, "", le); sub(/".*/, "", le)
  k++; lab[k] = le; cum[k] = $2
}
END {
  total = cum[k]              # the +Inf bucket holds the count
  rank = phi * total
  prevle = 0; prevc = 0
  for (i = 1; i <= k; i++) {
    if (cum[i] >= rank) {
      if (lab[i] == "+Inf") { printf "%.1f\n", prevle * 1000; exit }   # off the top of the scale
      up = lab[i] + 0
      q = prevle + (up - prevle) * (rank - prevc) / (cum[i] - prevc)
      printf "%.1f\n", q * 1000; exit
    }
    prevle = lab[i] + 0; prevc = cum[i]
  }
}' "$1"
EOF
chmod +x prom-hist.sh hq.sh
```

Start the server, wait for it, and take a few thousand samples:

```console runnable
$ cd ~/lab/hq
$ pkill -x coin-server 2>/dev/null; true
$ ./coin-server 127.0.0.1:8080 2 &
[1] 47297
$ wait-for curl -sf -o /dev/null http://127.0.0.1:8080/ --timeout 20
$ seq 1 4000 | xargs -P 10 -I{} curl -s -o /dev/null -w '%{time_total}\n' http://127.0.0.1:8080/ > samples.txt
```

Turn the samples into a histogram, look at it, then read the median and the tail off it:

```console runnable
$ cd ~/lab/hq
$ sh prom-hist.sh samples.txt | tee metrics.txt
http_request_duration_seconds_bucket{le="0.002"} 0
http_request_duration_seconds_bucket{le="0.005"} 2713
http_request_duration_seconds_bucket{le="0.01"} 3533
http_request_duration_seconds_bucket{le="0.025"} 3715
http_request_duration_seconds_bucket{le="0.05"} 3880
http_request_duration_seconds_bucket{le="0.1"} 3911
http_request_duration_seconds_bucket{le="0.25"} 3999
http_request_duration_seconds_bucket{le="0.5"} 4000
http_request_duration_seconds_bucket{le="1"} 4000
http_request_duration_seconds_bucket{le="+Inf"} 4000
http_request_duration_seconds_sum 43.0405
http_request_duration_seconds_count 4000
$ printf 'p50 = %s ms\n' "$(sh hq.sh metrics.txt 0.50)"
p50 = 4.2 ms
$ printf 'p99 = %s ms\n' "$(sh hq.sh metrics.txt 0.99)"
p99 = 183.5 ms
```

The p50 lands low, interpolated inside the fast band around a few milliseconds; the p99 lands out in
the slow band, because 2% of requests are slow and the 99th percentile is one of them. That is the
same shape as before, but now it came out of six cumulative counters and a formula, which is exactly
what Prometheus does every time it draws the line.

## The PromQL you would actually write

In production the buckets are not a static file; they are counters that only ever go up, scraped over
and over. So you never read a quantile off the raw counter -- you read it off the counter's **rate**,
which turns "total requests ever" into "requests per second in the recent window" and, applied to the
buckets, gives you the shape of the *recent* traffic rather than all of history. The expression is:

```
histogram_quantile(0.99, rate(http_request_duration_seconds_bucket[5m]))
```

Read it inside out. `rate(..._bucket[5m])` takes each per-`le` counter and computes its per-second
increase over the last five minutes, producing one value per bucket -- a fresh histogram of just the
last five minutes of traffic. `histogram_quantile(0.99, ...)` then runs the formula above over those
per-`le` values. The `rate` is what keeps the quantile reacting to now instead of being dragged down
by hours of old fast requests, and it is why a counter that resets when the process restarts does not
corrupt the number -- `rate` is counter-reset aware. Leaving the `rate` out is the most common PromQL
mistake with histograms: you get a quantile over all of history, which barely moves and never alerts.

## The rule everyone breaks: you cannot average quantiles

Here is the thing to take from this lesson above all else. You run ten instances of a service. Each
exports its own histogram and each can report its own p99. The fleet p99 -- the p99 a user actually
experiences -- is **not** the average of the ten per-instance p99s. It is not any function of the ten
p99s. A quantile is a position in a distribution, and you cannot combine positions by averaging them;
you have to combine the distributions and find the position in the combined one.

With histograms that combination is trivial and that is the entire reason the histogram is the unit of
storage: the buckets are cumulative counters, so you **sum them by `le`** and read the quantile off
the sum.

```
histogram_quantile(0.99, sum by (le) (rate(http_request_duration_seconds_bucket[5m])))
```

The `sum by (le)` merges every instance's histograms into one fleet histogram -- the `le="0.25"`
counters from all ten instances add up into a single `le="0.25"` for the fleet -- and then the
quantile is read off that. Drop the `sum by (le)` and you get a quantile per instance; `avg()` those
and you get a number that means nothing. The difference is not academic. When one instance is
overloaded and the rest are idle, averaging the quantiles hides the overloaded instance's tail behind
nine healthy medians, and the number you alert on stays green while a tenth of your users are timing
out.

```mermaid To get a fleet quantile, merge the histograms, never the quantiles
flowchart TB
  subgraph wrong["WRONG"]
    A1["instance A p99"] --> AV["avg(p99_A, p99_B, ...)"]
    B1["instance B p99"] --> AV
    AV --> M["a meaningless number"]
  end
  subgraph right["RIGHT"]
    A2["instance A buckets"] --> SUM["sum by (le)"]
    B2["instance B buckets"] --> SUM
    SUM --> HQ["histogram_quantile(0.99, ...)"]
    HQ --> F["the fleet p99"]
  end
```

Let us put a number on how wrong. Take two instances: a healthy one carrying almost all the traffic,
fast, and an overloaded one carrying a tenth of the traffic but slow on every request. Compute each
instance's p99, average them, then compute the real fleet p99 by summing the buckets -- and watch the
average understate the truth.

```console runnable
$ cd ~/lab/hq
$ cat > inst-a.txt <<'EOF'
http_request_duration_seconds_bucket{le="0.002"} 0
http_request_duration_seconds_bucket{le="0.005"} 10000
http_request_duration_seconds_bucket{le="0.01"} 10000
http_request_duration_seconds_bucket{le="0.025"} 10000
http_request_duration_seconds_bucket{le="0.05"} 10000
http_request_duration_seconds_bucket{le="0.1"} 10000
http_request_duration_seconds_bucket{le="0.25"} 10000
http_request_duration_seconds_bucket{le="0.5"} 10000
http_request_duration_seconds_bucket{le="1"} 10000
http_request_duration_seconds_bucket{le="+Inf"} 10000
http_request_duration_seconds_count 10000
EOF
$ cat > inst-b.txt <<'EOF'
http_request_duration_seconds_bucket{le="0.002"} 0
http_request_duration_seconds_bucket{le="0.005"} 0
http_request_duration_seconds_bucket{le="0.01"} 0
http_request_duration_seconds_bucket{le="0.025"} 0
http_request_duration_seconds_bucket{le="0.05"} 0
http_request_duration_seconds_bucket{le="0.1"} 0
http_request_duration_seconds_bucket{le="0.25"} 1000
http_request_duration_seconds_bucket{le="0.5"} 1000
http_request_duration_seconds_bucket{le="1"} 1000
http_request_duration_seconds_bucket{le="+Inf"} 1000
http_request_duration_seconds_count 1000
EOF
$ paste -d' ' inst-a.txt inst-b.txt | awk '/_bucket/{print $1, $2+$4} !/_bucket/{print}' > fleet.txt
$ printf 'instance A p99 = %s ms\n' "$(sh hq.sh inst-a.txt 0.99)"
instance A p99 = 5.0 ms
$ printf 'instance B p99 = %s ms\n' "$(sh hq.sh inst-b.txt 0.99)"
instance B p99 = 248.5 ms
$ printf 'avg of the two p99s = %s ms\n' "$(awk -v a="$(sh hq.sh inst-a.txt 0.99)" -v b="$(sh hq.sh inst-b.txt 0.99)" 'BEGIN{printf "%.1f", (a+b)/2}')"
avg of the two p99s = 126.8 ms
$ printf 'TRUE fleet p99 (sum by le) = %s ms\n' "$(sh hq.sh fleet.txt 0.99)"
TRUE fleet p99 (sum by le) = 233.5 ms
```

Instance A's p99 is about 5 ms. Instance B's is about 248 ms. Their average is about 127 ms. But the
real fleet p99, read off the summed buckets, is about 233 ms -- because the overloaded instance's
1000 slow requests are a large enough share of the 11000 total that the 99th percentile of the whole
population lands deep in the slow bucket. The average of the quantiles is nearly half the truth. If you
had alerted on `avg(histogram_quantile(...))` you would have been looking at 127 ms while your users
saw 233 ms, and the gap only widens as the imbalance grows.

## A word on native histograms

The classic histogram has one real cost: you choose the `le` boundaries up front, and a quantile that
falls between your boundaries is only as precise as the gap, while boundaries you set too low clamp the
tail at `+Inf`. Prometheus's answer, now stabilising, is the **native (exponential) histogram**: instead
of a fixed ladder it uses exponentially spaced buckets with a configurable resolution, created
automatically, so you get bounded relative error across many orders of magnitude without guessing the
layout -- the HdrHistogram idea from the previous part, native to the metric. The `histogram_quantile`
function reads them the same way, and the aggregation rule is unchanged: you still `sum by (le)` the
distributions and read the quantile off the sum. The mistake this lesson is about does not go away with
better buckets, because it was never about the buckets.

```quiz
id: hq-cumulative
question: "A histogram shows http_request_duration_seconds_bucket{le=\"0.01\"} 9400 and {le=\"0.025\"} 9800. How many requests took between 0.01 and 0.025 seconds?"
options:
  - text: "400 -- the buckets are cumulative, so the band count is the difference 9800 - 9400"
    correct: true
  - text: "9800, the value on the 0.025 bucket, which counts only that band"
    correct: false
  - text: "9400, because the 0.01 bucket already counted the faster ones"
    correct: false
  - text: "Cannot tell without the _sum line"
    correct: false
explain: "The le label means less than or equal to, so each bucket is a counter of every request that far and faster. The 0.025 bucket's 9800 includes all 9400 requests already counted at 0.01 or below, so the number that actually fell in the 0.01-to-0.025 band is the subtraction, 400. Cumulative buckets are what make the quantile a single walk and what make the metric mergeable by summing matching le counters across instances."
```

```quiz
id: hq-interpolate
question: "histogram_quantile reports a p99 of exactly 0.25, which is your largest finite bucket boundary, and it stays pinned there through an incident. What does that most likely mean?"
options:
  - text: "The real p99 is past the top of your bucket ladder; the crossing bucket is +Inf, so Prometheus returns the largest finite boundary and cannot resolve the tail further"
    correct: true
  - text: "The p99 is genuinely 0.25 seconds, measured precisely"
    correct: false
  - text: "The histogram is broken and should be replaced with a summary"
    correct: false
  - text: "Exactly 1% of requests took 0.25 seconds and the rest were faster"
    correct: false
explain: "When the cumulative count does not reach the target rank until the +Inf bucket, there is no finite upper boundary to interpolate toward, so Prometheus returns the largest finite le. A quantile sitting flat on a round bucket boundary is the histogram saying the true value is off the top of its scale. The fix is to add higher buckets so the tail has somewhere to land; until then every quantile above that boundary reads the same clamped number."
```

```quiz
id: hq-rate
question: "Why is the production expression histogram_quantile(0.99, rate(http_request_duration_seconds_bucket[5m])) and not histogram_quantile(0.99, http_request_duration_seconds_bucket)?"
options:
  - text: "The buckets are ever-growing counters; rate() turns them into the recent per-second shape and is counter-reset aware, so the quantile reflects now instead of all history and survives restarts"
    correct: true
  - text: "rate() is required syntax; histogram_quantile rejects raw counters"
    correct: false
  - text: "rate() makes the query faster by reading less data"
    correct: false
  - text: "Without rate() the quantile would be computed per instance instead of fleet-wide"
    correct: false
explain: "A bucket is a monotonic counter of every observation since the process started, so a quantile over the raw counters is a quantile over all of history -- it barely moves and never alerts. rate(..[5m]) computes each bucket's per-second increase over the last five minutes, a fresh histogram of just the recent traffic, and it handles counter resets from restarts. The quantile then describes the window you care about. Forgetting the rate is the most common histogram mistake in PromQL."
```

```quiz
id: hq-average
question: "Ten instances each export a latency histogram. You want the fleet-wide p99. Which is correct?"
options:
  - text: "histogram_quantile(0.99, sum by (le) (rate(bucket[5m]))) -- merge the histograms by le, then read the quantile off the sum"
    correct: true
  - text: "avg(histogram_quantile(0.99, rate(bucket[5m]))) -- take each instance's p99 and average them"
    correct: false
  - text: "max(histogram_quantile(0.99, rate(bucket[5m]))) -- the fleet p99 is the worst instance's p99"
    correct: false
  - text: "histogram_quantile(0.99, avg by (le) (rate(bucket[5m]))) -- average the buckets instead of summing"
    correct: false
explain: "A quantile is a position in a distribution and positions do not average, so no function of the ten per-instance p99s gives the fleet p99. You must combine the distributions, which with cumulative buckets means sum by (le): add each instance's le counters into one fleet histogram and read the quantile off it. Averaging the quantiles hides an overloaded instance behind healthy medians; averaging the buckets instead of summing throws away the traffic weighting. Summing the buckets is the only correct merge, and it is why the histogram, not the quantile, is what gets stored."
```

## Prove it with a check

Grade the invariant, not the wobbly numbers. The exact milliseconds depend on the coin flips, but two
relationships are fixed on any machine. First, the live service's histogram puts the p99 above the
p50 -- the tail is in a slower bucket than the median. Second, and this is the point of the lesson, the
true fleet p99 computed by summing two skewed instances' buckets is materially different from the
average of their two p99s. Build both, record a verdict, assert on the verdict.

```task
id: hq-merge-not-average
title: "Read a quantile off a histogram, then prove averaging quantiles is wrong"
goal: |
  Work in `/home/learner/lab/hq/merge`. The setup compiles and starts the coin-flip server (2% slow)
  on `127.0.0.1:8080`, waits for it, truncates `/tmp/evidence.jsonl`, and writes the `prom-hist.sh`
  and `hq.sh` scripts from the walkthrough plus two fixture expositions, `inst-a.txt` (a healthy
  instance of 10000 fast requests) and `inst-b.txt` (an overloaded instance of 1000 slow requests),
  into the folder.

  Produce two findings:

  1. **Read the live tail.** Collect at least 4000 latency samples at concurrency 10 into `s.txt`,
     build the exposition with `prom-hist.sh`, and read the p50 and p99 off it with `hq.sh`. Record
     `cap live p50_ms=<v> p99_ms=<v>`, then record `cap verdict tail_above_median=<true|false>`,
     true when the p99 is greater than the p50.

  2. **Merge, do not average.** Compute instance A's p99 and instance B's p99 from the two fixtures.
     Average them. Then sum the two expositions bucket by bucket into `fleet.txt` and read the fleet
     p99 off the sum. Record `cap fleet a_p99_ms=<v> b_p99_ms=<v> avg_p99_ms=<v> true_p99_ms=<v>`, then
     record `cap verdict averaging_wrong=<true|false>`, true when the true fleet p99 differs from the
     average of the two p99s by more than 20% of the true value.

  Both verdicts hold on any machine: the slow mode sits above the fast median, and the overloaded
  instance's share drags the true fleet p99 far above the average of the two instance p99s.
folder: /home/learner/lab/hq/merge
setup: |
  mkdir -p /home/learner/lab/hq/merge
  cd /home/learner/lab/hq/merge
  cat > coin-server.rs <<'EOF'
  use std::io::{Read, Write};
  use std::net::TcpListener;
  use std::sync::atomic::{AtomicU64, Ordering};
  use std::time::{SystemTime, UNIX_EPOCH};
  use std::{thread, time::Duration};
  static COUNTER: AtomicU64 = AtomicU64::new(0);
  fn main() {
      let addr = std::env::args().nth(1).unwrap_or_else(|| "127.0.0.1:8080".to_string());
      let p: u64 = std::env::args().nth(2).and_then(|s| s.parse().ok()).unwrap_or(2);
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
  cat > prom-hist.sh <<'EOF'
  #!/bin/sh
  awk '
  BEGIN { n = split("0.002 0.005 0.01 0.025 0.05 0.1 0.25 0.5 1", B, " ") }
  { v = $1; sum += v; total++; for (i = 1; i <= n; i++) if (v <= B[i]) cum[i]++ }
  END {
    for (i = 1; i <= n; i++) printf "http_request_duration_seconds_bucket{le=\"%s\"} %d\n", B[i], cum[i]+0
    printf "http_request_duration_seconds_bucket{le=\"+Inf\"} %d\n", total
    printf "http_request_duration_seconds_sum %.4f\n", sum
    printf "http_request_duration_seconds_count %d\n", total
  }' "$1"
  EOF
  cat > hq.sh <<'EOF'
  #!/bin/sh
  awk -v phi="$2" '
  /_bucket\{le=/ {
    le = $1; sub(/.*le="/, "", le); sub(/".*/, "", le)
    k++; lab[k] = le; cum[k] = $2
  }
  END {
    total = cum[k]
    rank = phi * total
    prevle = 0; prevc = 0
    for (i = 1; i <= k; i++) {
      if (cum[i] >= rank) {
        if (lab[i] == "+Inf") { printf "%.1f\n", prevle * 1000; exit }
        up = lab[i] + 0
        q = prevle + (up - prevle) * (rank - prevc) / (cum[i] - prevc)
        printf "%.1f\n", q * 1000; exit
      }
      prevle = lab[i] + 0; prevc = cum[i]
    }
  }' "$1"
  EOF
  cat > inst-a.txt <<'EOF'
  http_request_duration_seconds_bucket{le="0.002"} 0
  http_request_duration_seconds_bucket{le="0.005"} 10000
  http_request_duration_seconds_bucket{le="0.01"} 10000
  http_request_duration_seconds_bucket{le="0.025"} 10000
  http_request_duration_seconds_bucket{le="0.05"} 10000
  http_request_duration_seconds_bucket{le="0.1"} 10000
  http_request_duration_seconds_bucket{le="0.25"} 10000
  http_request_duration_seconds_bucket{le="0.5"} 10000
  http_request_duration_seconds_bucket{le="1"} 10000
  http_request_duration_seconds_bucket{le="+Inf"} 10000
  http_request_duration_seconds_count 10000
  EOF
  cat > inst-b.txt <<'EOF'
  http_request_duration_seconds_bucket{le="0.002"} 0
  http_request_duration_seconds_bucket{le="0.005"} 0
  http_request_duration_seconds_bucket{le="0.01"} 0
  http_request_duration_seconds_bucket{le="0.025"} 0
  http_request_duration_seconds_bucket{le="0.05"} 0
  http_request_duration_seconds_bucket{le="0.1"} 0
  http_request_duration_seconds_bucket{le="0.25"} 1000
  http_request_duration_seconds_bucket{le="0.5"} 1000
  http_request_duration_seconds_bucket{le="1"} 1000
  http_request_duration_seconds_bucket{le="+Inf"} 1000
  http_request_duration_seconds_count 1000
  EOF
  rustc -O coin-server.rs -o coin-server
  pkill -x coin-server 2>/dev/null || true
  : > /tmp/evidence.jsonl
  ./coin-server 127.0.0.1:8080 2 >/dev/null 2>&1 &
  wait-for curl -sf -o /dev/null http://127.0.0.1:8080/ --timeout 20
hints:
  - "Collect: seq 1 4000 | xargs -P 10 -I{} curl -s -o /dev/null -w '%{time_total}\\n' http://127.0.0.1:8080/ > s.txt"
  - "Build and read: sh prom-hist.sh s.txt > m.txt ; sh hq.sh m.txt 0.50 ; sh hq.sh m.txt 0.99"
  - "Sum two expositions that share the same le ladder: paste -d' ' inst-a.txt inst-b.txt | awk '/_bucket/{print $1, $2+$4} !/_bucket/{print}' > fleet.txt"
  - "averaging_wrong: awk -v t=\"$true\" -v a=\"$avg\" 'BEGIN{d=t-a; if(d<0)d=-d; print (d > 0.20*t)?\"true\":\"false\"}'"
checks:
  - name: "The live p50 and p99 were captured"
    run: assert-evidence live >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The live tail sits above the median"
    run: assert-evidence verdict --where tail_above_median=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The fleet merge figures were captured"
    run: assert-evidence fleet >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "Averaging the two instance p99s is materially wrong"
    run: assert-evidence verdict --where averaging_wrong=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/hq/merge
  seq 1 4000 | xargs -P 10 -I{} curl -s -o /dev/null -w '%{time_total}\n' http://127.0.0.1:8080/ > s.txt
  sh prom-hist.sh s.txt > m.txt
  p50=$(sh hq.sh m.txt 0.50)
  p99=$(sh hq.sh m.txt 0.99)
  cap live p50_ms="$p50" p99_ms="$p99" >/dev/null 2>&1
  tam=$(awk -v a="$p99" -v b="$p50" 'BEGIN{print (a>b)?"true":"false"}')
  cap verdict tail_above_median="$tam" >/dev/null 2>&1
  ap99=$(sh hq.sh inst-a.txt 0.99)
  bp99=$(sh hq.sh inst-b.txt 0.99)
  avg=$(awk -v a="$ap99" -v b="$bp99" 'BEGIN{printf "%.1f", (a+b)/2}')
  paste -d' ' inst-a.txt inst-b.txt | awk '/_bucket/{print $1, $2+$4} !/_bucket/{print}' > fleet.txt
  tp99=$(sh hq.sh fleet.txt 0.99)
  cap fleet a_p99_ms="$ap99" b_p99_ms="$bp99" avg_p99_ms="$avg" true_p99_ms="$tp99" >/dev/null 2>&1
  aw=$(awk -v t="$tp99" -v a="$avg" 'BEGIN{d=t-a; if(d<0)d=-d; print (d > 0.20*t)?"true":"false"}')
  cap verdict averaging_wrong="$aw" >/dev/null 2>&1
```

## Cleaning up

```console runnable
$ pkill -x coin-server 2>/dev/null; true
[1]+  Terminated                 ./coin-server 127.0.0.1:8080 2
```

## What to carry away

A production latency metric is a histogram: cumulative `_bucket{le}` counters, a `_sum` and a
`_count`, scraped as the only thing the monitoring system ever sees of your latencies. You read a
quantile off it with `histogram_quantile`, which finds the bucket where the cumulative count crosses
the mark and interpolates inside it -- an estimate whose error is the bucket width, clamped to your
largest finite boundary when the tail runs off the top of the scale. In PromQL you wrap the buckets in
`rate()` so the quantile tracks recent traffic and survives restarts. And the one rule that separates
people who understand these metrics from people who ship broken dashboards: you cannot average
quantiles across instances. You `sum by (le)` the histograms and read the quantile off the sum,
because a quantile is a position and positions do not average -- a mistake that, as you measured, can
report half the latency your users actually see.

```mistakes
- mistake: "Reading a single _bucket value as the count of requests in that band"
  fix: "Buckets are cumulative: le means less than or equal to, so each counter includes every faster request. The requests in a band are the difference between adjacent buckets. Cumulative counters are what make the quantile one walk and the histogram mergeable across instances."
- mistake: "Writing histogram_quantile(0.99, foo_bucket) without a rate"
  fix: "The raw bucket is a counter over all history, so the quantile barely moves and never alerts, and a process restart resets it. Wrap the buckets in rate(foo_bucket[5m]): you get the recent per-second shape, counter-reset aware, and the quantile reflects now."
- mistake: "Trusting a p99 that sits exactly on a round bucket boundary"
  fix: "That is the +Inf case: the cumulative count did not reach the mark until the catch-all bucket, so Prometheus clamps to the largest finite le. The true quantile is off the top of your scale. Add higher buckets so the tail has somewhere to land."
- mistake: "Computing a fleet p99 as avg() of the per-instance p99s"
  fix: "Quantiles are positions in a distribution and do not average; the mean of ten p99s can hide one overloaded instance entirely. Merge the distributions with sum by (le) and read histogram_quantile off the sum. This mergeability is the whole reason you store a histogram instead of a precomputed quantile."
- mistake: "Averaging the buckets with avg by (le) instead of summing them"
  fix: "Averaging the le counters throws away how much traffic each instance carried, so a busy instance and an idle one count equally. Sum by (le) adds the actual observation counts into one fleet histogram, which is the correct, traffic-weighted merge."
```
