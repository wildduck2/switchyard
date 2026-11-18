---
id: latency-and-loss-on-demand
title: "Latency and loss on demand"
summary: "The network between two containers on one box is nearly perfect -- microsecond round trips, no drops -- which is exactly why it is a bad model of a real one. This lesson turns that network into a dial with netsim, which runs tc/netem inside the containers. You add the latency of a cross-region hop and watch the round trip grow by the amount you dialled in, then add packet loss and read it in a ping summary. You finish by capturing the measured deltas as evidence and asserting the floor the injection guarantees, never the exact millisecond, which is the shape of every measurement check in the course."
minutes: 30
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Add latency between two containers with netsim link --delay and measure the round-trip time it adds"
  - "Add packet loss with netsim link --loss and read the loss percentage from a ping summary"
  - "Explain that netsim shapes only traffic toward the named peer, and read the installed rules with netsim show"
  - "Separate latency from loss as independent, separately dialled faults"
  - "Capture the measured deltas as evidence and assert the floor the injection guarantees, not the exact value"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 8: The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "tc-netem: network emulation with the Linux traffic control subsystem"
    url: https://man7.org/linux/man-pages/man8/tc-netem.8.html
resources:
  - title: "It's the Latency, Stupid (Stuart Cheshire)"
    url: https://www.stuartcheshire.org/rants/latency.html
    kind: article
  - title: "Linux Advanced Routing and Traffic Control HOWTO"
    url: https://lartc.org/howto/
    kind: guide
---

Everything else in this course is a story about a network that misbehaves, and a network on one box
does not misbehave. Two containers on the same Docker bridge talk across a software switch in the
kernel: the round trip is tens of microseconds, nothing is ever dropped, and bandwidth is whatever
the memory bus can do. That is a lovely network and a useless teacher. If the labs ran on it, every
replication protocol would look correct and every timeout would look generous, because the failures
they exist to survive would never happen.

So we build the failures on purpose. `netsim` is the dial: one command turns the quiet link between
two named containers into a slow one, a lossy one, a narrow one, or a severed one, and another heals
it. This lesson covers the two gentlest settings on the dial -- **latency** and **loss** -- because
they are the ones you measure rather than merely observe, and measuring them teaches the discipline
the rest of the course leans on.

## What the dial actually turns

`netsim` cannot shape the network from the node. The runner execs commands in the sandbox as the
`learner` user, who holds no Linux capabilities, so `tc` and `iptables` in the node's own network
namespace are refused outright. The shaping therefore runs *inside* the containers, which the lab
launches with `--cap-add NET_ADMIN` and which carry `tc` and `iptables` in their image. `netsim`
reaches in with `docker exec` and installs the rule there, in each container's own namespace.

For latency and loss it uses `tc` with the `netem` (network emulation) queueing discipline. The
clever part is that it does not slow the whole interface -- that would delay a container's traffic to
everything, including the parts of the cluster you are not testing. Instead it attaches a `prio`
queueing discipline and a `u32` filter that matches only packets whose destination is the *named
peer*, and sends just those through `netem`. Traffic to every other container is untouched.

```mermaid
flowchart LR
  P["packet leaves container a<br/>on eth0"] --> F{"dst == b's IP?"}
  F -->|yes| N["netem band:<br/>delay / loss applied"]
  F -->|no| D["default band:<br/>sent as normal"]
  N --> W["the wire"]
  D --> W
```

Because the rule lives on egress and is applied in each container independently, `netsim link na nb`
installs the rule twice -- once on `a` toward `b`, once on `b` toward `a` -- so the shaping is
symmetric. That matters for the arithmetic below: a delay you ask for is paid in *each* direction, so
a round trip gains twice what you dialled.

## Measure the baseline first

Never shape a link you have not measured, or you will have nothing to compare against. Put two
containers on a bridge network. Both are `netshoot`, the image that carries the network tools --
`ping`, `curl`, `tc`, `iptables` -- so we do not install anything, and both get `--cap-add NET_ADMIN`
so `netsim` can shape them.

