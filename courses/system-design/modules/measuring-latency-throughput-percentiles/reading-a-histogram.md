---
id: reading-a-histogram
title: "Reading a histogram"
summary: "Keeping every raw latency sample so you can sort and select a percentile does not scale; real systems store a latency distribution as a histogram -- a set of buckets with counts -- and read percentiles out of the cumulative counts. This lesson builds a log-bucketed histogram from a real sample, reads a percentile off it by finding the bucket where the running total crosses the mark, and shows the catch: a histogram localises a percentile only to within a bucket, which is why the bucket layout is a precision choice. Then it draws the hard line around what a percentile promises -- a summary of past observations in one window -- and what it does not: nothing about one future request, nothing you can average across servers or add across a request's hops."
minutes: 30
objectives:
  - "Build a latency histogram with explicit bucket boundaries and read its per-bucket and cumulative counts"
  - "Estimate a percentile from a histogram by finding the bucket where the cumulative count crosses the mark"
  - "Explain why a histogram knows a percentile only to within a bucket, and why log-spaced buckets bound the relative error"
  - "State what a percentile promises and the three things it does not: a single request, an average across servers, a sum across hops"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Percentiles in practice (Chapter 2)"
    url: https://dataintensive.net/
  - title: "Site Reliability Engineering -- Monitoring distributed systems"
    url: https://sre.google/sre-book/monitoring-distributed-systems/
resources:
  - title: "HdrHistogram -- a high dynamic range histogram"
    url: https://hdrhistogram.github.io/HdrHistogram/
    kind: reference
    note: "The design that stores latencies across nine orders of magnitude with a fixed, bounded relative error per bucket."
  - title: "How NOT to Measure Latency (Gil Tene)"
    url: https://www.infoq.com/presentations/latency-response-time/
    kind: video
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

The previous lesson computed percentiles by keeping every sample, sorting, and picking by position.
That is exact, and it is also why nobody does it at scale. A service handling a hundred thousand
requests a second would have to store and sort a hundred thousand latencies every second, per metric,
per endpoint, forever. The sorting is the killer: to know the p99 you had to hold the whole sorted
list. Real monitoring does not keep the samples. It keeps a **histogram** -- a fixed set of buckets,
each counting how many requests fell into its range -- and reads percentiles out of that. A histogram
is a lossy summary that costs a fixed, tiny amount of memory no matter how many requests you pour into
it, and understanding exactly what it loses is the point of this lesson, because the loss is the thing
that bites you when you trust a number it cannot actually give.

## What a histogram is

A histogram chops the range of possible latencies into **buckets**, each with a lower and upper
boundary, and counts how many samples land in each. You throw the individual values away and keep only
the counts. To read a percentile you walk the buckets from the fast end, adding up counts, until the
running total crosses the mark you want: the p99 lives in the first bucket whose cumulative count
reaches 99% of the total.

The boundaries are a design choice, and the usual choice is not even spacing but **log spacing** --
each bucket roughly twice as wide as the one before: 0 to 1 ms, 1 to 2, 2 to 4, 4 to 8, 8 to 16, and
on up. Even spacing would need thousands of 1 ms buckets to cover a range from microseconds to
seconds, most of them empty; log spacing covers nine orders of magnitude in a few dozen buckets by
making each bucket a fixed *percentage* wide rather than a fixed number of milliseconds. That is the
core idea behind HdrHistogram and every production latency metric: fine resolution where the values
are small, coarse resolution where they are large, and a bounded relative error everywhere.

## Build one from a real sample

Reuse the coin-flip server from the previous lesson -- 2% of requests slow at 200 ms, the rest fast at
2 ms -- and bucket a real sample of its latencies. The histogram script reads the per-request times in
seconds, converts to milliseconds, assigns each to the smallest power-of-two upper bound at or above
it, and prints each bucket with its count, the running cumulative count, and the cumulative percent.

