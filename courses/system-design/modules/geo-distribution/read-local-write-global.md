---
id: read-local-write-global
title: "Read-local, write-global"
summary: "Once your users span continents, one copy of the data in one region is a latency tax paid by everyone far from it. The usual answer is to keep a full replica in every region and split the two halves of a request: reads are served from the nearest replica and are fast, while writes still go to a single home region and pay the wide-area round trip. That split buys cheap reads everywhere at the price of slow writes and stale reads, and this lesson makes you measure both. You shape a WAN between a home region and an edge region with netsim, time a local read against a cross-region write, and watch an edge read serve a stale value during the replication-lag window before it catches up."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Explain the read-local, write-global pattern: a full replica per region, reads served locally, writes routed to one home region"
  - Measure a local read against a cross-region write and show the write pays a wide-area round trip the read does not
  - Reproduce a stale local read during the replication-lag window and watch the edge replica catch up
  - "State the two prices this pattern charges: slow writes from far regions and bounded-stale local reads"
  - Capture the measured latencies and the staleness as evidence and assert the invariant, not the millisecond
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication"
    url: https://dataintensive.net/
  - title: "Spanner: Google's Globally-Distributed Database"
    url: https://research.google/pubs/pub39966/
resources:
  - title: "AWS -- Multi-Region Application Architecture"
    url: https://docs.aws.amazon.com/whitepapers/latest/aws-multi-region-fundamentals/aws-multi-region-fundamentals.html
    kind: guide
  - title: "It's the Latency, Stupid (Stuart Cheshire)"
    url: https://www.stuartcheshire.org/rants/latency.html
    kind: article
---

A single region is the right answer for most systems, right up until your users are not in it. A user
in Sydney talking to a database in Virginia pays a couple of hundred milliseconds of ocean on every
request, and no amount of CPU on either end removes it: the distance is the bill, and the only levers
are a shorter path or fewer trips. So once the users spread out, the data has to spread out too, and
the first and most common way to do that is the pattern this lesson is about.

Keep a **full replica in every region**. Then split a request into its two halves and treat them
differently. **Reads go to the nearest replica** -- the one in the user's own region, a fraction of a
millisecond away -- so reads are fast everywhere. **Writes go to one designated region**, the *home
region* for that data, which is the single leader; a write from anywhere else crosses the wide area to
reach it. That is **read-local, write-global**: local reads, global (single-home) writes. It is
single-leader replication from the last part, stretched across a WAN and with a read replica parked
next to every user.

The reason it is the default is that most workloads read far more than they write, and most of those
reads do not need the newest possible value. Serving them locally turns the common case cheap. The
reason it is not free is written into its name: a write from a far region still pays the full round
trip to the home region, and a local read, being a copy, can be *behind* the home region by whatever
the replication lag is. You buy cheap reads with slow writes and with staleness. This lesson makes you
measure all three numbers so the trade stops being a slogan.

```mermaid
flowchart LR
  subgraph HR["home region (leader)"]
    L[("primary<br/>takes all writes")]
  end
  subgraph ER["edge region (replica)"]
    R[("read replica<br/>serves local reads")]
  end
  UE["edge user"] -->|"read: local, sub-ms"| R
  UE -->|"write: crosses the WAN"| L
  L -. "async replication<br/>(this is the lag)" .-> R
```

## Why split the request at all

You could put a full read-write copy in every region and let each region take its own writes -- but
that is multi-leader replication, which the last module showed buys local writes at the cost of write
conflicts you then have to resolve. Read-local, write-global makes the opposite choice. By sending
*every* write to one home region, it keeps the single-leader guarantee: one node orders all writes to
a key, so there are no conflicts, ever. The cost of that simplicity is the wide-area write. You are
trading write latency for the absence of conflicts, which is the right trade whenever writes are
rare, must not be lost or merged, or have a natural home -- a user's own account data, say, which is
almost always written from the user's own region anyway.

