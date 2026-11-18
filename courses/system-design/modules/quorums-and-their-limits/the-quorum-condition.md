---
id: the-quorum-condition
title: "The quorum condition"
summary: "A leaderless store writes to W of N replicas and reads from R of them, and the only thing that stops a read from missing a write is one inequality: R + W > N. This lesson derives that inequality from the pigeonhole principle rather than asserting it, shows that the guarantee holds for every possible placement of the read set and the write set, and names exactly what the overlap buys you. You exhaustively enumerate every read-set and write-set pair for small N and watch the number of disjoint pairs fall to zero the instant R + W crosses N. The point to carry forward is narrow and precise: the overlap puts a replica holding the latest completed write into the read set, and that is strictly less than consistency."
minutes: 30
objectives:
  - "Derive R + W > N from the pigeonhole principle, not as a rule to memorise but as a count that cannot fail"
  - "Show that the overlap is forced for every placement of the read set and the write set, not just the lucky ones"
  - "Compute the guaranteed overlap as max(0, W + R - N) and read off the common quorum shapes from it"
  - "Enumerate every read/write set pair for small N and watch disjoint pairs vanish exactly when R + W > N"
  - "State precisely what the overlap guarantees -- a replica with the latest completed write is read -- and what it does not"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 6: Replication (Quorums for reading and writing)"
    url: https://dataintensive.net/
  - title: "Dynamo: Amazon's Highly Available Key-value Store (DeCandia et al., 2007)"
    url: https://www.allthingsdistributed.com/files/amazon-dynamo-sosp2007.pdf
resources:
  - title: "Riak -- Replication Properties (N, R, W)"
    url: https://docs.riak.com/riak/kv/latest/developing/app-guide/replication-properties/index.html
    kind: reference
  - title: "Jepsen -- consistency models"
    url: https://jepsen.io/consistency
    kind: reference
---

The leaderless store has no node whose job is to put writes in order. The client sends a write to all
`N` replicas and calls it done once `W` of them acknowledge; it sends a read to all `N` and acts once
`R` of them answer. The earlier Replication part built that machinery and ran it on live containers.
This module asks the sharper question that the Consistency part is really about: when is that
arithmetic *enough*, and where does it quietly stop being enough? This first lesson pins down the one
case where it works, and does it as a proof rather than a slogan, because the whole module is a
catalogue of the ways the slogan misleads.

A quorum read and a quorum write each touch a subset of the `N` replicas. The write touches some set
of `W` of them; the read touches some set of `R` of them. Neither set is the whole cluster. So the
fear is simple and concrete: the read asks exactly the replicas that the write never reached, and
comes back having seen none of it. The question is not *does this ever happen* -- it is *can we make
it impossible by counting alone*, without any replica talking to any other, without a leader, without
a clock.

```mermaid
flowchart TB
  subgraph pool["N = 3 replicas"]
    A["r1"]
    B["r2"]
    C["r3"]
  end
  W["write set, size W"] -.-> A
  W -.-> B
  Rd["read set, size R"] -.-> B
  Rd -.-> C
  B:::shared
  classDef shared fill:#2563eb,color:#fff;
```

## The count that cannot fail

Think of the `N` replicas as `N` seats. A write puts a token on `W` of the seats; a read puts a token
on `R` of the seats. The read sees the write if and only if some seat carries both tokens. The
question "can the two sets be disjoint?" becomes "can `W` tokens and `R` tokens sit on `N` seats with
no seat holding two?"

If no seat holds two tokens, the write tokens and the read tokens occupy different seats, so together
they occupy `W + R` distinct seats. But there are only `N` seats. So a fully disjoint placement is
possible only when `W + R <= N`. Turn that around: when

```
R + W > N
```

there are more tokens than seats can hold without doubling up, and at least one seat must carry both.
That seat is a replica that took the write and answered the read. The latest completed write rides
into the read's response on it. This is the pigeonhole principle, nothing fancier, and the "nothing
fancier" is the point: the guarantee needs no coordination, no ordering, no agreement between
replicas. It is true because there is no room for it to be false.

The same count tells you *how much* overlap you are forced to get, not merely that you get some. The
smallest the overlap can be is the leftover after the two sets have spread as far apart as `N` seats
allow:

```
guaranteed overlap = max(0, W + R - N)
```

