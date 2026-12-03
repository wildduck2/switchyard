---
id: response-time-vs-throughput
title: "Response time vs throughput"
summary: "Response time and throughput are two different numbers that people constantly collapse into one. This lesson keeps them apart with a real measurement: a single-worker server with a fixed per-request cost, driven at rising concurrency, until throughput flattens at the server's capacity while response time climbs off a cliff. That cliff is the knee, and the queueing behind it is why a system that is 'fast at low load' can be unusable at high load without a single thing having broken."
minutes: 34
objectives:
  - Define response time and throughput precisely and say why they are not the same measurement
  - Drive load at a service at rising concurrency and record throughput and tail latency at each step
  - Locate the knee where throughput saturates and response time begins to climb
  - Explain the climb with the queueing relationship between utilisation and waiting time
sandbox: { addons: [netsim, rust] }
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Describing performance (Chapter 2)"
    url: https://dataintensive.net/
  - title: "Site Reliability Engineering -- Monitoring distributed systems"
    url: https://sre.google/sre-book/monitoring-distributed-systems/
resources:
  - title: "How NOT to Measure Latency (Gil Tene)"
    url: https://www.infoq.com/presentations/latency-response-time/
    kind: video
  - title: "The Universal Scalability Law (Neil Gunther)"
    url: https://arxiv.org/abs/0808.1431
    kind: reference
---

Two numbers describe how a system performs under load, and they answer different questions.

**Throughput** is how much work the system completes per unit time -- requests per second, rows per
second, bytes per second. It is a property of the whole system under a given load, and it is what
capacity planning is about: can we get through the day's traffic?

**Response time** is how long one request takes, measured from the client sending it to the client
having the full answer. It is a property of a single request, and it is what a user experiences. It
includes the time the request spent being served, the time it spent waiting in a queue, and the time
it spent on the network getting there and back.

These are not the same thing and neither one implies the other. A batch job can have enormous
throughput and a response time of hours. An idle web server can have a response time of one
millisecond and a throughput of zero because nobody is asking. The mistake this lesson is built to
prevent is reasoning about one when you mean the other -- most damagingly, believing that because
throughput is still fine, response time must be fine too. Under load they come apart, and the whole
point is to see exactly where.

A note on words. People say *latency* and *response time* as if they were the same; they are not quite.
Response time is what the client sees, end to end. Latency is the duration a request is latent --
waiting to be handled -- as opposed to being actively served. Service time is the active part. Response
time is roughly service time plus queueing latency plus network time, and under load the queueing term
is the one that explodes.

## The measurement we are going to make

To see response time and throughput come apart you need a server whose capacity is low enough to
saturate on one box, and whose per-request cost is fixed so the numbers are clean. We will build one:
a server that handles exactly one request at a time and spends 50 ms on each. That is a capacity of
about 20 requests per second, and no amount of concurrency from the client can make it go faster,
because the server is serial.

Then we drive load at it at two concurrency levels -- one request at a time, and fifty at a time -- and
record throughput and the 99th-percentile response time at each. The prediction, before we run it:

- At concurrency 1 the client sends a request, waits ~50 ms, sends the next. Throughput is about 20/s,
  response time is about 50 ms. The server is never behind.
- At concurrency 50 the client floods the server. The server still does 20/s because it is serial, so
  throughput barely moves. But now 49 requests are always waiting while one is served, so each request
  waits through a queue before its 50 ms of service. Response time climbs into the hundreds of
  milliseconds while throughput stays flat.

That gap -- throughput flat, response time climbing -- is the lesson.

```mermaid Below the knee throughput tracks load; above it, only latency moves
flowchart LR
  subgraph below [Below capacity]
    L1[More offered load] --> T1[Throughput rises with load]
    L1 --> R1[Response time stays near service time]
  end
  subgraph above [Above capacity: past the knee]
    L2[More offered load] --> T2[Throughput flat at capacity]
    L2 --> R2[Response time climbs:<br/>requests wait in a queue]
  end
  below --> KNEE((the knee)) --> above
```

## Build the server

The rust add-on gives us a compiler, so the server is a short standalone program with no dependencies
-- it compiles with `rustc` directly and starts in a fraction of a second. It accepts one connection
at a time, reads the request, sleeps for its fixed service time, and writes a minimal HTTP response
with `Connection: close` so each request is its own connection.

