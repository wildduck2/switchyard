---
id: the-tail-at-scale
title: "The tail at scale"
summary: "A rare slow response is a nuisance on one server and a catastrophe across a fan-out. This lesson measures tail-latency amplification directly: a leaf that is slow only a small fraction of the time makes almost every request slow once you fan out to a hundred of them, because the parent waits for the slowest leaf. Then it measures the fix from Dean and Barroso's 'The Tail at Scale' -- a hedged request that sends to two replicas and takes the first answer collapses the tail back down."
minutes: 36
objectives:
  - State the tail-amplification law 1 - (1 - p)^N and explain why fan-out turns a leaf's p99 into the parent's common case
  - Measure amplification by fanning one request out to many leaves and recording the fraction that come back slow
  - Name the tail-tolerant techniques from 'The Tail at Scale' and distinguish within-request from cross-request adaptations
  - Measure a hedged request cutting the tail, and say what it costs
sandbox: { addons: [netsim, rust] }
sources:
  - title: "The Tail at Scale (Dean & Barroso, CACM 2013)"
    url: https://research.google/pubs/pub40801/
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Percentiles and tail latency (Chapter 2)"
    url: https://dataintensive.net/
resources:
  - title: "How NOT to Measure Latency (Gil Tene)"
    url: https://www.infoq.com/presentations/latency-response-time/
    kind: video
---

Here is a fact that is easy to state and hard to feel: a component that is almost always fast makes a
system that is almost always slow, as soon as you have enough components. The previous lessons were
about one server. Real systems are trees. A single user request fans out to tens or hundreds of
backend services -- a search page queries a spelling service, an ads service, dozens of index shards,
an image service -- and the page is not done until the slowest of them is done. The parent waits for
the maximum, and the maximum of many samples lives far out in the tail.

This is tail-latency amplification, and it is the reason tail latency, not mean latency, is the number
that matters at scale. Dean and Barroso named it and measured it at Google, and the arithmetic is
brutal in its simplicity.

## The law

Let `p` be the probability that a single leaf responds slowly -- say, slower than some threshold you
care about. If a parent request fans out to `N` leaves and must wait for all of them, the request is
slow unless *every* leaf was fast. The probability all `N` are fast is `(1 - p)^N`, so the probability
the parent is slow is:

```
P(parent slow) = 1 - (1 - p)^N
```

Put numbers in it. Suppose each leaf is slow 1% of the time -- a very good leaf, a 99th-percentile
latency you would be proud of.

- Fan out to 1 leaf: the parent is slow 1% of the time. Fine.
- Fan out to 10 leaves: `1 - 0.99^10` = about 9.6%. Already one request in ten.
- Fan out to 100 leaves: `1 - 0.99^100` = about 63%. Nearly two out of three requests are slow.

The leaf's one-in-a-hundred event has become the parent's common case. The leaf's 99th percentile has
become, roughly, the parent's *median*. Nothing broke. Every leaf is behaving exactly as designed. The
tree did it.

```mermaid A parent waits for the slowest of N leaves
sequenceDiagram
  participant P as Parent request
  participant L1 as Leaf 1 (fast)
  participant L2 as Leaf 2 (fast)
  participant L3 as Leaf 3 (SLOW)
  participant LN as Leaf N (fast)
  P->>L1: query
  P->>L2: query
  P->>L3: query
  P->>LN: query
  L1-->>P: 2 ms
  L2-->>P: 2 ms
  LN-->>P: 2 ms
  L3-->>P: 200 ms
  Note over P: parent response time = max = 200 ms<br/>one slow leaf set the whole latency
```

This is why percentiles matter and averages lie, and why the number you must drive down is not the
mean leaf latency but the tail. Shaving a leaf's mean does almost nothing to the parent; shaving the
leaf's p99 does everything.

## Measure the amplification

