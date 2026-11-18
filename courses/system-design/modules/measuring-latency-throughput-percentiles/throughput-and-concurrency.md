---
id: throughput-and-concurrency
title: "Throughput and concurrency"
summary: "Throughput is not a property you read off a spec sheet; it is a number you measure by driving load at a running service and counting completions against the wall clock. This lesson builds the measuring rig the rest of the course leans on: a tiny server with a known capacity, a load generator that holds a fixed number of requests in flight, and a throughput number computed as requests divided by elapsed time. You sweep concurrency from one to many and watch throughput climb while there is spare capacity and then flatten once the bottleneck is full, and you tie the shape to Little's law so the numbers are not a surprise."
minutes: 32
objectives:
  - "Define throughput as completions per unit time and measure it by counting requests against the wall clock"
  - "Drive load at a service with a fixed number of requests in flight using xargs -P, and compute requests per second"
  - "Sweep concurrency and show throughput rising while capacity is spare, then flattening once the bottleneck is full"
  - "Relate concurrency, throughput and latency with Little's law so the measured curve is predictable rather than mysterious"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Describing performance (Chapter 2)"
    url: https://dataintensive.net/
  - title: "Site Reliability Engineering -- Monitoring distributed systems"
    url: https://sre.google/sre-book/monitoring-distributed-systems/
resources:
  - title: "How NOT to Measure Latency (Gil Tene)"
    url: https://www.infoq.com/presentations/latency-response-time/
    kind: video
  - title: "wrk2 -- a constant-throughput HTTP benchmarking tool"
    url: https://github.com/giltene/wrk2
    kind: tool
    note: "An open-model generator that corrects for coordinated omission; the grown-up version of the loop you build here."
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

Every later lesson in this course ends the same way: it makes a claim and then measures it, because a
claim about a distributed system that has not been measured is a guess wearing a suit. This module is
where you build the measuring tools, and the first tool is the simplest one to describe and the
easiest one to get subtly wrong: how fast is a service.

"How fast" splits immediately into two different numbers that people collapse into one. **Throughput**
is how much work the system completes per unit time -- requests per second, rows per second, bytes per
second. **Response time** is how long one request takes, start to finish. They answer different
questions and they do not imply each other, and the full argument about why lives in Part 1. This
lesson is about throughput and how you actually get a trustworthy number out of a running service,
because throughput is the one people quote most and measure worst.

The trap is that throughput is not a fixed property of a service. It depends on how hard you push.
Ask a service how many requests per second it does and the only honest answer is a question back: at
what concurrency? Push one request at a time and you measure one thing; push a hundred at a time and
you measure another. So the measurement is never a single number; it is a curve of throughput against
offered concurrency, and reading that curve is the skill.

## What throughput is, as an arithmetic

Throughput has no mystery in it. Send `N` requests, time how long the batch took from the first going
out to the last coming back, and divide:

```
throughput = N / elapsed_seconds
```

That is it. The whole craft is in making `elapsed_seconds` mean what you think it means -- that the
clock started when the first request left and stopped when the last reply arrived, and that nothing
but the service under test sat on the critical path in between. Get a wrong `elapsed` and you get a
wrong throughput that looks exactly as authoritative as a right one.

The other half of the rig is concurrency: how many requests are in flight at once. We will use a
**closed** load model, the easy one to build with shell tools -- at most `C` requests outstanding, and
a new one starts only when an old one finishes. The alternative, an **open** model that fires at a
fixed rate regardless of how the server is coping, matters enormously once you start quoting
percentiles, and the next lesson says why. For measuring throughput against concurrency, closed is
exactly the right shape: you dial `C` and read the throughput it produces.

## The rig: a server with a capacity you chose

To trust a throughput measurement you want a server whose capacity you already know, so you can check
the measurement against the truth. The rust add-on gives us a compiler, so the server is a short
standalone program that builds with `rustc` and starts in a fraction of a second. It handles each
connection on its own thread, but it holds a **counting semaphore of K permits**, so at most `K`
requests are ever being served at once; each served request costs a fixed `service` milliseconds.
That makes its capacity a number you can write down in advance: `K / service` requests per second. A
pool of 4 permits at 10 ms each is a ceiling of 400 per second, and no amount of client concurrency
can push it past that, because the fifth concurrent request waits for a permit before its clock even
starts ticking service.

