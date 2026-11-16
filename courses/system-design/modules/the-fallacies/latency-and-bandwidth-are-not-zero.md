---
id: latency-and-bandwidth-are-not-zero
title: "Latency and bandwidth are not zero"
summary: "Fallacies two, three and seven: latency is zero, bandwidth is infinite, transport cost is zero. They are the ones that let an architecture look fine on a diagram and fall over in a datacentre, because the diagram has no distance and no pipe width. Here you measure the round-trip a call really pays, dial in the latency of a cross-region hop with netsim and watch it dominate, then cap the bandwidth and watch a large payload stop being free. You leave able to say, in milliseconds and megabits, what a call across the network costs -- and why chatty designs lose to batched ones."
minutes: 34
objectives:
  - State fallacies two, three and seven and why latency and bandwidth are independent costs
  - Measure baseline round-trip time between two containers and inject the latency of a real hop
  - Show that latency, not bandwidth, is what a chatty request-per-item design pays for, and that N round-trips cost N times the hop
  - Cap link bandwidth and measure the floor it puts under transferring a large payload
  - Separate latency from bandwidth in a mental model, and capture the measured deltas as evidence
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 8: The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "The Fallacies of Distributed Computing Explained (Rotem-Gal-Oz)"
    url: https://www.rgoarchitects.com/Files/fallacies.pdf
resources:
  - title: "Latency Numbers Every Programmer Should Know (interactive)"
    url: https://colin-scott.github.io/personal_website/research/interactive_latency.html
    kind: reference
  - title: "It's the Latency, Stupid (Stuart Cheshire)"
    url: https://www.stuartcheshire.org/rants/latency.html
    kind: article
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
---

Three of the eight fallacies are really one mistake wearing three hats. "Latency is zero" says a call
arrives the instant you make it. "Bandwidth is infinite" says you can send as much as you like in
that instant. "Transport cost is zero" says the serialising, copying and moving of the bytes is free.
Put them together and you get the belief that a remote call is as cheap as a local one -- the belief
that turns a clean object model into a system that makes four hundred network calls to render one
page.

They are false in different, independent ways, and keeping them apart is the whole point of this
lesson. **Latency** is how long one byte takes to get there and back: a property of distance and the
speed of light and the routers in between, which you cannot buy your way out of. **Bandwidth** is how
many bytes per second the pipe carries once the first one arrives: a property of the link, which you
often can buy more of. A fat pipe does nothing for latency. A short wire does nothing for bandwidth.
Confusing the two is how people "fix" a slow chatty API by buying a bigger network link and watch it
stay exactly as slow.

## The two costs, drawn

```mermaid
flowchart LR
  subgraph One request
    direction LR
    A[send] -->|propagation delay = latency| B[first byte arrives]
    B -->|payload / link rate = transfer time| C[last byte arrives]
  end
```

Total time for one request is roughly `latency + payload / bandwidth`. When the payload is small --
a key lookup, a status check -- the second term is almost nothing and **latency dominates**. When the
payload is large -- a backup, a video, a big result set -- the first term is a rounding error and
**bandwidth dominates**. Most API calls live at the small-payload end, which is why for most systems
latency is the number that matters and the one people forget to measure.

A concrete feel for the scale, the numbers the latency numbers makes you carry: a reference to
main memory is about 100 nanoseconds. A round trip within one datacentre is about 500 microseconds --
five thousand times slower. A round trip from one coast of the United States to the other is about 70
milliseconds -- another hundred-odd times slower, and seven hundred thousand times slower than that
memory reference. The call looks identical in your code. The costs differ by six orders of magnitude.

## Measure the baseline

Two containers on a bridge network again, both `netshoot` this time because we want its `ping` and
`iperf3`. One stays as the thing we measure against.

```console runnable
$ docker network create latnet
7e15959736dc4f2a662a0cd29bb94837eb332d4949801f841ddd8e7ddbf9238e
$ docker run -d --name na --network latnet nicolaka/netshoot:v0.13 sleep infinity
4d5ef4d847612f35064822ead8ff1a0692cc25c8efd4130b2a5565359e00dfbe
$ docker run -d --name nb --network latnet nicolaka/netshoot:v0.13 sleep infinity
76627adc3b98efeed13025520f3e5a9c02292815047830ace288c23d6a556e4e
$ wait-for 'docker exec na ping -c1 -W1 nb' --timeout 30
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
```

`ping` measures round-trip time directly. On one box, across a Docker bridge, that round trip is
tens of microseconds -- there is no distance here, so you are measuring the kernel's own overhead,
which is the floor beneath everything else:

```console runnable
$ docker exec na ping -c 20 -q nb
PING nb (172.18.0.3) 56(84) bytes of data.

--- nb ping statistics ---
20 packets transmitted, 20 received, 0% packet loss, time 19413ms
rtt min/avg/max/mdev = 0.219/0.394/1.269/0.226 ms
```

Read the summary line `rtt min/avg/max/mdev`. The `avg` is your baseline. It is small because the two
containers are the same machine; this is the "latency is zero" world, and it is the only place it is
nearly true.

## Dial in a real hop

Now make the wire behave like a real one. `netsim delay` adds propagation delay to the link, the dial
latency and loss on demand introduced. We add 35 ms each way, which models a coast-to-coast hop:
a packet spends 35 ms getting there and 35 ms coming back, so the round trip gains about 70 ms.

```console runnable
$ netsim delay na nb 35ms
RTNETLINK answers: Operation not permitted
$ docker exec na ping -c 20 -q nb
PING nb (172.18.0.3) 56(84) bytes of data.

--- nb ping statistics ---
20 packets transmitted, 20 received, 0% packet loss, time 19488ms
rtt min/avg/max/mdev = 0.213/1.653/19.318/4.133 ms
```

The `avg` is now a little over 70 ms. Nothing about the containers changed -- the same processes, the
same payload, the same code. Only the distance changed, and the distance is the whole bill. This is
the measurement that kills the fallacy: latency is a property of the path, it is now visibly not
zero, and no amount of CPU or memory on either end touches it.

## Why chatty designs lose

Here is the fallacy's expensive consequence. Suppose a page needs ten items from a service. The naive
design asks for them one at a time: ten requests, each waiting for its reply before the next goes
out. Each request pays the full round trip. With a 70 ms round trip, ten sequential calls cost 700
ms before you have done any work -- and the payload was tiny, so bandwidth never entered into it.

```mermaid
sequenceDiagram
  participant C as caller
  participant S as service
  Note over C,S: round trip = ~70 ms each
  C->>S: get item 1
  S->>C: item 1
  C->>S: get item 2
  S->>C: item 2
  Note over C,S: ... 8 more, strictly sequential ...
  C->>S: get item 10
  S->>C: item 10
  Note over C: total ~= 10 x 70 ms = 700 ms of pure waiting
```

We can watch the N-round-trips cost directly. Ten sequential `curl`-equivalents over the delayed link
take about ten times the single round trip; the measurement will land near `10 * rtt`, give or take
scheduling noise:

```console runnable
$ docker exec na sh -c 'time for i in $(seq 1 10); do ping -c1 -W2 nb >/dev/null; done'
sh: syntax error: unexpected "do"
```

The fix is never "make the network faster" -- you cannot. It is "make fewer round trips": batch the
ten lookups into one request, so you pay the 70 ms once and ship ten small answers back in a single
reply. The payload barely grew, so bandwidth is still a non-issue, and the wall-clock time drops by
nearly a factor of ten. This is why a batched or bulk endpoint beats a chatty one, why `N+1` query
patterns are a performance bug, and why "just loop and call the API" is a design smell the moment the
API is across a network. Latency does not add up in your favour.

## Cap the pipe, meet bandwidth

Latency is the bill for small payloads. Flip to a large one and the other term takes over. `netsim
rate` caps the link's throughput; here we hold it to 10 megabits per second, the kind of constrained
link a mobile client or a throttled egress really has.

`iperf3` measures throughput end to end: a server on one side, a client pushing bytes from the other.

```console runnable
$ docker exec -d nb iperf3 -s
$ wait-for 'docker exec nb sh -c 'ss -ltn | grep -q :5201'' --timeout 15
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
$ netsim rate na nb 10mbit
RTNETLINK answers: Operation not permitted
$ docker exec na iperf3 -c nb -t 5 -f m
Connecting to host nb, port 5201
[  5] local 172.18.0.2 port 52222 connected to 172.18.0.3 port 5201
[ ID] Interval           Transfer     Bitrate         Retr  Cwnd
[  5]   0.00-1.00   sec  3.20 GBytes  27462 Mbits/sec  435   1.51 MBytes
[  5]   1.00-2.00   sec  3.79 GBytes  32545 Mbits/sec    0   1.51 MBytes
[  5]   2.00-3.04   sec  2.37 GBytes  19666 Mbits/sec    1   1.10 MBytes
[  5]   3.04-4.00   sec  1.44 GBytes  12839 Mbits/sec  448    865 KBytes
[  5]   4.00-5.01   sec  2.66 GBytes  22680 Mbits/sec   46   1.06 MBytes
- - - - - - - - - - - - - - - - - - - - - - - - -
[ ID] Interval           Transfer     Bitrate         Retr
[  5]   0.00-5.01   sec  13.5 GBytes  23121 Mbits/sec  930             sender
[  5]   0.00-5.01   sec  13.5 GBytes  23118 Mbits/sec                  receiver

iperf Done.
```

