---
id: why-not-mod-n
title: "Why not mod N"
summary: "This is the lesson that puts a number on the whole scheme. When a node joins, mod-N placement moves almost every key -- about N/(N+1) of them -- because the owner function itself changes. The ring moves only the keys that now fall to the new node, about 1/(N+1) of them, and leaves the rest where they were. You measure both over the same keys and the same join, and watch the gap: a cluster-wide reshuffle versus a single node's worth of movement."
minutes: 28
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Derive why mod-N moves about N/(N+1) of all keys when one node joins"
  - "Explain why the ring moves only about 1/(N+1) of keys, and that only to the new node"
  - "Measure the fraction of keys that change owner under each scheme for the same join"
  - "Connect the fraction moved to its real cost: cache stampedes and data migration"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed., Chapter 7: Partitioning"
    url: https://dataintensive.net/
  - title: "Karger et al., Consistent Hashing and Random Trees (STOC 1997)"
    url: https://dl.acm.org/doi/10.1145/258533.258660
resources:
  - title: "Dynamo: Amazon's Highly Available Key-value Store (SOSP 2007)"
    url: https://dl.acm.org/doi/10.1145/1294261.1294281
    kind: reference
    note: "The property measured here -- minimal movement on membership change -- is why Dynamo-style stores adopted consistent hashing."
---

Every lesson so far has asserted the headline property -- the ring moves only a fraction of keys when a
node joins -- without measuring it. This lesson measures it, against the scheme it beats, so the claim
stops being a slogan and becomes a number you can defend in a design review.

## The mod-N arithmetic

Under mod-N, a key's owner is `hash(key) % N`. Add a node and the cluster is `N+1`, so the owner becomes
`hash(key) % (N+1)`. A key stays put only if those two remainders happen to be equal, and for a hash
spread uniformly over the integers that is a coincidence. Picture the keys laid out by their hash value:
the first function cycles `0,1,...,N-1,0,1,...` and the second cycles `0,1,...,N,0,1,...`. The two
sequences agree only at the very start of each, before they drift out of phase, and the fraction where
they still agree is about `1/(N+1)`. So the fraction that **moves** is about:

```
fraction moved (mod-N) ~= N / (N+1)
```

With `N = 8`, that is `8/9`, nearly ninety percent of all keys relocating to add one node. And it is
worse than the number suggests, because the keys do not move to the new node -- they move *everywhere*.
A key that was on node 2 might now be on node 5; the new node is just one of `N+1` destinations the
reshuffle scatters keys across. There is no small set of transfers you can plan; the placement function
was replaced wholesale.

## The ring arithmetic

On the ring, adding a node means hashing it to one position (or, with virtual nodes, to `V` positions)
and dropping it onto the circle. It claims the arc between itself and its clockwise neighbour -- an arc
that used to belong to that one neighbour. The keys in that arc move to the new node. **Every other arc
is unchanged**, so every other key keeps its owner. The new node, arriving on an even ring, claims about
one node's worth of space, which is a `1/(N+1)` share of the circle:

```
fraction moved (ring) ~= 1 / (N+1)
```

With `N = 8` that is about `1/9`, roughly eleven percent -- and all of it moving *to the new node*, from
the one or few neighbours it landed next to. That is a migration you can actually run: a bounded set of
keys, a known destination, no disturbance to the rest of the cluster.

```mermaid
flowchart TB
  J["add one node to a cluster of N"] --> Q{which scheme?}
  Q -->|mod-N| M["owner = hash % N becomes hash % N+1<br/>~ N/(N+1) of keys move,<br/>scattered everywhere"]
  Q -->|ring| R["new node claims one arc<br/>~ 1/(N+1) of keys move,<br/>only to the new node"]
```

The two fractions are near mirror images: `N/(N+1)` against `1/(N+1)`. Mod-N moves the complement of
what the ring moves. As the cluster grows the ring gets *better* -- a join touches a smaller and smaller
share -- while mod-N stays pinned near one, moving essentially everything no matter how large `N` is.

