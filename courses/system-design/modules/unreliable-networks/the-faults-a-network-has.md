---
id: the-faults-a-network-has
title: "The faults a network has"
summary: "A network does not fail in one way, it fails in several, and a protocol that survives one can be destroyed by another. This lesson names the three faults that an asynchronous packet network can inflict on a message -- it can be dropped, delayed, or reordered -- and reproduces each on demand with netsim so you can see it rather than take it on faith. You dial total loss and watch a request vanish, dial in the latency of a real hop and watch a round trip grow, then reach past the dial to the netem underneath and make a stream of replies arrive out of the order they were sent. You finish by capturing which fault each experiment produced and asserting the invariant the injection guarantees, never the millisecond, which is the discipline every lab in this part uses."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Name the three faults an asynchronous network can inflict on a message: drop, delay, and reorder"
  - "Reproduce a dropped message with netsim loss and read it as total loss in a ping summary"
  - "Reproduce a delayed message with netsim delay and measure the round trip grow by what you dialled"
  - "Reproduce a reordered message with the netem reorder option and detect replies arriving out of sequence"
  - "Capture which fault each experiment produced and assert the invariant it guarantees, not the exact value"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 8: The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "The Network is Reliable (Bailis and Kingsbury, ACM Queue 2014)"
    url: https://queue.acm.org/detail.cfm?id=2655736
resources:
  - title: "tc-netem: network emulation with the Linux traffic control subsystem"
    url: https://man7.org/linux/man-pages/man8/tc-netem.8.html
    kind: reference
  - title: "Fallacies of Distributed Computing Explained (Rotem-Gal-Oz)"
    url: https://www.rgoarchitects.com/Files/fallacies.pdf
    kind: article
---

A single wire between two machines seems like it should either carry a message or not. It is more
generous with its failure modes than that. The network a distributed system actually runs on is a
chain of queues -- NICs, switches, routers, the kernel's own send and receive buffers -- and each
queue can be full, slow, or momentarily confused about order. Out of that come the three faults a
message can suffer, and they are worth naming precisely, because a protocol that tolerates one of
them can be wrecked by another.

A message can be **dropped**: it leaves the sender and never arrives, and nobody is told. A message
can be **delayed**: it arrives, but late, after the sender has given up or made a different decision.
And a message can be **reordered**: two messages sent in one order arrive in the other, so a reader
that trusts arrival order sees history backwards. There is a fourth that people reach for --
duplication, the same message delivered twice -- but duplication is really retransmission in
disguise, a response to one of the first three rather than a fault of the raw channel, and this part
treats it where it belongs, with retries. The raw asynchronous channel gives you drop, delay, and
reorder, and gives you no warning which one just happened.

```mermaid
flowchart TB
  S["sender emits<br/>msg 1, msg 2, msg 3"] --> Q{"the chain of queues"}
  Q -->|arrives on time, in order| OK["delivered: 1, 2, 3"]
  Q -->|a queue overflows| DROP["dropped: 2 never arrives<br/>delivered 1, 3"]
  Q -->|a queue is congested| DELAY["delayed: 1, 2, 3 arrive late"]
  Q -->|paths differ in cost| REORD["reordered: delivered 2, 1, 3"]
```

The reason this matters is that the three faults are **indistinguishable at the moment they happen**
and call for different responses. A drop means resend. A delay means wait, because resending adds
load to a channel that is already slow and may turn a delay into a drop. A reorder means your
assumption about order was never safe and you need sequence numbers or timestamps to repair it. You
cannot look at silence and know which fault you are in -- that unknowability is the whole subject of
the next two lessons -- but you can at least learn to produce each one deliberately, so that when you
design a protocol you are designing against faults you have actually seen rather than faults you have
only read about. That is what `netsim` is for.

## The dial, and what is under it

A network between two containers on one box is almost perfect: tens of microseconds round trip,
nothing dropped, order preserved. That is a terrible teacher, because every protocol looks correct on
it. `netsim` makes the three faults on demand. For loss and delay it drives `tc` with the `netem`
queueing discipline inside each container -- which is why a container that will be shaped is launched
with `--cap-add NET_ADMIN` and carries `tc` and `iptables` in its image, since the learner on the
node holds no capabilities and cannot shape anything from there. The dial exposes the two faults you
measure, `--delay` and `--loss`, and a `--rate` for bandwidth. The third fault, reorder, is a feature
of the same `netem` underneath, and near the end you reach past the dial and ask for it directly.

