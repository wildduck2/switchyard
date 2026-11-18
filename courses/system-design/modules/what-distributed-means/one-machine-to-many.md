---
id: one-machine-to-many
title: "One machine to many"
summary: "A distributed system is a set of computers that fail independently and share nothing but the messages they send each other, yet present to the outside as one service. That model is strictly harder to build than a single box, so this lesson is about why anyone takes it on: scale past the ceiling of the largest machine, keep serving through the loss of a machine, and put data near a user the speed of light is otherwise too far from. You run two containers that share a kernel and a disk but nothing of each other's state, and prove that the only thing one node can learn about another is what crosses the wire."
minutes: 24
objectives:
  - Define a distributed system as independently failing nodes that coordinate only by passing messages
  - Name the three reasons to distribute -- scale, fault tolerance and latency -- and the ceiling each one is pushing against
  - Show that two nodes share no memory, no clock and no filesystem, so every shared fact is a message
  - Say what the single-box model gives you for free that you give up the moment you add the second machine
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Trade-offs in Data Systems Architecture (Ch. 1)"
    url: https://dataintensive.net/
  - title: "Site Reliability Engineering -- Introduction"
    url: https://sre.google/sre-book/introduction/
resources:
  - title: "The papers behind the labs (DDIA reference list)"
    url: https://dataintensive.net/references.html
    kind: reference
  - title: "Latency numbers every programmer should know"
    url: https://sre.google/sre-book/addressing-cascading-failures/
    kind: reference
    note: "The speed-of-light reason to distribute, in concrete microseconds and milliseconds."
---

A single computer is the easiest machine in the world to reason about. It has one clock, so there is
one answer to "what time is it". It has one memory, so when a function writes a variable the next
function reads what it wrote. It has one power switch, so it is either running or it is off, and when
it is off, all of it is off at once. Every abstraction you have ever trusted -- a function call that
either returns or does not, a lock that is held or free, a transaction that commits or rolls back --
rests on those three facts.

A distributed system throws all three away. It is a set of computers, called **nodes**, that have no
shared memory, no shared clock, and no shared fate, and that can learn about each other only by
sending **messages** over a network that is free to delay them, reorder them, duplicate them or drop
them entirely. The whole system is supposed to look, from the outside, like one service. That gap --
between many independent machines underneath and one service on top -- is the subject of this entire
course.

Leslie Lamport put the cost of the model in one sentence: *a distributed system is one in which the
failure of a computer you didn't even know existed can render your own computer unusable.* Hold onto
that. It is the reason distributed systems are not just "a program, but bigger."

So the first question is not *how* to build one. It is *why* anyone would, given that it is strictly
harder than the single box. There are exactly three good reasons, and every real system is some mix
of them.

```mermaid
flowchart LR
  subgraph one["One machine"]
    direction TB
    C1[Client] --> S1[Server]
    S1 --> D1[(All state,<br/>one clock,<br/>one fate)]
  end
  subgraph many["Many machines"]
    direction TB
    C2[Client] --> N1[Node A]
    C2 --> N2[Node B]
    C2 --> N3[Node C]
    N1 -. messages .- N2
    N2 -. messages .- N3
    N1 -. messages .- N3
  end
  one --> |"scale, survive a loss,<br/>get close to users"| many
```

## Reason one: scale, because the biggest machine still ends

You can make one machine bigger -- more cores, more RAM, faster disks. This is **scaling up**, and it
works until it doesn't, for two separate reasons. The first is a hard ceiling: there is a largest
machine you can buy, and when your working set or your request rate passes it, there is no bigger box
to order. The second bites long before the ceiling: the cost of a machine does not rise linearly with
its power. A machine with twice the cores and twice the RAM of a commodity server costs far more than
two commodity servers, because the top of the range is a small market with exotic engineering. So
somewhere below the ceiling, the economics flip: it becomes cheaper to buy two ordinary machines than
one extraordinary one, and then cheaper to buy a hundred.

The moment you have two machines serving one workload, you have a distributed system, with everything
that follows. **Scaling out** -- adding commodity nodes -- is the dominant reason large systems are
distributed, and the later parts of this course on sharding and replication are mostly about doing it
well.

