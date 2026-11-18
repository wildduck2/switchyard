---
id: vector-clocks
title: "Vector clocks"
summary: "A Lamport clock gives a one-way promise: causality means a smaller number, but a smaller number does not mean causality, so it cannot detect concurrency. A vector clock closes exactly that gap by keeping one counter per process instead of one counter total. The vector carries enough information that comparing two of them tells you precisely whether one event happened-before the other or the two were concurrent -- a two-way guarantee, the strong clock condition. This lesson builds the vector clock, runs it over the same three-process scenario so you can see concurrency detected where Lamport was blind, connects it to the version vectors Dynamo-style stores use to surface conflicting writes, and then names the price: the vector is as wide as the cluster, so its metadata grows with every node and, worse, with every client that ever writes."
minutes: 34
objectives:
  - "Build a vector clock: one counter per process, and the update rule on local events, sends and receives"
  - "Compare two vectors to decide happened-before, after, or concurrent, and state the strong clock condition"
  - "Run a vector clock over several processes and detect the concurrency a Lamport clock missed"
  - "Connect vector clocks to the version vectors a leaderless store uses to detect conflicting writes"
  - "Name the cost: O(N) metadata that grows with the cluster and with client churn, and how real systems bound it"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication (Ch. 5), Detecting Concurrent Writes / Version Vectors"
    url: https://dataintensive.net/
  - title: "Dynamo: Amazon's Highly Available Key-value Store (SOSP 2007)"
    url: https://www.allthingsdistributed.com/files/amazon-dynamo-sosp2007.pdf
resources:
  - title: "Why vector clocks are hard (Basho / Riak)"
    url: https://riak.com/posts/technical/why-vector-clocks-are-hard/
    kind: article
    note: "The operational reality of version vectors in a production store: actor explosion, pruning, and the dotted-version-vector fix."
---

The previous lesson left a sharp gap. A Lamport clock's promise runs one way -- `a -> b` implies
`L(a) < L(b)`, but a smaller number tells you nothing about causality, because concurrent events also
get different counts. That gap is not academic. Conflict resolution, the reason you reached for a
logical clock in the first place, is entirely about telling concurrency from causality: two writes
that were causally ordered mean the later one wins, while two that were concurrent mean you have a real
conflict to keep or merge. A clock that cannot see the difference cannot resolve conflicts correctly.

The vector clock is the smallest change that fixes it. Keep not one counter but a whole vector of
them, one slot per process, so that each event records not just "how many events came before me" but
"how many events on *each* process came before me". That extra structure is exactly enough to make the
comparison go both ways.

## One counter per process

Let there be `N` processes, numbered `0` to `N-1`. Each process `i` keeps a vector `V` of `N` integers,
all starting at zero. `V[i]` is "how many events this process has stamped", and `V[j]` for other `j` is
"the latest count from process `j` that this process has heard about, directly or indirectly". The
update rules are the Lamport rules widened from a scalar to a vector:

1. Before any event, process `i` increments its own slot: `V[i] = V[i] + 1`.
2. When sending a message, attach the whole vector `V`.
3. When receiving a message carrying vector `W`, take the element-wise max -- `V[k] = max(V[k], W[k])`
   for every `k` -- and then increment its own slot: `V[i] = V[i] + 1`.

Rule 3 is again the heart of it. The element-wise max merges everything the sender knew into what the
receiver knows: after it, the receiver's vector dominates the sender's in every slot, so it has
absorbed the sender's entire causal history. The final `+1` on its own slot records the receive as a
new local event.

```python
# vclock.py -- a vector clock is a list of counters, one per process
def local(V, i):            # a local event, or sending
    V = list(V)
    V[i] += 1
    return V

def receive(V, W, i):       # merge sender's W, then tick own slot
    V = [max(a, b) for a, b in zip(V, W)]
    V[i] += 1
    return V
```

```console runnable
$ mkdir -p /home/learner/lab/vclock && cd /home/learner/lab/vclock
$ cat > vclock.py <<'PY'
def local(V, i):
    V = list(V)
    V[i] += 1
    return V

def receive(V, W, i):
    V = [max(a, b) for a, b in zip(V, W)]
    V[i] += 1
    return V
PY
$ echo wrote vclock.py
wrote vclock.py
```

## Comparing vectors: the two-way guarantee

