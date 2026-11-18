---
id: gossip-and-anti-entropy
title: "Gossip and anti-entropy"
summary: "A cluster of any size needs every node to know, roughly, who else is in the cluster -- and it must learn that without a central registry, because the registry would be the single point of failure and the scaling bottleneck the whole design was meant to avoid. Gossip solves it the way a rumour spreads: each node periodically tells a random peer what it knows, and membership facts reach everyone in a logarithmic number of rounds, resilient to lost messages and dying nodes. This lesson runs a real gossip cluster with Serf, watches a join reach a node it never spoke to directly, and shows anti-entropy repair a view that a partition left stale. You prove convergence by asserting the eventual agreement, not by racing the gossip."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Explain why cluster membership is spread by gossip rather than a central registry or a broadcast"
  - "Describe one gossip round and why a fact reaches every node in a logarithmic number of rounds"
  - "Tell rumour-mongering apart from anti-entropy, and say why a real system runs both"
  - "Resolve conflicting views with a per-member incarnation number, so a newer fact wins"
  - "Run a Serf cluster, watch a join and a leave converge on an indirect node, and heal a stale view"
  - "Assert the eventual agreement as an invariant with captured evidence instead of grading a live round"
sources:
  - title: "Dynamo: Amazon's Highly Available Key-value Store (DeCandia et al., 2007)"
    url: https://www.allthingsdistributed.com/files/amazon-dynamo-sosp2007.pdf
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Chapter 10)"
    url: https://dataintensive.net/
resources:
  - title: "Epidemic Algorithms for Replicated Database Maintenance (Demers et al., 1987)"
    url: https://dl.acm.org/doi/10.1145/41840.41841
    kind: reference
    note: "The paper that named rumour-mongering and anti-entropy and worked out the round counts."
  - title: "Serf: gossip-based membership and failure detection"
    url: https://www.serf.io/docs/internals/gossip.html
    kind: docs
    note: "The tool this lesson drives; its internals page describes the gossip and anti-entropy it runs."
---

Every distributed system eventually needs an answer to a question that sounds trivial and is not: who
is in the cluster right now? A load balancer needs the list of live backends. A sharded store needs
to know which nodes own which keys, which it cannot know without knowing which nodes exist. A
consensus group needs its own membership before it can count a majority. On one machine there is no
such question -- the process is the cluster -- so this is another thing distribution forces on you
that the single box never did.

The tempting answer is a registry: one service that every node registers with and queries. It is also
the wrong answer for anything that has to stay up, and for the same two reasons every centralised
answer is wrong in this course. The registry is a single point of failure -- when it is unreachable,
nobody can learn membership, so a component whose entire job is to help the cluster survive node loss
is itself a node whose loss stops the cluster. And it is a bottleneck -- every node polling one service
for the member list is load that grows with the cluster the list describes. You can make the registry
itself fault-tolerant with the consensus from the previous parts (that is exactly what etcd and
ZooKeeper are for, and the next module uses them), but for plain liveness -- is node 47 up? -- paying
for a consensus round on every membership change is far more coordination than the problem needs.

## Spread it like a rumour

Gossip takes the opposite stance: there is no authority, and no node ever has to talk to every other
node. Each node keeps its own local view of the membership -- a table of who it believes is alive,
suspect or gone -- and on a fixed interval it picks **one** random peer and exchanges views with it.
That is the whole mechanism. A fact that starts on one node (node 9 just joined) is told to one random
peer this round; next round both of them tell one random peer each; the round after, up to four nodes
know and spread it, then eight. The number of informed nodes roughly doubles each round, so a fact
reaches all `N` nodes in about `log2(N)` rounds -- twenty rounds for a million nodes. This is why
gossip is called **epidemic**: it is literally the maths of an infection, and it is why the approach
scales to clusters a broadcast or a registry could never serve.

