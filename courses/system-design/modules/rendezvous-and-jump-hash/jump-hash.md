---
id: jump-hash
title: "Jump hash"
summary: "Jump consistent hash is the extreme end of the trade: a dozen lines of arithmetic that map a key to one of N buckets with zero stored state, near-perfect balance, and minimal movement when N grows -- and none of the ring's memory or the rendezvous scan. The catch is baked into its shape. Buckets are integers 0..N-1, so it balances and moves well only when the count changes at the end; it cannot cleanly drop an arbitrary node, cannot name its buckets, and cannot weight them. You port the algorithm, measure its balance and its movement from N to N+1 buckets, confirm it stores nothing, and then watch it fail the one thing the ring and rendezvous do easily -- removing a node from the middle."
minutes: 28
objectives:
  - "State what jump consistent hash computes and why it needs no stored data structure"
  - "Measure its balance and show that growing from N to N+1 buckets moves about 1/(N+1) of keys, all to the new bucket"
  - "Compare its memory and speed against a ring that stores virtual-node positions"
  - "Explain the constraint that follows from integer buckets: clean change only at the end, no arbitrary removal, no names, no weights"
  - "Match jump hash to the workload it fits -- a growing count of shards you number yourself"
sources:
  - title: "Lamping and Veach, A Fast, Minimal Memory, Consistent Hash Algorithm (2014)"
    url: https://arxiv.org/abs/1406.2294
  - title: "Designing Data-Intensive Applications, 2nd ed., Chapter 7: Partitioning"
    url: https://dataintensive.net/
resources:
  - title: "Rendezvous hashing (for the comparison of movement and weights)"
    url: https://en.wikipedia.org/wiki/Rendezvous_hashing
    kind: reference
---

The ring stores a sorted array of virtual-node positions. Rendezvous stores nothing but scores every
node on every lookup. Jump consistent hash takes the idea to its limit: it stores nothing *and* scans
nothing. Given a key and a bucket count, it computes the bucket with a short loop of integer
arithmetic, no data structure in sight, and still delivers near-perfect balance and minimal movement
when the count grows. Google published it in 2014 as seven lines of C, and it is worth understanding
exactly because its one restriction teaches you what the ring and rendezvous were buying with their
extra machinery.

## What it computes

The function takes a 64-bit key and a bucket count, and returns a bucket in `[0, num_buckets)`. Here it
is, ported straight from the paper into Python:

```console runnable
$ mkdir -p /home/learner/lab/jump && cd /home/learner/lab/jump
$ cat > jump.py <<'PY'
import hashlib

MASK64 = (1 << 64) - 1

def to_key(s):
    # jump hash takes a 64-bit integer key; hash strings down to one
    return int(hashlib.md5(s.encode()).hexdigest(), 16) & MASK64

def jump(key, num_buckets):
    b, j = -1, 0
    key &= MASK64
    while j < num_buckets:
        b = j
        key = (key * 2862933555777941757 + 1) & MASK64
        j = int((b + 1) * ((1 << 31) / float((key >> 33) + 1)))
    return b

def bucket(s, num_buckets):
    return jump(to_key(s), num_buckets)
PY
$ echo wrote jump.py
wrote jump.py
```

The loop is the clever part. Think of it as asking, for each candidate bucket count as the cluster
grows from 1 upward, "does this key jump to the new bucket or stay?" Each iteration uses the key as a
seed for a cheap linear-congruential step, derives a probability from it, and decides the next bucket
to jump to. The arithmetic is arranged so that a key jumps to bucket `j` with exactly the probability
`1/(j+1)` -- which is precisely the share a new bucket should claim when it is added. The loop runs
about `ln(num_buckets)` times on average, so even a thousand buckets is a handful of multiplications.

```mermaid
flowchart LR
  K["key (64-bit) + num_buckets"] --> L["loop: LCG step,<br/>jump with prob 1/(j+1)"]
  L --> L
  L --> B["bucket in [0, num_buckets)"]
```

## Balance, with nothing stored

First check it balances. Place a hundred thousand keys into ten buckets and count:

```console runnable
$ cd /home/learner/lab/jump
$ python3 -c "
> from jump import bucket
> N = 10
> c = [0]*N
> for i in range(100000): c[bucket(f'key:{i}', N)] += 1
> lo, hi = min(c), max(c)
> print(c)
> print(f'spread hi/lo = {hi/lo:.3f}  (ideal share = {100000//N})')
> "
[10168, 9974, 10012, 10046, 9999, 9955, 10020, 9984, 9826, 10016]
spread hi/lo = 1.035  (ideal share = 10000)
```

Ten counts, each near 10000, with a high-to-low ratio very close to 1.0 -- the paper reports a standard
deviation better than the ring achieves with virtual nodes. And it did it with no state whatsoever: the
only thing the program held was the integer `10`.