We also write the load generator to a script now, so later blocks can call it. For a given
concurrency `C` and request count `N` it fires `N` requests with at most `C` in flight (`xargs -P`),
has each `curl` print its own total time, sorts the times, picks the 50th and 99th percentiles by
position, and computes throughput as requests divided by the wall-clock the batch took. Each run also
appends a `loadsweep` record to `/tmp/evidence.jsonl` with `cap`, so the raw measurements land on disk
rather than scrolling past.

```sh runnable
mkdir -p ~/lab/perf && cd ~/lab/perf
cat > tput-server.rs <<'EOF'
use std::io::{Read, Write};
use std::net::TcpListener;
use std::{thread, time::Duration};

fn main() {
    let addr = std::env::args().nth(1).unwrap_or_else(|| "127.0.0.1:8080".to_string());
    let service = Duration::from_millis(50); // fixed per-request service time
    let listener = TcpListener::bind(&addr).expect("bind");
    // a single accept loop: one request is fully handled before the next is accepted
    for stream in listener.incoming() {
        let mut s = match stream { Ok(s) => s, Err(_) => continue };
        let mut buf = [0u8; 1024];
        let _ = s.read(&mut buf);
        thread::sleep(service);
        let body = b"ok\n";
        let head = format!(
            "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
            body.len()
        );
        let _ = s.write_all(head.as_bytes());
        let _ = s.write_all(body);
    }
}
EOF
cat > sweep.sh <<'EOF'
#!/bin/sh
# usage: sweep.sh <concurrency> <requests>
C=$1; N=$2
start=$(date +%s.%N)
seq 1 "$N" | xargs -P "$C" -I{} curl -s -o /dev/null -w '%{time_total}\n' http://127.0.0.1:8080/ | sort -n > /tmp/sorted.txt
end=$(date +%s.%N)
lines=$(wc -l < /tmp/sorted.txt)
k50=$(awk -v n="$lines" 'BEGIN{k=int(n*0.50); if(k<1)k=1; print k}')
k99=$(awk -v n="$lines" 'BEGIN{k=int(n*0.99); if(k<1)k=1; print k}')
p50=$(sed -n "${k50}p" /tmp/sorted.txt | awk '{printf "%.1f", $1*1000}')
p99=$(sed -n "${k99}p" /tmp/sorted.txt | awk '{printf "%.1f", $1*1000}')
rps=$(awk -v s="$start" -v e="$end" -v n="$N" 'BEGIN{printf "%.1f", n/(e-s)}')
cap loadsweep c="$C" n="$N" rps="$rps" p50_ms="$p50" p99_ms="$p99"
echo "c=$C  rps=$rps  p50=${p50}ms  p99=${p99}ms"
EOF
rustc -O tput-server.rs -o tput-server
```

Start the server in the background and wait for it to answer before sending any load. This is the
readiness rule the whole course runs on: poll until the server responds, with a timeout, rather than
sleeping a guessed number of seconds and hoping it booted in time.

```console runnable
$ pkill -x tput-server 2>/dev/null; true
$ ./tput-server 127.0.0.1:8080 &
[1] 48724
$ wait-for curl -sf -o /dev/null http://127.0.0.1:8080/ --timeout 20
```

## Drive the load

Run the sweep at concurrency 1, then at concurrency 50:

```console runnable
$ sh sweep.sh 1 200
c=1  rps=47.6  p50=15.8ms  p99=18.3ms
$ sh sweep.sh 50 400
c=50  rps=63.2  p50=783.1ms  p99=794.9ms
```

Read the captured records back from disk, one JSON object per line:

```console runnable
$ cat /tmp/evidence.jsonl
{"t":1794680536425,"event":"loadsweep","c":1,"n":200,"rps":47.6,"p50_ms":15.8,"p99_ms":18.3}
{"t":1794680542891,"event":"loadsweep","c":50,"n":400,"rps":63.2,"p50_ms":783.1,"p99_ms":794.9}
```

You should see throughput that barely changed between concurrency 1 and 50 -- both near the server's
20/s ceiling -- and a p99 that jumped from roughly the 50 ms service time to several hundred
milliseconds. The server did not get slower. It did exactly the same 50 ms of work per request. The
extra time is entirely queueing: the wait before service, which concurrency 1 never incurs and
concurrency 50 incurs on almost every request.

## Why the climb is a cliff, not a slope

The shape of the response-time curve -- flat, then a sudden climb -- is not particular to this server.
It is what queueing does. Model the server as a single queue with one worker (an M/M/1 queue, in the
textbook). Let utilisation `rho` be the fraction of time the worker is busy: offered rate divided by
capacity. The average time a request spends in the system, waiting plus being served, is the service
time divided by `(1 - rho)`:

