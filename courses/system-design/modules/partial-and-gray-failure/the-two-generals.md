---
id: the-two-generals
title: "The two generals"
summary: "The two-generals problem is the oldest result in the field and the one that explains why 'did my message arrive' has no certain answer over a channel that can lose messages. Two generals must agree to attack together, but their only link is messengers who may be captured, and no number of acknowledgements can ever make both sure the other is committed. This lesson walks the impossibility proof -- an induction on the last message -- and then reproduces its empirical shadow: a one-way cut where one node has the order and the other cannot tell whether the order or its acknowledgement was lost. It ends with what you actually do instead: idempotency and retries, not certainty."
minutes: 30
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "State the two-generals problem and why agreement over a lossy channel is impossible with a finite protocol"
  - "Follow the impossibility proof as an induction that removes the last message"
  - "Explain why an acknowledgement does not resolve 'did my message arrive', because the ack needs its own ack forever"
  - "Reproduce the epistemic gap: one node holds the order while the other cannot tell the order from its ack was lost"
  - "Say what engineering does instead -- at-least-once plus idempotency, or at-most-once -- since exactly-once is unreachable"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "Some Constraints and Trade-offs in the Design of Network Communications (Akkoyunlu, Ekanadham, Huber, 1975)"
    url: https://dl.acm.org/doi/10.1145/800213.806523
resources:
  - title: "Two Generals' Problem"
    url: https://en.wikipedia.org/wiki/Two_Generals%27_Problem
    kind: article
  - title: "Notes on Data Base Operating Systems (Gray, 1978)"
    url: https://link.springer.com/chapter/10.1007/3-540-08755-9_9
    kind: reference
---

Everything so far in this part has been about what you cannot observe: a slow node from a dead one, a
lost request from a lost reply, a healthy node from a lying one. The two-generals problem is the
result that sits underneath all of them. It is a toy story with a hard theorem inside it, and once you
have seen it you will recognise its shape in TCP, in message queues, in payment systems, and in every
argument about "exactly-once delivery."

Two generals have surrounded a city. Their armies sit on opposite hills, and they will win only if
both attack at the same dawn; if one attacks alone it is destroyed. The only way to communicate is to
send a messenger through the valley the enemy holds, and any messenger may be captured, so any message
may simply never arrive. General A decides on dawn and sends a messenger: "attack at dawn." Now ask
the question this whole part has been circling: **does A know the message arrived?**

A does not, and cannot, from sending alone. So B, on receiving the order, sends a messenger back:
"acknowledged, attacking at dawn." Now A knows B got the order. But does *B* know that A got the
acknowledgement? B does not -- that messenger might have been captured too. And B will not attack
unless it is sure A is attacking, because an attack alone is suicide. So A must acknowledge the
acknowledgement. And now A does not know *that* arrived. The messengers can run back and forth all
night and the problem never closes: whoever sent the most recent message is always in doubt about
whether it got through, and so cannot be sure the other will act.

## The proof: remove the last message

The informal regress above is made rigorous by a short proof by contradiction, and it is worth doing
slowly because the technique -- reasoning about the last message -- recurs throughout distributed
systems.

Suppose, for contradiction, that there exists a protocol that **guarantees** both generals attack
together, and that uses a finite number of messages in the worst case. Among all the protocols that
work, take one that uses the fewest messages. Now look at the **last** message that protocol sends.

```mermaid
flowchart TB
  A["Assume a guaranteed protocol<br/>with the fewest messages"] --> B["Look at its LAST message"]
  B --> C{"Did the last message arrive?"}
  C -->|"sender cannot know -- it may be captured"| D["The outcome cannot depend<br/>on it arriving"]
  D --> E["So the last message is unnecessary:<br/>remove it, still guaranteed"]
  E --> F["A shorter guaranteed protocol exists --<br/>contradicts 'fewest messages'"]
  F --> G["No such protocol can exist"]
```

The sender of that last message cannot know whether it arrived -- it is, after all, the last message,
with no acknowledgement coming back for it. For the protocol to be *guaranteed*, the correct outcome
must hold whether or not that message arrived, because its sender cannot condition behaviour on an
event it cannot observe. But then the message changes nothing about the guarantee, so you can delete
it and still have a guaranteed protocol -- one message shorter. That contradicts the assumption that
you already had the shortest. The same argument applies to the new last message, and the next, peeling
messages off until none remain; and zero messages plainly cannot coordinate two generals who have not
even agreed on a dawn. The assumption was false: **no finite protocol can guarantee agreement over a
channel that may lose messages.**

Notice what the proof does *not* say. It does not say you cannot usually succeed -- you can, easily,
with very high probability. It says you cannot reach **certainty**, and specifically you cannot reach
**common knowledge**: the state where A knows B knows A knows ... all the way down. Every
acknowledgement adds one level -- A knows B received it -- but there is always one more level
unconfirmed, held by whoever spoke last. That infinite ladder is the real content of the result.