## Measure both

Count it directly. Hash a hundred thousand keys, record each key's owner before the join and after, and
tally what changed. Do it for both schemes over the same keys and the same join, `8` nodes to `9`:

```console runnable
$ mkdir -p /home/learner/lab/modn && cd /home/learner/lab/modn
$ cat > move.py <<'PY'
import hashlib, bisect
RING = 2**32

def h(s):
    return int(hashlib.md5(s.encode()).hexdigest(), 16) % RING

# --- mod-N placement ---
def modn_owner(key, nodes):
    return nodes[h(key) % len(nodes)]

# --- ring placement, with virtual nodes for an even spread ---
def build_ring(nodes, vnodes=100):
    pts = sorted((h(f'{n}#{i}'), n) for n in nodes for i in range(vnodes))
    return pts, [p for p, _ in pts]

def ring_owner(key, ring, positions):
    i = bisect.bisect_right(positions, h(key)) % len(ring)
    return ring[i][1]

def fraction_moved(nkeys=100000):
    before = [f'n{i}' for i in range(8)]
    after  = [f'n{i}' for i in range(9)]   # one node joins

    # mod-N: compare owner before vs after
    moved = sum(1 for i in range(nkeys)
                if modn_owner(f'key:{i}', before) != modn_owner(f'key:{i}', after))
    modn = moved / nkeys

    # ring: same comparison
    rb, pb = build_ring(before)
    ra, pa = build_ring(after)
    moved = sum(1 for i in range(nkeys)
                if ring_owner(f'key:{i}', rb, pb) != ring_owner(f'key:{i}', ra, pa))
    ring = moved / nkeys
    return modn, ring
PY
$ echo wrote move.py
wrote move.py
```

```console runnable
$ cd /home/learner/lab/modn
$ python3 -c "
> from move import fraction_moved
> modn, ring = fraction_moved()
> print(f'mod-N moved {modn:.3f}  (~ N/(N+1) = 0.889)')
> print(f'ring  moved {ring:.3f}  (~ 1/(N+1) = 0.111)')
> "
mod-N moved 0.888  (~ N/(N+1) = 0.889)
ring  moved 0.116  (~ 1/(N+1) = 0.111)
```

Mod-N lands near `0.89`, the ring near `0.11`, almost exactly the arithmetic predicted. The ring moved
roughly an eighth of what mod-N moved, and -- the part the number hides -- it moved it all to the one
new node, while mod-N scattered its nine-tenths across the whole cluster.

Record both fractions and let the checks assert the invariant that separates the schemes:

```console runnable
$ cd /home/learner/lab/modn
$ : > /tmp/evidence.jsonl
$ python3 -c "
> from move import fraction_moved
> import subprocess
> modn, ring = fraction_moved()
> subprocess.run(['cap','remap_modn', f'moved={modn:.3f}', 'big=' + ('yes' if modn >= 0.5 else 'no')])
> subprocess.run(['cap','remap_ring', f'moved={ring:.3f}',
>                 'small=' + ('yes' if ring <= 0.2 else 'no'),
>                 'beats_modn=' + ('yes' if ring < modn else 'no')])
> "
$ cat /tmp/evidence.jsonl
{"t":1794617611940,"event":"remap_modn","moved":0.888,"big":"yes"}
{"t":1794617611943,"event":"remap_ring","moved":0.116,"small":"yes","beats_modn":"yes"}
```

## Why the fraction is the cost

The fraction moved is not an abstract tidiness metric; it is the blast radius of a membership change,
and it bills you in two different currencies depending on what the ring is in front of.

In a **cache** -- the setting of the original 1997 paper -- a key that moves is a key that misses. Move
ninety percent of keys with a mod-N resize and ninety percent of your cache evaporates in an instant,
and every one of those misses falls through to the origin at the same moment. The resize you did to add
capacity triggers a stampede that can take down the thing you were trying to protect. Move eleven
percent and you take an eleven-percent miss blip, on one node's worth of keys, and the origin barely
notices.