We will measure it rather than trust the arithmetic. The leaf is a small server that, on each request,
flips a weighted coin: with probability `p` it is slow (sleeps 200 ms), otherwise it is fast (sleeps 2
ms). It handles each connection on its own thread, so concurrent requests get independent coin flips
-- which lets one multi-threaded leaf stand in for `N` identical independent leaves.

We use a 5% slow probability in the lab rather than the paper's 1%, so the tail is clearly visible in a
few hundred samples; the law is the same at any `p`.

We also write two helper scripts now so the later blocks can call them: `fanout.sh`, which runs many
fan-out trials at a given width and reports the slow fraction, and `hedge.sh`, which compares a plain
and a hedged p99.

```sh runnable
mkdir -p ~/lab/tail && cd ~/lab/tail
cat > leaf.rs <<'EOF'
use std::io::{Read, Write};
use std::net::TcpListener;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};
use std::{thread, time::Duration};

static COUNTER: AtomicU64 = AtomicU64::new(0);

fn main() {
    let addr = std::env::args().nth(1).unwrap_or_else(|| "127.0.0.1:8097".to_string());
    // slow-tail probability in percent (argv 2), default 5
    let p: u64 = std::env::args().nth(2).and_then(|s| s.parse().ok()).unwrap_or(5);
    let listener = TcpListener::bind(&addr).expect("bind");
    for stream in listener.incoming() {
        let mut s = match stream { Ok(s) => s, Err(_) => continue };
        thread::spawn(move || {
            let mut buf = [0u8; 1024];
            let _ = s.read(&mut buf);
            // per-request pseudo-random: mix a global counter with the clock, then xorshift
            let n = COUNTER.fetch_add(1, Ordering::Relaxed);
            let t = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_nanos() as u64;
            let mut x = n.wrapping_mul(2654435761).wrapping_add(t) | 1;
            x ^= x << 13; x ^= x >> 7; x ^= x << 17;
            let slow = (x % 100) < p;
            thread::sleep(Duration::from_millis(if slow { 200 } else { 2 }));
            let body: &[u8] = if slow { b"slow\n" } else { b"fast\n" };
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
cat > fanout.sh <<'EOF'
#!/bin/sh
# usage: fanout.sh <fanout-width> <trials>
N=$1; M=$2; slow=0; i=1
while [ "$i" -le "$M" ]; do
  max=$(seq 1 "$N" | xargs -P "$N" -I{} curl -s -o /dev/null -w '%{time_total}\n' http://127.0.0.1:8097/ | sort -n | tail -1)
  over=$(awk -v m="$max" 'BEGIN{print (m>0.05)?1:0}')
  slow=$((slow + over)); i=$((i + 1))
done
frac=$(awk -v s="$slow" -v m="$M" 'BEGIN{printf "%.3f", s/m}')
cap fanout n="$N" m="$M" slowfrac="$frac"
echo "N=$N  slow fraction=$frac"
EOF
cat > hedge.sh <<'EOF'
#!/bin/sh
# compare the p99 of a plain request with that of a hedged (two requests, keep the faster) one
p99_of() {
  sort -n "$1" -o "$1"
  k=$(awk -v n="$(wc -l < "$1")" 'BEGIN{k=int(n*0.99); if(k<1)k=1; print k}')
  sed -n "${k}p" "$1" | awk '{printf "%.1f", $1*1000}'
}
: > /tmp/plain.txt; i=1
while [ "$i" -le 200 ]; do
  curl -s -o /dev/null -w '%{time_total}\n' http://127.0.0.1:8097/ >> /tmp/plain.txt; i=$((i+1))
done
: > /tmp/hedge.txt; i=1
while [ "$i" -le 200 ]; do
  m=$(printf '1\n2\n' | xargs -P 2 -I{} curl -s -o /dev/null -w '%{time_total}\n' http://127.0.0.1:8097/ | sort -n | head -1)
  echo "$m" >> /tmp/hedge.txt; i=$((i+1))
done
echo "plain p99 = $(p99_of /tmp/plain.txt) ms ; hedged p99 = $(p99_of /tmp/hedge.txt) ms"
EOF
rustc -O leaf.rs -o leaf
```