```mermaid
sequenceDiagram
  participant A as General A
  participant B as General B
  A->>B: attack at dawn
  Note over B: B knows the plan
  B->>A: acknowledged
  Note over A: A knows B knows
  A->>B: ack the ack
  Note over B: B knows A knows B knows
  B->>A: ...
  Note over A,B: one end is always<br/>unsure of its last message
```

## The empirical shadow

You cannot run an infinite regress in a container, but you can reproduce the exact moment the regress
is about: one node holds the order, and the other has no way to tell whether the order or its
acknowledgement was the thing that got lost. The messengers are UDP datagrams -- fire-and-forget, no
handshake, exactly the lossy channel the story needs -- and we make the loss deterministic by cutting
one direction by hand, so the lab shows the gap every run rather than waiting for a random drop.

Two `nicolaka/netshoot` nodes with `--cap-add NET_ADMIN`, each running a UDP receiver that appends
every datagram to a log:

```console runnable
$ docker network create twonet
93b2c4e0b1a368ed174fd111c20686b535fc71dd34fb7df07edef436da9a4355
$ docker run -d --name g1 --network twonet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
64e2ec17a7e3f241d18962dd76f20b7adb1da38b9fca34a03bd355079de12b43
$ docker run -d --name g2 --network twonet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
1aee61acb269de6131ab80bf8e7722959b46faadb050f5e2aba811ca91390980
$ docker exec -d g1 sh -c 'socat -u UDP-RECV:9000 OPEN:/tmp/rx.log,creat,append'
$ docker exec -d g2 sh -c 'socat -u UDP-RECV:9000 OPEN:/tmp/rx.log,creat,append'
```

Wait for both receivers to bind, because a datagram sent before the socket is listening is lost with
no trace -- which is true to the story but not what we are testing yet:

```console runnable
$ wait-for 'docker exec g1 sh -c 'ss -lun | grep -q :9000'' --timeout 15
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
$ wait-for 'docker exec g2 sh -c 'ss -lun | grep -q :9000'' --timeout 15
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
```

A healthy baseline, `round=1`: g1 sends the order to g2, g2 acknowledges to g1. With the link whole,
both messages land, and both logs gain a line:

```console runnable
$ docker exec g1 sh -c 'echo "order round=1" | socat -u - UDP-SENDTO:g2:9000'
$ wait-for 'docker exec g2 sh -c 'grep -q "order round=1" /tmp/rx.log'' --timeout 10
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
$ docker exec g2 sh -c 'echo "ack round=1" | socat -u - UDP-SENDTO:g1:9000'
$ wait-for 'docker exec g1 sh -c 'grep -q "ack round=1" /tmp/rx.log'' --timeout 10
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
```

Even here, where everything worked, the story's point already holds: g1 knows g2 got the order, but
g2 does not know g1 got the acknowledgement. The success was luck, not certainty. Now make the gap
visible. Cut the acknowledgement direction only -- messengers can still cross from g1 to g2, but not
back -- with a single drop rule on g1 for traffic coming from g2:

```console runnable
$ G2IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' g2)
$ docker exec g1 iptables -A INPUT -s "$G2IP" -j DROP
```

Send `round=2`. The order reaches g2, because the g1-to-g2 direction is intact; g2 acknowledges, and
that acknowledgement is dropped at g1:

```console runnable
$ docker exec g1 sh -c 'echo "order round=2" | socat -u - UDP-SENDTO:g2:9000'
$ wait-for 'docker exec g2 sh -c 'grep -q "order round=2" /tmp/rx.log'' --timeout 10
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
$ docker exec g2 sh -c 'echo "ack round=2" | socat -u - UDP-SENDTO:g1:9000'
```

Read the two logs. g2 has the `round=2` order; g1 does not have the `round=2` ack:

```console runnable
$ docker exec g2 cat /tmp/rx.log
order round=1
order round=2
$ docker exec g1 cat /tmp/rx.log
ack round=1
```

Stand where g1 stands. g1 sent the order and heard nothing back. From g1's seat, two worlds are
indistinguishable: the one where the order never reached g2 (so g2 is not attacking, and g1 must not
either), and the one where the order reached g2 and only the acknowledgement was lost (so g2 *is*
attacking, and g1 must too). These demand opposite actions, and g1 has exactly the same evidence --
silence -- in both. That is the two-generals problem reduced to one observable fact: **g2 holds the
order, and g1 cannot tell whether the order or its ack was the casualty.** No cleverness on g1's part
resolves it, because the question g1 would need to ask travels in the direction that no longer works.

## What you do instead