```sh runnable
mkdir -p ~/lab/perf && cd ~/lab/perf
cat > cap-server.rs <<'EOF'
use std::io::{Read, Write};
use std::net::TcpListener;
use std::sync::{Arc, Condvar, Mutex};
use std::{thread, time::Duration};

fn main() {
    let addr = std::env::args().nth(1).unwrap_or_else(|| "127.0.0.1:8080".to_string());
    // service time in ms (argv 2) and the number of worker permits (argv 3)
    let service: u64 = std::env::args().nth(2).and_then(|s| s.parse().ok()).unwrap_or(10);
    let permits: i64 = std::env::args().nth(3).and_then(|s| s.parse().ok()).unwrap_or(4);
    let listener = TcpListener::bind(&addr).expect("bind");
    // a counting semaphore: at most `permits` requests are in service at any instant
    let sem = Arc::new((Mutex::new(permits), Condvar::new()));
    for stream in listener.incoming() {
        let mut s = match stream { Ok(s) => s, Err(_) => continue };
        let sem = sem.clone();
        thread::spawn(move || {
            let mut buf = [0u8; 1024];
            let _ = s.read(&mut buf);
            // acquire a permit (block until one is free), then serve for `service` ms
            {
                let (lock, cv) = &*sem;
                let mut n = lock.lock().unwrap();
                while *n <= 0 { n = cv.wait(n).unwrap(); }
                *n -= 1;
            }
            thread::sleep(Duration::from_millis(service));
            {
                let (lock, cv) = &*sem;
                let mut n = lock.lock().unwrap();
                *n += 1;
                cv.notify_one();
            }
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
cat > rps.sh <<'EOF'
#!/bin/sh
# usage: rps.sh <concurrency> <requests>
# fires N requests with at most C in flight, times the whole batch, prints requests/second
C=$1; N=$2
start=$(date +%s.%N)
seq 1 "$N" | xargs -P "$C" -I{} curl -s -o /dev/null http://127.0.0.1:8080/
end=$(date +%s.%N)
rps=$(awk -v s="$start" -v e="$end" -v n="$N" 'BEGIN{printf "%.1f", n/(e-s)}')
cap loadsweep c="$C" n="$N" rps="$rps"
echo "c=$C  requests=$N  rps=$rps"
EOF
rustc -O cap-server.rs -o cap-server
```

Two files. `cap-server.rs` is the service; `rps.sh` is the measuring loop. Read the loop slowly,
because it is the whole method in seven lines. `seq 1 N` prints the numbers 1 to `N`, one per line.
`xargs -P C -I{}` reads those lines and runs the `curl` command for each, keeping at most `C` running
at any moment -- that is the concurrency dial. Each `curl` throws its body away (`-o /dev/null`) and
stays silent (`-s`); we do not care what any single request did, only that it completed. The `date`
calls bracket the batch, and `awk` does the division. The `cap` line writes the result to
`/tmp/evidence.jsonl` as one JSON object, so the measurement lands on disk instead of scrolling past.

Start the server with a 10 ms service time and 4 permits -- a 400-per-second ceiling -- and **wait for
readiness** before sending a single request. Polling until the server answers, with a timeout, is the
rule the whole course runs on; sleeping a guessed number of seconds is a bet on how fast the box
booted, and you lose that bet on a busy node.

```console runnable
$ cd ~/lab/perf
$ pkill -x cap-server 2>/dev/null; true
$ : > /tmp/evidence.jsonl
$ ./cap-server 127.0.0.1:8080 10 4 &
[1] 85076
$ wait-for curl -sf -o /dev/null http://127.0.0.1:8080/ --timeout 20
```

## Sweep the concurrency

Now dial `C` up and read the throughput at each step. Below the ceiling, throughput should track
concurrency almost exactly, because a closed loop with `C` requests in flight through a service that
takes `service` seconds delivers about `C / service` requests per second. Once `C` reaches the number
of permits the server is saturated, and pushing `C` higher adds requests that only wait, so throughput
flattens at `K / service`.