In a **stateful store**, a key that moves is bytes copied over the network before the new placement is
safe to serve. Mod-N's reshuffle means copying almost your entire dataset to grow the cluster by one
node -- hours of migration, and a window where placement is in flux. The ring copies one node's worth of
data to one destination, which is the smallest migration that adding a node could possibly require: you
have to put *something* on the new node, and the ring moves only that.

That is the case for consistent hashing in one line: it makes the cost of a membership change
proportional to the change, not to the size of the cluster. The task has you prove the gap directly.

```task
id: modn-vs-ring-movement
title: "Count the keys that move when a node joins"
goal: |
  Work in /home/learner/lab/modn/check. The setup drops a move.py there with a fraction_moved() helper
  that hashes 100000 keys, places them on 8 nodes and then on 9 (one node joining), and returns a pair
  (modn, ring): the fraction of keys that changed owner under mod-N placement and under the ring (with
  virtual nodes).

  Call it once and record two evidence lines:

    - remap_modn with field moved set to the mod-N fraction and a flag big that is yes when that
      fraction is at least 0.5.
    - remap_ring with field moved set to the ring fraction, a flag small that is yes when that fraction
      is at most 0.2, and a flag beats_modn that is yes when the ring moved a smaller fraction than
      mod-N.

  Assert the invariant: mod-N moves most of the keys, the ring moves few of them, and the ring moves
  strictly fewer than mod-N. Those hold for any uniform hash; the exact fractions are just where this
  one fell.
folder: /home/learner/lab/modn/check
setup: |
  mkdir -p /home/learner/lab/modn/check
  cd /home/learner/lab/modn/check
  : > /tmp/evidence.jsonl
  cat > move.py <<'PY'
  import hashlib, bisect
  RING = 2**32
  def h(s):
      return int(hashlib.md5(s.encode()).hexdigest(), 16) % RING
  def modn_owner(key, nodes):
      return nodes[h(key) % len(nodes)]
  def build_ring(nodes, vnodes=100):
      pts = sorted((h(f'{n}#{i}'), n) for n in nodes for i in range(vnodes))
      return pts, [p for p, _ in pts]
  def ring_owner(key, ring, positions):
      i = bisect.bisect_right(positions, h(key)) % len(ring)
      return ring[i][1]
  def fraction_moved(nkeys=100000):
      before = [f'n{i}' for i in range(8)]
      after  = [f'n{i}' for i in range(9)]
      moved = sum(1 for i in range(nkeys)
                  if modn_owner(f'key:{i}', before) != modn_owner(f'key:{i}', after))
      modn = moved / nkeys
      rb, pb = build_ring(before)
      ra, pa = build_ring(after)
      moved = sum(1 for i in range(nkeys)
                  if ring_owner(f'key:{i}', rb, pb) != ring_owner(f'key:{i}', ra, pa))
      ring = moved / nkeys
      return modn, ring
  PY
hints:
  - "`from move import fraction_moved`; `modn, ring = fraction_moved()`."
  - "cap remap_modn moved=<modn> big=<yes if modn>=0.5 else no>."
  - "cap remap_ring moved=<ring> small=<yes if ring<=0.2 else no> beats_modn=<yes if ring<modn else no>."
  - "Format the fractions, e.g. f'moved={modn:.3f}', so the recorded value is clean."
checks:
  - name: "mod-N moved most of the keys (at least half)"
    run: assert-evidence remap_modn --where big=yes && echo ok
    expect: ok
  - name: "The ring moved only a small fraction (at most a fifth)"
    run: assert-evidence remap_ring --where small=yes && echo ok
    expect: ok
  - name: "The ring moved strictly fewer keys than mod-N"
    run: assert-evidence remap_ring --where beats_modn=yes && echo ok
    expect: ok
solution: |
  cd /home/learner/lab/modn/check
  python3 -c "
  from move import fraction_moved
  import subprocess
  modn, ring = fraction_moved()
  subprocess.run(['cap','remap_modn', f'moved={modn:.3f}', 'big=' + ('yes' if modn >= 0.5 else 'no')])
  subprocess.run(['cap','remap_ring', f'moved={ring:.3f}',
                  'small=' + ('yes' if ring <= 0.2 else 'no'),
                  'beats_modn=' + ('yes' if ring < modn else 'no')])
  "
```