The result is not a counsel of despair; it is a map of which guarantees are purchasable. Since
exactly-once delivery -- "the operation happened, once, and both sides are certain" -- is unreachable,
real systems buy one of two weaker, achievable things and design around the gap:

- **At-least-once**: keep retrying until you get an acknowledgement, accepting that the operation may
  run more than once, and make it **idempotent** so a repeat is harmless -- a client-chosen key the
  server dedupes on, so the second "charge the card" with the same key returns the first result
  instead of charging again. This is how payment APIs, message queues and TCP-atop-UDP all work: the
  uncertainty is real, so you make the uncertain thing safe to repeat.
- **At-most-once**: send once, do not retry, and accept that the operation may not happen at all. You
  choose this when a duplicate is worse than a miss.

TCP itself is the most familiar witness to the theorem. Its three-way handshake and its
acknowledgements make a lost connection *unlikely*, not impossible -- the final ACK of the handshake
can be lost, and for a moment the two ends disagree about whether the connection is open, which is the
two-generals gap in the protocol you use every day. TCP does not defeat the result; it drives the
probability of a bad outcome low enough to ignore, and shoves the residue onto timeouts and retries.
That is the honest engineering answer to "did my message arrive": you cannot know for certain, so you
make not-knowing safe.

Heal the cut and capture the gap as the invariant -- g2 received the order, g1 did not receive the ack
-- asserted on the record rather than the live race:

```console runnable
$ netsim heal g1 g2
netsim: healed g1<->g2
$ docker exec g2 sh -c 'grep -q "order round=2" /tmp/rx.log' && cap order round=2 got=1 || cap order round=2 got=0
$ docker exec g1 sh -c 'grep -q "ack round=2" /tmp/rx.log' && cap ack round=2 got=1 || cap ack round=2 got=0
```

```task
id: tg-order-without-ack
title: "The order arrived; the ack did not"
goal: |
  The setup has built a network `tgnet` with two `nicolaka/netshoot` nodes `tg1` and `tg2`, both with
  NET_ADMIN, each running a UDP receiver on port 9000 that appends datagrams to `/tmp/rx.log`. A
  healthy `round=1` order-and-ack exchange has already completed both ways.

  Reproduce the two-generals gap deterministically and capture it.

  1. Cut the acknowledgement direction only: look up `tg2`'s IP and install
     `iptables -A INPUT -s <tg2-ip> -j DROP` inside `tg1`, so `tg2`-to-`tg1` datagrams are dropped
     while `tg1`-to-`tg2` still flows.
  2. Send a `round=2` order from `tg1` to `tg2` over UDP port 9000, then `wait-for` `tg2`'s log to
     contain `order round=2` (the order direction still works).
  3. Have `tg2` send an `ack round=2` back to `tg1`. It will be dropped.
  4. Capture `tg2`'s receipt of the order as event `order2` with `got=1` if its log has
     `order round=2`, else `got=0`. Capture `tg1`'s receipt of the ack as event `ack2` with `got=1`
     if its log has `ack round=2`, else `got=0`.
  5. Heal with `netsim heal tg1 tg2`.

  Capture each fact with `cap` and let the check assert the gap, not a live read.
hints:
  - "Read tg2's address with `docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' tg2`."
  - "Send a datagram from inside a node: `echo \"order round=2\" | socat -u - UDP-SENDTO:tg2:9000`."
  - "`docker exec tg2 sh -c 'grep -q \"order round=2\" /tmp/rx.log' && cap order2 got=1 || cap order2 got=0` records whichever happened."
  - "assert-evidence takes one --where predicate: assert `order2 --where got=1` and `ack2 --where got=0` separately."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f tg1 tg2 >/dev/null 2>&1 || true
  docker network rm tgnet >/dev/null 2>&1 || true
  docker network create tgnet >/dev/null
  docker run -d --name tg1 --network tgnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker run -d --name tg2 --network tgnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker exec -d tg1 sh -c 'socat -u UDP-RECV:9000 OPEN:/tmp/rx.log,creat,append'
  docker exec -d tg2 sh -c 'socat -u UDP-RECV:9000 OPEN:/tmp/rx.log,creat,append'
  wait-for 'docker exec tg1 sh -c 'ss -lun | grep -q :9000'' --timeout 15
  wait-for 'docker exec tg2 sh -c 'ss -lun | grep -q :9000'' --timeout 15
  docker exec tg1 sh -c 'echo "order round=1" | socat -u - UDP-SENDTO:tg2:9000'
  wait-for 'docker exec tg2 sh -c 'grep -q "order round=1" /tmp/rx.log'' --timeout 10
  docker exec tg2 sh -c 'echo "ack round=1" | socat -u - UDP-SENDTO:tg1:9000'
  wait-for 'docker exec tg1 sh -c 'grep -q "ack round=1" /tmp/rx.log'' --timeout 10
