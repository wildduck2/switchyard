---
id: timeouts-and-their-tuning
title: "Timeouts and their tuning"
summary: "A timeout is the only lever you have over an unanswerable question, and setting it is a trade with no free side. Too short and you declare healthy-but-slow nodes dead, failing over work that did not need to move and sometimes starting a cascade. Too long and a genuinely dead node sits in rotation swallowing requests while you wait to notice. This lesson makes both costs concrete: you measure a link's real latency, then watch a too-short timeout call a perfectly alive node dead, a too-long timeout take an age to notice a real death, and a timeout tuned against the measurement get both right. You capture the false positive and the correct detection as invariants, never the raw milliseconds, and end with why static timeouts are giving way to adaptive detectors."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Measure a link's real round-trip latency before choosing any timeout"
  - "Reproduce a too-short timeout declaring a healthy but slow node dead -- a false positive"
  - "Reproduce a too-long timeout leaving a genuinely dead node undetected for the whole wait"
  - "Set a timeout from the measured latency so a healthy node passes and a dead one is still caught"
  - "Capture the false positive and the correct detection as invariants and assert them, not the millisecond values"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 8: The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "The Phi Accrual Failure Detector (Hayashibara et al.)"
    url: https://ieeexplore.ieee.org/document/1353004
resources:
  - title: "Timeouts, retries, and backoff with jitter (AWS Builders' Library)"
    url: https://aws.amazon.com/builders-library/timeouts-retries-and-backoff-with-jitter/
    kind: article
  - title: "tc-netem: network emulation with the Linux traffic control subsystem"
    url: https://man7.org/linux/man-pages/man8/tc-netem.8.html
    kind: reference
---

The last lesson left you with an uncomfortable fact: you cannot know whether a silent node is dead or
slow, so detection can only guess. A timeout is how you make the guess. It is a single number that
means "I have waited this long, so I will now *assume* the node is dead and act accordingly." The
number is not a measurement of anything on the far side -- it is a declaration about your own
patience. And because the thing it is guessing about is genuinely unknowable, there is no correct
value, only a value that is wrong in one direction or the other.

Set it **too short** and you will declare healthy nodes dead. A node that is alive and about to
answer -- just slow this second, behind a GC pause or a congested link -- gets guessed dead, its work
is failed over to somewhere else, and now two nodes may be doing the same work. Worse, the failover
itself adds load, which slows other nodes, which makes them miss the same too-short timeout, which
fails *them* over, and you have a cascade: the timeout that was meant to protect you against one dead
node has taken out the cluster. This is not hypothetical; it is one of the most common ways a healthy
distributed system tears itself apart.

Set it **too long** and you will leave dead nodes in rotation. A node really is gone, but your
timeout is thirty seconds, so for thirty seconds every request routed to it is swallowed, every
client waits the full thirty, and the failure you could have routed around in a second instead
degrades everything that touches the dead node. Availability is not just "the dead node is handled"
-- it is "the dead node is handled *quickly*," and a long timeout trades that away.

```mermaid
flowchart LR
  T["timeout value"] --> SH["too short"]
  T --> LO["too long"]
  SH --> FP["false positives:<br/>healthy nodes declared dead,<br/>needless failover, cascades"]
  LO --> SL["slow detection:<br/>dead node swallows traffic<br/>for the whole wait"]
  FP -.the trade.-> SL
```

Between those two failures is a band of values that are merely *acceptable*, and the only way to find
it is to stop guessing the timeout too. You measure the latency the link actually has, and you set
the timeout above it with enough margin to absorb the normal variation -- and no more, because every
millisecond of margin is detection you are giving away.

## Measure first

Stand up two containers and measure the baseline before you choose anything. A timeout picked without
a measurement is just a second guess stacked on the first.

```console runnable
$ docker network create tonet
d639fb8aee14d993b17745090106681dfb026e45a80888cd8ba53bc37d53c79a
$ docker run -d --name svc --network tonet --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo "svc alive" > index.html && python3 -m http.server 80'
240e6b78a7f3f411bdcdeaefcd89c757e59e609517392b7d08072128dfaea2f6
$ docker run -d --name client --network tonet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
c0fb78b364a0245b5ce2b66afe4731fbac58fc909cdfa8a36a27e4c18788b5f5
```

