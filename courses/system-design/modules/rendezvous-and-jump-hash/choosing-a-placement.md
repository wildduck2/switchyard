---
id: choosing-a-placement
title: "Choosing a placement"
summary: "Four schemes now place keys across nodes: mod-N, the ring with virtual nodes, rendezvous (HRW), and jump hash. They are not ranked best to worst; each wins a different workload. This lesson lays them side by side on the axes that actually decide a design review -- balance, how much moves on a membership change, whether nodes can have weights, whether a node can fail from anywhere in the set or only grow off the end, and the memory and lookup cost -- and turns that into a short decision procedure. You measure the two properties that most often force the call: that weighted rendezvous honours a capacity ratio jump hash cannot express, and that jump hash grows with minimal movement and no stored state."
minutes: 26
objectives:
  - "Compare mod-N, the ring, rendezvous and jump hash on balance, movement, weights, removal and cost"
  - "Pick a scheme from a workload's constraints rather than from a ranking"
  - "Explain why weights and arbitrary removal rule out jump hash, and why memory and speed rule it in"
  - "Measure that weighted rendezvous meets a capacity ratio and that jump hash cannot weight at all"
  - "Measure that jump hash grows with minimal movement and zero stored state"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed., Chapter 7: Partitioning"
    url: https://dataintensive.net/
  - title: "Lamping and Veach, A Fast, Minimal Memory, Consistent Hash Algorithm (2014)"
    url: https://arxiv.org/abs/1406.2294
resources:
  - title: "Rendezvous hashing (weighted HRW and the preference list)"
    url: https://en.wikipedia.org/wiki/Rendezvous_hashing
    kind: reference
  - title: "Thaler and Ravishankar, Using Name-Based Mappings to Increase Hit Rates (IEEE/ACM ToN 1998)"
    url: https://ieeexplore.ieee.org/document/663936
    kind: reference
---

You have four ways to decide which node owns a key, and the temptation is to ask which one is best. That
is the wrong question. Each scheme gives up something to get something, and the right choice falls out
of which trade your workload can afford. This lesson is the map.

## The four, on the axes that matter

Start with the one you should almost never use. **Mod-N** -- `owner = hash(key) % N` -- is trivial and
balances perfectly, but a single node joining rewrites the owner function and moves about `N/(N+1)` of
all keys, scattered everywhere. It is defensible only when `N` is fixed forever, or when movement is
genuinely free because there is no data and no cache to lose. The moment membership changes in
production, mod-N is the wrong answer, and the other three exist to replace it.

The **ring with virtual nodes** places nodes and keys on a circle and walks clockwise. It handles
arbitrary joins and departures, moves about `1/(N+1)` on a change, weights a node by giving it more
virtual nodes, and looks up a key in `O(log V)` with a binary search over the stored positions. Its
costs are the memory for those `N` times `V` positions and the fact that balance depends on `V` being
large enough -- too few vnodes and the arcs come out lumpy. When a node dies, its arcs all fall to
clockwise neighbours, so load is not evenly redistributed until a rebalance runs.

**Rendezvous (HRW)** scores the key against every node and takes the highest. It also moves about
`1/(N+1)` on a change, but it balances evenly with no virtual nodes, it spreads a departed node's keys
across *all* survivors instead of onto one neighbour, it weights with one line of arithmetic, and its
sorted scores are a replica preference list for free. The cost is an `O(N)` lookup, which is fine up to
moderate clusters and needs the skeleton-tree variant for very large ones.

**Jump hash** computes a bucket from the key and the count with no stored state at all, balances better
than the ring, moves `1/(N+1)` when the count grows, and is the fastest and smallest of the four. But
its buckets are bare integers that can only change at the end: no names, no weights, and no removing a
node from the middle of the set. It fits an append-mostly shard count you number yourself and nothing
else.

```mermaid
flowchart TB
  START{what does the workload need?} --> FIXED{membership ever changes?}
  FIXED -->|never| MODN["mod-N: trivial, perfect balance"]
  FIXED -->|yes| REMOVE{nodes fail from anywhere,<br/>or have weights, or need names?}
  REMOVE -->|no: count only grows,<br/>memory and speed critical| JUMP["jump hash: zero state, fastest"]
  REMOVE -->|yes| PREF{want replica lists<br/>and even redistribution?}
  PREF -->|yes, cluster modest| HRW["rendezvous (HRW)"]
  PREF -->|very large cluster| RING["ring with virtual nodes<br/>(or skeleton HRW)"]
```