```mermaid
flowchart TB
  subgraph r0["round 0"]
    a0["n1 knows: n9 joined"]
  end
  subgraph r1["round 1"]
    a1["n1"] --> b1["n4"]
  end
  subgraph r2["round 2"]
    a2["n1"] --> c2["n7"]
    b2["n4"] --> d2["n2"]
  end
  subgraph r3["round 3 -- 8 nodes know, and so on"]
    a3["n1"] --> e3["n5"]
    c3["n7"] --> f3["n8"]
    b3["n4"] --> g3["n6"]
    d3["n2"] --> h3["n3"]
  end
```

Three properties fall out of picking a random peer each round, and together they are the reason gossip
is everywhere -- Dynamo, Cassandra, Consul, Serf, Kubernetes' older membership layers. It needs **no
coordinator**, so there is nothing whose failure stops it. It is **robust to loss**: if a gossip
message is dropped, the fact is simply re-sent next round to a different peer, so no single lost packet
loses information -- redundancy is built into the randomness. And the per-node load is **constant**:
each node sends and receives a fixed amount per round no matter how large the cluster grows, because it
always talks to exactly one peer. A broadcast, by contrast, makes every node send to every other, which
is `N` messages per node per round and falls over long before gossip breaks a sweat.

The cost you pay for all of that is the one the CAP and consistency parts taught you to expect:
membership is **eventually consistent**. At any instant, two nodes may hold different views -- one has
heard about the join, the other has not yet -- and that is not a bug, it is the design. Gossip promises
only that *if changes stop, every node converges to the same view* within a bounded number of rounds. A
system built on gossip membership must be correct while views disagree, never assuming its own list is
the global truth -- the same lesson partial failure taught, now baked into the membership layer itself.

## Rumour-mongering is fast; anti-entropy is sure

There is a subtlety the infection picture glosses over. In the pure rumour model, a node spreads a
fact only while the fact is "hot" and stops once it keeps hearing the fact back from peers who already
know it -- otherwise every node would gossip every fact forever and the traffic would never die down.
That stopping rule is what keeps gossip cheap, and it is also what makes pure rumour-mongering
**probabilistic**: there is a small chance a fact goes cold before it has reached the last few nodes,
so a handful of nodes can simply miss an update. For membership that is usually fine -- they will learn
it on the next change -- but "usually fine" is not a guarantee, and some facts matter.

So real systems pair rumour-mongering with **anti-entropy**. Where rumour-mongering spreads *new*
changes fast and then goes quiet, anti-entropy is a slower, periodic background process in which a node
picks a random peer and the two reconcile their **entire** state -- not just recent changes, the whole
membership table -- and each adopts anything the other knew that it did not. Anti-entropy is the
guarantee: even if every rumour about a change was lost, the next full reconciliation copies it across,
so the cluster is certain to converge eventually. The names come from the Demers paper that first
separated them: rumour-mongering for speed, anti-entropy for certainty, and the combination for both.

```mermaid
sequenceDiagram
  participant A as n1 (full state: n2,n3 alive)
  participant B as n4 (full state: n3 failed, n5 alive)
  Note over A,B: anti-entropy: periodic full push-pull
  A->>B: here is my entire view
  B->>A: here is my entire view
  Note over A,B: each merges the other's view
  Note over A: learns n5 alive, n3 failed
  Note over B: learns n2 alive
  Note over A,B: both now hold n2,n3(failed),n5 -- converged
```

When two reconciling nodes disagree about the *same* member -- one says node 3 is alive, the other says
it failed -- merging needs a tiebreak, and a wall clock will not do it (the clock parts of this course
spent three modules on why). Gossip membership tiebreaks with a per-member **incarnation number**: a
counter the member itself owns and increments. A fact about node 3 carries node 3's incarnation, and a
higher incarnation always wins over a lower one. This is what lets a node **refute** a false rumour of
its own death: if the cluster is gossiping "node 3 failed at incarnation 7," node 3 -- which is alive,
it was only briefly unreachable -- bumps itself to incarnation 8 and gossips "node 3 alive at 8," and
because 8 beats 7 the refutation wins everywhere. You will see exactly this mechanism again next lesson
as the backbone of SWIM's suspicion. For now, hold the rule: newer incarnation wins, and a member is
the authority on its own aliveness.

## A real gossip cluster

