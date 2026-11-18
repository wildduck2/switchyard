---
id: conflict-resolution-strategies
title: "Conflict resolution"
summary: "Replication converges two leaders on the fact that a key has two concurrent values; resolution is the separate step that turns two values back into a usable state, and every way of doing it loses something. Last-write-wins keeps one value by timestamp and silently drops the other -- the simplest and the most data-losing. An application merge keeps both by domain logic, which works for a set and has no sensible answer for a scalar. A CRDT is a data type whose merge is mathematically guaranteed to converge regardless of order or duplication, at the cost of the operations it can express and the metadata it must carry. You resolve a real conflict three ways and measure what each one throws away."
minutes: 34
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - Resolve a conflict with last-write-wins and show the concurrent write it silently drops
  - Resolve a conflict with an application merge and show where an automatic merge has no sensible answer
  - Resolve a conflict with a CRDT (a grow-only set) and show it converges regardless of merge order or duplication
  - "Name what a CRDT costs: operations it cannot express and metadata it must keep forever"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication (Handling Write Conflicts)"
    url: https://dataintensive.net/
resources:
  - title: "A comprehensive study of Convergent and Commutative Replicated Data Types (Shapiro et al.)"
    url: https://inria.hal.science/inria-00555588/
    kind: reference
    note: "Defines the convergence properties -- commutative, associative, idempotent -- the grow-only set relies on."
  - title: "CRDT.tech -- an index of CRDT types and their trade-offs"
    url: https://crdt.tech/
    kind: reference
---

The previous lesson left two leaders converged on a conflict: the key `title` holds both "Pizza Night"
and "Film Night", on both leaders, with no order between them. Replication did its whole job and
stopped there, because the next step is a policy decision. An application that reads `title` needs *a*
value, or a deliberate presentation of both; it cannot show the user a shrug. Turning the converged set
of concurrent versions back into usable state is **conflict resolution**, and the uncomfortable truth
of this lesson is that there is no free way to do it. Every strategy loses something. The engineering
is in choosing which loss you can afford.

Three strategies cover almost everything you will meet, in order of increasing sophistication and
decreasing data loss: last-write-wins, an application-specific merge, and a CRDT. Run each on a real
conflict and watch what it costs.

```mermaid
flowchart TB
  C["two concurrent versions<br/>of one key"]
  C --> LWW["last-write-wins<br/>keep one by timestamp"]
  C --> MRG["application merge<br/>keep both by domain logic"]
  C --> CRDT["CRDT<br/>a type that merges itself"]
  LWW --> L1["loses: the other write,<br/>silently; trusts clocks"]
  MRG --> L2["loses: nothing for a set;<br/>no sensible answer for a scalar"]
  CRDT --> L3["loses: operations it can't express,<br/>metadata it must keep"]
```

Stand up two replicas holding divergent state from a conflict that already happened. Each holds a
register `title` written at a logical timestamp (`ts|origin|value`) and a set of collaborators (one
element per line). `rA` set the title earlier and added alice and bob; `rB` set it later and added
alice and carol.

```console runnable
$ docker network create dc2
20fd5ecbe2feda8b84776f1c1b55091be9f9f4a377671521cceaa577d77a2684
$ docker run -d --name rA --network dc2 alpine:3.21 sh -c 'mkdir -p /data; tail -f /dev/null'
ba352e54b31d8dc1f45a90e48d10b7309253e8d75c9e7d8758aecfa07ac367c8
$ docker run -d --name rB --network dc2 alpine:3.21 sh -c 'mkdir -p /data; tail -f /dev/null'
32759e70431600ddd23660cf9f39f5302141d6076500701845834283043bdf28
$ wait-for "docker exec rA test -d /data" --timeout 30
$ wait-for "docker exec rB test -d /data" --timeout 30
$ docker exec rA sh -c 'printf "100|rA|Pizza Night\n" > /data/reg; printf "alice\nbob\n" > /data/set'
$ docker exec rB sh -c 'printf "200|rB|Film Night\n" > /data/reg; printf "alice\ncarol\n" > /data/set'
```

(These replicas do not shape the network, so they are plain containers -- no `NET_ADMIN`, no `tc`. The
sandbox still carries `netsim` for the `wait-for`, `cap` and `assert-evidence` helpers the checks use.)

## Last-write-wins: keep one, lose the other