## Reason two: fault tolerance, because one machine is one point of failure

A single machine fails. Disks wear out, power supplies die, memory develops bit errors, a kernel
panics, someone trips over a cable. Give a machine a mean time between failures measured in years and
you still have an outage every few years -- which is fine for a hobby and unacceptable for a service
that promises to be up. The only way to keep serving through the loss of a machine is to have a
*second* machine that can take over, holding a copy of what the first one had.

That second machine is, again, a distributed system. And note what it forces on you: the copy has to
be kept up to date over the network, which means the two machines must now agree on what the current
state *is* -- and agreeing, over a network that can fail, is the hard problem the Replication and
Consensus parts spend themselves on. Fault tolerance is not free redundancy; it is a coordination
problem wearing a redundancy costume.

## Reason three: latency, because the speed of light is a hard limit

Light travels about 300 kilometres per millisecond in a vacuum, and slower in fibre. A user in Sydney
talking to a server in Virginia is roughly 16,000 km away, so a single round trip -- request out,
response back -- cannot be faster than about 160 milliseconds, no matter how fast your code or your
network card is. That is physics, not engineering, and no amount of optimisation moves it.

The only way to make that user's experience fast is to put a copy of what they need *near them* -- a
replica, or a cache, in a data centre on their continent. The instant you do, you have the same
system running in two places that must somehow stay consistent across a link with a built-in delay,
which is the subject of the Geo-distribution module. Latency is the third reason to distribute, and
the one people forget until a product launches on another continent.

## Everything you gave up, in one experiment

The three reasons are why you distribute. The rest of the course is the bill. The cheapest way to feel
the bill is to watch two nodes and notice everything they do *not* share. In this course a "node" is a
container, and here are two of them on a network of their own.

```console runnable
$ docker network create mesh
33505129d0306eaae16092c68f025a59b481115961b0412f77a7a2d7fe3a316b
$ docker run -d --name alice --network mesh alpine:3.21 tail -f /dev/null
7addb384c27a4d60c8e22c6375a735125e2f50f893fcfaa2f923f517d73a75d6
$ docker run -d --name bob   --network mesh alpine:3.21 tail -f /dev/null
01c7715157d42341e495d5009ae36678d3556fda193e6f23f36d0e5b90e943dc
```

They are two machines as far as their own software is concerned. Each has its own hostname:

```console runnable
$ docker exec alice hostname
7addb384c27a
$ docker exec bob hostname
01c7715157d4
```

They share no filesystem. Write a fact into alice and bob has never heard of it:

```console runnable
$ docker exec alice sh -c 'echo "the launch code is 1234" > /secret'
$ docker exec bob cat /secret
cat: can't open '/secret': No such file or directory
```

That read fails -- `/secret` exists on alice and nowhere else. There is no shared memory to put the
value in and no shared disk to write it to. If bob is ever going to know the launch code, alice has to
*send* it, and the only channel is the network:

```console runnable
$ docker exec alice ping -c 1 bob
PING bob (172.18.0.3): 56 data bytes
64 bytes from 172.18.0.3: seq=0 ttl=64 time=0.486 ms

--- bob ping statistics ---
1 packets transmitted, 1 packets received, 0% packet loss
round-trip min/avg/max = 0.486/0.486/0.486 ms
```

That one ICMP echo is the entire relationship between the two nodes: a message, out and back, that
may or may not arrive. Everything a distributed system knows about itself -- which nodes are alive,
what the current value of a key is, who is the leader -- is built out of messages exactly this
fragile. On the single box, "is the other half of my program alive?" was never a question. Here it is
*the* question, and the next lesson is about why it has no clean answer.

Notice what the containers *do* share, because it is the thing that makes this a safe teaching
sandbox rather than a real cluster: they share the host's kernel and its disk. That is why you can run
a dozen "nodes" on one sandbox machine. It is also why a kernel-level experiment in one container can
take the whole box down -- a seam this course is careful about, and one a real cluster of separate
machines would not have.