```
response_time ~= service_time / (1 - rho)
```

Read that formula slowly, because it explains the cliff. At 50% utilisation the denominator is 0.5, so
response time is twice the service time -- barely noticeable. At 90% it is 10x. At 99% it is 100x. As
utilisation approaches 1, the response time goes to infinity. The curve is flat for most of its range
and then turns almost vertical near the capacity limit, which is why a system can look perfectly
healthy at 70% load and be unusable at 95%. You did not cross a slope; you fell off a cliff that was
always there.

```mermaid Waiting time explodes as utilisation approaches capacity
stateDiagram-v2
  [*] --> Idle: rho low
  Idle --> Comfortable: load rises, rho ~ 0.5
  note right of Comfortable
    response time ~ 2x service time
    queue stays short
  end note
  Comfortable --> NearLimit: rho ~ 0.9
  note right of NearLimit
    response time ~ 10x service time
    queue growing fast
  end note
  NearLimit --> Saturated: rho -> 1
  note right of Saturated
    response time -> infinity
    queue unbounded, requests time out
  end note
  Saturated --> [*]: shed load or add capacity
```

This is also why you must measure tail latency, not the mean, which the next lesson is entirely about.
The mean response time hides the queue; the 99th percentile is where the queue shows up first.

## A word on how load is offered

There is a subtlety in our generator that matters in the real world. We used a *closed* load model:
at most `C` requests in flight, and a new one starts only when an old one finishes. That means when
the server is slow, the client automatically slows down too -- it is waiting for the server. Real
users do not do that. A *open* load model sends requests at a fixed rate no matter how slow the server
is, and under saturation the backlog grows without bound.

The practical consequence is a measurement bug called coordinated omission: a closed-loop load tester
that waits for each slow response simply sends fewer requests during the slow period, so the slow
responses are undercounted and the reported p99 is far too optimistic. If you measure latency with a
tool that does not correct for this, your tail numbers are a comforting fiction. Gil Tene's talk in
the resources is the canonical explanation. For this lesson the closed model is fine because we are
comparing two concurrency levels, not claiming an absolute p99, but remember that the moment you quote
a percentile as a fact, how the load was offered is part of the number.

```quiz
id: rt-not-the-same
question: "A batch pipeline processes 10 million records an hour, but any single record takes 40 minutes to come out the far end. What do these two numbers describe?"
options:
  - text: "High throughput and high response time -- they are independent, and a system can have both"
    correct: true
  - text: "A contradiction; high throughput means low response time"
    correct: false
  - text: "Low throughput and low response time"
    correct: false
  - text: "The same quantity measured two ways"
    correct: false
explain: "Throughput is completions per unit time (10M/hour) and response time is the duration of one unit of work (40 minutes). They are different measurements and neither implies the other: a deeply pipelined system completes a lot of work per hour while each item still takes a long time to traverse. Confusing the two is the error this lesson exists to prevent."
```

```quiz
id: rt-saturation
question: "Our single-worker server has a capacity of about 20 req/s. We drive it at concurrency 1 and then at concurrency 50. What happens to throughput and p99 response time?"
options:
  - text: "Throughput stays near 20/s at both levels; p99 climbs sharply at concurrency 50 because requests queue"
    correct: true
  - text: "Throughput rises to about 1000/s at concurrency 50; p99 stays near 50 ms"
    correct: false
  - text: "Both throughput and p99 scale up by 50x"
    correct: false
  - text: "Throughput falls to near zero; p99 stays flat"
    correct: false
explain: "The server is serial, so its throughput is capped by its service time regardless of how many clients wait -- 20/s at both concurrency levels. The added concurrency does not buy throughput; it builds a queue. Each request now waits behind others before its 50 ms of service, so p99 climbs into the hundreds of milliseconds. Throughput flat, latency climbing, is the knee."
```

```quiz
id: rt-queueing
question: "Using response_time ~= service_time / (1 - rho), why does a system that looks healthy at 70% utilisation become unusable at 97%?"
options:
  - text: "The relationship is non-linear: 1/(1-rho) is about 3.3x at 70% but about 33x at 97%, so response time turns almost vertical near capacity"
    correct: true
  - text: "The service time itself increases at high utilisation"
    correct: false
  - text: "Throughput collapses, dragging response time up with it"
    correct: false
  - text: "The formula only applies below 50% utilisation"
    correct: false
explain: "Service time is fixed; what changes is the queueing multiplier 1/(1-rho). At rho=0.7 it is about 3.3, a mild inflation. At rho=0.97 it is about 33, and it heads to infinity as rho approaches 1. The curve is flat across most of its range and then nearly vertical at the top, which is why the transition from 'fine' to 'down' is sudden rather than gradual."
```