checks:
  - name: "tg2 received the round-2 order"
    run: assert-evidence order2 --where got=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "tg1 never received the round-2 ack"
    run: assert-evidence ack2 --where got=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the order direction really was intact -- tg2's log holds round=2"
    run: docker exec tg2 sh -c 'grep -c "order round=2" /tmp/rx.log'
    expect: "1"
    within: 15
solution: |
  G2IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' tg2)
  docker exec tg1 iptables -A INPUT -s "$G2IP" -j DROP
  docker exec tg1 sh -c 'echo "order round=2" | socat -u - UDP-SENDTO:tg2:9000'
  wait-for 'docker exec tg2 sh -c 'grep -q "order round=2" /tmp/rx.log'' --timeout 10
  docker exec tg2 sh -c 'echo "ack round=2" | socat -u - UDP-SENDTO:tg1:9000'
  docker exec tg2 sh -c 'grep -q "order round=2" /tmp/rx.log' && cap order2 got=1 || cap order2 got=0
  docker exec tg1 sh -c 'grep -q "ack round=2" /tmp/rx.log' && cap ack2 got=1 || cap ack2 got=0
  netsim heal tg1 tg2
```

Tidy up:

```console runnable
$ docker rm -f g1 g2
g1
g2
$ docker network rm twonet
twonet
```

The two generals is the floor under this whole part. It is why a failure detector is a guess and not a
measurement, why a retry must assume the operation might already have run, and why the consensus
protocols in the next parts never ask for certainty from a single exchange -- they ask for a majority
to agree, which is how a group of nodes manufactures a usable approximation of the common knowledge no
pair of nodes can ever reach alone. You cannot answer "did my message arrive." You can only make the
answer stop mattering.

```quiz
id: tg-impossible
question: "What exactly does the two-generals result prove?"
options:
  - text: "No protocol with a finite number of messages can guarantee that both generals attack together over a channel that may lose messages"
    correct: true
  - text: "Messages over a lossy channel are always lost, so the generals can never communicate at all"
    correct: false
  - text: "The generals can coordinate if and only if they send an odd number of messages"
    correct: false
  - text: "Agreement is possible but only if one general is designated the leader in advance"
    correct: false
explain: "The result is about certainty, not about usual success -- the generals can coordinate with very high probability. It says guaranteed agreement is impossible over a lossy channel with any finite protocol. The proof takes the shortest working protocol, observes that the sender of its last message cannot know the message arrived, concludes that message cannot affect the guarantee and can be removed, and repeats until no messages remain, which cannot coordinate anything. A designated leader does not help; the leader's final message faces the same doubt."
```

```quiz
id: tg-ack-regress
question: "General B receives the order and sends an acknowledgement. Why does that not resolve the problem?"
options:
  - text: "B now cannot know whether its acknowledgement arrived, so B is unsure whether A knows B is committed; acknowledging the acknowledgement just moves the same doubt to A, forever"
    correct: true
  - text: "Acknowledgements travel slower than orders, so they always arrive after the attack would begin"
    correct: false
  - text: "B's acknowledgement overwrites A's original order in the channel, cancelling it"
    correct: false
  - text: "It does resolve it; once B acknowledges, both generals have common knowledge of the plan"
    correct: false
explain: "Each message confirms the previous one but is itself unconfirmed, so whoever spoke last is always in doubt about whether their message got through. An ack gives A the fact 'B received the order', but B still does not know A received the ack, so B cannot be sure A knows B is committed. Acking the ack pushes the same gap back onto A. The ladder of 'A knows B knows A knows ...' never terminates, which is why common knowledge is unreachable over a lossy channel."
```

```quiz
id: tg-engineering
question: "Given that exactly-once delivery is impossible, what do real systems do instead?"
options:
  - text: "Choose at-least-once with idempotent operations so a repeat is harmless, or at-most-once when a duplicate is worse than a miss; drive the probability of a bad outcome low with retries and timeouts rather than seeking certainty"
    correct: true
  - text: "Use a faster network, which eliminates message loss and therefore the problem"
    correct: false
  - text: "Add a third node to vote, which breaks the tie and restores exactly-once"
    correct: false
  - text: "Encrypt the messages so they cannot be captured in transit"
    correct: false
explain: "Exactly-once is unreachable, so systems buy an achievable guarantee and design around the gap. At-least-once retries until acknowledged and makes operations idempotent with a client-chosen dedupe key, so running twice is safe -- how payment APIs and message queues work. At-most-once sends once and tolerates loss. TCP is the everyday witness: its handshake and acks make a bad outcome unlikely, not impossible -- the final ACK can be lost -- so it leans on timeouts and retries for the residue."
```