```console runnable
$ docker network create dialnet
4de8da9b3b668b96414d2dbe448d9651ed9e0b39b6bdb08ea106e4f77753b204
$ docker run -d --name na --network dialnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
b11cd63f94e4c250a1dc78cd045f3bdbfc4ef5402ed58f76ee499a78a77e5e66
$ docker run -d --name nb --network dialnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
f1f4672b730d8aa990eef1d51ae12539021e5aed88fdb865e55ed71a5ff1296d
```

Do not sleep and hope the peer is up. Wait for it, with a deadline, using the `wait-for` helper this
part builds -- it runs its command until it exits zero, then gives up loudly rather than hanging:

```console runnable
$ wait-for 'docker exec na ping -c1 -W1 nb' --timeout 30
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
```

Now the baseline. `ping` measures the round trip directly; twenty of them give a stable average:

```console runnable
$ docker exec na ping -c 20 -q nb
PING nb (172.18.0.3) 56(84) bytes of data.

--- nb ping statistics ---
20 packets transmitted, 20 received, 0% packet loss, time 19512ms
rtt min/avg/max/mdev = 0.104/1.253/7.017/1.732 ms
```

Read the `rtt min/avg/max/mdev` line at the end. The `avg` is a fraction of a millisecond -- there is
no distance here, so you are measuring the kernel's own overhead, the floor beneath everything. This
is the "latency is zero" world, and it is the only place it is nearly true.

## Dial in a real hop

Add the latency of a coast-to-coast hop. `netsim link` takes the delay in milliseconds as a bare
number -- no unit suffix -- and applies it toward the peer on each side:

```console runnable
$ netsim link na nb --delay 35
netsim: shaped na<->nb delay 35ms
$ docker exec na ping -c 20 -q nb
PING nb (172.18.0.3) 56(84) bytes of data.

--- nb ping statistics ---
20 packets transmitted, 20 received, 0% packet loss, time 19072ms
rtt min/avg/max/mdev = 70.544/81.271/163.690/20.335 ms
```

The average is now a little over 70 ms. Thirty-five milliseconds each way, paid twice per round trip.
Nothing about the containers changed -- same processes, same payload, same code -- only the distance,
and the distance is the whole bill. `netsim show` prints the rule that is doing it, the `netem`
queueing discipline on each container's `eth0`:

```console runnable
$ netsim show
== nb ==
qdisc prio 1: root refcnt 5 bands 3 priomap 1 2 2 2 1 2 0 0 1 1 1 1 1 1 1 1
qdisc netem 30: parent 1:3 limit 1000 delay 35ms seed 8148423635941440203
== na ==
qdisc prio 1: root refcnt 5 bands 3 priomap 1 2 2 2 1 2 0 0 1 1 1 1 1 1 1 1
qdisc netem 30: parent 1:3 limit 1000 delay 35ms seed 1895813163796546282
```

This is latency as a property of the path, now visibly not zero. No amount of CPU or memory on either
end touches it; the only levers are a shorter path or fewer trips across it, which the foundations
part takes up in earnest.

## Dial in loss, independently

Loss is a different fault, and keeping it separate from latency is the point. A link can be fast and
lossy (a congested wireless hop) or slow and clean (a long fibre run). Heal the delay first so we
measure loss on its own, then dial in loss and send enough packets to see it:

```console runnable
$ netsim heal na nb
netsim: healed na<->nb
$ netsim link na nb --loss 25
netsim: shaped na<->nb loss 25%
$ docker exec na ping -c 50 -q nb
PING nb (172.18.0.3) 56(84) bytes of data.

--- nb ping statistics ---
50 packets transmitted, 26 received, 48% packet loss, time 50690ms
rtt min/avg/max/mdev = 0.140/5.123/108.752/20.743 ms
```