The simplest resolution is to declare that the write with the largest timestamp wins and the rest are
discarded. "Last" needs a definition of time -- usually a timestamp attached to each write -- and here
`rB`'s write has the larger one (200 against 100). Merge the two registers and keep the maximum:

```console runnable
$ docker exec rA cat /data/reg > /tmp/a.reg
$ docker exec rB cat /data/reg > /tmp/b.reg
$ cat /tmp/a.reg /tmp/b.reg | sort -t'|' -k1,1n | tail -1
200|rB|Film Night
```

That prints `200|rB|Film Night`. "Film Night" wins; "Pizza Night" is gone -- not merged, not flagged,
just dropped. Write the winner back to both replicas and they agree on one value again:

```console runnable
$ cat /tmp/a.reg /tmp/b.reg | sort -t'|' -k1,1n | tail -1 > /tmp/win.reg
$ docker exec -i rA sh -c 'cat > /data/reg' < /tmp/win.reg
$ docker exec -i rB sh -c 'cat > /data/reg' < /tmp/win.reg
$ docker exec rA sh -c "cut -d'|' -f3 /data/reg"
Film Night
```

Last-write-wins is popular because it is trivial and it always converges: every replica, given the same
set of writes, picks the same maximum. Its loss is severe and silent -- it **throws away every
concurrent write but one**, with no record that it did. If "Pizza Night" was the write that mattered,
it is simply gone. Worse, "last" depends on a timestamp, and in a distributed system clocks disagree:
the write with the larger timestamp may be the one that genuinely happened *first*, by a clock that was
running fast. LWW is the right choice only when losing a concurrent write is genuinely acceptable -- a
cache entry, a last-seen marker, a value that is cheap to re-derive -- and a dangerous default
everywhere else. (The clocks module shows how wrong a timestamp can be.)

## An application merge: keep both, where that means something

If losing a write is not acceptable, keep both and combine them with logic that understands the data.
For the collaborator set that is obvious and lossless: the merged set is the union of the two. `rA`
contributed alice and bob, `rB` contributed alice and carol, so the merge is all three, and `alice` --
added on both sides -- appears once, not twice:

```console runnable
$ docker exec rA cat /data/set > /tmp/a.set
$ docker exec rB cat /data/set > /tmp/b.set
$ cat /tmp/a.set /tmp/b.set | sort -u
alice
bob
carol
```

Union is the right merge for a set because adding a collaborator on one side and a different one on the
other are not really in conflict at all -- both intentions can be honoured. That is the strength of an
application merge: it uses what you know about the data's meaning to keep information LWW would throw
away.

Its weakness shows the moment the data has no commutative combine. What is the merge of the two
*titles*, "Pizza Night" and "Film Night"? There is no honest answer. Concatenating them --
"Pizza Night / Film Night" -- is a string neither user wrote and the application probably cannot
display sensibly. Keeping both as a list pushes the choice onto a human, which is sometimes right (a
version-history "these conflicted, pick one" prompt) and often not. A merge works when the data type
has a natural, order-independent way to combine; for a plain scalar it does not, and you are back to
choosing a loser. The merge did not remove the hard case -- it revealed which values have a sensible
combine and which do not.

## A CRDT: a type that merges itself

The union-of-sets merge worked so cleanly that it is worth asking what made it work, and whether you
can get that guarantee *by design* rather than by hoping each key happens to have a good merge. That is
exactly what a **CRDT** -- a Conflict-free Replicated Data Type -- is: a data type whose merge operation
is mathematically guaranteed to converge, so replicas always end up identical no matter what order
updates and merges arrive in, with no coordination between them.

The grow-only set (a **G-Set**) you just used is the simplest CRDT. Its merge is set union, and union
has the three properties that guarantee convergence:

- **Commutative**: merge(A, B) = merge(B, A). The order you merge replicas in does not matter.
- **Associative**: merge(merge(A, B), C) = merge(A, merge(B, C)). Grouping does not matter.
- **Idempotent**: merge(A, A) = A. Receiving the same update twice -- which an at-least-once network
  does constantly -- changes nothing.

Those three together mean every replica that has seen the same *set* of updates computes the same
state, regardless of the order it saw them in or how many times each arrived. No timestamps, no
coordination, no leader. Watch order-independence directly -- merge in both orders and compare:

```console runnable
$ AB=$(cat /tmp/a.set /tmp/b.set | sort -u)
$ BA=$(cat /tmp/b.set /tmp/a.set | sort -u)
$ [ "$AB" = "$BA" ] && echo "converged, order-independent"
converged, order-independent
```