```console runnable
$ wait-for --timeout 30 -- docker exec client curl -fsS http://svc/
$ docker exec client ping -c 20 -q svc
PING svc (172.18.0.2) 56(84) bytes of data.

--- svc ping statistics ---
20 packets transmitted, 20 received, 0% packet loss, time 19447ms
rtt min/avg/max/mdev = 0.122/0.388/1.005/0.223 ms
```

On a bare bridge the round trip is a fraction of a millisecond, so almost any timeout would do. That
is the trap: you choose a timeout on a quiet network and ship it, and then the link turns into a real
one. Model a real one -- a link whose round trip is genuinely a few hundred milliseconds, the sort of
number a cross-region hop under load actually has:

```console runnable
$ netsim link client svc --delay 300
netsim: shaped client<->svc delay 300ms
$ docker exec client ping -c 20 -q svc
PING svc (172.18.0.2) 56(84) bytes of data.

--- svc ping statistics ---
20 packets transmitted, 20 received, 0% packet loss, time 19040ms
rtt min/avg/max/mdev = 600.338/603.031/612.935/3.486 ms
```

The round trip is now a little over 600 ms -- 300 each way -- and *the node is completely healthy.*
This is the crucial setup: a node can have a large, legitimate latency and be perfectly alive. Any
timeout below that latency will call this healthy node dead. Hold that number, 600-ish ms, as the
thing every timeout below is measured against.

## Too short: a healthy node declared dead

Pick a timeout well under the real round trip -- 200 ms against a 600 ms link -- and probe the healthy
service:

```console runnable
$ docker exec client curl -fsS -o /dev/null -w 'code=%{http_code}\n' --max-time 0.2 http://svc/ ; echo "exit=$?"
code=000
curl: (28) Connection timed out after 201 milliseconds
exit=28
```

`curl` times out, exit 28. The service is up. It is serving. It would have answered in about 600 ms.
But the client gave it 200, and 200 is less than 600, so the client has concluded the node is dead --
a **false positive**. In a real system this is the moment a healthy replica gets evicted, or a leader
that was merely slow gets a challenger, or a request gets retried against a second node while the
first is still working on it. Nothing was wrong with the node; the timeout was wrong about the node.
And notice the floor: 200 ms is below the injected 600 ms *on any machine*, because the box can only
add to that 600, never subtract from it, so this false positive is guaranteed, not luck.

## Too long: a dead node undetected

Now the other cost. Heal the delay and make the node genuinely dead with a partition -- the silence of
a gone machine from the last lesson. Give the probe a long, patient timeout:

```console runnable
$ netsim heal client svc
netsim: healed client<->svc
$ netsim partition client svc
netsim: partitioned client<->svc
$ docker exec client curl -fsS -o /dev/null -w 'code=%{http_code}\n' --max-time 10 http://svc/ ; echo "exit=$?"
code=000
curl: (28) Connection timed out after 10002 milliseconds
exit=28
```

It times out -- correctly, the node is unreachable -- but it took the client ten full seconds to find
out. For ten seconds a real application would have left this request hanging, and every other request
routed to this node over those ten seconds hangs too. The timeout was not *wrong* here -- the node
really is dead -- but it was expensive: ten seconds of swallowed traffic before the system could react.
A thirty-second timeout would have been thirty seconds of it. This is the price of patience, and it is
paid on every genuinely dead node for the full length of the timeout.

## Tuned: pass the healthy, catch the dead

The band between the two failures is where the timeout has to sit: comfortably above the measured
latency so the healthy slow node answers in time, and no higher than it needs to be so a dead node is
caught quickly. The link's real round trip is around 600 ms, so a timeout of 3 seconds clears it with
a wide margin -- enough to absorb a GC pause or a burst of jitter -- while still catching a dead node
in 3 seconds rather than 10 or 30.