Here is where the vector earns its cost. To compare two vectors `V` and `W`:

- `V <= W` means `V[k] <= W[k]` for every slot `k`.
- `V` happened-before `W` (`V < W`) when `V <= W` and `V != W`: `W` dominates `V` everywhere and
  strictly somewhere.
- Symmetrically `W < V`.
- If *neither* `V <= W` nor `W <= V` -- each has a slot larger than the other -- the events are
  **concurrent**.

And now the promise runs both ways. The **strong clock condition** says: `a -> b` *if and only if*
`V(a) < V(b)`. Not just one direction. If you compare two vectors and find one dominates the other,
the events are genuinely causally ordered; if you find each leads in some slot, they are genuinely
concurrent. There is no ambiguity left. The vector does not impose an order on independent events the
way a Lamport scalar did -- it reports their independence as a fact.

```mermaid
flowchart TB
  START["compare V and W"] --> Q1{V[k] <= W[k]<br/>for all k?}
  Q1 -->|yes, and V != W| HB["V happened-before W"]
  Q1 -->|no| Q2{W[k] <= V[k]<br/>for all k?}
  Q2 -->|yes, and V != W| AFTER["W happened-before V"]
  Q2 -->|no| CONC["each leads somewhere:<br/>V and W are CONCURRENT"]
  Q1 -->|equal| SAME["same event"]
```

```console runnable
$ cd /home/learner/lab/vclock
$ cat >> vclock.py <<'PY'

def compare(V, W):
    le = all(a <= b for a, b in zip(V, W))
    ge = all(a >= b for a, b in zip(V, W))
    if le and ge: return 'equal'
    if le:        return 'before'   # V -> W
    if ge:        return 'after'    # W -> V
    return 'concurrent'
PY
$ echo added compare
added compare
```

## Run it over the same three processes

Replay exactly the scenario from the Lamport lesson, so the contrast is clean. `P1` (slot 0) does `a`,
then sends `m1` to `P2` (slot 1). `P2` receives `m1`, does `b`, then sends `m2` to `P3` (slot 2). `P3`
does `c` on its own, then receives `m2`.

```console runnable
$ cd /home/learner/lab/vclock
$ python3 -c "
> from vclock import local, receive, compare
> Z = [0,0,0]
> # P1 (slot 0)
> a      = local(Z, 0)          # [1,0,0]
> send1  = local(a, 0)          # [2,0,0]
> # P2 (slot 1)
> recv1  = receive(Z, send1, 1) # [2,1,0]
> b      = local(recv1, 1)      # [2,2,0]
> send2  = local(b, 1)          # [2,3,0]
> # P3 (slot 2)
> c      = local(Z, 2)          # [0,0,1]
> recv2  = receive(c, send2, 2) # [2,3,2]
> for name,v in [('a',a),('c',c),('b',b),('recv2',recv2)]:
>     print(f'{name:6} {v}')
> print('a  vs c :', compare(a, c))
> print('a  vs b :', compare(a, b))
> print('b  vs c :', compare(b, c))
> print('c  vs recv2 :', compare(c, recv2))
> "
a      [1, 0, 0]
c      [0, 0, 1]
b      [2, 2, 0]
recv2  [2, 3, 2]
a  vs c : concurrent
a  vs b : before
b  vs c : concurrent
c  vs recv2 : before
```

Trace the vectors. `P1`'s `a` is `[1,0,0]`; its send is `[2,0,0]`. `P2` receives that into its zero
vector, merging to `[2,0,0]` then ticking its own slot to `[2,1,0]`; `b` is `[2,2,0]`; the send of `m2`
is `[2,3,0]`. `P3`'s `c`, done alone, is `[0,0,1]`; receiving `m2` merges `[0,0,1]` with `[2,3,0]` to
`[2,3,1]` then ticks to `[2,3,2]`.

Now the comparisons, and the payoff:

```
a  vs c     : concurrent
a  vs b     : before
b  vs c     : concurrent
c  vs recv2 : before
```