You now have the ring whole: placement by clockwise ownership, virtual nodes to even it out and weight
it, and a measured guarantee that a membership change costs only a membership change's worth of
movement. The next module takes the obvious follow-up question -- when keys do have to move, how do you
move them while still serving reads and writes -- and turns rebalancing itself into the subject.

```quiz
id: wn-modn-fraction
question: "A cluster uses mod-N placement with 8 nodes. You add one node, going to 9. Roughly what fraction of keys change owner, and where do they go?"
options:
  - text: "About 8/9 of keys move, and they scatter across all nodes, because hash % 8 and hash % 9 are different functions that agree only about 1 in 9 of the time"
    correct: true
  - text: "About 1/9 of keys move, all to the new node, since the new node should hold 1/9 of the data"
    correct: false
  - text: "About 1/8 of keys move, since each existing node gives up an equal slice to the newcomer"
    correct: false
  - text: "No keys move until the next rebalance job runs, because mod-N placement is stable"
    correct: false
explain: "The owner function is hash % N, so changing N from 8 to 9 replaces the function. The two remainder sequences agree only about 1 in 9 of the time, so about 8/9 of keys land on a different node -- and not on the new node specifically, but scattered across all nine, because every key is re-evaluated against the new modulus. That scatter is why mod-N has no bounded migration plan: there is no small set of transfers, the whole placement was swapped out."
```

```quiz
id: wn-ring-fraction
question: "The same cluster uses a hash ring (with virtual nodes) and goes from 8 nodes to 9. What moves?"
options:
  - text: "About 1/9 of keys move, and only to the new node, because it claims the arcs it landed on and every other arc is untouched"
    correct: true
  - text: "About 8/9 of keys move, the same as mod-N, since adding a node always disturbs the whole ring"
    correct: false
  - text: "Nothing moves, because virtual nodes let the new node share ownership without taking keys"
    correct: false
  - text: "Exactly half the keys move, split between the new node and its clockwise neighbour"
    correct: false
explain: "The new node drops onto its positions and claims the arcs between itself and its clockwise neighbours -- about one node's worth of the circle, or 1/(N+1). The keys in those arcs move to the new node; every other arc, and so every other key, is undisturbed. That is the mirror image of mod-N: the ring moves about 1/(N+1) while mod-N moves about N/(N+1), and the ring's movement is bounded, has a known destination, and shrinks as the cluster grows."
```

```quiz
id: wn-cost
question: "Why does the fraction of keys moved matter so much when the ring sits in front of a cache?"
options:
  - text: "A moved key is a cache miss, so a mod-N resize that moves ~90% of keys drops ~90% of the cache at once and stampedes the origin, while the ring's ~10% is a small, survivable blip"
    correct: true
  - text: "Moved keys corrupt the cache, so fewer moves means fewer corrupted entries to repair"
    correct: false
  - text: "The cache cannot serve any requests while keys are moving, so a bigger move means a longer total outage"
    correct: false
  - text: "Cache keys never move; the fraction only matters for stateful stores that copy bytes"
    correct: false
explain: "When placement changes, a key whose owner changed is no longer found where it is cached, so it misses and falls through to the origin. Mod-N moving ~90% of keys means ~90% of the cache effectively vanishes in an instant, and all those misses hit the origin together -- the resize meant to add capacity triggers a stampede. The ring moving ~10% means a ~10% miss blip confined to one node's keys. Entries are not corrupted and the cache keeps serving throughout; the cost is purely the burst of misses, which is proportional to the fraction moved."
```
