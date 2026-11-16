---
id: merkle-anti-entropy
title: "Merkle anti-entropy"
summary: "Anti-entropy has to answer one question between two replicas -- which keys do we disagree on? -- and the naive answer is to ship one replica's whole dataset to the other and diff it, which costs bandwidth proportional to the data even when the replicas differ by a single key. Dynamo builds a Merkle tree over each replica's key range so the two can find their differences by exchanging a handful of hashes: equal roots mean identical data and nothing is sent, and a mismatch is chased down the tree to the few leaves that actually differ. You build Merkle trees over two replicas with sha256sum, compare roots, descend only the mismatching subtree, and measure the keys the tree let you avoid sending."
minutes: 32
objectives:
  - "Explain why shipping a whole replica to diff it costs bandwidth proportional to the dataset, not to the number of differences"
  - "Build a Merkle (hash) tree over a replica's keys: leaves hash values, internal nodes hash their children, the root summarises everything"
  - "Compare two replicas by their roots and descend only the subtrees whose hashes differ, reaching the differing leaves"
  - "Measure the data a Merkle comparison avoids sending versus a full dataset exchange"
  - "Say what makes Merkle anti-entropy cheap when replicas are nearly in sync, and what invalidates the tree"
sources:
  - title: "Dynamo: Amazon's Highly Available Key-value Store (DeCandia et al., 2007)"
    url: https://www.allthingsdistributed.com/files/amazon-dynamo-sosp2007.pdf
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 6: Replication (Leaderless, anti-entropy)"
    url: https://dataintensive.net/
resources:
  - title: "Cassandra -- anti-entropy repair (nodetool repair and Merkle trees)"
    url: https://cassandra.apache.org/doc/latest/cassandra/managing/operating/repair.html
    kind: reference
  - title: "Ralph Merkle, A Digital Signature Based on a Conventional Encryption Function"
    url: https://www.merkle.com/papers/Certified1979.pdf
    kind: reference
---

The read-repair-and-anti-entropy lesson earlier in the course ended with a background sweep that
compared replicas and pushed the newest value to whoever was behind. It did the comparison the crude
way: read every key from every replica and diff. That is fine for three keys in a demo and ruinous for
a real replica with a hundred million of them, because the cost of finding the differences is
proportional to the *total* amount of data, even when two replicas differ by a single key after a
brief partition. You pay to re-examine everything the two already agree on, which is almost all of it.

Dynamo's answer is the structure this lesson is about: a **Merkle tree**, a tree of hashes built over a
replica's data so that two replicas can find exactly which keys they differ on by exchanging a few
hashes instead of the data itself. The cost of a comparison becomes proportional to the number of
differences, not the size of the dataset, which is the difference between an anti-entropy sweep you can
run constantly and one you dread.

## The idea: a hash that summarises a range

A Merkle tree is built bottom-up. Each **leaf** is the hash of one key's value (or, in a real system,
the hash of a small range of keys). Each **internal node** is the hash of its children's hashes
concatenated. The **root** is a single hash that depends on every leaf: change any one value and its
leaf hash changes, which changes its parent, which changes the root. The root is a fingerprint of the
entire dataset in one small string.

```mermaid
flowchart TB
  ROOT["root = h(I0 . I1)"]
  ROOT --> I0["I0 = h(L0 . L1)"]
  ROOT --> I1["I1 = h(L2 . L3)"]
  I0 --> L0["L0 = h(k0 value)"]
  I0 --> L1["L1 = h(k1 value)"]
  I1 --> L2["L2 = h(k2 value)"]
  I1 --> L3["L3 = h(k3 value)"]
```

The comparison protocol falls straight out of that shape. Two replicas exchange their **roots** first.
If the roots match, every leaf underneath matched, so the replicas are identical and **nothing more is
sent** -- the common case after a quiet period, settled in one hash each way. If the roots differ, the
replicas exchange the next level down and compare each internal node. A subtree whose hash matches is
skipped entirely -- everything under it agrees -- and only the subtrees that differ are descended. You
walk down the mismatching path until you reach the leaves that differ, and those are the only keys
whose values actually get shipped.