```console runnable
$ sh rps.sh 1 200
c=1  requests=200  rps=63.9
$ sh rps.sh 4 400
c=4  requests=400  rps=263.5
$ sh rps.sh 16 800
c=16  requests=800  rps=358.5
$ sh rps.sh 64 800
c=64  requests=800  rps=280.2
```

Read the captured records back, one JSON object per line:

```console runnable
$ cat /tmp/evidence.jsonl
{"t":1794683183803,"event":"loadsweep","c":1,"n":200,"rps":63.9}
{"t":1794683185389,"event":"loadsweep","c":4,"n":400,"rps":263.5}
{"t":1794683187698,"event":"loadsweep","c":16,"n":800,"rps":358.5}
{"t":1794683190726,"event":"loadsweep","c":64,"n":800,"rps":280.2}
```

You should see throughput near 100 per second at `C=1` (one request at a time through a 10 ms service
is 100 per second), climb to near 400 at `C=4` as the loop fills all four permits, and then sit at
roughly 400 at `C=16` and `C=64`. The server did not get faster or slower between the last three runs.
At `C=4` you were exactly filling its capacity; past that the extra concurrency bought nothing but a
queue of requests waiting for a permit. That flat ceiling is the service's throughput, and the only
way to find it was to push past it and watch the number stop moving.

```mermaid The load loop holds C requests in flight against a K-permit server
flowchart LR
  SEQ["seq 1 N<br/>(N request slots)"] --> XARGS["xargs -P C<br/>at most C curls at once"]
  XARGS --> SVC
  subgraph SVC["cap-server: K permits"]
    direction TB
    Q["requests waiting<br/>for a permit"] --> W["K in service<br/>(service ms each)"]
  end
  W --> DONE["completions counted<br/>rps = N / elapsed"]
```

## Why the curve has that shape: Little's law

The shape -- rising, then flat -- is not an accident of this server. It is Little's law, the one piece
of queueing arithmetic that holds for any stable system regardless of how it works inside. In a system
with `L` requests in flight on average, arriving and completing at throughput `X`, where each spends
`W` in the system on average:

```
L = X * W
```

Rearrange it to `X = L / W`. In our closed loop, `L` is the concurrency `C` you dialled -- that many
requests are always in flight. So throughput `X` is `C / W`, where `W` is the time a request spends in
the system. While there is a free permit, a request spends only its service time in the system, `W`
is a flat 10 ms, and `X = C / 0.010` rises straight with `C`: 100, then 400. Once every permit is busy,
a new request's `W` includes the time it waits for a permit, and `W` grows exactly fast enough to hold
`X` pinned at the ceiling. The law is not violated at saturation; the waiting term absorbs all the
extra concurrency. That is why throughput cannot exceed `K / service` no matter how hard you push, and
why the curve bends where it does.

Little's law gets a full treatment with a back-of-the-envelope lesson in Part 1; here it is the reason
your measured curve is predictable instead of mysterious. If you measure a throughput-vs-concurrency
curve that does *not* flatten, you have not found the bottleneck yet -- push harder.

```mermaid Throughput tracks concurrency until a resource saturates, then flattens
stateDiagram-v2
  [*] --> Spare: C below K permits
  note right of Spare
    W ~ service time (flat)
    X = C / W rises with C
  end note
  Spare --> Full: C reaches K permits
  note right of Full
    every permit busy
    X pinned at K / service
  end note
  Full --> Saturated: C beyond K permits
  note right of Saturated
    extra C only waits
    W grows, X stays flat
  end note
  Saturated --> [*]: add capacity or shed load
```

## One honest number needs an honest clock

The measurement has two failure modes worth naming now, because they will quietly corrupt every
benchmark you ever run.

The first is **warm-up**. The very first requests to a fresh server pay costs that steady-state
requests do not: TCP connection setup to a cold stack, code paths and caches that are not warm, a
just-in-time compiler that has not run. Our server is deliberately trivial so this is small, but on a
real service the first second of a benchmark measures the warm-up, not the service, and folding it
into the throughput number drags it down. Real benchmarking tools run a warm-up phase whose results
they discard. When the number matters, do the same.