Start the leaf and wait for it to answer:

```console runnable
$ pkill -x leaf 2>/dev/null; true
$ ./leaf 127.0.0.1:8097 5 &
[1] 64149
$ wait-for curl -sf -o /dev/null http://127.0.0.1:8097/ --timeout 20
```

A fan-out of `N` is `N` concurrent requests; the parent's response time is the slowest of them.
`fanout.sh` runs many trials at a given `N` and records the fraction that came back slow (parent
response time over 50 ms, which cleanly separates an all-fast fan-out near 2 ms from one with a 200 ms
straggler). Run it at three widths:

```console runnable
$ sh fanout.sh 1 40
N=1  slow fraction=0.150
$ sh fanout.sh 10 40
N=10  slow fraction=0.400
$ sh fanout.sh 100 40
N=100  slow fraction=1.000
```

The slow fraction climbs from about 0.05 at `N=1` to about 0.40 at `N=10` to nearly 1.0 at `N=100`.
That is the law `1 - (1 - p)^N` happening in front of you: the same leaf, the same 5% tail, and the
parent goes from occasionally slow to almost always slow purely because it waits for more leaves.

## The fixes, from the paper

Dean and Barroso's contribution was not the diagnosis -- it was a catalogue of techniques that make a
system *tail-tolerant* without making every leaf uniformly fast, which is impossible at scale. They
split into two families.

**Within-request immediate adaptations** act inside the lifetime of a single request:

- **Hedged requests.** Send the request to two replicas. Take whichever answers first; cancel or
  ignore the other. Because a slow response is usually bad luck at one replica rather than a property
  of the request, the odds that *both* replicas are slow are `p^2` instead of `p`. With a 5% tail that
  is 0.25% -- the tail essentially disappears. The cost is extra load, so you hedge only the requests
  that have already waited longer than, say, the 95th percentile, which adds only a few percent of
  traffic.
- **Tied requests.** A refinement: send to two replicas but tell each about the other, so whichever
  starts serving first tells the other to drop it. This cuts the duplicated work that plain hedging
  pays.

**Cross-request long-term adaptations** change the system over many requests:

- **Micro-partitioning.** Cut the data into many more partitions than machines, so a slow or failed
  machine's share is small and can be redistributed quickly.
- **Selective replication.** Put extra replicas on the items or partitions that are hot or that have
  been slow.
- **Latency-induced probation.** Notice a replica that has gone slow, take it out of rotation
  temporarily, and keep probing it until it recovers.

And two more at the response level: return a **good-enough** result that skips the laggards when the
deadline arrives (a search that returns 95% of the shards is usually fine), and **reprioritise** or
re-issue requests that are known to be on the critical path.

```mermaid A hedged request takes the first of two replicas
sequenceDiagram
  participant P as Parent
  participant A as Replica A
  participant B as Replica B
  P->>A: query (t=0)
  P->>B: query (t=0)
  A-->>P: 200 ms (unlucky, slow)
  B-->>P: 2 ms (fast)
  Note over P: take B's answer at 2 ms,<br/>cancel or ignore A<br/>P(both slow) = p^2, not p
```

## Measure the hedge

Now see hedging collapse the tail, measured on the same leaf. `hedge.sh` takes 200 samples two ways.
The plain sample is one request; its latency is that request's latency. The hedged sample fires two
requests at the same leaf and keeps the faster of the two. It prints the 99th percentile of each.

```console runnable
$ sh hedge.sh
plain p99 = 205.7 ms ; hedged p99 = 3.8 ms
```

The plain p99 sits up at the 200 ms slow tier, because at 5% one in twenty samples is slow and the
99th percentile lands on one of them. The hedged p99 drops back to the 2 ms fast tier, because a
hedged sample is slow only when both of its two requests happened to be slow -- a 0.25% event that the
99th percentile never reaches. One extra request per sample bought back the entire tail.

