---
id: the-tail-p50-p99-p999
title: "The tail: p50, p99, p99.9"
summary: "A response-time distribution is not one number, and the one number people reach for -- the mean -- is the one that hides the thing you care about. This lesson measures a real latency distribution from a bimodal service, computes the mean alongside the 50th, 99th and 99.9th percentiles by position, and shows the mean sitting down near the fast case while the tail percentiles catch the slow case that a fraction of your users actually hit. You learn how many samples a percentile needs to mean anything, why the tail is the number operators quote, and how coordinated omission can make a measured tail a comforting lie."
minutes: 34
objectives:
  - "Compute the mean and the p50, p99 and p99.9 of a latency sample by sorting and selecting by position"
  - "Explain why the mean hides the tail that a bimodal or long-tailed distribution puts on a fraction of requests"
  - "Say how many samples a given percentile needs before it is meaningful, and why p99.9 needs thousands"
  - "Recognise coordinated omission as the reason a closed-loop tail number can be far too optimistic"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Percentiles and response-time distributions (Chapter 2)"
    url: https://dataintensive.net/
  - title: "Site Reliability Engineering -- Monitoring distributed systems"
    url: https://sre.google/sre-book/monitoring-distributed-systems/
resources:
  - title: "How NOT to Measure Latency (Gil Tene)"
    url: https://www.infoq.com/presentations/latency-response-time/
    kind: video
  - title: "Everything You Know About Latency Is Wrong (Brave New Geek)"
    url: https://bravenewgeek.com/everything-you-know-about-latency-is-wrong/
    kind: article
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

Response time is not a number. It is a distribution -- a different value for every request, spread
across a range -- and the first instinct everyone has is to collapse that distribution to a single
figure by taking the mean. This lesson is about why that instinct is wrong in the one direction that
hurts, and what to measure instead.

The mean answers a question almost nobody is actually asking: if you added up every request's latency
and shared it out equally, what would each get? That would matter if latency were a budget. It is not.
What matters is the experience of the requests that went badly, because those are the users who
noticed, the pages that felt broken, the timeouts that fired. The mean is pulled toward the common
case and says nothing about how bad the bad case is, and in the distributions real services produce,
the bad case is both rare and far away. So you measure the tail: the high percentiles, p99 and p99.9,
which are defined to be exactly the bad-case numbers.

A percentile is simple to state. The p50 -- the median -- is the value such that half of all requests
were faster; the p99 is the value such that 99% were faster and 1% were slower; the p99.9 is the value
beating 99.9% of requests. "p99 is 300 ms" means one request in a hundred took longer than 300 ms.
That is a statement about a real slice of your traffic, and at scale a 1% slice is an enormous number
of real requests happening every second.

## Why the mean hides the tail

Take a service whose latency is **bimodal**: most requests are fast, a small fraction are slow, with
very little in between. This is not a contrived shape; it is the shape real services produce all the
time. A cache hit is fast and a cache miss is slow. A request served from memory is fast and one that
waits on a lock, a garbage-collection pause or a cold disk seek is slow. The distribution has a tall
spike at the fast value and a short bump far out at the slow value.

Put numbers on it. Suppose 98% of requests take 2 ms and 2% take 200 ms. The mean is:

```
mean = 0.98 * 2 ms + 0.02 * 200 ms = 1.96 ms + 4 ms = 5.96 ms
```

About 6 ms. Now look at the percentiles. The median is 2 ms -- more than half the requests are in the
fast spike, so the middle one is fast. The p99 is 200 ms, because the slowest 2% are all at 200 ms and
the 99th percentile cuts into that band. The p99.9 is also 200 ms. So the mean says 6 ms and one user
in fifty is waiting 200 ms -- thirty-three times the mean. If you reported "average latency 6 ms" you
would be telling the truth and hiding the entire problem. The mean is dominated by the 98% that are
fine and is nearly blind to the 2% that are not. The tail percentiles are built to see exactly that
2%.