Heal the partition, restore the realistic 600 ms link, and probe the healthy node with the tuned 3
second timeout:

```console runnable
$ netsim heal client svc
netsim: healed client<->svc
$ netsim link client svc --delay 300
netsim: shaped client<->svc delay 300ms
$ docker exec client curl -fsS -o /dev/null -w 'code=%{http_code}\n' --max-time 3 http://svc/ ; echo "exit=$?"
code=200
exit=0
```

It answers, code 200, exit 0 -- the healthy slow node is *not* declared dead, because 3 seconds is
above its 600 ms round trip. Now the same tuned timeout against a genuinely dead node:

```console runnable
$ netsim partition client svc
netsim: partitioned client<->svc
$ docker exec client curl -fsS -o /dev/null -w 'code=%{http_code}\n' --max-time 3 http://svc/ ; echo "exit=$?"
curl: (28) Connection timed out after 3003 milliseconds
code=000
exit=28
```

It times out in 3 seconds -- the dead node is caught, and caught more than three times faster than the
over-patient 10 second probe would have caught it. One timeout, tuned against a measurement, got both
cases right: it spared the healthy node and it caught the dead one promptly. Heal everything:

```console runnable
$ netsim heal client svc
netsim: healed client<->svc
```

```mermaid
stateDiagram-v2
  [*] --> Measure
  Measure: measure RTT ~600ms
  Measure --> TooShort: timeout 200ms
  Measure --> TooLong: timeout 10s
  Measure --> Tuned: timeout 3s
  TooShort: too short -> healthy node called dead
  TooLong: too long -> dead node caught slowly
  Tuned: tuned -> healthy passes, dead caught fast
```

## Why static timeouts are losing ground

A fixed timeout, even a well-tuned one, assumes the latency it was tuned against stays put. Real
latency does not: it drifts with load, time of day, and the health of a dozen things between the two
nodes. A timeout that was generous at 3am is too short at peak, and one generous at peak is wasteful
at 3am. So modern systems increasingly replace the fixed number with an **adaptive** detector that
learns the latency distribution as it runs. The phi-accrual detector is the clearest example: instead
of a yes/no at a fixed line, it outputs a *suspicion level* -- a value that rises the longer a node is
silent, scaled by how surprising that silence is given the node's recent response times. A node that
is usually chatty going quiet becomes suspicious fast; a node that is normally sluggish is given more
rope. The application picks a threshold on the suspicion level rather than a timeout in milliseconds,
and the detector adjusts the underlying wait as the network changes. It is the same trade -- false
positives against detection latency -- but made continuously against measured behaviour instead of
once against a guess. The measurement discipline you just practised is exactly what those detectors
automate.

## Assert the invariants, not the milliseconds

Every result above came with a time, and not one of the times is safe to assert, because they move
with the box. What is safe is the relationship the construction guarantees: a 200 ms timeout against
a 600 ms link *always* times out a healthy node (the false positive), a 3 s timeout against the same
link *always* lets it answer, and a 3 s timeout against a partition *always* times out (the dead node
caught). Those hold on any hardware, because the injected 600 ms is a floor the box can only raise.
Capture each verdict guarded by the probe's exit status, then assert the three invariants.

```console runnable
$ netsim link client svc --delay 300
netsim: shaped client<->svc delay 300ms
$ docker exec client curl -fsS -o /dev/null --max-time 0.2 http://svc/ && cap tune case=short_healthy result=alive || cap tune case=short_healthy result=dead_wrongly
curl: (28) Connection timed out after 200 milliseconds
$ docker exec client curl -fsS -o /dev/null --max-time 3 http://svc/ && cap tune case=tuned_healthy result=alive || cap tune case=tuned_healthy result=dead_wrongly
$ netsim partition client svc
netsim: partitioned client<->svc
$ docker exec client curl -fsS -o /dev/null --max-time 3 http://svc/ && cap tune case=tuned_dead result=alive_wrongly || cap tune case=tuned_dead result=dead
curl: (28) Connection timed out after 3002 milliseconds
$ netsim heal client svc
netsim: healed client<->svc
```