For `N = 3, W = 2, R = 2` that is `max(0, 1) = 1`: at least one shared replica, always. For
`N = 3, W = 1, R = 1` it is `max(0, -1) = 0`: no shared replica guaranteed, and a stale read is a
coin flip. For `N = 5, W = 3, R = 3` it is `max(0, 1) = 1`. The quantity is never negative because
sets cannot overlap by a negative amount; the `max(0, ...)` is doing honest work.

## For every placement, not the lucky ones

The subtle thing the formula claims, and the thing worth proving to yourself rather than trusting, is
the word *every*. It is easy to find one write set and one read set that happen to overlap even when
the rule is broken -- you got lucky. The rule promises the overlap holds no matter which `W` replicas
the write landed on and no matter which `R` the read happens to ask, including the single worst
adversarial pairing. The only way to be sure of "every" is to look at every one, so do that: enumerate
all write sets of size `W` and all read sets of size `R` over `N` replicas, and count how many pairs
come out disjoint.

Represent each subset as a bitmask over the `N` replicas. A bit set means that replica is in the set.
Two sets are disjoint exactly when their masks share no bit, which is a bitwise AND of zero. This is a
few lines of POSIX shell -- no services, no network, just counting:

```console runnable
$ $ mkdir -p ~/lab/quorums && cd ~/lab/quorums
bash: $: command not found
$ $ cat > enum.sh <<'EOF'
#!/bin/sh
# enum.sh N W R  -- count read/write set pairs and how many are disjoint
N=$1; W=$2; R=$3
popcount() { n=$1; c=0; while [ "$n" -gt 0 ]; do c=$((c + (n & 1))); n=$((n >> 1)); done; echo "$c"; }
max=$(( (1 << N) - 1 ))
pairs=0; disjoint=0
w=0
while [ "$w" -le "$max" ]; do
  if [ "$(popcount "$w")" -eq "$W" ]; then
    r=0
    while [ "$r" -le "$max" ]; do
      if [ "$(popcount "$r")" -eq "$R" ]; then
        pairs=$((pairs + 1))
        [ $((w & r)) -eq 0 ] && disjoint=$((disjoint + 1))
      fi
      r=$((r + 1))
    done
  fi
  w=$((w + 1))
done
echo "N=$N W=$W R=$R pairs=$pairs disjoint=$disjoint overlap_floor=$(( W + R - N > 0 ? W + R - N : 0 ))"
EOF
bash: $: command not found
$ $ chmod +x enum.sh
bash: $: command not found
```

The canonical Dynamo quorum, `N = 3, W = 2, R = 2`, has nine pairs of sets, and not one of them is
disjoint:

```console runnable
$ $ cd ~/lab/quorums && sh enum.sh 3 2 2
bash: $: command not found
```

Drop the read to a single replica so the rule breaks -- `1 + 2 = 3`, not greater than `3` -- and the
disjoint pairs appear. These are the exact configurations in which a read misses the write:

```console runnable
$ $ cd ~/lab/quorums && sh enum.sh 3 1 2
bash: $: command not found
```

Scale up and the pattern is unmoved. `N = 5` with a majority each way overlaps everywhere; shave the
read down and the gaps return:

```console runnable
$ $ cd ~/lab/quorums && sh enum.sh 5 3 3 && sh enum.sh 5 2 3
bash: $: command not found
```

The number `disjoint` is zero in exactly the rows where `W + R > N` and positive everywhere else.
That is the inequality, verified by exhaustion rather than asserted, and it is the one load-bearing
fact under every leaderless store in production.

## Reading the shapes off the formula

Because the guarantee is pure counting, you get to pick where the cost lands. `W` and `R` trade
against each other under the fixed constraint `R + W > N`, and the choice is a statement about your
workload.

```mermaid
flowchart LR
  WN["W = N, R = 1<br/>write to all, read one"] --> RH["read-heavy:<br/>cheap fast reads,<br/>write stalls if any replica is down"]
  RN["W = 1, R = N<br/>write one, read all"] --> WH["write-heavy:<br/>cheap fast writes,<br/>read stalls if any replica is down"]
  MID["W = 2, R = 2 (N = 3)<br/>majority each way"] --> BAL["balanced:<br/>survives one node down<br/>on both paths"]
```

Set `W = N, R = 1` and every write goes to all `N` replicas while a read consults one. Overlap is
trivial -- the one you read definitely has it -- and reads are as cheap and fast as possible. The bill
arrives on the write path: it cannot complete if even a single replica is unreachable, because `W = N`
tolerates no absence. This is the right shape for data written rarely and read constantly.