Build it with `sha256sum`. Here is a tiny tree-builder over four keys `k0`..`k3`: it hashes each value
to a leaf, each pair of leaves to an internal node, and the two internal nodes to a root, printing
every node as `NAME=hash` so the comparison step can read them back.

```console runnable
$ cd /home/learner
$ cat > merkle.sh <<'EOF'
#!/bin/sh
# usage: merkle.sh <datafile with lines "kN=value"> -> prints ROOT=,I0=,I1=,L0..L3=
f="$1"
h() { printf '%s' "$1" | sha256sum | cut -c1-12; }
L0=$(h "$(grep '^k0=' "$f")"); L1=$(h "$(grep '^k1=' "$f")")
L2=$(h "$(grep '^k2=' "$f")"); L3=$(h "$(grep '^k3=' "$f")")
I0=$(h "$L0$L1"); I1=$(h "$L2$L3")
ROOT=$(h "$I0$I1")
printf 'ROOT=%s\nI0=%s\nI1=%s\nL0=%s\nL1=%s\nL2=%s\nL3=%s\n' "$ROOT" "$I0" "$I1" "$L0" "$L1" "$L2" "$L3"
EOF
$ chmod +x merkle.sh
```

## Two replicas that differ by one key

Give replica A and replica B the same four keys, then let them drift on exactly one -- `k2`, the kind
of single missed write a short partition leaves behind. Everything else is identical.

```console runnable
$ printf 'k0=red\nk1=green\nk2=blue\nk3=white\n'   > /tmp/A.dat
$ printf 'k0=red\nk1=green\nk2=BLUE\nk3=white\n'   > /tmp/B.dat
$ echo "--- A tree ---"; sh merkle.sh /tmp/A.dat
--- A tree ---
ROOT=2552fc04aa6a
I0=59cd2f9cc3a5
I1=da3c7601ace2
L0=5842d8bf0343
L1=4d38c8a7a800
L2=4215868aba0f
L3=63a9ec71f823
$ echo "--- B tree ---"; sh merkle.sh /tmp/B.dat
--- B tree ---
ROOT=54484311cfd1
I0=59cd2f9cc3a5
I1=389478cbb0c7
L0=5842d8bf0343
L1=4d38c8a7a800
L2=cc618f36e93f
L3=63a9ec71f823
```

Load both trees into shell variables -- `A_ROOT`, `B_ROOT`, and so on -- so the descent can compare node
by node:

```console runnable
$ eval "$(sh merkle.sh /tmp/A.dat | sed 's/^/A_/')"
$ eval "$(sh merkle.sh /tmp/B.dat | sed 's/^/B_/')"
$ echo "A root: $A_ROOT"
A root: 2552fc04aa6a
$ echo "B root: $B_ROOT"
B root: 54484311cfd1
$ [ "$A_ROOT" = "$B_ROOT" ] && echo "roots match -> identical, send nothing" || echo "roots differ -> descend"
roots differ -> descend
```

The roots differ, because `k2` differs and the change propagated up through `I1` to the root. Now
descend, and watch the left subtree get pruned. `I0` covers `k0` and `k1`, which both agree, so its
hash matches and the whole left half is skipped without looking at a single key. `I1` covers `k2` and
`k3`, so its hash differs, and only there do you compare leaves and find that `k2` is the one key to
send:

```console runnable
$ send=""
$ if [ "$A_I0" != "$B_I0" ]; then \
    [ "$A_L0" != "$B_L0" ] && send="$send k0"; \
    [ "$A_L1" != "$B_L1" ] && send="$send k1"; \
  else echo "left subtree I0 matches -> k0,k1 skipped"; fi
left subtree I0 matches -> k0,k1 skipped
$ if [ "$A_I1" != "$B_I1" ]; then \
    echo "right subtree I1 differs -> descend into k2,k3"; \
    [ "$A_L2" != "$B_L2" ] && send="$send k2"; \
    [ "$A_L3" != "$B_L3" ] && send="$send k3"; \
  else echo "right subtree I1 matches -> k2,k3 skipped"; fi
right subtree I1 differs -> descend into k2,k3
$ echo "keys to send:$send"
keys to send: k2
```

Only `k2` leaves the wire. The replicas hold four keys each and agree on three, and the tree let them
discover that by comparing a root, two internal nodes and two leaves -- five small hashes -- rather
than shipping four key-value pairs and diffing. On four keys the saving is modest; on a hundred million
keys that differ by one, the tree compares a root and walks about twenty-seven levels to the one
differing leaf, touching a few dozen hashes, while the naive diff ships a hundred million values. That
gap is the whole reason the structure exists.

## Measuring what the tree avoided

Make the saving concrete and assert it as an invariant rather than a number that drifts with the data.
The naive protocol sends every key it has; the Merkle protocol sends only the keys that differ. Capture
both counts and assert the relationship the tree guarantees: strictly fewer keys sent, and exactly the
keys that actually differ.

```console runnable
$ naive=$(grep -c '=' /tmp/A.dat)
$ sent=$(echo $send | wc -w)
$ echo "naive would send $naive keys; merkle sent $sent"
naive would send 4 keys; merkle sent 1
$ cap naive keys=$naive
$ cap merkle sent=$sent
$ assert-evidence naive --where keys=4
assert-evidence ok: event=naive where=keys=4 matches=1
$ assert-evidence merkle --where sent=1
assert-evidence ok: event=merkle where=sent=1 matches=1
```

Now the case that makes anti-entropy cheap to run on a schedule: two replicas that are *already* in
sync. Rebuild B identical to A and compare roots. One hash each way settles it, and the descent never
starts:

```console runnable
$ cp /tmp/A.dat /tmp/B.dat
$ eval "$(sh merkle.sh /tmp/A.dat | sed 's/^/A_/')"
$ eval "$(sh merkle.sh /tmp/B.dat | sed 's/^/B_/')"
$ [ "$A_ROOT" = "$B_ROOT" ] && echo "roots match -> 0 keys sent" || echo "differ"
roots match -> 0 keys sent
$ cap insync sent=0
$ assert-evidence insync --where sent=0
assert-evidence ok: event=insync where=sent=0 matches=1
```

This is why real systems run Merkle-based repair continuously. When replicas agree -- which is almost
always, almost everywhere -- a sweep costs one root comparison per range and transfers nothing. The
cost appears only where there is real disagreement, and is proportional to it. Cassandra's `nodetool
repair` is exactly this: it builds Merkle trees over token ranges and streams only the differing
ranges between replicas.

## What the tree costs, and what breaks it

The Merkle tree is not free. It has to be built, which is a pass over the data to hash every leaf, and
it has to be kept current as writes land -- a write to one key re-hashes its leaf and every node up to
the root, which is cheap per write but real. The deeper problem the Dynamo paper calls out is
**rebalancing**. The tree is built over a fixed key range. When a node joins or leaves and the ranges a
node owns shift, the trees built over the old ranges no longer line up with the new ones and must be
recomputed from scratch. A design that moves ranges often pays this repeatedly, which is one of the
reasons Dynamo-style systems prefer a fixed partitioning of the ring into many small ranges that nodes
claim and release whole, rather than ranges whose boundaries move on every membership change.

The other limit is that a Merkle comparison finds *where* two replicas differ, not *which side is
right*. It points at `k2`; it does not say whether A's `blue` or B's `BLUE` is the value to keep. That
decision is the versioning from the previous lesson -- compare the vector clocks on the two values and
keep the descendant, or surface a sibling if they are concurrent. Anti-entropy and versioning are a
pair: the tree is how you find the disagreements efficiently, and the clocks are how you resolve each
one you find.

```quiz
id: me-why-tree
question: "Why does a Merkle-tree comparison beat shipping one replica's whole dataset to diff it?"
options:
  - text: "Equal roots prove the replicas are identical with one hash each way, and a mismatch is chased only down the differing subtrees, so the cost is proportional to the number of differences rather than to the size of the dataset"
    correct: true
  - text: "The tree compresses the values so the same data transfers in fewer bytes"
    correct: false
  - text: "Hashing is faster than comparing values, so the same full exchange just completes sooner"
    correct: false
  - text: "The tree lets a replica skip keys it has not read recently, trading completeness for speed"
    correct: false