`a` and `c` are reported concurrent -- correct, no message ever linked `P1` and `P3` before this.
`a -> b` is detected -- correct, `a`'s send reached `P2` before `b`. And the one the Lamport clock got
wrong: `b` and `c` are reported **concurrent**. Recall that under Lamport, `c` was stamped 1 and `b`
stamped 4, so the scalar clock claimed `c` came before `b` -- a fiction. The vector clock sees that
`b = [2,2,0]` leads in slots 0 and 1 while `c = [0,0,1]` leads in slot 2, so neither dominates, and
reports the truth: they are independent. Finally `c -> recv2`, because `recv2` absorbed `c`'s slot.
Same events, same scenario, and the vector clock answers the question the scalar could only pretend to.

```mermaid
sequenceDiagram
  participant P1
  participant P2
  participant P3
  Note over P1: a [1,0,0]
  P1->>P2: send m1 [2,0,0]
  Note over P2: recv -> merge, tick: [2,1,0]
  Note over P2: b [2,2,0]
  P2->>P3: send m2 [2,3,0]
  Note over P3: c [0,0,1] (independent)
  Note over P3: recv -> merge [2,3,1], tick [2,3,2]
  Note over P1,P3: b=[2,2,0] vs c=[0,0,1]: each leads a slot -> concurrent
```

## Version vectors: the same idea where it is actually used

In practice the most important deployment of this idea is not for process events but for *data
versions* in a leaderless or multi-leader store, and there the structure is usually called a **version
vector**. Each replica keeps a counter, every version of a key carries the vector of counters it
descends from, and when two writes come in the store compares their vectors. If one dominates the other
it is strictly newer and supersedes it. If they are concurrent -- each leads in some replica's slot --
the store has a genuine conflict it must not silently resolve, so it keeps both as **siblings** and
hands them to the application to merge on the next read.

This is the clean alternative to the last-write-wins failure from the clocks module. Last-write-wins
compares wall-clock timestamps and silently drops a write whenever the clocks disagree. A version
vector compares causal histories and drops a write only when it is genuinely superseded, surfacing
true conflicts instead of guessing. Dynamo, and Riak after it, built exactly this. The cost of keeping
conflicts visible is that the application must know how to merge siblings -- a shopping cart unions its
items, for instance -- but it never loses a write to a clock that was merely fast.

## The price: a vector as wide as the cluster

Nothing is free, and the vector clock's bill is written on its face: it is `O(N)` in the number of
participants. Every message and every stored version carries one counter per node, so as the cluster
grows the metadata on every write grows with it. A tiny demonstration of the trend:

```console runnable
$ cd /home/learner/lab/vclock
$ python3 -c "
> for N in [3, 10, 100, 1000]:
>     # one 8-byte counter per participant, carried on every message/version
>     print(f'N={N:5}  vector metadata per write ~ {N*8:7} bytes')
> "
N=    3  vector metadata per write ~      24 bytes
N=   10  vector metadata per write ~      80 bytes
N=  100  vector metadata per write ~     800 bytes
N= 1000  vector metadata per write ~    8000 bytes
```

For a handful of nodes this is nothing. The real trouble is subtler and it bit Riak hard: in a
client-coordinated version vector, the "participants" are not the server nodes but every *actor* that
has ever written the key -- and if that is tagged per client, the vector grows with client churn
without bound. A key written by ten thousand distinct clients over its life accumulates ten thousand
entries, most of them long dead. Systems respond by pruning old entries, which risks resurrecting a
superseded write as a false conflict, or by switching to server-side actors, or by the **dotted version
vector** refinement that keeps the vector keyed to the small set of replicas while still tracking each
write precisely. The headline: vector clocks detect concurrency exactly, and you pay for the exactness
in metadata that scales with the number of writers.

This cost is also why some systems deliberately decline to use them. Cassandra, from the clocks
module, chose last-write-wins precisely to avoid carrying and merging version vectors -- accepting
silent lost writes as the price of `O(1)` metadata and no sibling-merge logic. That is a defensible
trade for interchangeable writes and a dangerous one otherwise, and knowing both sides of it is the
point of putting these two lessons back to back.