Set `W = 1, R = N` for the mirror image: writes fly, reads are expensive and fragile. Set
`W = 2, R = 2` with `N = 3` for the balanced majority, which is the default worth memorising because
it survives exactly one node being down on *either* path -- the common failure, handled on both
sides. The general majority, `W = R = (N + 1) / 2` rounded up for odd `N`, gives `R + W = N + 1 > N`
with the smallest fan-out that still overlaps, which is why consensus systems and quorum stores alike
gravitate to odd `N` and simple majorities.

## What the overlap is, and what it is not

Here is the sentence to carry into the next two lessons, stated as narrowly as it is actually true:
`R + W > N` guarantees that **a replica holding the latest completed write is in the read set.** Read
it again and notice everything it does not say.

It does not say the read returns that value -- the overlapping replica sits in a set of answers, some
of which may be older, and the client still has to pick the newest by comparing version numbers. It
does not say two concurrent reads agree. It does not say a read that runs *during* a write sees a
consistent picture. It does not say the store is linearizable. And the word "completed" is load
bearing: a write that was reported failed, or that is still in flight, got onto some replicas without
ever becoming a completed `W`-quorum, and the overlap argument says nothing about those replicas
because it was only ever an argument about completed writes.

```mermaid
stateDiagram-v2
  [*] --> Guaranteed: R + W > N, write completed
  Guaranteed --> Guaranteed: a current replica is in every read set
  [*] --> NoGuarantee: R + W <= N
  NoGuarantee --> Stale: read set missed the write
  Guaranteed --> StillWeak: concurrent write, failed write,<br/>or linearizability wanted
  StillWeak --> Stale: overlap held and the read was still wrong
```

That last transition -- overlap held and the read was still wrong -- is not a contradiction and not a
bug. It is the gap between "a current value is present in the read set" and "the store is consistent,"
and that gap is the entire subject of the rest of this module. The next lesson walks into it on
purpose, with real replicas, and makes a strict quorum return a value that is stale or lost.

```quiz
id: tqc-pigeonhole
question: "Why does R + W > N force the read set and the write set to share a replica, for every possible placement of those sets?"
options:
  - text: "Two disjoint sets would occupy W + R distinct replicas, but there are only N; when W + R exceeds N there is no room to keep them apart, so at least one replica is in both"
    correct: true
  - text: "The coordinator sorts the replicas and always picks the overlapping one first"
    correct: false
  - text: "Replicas gossip among themselves so that a read is redirected to a replica that has the write"
    correct: false
  - text: "It does not force an overlap for every placement, only on average across many reads"
    correct: false
explain: "This is the pigeonhole principle with replicas as seats. A write puts tokens on W seats and a read on R seats; if no seat held both, the tokens would sit on W + R distinct seats. With only N seats that is possible only when W + R <= N. Once W + R > N there are more claimed seats than exist, so some seat is claimed twice -- a replica that took the write and answered the read. No coordination, ordering, or gossip is involved; the overlap is true because disjointness is arithmetically impossible, and that is why it holds for the worst placement, not just the average one."
```

```quiz
id: tqc-overlap-floor
question: "A store runs N = 5. You pick W = 4 and R = 2. How many replicas are you guaranteed to have in both the write set and the read set?"
options:
  - text: "At least one: max(0, W + R - N) = max(0, 4 + 2 - 5) = 1"
    correct: true
  - text: "At least two, because R = 2 and both reads land on written replicas"
    correct: false
  - text: "Zero, because W + R - N could be negative"
    correct: false
  - text: "Exactly four, the size of the write set"
    correct: false
explain: "The guaranteed overlap is max(0, W + R - N). Here W + R = 6 and N = 5, so the floor is 1: no matter which four replicas took the write and which two the read asks, at least one replica is in both. It is not two -- the read has only two slots and one of them can land on the single replica the write missed. It is not zero -- 6 > 5 means a fully disjoint placement is impossible. The max(0, ...) guard only matters when W + R <= N, where it correctly reports no guarantee rather than a nonsensical negative overlap."
```

