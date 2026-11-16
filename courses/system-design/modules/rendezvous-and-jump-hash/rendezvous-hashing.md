---
id: rendezvous-hashing
title: "Rendezvous hashing"
summary: "Rendezvous hashing, also called highest random weight (HRW), places a key without a ring and without virtual nodes: for the key and each node you compute one score, and the highest score wins. It is a page out of the same book as consistent hashing -- a membership change moves only about a 1/N share of keys -- but it moves them differently, spreading a departed node's keys across all the survivors instead of dumping them on one neighbour, it balances evenly with no vnode bookkeeping, it supports weights with one line of arithmetic, and its sorted scores hand you a replica preference list for free. The price is an O(N) lookup. You place a hundred thousand keys, measure the balance, and measure what moves when a node leaves and when one joins."
minutes: 30
objectives:
  - "Place a key by scoring it against every node and taking the highest, and say why that needs no ring"
  - "Show that HRW balances evenly without virtual nodes and moves about a 1/N share on a membership change"
  - "Contrast how HRW and the ring redistribute a departed node's keys"
  - "Use the sorted scores as a replica preference list, and weight nodes with the standard formula"
  - "Name the cost: an O(N) lookup, and when that rules HRW in or out"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed., Chapter 7: Partitioning"
    url: https://dataintensive.net/
  - title: "Thaler and Ravishankar, Using Name-Based Mappings to Increase Hit Rates (IEEE/ACM ToN 1998)"
    url: https://ieeexplore.ieee.org/document/663936
resources:
  - title: "Rendezvous hashing (overview and the weighted formula)"
    url: https://en.wikipedia.org/wiki/Rendezvous_hashing
    kind: reference
    note: "Covers weighted HRW and the skeleton trick that drops the lookup from O(N) to O(log N) for large clusters."
  - title: "Dynamo: Amazon's Highly Available Key-value Store (SOSP 2007)"
    url: https://dl.acm.org/doi/10.1145/1294261.1294281
    kind: reference
    note: "The preference list idea that HRW's sorted scores produce directly."
---

The ring solved the right problem -- a membership change should cost a membership change's worth of
movement, not a whole reshuffle -- but it solved it with machinery: a circle, a hash per node times a
hundred virtual nodes, a sorted array you binary-search, and a balance that is only as even as your
vnode count is generous. Rendezvous hashing reaches the same movement guarantee from a completely
different direction, and carries none of that machinery.

The idea fits in a sentence. To place a key, score it against every node, and give it to the node with
the highest score:

```
owner(key) = argmax over nodes n of  hash(key, n)
```

That is the whole algorithm. There is no ring, no virtual nodes, no sorted structure to maintain. The
hash of the pair `(key, node)` is a pseudo-random number that depends on both, so for a fixed key the
scores across nodes are just N independent random draws, and the key goes to whichever node happened to
draw the highest. "Highest random weight" is the other name for it, and HRW is what you will see in
code and papers.

## Why the highest score moves so little

The magic is in what the argmax does when the set of nodes changes. Remove a node, and a key only cares
if the node you removed was the one holding its highest score. If it was not -- and for a key with N
nodes, the removed node was its maximum only about 1 time in N -- the key's highest score is still
present, still the highest, and the key does not move at all. So removing a node moves about `1/N` of the
keys: exactly the keys whose winner just disappeared.

Add a node, and symmetrically a key moves only if the newcomer's score for that key beats the current
champion. For a fresh independent draw against N existing maxima, that happens about `1/(N+1)` of the
time. Same guarantee as the ring, from the argmax rather than from an arc.

```mermaid
flowchart TB
  K["key k"] --> S1["score hash(k, n0)"]
  K --> S2["score hash(k, n1)"]
  K --> S3["score hash(k, n2)"]
  K --> S4["score hash(k, n3)"]
  S1 --> MAX{take the highest}
  S2 --> MAX
  S3 --> MAX
  S4 --> MAX
  MAX --> OWN["owner = the node with the max score"]
```