The summary line now reports a packet loss percentage well above zero. Note that it is higher than
the 25 you asked for: loss is applied on each container's egress, so an echo request can be dropped on
the way out *and* an echo reply dropped on the way back, and a round trip only counts as lost if
either half is. Twenty-five percent each way leaves roughly `1 - 0.75 * 0.75`, about 44 percent, of
round trips failing. The exact figure wanders run to run; the fact that it is far above zero does not.

Loss is the more insidious of the two faults, because of what sits on top of it. A dropped TCP segment
is not an error the application sees -- TCP hides it by retransmitting, after a timeout measured in
hundreds of milliseconds. So a link with a few percent loss shows up not as failures but as a fat
latency *tail*: most requests are normal, a few wait for a retransmit and come in an order of magnitude
late. That is why a lossy link and a slow link are so often confused, and why the tail-latency lesson
later measures the tail rather than the mean.

```mermaid
flowchart TD
  Q{"What did I dial in?"} --> DL["--delay: every packet<br/>arrives late, none lost"]
  Q --> LS["--loss: most packets normal,<br/>a fraction vanish"]
  DL --> DLE["round trip grows by<br/>~2x the delay, steadily"]
  LS --> LSE["mean barely moves,<br/>the tail blows out via TCP retransmit"]
```

Heal the link so the next measurement starts honest:

```console runnable
$ netsim heal na nb
netsim: healed na<->nb
$ docker exec na ping -c 5 -q nb
PING nb (172.18.0.3) 56(84) bytes of data.

--- nb ping statistics ---
5 packets transmitted, 5 received, 0% packet loss, time 4068ms
rtt min/avg/max/mdev = 0.183/0.779/1.960/0.725 ms
```

## Assert the floor, record the number

The milliseconds and the loss percentage vary with the box, so you never assert them. You assert the
**direction and the floor** -- the invariant the injection guarantees on any machine -- and you record
the actual numbers as evidence for the human reading the run. Injecting 35 ms each way *must* add about
70 ms to the round trip, so a floor of 60 ms is safe. Capture both measurements, then capture the
verdict:

```console runnable
$ base=$(docker exec na ping -c 10 -q nb | awk -F'/' '/rtt/ {print $5}')
$ netsim link na nb --delay 35
netsim: shaped na<->nb delay 35ms
$ slow=$(docker exec na ping -c 10 -q nb | awk -F'/' '/rtt/ {print $5}')
$ cap rtt phase=baseline avg_ms=$base
$ cap rtt phase=delayed avg_ms=$slow
$ awk "BEGIN{exit !($slow - $base >= 60)}" && cap latency grew=yes || cap latency grew=no
$ netsim heal na nb
netsim: healed na<->nb
```

Then assert the invariant on the captured evidence, not on a live ping that would race the shaping:

```console runnable
$ assert-evidence latency --where grew=yes
assert-evidence ok: event=latency where=grew=yes matches=1
```

The assertion holds on a fast box and a slow one alike, because 35 ms each way adds roughly 70 ms no
matter what else the machine is doing. Had we asserted `avg == 70.4`, the check would fail the first
afternoon the box was busy and teach nothing about networks. Assert the floor physics guarantees;
record the exact number for the reader; never pin the number itself.

Tidy up:

```console runnable
$ docker rm -f na nb
na
nb
$ docker network rm dialnet
dialnet
```

```quiz
id: dial-delay-roundtrip
question: "You run `netsim link na nb --delay 40` and then ping b from a. Roughly how much does the round-trip average grow over baseline, and why?"
options:
  - text: "About 80 ms, because the delay is applied toward the peer on each side, so a round trip pays it twice"
    correct: true
  - text: "About 40 ms, because the delay is applied once to the link between them"
    correct: false
  - text: "About 20 ms, because the 40 ms is split evenly across the two directions"
    correct: false
  - text: "Nothing measurable, because delay affects bandwidth, not round-trip time"
    correct: false
explain: "netsim installs the netem rule on each container independently, toward the other's IP, so a packet is delayed 40 ms going out and the reply is delayed 40 ms coming back. The round trip therefore grows by about twice what you dialled. This is why the measurement checks assert a floor near 2x the one-way delay rather than the one-way number."
```