```console runnable
$ assert-evidence tune --where result=dead_wrongly
assert-evidence ok: event=tune where=result=dead_wrongly matches=1
$ assert-evidence tune --where case=tuned_healthy
assert-evidence ok: event=tune where=case=tuned_healthy matches=1
$ assert-evidence tune --where case=tuned_dead
assert-evidence ok: event=tune where=case=tuned_dead matches=1
```

The first assertion is the too-short cost made into a fact: a healthy node was declared dead. The
other two are the tuned timeout getting both cases right. None of them mentions a millisecond, so they
pass on any machine while still proving the trade. Tidy up:

```console runnable
$ docker rm -f svc client
svc
client
$ docker network rm tonet
tonet
```

```quiz
id: tt-too-short
question: "You set a request timeout of 200 ms. A healthy replica's real round-trip latency, under load, is 600 ms. What happens, and what is the systemic risk?"
options:
  - text: "The healthy replica is declared dead (a false positive); its work fails over needlessly, and the extra load can slow other nodes into missing the same timeout, cascading"
    correct: true
  - text: "Nothing bad; a 200 ms timeout simply retries until the 600 ms reply arrives"
    correct: false
  - text: "The replica is correctly identified as overloaded and given more time automatically"
    correct: false
  - text: "The timeout adapts upward to 600 ms on its own after the first failure"
    correct: false
explain: "200 ms is below the node's real 600 ms latency, so the probe always times out and the node is guessed dead though it is alive -- a false positive. Its work moves elsewhere needlessly, and the failover adds load that can push other nodes over the same too-short line, failing them over too. A fixed timeout does not adapt or retry its way out of this; the number was simply set below the latency the node legitimately has."
```

```quiz
id: tt-too-long
question: "A node is genuinely dead and your timeout is 30 seconds. The timeout is not 'wrong' -- the node really is gone -- so why is 30 seconds still a problem?"
options:
  - text: "Detection is slow: for 30 seconds every request routed to the dead node hangs and is swallowed before the system can react, so availability suffers even though the verdict is correct"
    correct: true
  - text: "A 30-second timeout corrupts the dead node's state when it eventually fires"
    correct: false
  - text: "It is not a problem; a correct verdict at any speed is equally good"
    correct: false
  - text: "The dead node will recover within 30 seconds, so the timeout wastes a recovery"
    correct: false
explain: "Handling a dead node means handling it quickly: the sooner you detect it, the sooner you route around it. A long timeout gets the verdict right but pays for it in latency -- every client that touches the dead node waits the full timeout, and every request to it is swallowed meanwhile. That is the cost that pulls against the false-positive cost: shorten the timeout to detect faster and you risk executing healthy nodes; lengthen it to spare the healthy and you tolerate dead nodes longer."
```

```quiz
id: tt-adaptive
question: "Why do systems increasingly prefer an adaptive detector like phi-accrual over a single fixed timeout?"
options:
  - text: "Real latency drifts with load and time, so a fixed number is wrong at some hours; phi-accrual learns the latency distribution and outputs a suspicion level, adjusting the effective wait as the network changes"
    correct: true
  - text: "Phi-accrual eliminates false positives entirely, removing the trade-off"
    correct: false
  - text: "A fixed timeout cannot be used over TCP, only phi-accrual can"
    correct: false
  - text: "Phi-accrual makes dead nodes answer, so detection is no longer needed"
    correct: false
explain: "A fixed timeout assumes a static latency, but latency moves with load and time of day, so a value tuned at 3am is too short at peak. Phi-accrual tracks the recent response-time distribution and raises a suspicion level scaled by how surprising the current silence is, letting the application threshold on suspicion rather than on a raw millisecond count. It does not remove the trade between false positives and detection latency -- nothing can -- it just makes that trade continuously against measured behaviour instead of once against a guess."
```

## Practice