```mermaid A bimodal distribution: the mean sits between the modes, where almost nothing lands
flowchart LR
  REQ["every request"] --> FAST["98% fast<br/>~2 ms"]
  REQ --> SLOW["2% slow<br/>~200 ms"]
  FAST --> P50["p50 = 2 ms<br/>(the median is fast)"]
  FAST --> MEAN["mean ~ 6 ms<br/>(near nothing real)"]
  SLOW --> P99["p99 = 200 ms"]
  SLOW --> P999["p99.9 = 200 ms<br/>(the tail you must quote)"]
```

The deep point, which the Part 1 tail-at-scale lesson pushes all the way: the mean is not just less
useful than the tail, it is actively misleading, because it is lowest exactly when the tail is worst.
A change that makes the fast case a little faster lowers the mean and leaves the tail -- the thing
users feel -- untouched, so optimising for the mean can look like progress while the experience gets
no better.

## Measure a real distribution

We will not trust the arithmetic; we will measure it. The service is a small server that flips a
weighted coin on each request: with probability `p` percent it is slow (sleeps 200 ms), otherwise fast
(sleeps 2 ms). Each connection is handled on its own thread, so concurrent requests flip independent
coins. This is the same coin-flip leaf used later in the course, here used to generate a latency
distribution we can take apart.

```sh runnable
mkdir -p ~/lab/tail && cd ~/lab/tail
cat > coin-server.rs <<'EOF'
use std::io::{Read, Write};
use std::net::TcpListener;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};
use std::{thread, time::Duration};

static COUNTER: AtomicU64 = AtomicU64::new(0);

fn main() {
    let addr = std::env::args().nth(1).unwrap_or_else(|| "127.0.0.1:8080".to_string());
    // slow probability in percent (argv 2), default 2
    let p: u64 = std::env::args().nth(2).and_then(|s| s.parse().ok()).unwrap_or(2);
    let listener = TcpListener::bind(&addr).expect("bind");
    for stream in listener.incoming() {
        let mut s = match stream { Ok(s) => s, Err(_) => continue };
        thread::spawn(move || {
            let mut buf = [0u8; 1024];
            let _ = s.read(&mut buf);
            // per-request pseudo-random: mix a counter with the clock, then xorshift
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
cat > percentiles.sh <<'EOF'
#!/bin/sh
# usage: percentiles.sh <samples> <concurrency>
# collects latency samples and prints mean, p50, p99, p99.9 in milliseconds
N=$1; C=$2
seq 1 "$N" | xargs -P "$C" -I{} curl -s -o /dev/null -w '%{time_total}\n' http://127.0.0.1:8080/ | sort -n > /tmp/samples.txt
lines=$(wc -l < /tmp/samples.txt)
pick() { k=$(awk -v n="$lines" -v q="$1" 'BEGIN{k=int(n*q); if(k<1)k=1; if(k>n)k=n; print k}'); sed -n "${k}p" /tmp/samples.txt | awk '{printf "%.1f", $1*1000}'; }
mean=$(awk '{s+=$1} END{printf "%.1f", (s/NR)*1000}' /tmp/samples.txt)
p50=$(pick 0.50); p99=$(pick 0.99); p999=$(pick 0.999)
cap latency n="$N" mean_ms="$mean" p50_ms="$p50" p99_ms="$p99" p999_ms="$p999"
echo "n=$N  mean=${mean}ms  p50=${p50}ms  p99=${p99}ms  p99.9=${p999}ms"
EOF
rustc -O coin-server.rs -o coin-server
```

The measuring script is the percentile method in a few lines. Collect the per-request total times with
`curl -w '%{time_total}'`, sort them ascending, and then a percentile is just a value picked by
**position**: the p99 is the sample at rank `0.99 * N` in the sorted list, the p99.9 at rank
`0.999 * N`. No model, no curve fitting -- the percentile of a sample is literally the element at that
place once sorted. The mean is the sum over the count. We capture all four numbers to evidence.