And idempotence -- merge the union into itself and it does not move:

```console runnable
$ cat /tmp/a.set /tmp/b.set | sort -u > /tmp/m.set
$ cat /tmp/m.set /tmp/a.set | sort -u > /tmp/m2.set
$ diff /tmp/m.set /tmp/m2.set && echo "idempotent"
idempotent
```

That is the payoff: a G-Set converges with no clocks and no coordination, so two offline editors, or
two datacenters, or two browser tabs can add collaborators independently and always agree once they
sync, in any order, even over a network that redelivers messages. This is the machinery under
collaborative apps and offline-first sync.

### What the CRDT costs

The guarantee is not free; it is bought by constraining what the type can do. A grow-only set can only
grow. There is no remove, and the reason is precisely the convergence property: if one replica removes
`alice` and then merges with a replica that still has `alice`, union puts `alice` straight back. A
removal cannot "win" against a concurrent presence under union.

```console runnable
$ docker exec -i rA sh -c 'cat > /data/set' < /tmp/m.set
$ docker exec -i rB sh -c 'cat > /data/set' < /tmp/m.set
$ docker exec rA sh -c "grep -v '^alice$' /data/set > /data/set.tmp && mv /data/set.tmp /data/set"
$ docker exec rA cat /data/set > /tmp/a2.set
$ docker exec rB cat /data/set > /tmp/b2.set
$ cat /tmp/a2.set /tmp/b2.set | sort -u
alice
bob
carol
```

`alice` is back. To support remove you need a richer CRDT -- a two-phase set that tombstones removed
elements, or an observed-remove set that tags each add with a unique id so a remove can target exactly
the adds it has seen. Both work, and both carry **metadata that only grows**: tombstones are never
safe to delete (a tombstone you forget lets a stale add resurrect), and per-element tags accumulate.
That is the CRDT trade in one sentence: automatic, coordination-free convergence, paid for with a
restricted set of operations and metadata you carry forever. A counter CRDT converges your increments
perfectly but cannot tell you *who* set a value or reconstruct intent; a sequence CRDT for text
convergently merges keystrokes but stores a position identifier for every character ever typed. You
model your data as a CRDT and you get convergence for free; you also accept the shape the CRDT forces
on it.

## Three losses, one choice

```mermaid
stateDiagram-v2
  [*] --> Conflict: two concurrent versions
  Conflict --> LWW: keep max timestamp
  Conflict --> Merge: domain-specific combine
  Conflict --> CRDT: type guarantees convergence
  LWW --> Done: loses every version but one, silently
  Merge --> Done: loses nothing for a set, stuck for a scalar
  CRDT --> Done: loses expressiveness and grows metadata
  Done --> [*]
```

The practice task runs all three on the conflict from this module: it resolves the title register with
last-write-wins and records which write was dropped, merges the collaborator set as a G-Set and shows
the two replicas converge to the identical set, then demonstrates that a remove on the G-Set does not
stick. Resolve first, then capture the evidence the invariants assert against.