But there is a second property the ring does not have, and it is the reason to reach for HRW. When the
ring loses a node, every key in that node's arc goes to one place: the node's clockwise neighbour. That
neighbour suddenly owns twice its share until you rebalance. Under HRW, each orphaned key independently
falls to *its own* second-highest score, and those second choices are spread uniformly across all the
survivors. A departing node's load is scattered evenly over everyone left, not dumped on a neighbour.
The same is true in reverse for the keys that an arriving node pulls: it takes them from every existing
node, not from one. HRW has no neighbours, so it has no neighbour problem.

## Build it and watch the balance

No virtual nodes, remember -- so the first thing to check is whether plain HRW balances on its own, or
whether it needs the vnode crutch the ring needed. Hash a pair with a fast digest, score a hundred
thousand keys against eight nodes, and count the load per node.

```console runnable
$ mkdir -p /home/learner/lab/hrw && cd /home/learner/lab/hrw
$ cat > hrw.py <<'PY'
import hashlib

def score(key, node):
    # one pseudo-random draw that depends on both the key and the node
    return int(hashlib.md5(f'{key}|{node}'.encode()).hexdigest(), 16)

def owner(key, nodes):
    return max(nodes, key=lambda n: score(key, n))

def topk(key, nodes, k):
    # the replica preference list: nodes sorted by score, highest first
    return [n for n in sorted(nodes, key=lambda n: score(key, n), reverse=True)][:k]

def load(nodes, nkeys=100000):
    counts = {n: 0 for n in nodes}
    for i in range(nkeys):
        counts[owner(f'key:{i}', nodes)] += 1
    return counts
PY
$ echo wrote hrw.py
wrote hrw.py
```

```console runnable
$ cd /home/learner/lab/hrw
$ python3 -c "
> from hrw import load
> nodes = [f'n{i}' for i in range(8)]
> c = load(nodes)
> lo, hi = min(c.values()), max(c.values())
> for n in nodes: print(n, c[n])
> print(f'spread hi/lo = {hi/lo:.3f}  (ideal share = {100000//8})')
> "
n0 12426
n1 12462
n2 12467
n3 12564
n4 12526
n5 12565
n6 12385
n7 12605
spread hi/lo = 1.018  (ideal share = 12500)
```

Eight counts, all within a few percent of 12500, and the high-to-low ratio sits close to 1.0. That is
the point worth pausing on: plain HRW is well balanced with no virtual nodes at all. The ring needed a
hundred vnodes per node to get here because a node landed on the circle at one random spot and the arc
to its neighbour was whatever width chance gave it. HRW gives every key its own independent contest, so
the law of large numbers does the evening-out for free.

## Measure what moves

Now the headline property. Record each key's owner with eight nodes, drop one node, and count how many
keys changed hands -- and, the part that distinguishes HRW from the ring, check where the orphans went.

```console runnable
$ cd /home/learner/lab/hrw
$ python3 -c "
> from hrw import owner
> before = [f'n{i}' for i in range(8)]
> after  = [f'n{i}' for i in range(8) if i != 3]   # n3 leaves
> moved = others = 0
> dest = {}
> for i in range(100000):
>     k = f'key:{i}'
>     b = owner(k, before)
>     a = owner(k, after)
>     if b != a:
>         moved += 1
>         dest[a] = dest.get(a, 0) + 1
>     if b != 'n3':
>         others += 1 if b != a else 0
> print(f'moved {moved/100000:.3f}  (~ 1/N = 0.125)')
> print(f'keys not on n3 that still moved: {others}')
> print('where the orphans landed:', dict(sorted(dest.items())))
> "
moved 0.126  (~ 1/N = 0.125)
keys not on n3 that still moved: 0
where the orphans landed: {'n0': 1770, 'n1': 1720, 'n2': 1774, 'n4': 1873, 'n5': 1828, 'n6': 1785, 'n7': 1814}
```