Start the server at a 2% slow rate and wait for readiness:

```console runnable
$ cd ~/lab/tail
$ pkill -x coin-server 2>/dev/null; true
$ : > /tmp/evidence.jsonl
$ ./coin-server 127.0.0.1:8080 2 &
[1] 80717
$ wait-for curl -sf -o /dev/null http://127.0.0.1:8080/ --timeout 20
```

Now take a large sample. We drive it at a modest concurrency of 10, which the thread-per-connection
server serves fully in parallel, so there is no queueing and we measure the service's own distribution
rather than one inflated by waiting. We take 2000 samples, and the next section explains why 2000 and
not 200.

```console runnable
$ sh percentiles.sh 2000 10
n=2000  mean=10.1ms  p50=3.8ms  p99=202.0ms  p99.9=215.5ms
```

You should see a mean of around 6 ms, a p50 of 2 ms, and a p99 and p99.9 both up at roughly 200 ms.
The median is fast because most requests are fast. The mean is slightly above the fast mode, nudged up
by the slow requests but nowhere near them. And the tail percentiles have landed squarely on the 200
ms slow mode -- they found the 2% the mean hid. That is the whole lesson in one line of output: the
same requests, four numbers, and only two of them tell you a user is waiting a fifth of a second.

## How many samples a percentile needs

Here is the rule that decides whether a percentile number means anything: to measure the p`X`
percentile you need enough samples that a good number of them fall in the `(100 - X)%` tail it cuts.
The p99 cuts the slowest 1%, so with 100 samples you expect exactly *one* sample out of in the tail,
and the p99 is then a single data point -- one lucky or unlucky request standing in for a percentile.
The p99.9 cuts the slowest 0.1%, so it needs 1000 samples just to expect one tail sample, and far more
to be stable.

The working rule of thumb: you want at least a few hundred samples beyond the reciprocal of the tail
fraction. For a believable p99 collect a few thousand samples; for a p99.9, tens of thousands. This is
why we took 2000 and not 200: at 200 samples the p99.9 would be `sed -n "2p"` of a sorted list -- the
second-slowest request, which is noise. At 2000 it is rank 1998, deep enough into the slow band (about
40 of our samples are slow at 2%) that it reliably reports the slow mode. Quote a p99.9 from a few
hundred samples and you are quoting a coin flip.

```mermaid A percentile is a sample selected by position in the sorted list
flowchart LR
  RAW["N raw latencies<br/>(curl -w time_total)"] --> SORT["sort -n<br/>ascending"]
  SORT --> R50["rank 0.50*N<br/>= p50"]
  SORT --> R99["rank 0.99*N<br/>= p99"]
  SORT --> R999["rank 0.999*N<br/>= p99.9<br/>needs N large<br/>or this is noise"]
```

## Coordinated omission: the tail that lies

There is a measurement bug that makes tail numbers systematically too good, and it is worth knowing
before you ever quote a p99 as a fact. Our load loop is **closed**: at most `C` requests in flight,
and a new one starts only when an old one finishes. That means when the server is slow, the client
slows down with it -- it is busy waiting for the slow response, so it sends fewer requests during the
slow period.

Think about what that does to the tail. The slow periods are exactly when a real user population would
be piling up requests and experiencing the slowness -- but a closed-loop tester issues fewer samples
right when it should be issuing more, so it under-counts the slow experiences. The few slow samples it
does take get diluted by a crowd of fast ones that a real open-model workload would also have seen as
slow (because they were queued behind the stall). The reported p99 comes out far better than reality.
This is **coordinated omission**: the measurement omits the very samples that would have shown the
tail, and it does so in coordination with the stalls that cause the tail.