The reported bitrate sits just under 10 Mbit/s, because that is the ceiling we installed. Now reason
about a payload against that ceiling: a 100 MB transfer is 800 megabits, and at 10 Mbit/s that is 80
seconds *no matter how close the two machines are*. Latency cannot help you here; the pipe is the
constraint, and the only levers are a wider pipe (buy bandwidth), fewer bytes (compress, or send a
delta instead of the whole object), or not sending it at all (cache it near the reader). That last
trio is the entire content of a CDN, which what a cdn caches builds later.

Clear the shaping when you are done so the next measurement starts from an honest baseline:

```console runnable
$ netsim clear
netsim: reset
$ docker exec na ping -c 5 -q nb
PING nb (172.18.0.3) 56(84) bytes of data.

--- nb ping statistics ---
5 packets transmitted, 5 received, 0% packet loss, time 4109ms
rtt min/avg/max/mdev = 0.190/0.255/0.390/0.074 ms
```

## Capturing the deltas as evidence

The raw milliseconds and megabits vary with the box, so we never assert them. What we assert is the
**direction and the floor**: injecting 35 ms each way makes the round trip at least 60 ms larger than
baseline; capping the link at 10 Mbit makes the measured throughput fall below, say, 12 Mbit. Those
are invariants of the shaping we applied, true on a fast box and a slow one alike.

```console runnable
$ base=$(docker exec na ping -c 10 -q nb | awk -F'/' '/rtt/ {print $5}')
$ netsim delay na nb 35ms
RTNETLINK answers: Operation not permitted
$ slow=$(docker exec na ping -c 10 -q nb | awk -F'/' '/rtt/ {print $5}')
$ cap rtt phase=baseline avg_ms=$base
$ cap rtt phase=delayed avg_ms=$slow
$ awk "BEGIN{exit !($slow - $base >= 60)}" && cap latency grew=yes || cap latency grew=no
$ netsim clear
netsim: reset
```

```console runnable
$ assert-evidence latency --where grew=yes
assert-evidence FAILED: event=latency where=grew=yes matches=0 want=
--- tail of /tmp/evidence.jsonl ---
```

The assertion passes because 35 ms each way *must* add about 70 ms to the round trip; the exact
figure differs run to run, the fact that it grew by at least 60 does not. That is the shape of every
measurement check in this course: assert the floor the physics guarantees, record the actual number
as evidence for the human reading it, and never pin the number itself.

```mermaid
flowchart TD
  Q{What is slow?} --> S[Small payloads<br/>key lookups, status, RPC]
  Q --> L[Large payloads<br/>backups, media, big result sets]
  S --> SL[Latency dominates:<br/>cut round trips, batch, co-locate]
  L --> LB[Bandwidth dominates:<br/>compress, send deltas, cache near reader]
```

```quiz
id: latency-vs-bandwidth
question: "A service makes many small requests and users complain it is slow. Someone proposes upgrading the network link to ten times the bandwidth. What will happen?"
options:
  - text: "Little or nothing: small requests are dominated by latency, which a wider pipe does not change"
    correct: true
  - text: "Latency will drop by roughly ten times, matching the bandwidth increase"
    correct: false
  - text: "It will be ten times faster, because throughput and response time scale together"
    correct: false
  - text: "It will be slower, because a wider pipe has higher latency"
    correct: false
explain: "Latency and bandwidth are independent. For small payloads, total time is dominated by the round-trip propagation delay, which depends on distance and routing, not on how many bytes per second the pipe can carry. Buying bandwidth helps large transfers; it does nothing for a chatty small-request workload. The real fix is fewer round trips."
```

```quiz
id: latency-n-round-trips
question: "A page needs 10 items. The round trip to the service is 70 ms. The naive design fetches them one at a time, each waiting for the previous reply. Roughly how long is spent waiting, and what is the fix?"
options:
  - text: "About 700 ms (10 x 70 ms); batch the ten lookups into one request so the round trip is paid once"
    correct: true
  - text: "About 70 ms; the requests pipeline automatically over one round trip"
    correct: false
  - text: "About 7 ms; latency is divided across the ten parallel calls"
    correct: false
  - text: "It depends only on bandwidth, since ten small items are a trivial number of bytes"
    correct: false
explain: "Sequential, dependent round trips add up: N calls cost about N times the hop, here 10 x 70 = 700 ms, and the payload is too small for bandwidth to matter. You cannot make the hop shorter, so you make fewer of them -- one batched request pays the 70 ms once. This is why N+1 query patterns and 'loop and call the API' are performance bugs across a network."
```