```task
id: cr-resolve-three-ways
title: "Resolve a conflict three ways and measure the loss"
goal: |
  The setup has built two replicas `rA` and `rB`, each holding divergent state from a conflict:

  - A register at `/data/reg`, one line `ts|origin|value`: `rA` has `100|rA|Pizza Night`, `rB` has
    `200|rB|Film Night`.
  - A grow-only set at `/data/set`, one element per line: `rA` has alice and bob, `rB` has alice and
    carol.

  Resolve both and capture what each strategy did:

  1. Last-write-wins on the register: across both replicas, keep the line with the largest `ts` and
     write it back to both. The winner is `rB`'s (ts 200). Record the event `lww` with `winner=rB`
     (the origin whose write survived), since `rA`'s concurrent write is dropped.
  2. G-Set merge on the set: make each replica's `/data/set` the union of both. Both replicas must then
     hold exactly alice, bob and carol.
  3. G-Set limitation: remove `alice` from `rA`'s set only, then re-merge `rB` (which still has alice)
     into `rA`. `alice` comes back. Record the event `gset_readd` with `element=alice ok=1` if alice is
     present in the re-merged set (showing a grow-only set cannot remove), `ok=0` otherwise.
folder: /home/learner/lab/multi-leader/resolve
hints:
  - "The largest timestamp wins: `cat a.reg b.reg | sort -t'|' -k1,1n | tail -1` is the surviving line."
  - "Union merge is `cat a.set b.set | sort -u`, written back into each replica's /data/set."
  - "Remove alice with `grep -v '^alice$'`, then union with rB's still-present alice to show it reappears."
  - "`cap lww winner=rB` and `cap gset_readd element=alice ok=1` append JSON lines; `assert-evidence lww --where winner=rB` reads them back."
setup: |
  : > /tmp/evidence.jsonl
  mkdir -p /home/learner/lab/multi-leader/resolve
  docker rm -f rA rB >/dev/null 2>&1
  docker network rm dc2 >/dev/null 2>&1
  docker network create dc2 >/dev/null
  docker run -d --name rA --network dc2 alpine:3.21 sh -c 'mkdir -p /data; tail -f /dev/null' >/dev/null
  docker run -d --name rB --network dc2 alpine:3.21 sh -c 'mkdir -p /data; tail -f /dev/null' >/dev/null
  wait-for "docker exec rA test -d /data" --timeout 30
  wait-for "docker exec rB test -d /data" --timeout 30
  docker exec rA sh -c 'printf "100|rA|Pizza Night\n" > /data/reg; printf "alice\nbob\n" > /data/set'
  docker exec rB sh -c 'printf "200|rB|Film Night\n" > /data/reg; printf "alice\ncarol\n" > /data/set'
checks:
  - name: "last-write-wins kept rB's write and dropped rA's"
    run: assert-evidence lww --where winner=rB >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the surviving register value is the later write on both replicas"
    run: A=$(docker exec rA sh -c "cut -d'|' -f3 /data/reg"); B=$(docker exec rB sh -c "cut -d'|' -f3 /data/reg"); test "$A" = "Film Night" && test "$B" = "Film Night" && echo WON
    expect: WON
    within: 20
  - name: "the G-Set merge converged both replicas on the union"
    run: A=$(docker exec rA sh -c "sort -u /data/set | paste -sd, -"); B=$(docker exec rB sh -c "sort -u /data/set | paste -sd, -"); test "$A" = "$B" && echo "$A"
    expect: alice,bob,carol
    within: 20
  - name: "the grow-only set could not remove -- alice came back"
    run: assert-evidence gset_readd --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  # last-write-wins on the register: largest ts survives
  docker exec rA cat /data/reg > /tmp/a.reg
  docker exec rB cat /data/reg > /tmp/b.reg
  cat /tmp/a.reg /tmp/b.reg | sort -t'|' -k1,1n | tail -1 > /tmp/win.reg
  docker exec -i rA sh -c 'cat > /data/reg' < /tmp/win.reg
  docker exec -i rB sh -c 'cat > /data/reg' < /tmp/win.reg
  WINORG=$(cut -d'|' -f2 /tmp/win.reg)
  cap lww winner=${WINORG}
  # G-Set union merge on the set
  docker exec rA cat /data/set > /tmp/a.set
  docker exec rB cat /data/set > /tmp/b.set
  cat /tmp/a.set /tmp/b.set | sort -u > /tmp/m.set
  docker exec -i rA sh -c 'cat > /data/set' < /tmp/m.set
  docker exec -i rB sh -c 'cat > /data/set' < /tmp/m.set
  # G-Set limitation: a remove does not stick under union
  docker exec rA sh -c "grep -v '^alice$' /data/set > /data/set.tmp && mv /data/set.tmp /data/set"
  docker exec rA cat /data/set > /tmp/a2.set
  docker exec rB cat /data/set > /tmp/b2.set
  cat /tmp/a2.set /tmp/b2.set | sort -u > /tmp/m2.set
  docker exec -i rA sh -c 'cat > /data/set' < /tmp/m2.set
  if grep -qx alice /tmp/m2.set; then cap gset_readd element=alice ok=1; else cap gset_readd element=alice ok=0; fi
```

```console runnable
$ docker rm -f rA rB
rA
rB
$ docker network rm dc2
dc2
```

Resolution is where multi-leader's bill comes due. Last-write-wins is one line and loses a write every
time two land concurrently. An application merge keeps everything a set-like type can combine and stalls
on a scalar. A CRDT guarantees convergence for a whole class of types and charges you in expressiveness
and ever-growing metadata. None of them is wrong; each is the right answer for some data and a quiet
disaster for other data, and knowing which is which is the skill. That is the full cost of the second
leader the first lesson talked you into, paid in full.

