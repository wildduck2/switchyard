---
id: hybrid-logical-clocks-hlc
title: "Hybrid logical clocks"
summary: "Logical clocks respect causality but their numbers mean nothing in real time; wall clocks mean something in real time but violate causality the moment two clocks disagree. A hybrid logical clock (HLC) keeps both. It is a pair -- a logical part that tracks the largest physical time anyone has seen, and a small counter that breaks ties and absorbs skew -- packed into a single 64-bit integer that reads within the clock's uncertainty of the real millisecond while still guaranteeing that if one event caused another, its timestamp is strictly smaller. This lesson builds the HLC update rules, runs them over two nodes where one clock is behind, and shows the counter rising to preserve causality and then snapping back to zero the instant the wall clock catches up, so the timestamp stays pinned to real time. It closes by placing HLC against Lamport, vector clocks and Spanner's TrueTime."
minutes: 34
objectives:
  - "State the problem HLC solves: a timestamp that is both causal and close to physical time"
  - "Build the HLC update rules for local events, sends and receives, and the (l, c) pair they maintain"
  - "Show the counter absorbing clock skew to preserve causality, then resetting when physical time catches up"
  - "Explain how an HLC packs into one 64-bit integer and why the counter width bounds events per tick"
  - "Place HLC against Lamport clocks, vector clocks and TrueTime, and name the systems that use it"
sources:
  - title: "Logical Physical Clocks and Consistent Snapshots in Globally Distributed Databases (Kulkarni, Demirbas, Madappa, Avva, Leone, 2014)"
    url: https://cse.buffalo.edu/tech-reports/2014-04.pdf
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems, Relying on Synchronized Clocks"
    url: https://dataintensive.net/
resources:
  - title: "Living Without Atomic Clocks (CockroachDB)"
    url: https://www.cockroachlabs.com/blog/living-without-atomic-clocks/
    kind: article
    note: "How a production database uses HLC plus a bounded clock offset to order transactions without Spanner's atomic-clock hardware."
  - title: "Spanner: Google's Globally-Distributed Database (OSDI 2012)"
    url: https://research.google/pubs/spanner-googles-globally-distributed-database/
    kind: reference
    note: "TrueTime: the opposite design point, which bounds clock uncertainty with hardware and waits it out."
---

Put the last three lessons side by side and a gap appears between them. The clocks module showed that a
wall-clock timestamp is meaningful -- `1731542400123` is a real millisecond you can reason about, put a
TTL on, range-scan, show to a human -- but ordering by it is unsafe, because two clocks disagree and the
larger number is the faster clock. The logical-clocks lessons showed the opposite: a Lamport or vector
clock orders events safely with respect to causality, but its numbers are pure event counts with no
connection to real time at all. You had to pick: a number that means something, or a number that orders
correctly.

The **hybrid logical clock** refuses the choice. It produces a timestamp that is *both* -- close enough
to physical time to be useful as a real timestamp, and still guaranteed to respect happened-before, so
that if `a -> b` then `HLC(a) < HLC(b)`. It does this with no special hardware and no waiting, which is
what makes it the clock of choice for databases like CockroachDB, YugabyteDB and MongoDB's cluster time.

## The pair that does it

An HLC is a pair of integers, `(l, c)`:

- `l` is the **logical physical time**: the largest physical-clock reading this node has seen, either
  from its own clock or carried in from a message. It tracks real time but is allowed to run ahead of
  this node's own clock when a message tells it the world is further along.
- `c` is a small **counter**: how many events have happened at this value of `l`. It exists to order
  events that land on the same `l`, and to keep causality when a node's physical clock is behind.

Compare two HLCs by `(l, c)` lexicographically: larger `l` wins, and if `l` is equal the larger `c`
wins. Because `l` tracks physical time, that comparison is almost always decided by `l` alone -- the
counter matters only within a single millisecond or while a slow clock is catching up.

The update rules, with `pt` meaning "read this node's physical clock right now":

For a **local event or a send**:

```
l_old, c_old = clock
l_new = max(l_old, pt)
c_new = c_old + 1  if l_new == l_old  else  0
```

For a **receive** of a message stamped `(l_m, c_m)`:

```
l_old, c_old = clock
l_new = max(l_old, l_m, pt)
if   l_new == l_old == l_m:  c_new = max(c_old, c_m) + 1
elif l_new == l_old:         c_new = c_old + 1
elif l_new == l_m:           c_new = c_m + 1
else:                        c_new = 0
```

Read the shape of both. `l_new` is always the max of every physical time in play, so the clock can only
move forward and stays pinned to the furthest-ahead real clock anyone has observed. The counter resets to
zero whenever `pt` strictly advances `l` (real time moved the clock forward, so no tie to break), and
otherwise increments just enough to keep the new timestamp strictly larger than everything it must come
after. That "else: 0" is the whole reason the number stays close to wall time: the moment physical time
genuinely advances, the counter forgets its accumulated ties and the timestamp is just the real
millisecond again.

```mermaid
flowchart TB
  EV["event happens; read pt"] --> MAX["l_new = max(l_old, l_m, pt)"]
  MAX --> Q{what set l_new?}
  Q -->|pt advanced it| RESET["c = 0<br/>(real time moved forward:<br/>timestamp = wall clock)"]
  Q -->|a logical value l_old or l_m| BUMP["c = (one of those counters) + 1<br/>(hold the line against a<br/>clock that is behind)"]
  RESET --> OUT["(l_new, c_new): causal AND near real time"]
  BUMP --> OUT
```

```python
# hlc.py -- a hybrid logical clock is (l, c) and two update rules
def local(clock, pt):
    l_old, c_old = clock
    l_new = max(l_old, pt)
    c_new = c_old + 1 if l_new == l_old else 0
    return (l_new, c_new)

def receive(clock, msg, pt):
    l_old, c_old = clock
    l_m, c_m = msg
    l_new = max(l_old, l_m, pt)
    if   l_new == l_old == l_m: c_new = max(c_old, c_m) + 1
    elif l_new == l_old:        c_new = c_old + 1
    elif l_new == l_m:          c_new = c_m + 1
    else:                       c_new = 0
    return (l_new, c_new)
```

```console runnable
$ mkdir -p /home/learner/lab/hlc && cd /home/learner/lab/hlc
$ cat > hlc.py <<'PY'
def local(clock, pt):
    l_old, c_old = clock
    l_new = max(l_old, pt)
    c_new = c_old + 1 if l_new == l_old else 0
    return (l_new, c_new)

def receive(clock, msg, pt):
    l_old, c_old = clock
    l_m, c_m = msg
    l_new = max(l_old, l_m, pt)
    if   l_new == l_old == l_m: c_new = max(c_old, c_m) + 1
    elif l_new == l_old:        c_new = c_old + 1
    elif l_new == l_m:          c_new = c_m + 1
    else:                       c_new = 0
    return (l_new, c_new)

def enc(clock):
    l, c = clock
    return l * 65536 + c   # pack into one comparable integer: 48 bits l, 16 bits c
PY
$ echo wrote hlc.py
wrote hlc.py
```

## The counter absorbs skew, then lets go

Here is the scenario that shows the whole mechanism in one run, and it uses a controlled physical clock
so the numbers are exact rather than racing a real one. Two nodes. Node A's clock is correct. Node B's
clock is a few milliseconds *behind* A's -- the ordinary, inevitable skew from the clocks module. A does
two events in the same millisecond and sends a message; B receives it, does some local work, and then
its own clock finally advances.

```console runnable
$ cd /home/learner/lab/hlc
$ python3 -c "
> from hlc import local, receive, enc
> # physical clock readings, in ms, supplied so the run is deterministic
> A = (0,0); B = (0,0)
> trace = []
> A = local(A, 10); trace.append(('A local  pt=10', A))
> A = local(A, 10); trace.append(('A local  pt=10', A))   # same ms -> counter ticks
> A = local(A, 10); msg = A; trace.append(('A send   pt=10', A))
> B = receive(B, msg, 7);  trace.append(('B recv   pt=7 ', B))  # B clock behind
> B = local(B, 8);  trace.append(('B local  pt=8 ', B))         # still behind l
> B = local(B, 12); trace.append(('B local  pt=12', B))         # wall clock catches up
> for label, cl in trace:
>     print(f'{label}   (l={cl[0]:2}, c={cl[1]})   enc={enc(cl)}')
> print('causality send->recv :', enc(msg), '<', enc((10,3)), '=>', enc(msg) < enc((10,3)))
> "
A local  pt=10   (l=10, c=0)   enc=655360
A local  pt=10   (l=10, c=1)   enc=655361
A send   pt=10   (l=10, c=2)   enc=655362
B recv   pt=7    (l=10, c=3)   enc=655363
B local  pt=8    (l=10, c=4)   enc=655364
B local  pt=12   (l=12, c=0)   enc=786432
causality send->recv : 655362 < 655363 => True
```