```quiz
id: ts-the-law
question: "Each leaf is slow 1% of the time. A parent fans out to 100 leaves and waits for all of them. Roughly how often is the parent slow?"
options:
  - text: "About 63%, from 1 - 0.99^100"
    correct: true
  - text: "About 1%, the same as a single leaf"
    correct: false
  - text: "About 100%, every request is slow"
    correct: false
  - text: "About 10%, it grows linearly with the number of leaves"
    correct: false
explain: "The parent is fast only if every leaf is fast, which happens with probability 0.99^100, about 0.37. So the parent is slow about 63% of the time. The growth is not linear -- it is 1 - (1 - p)^N -- which is why a leaf's rare slow event becomes the parent's common case once the fan-out is large. The leaf's p99 has become roughly the parent's median."
```

```quiz
id: ts-why-tail
question: "Why does reducing a leaf's mean latency do little for a wide fan-out, while reducing its p99 helps a lot?"
options:
  - text: "The parent waits for the slowest leaf, so the parent's latency is set by the leaves' tail, not their mean"
    correct: true
  - text: "The mean is harder to measure than the p99"
    correct: false
  - text: "Means are always larger than p99s, so they matter less"
    correct: false
  - text: "Fan-out requests ignore fast leaves entirely"
    correct: false
explain: "A fan-out request's response time is the maximum over its leaves, and the maximum of many samples is drawn from the tail of the leaf distribution. Lowering the mean while leaving the tail where it is barely moves the maximum; lowering the tail -- the p99 -- directly lowers the expected maximum. This is the whole reason tail latency, not mean latency, is the design target at scale."
```

```quiz
id: ts-hedging
question: "A hedged request sends the same query to two replicas and takes the first answer. Why does this cut the tail so effectively, and what does it cost?"
options:
  - text: "A slow response is usually bad luck at one replica, so both being slow has probability about p^2; the cost is extra load, limited by hedging only requests already past a high percentile"
    correct: true
  - text: "It makes each replica faster; it costs nothing"
    correct: false
  - text: "It caches the first answer so the second is free; the cost is memory"
    correct: false
  - text: "It picks the replica with the lowest load; the cost is a load balancer"
    correct: false
explain: "Hedging exploits independence: if slowness is transient and uncorrelated across replicas, the chance both are slow is roughly p squared, which is tiny. The straightforward cost is doubled request volume, so in practice you hedge only after a request has already waited past, say, the 95th percentile -- that catches the laggards while adding only a few percent to total load. Tied requests reduce the duplicated work further by having the replicas cancel each other."
```

```quiz
id: ts-two-families
question: "Which of these is a within-request (immediate) tail-tolerance technique rather than a cross-request (long-term) one?"
options:
  - text: "Hedged requests"
    correct: true
  - text: "Micro-partitioning the data across many more partitions than machines"
    correct: false
  - text: "Selectively adding replicas to hot partitions"
    correct: false
  - text: "Latency-induced probation of a slow replica"
    correct: false
explain: "Hedged (and tied) requests act inside the lifetime of a single request: they react to this request being slow, right now. Micro-partitioning, selective replication and latency-induced probation are cross-request adaptations that reshape the system over many requests to reduce how often and how badly leaves go slow. Dean and Barroso group the techniques into exactly these two families, and a tail-tolerant system usually needs both."
```

## Prove it with a check

As always, grade the invariant, not the numbers. The measured fractions and percentiles wobble with
the box and the coin flips, but two relationships hold on any machine: the slow fraction amplifies with
fan-out, and hedging cuts the single-leaf tail. Compute both, record a verdict, and assert on the
verdict.