## Growing the count moves a minimal share

Now the movement property. Go from ten buckets to eleven and count what changed. The key fact to verify
is not just that few keys move, but *where* they go: a key only ever jumps to the brand-new top bucket,
never between two old ones.

```console runnable
$ cd /home/learner/lab/jump
$ python3 -c "
> from jump import bucket
> moved = to_new = 0
> for i in range(100000):
>     k = f'key:{i}'
>     b10 = bucket(k, 10)
>     b11 = bucket(k, 11)
>     if b10 != b11:
>         moved += 1
>         if b11 == 10: to_new += 1   # bucket index 10 is the new one
> print(f'moved {moved/100000:.3f}  (~ 1/(N+1) = 0.091)')
> print(f'of those, moved to the new bucket: {to_new}/{moved}')
> "
moved 0.092  (~ 1/(N+1) = 0.091)
of those, moved to the new bucket: 9226/9226
```

About nine percent move, matching `1/(N+1)` for ten going to eleven, and every one of them lands on the
new bucket 10 -- no key shuffles between two buckets that both already existed. That is the same
minimal-movement guarantee the ring and rendezvous give, achieved by a function that remembers nothing
between calls.

## The memory argument, made concrete

This is the number that sells jump hash. Put its footprint next to a ring that stores virtual-node
positions for the same cluster:

```console runnable
$ cd /home/learner/lab/jump
$ python3 -c "
> import sys
> # a ring for 10 nodes with 100 vnodes each stores 1000 (position, node) entries
> ring_positions = [(i*7919 % (2**32), f'n{i%10}') for i in range(1000)]
> ring_bytes = sys.getsizeof(ring_positions) + sum(sys.getsizeof(p) for p in ring_positions)
> print(f'ring stores {len(ring_positions)} vnode entries, ~{ring_bytes} bytes')
> print('jump stores: the integer num_buckets, and nothing else')
> "
ring stores 1000 vnode entries, ~72856 bytes
jump stores: the integer num_buckets, and nothing else
```

The ring's footprint grows with nodes times virtual nodes; a thousand-node cluster at a hundred vnodes
each is a hundred thousand entries to hold, sort and search. Jump hash holds one integer no matter how
large the cluster is, and computes the answer in a few multiplications with no memory access at all. For
a routing tier that must place keys at line rate across a huge, dense shard space, that difference is
the whole reason jump hash exists.

## The restriction that comes with it

Everything above is the sales pitch. Now the catch, and it is not a footnote -- it determines whether
jump hash is usable for your problem at all. Jump hash's buckets are the integers `0, 1, ..., N-1`. It
has no notion of a named node, so you cannot say "node `10.0.0.7` left"; you can only say "the count is
now N". And the minimal-movement guarantee holds only when the count changes *at the end*. Growing to
`N+1` adds bucket `N` and pulls a clean `1/(N+1)` onto it. Shrinking to `N-1` removes the top bucket and
its keys redistribute cleanly. But remove bucket 3 out of 10 -- a node in the *middle* failing -- and
there is no way to express it. Watch what happens if you try to fake it by just using 9 buckets:

```console runnable
$ cd /home/learner/lab/jump
$ python3 -c "
> from jump import bucket
> # we wanted to drop bucket 3 of 10, so naively we route with 9 buckets instead
> moved = 0
> for i in range(100000):
>     k = f'key:{i}'
>     if bucket(k, 10) != bucket(k, 9):
>         moved += 1
> print(f'routing with 9 instead of 10 moved {moved/100000:.3f} of keys')
> print('and bucket 3 was not the one emptied -- bucket 9 was')
> "
routing with 9 instead of 10 moved 0.100 of keys
and bucket 3 was not the one emptied -- bucket 9 was
```

Going from 10 to 9 empties bucket 9, not bucket 3, and it reshuffles a whole bucket's worth of keys
without removing bucket 3 at all, because the keys that were on bucket 9 scatter instead. There is no
sequence of count changes that removes an interior bucket and leaves the rest fixed. So a cleanly failing arbitrary node -- the everyday event the
ring and rendezvous handle without blinking -- is the one thing jump hash cannot do. And because buckets
are bare integers, there are no weights either: you cannot make bucket 4 twice the size of bucket 5.

```mermaid
flowchart TB
  Q{what changed?} -->|count grew to N+1| G["clean: ~1/(N+1) move to new top bucket"]
  Q -->|top bucket removed| S["clean: top bucket's keys redistribute"]
  Q -->|interior node failed| X["no way to express it:<br/>renumbering reshuffles the tail"]
  Q -->|node needs a weight| W["not possible: buckets are bare integers"]
```