The second is counting the wrong thing in `elapsed`. If your load generator is slower than the service
-- if the shell, the `curl` forks, or the `xargs` scheduling cannot keep `C` requests genuinely in
flight -- then you are measuring the generator, not the server, and the throughput you report is the
client's ceiling with the server's name on it. This is why serious load tests use a compiled generator
and often a second machine: you must be sure the thing you are timing is the thing under test. For this
lab the server is slow on purpose (10 ms per request) so the shell loop keeps up easily, and the number
is the server's. The moment your service is faster than a few milliseconds, suspect your generator
first.

```quiz
id: tc-two-numbers
question: "You are asked 'how many requests per second does this service do?' Why is a single number not a complete answer?"
options:
  - text: "Throughput depends on how hard you push: it rises with offered concurrency until a resource saturates, so the honest answer is a curve of throughput against concurrency, not one number"
    correct: true
  - text: "Because throughput and response time are the same measurement, so you must quote both"
    correct: false
  - text: "Because requests per second changes only with the hardware, which the question did not specify"
    correct: false
  - text: "Because a single number would be the mean, and means are always misleading"
    correct: false
explain: "Throughput is not a fixed property of a service; it is a function of offered load. At low concurrency you measure the load you happened to apply, not the capacity. The number stops moving only once you have pushed past the bottleneck, so the trustworthy artefact is the whole throughput-vs-concurrency curve, and the single headline figure is the flat ceiling at the top of it."
```

```quiz
id: tc-littles-law
question: "Our closed loop holds C requests in flight against a server whose requests each spend W in the system on average. By Little's law, what is the throughput X?"
options:
  - text: "X = C / W: with C in flight, throughput is concurrency divided by time-in-system, which is why it rises with C while W is flat and pins once W starts growing"
    correct: true
  - text: "X = C * W: throughput is the product of concurrency and time-in-system"
    correct: false
  - text: "X = W / C: throughput falls as concurrency rises"
    correct: false
  - text: "X is independent of C once the server is running"
    correct: false
explain: "Little's law is L = X * W, and in a closed loop the in-flight count L is exactly the concurrency C you dialled. So X = C / W. While a permit is always free, W is just the service time, flat, and X climbs straight with C. Once every permit is busy, each new request's W includes its wait for a permit, and W grows just enough to hold X at the K/service ceiling. The law is never broken; the waiting term absorbs the extra concurrency."
```

```quiz
id: tc-saturation
question: "You sweep C = 1, 4, 16, 64 against the 4-permit, 10 ms server and read rps near 100, 400, 400, 400. What happened between C=16 and C=64?"
options:
  - text: "Nothing to throughput: the server was already saturated at C=4, so the extra concurrency only built a queue of requests waiting for a permit and added no completions per second"
    correct: true
  - text: "The server sped up to absorb the load, keeping rps constant"
    correct: false
  - text: "Throughput should have quadrupled; a flat number means the measurement is broken"
    correct: false
  - text: "The client ran out of connections, so rps was capped artificially"
    correct: false
explain: "Capacity is K/service = 4/0.010 = 400 per second, reached the moment C fills all four permits, which happens at C=4. Beyond that, extra client concurrency cannot create extra service capacity; it only lengthens the queue of requests waiting their turn for a permit. Throughput stays pinned at 400 while response time climbs. Flat throughput under rising concurrency is the signature of a saturated bottleneck, not a broken measurement."
```

```quiz
id: tc-generator
question: "Your real service answers in 200 microseconds and your shell loop reports a throughput far below what the service can do. What is the most likely cause?"
options:
  - text: "You are measuring the load generator, not the server: shell forks and xargs scheduling cannot keep enough requests genuinely in flight against a sub-millisecond service"
    correct: true
  - text: "The service has a hidden rate limiter at exactly that throughput"
    correct: false
  - text: "Little's law does not apply below one millisecond"
    correct: false
  - text: "curl always caps throughput for security reasons"
    correct: false
explain: "A benchmark measures whatever sits on the critical path, and a shell-driven loop of forked curls has its own ceiling that is fine against a 10 ms service and hopeless against a 200 microsecond one. When the generator is slower than the service, you report the client's limit with the server's name on it. Use a compiled, open-model generator (and often a separate machine), and always suspect the generator first when a fast service measures slow."
```