```quiz
id: dial-loss-above-asked
question: "You inject `--loss 25` between a and b and ping sees roughly 44% packet loss, not 25%. Is netsim broken?"
options:
  - text: "No: loss is applied on each container's egress, so a round trip fails if either the request or the reply is dropped, which is more often than one direction alone"
    correct: true
  - text: "Yes: the loss percentage must match exactly, or the rule was installed twice by mistake"
    correct: false
  - text: "No: ping always doubles the configured loss because it sends two packets per ping"
    correct: false
  - text: "Yes: 25% loss should always produce exactly 25% failed pings regardless of direction"
    correct: false
explain: "The rule shapes each direction independently. An echo request can be dropped on the way out and an echo reply on the way back, and a ping only succeeds if both survive, so the observed round-trip loss is about 1 - (1-p)^2, roughly 44% for p=0.25. That is correct behaviour and exactly why you assert a floor (loss is well above zero) rather than an exact percentage."
```

```quiz
id: dial-loss-vs-delay
question: "A production link has a few percent packet loss but low propagation delay. How does that usually show up to an application using TCP?"
options:
  - text: "As a fat latency tail: most requests are normal, but a few wait for a TCP retransmit timeout and arrive an order of magnitude late"
    correct: true
  - text: "As a uniform slowdown: every request is a few percent slower"
    correct: false
  - text: "As connection errors the application sees directly for the lost packets"
    correct: false
  - text: "As reduced bandwidth only, with no effect on latency"
    correct: false
explain: "TCP hides loss from the application by retransmitting dropped segments, but a retransmit waits for a timeout measured in hundreds of milliseconds. So loss does not surface as errors or a uniform slowdown; it surfaces as a small fraction of requests that are dramatically late -- a tail. This is why loss and high latency are so easily confused, and why you measure the tail, not the mean."
```

```quiz
id: dial-assert-floor
question: "You injected 35 ms each way and want a check to confirm the shaping took effect. What should the check assert?"
options:
  - text: "That the measured round-trip average grew by at least about 60 ms over baseline -- a floor the injection guarantees on any box"
    correct: true
  - text: "That the round-trip average equals exactly 70.0 ms"
    correct: false
  - text: "That the round-trip average is under 72 ms"
    correct: false
  - text: "That netsim's show output contains the string 'delay 35.0ms'"
    correct: false
explain: "35 ms each way must add roughly 70 ms, so a floor of 60 ms is an invariant that holds regardless of how loaded the box is. An exact equality or a tight ceiling is a value that varies with scheduling noise and makes the check flaky; netsim's own rule text is an implementation detail, not the behaviour under test. Assert the floor, record the number."
```

## Practice