```task
id: tt-tune-against-latency
title: "Tune a timeout against a measured link"
goal: |
  Work in `/home/learner/lab/unreliable/timeouts`. The setup has created a bridge network `tnet`, an
  HTTP service `tsvc` on port 80, and a client `tclient`, all launched with `--cap-add NET_ADMIN`.

  Show the three outcomes that define the timeout trade, and capture each as a verdict in
  `/tmp/evidence.jsonl` with `cap`, guarded by the probe's real exit status.

  1. Put a realistic 300 ms one-way delay on the link with `netsim link tclient tsvc --delay 300`, so
     the healthy service has a round trip of about 600 ms.
  2. Too short: probe `http://tsvc/` from `tclient` with `--max-time 0.2`. It will time out though the
     node is healthy. On failure `cap tune case=short_healthy result=dead_wrongly`; on success
     `cap tune case=short_healthy result=alive`.
  3. Tuned, healthy: probe again with `--max-time 3`. It will answer. On success
     `cap tune case=tuned_healthy result=alive`; on failure `cap tune case=tuned_healthy result=dead_wrongly`.
  4. Tuned, dead: replace the delay with a partition (`netsim heal` then `netsim partition tclient tsvc`)
     and probe once more with `--max-time 3`. It will time out, correctly. On failure
     `cap tune case=tuned_dead result=dead`; on success `cap tune case=tuned_dead result=alive_wrongly`.
  5. Heal the link at the end.
hints:
  - "A 0.2 s timeout is below the injected 600 ms round trip, so it always times out a node that is actually healthy -- that is the false positive."
  - "`docker exec tclient curl -fsS -o /dev/null --max-time 0.2 http://tsvc/ && cap ... result=alive || cap ... result=dead_wrongly` records whichever happened."
  - "Switch from slow-but-alive to dead by healing the delay and then partitioning: `netsim heal tclient tsvc` then `netsim partition tclient tsvc`."
  - "Leave the link healed at the end with `netsim heal tclient tsvc`."
setup: |
  mkdir -p /home/learner/lab/unreliable/timeouts
  rm -f /tmp/evidence.jsonl
  docker rm -f tsvc tclient 2>/dev/null || true
  docker network rm tnet 2>/dev/null || true
  docker network create tnet
  docker run -d --name tsvc --network tnet --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo "tsvc alive" > index.html && python3 -m http.server 80'
  docker run -d --name tclient --network tnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
  wait-for --timeout 30 -- docker exec tclient curl -fsS http://tsvc/
checks:
  - name: "The too-short timeout declared a healthy node dead"
    run: assert-evidence tune --where result=dead_wrongly >/dev/null && echo OK
    expect: "OK"
  - name: "The tuned timeout let the healthy slow node answer"
    run: assert-evidence tune --where case=tuned_healthy >/dev/null && assert-evidence tune --where result=alive >/dev/null && echo OK
    expect: "OK"
  - name: "The tuned timeout caught the genuinely dead node"
    run: assert-evidence tune --where case=tuned_dead >/dev/null && assert-evidence tune --where result=dead >/dev/null && echo OK
    expect: "OK"
solution: |
  netsim link tclient tsvc --delay 300
  docker exec tclient curl -fsS -o /dev/null --max-time 0.2 http://tsvc/ && cap tune case=short_healthy result=alive || cap tune case=short_healthy result=dead_wrongly
  docker exec tclient curl -fsS -o /dev/null --max-time 3 http://tsvc/ && cap tune case=tuned_healthy result=alive || cap tune case=tuned_healthy result=dead_wrongly
  netsim heal tclient tsvc
  netsim partition tclient tsvc
  docker exec tclient curl -fsS -o /dev/null --max-time 3 http://tsvc/ && cap tune case=tuned_dead result=alive_wrongly || cap tune case=tuned_dead result=dead
  netsim heal tclient tsvc
```

A timeout is the price you pay for not being able to know a node is dead, and you have now seen both
halves of the bill: pay too little and you execute the healthy, pay too much and you tolerate the
dead. The only honest way to set it is to measure the link and leave exactly as much margin as the
link's variation demands. That same trade, made continuously and by a majority rather than one node,
is what the consistency and consensus parts build on top of -- but it starts here, with a number you
chose on purpose because you measured what it was guessing about.