The phrase "home region" is doing real work. The pattern is only cheap if most writes to a piece of
data originate *in* its home region, so the expensive cross-region write is the exception, not the
rule. Pick the home region for a user's data to be the region that user lives in and the WAN write
almost never happens; pick it badly -- a European user whose home region is in the US -- and every
write that user makes pays the ocean. The next lesson, on data residency, turns that placement from a
performance choice into a legal obligation.

## Stand up two regions

This lesson's sandbox adds `netsim`, the dial that shapes the network between containers. Stand up a
home region and an edge region -- two containers on a network of their own, each with a tiny store at
`/data/store` holding one line, `balance=100`. They launch with `--cap-add NET_ADMIN` and carry
`tc` and `iptables` so `netsim` can shape the link between them.

```console runnable
$ docker network create geo
5fcaa7dd3454c7dbb0e3b1bd7b67ccb90cd523b3b1c897b274bbc6283df3fa7a
$ docker run -d --name home --cap-add NET_ADMIN --network geo alpine:3.21 \
    sh -c 'apk add --no-cache iptables iproute2 >/dev/null 2>&1; mkdir -p /data; echo "balance=100" > /data/store; tail -f /dev/null'
d692c5f66e87e22fce8868e46896d24dac2a582638a3b1f19eaa165de6006f3d
$ docker run -d --name edge --cap-add NET_ADMIN --network geo alpine:3.21 \
    sh -c 'apk add --no-cache iptables iproute2 >/dev/null 2>&1; mkdir -p /data; echo "balance=100" > /data/store; tail -f /dev/null'
4919e2a5f1d22c923e29a0d9fb43a2e8526b6125510d26c17eeabf702a962ac0
```

Do not sleep and hope the tools are installed; wait for readiness with a bounded poll that gives up
loudly:

```console runnable
$ wait-for "docker exec home sh -c 'command -v tc >/dev/null && command -v iptables >/dev/null'" --timeout 60
$ wait-for "docker exec edge sh -c 'command -v tc >/dev/null && command -v iptables >/dev/null'" --timeout 60
```

Now make the link between them an ocean. A hundred milliseconds each way is a realistic cross-continent
round trip of about two hundred:

```console runnable
$ netsim link home edge --delay 100
netsim: shaped home<->edge delay 100ms
$ docker exec edge ping -c 1 -W 3 home
PING home (172.18.0.2): 56 data bytes
64 bytes from 172.18.0.2: seq=0 ttl=64 time=202.488 ms

--- home ping statistics ---
1 packets transmitted, 1 packets received, 0% packet loss
round-trip min/avg/max = 202.488/202.488/202.488 ms
```

The ping returns in roughly 200 ms. The link is slow, not cut -- that distinction is the whole of the
next module, but here the point is only that `home` is far away from `edge`'s point of view.

## The local read is nearly free

A read in the edge region is served from the edge replica's own copy. It never leaves the region, so
the WAN delay does not touch it:

```console runnable
$ docker exec edge cat /data/store
balance=100
```

That returns `balance=100` in well under a millisecond. Compare it to what the same read would cost if
the edge user had to reach the home region for it: about 200 ms, the round trip you just measured. For
a read-heavy workload -- which is almost all of them -- serving reads locally is the difference between
a snappy page and a visibly slow one, multiplied by every read every edge user makes.

## The write pays the ocean

A write is different. There is only one leader, `home`, so a write from the edge region has to cross
the WAN to reach it. Model the write as the edge region sending the new value to `home`: the value
lands at home immediately, but the edge user waited the full round trip for the acknowledgement.

```console runnable
$ docker exec edge ping -c 1 -W 3 home
PING home (172.18.0.2): 56 data bytes
64 bytes from 172.18.0.2: seq=0 ttl=64 time=205.555 ms

--- home ping statistics ---
1 packets transmitted, 1 packets received, 0% packet loss
round-trip min/avg/max = 205.555/205.555/205.555 ms
$ docker exec home sh -c 'echo "balance=140" > /data/store; cat /data/store'
balance=140
```