explain: "The root is a fingerprint of every leaf, so if two roots match, every value underneath matched and nothing more needs to be sent -- the overwhelmingly common case after a quiet period, settled in one hash. When roots differ, a subtree whose hash matches is skipped in full, and only mismatching subtrees are descended, down to the few differing leaves. The data that transfers is just the keys that actually differ, so the comparison cost tracks the disagreement, not the dataset. That is what makes a continuous repair sweep affordable."
```

```quiz
id: me-descend
question: "Replicas A and B have four keys in leaves L0..L3 under internal nodes I0 (L0,L1) and I1 (L2,L3). Their roots differ, A_I0 equals B_I0, and A_I1 differs from B_I1. What happens next?"
options:
  - text: "The left subtree I0 is skipped entirely because its hash matches, and only I1 is descended, comparing L2 and L3 to find the differing key -- so k0 and k1 are never examined"
    correct: true
  - text: "All four leaves are compared, because the roots differed and the root covers everything"
    correct: false
  - text: "The whole tree is rebuilt on both replicas before any comparison can continue"
    correct: false
  - text: "Both subtrees are descended, since a differing root means both halves must be rechecked"
    correct: false
explain: "A matching internal hash means every leaf under it matched, so I0 matching proves k0 and k1 agree and the entire left half is pruned without touching those keys. The mismatch is under I1, so only the right subtree is descended, and L2 versus L3 reveals the single differing key. This pruning is the point of the tree: the number of nodes you visit grows with the depth needed to reach the differences, roughly the log of the dataset size times the number of differing leaves, not the dataset size itself."
```

```quiz
id: me-limits
question: "What does a Merkle comparison not do, and what most directly invalidates an existing tree?"
options:
  - text: "It finds which keys differ but not which value is correct -- that is the versioning layer's job -- and rebalancing that shifts a node's key ranges forces the trees over the old ranges to be recomputed"
    correct: true
  - text: "It resolves conflicts automatically by keeping the larger hash, and nothing invalidates a tree once built"
    correct: false
  - text: "It repairs data without any comparison, and only a full disk failure invalidates the tree"
    correct: false
  - text: "It orders writes into a total order, and a clock skew invalidates the tree"
    correct: false
explain: "The tree is a locator: it points at the keys two replicas disagree on, cheaply. It says nothing about which side is right -- that decision belongs to the vector clocks on the two values, keeping the descendant or surfacing a sibling. The structural cost the Dynamo paper highlights is rebalancing: a Merkle tree is built over a fixed key range, so when membership changes move the ranges a node owns, the old trees no longer align and have to be rebuilt, which is a reason Dynamo-style systems favour many fixed small ranges claimed whole over boundaries that move on every change."
```

## Practice

```task
id: mx-find-the-difference
title: "Reconcile two replicas by their trees"
goal: |
  The setup has written a Merkle tree-builder to `/home/learner/merkle.sh`, two replica data files
  `/tmp/RA.dat` and `/tmp/RB.dat` that hold four keys `k0`..`k3` and agree on all but one, and a fresh
  evidence file. You do not know in advance which key differs -- find it the way anti-entropy does.

  1. Build both trees and load them into shell variables (prefix A's nodes with `A_` and B's with
     `B_`), the way the lesson did with `eval`.
  2. Compare the roots. If they differ, descend: skip any internal subtree whose hash matches, and only
     in a mismatching subtree compare the leaves to find the differing key.
  3. Capture the count the naive protocol would send as `cap full keys=<number of keys in RA.dat>`.
  4. Capture the Merkle result as `cap repair sent=<number of differing keys> key=<the differing key>`.

  The differing key is determined by the data, so find it from the hashes rather than assuming an
  index, and let the checks assert the invariant that the tree sent exactly the one differing key.