Follow the pair through every event. A's first event reads `pt=10`, which advances `l` from 0 to 10, so
`c` resets to 0: `(10,0)`. A's second event is in the same millisecond -- `pt=10` again, `l` does not
move, so `c` ticks to 1: `(10,1)`. The send is `(10,2)`, and that pair rides on the message. Now B
receives it while *its own* clock reads only 7, behind A. `l_new = max(0, 10, 7) = 10`, set by the
message, not by B's clock; the `elif l_new == l_m` branch fires and `c = c_m + 1 = 3`: `(10,3)`. That is
strictly larger than the send's `(10,2)`, so causality holds even though B's clock is behind -- the
counter absorbed the skew. B's next local event reads `pt=8`, still below `l=10`, so `l` holds and `c`
climbs to 4: `(10,4)`. Finally B's clock advances to `pt=12`, genuinely past the logical time; `l` jumps
to 12 and `c` snaps back to 0: `(12,0)`.

```mermaid
sequenceDiagram
  participant A as Node A (true clock)
  participant B as Node B (clock behind)
  Note over A: pt=10 -> (10,0)
  Note over A: pt=10 again -> (10,1)
  A->>B: send, stamp (10,2)
  Note over B: recv, own pt=7 (behind)<br/>l=max(0,10,7)=10, c=2+1=3 -> (10,3)
  Note over B: pt=8 (still behind) -> (10,4)
  Note over B: pt=12 (caught up) -> (12,0): counter resets
```

Two things to take from that trace. First, causality was never violated: every effect got a strictly
larger pair than its cause, including across the skewed link, and that is the guarantee HLC exists to
make. Second -- and this is what separates it from a Lamport clock -- the logical part `l` never ran away
from physical time. It sat at 10 while the real clock was near 10, and the instant the real clock reached
12 the timestamp was `(12,0)`, which reads as "12 milliseconds, event zero". A plain Lamport clock over
these same six events would count `1, 2, 3, 4, 5, 6` -- a pure event tally with no relation to the ~12 ms
that actually elapsed. HLC's `l` stayed glued to the wall clock, within the clock skew, the whole time.
That is the entire selling point: a number you can treat as a real timestamp that is also safe to order
by.

## One integer, and the counter's hard limit

In a real system the pair is not carried as two fields but packed into a single 64-bit integer: the
physical time in the high bits (say 48 bits of milliseconds, good past the year 10000) and the counter in
the low bits (the remaining 16). That makes an HLC a single comparable number -- the lexicographic `(l,
c)` comparison is just integer comparison on the packed value -- cheap to store in a row, index, and send
on the wire, exactly like a wall-clock timestamp and unlike an `O(N)` vector.

The packing exposes the counter's one real constraint: it is finite. With 16 bits the counter can absorb
at most 65535 events at the same logical millisecond before it would overflow. In practice that is reached
only if a node's clock is stuck or far behind and a burst of events piles onto one `l` value; the system's
response is to refuse to issue a timestamp and wait a tick for physical time to advance, the same way it
would if it detected a clock jumping backward. The counter is a shock absorber sized for ordinary skew, not
an unbounded Lamport count, and that boundedness is a feature: it is what guarantees `l` can never drift
more than the real clock skew away from physical time, because the counter cannot carry the drift forever.

```console runnable
$ cd /home/learner/lab/hlc
$ python3 -c "
> from hlc import local
> # a node whose clock is frozen at 100 while a burst of events arrives
> clock = (100, 0)
> for i in range(5):
>     clock = local(clock, 100)   # pt never advances
>     print('event', i, '->', clock)
> print('l stayed pinned to 100; only c grew -- and c is bounded by its bit width')
> "
event 0 -> (100, 1)
event 1 -> (100, 2)
event 2 -> (100, 3)
event 3 -> (100, 4)
event 4 -> (100, 5)
l stayed pinned to 100; only c grew -- and c is bounded by its bit width
```