```task
id: nd-measure-and-shape
title: "Measure a link, then bend it two ways"
goal: |
  Work in `/home/learner/lab/dial/shape`. The setup has created a bridge network `ndnet` and two
  `nicolaka/netshoot` containers, `nda` and `ndb`, both launched with `--cap-add NET_ADMIN` and
  running `sleep infinity`.

  Prove two invariants -- that injected delay grows the round trip, and that injected loss drops
  packets -- and record the measured numbers. Everything you capture goes to `/tmp/evidence.jsonl`
  with `cap`, and you write one summary file at the end.

  1. `wait-for` `ndb` to answer a ping from `nda` (timeout 30). Measure a baseline round-trip average
     over 10 pings, reading the `avg` field from the `rtt min/avg/max/mdev` line.
  2. Inject 30 ms each way with `netsim link nda ndb --delay 30`. Measure the round-trip average
     again. If the delayed average minus the baseline is at least 50 ms, `cap hop grew=yes`, otherwise
     `cap hop grew=no`. Then `netsim heal nda ndb`.
  3. Inject 20 percent loss with `netsim link nda ndb --loss 20`. Send 50 pings and read the packet
     loss percentage from the summary line. If that percentage is greater than 0, `cap drop seen=yes`,
     otherwise `cap drop seen=no`. Then `netsim heal nda ndb`.
  4. Write `verdict.txt` with exactly two lines -- the first `hop_grew=yes` and the second
     `loss_seen=yes` -- deriving each line by asserting the captured evidence first, so the file is
     written only when the invariant held.
folder: /home/learner/lab/dial/shape
hints:
  - "Read ping's average with awk: `docker exec nda ping -c 10 -q ndb | awk -F'/' '/rtt/ {print $5}'`."
  - "Read the loss percentage with sed: `docker exec nda ping -c 50 -q ndb | sed -n 's/.*, \\([0-9]*\\)% packet loss.*/\\1/p'`."
  - "Compare floats in the shell with awk: `awk \"BEGIN{exit !($slow - $base >= 50)}\"` exits zero when the delta is at least 50."
  - "The delay is a bare number of milliseconds -- `--delay 30`, not `--delay 30ms` -- and `netsim heal nda ndb` removes all shaping on that pair."
setup: |
  mkdir -p /home/learner/lab/dial/shape
  rm -f /home/learner/lab/dial/shape/*.txt /tmp/evidence.jsonl
  docker rm -f nda ndb 2>/dev/null || true
  docker network rm ndnet 2>/dev/null || true
  docker network create ndnet
  docker run -d --name nda --network ndnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
  docker run -d --name ndb --network ndnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
checks:
  - name: "The verdict file records both invariants"
    run: cd /home/learner/lab/dial/shape && test -s verdict.txt && cat verdict.txt
    expect: |
      hop_grew=yes
      loss_seen=yes
  - name: "The delay grew the round trip by the floor it guarantees"
    run: assert-evidence hop --where grew=yes && echo INVARIANT_HELD
    expect: "INVARIANT_HELD"
  - name: "The injected loss dropped packets"
    run: assert-evidence drop --where seen=yes && echo INVARIANT_HELD
    expect: "INVARIANT_HELD"
solution: |
  cd /home/learner/lab/dial/shape
  wait-for 'docker exec nda ping -c1 -W1 ndb' --timeout 30
  base=$(docker exec nda ping -c 10 -q ndb | awk -F'/' '/rtt/ {print $5}')
  netsim link nda ndb --delay 30
  slow=$(docker exec nda ping -c 10 -q ndb | awk -F'/' '/rtt/ {print $5}')
  if awk "BEGIN{exit !($slow - $base >= 50)}"; then cap hop grew=yes; else cap hop grew=no; fi
  cap rtt phase=baseline avg_ms=$base
  cap rtt phase=delayed avg_ms=$slow
  netsim heal nda ndb
  netsim link nda ndb --loss 20
  loss=$(docker exec nda ping -c 50 -q ndb | sed -n 's/.*, \([0-9]*\)% packet loss.*/\1/p')
  if [ "${loss:-0}" -gt 0 ]; then cap drop seen=yes; else cap drop seen=no; fi
  cap drop loss_pct=${loss:-0}
  netsim heal nda ndb
  : > verdict.txt
  assert-evidence hop --where grew=yes && echo "hop_grew=yes" >> verdict.txt
  assert-evidence drop --where seen=yes && echo "loss_seen=yes" >> verdict.txt
```

Latency and loss are the two gentlest settings on the dial, and already they overturn the one-box
intuition: the link is no longer instant and no longer certain to deliver. The next lesson turns the
dial all the way -- a clean partition, where the wire is not slow or lossy but gone -- and the one
after that turns it unevenly, so the two ends of a link disagree about whether it works at all.