```task
id: ts-amplify-and-hedge
title: "Measure tail amplification, then hedge it away"
goal: |
  Work in `/home/learner/lab/tail/lab`. The setup compiles and starts the coin-flip leaf from the
  walkthrough on `127.0.0.1:8097` with a 5% slow tail, waits for it to answer, and truncates
  `/tmp/evidence.jsonl`.

  Produce two findings:

  1. **Amplification.** For fan-out sizes N = 1, 10 and 100, run 40 trials each; a trial fires N
     concurrent requests and is "slow" if the slowest exceeds 50 ms. Record each with
     `cap fanout n=<N> m=40 slowfrac=<fraction>`. Then record
     `cap verdict amplified=<true|false>`, true when the N=100 slow fraction exceeds the N=1 slow
     fraction by more than 0.10 (it will be enormous -- near 1.0 versus near 0.05).
  2. **Hedging.** Take 200 plain samples (one request each) and 200 hedged samples (two requests each,
     keep the faster). Compute the 99th-percentile latency of each in milliseconds. Record
     `cap verdict hedge_cuts_tail=<true|false>`, true when the hedged p99 is less than half the plain
     p99 (it will be far less: the fast tier versus the slow tier).

  Every comparison is a relationship, not a fixed value, so it holds whatever the exact timings are.
folder: /home/learner/lab/tail/lab
setup: |
  mkdir -p /home/learner/lab/tail/lab
  cd /home/learner/lab/tail/lab
  cat > leaf.rs <<'EOF'
  use std::io::{Read, Write};
  use std::net::TcpListener;
  use std::sync::atomic::{AtomicU64, Ordering};
  use std::time::{SystemTime, UNIX_EPOCH};
  use std::{thread, time::Duration};
  static COUNTER: AtomicU64 = AtomicU64::new(0);
  fn main() {
      let addr = std::env::args().nth(1).unwrap_or_else(|| "127.0.0.1:8097".to_string());
      let p: u64 = std::env::args().nth(2).and_then(|s| s.parse().ok()).unwrap_or(5);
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
              let body: &[u8] = if slow { b"slow\n" } else { b"fast\n" };
              let head = format!("HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", body.len());
              let _ = s.write_all(head.as_bytes());
              let _ = s.write_all(body);
          });
      }
  }
  EOF
  rustc -O leaf.rs -o leaf
  pkill -x leaf 2>/dev/null || true
  : > /tmp/evidence.jsonl
  ./leaf 127.0.0.1:8097 5 >/dev/null 2>&1 &
  wait-for curl -sf -o /dev/null http://127.0.0.1:8097/ --timeout 20
hints:
  - "A fan-out trial: seq 1 N | xargs -P N -I{} curl -s -o /dev/null -w '%{time_total}\\n' URL | sort -n | tail -1 is the slowest leaf; it is slow if that exceeds 0.05 seconds."
  - "A hedged sample: printf '1\\n2\\n' | xargs -P 2 -I{} curl ... | sort -n | head -1 keeps the faster of two requests."
  - "p99 by position: sort the samples, take the line at int(count*0.99), multiply seconds by 1000."
  - "Compare with awk 'BEGIN{print (a>b+0.10)?\"true\":\"false\"}' and cap the verdict; assert-evidence reads the capture, never a live race."
checks:
  - name: "The single-leaf fan-out was captured"
    run: assert-evidence fanout --where n=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The hundred-leaf fan-out was captured"
    run: assert-evidence fanout --where n=100 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "Fan-out amplified the tail"
    run: assert-evidence verdict --where amplified=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "Hedging cut the single-leaf tail"
    run: assert-evidence verdict --where hedge_cuts_tail=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/tail/lab
  URL=http://127.0.0.1:8097/
  fanout() {
    N=$1; M=$2; slow=0; i=1
    while [ "$i" -le "$M" ]; do
      max=$(seq 1 "$N" | xargs -P "$N" -I{} curl -s -o /dev/null -w '%{time_total}\n' "$URL" | sort -n | tail -1)
      over=$(awk -v m="$max" 'BEGIN{print (m>0.05)?1:0}')
      slow=$((slow + over)); i=$((i + 1))
    done
    awk -v s="$slow" -v m="$M" 'BEGIN{printf "%.3f", s/m}'
  }
  f1=$(fanout 1 40);   cap fanout n=1   m=40 slowfrac="$f1"  >/dev/null 2>&1
  f10=$(fanout 10 40); cap fanout n=10  m=40 slowfrac="$f10" >/dev/null 2>&1
  f100=$(fanout 100 40); cap fanout n=100 m=40 slowfrac="$f100" >/dev/null 2>&1
  amp=$(awk -v a="$f1" -v b="$f100" 'BEGIN{print (b>a+0.10)?"true":"false"}')
  cap verdict amplified="$amp" >/dev/null 2>&1
  p99_of() { sort -n "$1" -o "$1"; k=$(awk -v n="$(wc -l < "$1")" 'BEGIN{k=int(n*0.99); if(k<1)k=1; print k}'); sed -n "${k}p" "$1" | awk '{printf "%.1f", $1*1000}'; }
  : > /tmp/plain.txt; i=1
  while [ "$i" -le 200 ]; do curl -s -o /dev/null -w '%{time_total}\n' "$URL" >> /tmp/plain.txt; i=$((i+1)); done
  : > /tmp/hedge.txt; i=1
  while [ "$i" -le 200 ]; do m=$(printf '1\n2\n' | xargs -P 2 -I{} curl -s -o /dev/null -w '%{time_total}\n' "$URL" | sort -n | head -1); echo "$m" >> /tmp/hedge.txt; i=$((i+1)); done
  plain=$(p99_of /tmp/plain.txt)
  hedged=$(p99_of /tmp/hedge.txt)
  cuts=$(awk -v pl="$plain" -v h="$hedged" 'BEGIN{print (h<pl/2)?"true":"false"}')
  cap verdict hedge_cuts_tail="$cuts" >/dev/null 2>&1
```