## Where HLC sits among the clocks

It helps to place all four clocks on one map, because each answers a different question and HLC is a
deliberate blend.

- A **wall clock** gives a number meaningful in real time and gives no causal guarantee -- ordering by it
  loses writes when clocks disagree.
- A **Lamport clock** gives a total order consistent with causality and a number meaningless in real
  time, and cannot detect concurrency.
- A **vector clock** detects concurrency exactly and costs `O(N)` metadata, with a number still
  meaningless in real time.
- An **HLC** gives a single scalar that is close to real time *and* respects causality -- but, like
  Lamport, it gives a total order and cannot detect concurrency. It is Lamport's guarantee with a
  physical timestamp welded on, not a vector clock replacement.

And HLC is explicitly the cheap counterpart to Spanner's **TrueTime**. TrueTime also makes physical
timestamps safe to order by, but it does so by bounding clock uncertainty with GPS and atomic clocks and
then *waiting out* that uncertainty before committing -- paying latency for external consistency, the
property that if transaction `T1` finishes before `T2` starts in real time, `T1`'s timestamp is smaller
even with no message between them. HLC does not wait and needs no special hardware, so it is far cheaper,
but it only promises to respect causality that flowed through *messages* -- it will not order two
message-less transactions by real time the way TrueTime does. CockroachDB bridges the gap by combining
HLC with a configured maximum clock offset and retrying transactions that fall inside the uncertainty
window. Choose HLC when you want causal, near-real-time timestamps cheaply; choose TrueTime's approach
when you need real-time ordering of independent transactions and can afford the hardware and the wait.

```task
id: hlc-skew-and-recovery
title: "Absorb skew, then recover to real time"
goal: |
  Work in /home/learner/lab/hlc/check. The setup drops an `hlc.py` there with `local(clock, pt)`,
  `receive(clock, msg, pt)` and `enc(clock)` exactly as in the lesson. Physical-clock readings are
  supplied as plain numbers so your run is deterministic.

  Replay the two-node scenario. Node A (starting `(0,0)`): a local event at `pt=10`, another local event
  at `pt=10`, then a send at `pt=10` whose stamp becomes the message. Node B (starting `(0,0)`): receive
  that message while B's own clock reads `pt=7` (behind A), then a local event at `pt=8`, then a local
  event at `pt=12`. Establish three invariants and record them as evidence.

  1. Causality held across the skewed link: the receive's encoded timestamp is strictly greater than the
     send's. Record the event `hlc` with a flag `causality` set to `yes` when `enc(recv) > enc(send)`.

  2. The logical part stayed bounded by real time: at every event, `l` is at most the largest physical
     reading seen so far across both nodes (which peaks at 12). Record the same event `hlc` is not reused
     -- record a second event `hlc_bound` with a flag `bounded` set to `yes` when no event's `l` exceeds
     the running maximum physical reading.

  3. The clock recovered to real time: B's final event, at `pt=12`, has counter `c` back to 0 (the counter
     reset once physical time overtook the logical value). Record a third event `hlc_recover` with a flag
     `recovered` set to `yes` when the final clock's counter is 0.

  Assert the invariants: causality is preserved, `l` never drifts past real time, and the counter
  recovers to zero. The exact pairs are just where this scenario fell.
folder: /home/learner/lab/hlc/check
setup: |
  mkdir -p /home/learner/lab/hlc/check
  cd /home/learner/lab/hlc/check
  : > /tmp/evidence.jsonl
  cat > hlc.py <<'PY'
  def local(clock, pt):
      l_old, c_old = clock
      l_new = max(l_old, pt)
      c_new = c_old + 1 if l_new == l_old else 0
      return (l_new, c_new)
  def receive(clock, msg, pt):
      l_old, c_old = clock
      l_m, c_m = msg
      l_new = max(l_old, l_m, pt)
      if   l_new == l_old == l_m: c_new = max(c_old, c_m) + 1
      elif l_new == l_old:        c_new = c_old + 1
      elif l_new == l_m:          c_new = c_m + 1
      else:                       c_new = 0
      return (l_new, c_new)
  def enc(clock):
      l, c = clock
      return l * 65536 + c
  PY
hints:
  - "A's send stamp is A's clock after three events at pt=10, which is (10,2); carry that whole pair into B's receive."
  - "B's receive has its own pt=7 behind the message's l=10, so l is set by the message and the counter becomes c_m+1."
  - "Track the maximum pt seen so far (10 for A's events, then 12 for B's last) and check every event's l against it."
  - "cap hlc causality=<yes|no>; cap hlc_bound bounded=<yes|no>; cap hlc_recover recovered=<yes|no>."
checks:
  - name: "causality held across the skewed link"
    run: assert-evidence hlc --where causality=yes && echo ok
    expect: ok
  - name: "the logical part never drifted past real time"
    run: assert-evidence hlc_bound --where bounded=yes && echo ok
    expect: ok
  - name: "the counter recovered to zero when the clock caught up"
    run: assert-evidence hlc_recover --where recovered=yes && echo ok
    expect: ok
solution: |
  cd /home/learner/lab/hlc/check
  python3 -c "
  from hlc import local, receive, enc
  import subprocess
  A = (0,0); B = (0,0)
  maxpt = 0; bound_ok = True
  def step(clock, pt):
      global maxpt, bound_ok
      maxpt = max(maxpt, pt)
      bound_ok = bound_ok and (clock[0] <= maxpt)
      return clock
  A = step(local(A, 10), 10)
  A = step(local(A, 10), 10)
  A = step(local(A, 10), 10); send = A
  B = step(receive(B, send, 7), 7); recv = B
  B = step(local(B, 8), 8)
  B = step(local(B, 12), 12)
  causality = enc(recv) > enc(send)
  recovered = (B[1] == 0)
  subprocess.run(['cap','hlc','causality=' + ('yes' if causality else 'no')])
  subprocess.run(['cap','hlc_bound','bounded=' + ('yes' if bound_ok else 'no')])
  subprocess.run(['cap','hlc_recover','recovered=' + ('yes' if recovered else 'no')])
  "
```