The ping is the write's round trip: about 200 ms to reach `home` and hear back, and only then is the
value `balance=140` accepted there. The edge user who made that write waited that full round trip for
it to be acknowledged, because the acknowledgement had to come back across the ocean. There is no trick that
removes this under single-leader: the one node that is allowed to order writes is far away, and being
far away costs what distance costs. If writes from this region were frequent, this is the number that
would push you toward a second leader here and the conflicts that come with it.

## The local read can be stale

Here is the price that is easy to forget because it is invisible until it bites. The edge replica is a
*copy*, kept current by asynchronous replication, and asynchronous means *behind*. In the window
between a write landing at home and the replication stream carrying it to the edge, a local read at the
edge returns the **old** value -- confidently, with no error, as if it were current.

Read the edge right now, before replication has carried the new balance over:

```console runnable
$ docker exec edge cat /data/store
balance=100
```

It still says `balance=100`. The home region has `140`; the edge has `100`; both are behaving
correctly. The edge is not broken, it is merely *lagged* -- it has not yet received the write, which is
still making its way across the 200 ms link. A user reading their balance from the edge in this window
sees a stale number. Whether that is harmless (a slightly old view count) or serious (a balance they
are about to spend against) is a product decision, and the replication-lag module names the specific
anomalies -- not reading your own writes, time going backwards -- that this window produces.

Now let replication catch up. Ship the home region's store to the edge, the way the async stream would:

```console runnable
$ docker exec home cat /data/store | docker exec -i edge sh -c 'cat > /data/store'
$ docker exec edge cat /data/store
balance=140
```

The edge now reads `balance=140`. The staleness was real and it was temporary; the edge converges on
the home region's value once the write arrives. That is the deal in one sentence: **local reads are
fast and bounded-stale**, and how stale depends entirely on the replication lag, which the WAN delay
you dialled in makes larger.

```mermaid
sequenceDiagram
    participant U as edge user
    participant E as edge replica
    participant H as home (leader)
    U->>H: write balance=140 (crosses WAN, ~200ms)
    H-->>U: ack (another ~100ms back)
    Note over E,H: replication stream still in flight
    U->>E: read balance
    E-->>U: 100 (stale! write not here yet)
    H-->>E: replicate balance=140
    U->>E: read balance
    E-->>U: 140 (caught up)
```

Heal the link so the regions are a room apart again, and tidy up:

```console runnable
$ netsim heal home edge
netsim: healed home<->edge
$ docker rm -f home edge
home
edge
$ docker network rm geo
geo
```

## Assert the shape, record the numbers

The milliseconds vary with the box, so you never assert them. You assert the **invariant the pattern
guarantees** -- a cross-region write costs far more than a local read, and a local read in the lag
window is stale -- and you record the actual numbers as evidence for whoever reads the run. A write
that crosses a 100 ms-each-way link must cost well over 80 ms while a local read stays under 20, on any
machine, so those floors are safe. The practice task measures both latencies, captures the comparison,
reproduces a stale read, and asserts the invariants against the captured evidence rather than racing the
live replication.

