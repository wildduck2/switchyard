---
id: virtual-nodes
title: "Virtual nodes"
summary: "A plain ring with one point per node spreads load evenly only on average; with a handful of nodes the random arcs come out lumpy, and losing a node dumps its whole arc onto a single neighbour. Virtual nodes fix both: give each physical node many points on the ring and its load becomes the average of many small arcs, which the law of large numbers flattens. This lesson measures the imbalance with one point per node versus hundreds, shows how vnodes let you weight a node by capacity, and proves more vnodes buy a tighter spread."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Explain why one point per node gives lumpy load and a bad failure spread, even with a perfect hash"
  - "Give each physical node many virtual points and explain why that flattens the load distribution"
  - "Measure load imbalance as max-over-mean and show it falls as the vnode count rises"
  - "Weight a node by capacity by giving it proportionally more virtual points"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed., Chapter 7: Partitioning"
    url: https://dataintensive.net/
  - title: "Dynamo: Amazon's Highly Available Key-value Store (SOSP 2007)"
    url: https://dl.acm.org/doi/10.1145/1294261.1294281
resources:
  - title: "Karger et al., Consistent Hashing and Random Trees (STOC 1997)"
    url: https://dl.acm.org/doi/10.1145/258533.258660
    kind: reference
    note: "The original paper, which introduces replicating each node to many points for exactly this balancing reason."
---

The ring from the last lesson has a quiet flaw. Ownership is even *on average* -- a uniform hash drops
nodes uniformly around the circle, so in expectation each of `N` nodes owns a `1/N` slice -- but
"on average" and "actually" are different claims, and with a small number of nodes they diverge badly.
Three random points on a circle do not cut it into three equal thirds. They cut it into three arcs
whose sizes are random, and it is entirely ordinary for one arc to be twice another. The node that drew
the big arc owns twice the keys and takes twice the traffic, through no fault of its own and no fix you
can apply, because its position is wherever its name happened to hash.

There is a second, sharper problem that shows up on failure. When a node dies, its arc does not
evaporate -- the keys in it still exist and still need an owner. On a one-point ring, the whole arc
passes to a single node: the next one clockwise. So the failure of one node does not spread its load
across the survivors; it lands entirely on one neighbour, which now owns its own arc plus the dead
node's. You lost one node and overloaded exactly one other, which is how a single failure turns into a
cascading one.

```mermaid
flowchart TB
  subgraph ONE["one point per node"]
    A1["node A: big arc"]
    B1["node B: small arc"]
    C1["node C: medium arc"]
    A1 -.->|A dies| B1
  end
  subgraph MANY["many points per node"]
    M["each node owns many small arcs,<br/>scattered around the ring"]
    M -.->|a node dies| S["its arcs spread<br/>across all survivors"]
  end
```

## Many points per node

The fix is to stop putting each node on the ring once. Give each physical node `V` points -- hash
`nodeA#0`, `nodeA#1`, ... `nodeA#(V-1)` and scatter all of them around the circle. These points are
**virtual nodes**, or vnodes, or tokens. A key still belongs to the first *point* clockwise, and that
point belongs to some physical node, which is the real owner. Nothing about the lookup changes; there
are just more points on the ring, and each physical node is now represented by many of them.

Two things get better at once. Load evens out, because a physical node's share is no longer one random
arc but the sum of `V` random arcs, and the sum of many independent random pieces clusters tightly
around its mean -- the law of large numbers doing exactly what it always does. With `V` in the
hundreds, the lumpiness that was glaring with one point per node shrinks to a rounding error. And the
failure spread gets better for the same reason: a dead node's `V` arcs are scattered all over the
circle, so each one passes to a different clockwise neighbour, and the dead node's load is shared across
*all* the survivors rather than dumped on one.

There is a bonus you get for free. If one machine is bigger than the others, give it more points --
twice the capacity, twice the vnodes -- and it will own about twice the keys. Heterogeneous hardware,
handled by a single integer per node, with no change to the ownership rule.

## Build and measure the imbalance

Extend the ring to place `V` points per node, then put a large number of keys through it and count how
many land on each physical node. The measure of fairness is the **imbalance ratio**: the busiest node's
share divided by the average share. A perfectly even ring scores `1.0`; a ratio of `1.8` means the hot
node carries eighty percent more than its fair share.

```console runnable
$ mkdir -p /home/learner/lab/vnodes && cd /home/learner/lab/vnodes
$ cat > vring.py <<'PY'
import hashlib, bisect
RING = 2**32

def h(s):
    return int(hashlib.md5(s.encode()).hexdigest(), 16) % RING

class VRing:
    def __init__(self, nodes, vnodes=1):
        # vnodes points per physical node: nodeA#0, nodeA#1, ...
        pts = []
        for n in nodes:
            for i in range(vnodes):
                pts.append((h(f'{n}#{i}'), n))
        pts.sort()
        self.ring = pts
        self.positions = [p for p, _ in pts]

    def owner(self, key):
        i = bisect.bisect_right(self.positions, h(key)) % len(self.ring)
        return self.ring[i][1]

def imbalance(nodes, vnodes, nkeys):
    r = VRing(nodes, vnodes)
    counts = {n: 0 for n in nodes}
    for i in range(nkeys):
        counts[r.owner(f'key:{i}')] += 1
    hi = max(counts.values())
    mean = nkeys / len(nodes)
    return hi / mean
PY
$ echo wrote vring.py
wrote vring.py
```