```command
id: reach-by-message
question: "alice and bob are the two containers on the mesh network. From alice, send exactly one ICMP echo to bob by name -- the only thing one node can ever learn about another is a message that crosses the wire."
accept:
  - docker exec alice ping -c 1 bob
  - docker container exec alice ping -c 1 bob
pattern: '^docker (container )?exec alice ping -c ?1 bob$'
placeholder: docker exec alice ping -c 1 …
```

## What the single box was quietly giving you

It is worth naming, once and plainly, what you walk away from the moment you add the second machine,
because the rest of the course is a tour of the consequences:

- **One clock.** On one box, two events have an order: this happened, then that. Across nodes, each
  has its own clock, the clocks disagree, and "which happened first" stops having a free answer.
- **Shared memory with real guarantees.** A write on one core is visible to another; a lock actually
  excludes. Across nodes there is no memory to share, only messages, and a lock is a message someone
  might not have received yet.
- **Shared fate.** The box is up or down as a unit. A cluster is never cleanly up or down; it is
  usually *partly* working, which is harder than either, and is the whole of the next lesson.

None of this means you should avoid distributing. Scale, fault tolerance and latency are real needs,
and when you have one of them you have no choice. It means you should distribute *on purpose*, pay the
coordination bill knowingly, and never add a node because it felt like it ought to help. "Just add a
machine" is the line this part of the course exists to complicate.

```console runnable
$ docker rm -f alice bob
alice
bob
$ docker network rm mesh
mesh
```

```quiz
id: omm-definition
question: "Which property most precisely distinguishes a distributed system from a single multi-core server running many threads?"
options:
  - text: "The nodes fail independently and can coordinate only by passing messages over an unreliable network"
    correct: true
  - text: "It has more total CPU cores and more total memory"
    correct: false
  - text: "It runs more than one process at the same time"
    correct: false
  - text: "It is physically larger and consumes more power"
    correct: false
explain: "A multi-core server still has one clock, one shared memory and one fate: when it is off, all of it is off. A distributed system is defined by the loss of those three. Its nodes can crash one at a time, they share no memory or clock, and the only thing one node knows about another is a message that the network may delay, reorder, duplicate or drop. Total core count is a consequence of scaling out, not the defining property."
```

```quiz
id: omm-three-reasons
question: "A product is moving from one region to serving users on three continents, and the complaint is that the app feels slow abroad even though the servers are not overloaded. Which of the three reasons to distribute applies?"
options:
  - text: "Latency: a round trip to a distant data centre is bounded below by the speed of light, so a copy must be placed near the users"
    correct: true
  - text: "Scale: the single machine has run out of CPU and memory"
    correct: false
  - text: "Fault tolerance: a machine has failed and a replica must take over"
    correct: false
  - text: "None: slowness abroad is always a code optimisation problem"
    correct: false
explain: "The servers are not overloaded, so it is not a scale problem, and nothing has failed, so it is not a fault-tolerance problem. The symptom is distance: a request from another continent cannot beat the speed of light back to a single region, which is on the order of a hundred-plus milliseconds per round trip. The fix is to distribute a replica or cache near the users, which is exactly the latency reason and the subject of the geo-distribution work later in the course."
```

```quiz
id: omm-shared-nothing
question: "Two containers act as two nodes. You write a value into a file on node A. What must happen for node B to know that value?"
options:
  - text: "A must send it to B as a message over the network; there is no shared memory or filesystem for B to read it from"
    correct: true
  - text: "Nothing: B can read A's filesystem directly because they run on the same host"
    correct: false
  - text: "B reads it from the shared clock the two nodes keep in sync"
    correct: false
  - text: "The kernel copies the file to B automatically because the containers share a kernel"
    correct: false
explain: "Each container has its own filesystem and its own memory; a file written on A does not exist on B, as the failed `cat /secret` showed. Sharing the host kernel lets them run on one box, but it does not share their state. The only channel between nodes is the network, so every fact one node learns about another is a message that may or may not arrive. That fragility is the raw material every distributed algorithm is built from."
```