Stand up two `netshoot` containers on a bridge network. `netshoot` carries `ping`, `tc`, and the rest,
so nothing has to be installed.

```console runnable
$ docker network create faultnet
7f569e72c38e3349861781d6cd679fbb74d7937c99e691dc7f2beeb25236a257
$ docker run -d --name na --network faultnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
34fef3f798d2cd9ac9e644d0f43ef3caeb093ebf829533bd7e90a6eb81f3d56e
$ docker run -d --name nb --network faultnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
ff650a38b430875749127a83226523e52df95391cc172e370a1fc19f9c4845ff
```

Never shape a link you have not measured. Wait for the peer to answer rather than sleeping and
hoping, then read the baseline round trip:

```console runnable
$ wait-for --timeout 30 -- docker exec na ping -c1 -W1 nb
$ docker exec na ping -c 10 -q nb
PING nb (172.18.0.3) 56(84) bytes of data.

--- nb ping statistics ---
10 packets transmitted, 10 received, 0% packet loss, time 9214ms
rtt min/avg/max/mdev = 0.083/0.190/0.489/0.117 ms
```

The `rtt min/avg/max/mdev` line reports a fraction of a millisecond and zero percent loss. There is
no distance and no congestion here, so this is the floor: the only cost is the kernel moving a packet
across a software bridge. Every fault below is a departure from this baseline, dialled in on purpose.

## Fault one: a dropped message

Loss is the fault where a message leaves and never arrives. Dial it all the way up so every packet is
discarded, which is the cleanest way to see a drop -- a request that simply vanishes:

```console runnable
$ netsim link na nb --loss 100
netsim: shaped na<->nb loss 100%
$ docker exec na ping -c 5 -W 1 -q nb
PING nb (172.18.0.3) 56(84) bytes of data.

--- nb ping statistics ---
5 packets transmitted, 0 received, 100% packet loss, time 4083ms
```

The summary line reports `100% packet loss`. Five echo requests left `a`'s interface and `netem`
threw every one away on egress; `b` never saw a single one, so it had nothing to reply to, and from
`a`'s side the messages are simply gone. Note what `a` is *not* told: there is no error, no
rejection, no "host unreachable" -- the packets evaporate silently, which is exactly what a dropped
message does in the wild. A full switch buffer does not send you an apology.

Partial loss is the more common reality -- a few percent on a congested link -- and it is worse than
total loss precisely because it is dishonest: most requests work, so the link looks fine, and the
occasional failure looks like bad luck rather than a broken path. Heal the total loss and dial in a
realistic rate to see it:

```console runnable
$ netsim heal na nb
netsim: healed na<->nb
$ netsim link na nb --loss 20
netsim: shaped na<->nb loss 20%
$ docker exec na ping -c 50 -W 1 -q nb
PING nb (172.18.0.3) 56(84) bytes of data.

--- nb ping statistics ---
50 packets transmitted, 30 received, 40% packet loss, time 50186ms
rtt min/avg/max/mdev = 0.110/0.648/5.262/0.893 ms
```

The loss comes back near forty, not the twenty you dialled: `netsim` shapes each direction, and a ping
round trip is lost if either its request or its reply is dropped, so 20% each way leaves about
1 - 0.8 x 0.8 = 36% of round trips losing a packet. It is also sampled per packet, so fifty packets
give you an estimate, not an exact figure. That is the first reason a check never asserts the exact
number: the fault guarantees *some* loss, not a specific count. Heal it before the next
fault so we measure one thing at a time:

```console runnable
$ netsim heal na nb
netsim: healed na<->nb
```

## Fault two: a delayed message

Delay is the fault where a message arrives, but late. Dial in the latency of a coast-to-coast hop.
`netsim link` takes the delay in milliseconds as a bare number and applies it toward the peer on each
side, so a round trip pays it twice:

```console runnable
$ netsim link na nb --delay 40
netsim: shaped na<->nb delay 40ms
$ docker exec na ping -c 10 -q nb
PING nb (172.18.0.3) 56(84) bytes of data.

--- nb ping statistics ---
10 packets transmitted, 10 received, 0% packet loss, time 9020ms
rtt min/avg/max/mdev = 80.401/88.360/119.896/12.477 ms
```