## Prove it with a check

As everywhere in this course, grade the invariant, not the numbers. The exact rps depends on the box
and the moment, so a check that expected "400.0" would flake on the first busy node. The invariants
that hold on any machine are the two features of the curve: throughput rises as concurrency climbs
toward the permit count, and then it saturates. Compute both comparisons from the captured sweeps,
record a verdict, and assert on the verdict.

```task
id: tc-measure-the-curve
title: "Measure throughput against concurrency and prove the curve"
goal: |
  Work in `/home/learner/lab/perf/curve`. The setup compiles and starts the capped server from the
  walkthrough with a 10 ms service time and 4 permits on `127.0.0.1:8080`, waits for it to answer, and
  truncates `/tmp/evidence.jsonl`.

  Drive four sweeps and record a verdict:

  1. Measure throughput at concurrency 1, 4, 16 and 64. Each sweep fires some requests with at most C
     in flight, times the whole batch, and records `cap loadsweep c=<C> n=<N> rps=<value>`. Use at
     least 200 requests at C=1 and more at higher C so each run lasts a second or so.
  2. From the captured rps values, compute two booleans and record them with
     `cap verdict rises=<true|false> saturates=<true|false>`:
     - `rises` is true when the rps at C=4 is more than twice the rps at C=1 (throughput tracked
       concurrency while capacity was spare).
     - `saturates` is true when the rps at C=64 is less than 1.5 times the rps at C=16 (the extra
       concurrency past the ceiling bought almost no throughput).

  Both booleans are true on any machine: a 4-permit server cannot turn more than four requests' worth
  of concurrency into throughput, so the curve must rise then flatten.
folder: /home/learner/lab/perf/curve
setup: |
  mkdir -p /home/learner/lab/perf/curve
  cd /home/learner/lab/perf/curve
  cat > cap-server.rs <<'EOF'
  use std::io::{Read, Write};
  use std::net::TcpListener;
  use std::sync::{Arc, Condvar, Mutex};
  use std::{thread, time::Duration};
  fn main() {
      let addr = std::env::args().nth(1).unwrap_or_else(|| "127.0.0.1:8080".to_string());
      let service: u64 = std::env::args().nth(2).and_then(|s| s.parse().ok()).unwrap_or(10);
      let permits: i64 = std::env::args().nth(3).and_then(|s| s.parse().ok()).unwrap_or(4);
      let listener = TcpListener::bind(&addr).expect("bind");
      let sem = Arc::new((Mutex::new(permits), Condvar::new()));
      for stream in listener.incoming() {
          let mut s = match stream { Ok(s) => s, Err(_) => continue };
          let sem = sem.clone();
          thread::spawn(move || {
              let mut buf = [0u8; 1024];
              let _ = s.read(&mut buf);
              { let (lock, cv) = &*sem; let mut n = lock.lock().unwrap(); while *n <= 0 { n = cv.wait(n).unwrap(); } *n -= 1; }
              thread::sleep(Duration::from_millis(service));
              { let (lock, cv) = &*sem; let mut n = lock.lock().unwrap(); *n += 1; cv.notify_one(); }
              let body = b"ok\n";
              let head = format!("HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", body.len());
              let _ = s.write_all(head.as_bytes());
              let _ = s.write_all(body);
          });
      }
  }
  EOF
  rustc -O cap-server.rs -o cap-server
  pkill -x cap-server 2>/dev/null || true
  fuser -k 8080/tcp 2>/dev/null || true
  for _ in $(seq 1 50); do fuser 8080/tcp >/dev/null 2>&1 || break; sleep 0.3; done
  : > /tmp/evidence.jsonl
  ./cap-server 127.0.0.1:8080 10 4 >/dev/null 2>&1 &
  wait-for curl -sf -o /dev/null http://127.0.0.1:8080/ --timeout 20
hints:
  - "A sweep is seq 1 N | xargs -P C -I{} curl -s -o /dev/null http://127.0.0.1:8080/, bracketed by date +%s.%N to get elapsed, then rps = N/elapsed via awk."
  - "Keep the four rps values in shell variables so you can compare them; capture each with cap loadsweep c=... rps=... as you go."
  - "Compute the booleans with awk 'BEGIN{print (a>2*b)?\"true\":\"false\"}' and cap the verdict; assert-evidence reads the capture, never a live race."
  - "Give the higher-concurrency sweeps more requests (e.g. 400-800) so a run lasts about a second and the rps is stable."
checks:
  - name: "A single-request sweep was captured"
    run: assert-evidence loadsweep --where c=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "A saturating sweep was captured"
    run: assert-evidence loadsweep --where c=64 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "Throughput rose with concurrency while capacity was spare"
    run: assert-evidence verdict --where rises=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "Throughput saturated once the permits were full"
    run: assert-evidence verdict --where saturates=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/perf/curve
  sweep() {
    C=$1; N=$2
    start=$(date +%s.%N)
    seq 1 "$N" | xargs -P "$C" -I{} curl -s -o /dev/null http://127.0.0.1:8080/
    end=$(date +%s.%N)
    rps=$(awk -v s="$start" -v e="$end" -v n="$N" 'BEGIN{printf "%.1f", n/(e-s)}')
    cap loadsweep c="$C" n="$N" rps="$rps" >/dev/null 2>&1
    echo "$rps"
  }
  r1=$(sweep 1 200)
  r4=$(sweep 4 400)
  r16=$(sweep 16 800)
  r64=$(sweep 64 800)
  rises=$(awk -v a="$r4" -v b="$r1" 'BEGIN{print (a>2*b)?"true":"false"}')
  sat=$(awk -v a="$r64" -v b="$r16" 'BEGIN{print (a<1.5*b)?"true":"false"}')
  cap verdict rises="$rises" saturates="$sat" >/dev/null 2>&1
```

