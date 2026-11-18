---
id: the-ring
title: "The ring"
summary: "Mod-N placement is the obvious way to spread keys over nodes and the wrong one, because the moment N changes almost every key lands somewhere new. Consistent hashing fixes this by hashing nodes and keys into one circular space and giving each key to the first node clockwise from it. This lesson builds a hash ring in a few lines of Python, reads the owner of any key with a binary search, and proves ownership is total and matches the clockwise rule for every key."
minutes: 30
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Explain what breaks under mod-N placement the moment the node count changes"
  - "Map nodes and keys into one hash space and define ownership as the first node clockwise"
  - "Build a ring and read the owner of any key with a binary search over node positions"
  - "Prove ownership is total: every key has exactly one owner, and it is the clockwise one"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed., Chapter 7: Partitioning"
    url: https://dataintensive.net/
  - title: "Karger et al., Consistent Hashing and Random Trees (STOC 1997)"
    url: https://dl.acm.org/doi/10.1145/258533.258660
resources:
  - title: "Dynamo: Amazon's Highly Available Key-value Store (SOSP 2007)"
    url: https://dl.acm.org/doi/10.1145/1294261.1294281
    kind: reference
    note: "Where consistent hashing met production, and where the partitioning scheme this part builds toward comes from."
---

You have a set of keys and a set of nodes, and you need a rule that says which node holds which key.
The rule has to be cheap -- every read and every write computes it -- and it has to be agreed on by
everyone, because a client that computes a different owner than the server does will ask the wrong box
and get a miss. The obvious rule is to number the nodes `0..N-1`, hash the key to an integer, and take
the remainder:

```
owner(key) = hash(key) % N
```

This is **mod-N placement**, and it is excellent at exactly one thing: spreading keys evenly while `N`
stays fixed. A good hash function scatters keys uniformly over the integers, so the remainders are
uniform over `0..N-1`, and every node gets its fair share. For a fixed cluster it is hard to beat.

The trouble is that `N` never stays fixed. You add a node when you run low on capacity; you lose one
when a box dies. And `N` is *in the formula*. Change it and you have changed the owner of almost every
key at once, not just the keys that should move to the new node. Go from three nodes to four and a key
that hashed to `17` moves from node `17 % 3 = 2` to node `17 % 4 = 1`; a key that hashed to `18` moves
from `0` to `2`. The remainder is a different function now, and it shuffles the whole deck. The next
lesson measures exactly how much moves; for now hold onto the shape of the problem: mod-N couples the
placement of every key to the count of nodes, so a one-node change triggers a cluster-wide reshuffle.
In a cache that means almost every entry misses at once and the reshuffle becomes a stampede onto the
origin. In a stateful store it means moving nearly all your data to add ten percent of capacity.

## One space for nodes and keys

Consistent hashing breaks the coupling with a single idea: stop numbering the nodes, and instead hash
the nodes into the *same* space as the keys. Pick a large hash space -- say the integers `0` to
`2^32 - 1` -- and bend it into a circle, so that the position after the largest value wraps back to
zero. Hash each node's identity (its name or address) to a point on this circle. Hash each key to a
point on the same circle. Now define ownership geometrically:

> A key is owned by the first node you meet going **clockwise** from the key's position.

That is the whole rule. The node count `N` is nowhere in it. A key's position depends only on the key;
a node's position depends only on the node. Ownership is just "which node sits next, clockwise," and
that is a local question about neighbours on the circle, not a global function of how many nodes exist.

```mermaid
flowchart TB
  K["key at position p"] -->|walk clockwise| N2["next node clockwise<br/>= owner"]
  subgraph RING["hash ring 0 .. 2^32-1 (wraps)"]
    N1["node A @ 0.1B"]
    N2["node B @ 0.9B"]
    N3["node C @ 2.7B"]
  end
  N1 -.->|arc A owns| N2
  N2 -.->|arc B owns| N3
  N3 -.->|arc C owns, wraps past 0| N1
```

Each node owns the arc that ends at its own position: everything from the previous node (exclusive)
clockwise up to and including itself. Because the space wraps, the node with the smallest position owns
the arc that runs off the top of the circle and back around through zero. Add a node and it drops onto
one point of the circle and claims just the slice between itself and its clockwise neighbour -- a slice
carved out of exactly one existing node's arc. Every other arc is untouched, so every other key stays
put. That locality is the entire payoff, and it falls straight out of defining ownership by adjacency
instead of by remainder.

## Build it

The ring is a sorted list of node positions and a binary search. Hash with something stable across
runs -- Python's built-in `hash()` is salted per process, so use `hashlib` or two runs will disagree
about where a node sits:

```console runnable
$ mkdir -p /home/learner/lab/ring && cd /home/learner/lab/ring
$ cat > ring.py <<'PY'
import hashlib, bisect

RING = 2**32  # positions 0 .. 2^32-1, wrapping

def h(s):
    return int(hashlib.md5(s.encode()).hexdigest(), 16) % RING

class Ring:
    def __init__(self, nodes):
        # one point per node, sorted by position
        self.ring = sorted((h(n), n) for n in nodes)
        self.positions = [p for p, _ in self.ring]

    def owner(self, key):
        # first node clockwise from the key's position, wrapping at the top
        i = bisect.bisect_right(self.positions, h(key)) % len(self.ring)
        return self.ring[i][1]

    def owner_bruteforce(self, key):
        # the definition, the slow way: smallest clockwise distance
        p = h(key)
        best, bestd = None, RING + 1
        for pos, node in self.ring:
            d = (pos - p) % RING  # clockwise distance from key to node
            if d < bestd:
                bestd, best = d, node
        return best
PY
$ echo wrote ring.py
wrote ring.py
```

`bisect_right` finds where the key's position would be inserted among the sorted node positions; the
node to its right (clockwise) is the owner, and `% len` wraps the search off the top of the circle back
to the first node. That is an `O(log N)` lookup, which matters because every request runs it. The
`owner_bruteforce` method is the definition written out longhand -- the node with the smallest clockwise
distance -- and we keep it only to check the fast version against it.

Read off some owners:

```console runnable
$ cd /home/learner/lab/ring
$ python3 -c "
> from ring import Ring
> r = Ring(['nodeA','nodeB','nodeC'])
> for k in ['user:42','user:1001','cart:7','session:xyz']:
>     print(k, '->', r.owner(k))
> "
user:42 -> nodeC
user:1001 -> nodeB
cart:7 -> nodeB
session:xyz -> nodeB
```

The assignment looks arbitrary, and it is -- it is wherever the hash dropped each key -- but it is
*stable*. Run it again and every key maps to the same node, on any machine, because the hash is fixed
and the node positions are fixed. That reproducibility is what lets a client and a server independently
compute the same owner without talking to each other.

## Prove the invariant

The property worth checking is not any particular assignment -- those are just hash outputs -- but that
the fast `owner` always agrees with the clockwise definition, and that every key gets exactly one owner.
Loop over a few thousand keys, compare the two methods, and record the result as evidence. `cap` writes
one JSON line per call to `/tmp/evidence.jsonl`, the course's way of pinning down a result so a check
asserts against a stable record rather than recomputing in a race:

```console runnable
$ cd /home/learner/lab/ring
$ : > /tmp/evidence.jsonl
$ python3 -c "
> from ring import Ring
> import subprocess
> r = Ring(['nodeA','nodeB','nodeC'])
> for i in range(3000):
>     k = f'key:{i}'
>     ok = 1 if r.owner(k) == r.owner_bruteforce(k) else 0
>     subprocess.run(['cap','assign','key='+k,'ok='+str(ok)])
> "
$ assert-evidence assign --min 3000
assert-evidence ok: event=assign matches=3000
$ assert-evidence assign --where ok=0 --count 0
assert-evidence ok: event=assign where=ok=0 matches=0
```

The first assertion says every key was placed; the second says none of them violated the clockwise rule
-- zero mismatches between the binary search and the definition. That `--count 0` is the invariant: not
"key 42 lives on node B" (a hash accident) but "the fast lookup computes the clockwise owner for every
key, always." The practice task has you reproduce this and add the second half of the invariant: that
ownership is total, every key resolved to exactly one of the real nodes.