Three facts in that output. The moved fraction is near `0.125`, one node's share of eight. No key that
was not on `n3` moved at all -- the argmax is stable for every key whose winner survived, so the count
of stragglers is zero. And the orphans spread across all seven survivors in roughly equal piles, not
onto one unlucky neighbour. That last line is the whole argument for HRW over the ring on a node loss:
the departing load is pre-balanced across the cluster the instant the node leaves, with no rebalancing
pass to run.

Adding a node is the mirror image, and it lands on the `1/(N+1)` the ring also promised:

```console runnable
$ cd /home/learner/lab/hrw
$ python3 -c "
> from hrw import owner
> before = [f'n{i}' for i in range(8)]
> after  = [f'n{i}' for i in range(9)]   # n8 joins
> moved = to_new = 0
> for i in range(100000):
>     k = f'key:{i}'
>     b = owner(k, before); a = owner(k, after)
>     if b != a:
>         moved += 1
>         if a == 'n8': to_new += 1
> print(f'moved {moved/100000:.3f}  (~ 1/(N+1) = 0.111)')
> print(f'of those, landed on the new node: {to_new/moved:.3f}')
> "
moved 0.112  (~ 1/(N+1) = 0.111)
of those, landed on the new node: 1.000
```

About eleven percent move, and every single one of them moves *to* the new node, pulled evenly off the
eight that were already there. Minimal movement, known destination -- the same deal the ring gives, with
the orphan-spreading bonus on removals thrown in.

## The replica list you get for free

Here is where HRW stops being merely a tidy alternative and starts being the better tool for a common
job. A real store does not put a key on one node; it puts it on `k` nodes for durability, and it wants a
ranked preference list so that if the first choice is down it has an ordered fallback. On the ring you
get this by walking clockwise to the next `k` distinct nodes, which takes care to skip vnodes of a node
you already picked. Under HRW you already computed a score for every node -- so sort them, and the top
`k` *are* the preference list, ranked, with no extra work and no deduplication:

```console runnable
$ cd /home/learner/lab/hrw
$ python3 -c "
> from hrw import topk
> nodes = [f'n{i}' for i in range(8)]
> for key in ['user:42', 'cart:7', 'photo:99']:
>     print(key, '->', topk(key, nodes, 3))
> "
user:42 -> ['n4', 'n3', 'n1']
cart:7 -> ['n3', 'n2', 'n6']
photo:99 -> ['n0', 'n3', 'n2']
```

Each key gets three distinct nodes in a fixed, deterministic order, and the ordering degrades
gracefully: when the first node dies, every key that preferred it slides to its own second choice, and
those second choices are spread across the cluster for the same reason the orphans were. This is exactly
the preference-list construction Dynamo describes, falling out of the scoring function with nothing
added.

## Weights, in one line

The ring weights a node by giving it more virtual nodes -- a bigger node gets 200 vnodes instead of 100,
so it claims more arcs. HRW weights a node inside the score itself. The standard weighted form, scaling
a uniform draw in `(0, 1)`, is:

```
score(key, node) = -weight(node) / ln(uniform_hash(key, node))
```

A node with twice the weight gets, on average, twice the keys, and the movement guarantee survives
intact because it is still an argmax over independent per-node scores.

```console runnable
$ cd /home/learner/lab/hrw
$ cat > whrw.py <<'PY'
import hashlib, math

def unit(key, node):
    h = int(hashlib.md5(f'{key}|{node}'.encode()).hexdigest(), 16)
    return (h % (10**12) + 1) / (10**12 + 1)   # in (0,1), never 0

def wscore(key, node, weight):
    return -weight / math.log(unit(key, node))

def wowner(key, weights):
    return max(weights, key=lambda n: wscore(key, n, weights[n]))
PY
$ python3 -c "
> from whrw import wowner
> weights = {'big': 2.0, 's1': 1.0, 's2': 1.0}   # big should get ~half
> c = {n: 0 for n in weights}
> for i in range(100000): c[wowner(f'key:{i}', weights)] += 1
> tot = sum(c.values())
> for n in weights: print(n, c[n], f'{c[n]/tot:.3f}')
> "
big 49906 0.499
s1 24991 0.250
s2 25103 0.251
```