```quiz
id: tqc-what-it-buys
question: "A strict quorum with R + W > N is in force and a write has completed. What exactly does the overlap guarantee about a subsequent quorum read?"
options:
  - text: "A replica holding the latest completed write is in the read set; the client must still pick it out of a set of answers by version, and nothing is promised about concurrent or failed writes or about linearizability"
    correct: true
  - text: "The read returns the latest value directly, with no reconciliation needed, because overlapping replicas suppress the stale ones"
    correct: false
  - text: "Every replica in the read set holds the latest value, since the quorum synchronises them"
    correct: false
  - text: "The store is linearizable, because an overlap is exactly what linearizability requires"
    correct: false
explain: "The overlap is a narrow, powerful fact and nothing more: a replica with the latest completed write is present in the read set. That replica sits beside others that may be behind, so the read returns a set of versions and the client reconciles by taking the newest. The guarantee is silent about writes that are concurrent, still in flight, or were reported failed, because those are not completed writes, and it does not make the store linearizable -- a point the third lesson reproduces directly. Treating R + W > N as 'consistent reads' is the single most common misreading of the rule, and the rest of this module exists to correct it."
```

## Practice

```task
id: xq-enumerate-the-overlap
title: "Prove the inequality by exhaustion"
goal: |
  Work in `/home/learner/lab/quorums/condition`. The setup has created the directory and nothing
  else. You will write the enumerator yourself and let it settle the inequality.

  Write a POSIX shell script `enum.sh` that takes three arguments `N W R` and prints a single line of
  the exact form:

      N=<n> W=<w> R=<r> pairs=<p> disjoint=<d>

  where `pairs` is the number of (write set, read set) pairs with the write set of size `W` and the
  read set of size `R` over `N` replicas, and `disjoint` is how many of those pairs share no replica.
  Represent each subset as a bitmask from 0 to 2^N - 1, keep only the masks whose set-bit count equals
  the required size, and treat two sets as disjoint when their bitwise AND is zero.

  Run it for the balanced quorum `3 2 2` and for the broken `3 1 1`, and leave the script in place.
hints:
  - "A set-bit counter: while the number is above zero, add its lowest bit (n & 1) to a running count and shift right (n >> 1)."
  - "POSIX shell arithmetic supports & and >> inside $(( )), so `[ $((w & r)) -eq 0 ]` tests disjointness."
  - "Loop a mask variable from 0 to $(( (1 << N) - 1 )) for both the write set and the read set; keep only masks whose popcount matches W or R."
setup: |
  mkdir -p /home/learner/lab/quorums/condition
  rm -f /home/learner/lab/quorums/condition/enum.sh
checks:
  - name: "the balanced quorum 3 2 2 has nine pairs and none disjoint"
    run: cd /home/learner/lab/quorums/condition && test -s enum.sh && sh enum.sh 3 2 2
    expect: "N=3 W=2 R=2 pairs=9 disjoint=0"
  - name: "the broken quorum 3 1 1 leaves disjoint pairs behind"
    run: cd /home/learner/lab/quorums/condition && sh enum.sh 3 1 1
    expect: "N=3 W=1 R=1 pairs=9 disjoint=6"
  - name: "a five-replica majority overlaps everywhere"
    run: cd /home/learner/lab/quorums/condition && sh enum.sh 5 3 3
    expect: "N=5 W=3 R=3 pairs=100 disjoint=0"
solution: |
  cd /home/learner/lab/quorums/condition
  cat > enum.sh <<'EOF'
  #!/bin/sh
  N=$1; W=$2; R=$3
  popcount() { n=$1; c=0; while [ "$n" -gt 0 ]; do c=$((c + (n & 1))); n=$((n >> 1)); done; echo "$c"; }
  max=$(( (1 << N) - 1 ))
  pairs=0; disjoint=0
  w=0
  while [ "$w" -le "$max" ]; do
    if [ "$(popcount "$w")" -eq "$W" ]; then
      r=0
      while [ "$r" -le "$max" ]; do
        if [ "$(popcount "$r")" -eq "$R" ]; then
          pairs=$((pairs + 1))
          [ $((w & r)) -eq 0 ] && disjoint=$((disjoint + 1))
        fi
        r=$((r + 1))
      done
    fi
    w=$((w + 1))
  done
  echo "N=$N W=$W R=$R pairs=$pairs disjoint=$disjoint"
  EOF
  chmod +x enum.sh
```

A quorum is counting, and `R + W > N` is the count coming out in your favour for every placement,
provable by looking at all of them. The guarantee it buys is exact and narrow: a replica with the
latest completed write is in your read set. Everywhere that sentence is weaker than you wanted it to
be is where this module goes next.