```quiz
id: cr-lww-loss
question: "You resolve a concurrent conflict with last-write-wins. What exactly is lost, and what does 'last' depend on?"
options:
  - text: "Every concurrent write but the one with the largest timestamp is dropped silently, and 'last' depends on a clock -- which in a distributed system can disagree, so the winner may be the write that really happened first"
    correct: true
  - text: "Nothing is lost; LWW merges the values and keeps both"
    correct: false
  - text: "The write with the smallest timestamp wins, and clocks are always accurate so there is no risk"
    correct: false
  - text: "Only duplicate writes are dropped; genuinely different values are both kept"
    correct: false
explain: "LWW keeps exactly one value -- the maximum timestamp -- and discards every other concurrent write with no record that it did. That is its appeal (trivial, always converges) and its danger (silent data loss). And 'last' is only as trustworthy as the clock that stamped it: clocks drift and disagree across nodes, so the write bearing the larger timestamp can be the one that genuinely occurred first. LWW is right when losing a concurrent write is acceptable -- a cache, a last-seen marker -- and dangerous as a default anywhere a lost write matters."
```

```quiz
id: cr-merge-scalar
question: "An application merge combined the collaborator set losslessly with a union. Why does the same approach fail for the `title` scalar?"
options:
  - text: "A set has a natural order-independent combine (union), but two scalar titles have no honest merge -- concatenation invents a value nobody wrote -- so you are back to choosing a loser or asking a human"
    correct: true
  - text: "Scalars cannot be stored in a multi-leader system at all"
    correct: false
  - text: "The merge works for the scalar too; the lesson simply chose not to show it"
    correct: false
  - text: "Titles conflict only because they are strings; numbers would merge fine"
    correct: false
explain: "An application merge works when the data type has a natural, order-independent way to combine, and a set does: adding different collaborators on each side are compatible intentions, so union honours both and dedups the overlap. A scalar title has no such combine -- 'Pizza Night / Film Night' is a string neither user wrote and usually cannot be displayed meaningfully. Keeping both as a list just defers the choice to a human. The merge did not remove the hard case; it revealed which values have a sensible combine and which force you back to picking a loser."
```

```quiz
id: cr-crdt-converge
question: "A grow-only set is a CRDT because its merge (union) is commutative, associative and idempotent. Why do those three properties guarantee the replicas converge?"
options:
  - text: "Together they mean every replica that has seen the same set of updates computes the same state regardless of the order updates arrived or how many times each was delivered -- so no coordination or clock is needed"
    correct: true
  - text: "They make the merge faster, and speed is what makes replicas agree"
    correct: false
  - text: "They guarantee updates are delivered exactly once, which is what forces agreement"
    correct: false
  - text: "They let the set elect a leader to decide the final state"
    correct: false
explain: "Commutative kills order dependence (merge(A,B)=merge(B,A)), associative kills grouping dependence, and idempotent kills duplicate-delivery dependence (merging the same update twice changes nothing). With all three, the final state is a pure function of the *set* of updates seen -- not their order, grouping, or multiplicity -- so any two replicas that have seen the same updates are identical, with no timestamps, no coordination, and no leader. That is why a G-Set converges even over a network that reorders and redelivers messages, which is what makes it the backbone of offline-first and collaborative apps."
```

```quiz
id: cr-crdt-cost
question: "The G-Set could not remove `alice`: she reappeared after merging with a replica that still had her. What does this reveal about the cost of CRDTs?"
options:
  - text: "Convergence is bought by restricting operations -- a grow-only set has no remove, because a removal cannot win against a concurrent presence under union -- and richer CRDTs that do support remove carry tombstones or per-element tags that only grow"
    correct: true
  - text: "The G-Set is simply buggy; a correct CRDT would have removed alice cleanly"
    correct: false
  - text: "CRDTs cannot store sets, only counters"
    correct: false
  - text: "The remove failed because the two replicas were partitioned"
    correct: false
explain: "The reappearance is not a bug; it is the convergence guarantee doing its job. Under union a remove on one replica cannot beat a concurrent presence on another, so a grow-only set genuinely has no remove. Supporting remove needs a richer type -- a two-phase set with tombstones, or an observed-remove set tagging each add with a unique id -- and both accumulate metadata that is never safe to discard, since forgetting a tombstone lets a stale add resurrect. That is the CRDT trade: automatic, coordination-free convergence in exchange for constrained operations and metadata you carry forever."
```