`big` lands near half the keys and each small node near a quarter, matching the 2:1:1 weights. There is
no vnode table to resize, no arc arithmetic -- you changed a number in the score.

The cost of all this elegance is the one line you have not been allowed to forget: `owner` scores *every*
node for every key, so a lookup is O(N). For the eight-to-thirty-node clusters where HRW shines that is
nothing. For a cluster of thousands you either accept it, or use the skeleton-based HRW variant that
arranges nodes in a tree and gets back to O(log N) -- which is the point where the ring's O(log V)
lookup starts to look attractive again. HRW trades lookup time for simplicity, perfect balance, cheap
weights and a free replica list. On a modest cluster that is a trade worth making almost every time.

```task
id: hrw-balance-and-movement
title: "Balance HRW, then make a node leave"
goal: |
  Work in /home/learner/lab/hrw/check. The setup drops an hrw.py there with score(key, node),
  owner(key, nodes) and load(nodes, nkeys) exactly as in the lesson.

  Do two measurements over 100000 keys and record them as evidence.

  1. Balance with eight nodes n0..n7. Compute the per-node load with load(), then the ratio of the
     busiest node to the least busy. Record it as the event hrw_balance with a field ratio set to that
     number formatted to three decimals, and a flag even that is yes when the ratio is at most 1.2.

  2. Movement when n3 leaves. Place every key on n0..n7, then on the same set with n3 removed, and count
     the fraction that changed owner. Also count how many keys that were NOT on n3 moved -- it should be
     zero, because the argmax is stable for every key whose winner survived. Record the event
     hrw_move with a field moved set to that fraction to three decimals, a flag small that is yes when
     the fraction is at most 0.2, and a flag stable that is yes when zero keys off n3 moved.

  Assert the invariants: HRW balances evenly without virtual nodes, a node loss moves only a small
  share, and no key whose owner survived was disturbed. The exact numbers are just where this run fell.
folder: /home/learner/lab/hrw/check
setup: |
  mkdir -p /home/learner/lab/hrw/check
  cd /home/learner/lab/hrw/check
  : > /tmp/evidence.jsonl
  cat > hrw.py <<'PY'
  import hashlib
  def score(key, node):
      return int(hashlib.md5(f'{key}|{node}'.encode()).hexdigest(), 16)
  def owner(key, nodes):
      return max(nodes, key=lambda n: score(key, n))
  def load(nodes, nkeys=100000):
      counts = {n: 0 for n in nodes}
      for i in range(nkeys):
          counts[owner(f'key:{i}', nodes)] += 1
      return counts
  PY
hints:
  - "from hrw import owner, load; nodes = [f'n{i}' for i in range(8)]."
  - "ratio = max(c.values()) / min(c.values()) from c = load(nodes)."
  - "For movement, compare owner(k, before) with owner(k, after) where after excludes n3; a key off n3 that moves would break stability."
  - "cap hrw_balance ratio=<r> even=<yes|no>; cap hrw_move moved=<m> small=<yes|no> stable=<yes|no>."
checks:
  - name: "HRW is evenly balanced with no virtual nodes"
    run: assert-evidence hrw_balance --where even=yes && echo ok
    expect: ok
  - name: "Losing a node moves only a small share of keys"
    run: assert-evidence hrw_move --where small=yes && echo ok
    expect: ok
  - name: "No key whose owner survived was moved"
    run: assert-evidence hrw_move --where stable=yes && echo ok
    expect: ok
solution: |
  cd /home/learner/lab/hrw/check
  python3 -c "
  from hrw import owner, load
  import subprocess
  nodes = [f'n{i}' for i in range(8)]
  c = load(nodes)
  ratio = max(c.values()) / min(c.values())
  subprocess.run(['cap','hrw_balance', f'ratio={ratio:.3f}', 'even=' + ('yes' if ratio <= 1.2 else 'no')])
  before = nodes
  after  = [n for n in nodes if n != 'n3']
  moved = offn3 = 0
  for i in range(100000):
      k = f'key:{i}'
      b = owner(k, before); a = owner(k, after)
      if b != a:
          moved += 1
          if b != 'n3': offn3 += 1
  frac = moved / 100000
  subprocess.run(['cap','hrw_move', f'moved={frac:.3f}',
                  'small=' + ('yes' if frac <= 0.2 else 'no'),
                  'stable=' + ('yes' if offn3 == 0 else 'no')])
  "
```