## A decision procedure

Reading the map as a procedure: first, will membership ever change? If genuinely never, mod-N is the
simplest thing that works. If it will change, ask whether nodes fail from arbitrary positions, carry
different capacities, or need to be addressed by name. If none of those hold -- your buckets are a shard
count you own and only ever grow, and you care about memory and line-rate speed -- jump hash is the
smallest, fastest fit. If any of them hold, you need a named, weight-aware, remove-anywhere scheme, and
that is rendezvous or the ring. Between those two, prefer rendezvous on a modest cluster for its even
redistribution on failure and its free preference lists; prefer the ring (or skeleton-based HRW) when
the cluster is large enough that an `O(N)` per-key scan is too much.

Two constraints force the call more often than any other, and they pull in opposite directions, so it
is worth seeing them measured rather than asserted.

## Weights force out jump hash

Say your nodes are not identical: one box has twice the disk of the others and should hold twice the
keys. Rendezvous expresses that with a weight in the score; jump hash has no parameter for it, because a
bucket is just an integer. Measure both. Weighted rendezvous should put about half the keys on the
double-weight node, while jump hash spreads evenly across three buckets no matter what you intended.

```console runnable
$ mkdir -p /home/learner/lab/choose && cd /home/learner/lab/choose
$ cat > placement.py <<'PY'
import hashlib, math

MASK64 = (1 << 64) - 1

def unit(key, node):
    h = int(hashlib.md5(f'{key}|{node}'.encode()).hexdigest(), 16)
    return (h % (10**12) + 1) / (10**12 + 1)   # in (0,1), never 0

def wowner(key, weights):
    # weighted rendezvous: highest -weight/ln(u) wins
    return max(weights, key=lambda n: -weights[n] / math.log(unit(key, n)))

def jump(key, num_buckets):
    b, j = -1, 0
    key &= MASK64
    while j < num_buckets:
        b = j
        key = (key * 2862933555777941757 + 1) & MASK64
        j = int((b + 1) * ((1 << 31) / float((key >> 33) + 1)))
    return b

def jbucket(s, num_buckets):
    return jump(int(hashlib.md5(s.encode()).hexdigest(), 16) & MASK64, num_buckets)
PY
$ echo wrote placement.py
wrote placement.py
```

```console runnable
$ cd /home/learner/lab/choose
$ python3 -c "
> from placement import wowner, jbucket
> weights = {'big': 2.0, 's1': 1.0, 's2': 1.0}
> wc = {n: 0 for n in weights}
> jc = [0, 0, 0]
> for i in range(100000):
>     wc[wowner(f'key:{i}', weights)] += 1
>     jc[jbucket(f'key:{i}', 3)] += 1
> print('weighted rendezvous:', {n: round(wc[n]/100000, 3) for n in weights})
> print('jump hash (3 buckets):', [round(x/100000, 3) for x in jc])
> "
weighted rendezvous: {'big': 0.499, 's1': 0.25, 's2': 0.251}
jump hash (3 buckets): [0.334, 0.334, 0.332]
```

Rendezvous puts `big` near `0.5` and each small node near `0.25` -- the 2:1:1 you asked for. Jump hash
puts a third in each bucket, because it has nowhere to put a weight. If your fleet is heterogeneous,
that single line settles it: jump hash is out.

## Minimal growth and no state rule it in

Now the opposite workload: a pool of identical shards you own and only ever add to, where the routing
tier must place keys at line rate and you do not want to store a ring. This is jump hash's home. Grow
the count from sixteen to seventeen and measure the movement, and note that the whole scheme held
nothing but the integer count.

```console runnable
$ cd /home/learner/lab/choose
$ python3 -c "
> from placement import jbucket
> moved = to_new = 0
> for i in range(100000):
>     k = f'key:{i}'
>     a = jbucket(k, 16); b = jbucket(k, 17)
>     if a != b:
>         moved += 1
>         if b == 16: to_new += 1
> print(f'moved {moved/100000:.3f}  (~ 1/17 = 0.059)')
> print(f'all to the new shard: {to_new == moved}')
> print('state held: one integer, the shard count')
> "
moved 0.059  (~ 1/17 = 0.059)
all to the new shard: True
state held: one integer, the shard count
```

About six percent move, all to the new shard, with no stored structure. For this workload the ring's
memory and the rendezvous scan are overhead you are paying for flexibility you will never use, and jump
hash is the right answer for the same reason it was the wrong one above.