A hybrid logical clock is the practical end of this module: it takes Lamport's one-way causal guarantee
and welds a physical timestamp onto it, so a single comparable integer is at once safe to order by and
close enough to the wall clock to serve as a real timestamp -- for MVCC versions, for consistent
snapshots, for a human reading a log. It pays for this with the same blind spot Lamport has -- it gives a
total order, not concurrency detection, so it is not a vector clock -- and with a bounded counter that
must occasionally wait out a stuck clock. That is a small price, which is why it quietly runs under
several of the distributed databases you are likely to use. With clocks placed, the course turns from
how nodes agree on *when* to how they agree on *what*: the consensus and consistency part, where a quorum
decides truth and these timestamps order the log it commits.

```quiz
id: hlc-why
question: "What problem does a hybrid logical clock solve that neither a wall clock nor a Lamport clock solves alone?"
options:
  - text: "It produces a single timestamp that is both close to real physical time and guaranteed to respect happened-before, so it is safe to order by and still meaningful as a time"
    correct: true
  - text: "It detects concurrency between independent events, which Lamport clocks cannot"
    correct: false
  - text: "It eliminates clock skew between nodes by synchronising their physical clocks"
    correct: false
  - text: "It guarantees that independent transactions are ordered by real time, like TrueTime, without hardware"
    correct: false
explain: "A wall clock is meaningful but unsafe to order by; a Lamport clock is safe to order by but meaningless as a time. HLC keeps both: its logical part tracks the largest physical time seen, so the number reads as a real millisecond, while the rules guarantee a -> b implies HLC(a) < HLC(b). It does not detect concurrency (it gives a total order, like Lamport) and it does not order message-less transactions by real time (that is TrueTime's extra, bought with hardware and waiting)."
```