```task
id: rlwg-measure-the-split
title: "Measure the two halves of the request"
goal: |
  The setup has built a network `geo` with a home region `home` and an edge region `edge`, each holding
  `balance=100` at `/data/store`, both reachable, both carrying the `tc` and `iptables` tools `netsim`
  needs.

  Show, with measurements, what read-local, write-global charges:

  1. Shape the link with `netsim link home edge --delay 100`, so the WAN round trip is about 200 ms.
  2. Measure the **local read**: time is not the point, distance is -- read `/data/store` from `edge`
     (it is local, so it never crosses the WAN) and record the round trip to a *local* peer as the read
     cost. Use `ping -c 1 -W 3 127.0.0.1` from `edge` as the stand-in for a local read's network cost.
  3. Measure the **cross-region write cost**: ping `home` from `edge` once and read the round-trip
     milliseconds. That is what a write to the single home region pays.
  4. The numbers are transient, so do not grade them live. Capture the event `split` with `ok=1` when
     the write round trip is at least 80 ms and the local one is under 20 ms (and `ok=0` otherwise),
     recording both numbers on the line.
  5. Reproduce a stale local read: write `balance=140` to `home` only, then read `edge` *before*
     replicating. If `edge` still reads `balance=100` while `home` reads `balance=140`, capture
     `stale saw=yes`; otherwise `stale saw=no`. Then replicate home's store to edge and heal the link
     with `netsim heal home edge`.

  The link is shaped, not cut, so `home` must still be reachable from `edge` at the end.
folder: /home/learner/lab/geo/split
hints:
  - "`netsim link home edge --delay 100` shapes both directions; `netsim show` prints the qdisc it installed."
  - "Busybox ping prints `time=200.123 ms`; `sed -n 's/.*time=\\([0-9]*\\).*/\\1/p'` pulls the integer milliseconds."
  - "`cap split ok=1 write=$W read=$R` appends one JSON line to /tmp/evidence.jsonl; `assert-evidence split --where ok=1` reads it back."
  - "Read the stale value with `docker exec edge cat /data/store`; replicate with `docker exec home cat /data/store | docker exec -i edge sh -c 'cat > /data/store'`."
setup: |
  : > /tmp/evidence.jsonl
  mkdir -p /home/learner/lab/geo/split
  docker rm -f home edge >/dev/null 2>&1
  docker network rm geo >/dev/null 2>&1
  docker network create geo >/dev/null
  docker run -d --name home --cap-add NET_ADMIN --network geo alpine:3.21 \
    sh -c 'apk add --no-cache iptables iproute2 >/dev/null 2>&1; mkdir -p /data; echo "balance=100" > /data/store; tail -f /dev/null' >/dev/null
  docker run -d --name edge --cap-add NET_ADMIN --network geo alpine:3.21 \
    sh -c 'apk add --no-cache iptables iproute2 >/dev/null 2>&1; mkdir -p /data; echo "balance=100" > /data/store; tail -f /dev/null' >/dev/null
  wait-for "docker exec home sh -c 'command -v tc >/dev/null && command -v iptables >/dev/null'" --timeout 60
  wait-for "docker exec edge sh -c 'command -v tc >/dev/null && command -v iptables >/dev/null'" --timeout 60
checks:
  - name: "the cross-region write was recorded as far costlier than the local read"
    run: assert-evidence split --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "a stale local read was observed during the lag window"
    run: assert-evidence stale --where saw=yes >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the link was shaped, not cut -- home is still reachable"
    run: docker exec edge ping -c 1 -W 3 home >/dev/null 2>&1 && echo UP
    expect: UP
    within: 15
solution: |
  netsim link home edge --delay 100
  R=$(docker exec edge ping -c 1 -W 3 127.0.0.1 | sed -n 's/.*time=\([0-9]*\).*/\1/p')
  W=$(docker exec edge ping -c 1 -W 3 home | sed -n 's/.*time=\([0-9]*\).*/\1/p')
  if [ "${W:-0}" -ge 80 ] && [ "${R:-0}" -lt 20 ]; then
    cap split ok=1 write=${W} read=${R}
  else
    cap split ok=0 write=${W:-NA} read=${R:-NA}
  fi
  docker exec home sh -c 'echo "balance=140" > /data/store'
  E=$(docker exec edge cat /data/store)
  H=$(docker exec home cat /data/store)
  if [ "$E" = "balance=100" ] && [ "$H" = "balance=140" ]; then cap stale saw=yes; else cap stale saw=no; fi
  docker exec home cat /data/store | docker exec -i edge sh -c 'cat > /data/store'
  netsim heal home edge
```

Read-local, write-global is single-leader replication worn across a map. It makes the common case --
a local read of data that rarely changes -- as cheap as the local network, and it charges for that with
two things you must design around: a wide-area round trip on every write from a far region, and a local
read that can lag the home region by the replication window. The next lesson takes the idea of a home
region and makes keeping data there a rule you are not allowed to break, which changes what a global
query is even allowed to do.