That is the shape of every placement decision: name the constraints first -- changes or not, weights or
not, arbitrary removal or not, memory and speed budget -- and the scheme is whichever one meets them
with the least machinery. The task has you measure the two deciding properties and record the call.

```task
id: choose-the-scheme
title: "Let the constraints pick the scheme"
goal: |
  Work in /home/learner/lab/choose/check. The setup drops a placement.py there with weighted rendezvous
  wowner(key, weights) and jump hash jbucket(s, num_buckets), exactly as in the lesson.

  Two workloads, measured over 100000 keys, each recorded as evidence.

  Workload A -- a heterogeneous fleet that needs a 2:1:1 capacity split across nodes big, s1, s2, with
  nodes that fail by name. Place the keys with weighted rendezvous and with jump hash over 3 buckets.
  Record the event choose_hetero with:
    - a flag rv_weight that is yes when weighted rendezvous gives big between 0.45 and 0.55 of the keys
      (it honoured the weight), and
    - a flag jump_weight that is yes when jump hash gives any bucket between 0.45 and 0.55 (it cannot --
      it will put about a third in each, so this stays no).

  Workload B -- a shard pool you own that only grows, memory and speed critical. Grow jump hash from 16
  buckets to 17 and measure the movement. Record the event choose_growth with a field moved to three
  decimals, a flag minimal that is yes when the fraction is at most 0.1, and a flag only_new that is yes
  when every moved key landed on the new bucket 16.

  Assert the invariants: weighted rendezvous meets the capacity split and jump hash cannot express it,
  and jump hash grows with minimal movement all onto the new shard. Those are the two facts that pick
  the scheme for these two workloads.
folder: /home/learner/lab/choose/check
setup: |
  mkdir -p /home/learner/lab/choose/check
  cd /home/learner/lab/choose/check
  : > /tmp/evidence.jsonl
  cat > placement.py <<'PY'
  import hashlib, math
  MASK64 = (1 << 64) - 1
  def unit(key, node):
      h = int(hashlib.md5(f'{key}|{node}'.encode()).hexdigest(), 16)
      return (h % (10**12) + 1) / (10**12 + 1)
  def wowner(key, weights):
      return max(weights, key=lambda n: -weights[n] / math.log(unit(key, n)))
  def jump(key, num_buckets):
      b, j = -1, 0
      key &= MASK64
      while j < num_buckets:
          b = j
          key = (key * 2862933555777941757 + 1) & MASK64
          j = int((b + 1) * ((1 << 31) / float((key >> 33) + 1)))
      return b
  def jbucket(s, num_buckets):
      return jump(int(hashlib.md5(s.encode()).hexdigest(), 16) & MASK64, num_buckets)
  PY
hints:
  - "from placement import wowner, jbucket."
  - "A: weights = {'big': 2.0, 's1': 1.0, 's2': 1.0}; big's share near 0.5 means rv_weight=yes; jump over 3 buckets stays near a third each, so jump_weight=no."
  - "B: compare jbucket(k,16) and jbucket(k,17); a mover lands on bucket 16 when it jumped to the new shard."
  - "cap choose_hetero rv_weight=<yes|no> jump_weight=<yes|no>; cap choose_growth moved=<m> minimal=<yes|no> only_new=<yes|no>."
checks:
  - name: "Weighted rendezvous honours the 2:1:1 capacity split"
    run: assert-evidence choose_hetero --where rv_weight=yes && echo ok
    expect: ok
  - name: "Jump hash cannot express the weight -- no bucket takes the big node's share"
    run: assert-evidence choose_hetero --where jump_weight=no && echo ok
    expect: ok
  - name: "Jump hash grows with minimal movement"
    run: assert-evidence choose_growth --where minimal=yes && echo ok
    expect: ok
  - name: "Every key that moved on growth went to the new shard"
    run: assert-evidence choose_growth --where only_new=yes && echo ok
    expect: ok
solution: |
  cd /home/learner/lab/choose/check
  python3 -c "
  from placement import wowner, jbucket
  import subprocess
  # Workload A
  weights = {'big': 2.0, 's1': 1.0, 's2': 1.0}
  wc = {n: 0 for n in weights}
  jc = [0, 0, 0]
  for i in range(100000):
      wc[wowner(f'key:{i}', weights)] += 1
      jc[jbucket(f'key:{i}', 3)] += 1
  big_share = wc['big'] / 100000
  jmax = max(x / 100000 for x in jc)
  subprocess.run(['cap','choose_hetero',
                  'rv_weight=' + ('yes' if 0.45 <= big_share <= 0.55 else 'no'),
                  'jump_weight=' + ('yes' if 0.45 <= jmax <= 0.55 else 'no')])
  # Workload B
  moved = to_new = 0
  for i in range(100000):
      k = f'key:{i}'
      a = jbucket(k, 16); b = jbucket(k, 17)
      if a != b:
          moved += 1
          if b == 16: to_new += 1
  frac = moved / 100000
  subprocess.run(['cap','choose_growth', f'moved={frac:.3f}',
                  'minimal=' + ('yes' if frac <= 0.1 else 'no'),
                  'only_new=' + ('yes' if to_new == moved else 'no')])
  "
```