```task
id: vclock-detect-concurrency
title: "Detect the concurrency Lamport missed"
goal: |
  Work in /home/learner/lab/vclock/check. The setup drops a `vclock.py` there with `local(V, i)`,
  `receive(V, W, i)` and `compare(V, W)` exactly as in the lesson, for three processes (slots 0, 1, 2).

  Replay the three-process scenario: `P1` (slot 0) does `a` then sends `m1`; `P2` (slot 1) receives
  `m1`, does `b`, then sends `m2`; `P3` (slot 2) does `c` independently then receives `m2`. Build every
  event's vector, then establish two things and record them as evidence.

  1. Causality is detected where it exists: `compare(a, b)` is `before`, because `a`'s send reached
     `P2` ahead of `b`. Record the event `vclock` with a flag `causal` set to `yes` when `a` compares
     `before` `b`.

  2. Concurrency is detected where Lamport was blind: `compare(b, c)` is `concurrent`, because `b` and
     `c` each lead in a slot the other does not. Record the event `vclock` is not reused -- record a
     second event `vclock_conc` with a flag `conc` set to `yes` when `b` and `c` compare `concurrent`.

  Assert the invariants: the vector reports a real causal edge as `before` and a real independence as
  `concurrent`. The exact vectors are just where this scenario fell.
folder: /home/learner/lab/vclock/check
setup: |
  mkdir -p /home/learner/lab/vclock/check
  cd /home/learner/lab/vclock/check
  : > /tmp/evidence.jsonl
  cat > vclock.py <<'PY'
  def local(V, i):
      V = list(V)
      V[i] += 1
      return V
  def receive(V, W, i):
      V = [max(a, b) for a, b in zip(V, W)]
      V[i] += 1
      return V
  def compare(V, W):
      le = all(a <= b for a, b in zip(V, W))
      ge = all(a >= b for a, b in zip(V, W))
      if le and ge: return 'equal'
      if le:        return 'before'
      if ge:        return 'after'
      return 'concurrent'
  PY
hints:
  - "Start every process from [0,0,0]; `local` ticks the acting process's own slot, `receive` merges then ticks."
  - "Carry the sender's vector into `receive`: `P2` receives the vector `P1` had when it sent `m1`."
  - "`b` ends up [2,2,0] and `c` ends up [0,0,1]; neither is <= the other, so `compare` returns `concurrent`."
  - "cap vclock causal=<yes|no>; cap vclock_conc conc=<yes|no>."
checks:
  - name: "a real causal edge was detected as before"
    run: assert-evidence vclock --where causal=yes && echo ok
    expect: ok
  - name: "two concurrent events were detected as concurrent"
    run: assert-evidence vclock_conc --where conc=yes && echo ok
    expect: ok
solution: |
  cd /home/learner/lab/vclock/check
  python3 -c "
  from vclock import local, receive, compare
  import subprocess
  Z = [0,0,0]
  a     = local(Z, 0)
  send1 = local(a, 0)
  recv1 = receive(Z, send1, 1)
  b     = local(recv1, 1)
  send2 = local(b, 1)
  c     = local(Z, 2)
  recv2 = receive(c, send2, 2)
  causal = (compare(a, b) == 'before')
  conc   = (compare(b, c) == 'concurrent')
  subprocess.run(['cap','vclock','causal=' + ('yes' if causal else 'no')])
  subprocess.run(['cap','vclock_conc','conc=' + ('yes' if conc else 'no')])
  "
```

A vector clock is a Lamport clock with one counter per process instead of one counter total, and that
single change turns a one-way promise into a two-way one: comparing two vectors tells you exactly
whether one event happened-before the other or the two were concurrent. That is the foundation of
version vectors, which let a leaderless store surface true conflicts as siblings instead of silently
dropping writes to a fast clock. The exactness costs metadata linear in the number of writers, which
is manageable for a bounded set of replicas and a real operational hazard when the writers are
unbounded clients. Both logical clocks share one limitation, though: their numbers mean nothing in real
time. The last lesson in this module keeps the causality guarantee and bolts a physical timestamp back
on, so the number is both causally correct and close to the wall clock.

```quiz
id: vc-why-per-process
question: "What does keeping one counter per process (a vector) give you that a single Lamport counter cannot?"
options:
  - text: "Enough information to compare two vectors and decide definitively whether one event happened-before the other or the two were concurrent -- the strong clock condition, which holds in both directions"
    correct: true
  - text: "A timestamp that is closer to real wall-clock time"
    correct: false
  - text: "Lower metadata overhead per message"
    correct: false
  - text: "A guarantee that all processes increment at the same rate"
    correct: false
explain: "A scalar collapses every process's progress into one number, which is why it cannot tell a smaller value apart as cause or coincidence. The vector keeps each process's count separately, so a comparison can see whether one event's history dominates the other's in every slot (causal) or whether each leads somewhere (concurrent). That makes the clock condition an if-and-only-if: V(a) < V(b) exactly when a -> b."
```