For this lesson it does not corrupt the result, because every request flips its coin independently --
there is no stall for the client to coordinate with, so the closed loop measures the true distribution.
But the moment the thing you are measuring has queueing in it -- which is every real saturated service
-- a naive closed-loop p99 is a comforting fiction. The fix is an open-model generator that fires at a
fixed rate regardless of how the server copes (the `wrk2` tool in the resources does this), or a tool
that back-fills the omitted samples. Gil Tene's talk is the canonical explanation and is worth your
time. For now, carry the rule: a percentile is only as honest as the load model that produced it.

```quiz
id: tp-why-tail
question: "A service takes 2 ms for 98% of requests and 200 ms for 2%. Its mean is about 6 ms. Why do operators quote the p99 (200 ms) rather than the mean?"
options:
  - text: "The mean is pulled down by the common fast case and is nearly blind to the slow 2%; the p99 is defined to report exactly that bad-case slice, which is the experience users actually notice"
    correct: true
  - text: "The p99 is easier to compute than the mean"
    correct: false
  - text: "The mean is always wrong; percentiles are always right"
    correct: false
  - text: "The p99 and the mean are the same for a bimodal distribution"
    correct: false
explain: "The mean averages the whole distribution, so a tall spike of fast requests drags it down near the fast mode, where almost no real request lands. It is lowest precisely when the tail is worst. The p99 is the value 99% of requests beat, so it reports the slow 2% directly -- the one-in-fifty user waiting a fifth of a second. That slice is what people feel, and at scale 1% of traffic is a huge number of real requests, so the tail is the number worth driving down."
```

```quiz
id: tp-by-position
question: "You have 2000 latency samples sorted ascending. How do you read the p99 and p99.9 from them?"
options:
  - text: "The p99 is the sample at rank 0.99*2000 = 1980, and the p99.9 is the sample at rank 1998: a percentile is the element at that position in the sorted list"
    correct: true
  - text: "The p99 is the mean of the slowest 1% of samples"
    correct: false
  - text: "The p99 is the mean plus three standard deviations"
    correct: false
  - text: "You must fit a normal curve and read the percentile off it"
    correct: false
explain: "The percentile of a sample needs no model: sort ascending, and the pX is the value at position X% of the way through. Rank 1980 of 2000 is the value 99% of requests came in under -- the p99. Rank 1998 is the p99.9. Fitting a normal curve would be wrong anyway, because latency distributions are not normal; they are skewed with a long right tail, which is the whole reason the mean and the tail diverge."
```

```quiz
id: tp-sample-count
question: "Why is a p99.9 computed from 200 samples essentially meaningless, while a p50 from 200 is fine?"
options:
  - text: "The p99.9 cuts the slowest 0.1%, so 200 samples expect zero to one sample in that tail -- it is a single noisy data point; the p50 has half the samples below it, so 200 pins it well"
    correct: true
  - text: "200 samples is too few for any percentile, including the median"
    correct: false
  - text: "The p99.9 requires floating-point precision the shell does not have"
    correct: false
  - text: "There is no difference; both need exactly the same number of samples"
    correct: false
explain: "A percentile is only as stable as the number of samples that fall in the tail it cuts. The p99.9 lives in the slowest 0.1%, so you need about 1000 samples just to expect one tail sample and many thousands for it to settle; from 200 it is the second-slowest request, pure noise. The p50 has 100 samples on each side at N=200, so it is well determined. Match your sample count to the deepest percentile you intend to quote: thousands for a p99, tens of thousands for a p99.9."
```

```quiz
id: tp-coordinated-omission
question: "A closed-loop tester waits for each response before sending the next request. Why can its p99 be far too optimistic against a service that queues under load?"
options:
  - text: "When the server stalls the client stalls too, so it issues fewer requests exactly during the slow periods; the slow experiences are under-counted and diluted by fast ones, which is coordinated omission"
    correct: true
  - text: "Closed-loop testers round percentiles down to the nearest millisecond"
    correct: false
  - text: "It measures only failed requests, which are always fast"
    correct: false
  - text: "The p99 is optimistic only because 99 is less than 100"
    correct: false
explain: "In a closed loop a stall at the server stalls the client, so during the exact window a real user population would be piling up and suffering, the tester sends fewer samples. The handful of slow samples it takes get averaged against a backlog of fast ones a real workload would also have seen as slow, so the reported tail is far better than reality. The fix is an open-model generator that fires at a fixed rate regardless of the server, or a tool that corrects for the omission. A percentile is only as honest as its load model."
```