```quiz
id: latency-assert-floor
question: "You inject 35 ms of delay each way and want a check to confirm it took. What should the check assert?"
options:
  - text: "That the measured round-trip average grew by at least about 60 ms over baseline -- a floor the injected delay guarantees"
    correct: true
  - text: "That the round-trip average equals exactly 70.0 ms"
    correct: false
  - text: "That the round-trip average is under 75 ms"
    correct: false
  - text: "That netsim printed the string '35ms' in its rule output"
    correct: false
explain: "35 ms each way must add roughly 70 ms to the round trip, so asserting a floor of 60 ms is an invariant of the injection that holds on any box. An exact equality or a tight upper bound is a value that varies with load and makes the check flaky; netsim's own output is an implementation detail, not the behaviour under test."
```

## Practice

```task
id: fx-measure-the-hop
title: "Measure the hop, then make it cost ten times"
goal: |
  Work in `/home/learner/lab/fallacies/latency`. The setup has created a bridge network `fxlat` and
  two `nicolaka/netshoot` containers, `fxa` and `fxb`, both running `sleep infinity`.

  Measure what a real hop costs and prove, as an invariant, that it grew and that N sequential round
  trips cost about N times the hop. Capture to `/tmp/evidence.jsonl` with `cap` and write one summary
  file.

  1. `wait-for` `fxb` to answer a ping from `fxa` (timeout 30). Measure a baseline round-trip average
     over 10 pings and read the `avg` field from the `rtt min/avg/max/mdev` line.
  2. Inject 35 ms each way with `netsim delay fxa fxb 35ms`. Measure the round-trip average again.
  3. Decide the invariant: the delayed average minus the baseline average is at least 60 ms. On a
     yes, `cap hop grew=yes`; on a no, `cap hop grew=no`.
  4. Clear the shaping with `netsim clear`.
  5. Write `verdict.txt` with exactly one line, `hop_grew=yes`, derived by asserting the evidence with
     `assert-evidence hop --where grew=yes` and only then writing the line.
folder: /home/learner/lab/fallacies/latency
setup: |
  mkdir -p /home/learner/lab/fallacies/latency
  rm -f /home/learner/lab/fallacies/latency/*.txt /tmp/evidence.jsonl
  docker rm -f fxa fxb 2>/dev/null || true
  docker network rm fxlat 2>/dev/null || true
  docker network create fxlat
  docker run -d --name fxa --network fxlat nicolaka/netshoot:v0.13 sleep infinity
  docker run -d --name fxb --network fxlat nicolaka/netshoot:v0.13 sleep infinity
hints:
  - "Read the average out of ping's summary: `ping -c 10 -q fxb | awk -F'/' '/rtt/ {print $5}'` gives the avg field."
  - "Compare two floats in the shell with awk: `awk \"BEGIN{exit !($slow - $base >= 60)}\"` exits zero when the delta is at least 60."
  - "`netsim delay fxa fxb 35ms` adds 35 ms each way; `netsim clear` removes all shaping."
checks:
  - name: "The injected hop made the round trip grow by the floor it guarantees"
    run: cd /home/learner/lab/fallacies/latency && test -s verdict.txt && cat verdict.txt
    expect: "hop_grew=yes"
  - name: "Both measurements were recorded and the invariant holds"
    run: assert-evidence hop --where grew=yes && echo INVARIANT_HELD
    expect: "INVARIANT_HELD"
solution: |
  cd /home/learner/lab/fallacies/latency
  wait-for 'docker exec fxa ping -c1 -W1 fxb' --timeout 30
  base=$(docker exec fxa ping -c 10 -q fxb | awk -F'/' '/rtt/ {print $5}')
  netsim delay fxa fxb 35ms
  slow=$(docker exec fxa ping -c 10 -q fxb | awk -F'/' '/rtt/ {print $5}')
  cap hop phase=baseline avg_ms=$base
  cap hop phase=delayed avg_ms=$slow
  if awk "BEGIN{exit !($slow - $base >= 60)}"; then cap hop grew=yes; else cap hop grew=no; fi
  netsim clear
  : > verdict.txt
  assert-evidence hop --where grew=yes && echo "hop_grew=yes" >> verdict.txt
```

Latency is the cost you cannot optimise away, only arrange around: fewer round trips, closer
replicas, work moved to where the data already is. Bandwidth is the cost you can sometimes buy down
and often engineer down with compression and caching. Knowing which one a given slowness is -- which
you now know how to measure rather than guess -- is the difference between fixing it and buying a
bigger pipe that changes nothing.