```quiz
id: choose-why-not-ranking
question: "Why is 'which placement scheme is best' the wrong question?"
options:
  - text: "Each scheme trades something for something else -- balance, movement, weights, removal, memory, lookup cost -- so the right one is set by which trade the workload can afford, not by a ranking"
    correct: true
  - text: "They are all equivalent, so any choice is as good as any other"
    correct: false
  - text: "The newest scheme, jump hash, is always best because it uses the least memory"
    correct: false
  - text: "The ring is always best because it handles every case"
    correct: false
explain: "Mod-N is trivial but moves nearly everything on a change; the ring is flexible but costs memory and vnode tuning; rendezvous balances perfectly and weights cheaply but scans every node; jump hash is tiny and fast but cannot weight, name, or remove an interior node. None dominates. You decide by naming the workload's constraints -- does membership change, are nodes weighted, can they fail from anywhere, what is the memory and speed budget -- and taking the scheme that meets them with the least machinery."
```

```quiz
id: choose-weights
question: "Your fleet is heterogeneous: one node should hold twice the keys of the others, and nodes fail by name. Which schemes can serve it?"
options:
  - text: "Weighted rendezvous, or the ring with proportional virtual nodes -- both express a weight and remove a named node; jump hash cannot do either"
    correct: true
  - text: "Jump hash, because it balances best"
    correct: false
  - text: "Mod-N, because it is simplest"
    correct: false
  - text: "Only the ring, because rendezvous cannot be weighted"
    correct: false
explain: "A capacity weight needs a scheme that has somewhere to put it. Rendezvous multiplies the weight into the score, and the ring gives a bigger node more virtual nodes, so both put about half the keys on the double-weight node. Jump hash buckets are bare integers with no weight parameter and no names, so it spreads evenly across buckets no matter the intended capacity and cannot remove a named node from the middle of the set. Heterogeneous, named, remove-anywhere membership rules jump hash out."
```

```quiz
id: choose-jump-fit
question: "For which workload is jump hash the right pick over the ring and rendezvous?"
options:
  - text: "A shard count you own that only ever grows, where memory and placement speed are critical and you never need weights or interior removal"
    correct: true
  - text: "A cache whose nodes join and leave unpredictably and differ in capacity"
    correct: false
  - text: "A store with heterogeneous nodes addressed by name"
    correct: false
  - text: "Any workload, since jump hash has the best balance"
    correct: false
explain: "Jump hash stores nothing, is the fastest of the four, balances best, and moves 1/(N+1) when the count grows -- all ideal when your buckets are an append-mostly shard count you number yourself. Its restrictions (no weights, no names, no interior removal) do not bite that workload because the count only grows at the end. The moment nodes come and go unpredictably, carry weights, or need names, those restrictions bite hard and you move to rendezvous or the ring."
```

```quiz
id: choose-hrw-vs-ring
question: "Both rendezvous and the ring handle arbitrary, weighted membership. On a modest cluster, what tilts the choice toward rendezvous?"
options:
  - text: "It balances evenly without vnode tuning, spreads a failed node's keys across all survivors instead of onto one neighbour, and hands you a ranked replica list from its sorted scores"
    correct: true
  - text: "It uses less memory because it stores a smaller ring"
    correct: false
  - text: "Its lookup is faster than the ring's binary search"
    correct: false
  - text: "It is the only one of the two that supports weights"
    correct: false
explain: "On a modest cluster rendezvous's advantages are real: no virtual-node count to tune for balance, a departed node's load scattered uniformly over everyone left rather than dumped on a clockwise neighbour until a rebalance runs, and a preference list that is just the top-k of the already-computed scores. Its weakness is the O(N) per-key scan, so the ring (or skeleton-based HRW) wins once the cluster is large enough that scanning every node per lookup is too expensive -- that, not memory or weights, is what tilts a large cluster back to the ring."
```