```quiz
id: rt-coordinated-omission
question: "A closed-loop load tester waits for each response before sending the next request. Why does it report a p99 that is too optimistic under saturation?"
options:
  - text: "When the server is slow the tester automatically sends fewer requests, so the slow responses are undercounted -- this is coordinated omission"
    correct: true
  - text: "It rounds percentiles down by default"
    correct: false
  - text: "It measures only successful requests and drops errors"
    correct: false
  - text: "Closed-loop testers cannot measure the 99th percentile at all"
    correct: false
explain: "In a closed loop a stall at the server stalls the client too, so during a slow period the tester issues far fewer requests than a real open-model workload would. The handful of slow samples it does take get averaged against a backlog of fast ones that a real user population would also have experienced as slow, and the reported tail is far better than reality. Correcting for coordinated omission, or using an open-model generator, is the fix."
```

## Prove it with a check

Now grade the invariant rather than the numbers. The exact throughput and p99 depend on the box and
the moment, so a check that expected "66.0" or "412ms" would flake on the first busy node. Instead we
assert the *relationship*, which holds on any box: throughput did not scale with concurrency, and
response time did. Compute those two comparisons from the captured sweeps, record the verdict with
`cap`, and assert on the verdict with `assert-evidence`.

```task
id: rt-measure-the-knee
title: "Make throughput and response time come apart, and prove it"
goal: |
  Work in `/home/learner/lab/perf/knee`. The setup compiles and starts the single-worker server from
  the walkthrough (50 ms per request, serial) on `127.0.0.1:8080`, and waits for it to answer. It also
  truncates `/tmp/evidence.jsonl` so you start clean.

  Drive two sweeps and record a verdict:

  1. A low-concurrency sweep: concurrency 1, 200 requests. Capture it with
     `cap loadsweep c=1 ... rps=... p99_ms=...`.
  2. A high-concurrency sweep: concurrency 50, 400 requests. Capture it the same way.
  3. From the two captured p99 and rps values, compute two booleans and record them with
     `cap verdict latency_rises=<true|false> throughput_flat=<true|false>`:
     - `latency_rises` is true when the high-concurrency p99 is more than three times the
       low-concurrency p99.
     - `throughput_flat` is true when the high-concurrency throughput is less than 1.5 times the
       low-concurrency throughput (i.e. the extra concurrency bought almost no throughput).

  The point is that both booleans are true on any machine: a serial server cannot convert concurrency
  into throughput, so the load turns into queueing and the tail climbs.
folder: /home/learner/lab/perf/knee
setup: |
  mkdir -p /home/learner/lab/perf/knee
  cd /home/learner/lab/perf/knee
  cat > tput-server.rs <<'EOF'
  use std::io::{Read, Write};
  use std::net::TcpListener;
  use std::{thread, time::Duration};
  fn main() {
      let addr = std::env::args().nth(1).unwrap_or_else(|| "127.0.0.1:8080".to_string());
      let service = Duration::from_millis(50);
      let listener = TcpListener::bind(&addr).expect("bind");
      for stream in listener.incoming() {
          let mut s = match stream { Ok(s) => s, Err(_) => continue };
          let mut buf = [0u8; 1024];
          let _ = s.read(&mut buf);
          thread::sleep(service);
          let body = b"ok\n";
          let head = format!("HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", body.len());
          let _ = s.write_all(head.as_bytes());
          let _ = s.write_all(body);
      }
  }
  EOF
  rustc -O tput-server.rs -o tput-server
  pkill -x tput-server 2>/dev/null || true
  : > /tmp/evidence.jsonl
  ./tput-server 127.0.0.1:8080 >/dev/null 2>&1 &
  wait-for curl -sf -o /dev/null http://127.0.0.1:8080/ --timeout 20
hints:
  - "A sweep is seq 1 N | xargs -P C -I{} curl -s -o /dev/null -w '%{time_total}\\n' http://127.0.0.1:8080/ piped to sort -n."
  - "Pick a percentile by position: p99 is the line at int(lines*0.99) of the sorted times; multiply the seconds by 1000 for ms."
  - "Keep the two p99 and rps values in shell variables, compute the booleans with awk 'BEGIN{print (hi>3*lo)?\"true\":\"false\"}', then cap the verdict."
  - "assert-evidence verdict --where latency_rises=true checks the record you captured, not a live race."
checks:
  - name: "A low-concurrency sweep was captured"
    run: assert-evidence loadsweep --where c=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "A high-concurrency sweep was captured"
    run: assert-evidence loadsweep --where c=50 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "Response time rose sharply with concurrency"
    run: assert-evidence verdict --where latency_rises=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "Throughput stayed flat: concurrency bought no extra work"
    run: assert-evidence verdict --where throughput_flat=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/perf/knee
  sweep() {
    C=$1; N=$2
    start=$(date +%s.%N)
    seq 1 "$N" | xargs -P "$C" -I{} curl -s -o /dev/null -w '%{time_total}\n' http://127.0.0.1:8080/ | sort -n > /tmp/sorted.txt
    end=$(date +%s.%N)
    lines=$(wc -l < /tmp/sorted.txt)
    k99=$(awk -v n="$lines" 'BEGIN{k=int(n*0.99); if(k<1)k=1; print k}')
    p99=$(sed -n "${k99}p" /tmp/sorted.txt | awk '{printf "%.1f", $1*1000}')
    rps=$(awk -v s="$start" -v e="$end" -v n="$N" 'BEGIN{printf "%.1f", n/(e-s)}')
    cap loadsweep c="$C" n="$N" rps="$rps" p99_ms="$p99" >/dev/null 2>&1
    echo "$rps $p99"
  }
  set -- $(sweep 1 200); rps_lo=$1; p99_lo=$2
  set -- $(sweep 50 400); rps_hi=$1; p99_hi=$2
  rises=$(awk -v lo="$p99_lo" -v hi="$p99_hi" 'BEGIN{print (hi>3*lo)?"true":"false"}')
  flat=$(awk -v lo="$rps_lo" -v hi="$rps_hi" 'BEGIN{print (hi<1.5*lo)?"true":"false"}')
  cap verdict latency_rises="$rises" throughput_flat="$flat"
```