```quiz
id: hlc-counter
question: "In the receive rule, a node whose physical clock reads 7 receives a message stamped (l_m=10, c_m=2). What does its clock become, and what does the counter's behaviour accomplish?"
options:
  - text: "(10, 3): l is set to 10 by the message (not the behind-by-3 local clock), and c becomes c_m + 1 = 3, which keeps the receive strictly after the send despite the node's clock being behind"
    correct: true
  - text: "(7, 0): the node trusts its own physical clock and resets the counter"
    correct: false
  - text: "(10, 0): l is set to 10 and the counter resets because physical time advanced"
    correct: false
  - text: "(17, 0): the local and message times add together"
    correct: false
explain: "l_new = max(7, 10) = 10, set by the message because the node's own clock is behind. That is neither a pt-driven advance nor a match to l_old, so the elif l_new == l_m branch fires and c = c_m + 1 = 3. The result (10,3) is strictly greater than the send's (10,2), so causality survives the skewed link -- the counter is doing exactly the job it exists for: absorbing the lag so an effect never gets a smaller timestamp than its cause."
```

```quiz
id: hlc-reset
question: "Why does the counter c reset to 0 whenever the node's physical clock pt advances l to a strictly larger value?"
options:
  - text: "Because real time has genuinely moved forward, so the new l alone already orders this event after everything at the old l, and keeping the counter near zero is what pins the timestamp to real time instead of letting it drift like a Lamport count"
    correct: true
  - text: "Because the counter has overflowed its 16 bits and must wrap around"
    correct: false
  - text: "Because a reset signals to other nodes that a clock jump occurred"
    correct: false
  - text: "Because resetting discards the causal history, trading correctness for a smaller number"
    correct: false
explain: "When pt pushes l to a new, larger value, that new l is itself past every timestamp at the old l, so no counter is needed to separate them -- the physical advance did the ordering. Resetting c to 0 means the timestamp is just the real millisecond again, which is precisely how HLC keeps l from drifting away from physical time. The counter only accumulates while l is held up by a message or a behind-clock, and it lets go the moment real time catches up. No causal history is lost, because l already dominates."
```

```quiz
id: hlc-vs-truetime
question: "A team needs timestamps that order two independent transactions (no message between them) by real time, so that if T1 commits before T2 begins, T1's timestamp is smaller. Does HLC give them this?"
options:
  - text: "No. HLC only guarantees ordering for causality that flowed through messages; ordering message-less transactions by real time is external consistency, which needs TrueTime's bounded, waited-out uncertainty (or a configured max offset and retries)"
    correct: true
  - text: "Yes. HLC's physical part guarantees any earlier-in-real-time event gets a smaller timestamp"
    correct: false
  - text: "Yes, but only if all nodes run NTP"
    correct: false
  - text: "No, and nothing can provide this guarantee in a distributed system"
    correct: false
explain: "HLC's guarantee is about happened-before, and two transactions with no message between them are concurrent as far as HLC can tell, so their timestamps may order either way regardless of real time. Ordering them by real time is external consistency, which Spanner achieves by bounding clock uncertainty with GPS and atomic clocks and waiting out the uncertainty window before committing. HLC deliberately skips that cost; systems like CockroachDB recover some of the guarantee by pairing HLC with a configured maximum clock offset and retrying transactions that fall within it."
```

```mistakes
- mistake: "Treating an HLC as a drop-in replacement for a vector clock"
  fix: "HLC gives a total order, like a Lamport clock, and cannot detect concurrency. If you need to know whether two writes were concurrent (to keep both as siblings), you still need a vector or version vector; HLC will impose an order and let you drop one."
- mistake: "Assuming HLC orders independent transactions by real wall-clock time"
  fix: "HLC only orders events linked by a chain of messages. Two transactions with no message between them are concurrent to HLC and may be ordered either way. Real-time ordering of independent events is external consistency and needs TrueTime-style bounded uncertainty and waiting, or a max-offset-plus-retry scheme."
- mistake: "Ignoring the counter's finite width"
  fix: "The counter is bounded (for example 16 bits packed into a 64-bit timestamp). A stuck or badly-behind clock with a burst of events can exhaust it, and the correct response is to refuse to issue a timestamp and wait for physical time to advance, the same as handling a backward clock jump. The bound is what keeps l from drifting away from real time."
- mistake: "Letting l advance from an untrusted or wildly wrong incoming message time"
  fix: "Because l = max(l_old, l_m, pt), a message carrying a far-future l_m will drag this node's clock to that value and keep it there. Production HLCs reject or clamp incoming timestamps that exceed the local clock by more than the configured maximum offset, so one misconfigured node cannot push the whole cluster's clock into the future."
```