Run it over eight nodes with one point each, then with two hundred points each, and watch the ratio
collapse:

```console runnable
$ cd /home/learner/lab/vnodes
$ python3 -c "
> from vring import imbalance
> nodes = [f'n{i}' for i in range(8)]
> print('V=1  ', round(imbalance(nodes, 1,   100000), 3))
> print('V=200', round(imbalance(nodes, 200, 100000), 3))
> "
V=1   2.322
V=200 1.104
```

With one point per node the ratio is well above one -- the luck of where eight points fell -- and with
two hundred it sits just over `1.0`. Same nodes, same keys, same hash; the only change is how many
times each node is written onto the ring. The improvement is not a tuning trick, it is the law of large
numbers: you replaced one random arc per node with the sum of two hundred, and the sum barely wiggles.

Record the two ratios as evidence and let the checks assert the invariant -- that more vnodes tighten
the spread -- rather than asserting any exact ratio, which would be pinning a number to a particular
hash:

```console runnable
$ cd /home/learner/lab/vnodes
$ : > /tmp/evidence.jsonl
$ python3 -c "
> from vring import imbalance
> import subprocess
> nodes = [f'n{i}' for i in range(8)]
> r1  = imbalance(nodes, 1,   100000)
> r2  = imbalance(nodes, 200, 100000)
> subprocess.run(['cap','balance_one', f'ratio={r1:.3f}'])
> subprocess.run(['cap','balance_many', f'ratio={r2:.3f}',
>                 'improved=' + ('yes' if r2 < r1 else 'no'),
>                 'under='    + ('yes' if r2 <= 1.3 else 'no')])
> "
$ cat /tmp/evidence.jsonl
{"t":1794617592792,"event":"balance_one","ratio":2.322}
{"t":1794617592794,"event":"balance_many","ratio":1.104,"improved":"yes","under":"yes"}
```

## Picking V, and the cost

More vnodes is not free. Every point sits in the sorted ring, so `V` physical nodes times the token
count is the length of the structure a lookup binary-searches and that every client caches. A few
hundred tokens per node is the usual range -- enough to flatten the load for realistic cluster sizes,
small enough that the ring is still cheap to hold and to gossip around. The right `V` depends on how
many nodes you have (fewer nodes need more tokens each, since the lumpiness is worst when the node count
is small) and how much per-node metadata you can afford to move when the membership changes. The task
below has you prove the direction of the effect, which is the part that does not depend on the exact
numbers.

```task
id: vnodes-flatten-load
title: "More virtual nodes, flatter load"
goal: |
  Work in /home/learner/lab/vnodes/check. The setup drops a vring.py there with a VRing class (vnodes
  points per physical node) and an imbalance(nodes, vnodes, nkeys) helper that returns the busiest
  node's share divided by the average share -- 1.0 is perfectly even.

  Over eight nodes n0..n7 and 100000 keys, compute the imbalance ratio two ways: with 1 point per node
  and with 200 points per node. Record two evidence lines:

    - balance_one with field ratio set to the one-point ratio.
    - balance_many with field ratio set to the 200-point ratio, a flag improved that is yes when the
      200-point ratio is below the one-point ratio, and a flag under that is yes when the 200-point
      ratio is at most 1.3.

  Assert the invariant -- adding vnodes tightened the spread and brought it close to even -- not any
  exact ratio, since the exact value is just where the hash fell.
folder: /home/learner/lab/vnodes/check
setup: |
  mkdir -p /home/learner/lab/vnodes/check
  cd /home/learner/lab/vnodes/check
  : > /tmp/evidence.jsonl
  cat > vring.py <<'PY'
  import hashlib, bisect
  RING = 2**32
  def h(s):
      return int(hashlib.md5(s.encode()).hexdigest(), 16) % RING
  class VRing:
      def __init__(self, nodes, vnodes=1):
          pts = []
          for n in nodes:
              for i in range(vnodes):
                  pts.append((h(f'{n}#{i}'), n))
          pts.sort()
          self.ring = pts
          self.positions = [p for p, _ in pts]
      def owner(self, key):
          i = bisect.bisect_right(self.positions, h(key)) % len(self.ring)
          return self.ring[i][1]
  def imbalance(nodes, vnodes, nkeys):
      r = VRing(nodes, vnodes)
      counts = {n: 0 for n in nodes}
      for i in range(nkeys):
          counts[r.owner(f'key:{i}')] += 1
      hi = max(counts.values())
      mean = nkeys / len(nodes)
      return hi / mean
  PY
hints:
  - "`from vring import imbalance`; nodes = [f'n{i}' for i in range(8)]."
  - "r1 = imbalance(nodes, 1, 100000); r2 = imbalance(nodes, 200, 100000)."
  - "cap balance_one ratio=<r1>; cap balance_many ratio=<r2> improved=<yes/no> under=<yes/no>, improved=yes when r2<r1, under=yes when r2<=1.3."
  - "Format floats so the value is clean, e.g. f'ratio={r2:.3f}'."
checks:
  - name: "The one-point imbalance was recorded"
    run: assert-evidence balance_one --min 1 && echo ok
    expect: ok
  - name: "200 vnodes improved the balance over 1 point per node"
    run: assert-evidence balance_many --where improved=yes && echo ok
    expect: ok
  - name: "With 200 vnodes the busiest node is within 30 percent of the average"
    run: assert-evidence balance_many --where under=yes && echo ok
    expect: ok
solution: |
  cd /home/learner/lab/vnodes/check
  python3 -c "
  from vring import imbalance
  import subprocess
  nodes = [f'n{i}' for i in range(8)]
  r1 = imbalance(nodes, 1,   100000)
  r2 = imbalance(nodes, 200, 100000)
  subprocess.run(['cap','balance_one', f'ratio={r1:.3f}'])
  subprocess.run(['cap','balance_many', f'ratio={r2:.3f}',
                  'improved=' + ('yes' if r2 < r1 else 'no'),
                  'under='    + ('yes' if r2 <= 1.3 else 'no')])
  "
```