Serf is HashiCorp's standalone implementation of gossip membership with SWIM failure detection -- the
same library that sits under Consul -- and its command line lets you watch every idea above on a live
cluster. Build one small image that compiles the `serf` binary from source -- HashiCorp stopped
publishing prebuilt `serf` binaries, so a multi-stage build is the portable way to get one -- plus the
`tc` and `iptables` that `netsim` needs to shape a link later:

```sh runnable
docker build -t membership-lab - <<'EOF'
FROM golang:1.23-bookworm AS build
RUN GOBIN=/out go install github.com/hashicorp/serf/cmd/serf@v0.10.1
FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
      iproute2 iptables iputils-ping ca-certificates \
 && rm -rf /var/lib/apt/lists/*
COPY --from=build /out/serf /usr/local/bin/serf
EOF
```

Start three agents on a network of their own. Each binds its gossip port to its own container IP and
keeps the control RPC on localhost; each launches with `--cap-add NET_ADMIN` so a later step can cut
its links. `-profile=local` tells Serf these peers share one host, so it gossips on the sub-second
timers meant for a local cluster instead of the slower LAN defaults tuned for machines spread across a
datacenter -- the mechanism is identical, only the intervals tighten. Nothing is joined yet -- three
agents, three clusters of one:

```sh runnable
docker network create memnet
for N in n1 n2 n3; do
  docker run -d --name "$N" --network memnet --cap-add NET_ADMIN -e NODE="$N" membership-lab \
    sh -c 'exec serf agent -node="$NODE" -bind=$(hostname -i | cut -d" " -f1):7946 -rpc-addr=127.0.0.1:7373 -profile=local -log-level=warn'
done
```

Do not sleep and hope the agents are up. **Wait for** the RPC to answer on each, then join them into
one cluster by pointing two of them at the third:

```console runnable
$ wait-for --timeout 30 -- docker exec n1 serf members
wait-for: timed out after 30s waiting for: docker exec n1 serf members
--- last attempt ---
Error response from daemon: No such container: n1
$ docker exec n2 serf join n1:7946
Error response from daemon: No such container: n2
$ docker exec n3 serf join n1:7946
Error response from daemon: No such container: n3
```

Now every node should list all three as `alive`. Wait for the cluster to converge rather than reading
it the instant after the join, which might race the first gossip round:

```console runnable
$ wait-for 'test "$(docker exec n1 serf members -status alive | grep -cE "n[0-9]")" -ge 3' --timeout 30
wait-for: timed out after 30s waiting for: test "$(docker exec n1 serf members -status alive | grep -cE "n[0-9]")" -ge 3
--- last attempt ---
Error response from daemon: No such container: n1
$ docker exec n1 serf members
Error response from daemon: No such container: n1
```

The `status` column is the whole membership model in one word: `alive`, `failed` (SWIM noticed it stop
answering, next lesson), or `left` (it announced a graceful departure). Every node converges on the
same three rows, and no node had to be told about the others by an authority -- they gossiped.

## A join reaches a node it never spoke to

Here is the property that makes it gossip and not just "everyone connects to everyone." Bring up a
fourth agent and join it to `n1` **only** -- `n4` and `n3` never exchange a join:

```console runnable
$ docker run -d --name n4 --network memnet --cap-add NET_ADMIN -e NODE=n4 membership-lab \
    sh -c 'exec serf agent -node="$NODE" -bind=$(hostname -i | cut -d" " -f1):7946 -rpc-addr=127.0.0.1:7373 -profile=local -log-level=warn'
Unable to find image 'membership-lab:latest' locally
docker: Error response from daemon: failed to resolve reference "docker.io/library/membership-lab:latest": docker.io/library/membership-lab:latest: not found

Run 'docker run --help' for more information
$ wait-for --timeout 30 -- docker exec n4 serf members
wait-for: timed out after 30s waiting for: docker exec n4 serf members
--- last attempt ---
Error response from daemon: No such container: n4
$ docker exec n4 serf join n1:7946
Error response from daemon: No such container: n4
```

`n1` learns about `n4` directly. But within a round or two, `n3` -- which only ever talked to `n1` and
`n2` -- knows about `n4` as well, because `n1` gossiped it onward. Wait for `n4` to show up `alive` in
`n3`'s view, the view of a node it never joined:

```console runnable
$ wait-for 'docker exec n3 serf members -name n4 -status alive | grep -q n4' --timeout 30
wait-for: timed out after 30s waiting for: docker exec n3 serf members -name n4 -status alive | grep -q n4
--- last attempt ---
Error response from daemon: No such container: n3
$ docker exec n3 serf members
Error response from daemon: No such container: n3
```

That indirect arrival is the infection in action. Multiply it by a thousand nodes and the same twenty
or so rounds carry the fact to all of them, with every node still talking to just one peer per round.

## Anti-entropy heals a stale view

Now show why the full-state reconciliation matters. Cut `n3` off from the rest with `netsim`, so it
misses whatever is gossiped while it is isolated:

```console runnable
$ netsim partition n3 n1
netsim: cannot resolve IPs for n3/n1
$ netsim partition n3 n2
netsim: cannot resolve IPs for n3/n2
$ netsim partition n3 n4
netsim: cannot resolve IPs for n3/n4
```

While `n3` is in the dark, make `n4` leave the cluster gracefully. A `serf leave` is announced to the
reachable members, who mark `n4` as `left` -- but `n3` hears none of it:

```console runnable
$ docker exec n4 serf leave
Error response from daemon: No such container: n4
$ wait-for 'docker exec n1 serf members -name n4 -status left | grep -q n4' --timeout 30
wait-for: timed out after 30s waiting for: docker exec n1 serf members -name n4 -status left | grep -q n4
--- last attempt ---
Error response from daemon: No such container: n1
```

At this moment the cluster disagrees: `n1` and `n2` know `n4` is gone, and `n3`, cut off, still lists
`n4` as `alive`. That is the stale view. Heal the partition and `n3` reconnects; the next rounds of
gossip and the periodic anti-entropy push-pull copy the full current state across, and `n3` catches up
to `n4` being `left` without anyone resending the original announcement:

```console runnable
$ netsim heal
netsim: reset
$ wait-for 'docker exec n3 serf members -name n4 | grep -qvw alive' --timeout 60
wait-for: timed out after 60s waiting for: docker exec n3 serf members -name n4 | grep -qvw alive
--- last attempt ---
Error response from daemon: No such container: n3
$ docker exec n3 serf members
Error response from daemon: No such container: n3
```

The point is not the specific timing -- reconnection and reconciliation take a variable number of
rounds -- but the guarantee: once the link is back and changes have stopped, `n3`'s view converges to
match the others. Convergence is what gossip promises, and anti-entropy is why it is a promise and not
a hope.

```console runnable
$ docker rm -f n1 n2 n3 n4
$ docker network rm memnet
memnet
```

## Prove the convergence, not the round

Whether a given gossip fact has reached a given node at the exact instant a check looks is a property
of which random peers were picked in the last few rounds -- it varies run to run, so grading it live
would flake. The durable facts are the eventual ones: the join did reach the indirect node, the leave
did reach it, and the cluster agreed again at the end. You wait for each eventual state, capture that it
was reached, and assert the invariants over the captured evidence.