```task
id: ring-ownership-total
title: "Every key has one owner, and it is the clockwise one"
goal: |
  Work in /home/learner/lab/ring/check. The setup drops a ring.py there with a Ring class over the
  three nodes nodeA, nodeB, nodeC. It gives you owner (a binary search) and owner_bruteforce (the
  clockwise definition, the slow way).

  For 5000 keys named key:0 through key:4999, record one evidence line per key for the event place,
  carrying the key, the owner the binary search returned, and a flag match that is 1 when owner equals
  owner_bruteforce for that key and 0 otherwise.

  The point is the invariant, not the assignments: prove the fast lookup agrees with the definition for
  every key (no mismatches), and that every owner it returned is one of the three real nodes (ownership
  is total -- nothing fell off the ring).

  Capture each result with cap rather than having the checks recompute, so the checks assert a stable
  record.
folder: /home/learner/lab/ring/check
setup: |
  mkdir -p /home/learner/lab/ring/check
  cd /home/learner/lab/ring/check
  : > /tmp/evidence.jsonl
  cat > ring.py <<'PY'
  import hashlib, bisect
  RING = 2**32
  def h(s):
      return int(hashlib.md5(s.encode()).hexdigest(), 16) % RING
  class Ring:
      def __init__(self, nodes):
          self.ring = sorted((h(n), n) for n in nodes)
          self.positions = [p for p, _ in self.ring]
      def owner(self, key):
          i = bisect.bisect_right(self.positions, h(key)) % len(self.ring)
          return self.ring[i][1]
      def owner_bruteforce(self, key):
          p = h(key); best, bestd = None, RING + 1
          for pos, node in self.ring:
              d = (pos - p) % RING
              if d < bestd:
                  bestd, best = d, node
          return best
  PY
hints:
  - "Build the ring once: `r = Ring(['nodeA','nodeB','nodeC'])`, then loop `key:0`..`key:4999`."
  - "Per key: `match = 1 if r.owner(k) == r.owner_bruteforce(k) else 0`, and a `real` flag that is 1 when `r.owner(k)` is in the node set."
  - "Record with `cap place key=... owner=... match=... real=...` (shell: `subprocess.run(['cap','place','key='+k,'owner='+o,'match='+str(m),'real='+str(x))])`)."
  - "assert-evidence place --where match=0 --count 0 asserts no mismatches; --count 0 means exactly zero."
checks:
  - name: "All 5000 keys were placed"
    run: assert-evidence place --min 5000 && echo ok
    expect: ok
  - name: "The binary search matched the clockwise definition for every key"
    run: assert-evidence place --where match=0 --count 0 && echo ok
    expect: ok
  - name: "Every key resolved to a real node (ownership is total)"
    run: assert-evidence place --where real=0 --count 0 && echo ok
    expect: ok
solution: |
  cd /home/learner/lab/ring/check
  python3 -c "
  from ring import Ring
  import subprocess
  nodes = ['nodeA','nodeB','nodeC']
  r = Ring(nodes)
  nodeset = set(nodes)
  for i in range(5000):
      k = f'key:{i}'
      o = r.owner(k)
      m = 1 if o == r.owner_bruteforce(k) else 0
      x = 1 if o in nodeset else 0
      subprocess.run(['cap','place','key='+k,'owner='+o,'match='+str(m),'real='+str(x)])
  "
```

The ring gives you placement that only a local neighbour change can disturb, which is the property the
whole part is built on. But a plain ring with one point per node has a flaw the next lesson tackles:
three random points cut the circle into three arcs of wildly different sizes, so the load is even only
on average and lumpy in practice. Virtual nodes fix that, and let you weight nodes by capacity while
you are at it.

```quiz
id: ring-modn-break
question: "Under mod-N placement, you add one node to a cluster of 3, going to N=4. What happens to the keys?"
options:
  - text: "Almost every key changes owner, because the remainder hash(key) % N is a different function once N changes, not just the keys that belong on the new node"
    correct: true
  - text: "Only the keys that should move to the new node change owner; the rest stay where they were"
    correct: false
  - text: "Nothing moves until you manually rebalance, because mod-N placement is stable across N"
    correct: false
  - text: "Exactly one quarter of the keys move, since the new node should hold 1/4 of them"
    correct: false
explain: "N is inside the formula, so changing it changes the owner of nearly every key at once -- a key that hashed to 17 goes from 17%3=2 to 17%4=1, a key that hashed to 18 goes from 0 to 2, and so on across the whole key space. That is the defect consistent hashing exists to remove: mod-N couples every key's placement to the node count, so a one-node change reshuffles the entire cluster instead of moving only the keys the new node should hold."
```

```quiz
id: ring-ownership
question: "On a hash ring, how is the owner of a key defined?"
options:
  - text: "The first node encountered going clockwise from the key's position on the ring, wrapping past the top back to zero"
    correct: true
  - text: "The node whose hash value is numerically closest to the key's hash value, in either direction"
    correct: false
  - text: "The node with the smallest hash value, since it is the ring's starting point"
    correct: false
  - text: "hash(key) modulo the number of nodes, read off the sorted node list"
    correct: false
explain: "Ownership is adjacency on the circle: walk clockwise from the key and the first node you hit owns it, and because the space wraps, keys past the last node belong to the first node around through zero. This is a local question about neighbours, not a global function of the node count, which is exactly why adding a node disturbs only the one arc next to it. 'Numerically closest in either direction' is a different, non-wrapping rule that would split arcs the wrong way; mod-N is the scheme we just abandoned."
```

```quiz
id: ring-stable-hash
question: "Why does the ring code hash node and key names with hashlib.md5 rather than Python's built-in hash()?"
options:
  - text: "Built-in hash() is randomly salted per process, so node and key positions would differ between runs and between the client and server, who must independently agree on owners"
    correct: true
  - text: "md5 is faster than the built-in hash for short strings, which matters on the per-request lookup path"
    correct: false
  - text: "Built-in hash() cannot hash strings, only integers and tuples"
    correct: false
  - text: "md5 returns a value already in the range 0 to 2^32, so no modulo is needed"
    correct: false
explain: "Consistent hashing only works if everyone computes the same positions without coordinating, so the hash must be stable across processes and machines. CPython salts hash() per interpreter start for security, so the same string lands in different places on different runs -- fatal for a ring, where the client and the server must agree on who owns a key. A fixed digest like md5 (we still take it modulo RING to fold it into the space) gives the same position everywhere, every time; speed and range are not the reason."
```