Virtual nodes turn the ring from "even on average" into "even in practice," and hand you capacity
weighting and a graceful failure spread in the same stroke. With that settled we can finally quantify
the headline claim of the whole scheme -- that adding a node moves only a small fraction of the keys --
and put a number on how badly mod-N loses that race.

```quiz
id: vn-why-lumpy
question: "With a perfectly uniform hash and one point per node, why is the load across a few nodes still uneven?"
options:
  - text: "A uniform hash makes each node's arc even in expectation, but a handful of random points cut the circle into arcs of random, unequal size; the unevenness is variance, not a flaw in the hash"
    correct: true
  - text: "The hash is not actually uniform for short node names, so some nodes attract more keys"
    correct: false
  - text: "Keys are not uniformly distributed, so they pile up in one region of the ring"
    correct: false
  - text: "The binary-search lookup rounds toward lower-numbered nodes, biasing load to them"
    correct: false
explain: "Even a perfect hash only makes each arc even on average. Three or eight random points on a circle produce arcs of genuinely different sizes -- that is variance, and with few points the variance is large relative to the mean, so one node routinely owns far more than its share. The hash is fine and the keys are fine; the problem is that a single random arc per node is a high-variance estimate of 1/N, which is exactly what summing many small arcs (virtual nodes) cures."
```

```quiz
id: vn-failure-spread
question: "A node dies. Why does a ring with many virtual nodes per physical node handle this better than one point per node?"
options:
  - text: "The dead node's many arcs are scattered around the ring, so each passes to a different clockwise neighbour and its load spreads across all survivors instead of landing on one"
    correct: true
  - text: "Virtual nodes let the ring keep serving the dead node's keys from its tokens until it returns"
    correct: false
  - text: "With more points the dead node owned fewer keys, so there is simply less to move"
    correct: false
  - text: "The lookup automatically skips dead physical nodes and retries the next token, halving the load"
    correct: false
explain: "On a one-point ring the dead node owns a single contiguous arc, and all of it passes to the one node clockwise of it -- a single failure overloads a single survivor. With many tokens per node the dead node's arcs are spread all over the circle, each with a different clockwise neighbour, so its load is divided across every surviving node. The dead node did not own fewer keys (its total share is the same V tokens or 1), and it certainly cannot keep serving them; the win is purely that the load disperses instead of concentrating."
```

```quiz
id: vn-weighting
question: "One machine in your cluster has twice the capacity of the others. How does the vnode scheme let it carry about twice the keys?"
options:
  - text: "Give it twice as many virtual points on the ring; since each point owns roughly an equal arc, twice the points means roughly twice the keys"
    correct: true
  - text: "Change its hash function so its positions cover a larger span of the ring"
    correct: false
  - text: "Place it at position zero so it owns the wrap-around arc, which is the largest"
    correct: false
  - text: "You cannot; consistent hashing requires every node to own an equal share by construction"
    correct: false
explain: "A node's share of the keys is proportional to the total arc length of its points, and each token owns roughly one average arc, so a node's load scales with its token count. Double the tokens for the big machine and it owns about double the keys -- capacity weighting with one integer and no change to the ownership rule. There is no largest fixed position (the wrap-around arc is just another random arc), and the hash span is the same for everyone; the knob is simply how many times each node is written onto the ring."
```