The average round trip is now a little over 80 ms where it was a fraction of a millisecond -- forty
each way, paid twice. Nothing about the containers changed: same processes, same payload, same code.
Only the distance changed, and the distance is the whole bill. This is the fault that quietly breaks
the most code, because a delayed message is not an error -- it is a correct message that shows up
after the sender decided it was never coming. A reply that arrives one millisecond after a 3-second
timeout is, as far as the sender is concerned, identical to a reply that never arrives at all. Heal
it:

```console runnable
$ netsim heal na nb
netsim: healed na<->nb
```

## Fault three: a reordered message

Reorder is the fault where messages arrive in a different order than they were sent. It is the one
the dial does not have a knob for, because reordering is not a single setting -- it is what `netem`
produces when some packets are held and others are not, so one sent later overtakes one sent earlier.
You reach past `netsim` to the `netem` underneath and ask for it directly. `netsim reset` first, so
the container's root queueing discipline is clean and your rule is the only one on it:

```console runnable
$ netsim reset
netsim: reset
$ docker exec na tc qdisc replace dev eth0 root netem delay 50ms reorder 25% 50%
```

That rule says: hold most packets for 50 ms, but send 25% of them immediately. The ones sent
immediately leap ahead of the ones still waiting, so order is broken on egress. To see it you need
messages close enough together that one can overtake another, so send pings fast -- ten milliseconds
apart -- and look at the sequence numbers in the order the replies come back:

```console runnable
$ docker exec na ping -c 30 -i 0.01 -W 1 nb
PING nb (172.18.0.3) 56(84) bytes of data.
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=1 ttl=64 time=50.9 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=2 ttl=64 time=50.2 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=3 ttl=64 time=50.8 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=4 ttl=64 time=50.2 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=5 ttl=64 time=50.2 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=6 ttl=64 time=50.7 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=7 ttl=64 time=50.1 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=8 ttl=64 time=50.2 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=9 ttl=64 time=50.1 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=10 ttl=64 time=50.3 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=11 ttl=64 time=50.5 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=12 ttl=64 time=51.6 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=13 ttl=64 time=50.7 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=14 ttl=64 time=50.4 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=15 ttl=64 time=50.3 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=16 ttl=64 time=50.0 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=17 ttl=64 time=50.3 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=18 ttl=64 time=50.7 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=19 ttl=64 time=50.5 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=20 ttl=64 time=50.5 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=21 ttl=64 time=50.9 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=22 ttl=64 time=50.1 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=23 ttl=64 time=50.5 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=24 ttl=64 time=50.4 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=29 ttl=64 time=0.775 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=25 ttl=64 time=50.0 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=26 ttl=64 time=50.8 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=27 ttl=64 time=50.6 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=28 ttl=64 time=50.7 ms
64 bytes from nb.faultnet (172.18.0.3): icmp_seq=30 ttl=64 time=50.6 ms

--- nb ping statistics ---
30 packets transmitted, 30 received, 0% packet loss, time 349ms
rtt min/avg/max/mdev = 0.775/48.820/51.610/8.928 ms, pipe 5
```

The `icmp_seq` values no longer climb monotonically: you will see a higher sequence number printed
before a lower one, because `b` received the overtaking request first and replied to it first. A
reader that trusted arrival order would now believe event 7 happened before event 5. This is why a
message queue that promises ordering has to work for it, and why so many systems carry a sequence
number or a logical clock in every message rather than trusting the wire -- the wire does not promise
order, and here you have watched it break that promise. Clean up the rule:

```console runnable
$ docker exec na tc qdisc del dev eth0 root
```

```mermaid
sequenceDiagram
  participant A as a (sender)
  participant N as netem on a's eth0
  participant B as b (echoes in arrival order)
  A->>N: seq 5 (held 50ms)
  A->>N: seq 6 (sent immediately)
  A->>N: seq 7 (sent immediately)
  N->>B: seq 6
  N->>B: seq 7
  N->>B: seq 5
  B-->>A: reply 6, reply 7, reply 5
  Note over A: arrival order 6,7,5 != send order 5,6,7
```

## Assert the invariant, not the value

Each experiment produced a number -- a loss percentage, an average round trip, a count of
out-of-order replies -- and not one of those numbers is safe to assert directly, because each depends
on sampling and on how busy the box is. What is safe is the **invariant the injection guarantees**.
Total loss guarantees that loss is 100%, exactly, every time. A 40 ms injection guarantees the round
trip is *above* 40 ms, on any machine, because the box can only add latency, never subtract it. A
reorder rule with packets in flight guarantees *at least one* out-of-order arrival. Those are facts
about the fault, not about the hardware, so a check can assert them and never flake.