## Cleaning up

```console runnable
$ pkill -x cap-server 2>/dev/null; true
[1]+  Terminated                 ./cap-server 127.0.0.1:8080 10 4
```

## What to carry away

Throughput is a measurement, not a fact you look up, and the measurement is `N / elapsed` driven at a
chosen concurrency. Because it depends on how hard you push, the trustworthy artefact is the
throughput-vs-concurrency curve: it rises while there is spare capacity, exactly as Little's law
predicts with `X = C / W`, and it flattens at the bottleneck's ceiling once every unit of capacity is
busy. Push until the number stops moving and you have found the capacity; stop short and you have only
measured the load you happened to apply. Guard the measurement with a readiness wait, a warm-up you
discard, and a load generator you are sure is faster than the service -- otherwise the authoritative
number you report is the client's limit, not the server's. The next lesson keeps the rig and turns to
the other number, the response time, and to the single most important rule about it: quote the tail,
never the mean.

```mistakes
- mistake: "Quoting a service's throughput as one number without saying at what concurrency"
  fix: "Throughput rises with offered load until a bottleneck saturates, so a lone figure is just the load you applied. Measure a curve across concurrency levels and quote the flat ceiling at the top, which is the actual capacity. A number with no concurrency attached is not a measurement, it is a vibe."
- mistake: "Expecting more client concurrency to keep raising throughput"
  fix: "Concurrency raises throughput only up to the bottleneck's capacity (K/service here). Past that, extra concurrency becomes a queue, raising response time while throughput stays pinned. If the number stops climbing as you add load, you have found the capacity -- that flat value is the answer, not a bug."
- mistake: "Folding warm-up requests into the throughput number"
  fix: "The first requests to a cold server pay connection setup, cold caches and un-warmed code paths that steady-state requests do not. Run a warm-up phase and discard it, or the reported throughput is dragged down by costs the service does not normally pay. Real benchmark tools do this for you."
- mistake: "Trusting a shell load loop against a sub-millisecond service"
  fix: "A loop of forked curls has its own throughput ceiling that is fine against a 10 ms service and hopeless against a 200 microsecond one, so you end up measuring the generator. Use a compiled, open-model generator like wrk2 and, when it matters, a separate machine, so the thing you are timing is the thing under test."
- mistake: "Writing a check that expects an exact requests-per-second number"
  fix: "The absolute rps varies with the box and the moment and will flake. Assert the invariant instead -- throughput rose while capacity was spare and flattened once it was full -- by computing the comparisons, capturing a verdict with cap, and asserting on the verdict with assert-evidence."
```