```quiz
id: rlwg-what-is-local
question: "In read-local, write-global, which requests are served from the user's nearest region and which cross the wide area?"
options:
  - text: "Reads are served from the local replica in the user's region; writes cross the WAN to the single home region that owns the data"
    correct: true
  - text: "Both reads and writes are served locally, and only replication crosses the WAN"
    correct: false
  - text: "Reads cross the WAN to the home region for freshness; writes are buffered locally"
    correct: false
  - text: "Reads and writes both go to the home region; only the DNS lookup is local"
    correct: false
explain: "The pattern keeps a full replica in every region and splits the request: reads go to the nearest replica and are fast because they never leave the region, while every write goes to one designated home region -- the single leader -- so a write from a far region pays the full wide-area round trip. That split is exactly what buys cheap reads everywhere, and it is why the pattern is single-leader replication stretched across a WAN rather than multi-leader."
```

```quiz
id: rlwg-why-single-home
question: "Why send every write to one home region instead of letting each region accept its own writes?"
options:
  - text: "A single home region keeps the single-leader guarantee -- one node orders all writes to a key, so there are no write conflicts -- at the cost of a wide-area write from far regions"
    correct: true
  - text: "Letting each region write locally is impossible; databases cannot replicate writes in more than one direction"
    correct: false
  - text: "A single home region makes writes faster for everyone, including far regions"
    correct: false
  - text: "Multiple write regions would double the storage cost, which single-home avoids"
    correct: false
explain: "Routing every write through one leader means that leader orders all writes to a key, so two writes can never disagree about which came first -- no conflicts, by construction. Letting each region take its own writes is multi-leader replication, which buys local write latency but creates write conflicts you then have to detect and resolve. Read-local, write-global makes the opposite trade: it accepts a slow write from far regions in exchange for never having to resolve a conflict, which is the right trade when a user's data has a natural home region it is almost always written from."
```

```quiz
id: rlwg-stale-read
question: "An edge user writes balance=140 to the home region, then immediately reads their balance from the local edge replica and sees 100. What happened?"
options:
  - text: "The edge replica is asynchronously replicated and has not yet received the write, so it correctly serves its last-known value until the replication stream catches up"
    correct: true
  - text: "The write failed; a successful write would be visible on every replica instantly"
    correct: false
  - text: "The edge replica is corrupt and must be rebuilt from the home region"
    correct: false
  - text: "The home region rejected the write because the edge replica disagreed with it"
    correct: false
explain: "A local read is a read of a copy, and the copy is kept current by asynchronous replication -- which means it is behind by whatever the lag is. In the window between the write landing at home and the replication stream carrying it to the edge, the edge serves its old value with no error, because from its point of view that is still the current value. The staleness is real and bounded: once the write arrives, the edge converges on 140. This window is exactly what produces the read-your-writes and monotonic-read anomalies the lag module names."
```

```quiz
id: rlwg-assert-floor
question: "You injected 100 ms each way between home and edge and want a check to confirm the write-global cost. What should the check assert?"
options:
  - text: "That the measured cross-region round trip is at least about 80 ms while the local one stays under 20 -- floors the shaping guarantees on any box"
    correct: true
  - text: "That the cross-region round trip equals exactly 200.0 ms"
    correct: false
  - text: "That the local read completes in under 1 ms every time"
    correct: false
  - text: "That netsim show contains the string 'delay 100.0ms'"
    correct: false
explain: "100 ms each way must add roughly 200 ms to a round trip, so a floor of 80 ms for the cross-region write and a ceiling of 20 ms for the local read are invariants that hold no matter how loaded the box is. An exact equality or a sub-millisecond guarantee is a value that varies with scheduling noise and makes the check flaky, and netsim's own rule text is an implementation detail, not the behaviour under test. Assert the floor physics guarantees; record the exact numbers for the reader."
```