## Prove it with a check

Grade the invariant, not the numbers. The exact milliseconds wobble with the box and the coin flips,
but the *relationships* hold on any machine for this distribution: the percentiles are ordered, and
the mean sits far below the tail -- the mean hides what the p99 reveals. Compute those relationships
from a captured sample, record a verdict, and assert on the verdict.

```task
id: tp-measure-the-tail
title: "Measure p50, p99 and p99.9 and show the mean hides the tail"
goal: |
  Work in `/home/learner/lab/tail/dist`. The setup compiles and starts the coin-flip server from the
  walkthrough with a 2% slow rate on `127.0.0.1:8080`, waits for it to answer, and truncates
  `/tmp/evidence.jsonl`.

  Measure one distribution and record a verdict:

  1. Collect at least 2000 latency samples at concurrency 10 (enough that the p99.9 is not noise, and
     low enough that there is no queueing). From the sorted samples compute, in milliseconds, the
     mean and the p50, p99 and p99.9 by position, and record them with
     `cap latency mean_ms=<m> p50_ms=<v> p99_ms=<v> p999_ms=<v>`.
  2. From those values compute two booleans and record them with
     `cap verdict ordered=<true|false> mean_hides_tail=<true|false>`:
     - `ordered` is true when p50 <= p99 <= p99.9 (percentiles are non-decreasing).
     - `mean_hides_tail` is true when the p99 is more than five times the mean (the tail is far above
       the number the mean would report).

  Both booleans are true on any machine for this bimodal service: the median rides the fast mode and
  the mean barely leaves it, while the p99 and p99.9 land on the 200 ms slow mode.
folder: /home/learner/lab/tail/dist
setup: |
  mkdir -p /home/learner/lab/tail/dist
  cd /home/learner/lab/tail/dist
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
  rustc -O coin-server.rs -o coin-server
  pkill -x coin-server 2>/dev/null || true
  fuser -k 8080/tcp 2>/dev/null || true
  for _ in $(seq 1 50); do fuser 8080/tcp >/dev/null 2>&1 || break; sleep 0.3; done
  : > /tmp/evidence.jsonl
  ./coin-server 127.0.0.1:8080 2 >/dev/null 2>&1 &
  wait-for curl -sf -o /dev/null http://127.0.0.1:8080/ --timeout 20
hints:
  - "Collect samples with seq 1 2000 | xargs -P 10 -I{} curl -s -o /dev/null -w '%{time_total}\\n' http://127.0.0.1:8080/ | sort -n into a file."
  - "A percentile by position: k = int(N*q) (clamp to at least 1 and at most N), then sed -n \"${k}p\" the sorted file; multiply seconds by 1000 for ms."
  - "The mean is awk '{s+=$1} END{printf \"%.1f\", (s/NR)*1000}' over the samples."
  - "Compute the booleans with awk 'BEGIN{print (a<=b)?\"true\":\"false\"}' and cap the verdict; assert-evidence reads the capture, never a live race."
checks:
  - name: "The latency sample was captured with all four figures"
    run: assert-evidence latency >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The percentiles came out ordered"
    run: assert-evidence verdict --where ordered=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The mean sat far below the p99: it hid the tail"
    run: assert-evidence verdict --where mean_hides_tail=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The service still answers"
    run: curl -sf -o /dev/null http://127.0.0.1:8080/ && echo PASS
    expect: "PASS"
    within: 15
solution: |
  cd /home/learner/lab/tail/dist
  seq 1 2000 | xargs -P 10 -I{} curl -s -o /dev/null -w '%{time_total}\n' http://127.0.0.1:8080/ | sort -n > /tmp/samples.txt
  lines=$(wc -l < /tmp/samples.txt)
  pick() { k=$(awk -v n="$lines" -v q="$1" 'BEGIN{k=int(n*q); if(k<1)k=1; if(k>n)k=n; print k}'); sed -n "${k}p" /tmp/samples.txt | awk '{printf "%.1f", $1*1000}'; }
  mean=$(awk '{s+=$1} END{printf "%.1f", (s/NR)*1000}' /tmp/samples.txt)
  p50=$(pick 0.50); p99=$(pick 0.99); p999=$(pick 0.999)
  cap latency n="$lines" mean_ms="$mean" p50_ms="$p50" p99_ms="$p99" p999_ms="$p999" >/dev/null 2>&1
  ordered=$(awk -v a="$p50" -v b="$p99" -v c="$p999" 'BEGIN{print (a<=b && b<=c)?"true":"false"}')
  hides=$(awk -v m="$mean" -v p="$p99" 'BEGIN{print (p>5*m)?"true":"false"}')
  cap verdict ordered="$ordered" mean_hides_tail="$hides" >/dev/null 2>&1
```