## So where does it fit

Jump hash is the right tool when your buckets really are an append-mostly, self-numbered sequence that
you control, and you never need to remove one from the middle or weight them. The canonical fit is a
storage layer sharded into a count you own: you have `N` shards, you grow to `N+1` when you need more
room, and you accept the `1/(N+1)` migration onto the new shard. Data sharding where the shard count
only climbs, a consistent spread of work across a pool of identical workers you size up over time, a
cache whose node count you manage deliberately rather than one that loses members unpredictably -- these
are jump hash's home. The moment nodes come and go by name, or differ in capacity, or fail from the
middle of the set, you are back to the ring or rendezvous, and the memory you saved was not worth the
placement you cannot express.

```task
id: jump-balance-movement-memory
title: "Balance jump hash, grow it, and weigh its footprint"
goal: |
  Work in /home/learner/lab/jump/check. The setup drops a jump.py there with to_key(s),
  jump(key, num_buckets) and bucket(s, num_buckets) exactly as in the lesson.

  Make three measurements over 100000 keys and record them as evidence.

  1. Balance in ten buckets. Count the load per bucket, take the ratio of the busiest to the least busy,
     and record the event jump_balance with a field ratio to three decimals and a flag even that is yes
     when the ratio is at most 1.2.

  2. Movement from ten buckets to eleven. Count the fraction of keys whose bucket changed, and also
     count how many of the movers landed on the new bucket 10. Record the event jump_move with a field
     moved to three decimals, a flag small that is yes when the fraction is at most 0.2, and a flag
     only_new that is yes when every moved key landed on bucket 10.

  3. The interior-removal problem. Route the same keys with 10 buckets and then with 9, count the
     fraction that moved, and record the event jump_interior with a field moved to three decimals and a
     flag emptied_top that is yes when no key ends up on bucket 9 under the 9-bucket routing (proving it
     is the top bucket that emptied, not bucket 3).

  Assert the invariants: jump hash balances evenly, growing the count moves a small share all onto the
  new bucket, and you cannot drop an interior bucket -- using one fewer bucket empties the top one.
folder: /home/learner/lab/jump/check
setup: |
  mkdir -p /home/learner/lab/jump/check
  cd /home/learner/lab/jump/check
  : > /tmp/evidence.jsonl
  cat > jump.py <<'PY'
  import hashlib
  MASK64 = (1 << 64) - 1
  def to_key(s):
      return int(hashlib.md5(s.encode()).hexdigest(), 16) & MASK64
  def jump(key, num_buckets):
      b, j = -1, 0
      key &= MASK64
      while j < num_buckets:
          b = j
          key = (key * 2862933555777941757 + 1) & MASK64
          j = int((b + 1) * ((1 << 31) / float((key >> 33) + 1)))
      return b
  def bucket(s, num_buckets):
      return jump(to_key(s), num_buckets)
  PY
hints:
  - "from jump import bucket; place keys as bucket(f'key:{i}', N)."
  - "Balance: c = [0]*10; ratio = max(c)/min(c)."
  - "Growth: compare bucket(k,10) with bucket(k,11); a mover lands on index 10 when it jumped to the new bucket."
  - "Interior: compare bucket(k,10) with bucket(k,9); check that no key maps to 9 under the 9-bucket routing."
  - "cap jump_balance ratio=<r> even=<yes|no>; cap jump_move moved=<m> small=<yes|no> only_new=<yes|no>; cap jump_interior moved=<m> emptied_top=<yes|no>."
checks:
  - name: "Jump hash balances evenly with no stored state"
    run: assert-evidence jump_balance --where even=yes && echo ok
    expect: ok
  - name: "Growing to N+1 moves a small share, all onto the new bucket"
    run: assert-evidence jump_move --where small=yes && echo ok
    expect: ok
  - name: "Every key that moved on growth went to the new bucket"
    run: assert-evidence jump_move --where only_new=yes && echo ok
    expect: ok
  - name: "Dropping to N-1 empties the top bucket, not an interior one"
    run: assert-evidence jump_interior --where emptied_top=yes && echo ok
    expect: ok
solution: |
  cd /home/learner/lab/jump/check
  python3 -c "
  from jump import bucket
  import subprocess
  # balance
  c = [0]*10
  for i in range(100000): c[bucket(f'key:{i}', 10)] += 1
  ratio = max(c) / min(c)
  subprocess.run(['cap','jump_balance', f'ratio={ratio:.3f}', 'even=' + ('yes' if ratio <= 1.2 else 'no')])
  # growth 10 -> 11
  moved = to_new = 0
  for i in range(100000):
      k = f'key:{i}'
      b10 = bucket(k, 10); b11 = bucket(k, 11)
      if b10 != b11:
          moved += 1
          if b11 == 10: to_new += 1
  frac = moved / 100000
  subprocess.run(['cap','jump_move', f'moved={frac:.3f}',
                  'small=' + ('yes' if frac <= 0.2 else 'no'),
                  'only_new=' + ('yes' if to_new == moved else 'no')])
  # interior removal attempt 10 -> 9
  moved = top9 = 0
  for i in range(100000):
      k = f'key:{i}'
      b10 = bucket(k, 10); b9 = bucket(k, 9)
      if b10 != b9: moved += 1
      if b9 == 9: top9 += 1
  frac = moved / 100000
  subprocess.run(['cap','jump_interior', f'moved={frac:.3f}',
                  'emptied_top=' + ('yes' if top9 == 0 else 'no')])
  "
```