```quiz
id: hrw-placement
question: "In rendezvous (HRW) hashing, how is the owner of a key decided?"
options:
  - text: "Score the key against every node with a hash of the (key, node) pair, and give the key to the node with the highest score"
    correct: true
  - text: "Hash the key onto a ring and walk clockwise to the first node position"
    correct: false
  - text: "Take hash(key) modulo the number of nodes"
    correct: false
  - text: "Give the key to whichever node currently holds the fewest keys"
    correct: false
explain: "HRW computes one pseudo-random score per node that depends on both the key and that node, and takes the argmax. There is no ring, no virtual nodes and no shared structure to maintain. Because each node's score is an independent draw, the scores for one key are N independent random numbers and the key lands on whichever node drew highest, which is what makes the placement both balanced and stable under membership change."
```

```quiz
id: hrw-removal
question: "A node is removed from an N-node HRW cluster. What happens to the keys?"
options:
  - text: "About 1/N of keys move -- exactly those whose highest score belonged to the removed node -- and they spread across all the survivors, each falling to its own second-highest score"
    correct: true
  - text: "About 1/N of keys move, and all of them go to one node, the removed node's successor"
    correct: false
  - text: "Every key is rescored and about (N-1)/N of them change owner"
    correct: false
  - text: "No keys move until a rebalance job reassigns the removed node's range"
    correct: false
explain: "A key only moves if the node that just left was the one holding its maximum score, which is about 1 key in N. Every other key still sees its winner present and does not move. The orphaned keys each fall independently to their own next-highest score, and those second choices are uniform across the survivors, so the departed node's load is scattered evenly over the whole cluster rather than dumped on a single neighbour. That even scatter is the main thing HRW gives that the ring does not."
```

```quiz
id: hrw-replicas
question: "Why does HRW give you a replica preference list almost for free?"
options:
  - text: "Placing a key already computes a score for every node, so sorting those scores descending yields a ranked list of distinct nodes -- the top k are the replicas, in order"
    correct: true
  - text: "HRW stores a precomputed replica table for every key"
    correct: false
  - text: "Each node keeps a copy of its clockwise neighbours, which form the list"
    correct: false
  - text: "The hash function returns k nodes at once"
    correct: false
explain: "The owner is the argmax, but the full sort of scores is a total order over all nodes for that key, and every node is distinct, so the top k are k distinct replicas in a fixed preference order with no deduplication needed. When the first choice fails, every key that preferred it slides to its own second choice, which keeps the fallback spread across the cluster. This is the Dynamo preference-list construction, produced by the scoring function itself."
```

```quiz
id: hrw-cost
question: "What is the cost of HRW compared with a hash ring, and when does it bite?"
options:
  - text: "A lookup scores every node, so it is O(N); on a cluster of thousands that is slow, and you use skeleton-based HRW for O(log N) or prefer the ring's O(log V) lookup"
    correct: true
  - text: "HRW uses far more memory than the ring because it stores all the scores"
    correct: false
  - text: "HRW moves more keys on a membership change, so it costs more bandwidth"
    correct: false
  - text: "HRW cannot support weighted nodes, so heterogeneous clusters cost extra machinery"
    correct: false
explain: "HRW stores nothing and moves the same minimal share as the ring, and it supports weights with a one-line change to the score. Its one real cost is that owner() must score all N nodes per lookup, which is O(N). For the modest clusters where HRW is typically used that is negligible, but for very large N it matters, and the skeleton-based variant arranges nodes in a tree to restore an O(log N) lookup. That crossover is where the ring's logarithmic lookup becomes the more attractive option."
```