Capture which fault each experiment produced to `/tmp/evidence.jsonl` with `cap`, deriving the fact
first so the record is written only when the invariant actually held, then assert over the record
with `assert-evidence`:

```console runnable
$ netsim link na nb --loss 100
netsim: shaped na<->nb loss 100%
$ L=$(docker exec na ping -c 5 -W1 -q nb | sed -n 's/.*received, \([0-9]*\)% packet loss.*/\1/p')
$ [ "$L" = 100 ] && cap fault kind=drop
$ netsim heal na nb
netsim: healed na<->nb
```

```console runnable
$ netsim link na nb --delay 40
netsim: shaped na<->nb delay 40ms
$ AVG=$(docker exec na ping -c 10 -q nb | sed -n 's|.* = [0-9.]*/\([0-9.]*\)/.*|\1|p')
$ awk "BEGIN{exit !($AVG>40)}" && cap fault kind=delay
$ netsim heal na nb
netsim: healed na<->nb
```

```console runnable
$ assert-evidence fault --where kind=drop
assert-evidence ok: event=fault where=kind=drop matches=1
$ assert-evidence fault --where kind=delay
assert-evidence ok: event=fault where=kind=delay matches=1
```

Both assertions pass on any machine under any load, because they assert what the fault *means*. Had
we asserted "average round trip equals 80.0 ms" we would have a check that flakes on a busy afternoon
and teaches the learner that the labs are unreliable. Tidy up:

```console runnable
$ docker rm -f na nb
na
nb
$ docker network rm faultnet
faultnet
```

```quiz
id: fn-three-faults
question: "Which set correctly names the three faults an asynchronous packet network can inflict on a message?"
options:
  - text: "Drop (never arrives), delay (arrives late), and reorder (arrives in a different order than sent)"
    correct: true
  - text: "Drop, duplication, and corruption, since those are the only three a switch can cause"
    correct: false
  - text: "Latency, bandwidth, and jitter, which are the three dials netsim exposes"
    correct: false
  - text: "Partition, crash, and clock skew, which are the three failures of a distributed system"
    correct: false
explain: "The raw channel gives you drop, delay, and reorder, and no warning which one happened. Duplication is real but is retransmission in disguise -- a response to one of the three, handled with retries later in this part. Corruption exists but is caught by checksums below this layer. Partition, crash, and clock skew are failures of nodes and paths built on top of these message faults, not faults of a single message."
```

```quiz
id: fn-delay-vs-drop
question: "Why is a delayed message often harder to design against than a dropped one?"
options:
  - text: "A delayed message is a correct message that arrives after the sender gave up, so it can be acted on twice or out of context, while a drop at least forces a clean resend"
    correct: true
  - text: "A delayed message corrupts the payload, while a dropped message leaves it intact"
    correct: false
  - text: "A delay is permanent, while a drop is always temporary"
    correct: false
  - text: "There is no difference; the network reports both the same way"
    correct: false
explain: "A reply that arrives one millisecond after a 3-second timeout is, to the sender, identical to one that never came -- the sender has already resent or failed over. The late reply then lands in a world that moved on, which is how you get a card charged twice or a stale value written over a fresh one. A drop is cleaner precisely because nothing arrives: you resend and move on. The whole point is that from silence you cannot tell which case you are in."
```

```quiz
id: fn-assert-invariant
question: "After injecting 40 ms of one-way delay you measure an average round trip of 81.3 ms. What should the lab's check assert?"
options:
  - text: "That the round trip is above 40 ms, because the injection can only add latency and the exact value depends on the box's load"
    correct: true
  - text: "That the round trip equals 80 ms, the dialled value doubled, since the arithmetic is exact"
    correct: false
  - text: "That the round trip equals 81.3 ms, the measured value, so the check is precise"
    correct: false
  - text: "Nothing -- latency cannot be asserted because it varies"
    correct: false
explain: "The injection guarantees a floor, not a figure: the box adds its own scheduling and bridge overhead on top of the 40 ms each way, so the round trip is always above the injected amount and never below it, on any hardware. Asserting the exact doubled value would flake whenever the box is busy, and asserting the measured value would flake on the very next run. Assert the invariant the fault guarantees -- it is above the floor -- and the check is correct everywhere."
```