folder: /home/learner
hints:
  - "`eval \"$(sh merkle.sh /tmp/RA.dat | sed 's/^/A_/')\"` gives you A_ROOT, A_I0, A_I1, A_L0..A_L3; do the same with B_ for /tmp/RB.dat."
  - "I0 covers k0 and k1; I1 covers k2 and k3. Only compare the two leaves under an internal node whose hash differs."
  - "`cap full keys=4` and, if k2 is the one that differs, `cap repair sent=1 key=k2`."
setup: |
  : > /tmp/evidence.jsonl
  cd /home/learner
  cat > merkle.sh <<'EOF'
  #!/bin/sh
  f="$1"
  h() { printf '%s' "$1" | sha256sum | cut -c1-12; }
  L0=$(h "$(grep '^k0=' "$f")"); L1=$(h "$(grep '^k1=' "$f")")
  L2=$(h "$(grep '^k2=' "$f")"); L3=$(h "$(grep '^k3=' "$f")")
  I0=$(h "$L0$L1"); I1=$(h "$L2$L3")
  ROOT=$(h "$I0$I1")
  printf 'ROOT=%s\nI0=%s\nI1=%s\nL0=%s\nL1=%s\nL2=%s\nL3=%s\n' "$ROOT" "$I0" "$I1" "$L0" "$L1" "$L2" "$L3"
  EOF
  chmod +x merkle.sh
  printf 'k0=alpha\nk1=bravo\nk2=charlie\nk3=delta\n'   > /tmp/RA.dat
  printf 'k0=alpha\nk1=BRAVO\nk2=charlie\nk3=delta\n'   > /tmp/RB.dat
checks:
  - name: "the naive protocol would have sent all four keys"
    run: assert-evidence full --where keys=4 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the tree sent exactly one key"
    run: assert-evidence repair --where sent=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the key the tree found is the one that actually differs"
    run: assert-evidence repair --where key=k1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  cd /home/learner
  eval "$(sh merkle.sh /tmp/RA.dat | sed 's/^/A_/')"
  eval "$(sh merkle.sh /tmp/RB.dat | sed 's/^/B_/')"
  cap full keys=$(grep -c '=' /tmp/RA.dat)
  send=""
  if [ "$A_ROOT" != "$B_ROOT" ]; then
    if [ "$A_I0" != "$B_I0" ]; then
      [ "$A_L0" != "$B_L0" ] && send="$send k0"
      [ "$A_L1" != "$B_L1" ] && send="$send k1"
    fi
    if [ "$A_I1" != "$B_I1" ]; then
      [ "$A_L2" != "$B_L2" ] && send="$send k2"
      [ "$A_L3" != "$B_L3" ] && send="$send k3"
    fi
  fi
  set -- $send
  cap repair sent=$# key=$1
```

Merkle anti-entropy is the cheap way to ask a replica "what do we disagree on?" and get back only the
answer, not the whole conversation. It completes the Dynamo picture the module opened with: hash a key
to its preference list, quorum over it without ever blocking, keep divergent versions apart with vector
clocks, and reconcile the drift that availability created with a tree that ships only the differences.
That is a storage system built entirely around never saying no to a write, with every other mechanism
present to pay for that one promise.