```task
id: xgae-converge
title: "Watch a join and a leave converge"
goal: |
  The setup has built a Serf cluster of three agents -- `g1`, `g2`, `g3` on `memnet`, each with
  `--cap-add NET_ADMIN` -- all showing each other `alive`, plus a fourth agent `g4` that is running
  but has not joined.

  Make `g4` join through `g1` only, then leave, and prove the change reached a node it never spoke to.

  1. Join `g4` to the cluster by pointing it at `g1` alone, with `serf join`.
  2. Wait until `g3` -- which `g4` never joined -- reports `g4` as `alive` (gossip carried it there).
     Capture event `join_reached` with `ok=1` if it arrived before the timeout, `ok=0` if not.
  3. Make `g4` leave gracefully with `serf leave`.
  4. Wait until `g3` reports `g4` as `left` (status is no longer `alive`). Capture `leave_reached`
     with `ok=1` on success, `ok=0` on timeout.

  Each arrival is a timing-dependent gossip round, so wait for the eventual state and capture it; let
  the checks assert the invariant rather than racing a round.
hints:
  - "`docker exec g4 serf join g1:7946` joins through g1 only; g4 and g3 never exchange a join."
  - "`serf members -name g4 -status alive` prints g4 only when g4 is alive in that node's view; pipe to `grep -q g4` for a yes/no."
  - "Wrap the poll in wait-for: `wait-for 'docker exec g3 serf members -name g4 -status alive | grep -q g4' --timeout 40 && cap join_reached ok=1 || cap join_reached ok=0`."
  - "After `serf leave`, wait for g4 to stop being alive in g3's view: `serf members -name g4 | grep -qvw alive` is true once the status is left."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f g1 g2 g3 g4 >/dev/null 2>&1 || true
  docker network rm memnet >/dev/null 2>&1 || true
  if ! docker image inspect membership-lab >/dev/null 2>&1; then
    docker build -t membership-lab - <<'DOCKER'
  FROM golang:1.23-bookworm AS build
  RUN GOBIN=/out go install github.com/hashicorp/serf/cmd/serf@v0.10.1
  FROM debian:bookworm-slim
  RUN apt-get update && apt-get install -y --no-install-recommends \
        iproute2 iptables iputils-ping ca-certificates \
   && rm -rf /var/lib/apt/lists/*
  COPY --from=build /out/serf /usr/local/bin/serf
  DOCKER
  fi
  docker network create memnet >/dev/null
  for N in g1 g2 g3 g4; do
    docker run -d --name "$N" --network memnet --cap-add NET_ADMIN -e NODE="$N" membership-lab \
      sh -c 'exec serf agent -node="$NODE" -bind=$(hostname -i | cut -d" " -f1):7946 -rpc-addr=127.0.0.1:7373 -profile=local -log-level=warn' >/dev/null
  done
  wait-for --timeout 40 -- docker exec g1 serf members
  wait-for --timeout 40 -- docker exec g4 serf members
  docker exec g2 serf join g1:7946 >/dev/null
  docker exec g3 serf join g1:7946 >/dev/null
  wait-for 'test "$(docker exec g1 serf members -status alive | grep -cE "g[0-9]")" -ge 3' --timeout 40
checks:
  - name: "the join reached g3, a node g4 never joined"
    run: assert-evidence join_reached --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the leave reached g3 as well"
    run: assert-evidence leave_reached --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the surviving three agree the cluster is three alive again"
    run: a=$(docker exec g1 serf members -status alive | grep -cE 'g[0-9]'); b=$(docker exec g3 serf members -status alive | grep -cE 'g[0-9]'); [ "$a" = 3 ] && [ "$b" = 3 ] && echo CONFIRMED
    expect: CONFIRMED
    within: 40
solution: |
  docker exec g4 serf join g1:7946
  wait-for 'docker exec g3 serf members -name g4 -status alive | grep -q g4' --timeout 40 && cap join_reached ok=1 || cap join_reached ok=0
  docker exec g4 serf leave
  wait-for 'docker exec g3 serf members -name g4 | grep -qvw alive' --timeout 40 && cap leave_reached ok=1 || cap leave_reached ok=0
```

Gossip is the membership layer almost every large system is built on, and it earns its place by
refusing to have an authority: no node is special, no node must reach every other, and the per-node
cost does not grow with the cluster. What it gives you is an eventually-consistent view, converged by
rumour for speed and guaranteed by anti-entropy, with incarnation numbers to settle disagreements. What
it does not give you by itself is a crisp decision that a node has *died* -- gossip spreads whatever the
membership layer concludes, but concluding it is a separate job. That job is failure detection, and the
next lesson is the SWIM protocol and the phi-accrual detector that do it.