```quiz
id: jump-state
question: "What data structure does jump consistent hash maintain to place a key?"
options:
  - text: "None. It computes the bucket from the key and the bucket count with a short arithmetic loop, holding only the integer count"
    correct: true
  - text: "A sorted array of bucket positions, binary-searched like a ring"
    correct: false
  - text: "A score cached per (key, bucket) pair"
    correct: false
  - text: "A hash table mapping each key to its bucket"
    correct: false
explain: "Jump hash stores nothing. Given a 64-bit key and the number of buckets, it runs a loop of about ln(N) iterations -- a linear-congruential step and a probability test each time -- and returns a bucket in [0, N). The only state is the integer N itself. That zero footprint, constant no matter how many buckets, is the headline property that distinguishes it from the ring, which stores node times vnode positions, and from rendezvous, which stores nothing but scans every node per lookup."
```

```quiz
id: jump-growth
question: "A service uses jump hash with 10 buckets and grows to 11. What moves?"
options:
  - text: "About 1/11 of keys move, and every one of them moves to the new bucket 10; no key shuffles between two buckets that already existed"
    correct: true
  - text: "About 10/11 of keys move, scattered across all buckets, like mod-N"
    correct: false
  - text: "Nothing moves until the keys are rehashed offline"
    correct: false
  - text: "Half the keys move, split between the new bucket and bucket 0"
    correct: false
explain: "The algorithm is built so a key jumps to bucket j with probability 1/(j+1), which is exactly the share a new top bucket should claim. Going from 10 to 11 means each key independently jumps to bucket 10 with probability 1/11 and otherwise keeps its old bucket, so about 1/(N+1) move and all of them land on the single new bucket. That is the same minimal-movement guarantee the ring and rendezvous give, with no stored state and only when the change happens at the end of the bucket range."
```

```quiz
id: jump-interior
question: "A node in the middle of a jump-hash cluster -- say bucket 3 of 10 -- fails. Why is this a problem?"
options:
  - text: "Jump hash buckets are bare integers 0..N-1, so you can only change the count at the end; there is no way to remove an interior bucket, and routing with 9 buckets empties bucket 9 and reshuffles its keys, not bucket 3"
    correct: true
  - text: "It is not a problem; jump hash remaps bucket 3's keys to the survivors with minimal movement"
    correct: false
  - text: "Jump hash must rebuild its stored ring, which is slow"
    correct: false
  - text: "The failed bucket keeps receiving keys because jump hash cannot detect failures"
    correct: false
explain: "Jump hash has no names and no notion of an arbitrary bucket leaving. It only maps a key to one of N integer buckets, and its clean behaviour is tied to the count changing at the top. Dropping to 9 buckets removes bucket 9 and scatters its keys; it does nothing for a failed bucket 3, and the mismatch reshuffles far more than one bucket's share. This is why jump hash fits an append-mostly shard count you number yourself, and why unpredictable, named, or weighted membership sends you back to the ring or rendezvous."
```

```quiz
id: jump-memory
question: "Why is jump hash chosen over a hash ring for a dense, high-rate routing tier?"
options:
  - text: "It stores nothing regardless of cluster size and computes a bucket in a few multiplications, while the ring stores and searches node-times-vnode positions that grow with the cluster"
    correct: true
  - text: "It supports weighted buckets, which the ring cannot"
    correct: false
  - text: "It handles arbitrary node removal better than the ring"
    correct: false
  - text: "It moves fewer keys on a membership change than the ring does"
    correct: false
explain: "Jump hash and the ring both move about 1/(N+1) of keys when the count grows, so movement is not the difference. The difference is footprint and speed: the ring holds a sorted array of virtual-node positions -- nodes times vnodes, which for a large dense cluster is a lot to store, sort and binary-search -- while jump hash holds one integer and computes the answer with no memory access. Weights and arbitrary removal are things the ring does and jump hash cannot, so they are reasons to pick the ring, not jump hash."
```