## What to carry away

Tail-latency amplification is the single most important reason distributed systems are measured at the
tail. The law `1 - (1 - p)^N` turns a leaf's rare slow response into a parent's routine one as the
fan-out grows, so the leaf's 99th percentile becomes the parent's median and the mean tells you
nothing useful. You cannot fix this by making every leaf uniformly fast, because at scale something is
always slow -- a GC pause, a hot shard, a kernel hiccup, a noisy neighbour. You fix it by being
tail-tolerant: hedge the requests that have already waited too long, partition finely, replicate the
hot and slow items, retire slow replicas, and return good-enough answers at the deadline. The hedge you
measured -- one extra request collapsing the p99 from the slow tier to the fast tier -- is the single
most effective of these, and it costs only the small slice of traffic that was already going to be
slow.

```mistakes
- mistake: "Optimising a leaf's mean latency to speed up a wide fan-out"
  fix: "The parent waits for the slowest leaf, so it is set by the tail, not the mean. Drive down the leaf p99 -- or make the parent tail-tolerant with hedging -- and leave the mean alone. Mean-chasing is effort spent where the maximum never looks."
- mistake: "Assuming a 99%-fast backend gives a 99%-fast page"
  fix: "Only if the page queries one backend. Fan out to 100 such backends and the page is about 63% slow, because 1 - 0.99^100 is 0.63. The per-leaf percentile and the per-request percentile are different numbers, and the gap between them grows with the fan-out."
- mistake: "Hedging every request to cut the tail"
  fix: "That doubles your load and can push the system past the knee from the previous lesson, making everything slower. Hedge only requests that have already crossed a high percentile -- the laggards -- which recovers almost all the benefit while adding a few percent of traffic. Tied requests cut the duplicate work further."
- mistake: "Treating tail tolerance as a single trick"
  fix: "Dean and Barroso list two families -- immediate, within-request adaptations like hedged and tied requests, and long-term, cross-request ones like micro-partitioning, selective replication and latency-induced probation. A real system needs both: hedging rescues the request in flight, while partitioning and probation reduce how often leaves go slow in the first place."
```