## Practice

```task
id: fn-name-each-fault
title: "Produce each fault and prove which one it was"
goal: |
  Work in `/home/learner/lab/unreliable/faults`. The setup has created a bridge network `fnet` and
  two `nicolaka/netshoot` containers `fa` and `fb`, both launched with `--cap-add NET_ADMIN`.

  Produce each of the three faults in turn against the link from `fa` to `fb`, prove which fault you
  produced, and capture it. Everything you capture goes to `/tmp/evidence.jsonl` with `cap`, and each
  `cap` must be guarded by the fact that proves the fault happened, so a record is written only when
  the invariant held.

  1. Drop: `netsim link fa fb --loss 100`, ping `fb` from `fa` a few times, and if the summary shows
     100% packet loss, `cap fault kind=drop`. Heal the link.
  2. Delay: `netsim link fa fb --delay 40`, ping `fb` from `fa`, and if the average round trip is
     above 40 ms, `cap fault kind=delay`. Heal the link.
  3. Reorder: `netsim reset`, install `tc qdisc replace dev eth0 root netem delay 50ms reorder 25% 50%`
     inside `fa`, send 30 pings 10 ms apart, and if any reply arrived with a sequence number lower
     than one already seen, `cap fault kind=reorder`. Remove the tc rule afterwards.
hints:
  - "The loss percentage is the number before `% packet loss` in the ping summary; pull it with sed and compare to 100."
  - "The average round trip is the second field of the `rtt min/avg/max/mdev` line; `awk 'BEGIN{exit !(x>40)}'` turns a float comparison into an exit status."
  - "To detect a reorder, pull the icmp_seq values in arrival order into a list and check whether any value is smaller than the previous one with awk."
  - "netsim reset clears netsim's own rules so your `tc qdisc replace` owns the root qdisc; delete it with `tc qdisc del dev eth0 root` when done."
setup: |
  mkdir -p /home/learner/lab/unreliable/faults
  rm -f /home/learner/lab/unreliable/faults/*.txt /tmp/evidence.jsonl
  docker rm -f fa fb 2>/dev/null || true
  docker network rm fnet 2>/dev/null || true
  docker network create fnet
  docker run -d --name fa --network fnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
  docker run -d --name fb --network fnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
  wait-for --timeout 30 -- docker exec fa ping -c1 -W1 fb
checks:
  - name: "A dropped message was produced and recorded"
    run: assert-evidence fault --where kind=drop >/dev/null && echo OK
    expect: "OK"
  - name: "A delayed message was produced and recorded"
    run: assert-evidence fault --where kind=delay >/dev/null && echo OK
    expect: "OK"
  - name: "A reordered message was produced and recorded"
    run: assert-evidence fault --where kind=reorder >/dev/null && echo OK
    expect: "OK"
solution: |
  netsim link fa fb --loss 100
  L=$(docker exec fa ping -c 5 -W1 -q fb | sed -n 's/.*received, \([0-9]*\)% packet loss.*/\1/p')
  [ "$L" = 100 ] && cap fault kind=drop
  netsim heal fa fb
  netsim link fa fb --delay 40
  AVG=$(docker exec fa ping -c 10 -q fb | sed -n 's|.* = [0-9.]*/\([0-9.]*\)/.*|\1|p')
  awk "BEGIN{exit !($AVG>40)}" && cap fault kind=delay
  netsim heal fa fb
  netsim reset
  docker exec fa tc qdisc replace dev eth0 root netem delay 50ms reorder 25% 50%
  docker exec fa sh -c 'ping -c 30 -i 0.01 -W1 fb | sed -n "s/.*icmp_seq=\([0-9]*\).*/\1/p" > /tmp/seq.txt'
  docker exec fa awk 'NR>1 && $1<p {bad=1} {p=$1} END{exit !bad}' /tmp/seq.txt && cap fault kind=reorder
  docker exec fa tc qdisc del dev eth0 root
```

Three faults, three commands, three invariants you can prove. The network gave you no warning which
one it had inflicted -- you knew only because you were the one who dialled it in. In production you
are not. The next lesson takes the most important consequence of that: when a message does not come
back, you cannot tell whether the node is dead or merely slow, and no amount of engineering makes that
distinction observable from a distance.