## Cleaning up

```console runnable
$ pkill -x coin-server 2>/dev/null; true
[1]+  Terminated                 ./coin-server 127.0.0.1:8080 2
```

## What to carry away

Response time is a distribution, and the number you quote decides whether you see the problem. The mean
is dominated by the common case and is lowest exactly when the tail is worst, so it hides the slow
requests that users actually feel; the high percentiles are defined to report them. A percentile is a
value selected by position in the sorted samples, which makes it trivial to compute and ruthless about
sample count: a p99 needs thousands of samples to be stable and a p99.9 needs tens of thousands, or it
is a single noisy data point wearing a precise-looking name. And a tail number is only as honest as the
load model behind it -- a closed-loop tester suffers coordinated omission and reports a tail far rosier
than reality against any service that queues. The next lesson takes the same samples and asks how a
histogram stores a distribution cheaply, and what a percentile read from one does and does not promise.

```mistakes
- mistake: "Reporting the mean latency as the headline performance number"
  fix: "The mean rides the common fast case and barely moves for a rare slow one, so it is lowest when the tail is worst. Quote the tail -- p99 and p99.9 -- which report the slow slice users actually experience. Optimising to lower the mean can look like progress while the felt experience does not change at all."
- mistake: "Quoting a p99.9 from a few hundred samples"
  fix: "The p99.9 cuts the slowest 0.1%, so a few hundred samples expect at most one request in that tail and the number is noise. Collect thousands for a believable p99 and tens of thousands for a p99.9. Match the sample count to the deepest percentile you intend to quote, or do not quote it."
- mistake: "Averaging the slowest 1% of samples and calling it the p99"
  fix: "The p99 is the single value at rank 0.99*N in the sorted samples -- the threshold 99% of requests beat -- not the mean of the tail. Averaging the tail throws away the very spread that makes the tail interesting and gives a number with no clear meaning. Sort and select by position."
- mistake: "Trusting a closed-loop load tester's p99 against a service that queues"
  fix: "When the server stalls, a closed loop stalls with it and under-counts exactly the slow period, so the reported tail is far too optimistic -- coordinated omission. Use an open-model generator like wrk2 that fires at a fixed rate, or a tool that back-fills the omitted samples, before quoting a tail as fact."
- mistake: "Writing a check that expects an exact p99 in milliseconds"
  fix: "The absolute figures wobble with the box and the coin flips and will flake. Assert the invariant instead -- the percentiles are ordered and the mean sits far below the p99 -- by computing the comparisons, capturing a verdict with cap, and asserting on the verdict with assert-evidence."
```