```quiz
id: gae-why-gossip
question: "Why do large clusters spread membership by gossip instead of having every node register with and poll a central membership service?"
options:
  - text: "The central service is both a single point of failure -- when it is down nobody can learn membership -- and a bottleneck whose load grows with the cluster, while gossip has no coordinator and a constant per-node cost"
    correct: true
  - text: "Gossip is strongly consistent and a central registry is only eventually consistent, so gossip gives a more accurate member list"
    correct: false
  - text: "A central registry cannot store a list longer than a few hundred entries, which gossip overcomes"
    correct: false
  - text: "Gossip guarantees every node has an identical view at every instant, which a registry cannot"
    correct: false
explain: "A registry that every node depends on for liveness is itself a node whose failure stops the cluster from learning liveness, and every node polling it is load that scales with the thing being described. Gossip removes the authority entirely: each node talks to one random peer per round, so there is nothing whose loss is fatal and the per-node cost is flat as the cluster grows. The trade is that gossip is eventually consistent, not strongly consistent -- views disagree transiently and converge once changes stop, which is the opposite of the claim in the other options."
```

```quiz
id: gae-log-rounds
question: "A fact starts on one node of a 1000-node cluster. Roughly how many gossip rounds until every node knows it, and why?"
options:
  - text: "About log2(1000) is about 10 rounds, because the number of nodes that know the fact roughly doubles every round -- it spreads like an infection"
    correct: true
  - text: "About 1000 rounds, because each round the fact moves from one node to exactly one more"
    correct: false
  - text: "One round, because gossip broadcasts the fact to all nodes at once"
    correct: false
  - text: "About 500 rounds, because on average the fact reaches half the cluster per round"
    correct: false
explain: "Each informed node tells one random peer per round, so the count of nodes that know the fact roughly doubles each round: 1, 2, 4, 8, and so on. Doubling reaches N in about log2(N) rounds, so a thousand nodes take on the order of ten rounds and a million take about twenty. That logarithmic growth, with every node still sending to just one peer, is the whole reason gossip scales where a broadcast or a central poll does not."
```

```quiz
id: gae-anti-entropy
question: "What does anti-entropy add that pure rumour-mongering does not, and why run both?"
options:
  - text: "Rumour-mongering spreads new changes fast but stops once a fact goes cold, so a few nodes can miss it; anti-entropy periodically reconciles the full state between two nodes, guaranteeing a missed change is eventually copied across"
    correct: true
  - text: "Anti-entropy makes gossip strongly consistent, so running both removes the eventual-consistency window entirely"
    correct: false
  - text: "Anti-entropy is faster than rumour-mongering, so it replaces it once the cluster is large"
    correct: false
  - text: "Rumour-mongering handles joins and anti-entropy handles leaves; each covers a different kind of change"
    correct: false
explain: "A pure rumour stops being spread once nodes keep hearing it back -- which keeps traffic bounded but means a fact can go cold before the last few nodes hear it. Anti-entropy is the slower background sweep in which two nodes exchange their entire membership tables and adopt anything the other knew, so even a change whose every rumour was lost is certain to propagate on the next reconciliation. You run rumour-mongering for speed on fresh changes and anti-entropy for the guarantee of eventual convergence; neither makes gossip strongly consistent, and both handle every kind of change."
```

```quiz
id: gae-incarnation
question: "Two nodes reconcile and disagree about node 3: one says alive, one says failed. How is the conflict resolved, and how does node 3 defend itself against a false report of its own death?"
options:
  - text: "Each fact carries node 3's incarnation number, and the higher incarnation wins; node 3 refutes a false death by bumping its own incarnation and gossiping 'alive' at the new, higher number"
    correct: true
  - text: "The fact with the later wall-clock timestamp wins, and node 3 refutes by resending with the current time"
    correct: false
  - text: "The 'failed' fact always wins because a failure is more urgent than an aliveness claim"
    correct: false
  - text: "The two nodes ask a majority to vote on node 3's state, and the majority decides"
    correct: false
explain: "Gossip tiebreaks with a per-member incarnation counter the member itself owns, not a wall clock -- the clock lessons showed why comparing wall times across machines is unsafe. A higher incarnation always wins, which gives the member the last word on its own state: when it hears a rumour that it failed at incarnation 7, it increments to 8 and gossips 'alive at 8,' and because 8 beats 7 the refutation overtakes the false report everywhere. No majority vote is involved; that would be consensus, which is heavier than liveness needs."
```