```sh runnable
mkdir -p ~/lab/hist && cd ~/lab/hist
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
cat > hist.sh <<'EOF'
#!/bin/sh
# usage: hist.sh <file-of-latencies-in-seconds>
# prints a log2-bucketed histogram with cumulative counts and percent
awk '{
  ms = $1 * 1000;
  b = 1; while (b < ms && b < 1024) b *= 2;   # smallest power-of-two upper bound >= ms
  cnt[b]++; total++;
}
END {
  n = split("1 2 4 8 16 32 64 128 256 512 1024", B, " ");
  cum = 0;
  printf "%8s %8s %8s %8s\n", "<=ms", "count", "cum", "cum%";
  for (i = 1; i <= n; i++) {
    c = cnt[B[i]] + 0; cum += c;
    printf "%8d %8d %8d %7.2f%%\n", B[i], c, cum, (cum / total) * 100;
  }
}' "$1"
EOF
rustc -O coin-server.rs -o coin-server
```

Start the server and wait for it:

```console runnable
$ cd ~/lab/hist
$ pkill -x coin-server 2>/dev/null; true
$ : > /tmp/evidence.jsonl
$ ./coin-server 127.0.0.1:8080 2 &
[1] 76344
$ wait-for curl -sf -o /dev/null http://127.0.0.1:8080/ --timeout 20
```

Collect a few thousand samples and bucket them:

```console runnable
$ seq 1 2000 | xargs -P 10 -I{} curl -s -o /dev/null -w '%{time_total}\n' http://127.0.0.1:8080/ > /tmp/samples.txt
$ sh hist.sh /tmp/samples.txt
    <=ms    count      cum     cum%
       1        0        0    0.00%
       2        0        0    0.00%
       4     1219     1219   60.95%
       8      535     1754   87.70%
      16       76     1830   91.50%
      32       37     1867   93.35%
      64       94     1961   98.05%
     128        0     1961   98.05%
     256       39     2000  100.00%
     512        0     2000  100.00%
    1024        0     2000  100.00%
```