```quiz
id: vc-compare
question: "Two versions of a key carry vectors V = [2,1,0] and W = [1,2,0]. What is their relationship, and what should a version-vector store do?"
options:
  - text: "Concurrent -- V leads in slot 0, W leads in slot 1, so neither dominates -- and the store should keep both as siblings for the application to merge"
    correct: true
  - text: "V happened-before W, so the store keeps W and discards V"
    correct: false
  - text: "W happened-before V, so the store keeps V and discards W"
    correct: false
  - text: "They are equal, so the store keeps either one"
    correct: false
explain: "Neither vector is element-wise <= the other: V has a larger slot 0, W has a larger slot 1. By the comparison rule that means the two writes are concurrent -- genuinely conflicting, with no causal order between them. A correct store must not pick one and drop the other; it keeps both as siblings and lets the application merge them on the next read, which is how version vectors avoid the silent lost write that last-write-wins would cause here."
```

```quiz
id: vc-vs-lww
question: "How does resolving a write conflict with a version vector differ from resolving it with last-write-wins by wall-clock timestamp?"
options:
  - text: "The version vector drops a write only when its causal history is genuinely superseded, and surfaces true concurrency as a conflict; last-write-wins drops the write with the smaller timestamp even when the clocks merely disagreed, losing it silently"
    correct: true
  - text: "They are equivalent; the version vector is just a more precise timestamp"
    correct: false
  - text: "The version vector always keeps both writes, so it never resolves anything"
    correct: false
  - text: "Last-write-wins detects concurrency, while version vectors cannot"
    correct: false
explain: "Last-write-wins compares physical timestamps and keeps the larger, which is the faster clock, not necessarily the later write, so a concurrent write can be dropped silently. A version vector compares causal histories: a write is discarded only if another write's history strictly dominates it, and genuinely concurrent writes are preserved as siblings for the application to merge. It trades silent data loss for visible conflicts and the sibling-merge logic that keeping them requires."
```

```quiz
id: vc-cost
question: "What is the dominant cost of vector clocks, and why did it bite production stores like Riak particularly hard?"
options:
  - text: "The vector is O(N) in the number of participants, and when participants are tagged per client the vector grows without bound with client churn, forcing risky pruning or a dotted-version-vector refinement"
    correct: true
  - text: "Comparing two vectors is O(N^2), which dominates CPU on every read"
    correct: false
  - text: "Vector clocks require synchronised wall clocks, which are expensive to maintain"
    correct: false
  - text: "They cannot be serialised, so every write needs a custom encoding"
    correct: false
explain: "Each vector carries one counter per participant, so metadata is linear in the participant count. The sharp version of the problem is that a client-coordinated version vector counts every distinct writer as a participant, so a popular key accumulates an entry per client and the vector grows unbounded over its lifetime. Fixes are to prune old entries (which can resurrect superseded writes as false conflicts), use a bounded set of server-side actors, or adopt dotted version vectors that keep the vector keyed to replicas while tracking each write precisely."
```

```mistakes
- mistake: "Declaring two versions ordered when their vectors are actually incomparable"
  fix: "V -> W requires V[k] <= W[k] in every slot. If each vector leads in some slot, neither dominates and the versions are concurrent. Picking one and discarding the other is a silent lost write; keep both as siblings and merge."
- mistake: "Tagging version-vector slots per client in a store with many clients"
  fix: "The vector then grows with the number of distinct writers, unbounded over a key's life. Key the vector to a bounded set of server-side replicas, or use dotted version vectors, so the width stays proportional to the cluster rather than the client population."
- mistake: "Pruning old vector entries without understanding the risk"
  fix: "Dropping an entry erases part of the causal history, which can make a genuinely superseded write look concurrent again and reappear as a false sibling. Prune only with a scheme (like dotted version vectors) designed to make it safe, and know you are trading metadata for a small risk of resurrected conflicts."
- mistake: "Expecting vector-clock values to correspond to real time"
  fix: "Like Lamport clocks, the counters measure events on causal paths, not seconds. A vector tells you the causal relationship between two events exactly and tells you nothing about when either occurred. For a timestamp that is both causal and close to wall time, use a hybrid logical clock."
```