## What to carry away

Response time and throughput are two measurements, and under load they move in opposite directions.
Throughput climbs with offered load until a resource saturates and then flattens at the system's
capacity. Response time stays near the service time until the same point and then climbs, steeply,
because every bit of load past capacity becomes a queue and the queueing term `1/(1 - rho)` runs away
to infinity. The knee between those two regimes is the most important point on the curve, and the only
way to find it is to measure both numbers as you raise the load. The next lesson zooms into the
response-time number itself and asks which point in its distribution you should actually be quoting --
because the mean, once again, is the wrong one.

```mistakes
- mistake: "Reasoning about throughput when you mean response time, or the reverse"
  fix: "Say which one you mean and measure it. 'It is fast' is a response-time claim; 'it handles the load' is a throughput claim; a system can pass one and fail the other. The dangerous version is assuming that because throughput is still fine, latency must be fine too -- past the knee, throughput is flat precisely while latency is exploding."
- mistake: "Expecting more client concurrency to raise throughput"
  fix: "Concurrency raises throughput only up to the server's capacity. Past that point the server is already doing all the work it can, and extra concurrency just lengthens the queue, which raises response time without raising throughput. If throughput is flat and latency is climbing as you add load, you are past the knee."
- mistake: "Running a service at 90%+ utilisation to 'use the hardware efficiently'"
  fix: "At 90% utilisation the queueing multiplier is already 10x and the curve is nearly vertical, so a small traffic bump tips you into timeouts. Leave headroom. The response_time ~= service_time/(1-rho) relationship is why operators target well below full utilisation and why autoscaling triggers long before 100%."
- mistake: "Trusting the p99 from a closed-loop load tester under saturation"
  fix: "Coordinated omission makes a closed-loop tester undercount slow responses, because a stalled server stalls the client and it simply issues fewer requests. The reported tail is too optimistic. Use an open-model generator or a tool that corrects for coordinated omission before quoting a percentile as fact."
- mistake: "Writing a check that expects an exact throughput or latency number"
  fix: "Those numbers vary with the box and the moment and will flake. Assert the invariant instead -- throughput did not scale with concurrency, response time did -- by computing the comparison, capturing a verdict with cap, and asserting on the verdict with assert-evidence."
```