The histogram has two populations, cleanly separated: a tall band of fast requests in the low-ms
buckets (the 2 ms fast case, landing around the 2-to-8 ms buckets once `curl`'s own overhead is added),
where the cumulative percent climbs to about 98%, and a short band out in the 128-to-256 ms bucket (the
200 ms slow case) where the cumulative percent finishes its climb to 100%. The shape of the bimodal
distribution is right there in the counts, and you stored a few dozen integers instead of two thousand
floats.

## Read a percentile off it

To find the p99, walk the `cum%` column from the top until it first reaches 99.00%, and the `<=ms`
boundary on that row is the histogram's answer. Because about 98% of requests are fast, the cumulative
is still under 99% at the end of the fast band, so the p99 falls in the slow band -- the histogram
reports the p99 as "somewhere in the 128-to-256 ms bucket."

Now compare that to the exact position-based p99 from the previous lesson, computed from the same
samples:

```console runnable
$ sort -n /tmp/samples.txt -o /tmp/samples.txt
$ k=$(awk 'END{k=int(NR*0.99); if(k<1)k=1; print k}' /tmp/samples.txt)
$ sed -n "${k}p" /tmp/samples.txt | awk '{printf "exact p99 = %.1f ms\n", $1*1000}'
exact p99 = 203.1 ms
```

The exact p99 is about 200 ms, and it sits inside the bucket the histogram pointed at -- greater than
the bucket's lower bound of 128 ms and no more than its upper bound of 256 ms. The two agree, but they
do not agree *exactly*, and they never can: the histogram threw away the individual values, so the most
it can ever tell you is which bucket the percentile is in. It cannot distinguish a p99 of 130 ms from
one of 250 ms if both land in the 128-to-256 bucket. That gap is the price of the fixed memory.

```mermaid A histogram localises a percentile to a bucket, never to an exact value
flowchart LR
  RAW["2000 raw latencies"] --> BUCKET["bucket + count<br/>(throw values away)"]
  BUCKET --> CUM["walk cum% from fast end"]
  CUM --> CROSS["first bucket where<br/>cum% >= 99.00"]
  CROSS --> ANS["p99 is in (128, 256] ms<br/>exact value unknown<br/>within the bucket"]
```

## Why log buckets bound the error

The uncertainty is one bucket wide, so the design question is: how wide is a bucket where it matters?
With the power-of-two buckets here, the 128-to-256 bucket is 128 ms wide -- a p99 reported as "128 to
256 ms" could be off by nearly a factor of two, which is poor. Production histograms fix this by using
*many more, finer* buckets while keeping the log structure, so that every bucket is the same small
*percentage* wide. HdrHistogram, for instance, lets you ask for, say, 0.1% relative error: it lays out
buckets so that the reported value for any sample is within 0.1% of the true value, across a range from
sub-microsecond to an hour. The trick is that it keeps a fixed number of linear sub-buckets inside each
power-of-two band, so a value near 2 ms is resolved to the microsecond while a value near 2 seconds is
resolved to the millisecond -- fine resolution where the numbers are small, coarse where they are
large, and a bounded relative error at both ends. That is why you choose the bucket layout up front
based on the precision you need and the range you expect, and why a percentile read from a histogram is
always an estimate with a known error bar, not an exact value.

```mermaid Log-spaced buckets: fixed relative width, so error is a bounded percentage everywhere
flowchart LR
  subgraph fine["small values: fine buckets"]
    A["1-2 ms"] --- B["2-4 ms"] --- C["4-8 ms"]
  end
  subgraph coarse["large values: coarse buckets"]
    D["128-256 ms"] --- E["256-512 ms"]
  end
  fine --> NOTE["each bucket ~2x the last:<br/>same % width, so the<br/>relative error is bounded<br/>at every scale"]
  coarse --> NOTE
```

## What a percentile promises, and what it does not

A percentile is one of the most quoted and most misunderstood numbers in the field, so draw the line
precisely.

What a p99 of 200 ms **does** promise: over the measurement window you took, with the load model you
used, 99% of the observed requests completed in 200 ms or less and 1% took longer. It is a summary of
past observations in one window. Nothing more.

What it does **not** promise, and these are the three mistakes that cause real outages:

- **It says nothing about any single future request.** A p99 is not a cap. The very next request can
  be the one-in-a-hundred slow one; the percentile only tells you how often, averaged over the window,
  not when. Code that assumes "we are under the p99 budget so this call is fine" is assuming a guarantee
  the number never made.
- **You cannot average percentiles across servers.** Ten servers each reporting a p99 of 100 ms do not
  give a fleet p99 of 100 ms, and the mean of ten p99s is a meaningless number. Percentiles are not
  additive or averageable, because they are positions in a distribution, not quantities. To get the
  fleet p99 you must combine the underlying distributions -- which is precisely why everyone stores
  histograms: histograms you *can* merge by adding their bucket counts, and then read the percentile
  off the merged histogram. This is the practical reason the histogram is the unit of storage, not the
  percentile.
- **You cannot add percentiles across a request's hops.** A request that calls service A then service
  B does not have a p99 equal to A's p99 plus B's p99. The slow cases of A and B rarely line up on the
  same request, so adding the tails overestimates; but a wide fan-out makes the opposite failure, where
  the tail of *many* calls hits almost every parent request. The relationship between a component's tail
  and the request's tail is the subject of the Part 1 tail-at-scale lesson, and the short version is
  that it is never a simple sum.

```mermaid You cannot combine percentiles directly -- combine the distributions
flowchart TB
  WRONG["mean(p99_A, p99_B, ...)<br/>or p99_A + p99_B"] --> BAD["meaningless:<br/>percentiles are positions,<br/>not additive quantities"]
  HA["histogram A"] --> MERGE["add bucket counts"]
  HB["histogram B"] --> MERGE
  MERGE --> GOOD["read p99 off the<br/>merged histogram<br/>(this is why we store histograms)"]
```

```quiz
id: rh-why-histogram
question: "Why do production monitoring systems store a latency histogram rather than keeping every sample to sort and select percentiles?"
options:
  - text: "A histogram costs a fixed, tiny amount of memory no matter how many requests arrive, while keeping and sorting every sample grows without bound; the histogram trades exactness for constant cost"
    correct: true
  - text: "A histogram gives exact percentiles and sorting does not"
    correct: false
  - text: "Sorting is impossible on streaming data, so no percentile can be computed without a histogram"
    correct: false
  - text: "Histograms store the mean, which is all anyone needs"
    correct: false
explain: "Sorting to pick a percentile needs the whole sample set in memory, which at a hundred thousand requests a second per metric is hopeless. A histogram keeps only a fixed set of bucket counts, so its memory is constant regardless of volume, and you read a percentile by walking the cumulative counts. The cost is exactness: the histogram threw the individual values away, so it can only localise a percentile to a bucket. That trade -- constant memory for bounded imprecision -- is why it is the unit of storage everywhere."
```

```quiz
id: rh-read-off
question: "Your log2 histogram shows cumulative percent reaching 98.1% at the 8 ms bucket and 100% at the 256 ms bucket, with nothing between. Where is the p99, and how precisely do you know it?"
options:
  - text: "In the 128-to-256 ms bucket, because the cumulative count first crosses 99% there; you know it only to within that bucket, not as an exact value"
    correct: true
  - text: "Exactly 99 ms, read directly off the cumulative column"
    correct: false
  - text: "At 8 ms, the last bucket before the cumulative reached 98%"
    correct: false
  - text: "Exactly 256 ms, the upper bound of the bucket it falls in"
    correct: false
explain: "You read a percentile by walking the cumulative percent from the fast end until it first reaches the mark. The cumulative is still at 98.1% after the 8 ms bucket, so 99% is not reached until the 256 ms bucket, and the p99 lives there. Because the histogram kept only counts, the most it can say is 'between 128 and 256 ms' -- it cannot tell a p99 of 130 ms from one of 250 ms. The exact value is unknowable from the histogram; only the bucket is known."
```

```quiz
id: rh-log-buckets
question: "Why do latency histograms use log-spaced (each roughly twice the last) buckets instead of evenly spaced ones?"
options:
  - text: "Log spacing makes every bucket the same percentage wide, so a few dozen buckets cover many orders of magnitude with a bounded relative error, instead of needing thousands of fixed-width buckets mostly empty"
    correct: true
  - text: "Even-spaced buckets give wrong percentiles; log-spaced ones give exact percentiles"
    correct: false
  - text: "Log spacing uses less CPU to compute the logarithm"
    correct: false
  - text: "Latencies are always powers of two, so log buckets fit them exactly"
    correct: false
explain: "Latencies span microseconds to seconds, and even-width buckets would need thousands of 1 ms slots to cover that, nearly all empty, while still being too coarse at the fast end. Log spacing makes each bucket a fixed fraction wider than the last, so the relative error is the same small percentage everywhere -- fine resolution where values are small, coarse where they are large. HdrHistogram formalises this with linear sub-buckets inside each power-of-two band to hit a chosen relative error, say 0.1%, across nine orders of magnitude in a fixed, tiny footprint."
```

```quiz
id: rh-cannot-average
question: "Ten servers each report a p99 latency of 100 ms. What is the fleet-wide p99, and why?"
options:
  - text: "Unknown from the ten numbers alone: percentiles are positions in a distribution, not averageable quantities, so you must merge the servers' histograms and read the p99 off the combined distribution"
    correct: true
  - text: "100 ms, the mean of the ten p99s"
    correct: false
  - text: "1000 ms, the sum of the ten p99s"
    correct: false
  - text: "100 ms, because the p99 is the same on every server"
    correct: false
explain: "Averaging percentiles is meaningless -- a p99 is a position in one server's distribution, and the mean of ten positions is not the position in the combined distribution. If one server is slammed and the others idle, the fleet p99 can be far above 100 ms. The correct method is to merge the underlying distributions, which is trivial with histograms: add the bucket counts and read the percentile off the sum. This mergeability is the practical reason the histogram, not the percentile, is what gets stored and shipped."
```

## Prove it with a check

Grade the invariant, not the numbers. The exact bucket boundaries depend on `curl` overhead and the
coin flips, but two relationships hold on any machine for this bimodal service: the histogram's p99
bucket is strictly higher than its p50 bucket (the tail lives in a coarser, slower bucket than the
median), and the exact position-based p99 falls inside the boundaries of the bucket the histogram
assigns to the p99 (the histogram and the exact method are consistent, differing only by the bucket
width). Compute both from a captured sample, record a verdict, and assert on the verdict.

```task
id: rh-read-the-histogram
title: "Read a percentile off a histogram and bound its error"
goal: |
  Work in `/home/learner/lab/hist/read`. The setup compiles and starts the coin-flip server (2% slow)
  on `127.0.0.1:8080`, waits for it to answer, truncates `/tmp/evidence.jsonl`, and writes the
  `hist.sh` histogram script from the walkthrough into the folder.

  Build a histogram and read a percentile off it:

  1. Collect at least 2000 latency samples at concurrency 10 into a file.
  2. Build the log2 histogram with `hist.sh`. Find the p99 bucket: the smallest `<=ms` upper bound
     whose cumulative percent first reaches 99.00. Find the p50 bucket the same way at 50.00. Record
     them with `cap histpctl p50_bucket_ms=<v> p99_bucket_ms=<v>`.
  3. Compute the exact position-based p99 in ms from the same sorted samples, and record it with
     `cap exact p99_ms=<v>`.
  4. From those values compute two booleans and record them with
     `cap verdict tail_higher=<true|false> consistent=<true|false>`:
     - `tail_higher` is true when the p99 bucket upper bound is greater than the p50 bucket upper bound.
     - `consistent` is true when the exact p99 is greater than half the p99 bucket upper bound and no
       greater than the p99 bucket upper bound (i.e. it falls inside that log2 bucket).

  Both are true on any machine: the slow mode lands in a higher bucket than the fast median, and the
  exact percentile must sit inside the bucket the histogram pointed at.
folder: /home/learner/lab/hist/read
setup: |
  mkdir -p /home/learner/lab/hist/read
  cd /home/learner/lab/hist/read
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
  cat > hist.sh <<'EOF'
  #!/bin/sh
  awk '{
    ms = $1 * 1000;
    b = 1; while (b < ms && b < 1024) b *= 2;
    cnt[b]++; total++;
  }
  END {
    n = split("1 2 4 8 16 32 64 128 256 512 1024", B, " ");
    cum = 0;
    printf "%8s %8s %8s %8s\n", "<=ms", "count", "cum", "cum%";
    for (i = 1; i <= n; i++) {
      c = cnt[B[i]] + 0; cum += c;
      printf "%8d %8d %8d %7.2f%%\n", B[i], c, cum, (cum / total) * 100;
    }
  }' "$1"
  EOF
  rustc -O coin-server.rs -o coin-server
  pkill -x coin-server 2>/dev/null || true
  fuser -k 8080/tcp 2>/dev/null || true
  for _ in $(seq 1 50); do fuser 8080/tcp >/dev/null 2>&1 || break; sleep 0.3; done
  : > /tmp/evidence.jsonl
  ./coin-server 127.0.0.1:8080 2 >/dev/null 2>&1 &
  wait-for curl -sf -o /dev/null http://127.0.0.1:8080/ --timeout 20
hints:
  - "Collect samples: seq 1 2000 | xargs -P 10 -I{} curl -s -o /dev/null -w '%{time_total}\\n' http://127.0.0.1:8080/ > s.txt"
  - "The p99 bucket: run sh hist.sh s.txt and take the first <=ms row whose cum% is >= 99.00; awk can do this in one pass with 'c>=99{print B; exit}' style logic on the printed table."
  - "The exact p99: sort -n s.txt, then sed -n of the line at int(NR*0.99), times 1000."
  - "consistent means the exact p99 is in (bucket/2, bucket]; compute with awk 'BEGIN{print (e>hi/2 && e<=hi)?\"true\":\"false\"}' and cap the verdict."
checks:
  - name: "The histogram percentile buckets were captured"
    run: assert-evidence histpctl >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The exact position-based p99 was captured"
    run: assert-evidence exact >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The p99 bucket is higher than the p50 bucket"
    run: assert-evidence verdict --where tail_higher=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The exact p99 falls inside the bucket the histogram pointed at"
    run: assert-evidence verdict --where consistent=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/hist/read
  seq 1 2000 | xargs -P 10 -I{} curl -s -o /dev/null -w '%{time_total}\n' http://127.0.0.1:8080/ > s.txt
  # histogram buckets for p50 and p99: first bucket whose cumulative percent crosses the mark
  bucket_at() {
    sh hist.sh s.txt | awk -v q="$1" 'NR>1 { gsub("%","",$4); if ($4+0 >= q) { print $1; exit } }'
  }
  p50b=$(bucket_at 50.00)
  p99b=$(bucket_at 99.00)
  cap histpctl p50_bucket_ms="$p50b" p99_bucket_ms="$p99b" >/dev/null 2>&1
  # exact position-based p99
  sort -n s.txt -o s.txt
  k=$(awk 'END{k=int(NR*0.99); if(k<1)k=1; print k}' s.txt)
  ep99=$(sed -n "${k}p" s.txt | awk '{printf "%.1f", $1*1000}')
  cap exact p99_ms="$ep99" >/dev/null 2>&1
  higher=$(awk -v a="$p99b" -v b="$p50b" 'BEGIN{print (a>b)?"true":"false"}')
  consistent=$(awk -v e="$ep99" -v hi="$p99b" 'BEGIN{print (e>hi/2 && e<=hi)?"true":"false"}')
  cap verdict tail_higher="$higher" consistent="$consistent" >/dev/null 2>&1
```

## Cleaning up

```console runnable
$ pkill -x coin-server 2>/dev/null; true
[1]+  Terminated                 ./coin-server 127.0.0.1:8080 2
```

## What to carry away

A histogram is how a real system remembers a latency distribution: a fixed set of bucket counts that
cost constant memory however many requests arrive, read by walking the cumulative counts until they
cross the percentile you want. The price of that constant memory is that a histogram localises a
percentile only to a bucket, never to an exact value, so the bucket layout is a precision decision --
log-spaced buckets keep the relative error a bounded percentage across many orders of magnitude, which
is the whole design of HdrHistogram. And a percentile, however you read it, is a summary of past
observations in one window with one load model: it promises how often, not when, so it says nothing
about a single future request; it cannot be averaged across servers, which is why you merge histograms
instead; and it cannot be added across a request's hops. That is the measurement foundation complete --
throughput against concurrency, the tail against the mean, and the histogram behind both -- so that
from here on, every claim in this course can be measured rather than asserted.

```mistakes
- mistake: "Keeping every raw sample to compute percentiles in a production metrics pipeline"
  fix: "Sorting needs the whole sample set in memory and does not scale past trivial volumes. Store a histogram -- a fixed set of bucket counts -- and read percentiles from the cumulative counts. You trade exactness for constant memory, which at real request rates is the only affordable option."
- mistake: "Reading a histogram percentile as an exact number"
  fix: "A histogram kept only bucket counts, so it can localise a percentile to a bucket and no finer -- 'between 128 and 256 ms', not '200 ms'. Treat it as an estimate with an error bar the width of the bucket, and choose a bucket layout (log-spaced, fine enough) whose error you can live with for the range you expect."
- mistake: "Averaging the p99s from several servers to get a fleet p99"
  fix: "Percentiles are positions in a distribution, not averageable quantities; the mean of ten p99s is meaningless and can hide one slammed server entirely. Merge the servers' histograms by adding bucket counts and read the p99 off the combined distribution. Mergeability is the practical reason histograms, not percentiles, are what you store and ship."
- mistake: "Adding a component's p99 to the next component's p99 to budget a request's latency"
  fix: "The slow cases of two services rarely coincide on the same request, so adding their tails overestimates; a wide fan-out does the opposite, making the leaf tail hit nearly every parent. The relationship is never a simple sum -- it is the tail-at-scale problem. Budget with the combined distribution or measure the end-to-end latency directly."
- mistake: "Treating a p99 as a per-request guarantee"
  fix: "A p99 says 1% of requests over the window were slower, not which 1% or when. The next request can be the slow one. Code that assumes a call will be fast because the service is 'under its p99 budget' is relying on a promise the percentile never made; use timeouts and fallbacks for the request in front of you, and the percentile for capacity and alerting."
```
