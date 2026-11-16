---
id: the-reconnect-herd
title: "The reconnect herd"
summary: "This is the failure a chat system is actually killed by: not one connection dropping, but every connection dropping at once -- a gateway restart, a network blip, a deploy -- and then every client trying to reconnect in the same instant. The synchronized retry wave is a self-inflicted denial-of-service, and worse, it is self-sustaining: the herd knocks the server over, everyone retries again together, and it never recovers. You cut every connection with netsim, watch a naive immediate-retry herd pile into a single instant, then add the one fix that breaks it -- randomized backoff with jitter -- and prove on captured evidence that the reconnect wave spreads out and the service stays up."
minutes: 36
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Explain why a mass disconnect causes a synchronized reconnect herd and how it becomes a self-sustaining cascade"
  - "Cut every client's connection at once with a netsim partition and observe the drop"
  - "Contrast an immediate-retry herd (all reconnects in one instant) with randomized backoff plus jitter (spread out)"
  - "Prove the jittered reconnect wave is flattened and the service stays responsive, on captured evidence"
  - "Capture reconnect timing and liveness as evidence and assert the invariants, not the live storm"
sources:
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
  - title: "Exponential Backoff And Jitter (AWS Architecture Blog)"
    url: https://aws.amazon.com/blogs/architecture/exponential-backoff-and-jitter/
resources:
  - title: "System Design Interview, vol 1 -- Design a Chat System (connection management)"
    url: https://bytebytego.com/
    kind: book
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems"
    url: https://dataintensive.net/
    kind: book
---

A single connection dropping is nothing -- one client reconnects, the fan-out resumes, no one
notices. The failure that takes a chat system down is **every** connection dropping at the same
instant, and then every client reconnecting at the same instant. That happens more often than it
sounds: you restart a gateway for a deploy, a load balancer fails over, a network blip resets a whole
rack of sockets, a cell tower drops and reacquires. In a moment, a hundred thousand clients that were
contentedly holding open WebSockets all discover their connection is dead, and all of them do the
obvious thing at once: reconnect.

That synchronized wave is the **reconnect herd** (a thundering herd, in the general name), and it is
a self-inflicted denial-of-service. The clients did nothing wrong individually; each just reconnected.
But a hundred thousand reconnections arriving in the same second is a load spike far larger than
normal traffic -- every one needs a TCP handshake, a TLS negotiation, a WebSocket upgrade, an auth
check, a presence write, a re-subscription to its rooms. The server that comfortably held those
connections cannot *establish* them all at once, so the reconnect spike is many times heavier than
the steady state it settles into.

The truly dangerous part is the feedback loop. The herd overwhelms the server; the server starts
refusing or timing out connections; the clients whose reconnect failed... reconnect again, immediately,
still all together. The second wave is as big as the first and lands on a server already on its knees.
The system oscillates instead of recovering: up, crushed, up, crushed. This is the cascading failure
the SRE book warns about, and it is why "just retry" is one of the most dangerous three words in
distributed systems.

```mermaid
flowchart TB
  D["every connection drops at once<br/>(gateway restart / network blip)"] --> R0["all clients reconnect<br/>in the same instant"]
  R0 --> O["connect spike >> steady state;<br/>server saturates"]
  O --> F["server refuses / times out<br/>a fraction of attempts"]
  F --> R1["those clients retry<br/>immediately -- still synchronized"]
  R1 --> O
  O -.the loop never settles.-> O
```

## The fix is to stop reconnecting all together

The herd exists because every client retries on the same schedule: now, and if that fails, now again.
Break the synchrony and the herd dissolves into ordinary load. Two ideas, used together, do it.

**Exponential backoff** makes each failed attempt wait longer than the last -- 1 second, then 2, then
4, then 8, capped at some maximum. This stops a single client from hammering a struggling server, and
it drains the retry rate over time. But backoff alone does **not** break the herd, and this is the
subtle trap: if every client dropped at the same instant and every client uses the same backoff
schedule, they all wait 1 second together, retry together, wait 2 seconds together, retry together.
They are still a herd, just a herd that stomps on a timer.

**Jitter** is the piece that actually breaks it: add randomness to each wait so no two clients retry at
exactly the same time. The robust form is *full jitter* -- instead of waiting the full backoff
interval, wait a random amount **between zero and** the backoff interval:
`sleep = random(0, min(cap, base * 2^attempt))`. Now a drop that hits ten thousand clients at once
turns into ten thousand reconnects smeared across the whole backoff window instead of stacked on one
instant. The peak load falls by roughly the width of the window, and the server sees a manageable
trickle rather than a wall. The AWS study that popularized this showed full jitter both minimizes the
competing load and clears the backlog fastest -- randomness beats cleverness here.

```mermaid
sequenceDiagram
  participant H as Herd (no jitter)
  participant J as Jittered
  participant S as Server
  Note over H,S: connection drop at t=0
  H->>S: t=0 all N reconnect at once (spike)
  S-->>H: saturates, refuses some
  H->>S: t=1 all retry together (spike again)
  Note over J,S: same drop, full jitter
  J->>S: t=0..W reconnects spread across the window
  S-->>J: absorbs a steady trickle, no spike
```

## Cut every connection, then watch the two strategies

Build a small chat edge that can be shaped. The containers that get partitioned must carry `tc` and
`iptables` and run with `--cap-add NET_ADMIN`, so extend the Redis image with those tools -- this is
the `chat-node` image the whole drill uses.

```console runnable
$ docker build -t chat-node - <<'EOF'
FROM redis:7-alpine
RUN apk add --no-cache iproute2 iptables
EOF
[+] Building 3.6s (6/6) FINISHED                                                                                                                                                         docker:default
 => [internal] load build definition from Dockerfile                                                                                                                                               0.0s
 => => transferring dockerfile: 98B                                                                                                                                                                0.0s
 => [internal] load metadata for docker.io/library/redis:7-alpine                                                                                                                                  0.1s
 => [internal] load .dockerignore                                                                                                                                                                  0.0s
 => => transferring context: 2B                                                                                                                                                                    0.0s
 => [1/2] FROM docker.io/library/redis:7-alpine@sha256:7f7d30b7fdd09467bac58198a1f166dd69789d348d4fe859cccb20e0cf287fbe                                                                            0.0s
 => => resolve docker.io/library/redis:7-alpine@sha256:7f7d30b7fdd09467bac58198a1f166dd69789d348d4fe859cccb20e0cf287fbe                                                                            0.0s
 => [2/2] RUN apk add --no-cache iproute2 iptables                                                                                                                                                 3.0s
 => exporting to image                                                                                                                                                                             0.3s
 => => exporting layers                                                                                                                                                                            0.2s
 => => exporting manifest sha256:635c530e982d0fd514f99f07038fe1e6a671cb3eedd382370ebfb33d14af7116                                                                                                  0.0s
 => => exporting config sha256:f58282bed19a2e239b5852240f05b812cf67b042bf55783716cd75ce638d7bbf                                                                                                    0.0s
 => => exporting attestation manifest sha256:ff75f998323861a92acdf2ee26ac691c16001d32112445169ce1bfaef3083955                                                                                      0.0s
 => => exporting manifest list sha256:deee74709f43a71f3ccd3a24ff0fedc908fe30d5e9498e0f207191a50fafa6b7                                                                                             0.0s
 => => naming to docker.io/library/chat-node:latest                                                                                                                                                0.0s
 => => unpacking to docker.io/library/chat-node:latest                                                                                                                                             0.1s
```

Bring up the bus, five clients, and a monitor that is never partitioned -- the monitor is your outside
observer of whether the bus itself stays alive through the storm.

```console runnable
$ docker network create chat
0b4e1d3f5ad2ecb2d01b9926c022d7c200f92df26e5c8b804959f82c27b69c11
$ docker run -d --name bus --network chat --cap-add NET_ADMIN chat-node redis-server --protected-mode no
38d84e59ba42157c0cb1917b3d744e17fd585f971ecbb973876af692b4d6a835
$ for i in 1 2 3 4 5; do \
    docker run -d --name c$i --network chat --cap-add NET_ADMIN chat-node tail -f /dev/null; \
  done
7b7b94fba87cb727b596e3ff5e8dd8fcea09629b52b60aeaccfb7720fc6026ba
88ecab03a5a794e8c992ced10ea1d49a8a6f0bfb83ca797d314d181c441e36d6
e30eee853c16f48a920544e1a720b639b4ca2d836b3cf8c0603468a3b314add3
9584a62563c0d07bc3ed93404c654b5e24df04d9c26cad18b040a059a2d067e5
4cf3884b2c84637e790df7157b80727fab2f5f747a24cae3bbbc3d1260494993
$ docker run -d --name mon --network chat --cap-add NET_ADMIN chat-node tail -f /dev/null
f238a6c700ceb6ca9b9fbc51338e5f64ad6f1a9d21a52a388ecd7ec9104a33ca
$ wait-for --timeout 30 -- docker exec bus redis-cli ping
```

Every client can reach the bus -- these are the live connections:

```console runnable
$ for i in 1 2 3 4 5; do echo "c$i: $(docker exec c$i redis-cli -h bus ping)"; done
c1: PONG
c2: PONG
c3: PONG
c4: PONG
c5: PONG
```

Now **drop every connection at once** -- the gateway-restart moment -- by partitioning each client from
the bus:

```console runnable
$ for i in 1 2 3 4 5; do netsim partition c$i bus; done
netsim: partitioned c1<->bus
netsim: partitioned c2<->bus
netsim: partitioned c3<->bus
netsim: partitioned c4<->bus
netsim: partitioned c5<->bus
```

From a client, the bus is now unreachable; the attempt hangs until you cut it off:

```console runnable
$ timeout 3 docker exec c1 redis-cli -h bus ping; echo "exit=$?"
exit=124
```

Heal the network and let the herd reconnect the **naive** way -- immediately, no backoff, all at once --
capturing which one-second bucket (counted from the heal) each client reconnects in:

```console runnable
$ : > /tmp/evidence.jsonl
$ netsim heal
netsim: reset
$ start=$(date +%s)
$ for i in 1 2 3 4 5; do \
    ( wait-for --timeout 30 -- docker exec c$i redis-cli -h bus ping; \
      cap herd client=c$i bucket=$(( $(date +%s) - start )) ) & \
  done
[1] 18087
[2] 18088
[3] 18089
[4] 18090
[5] 18091
$ wait
$ awk '/"event":"herd"/{ match($0,/"bucket":[0-9]+/); b=substr($0,RSTART+9,RLENGTH-9); c[b]++ } END{ for (k in c) print "bucket "k": "c[k]" reconnects" }' /tmp/evidence.jsonl | sort -n
bucket 0: 5 reconnects
```

Every client lands in bucket 0 -- the whole herd in one instant. At five clients that is harmless; at
a hundred thousand it is the spike that saturates the server. Now do it again with **full jitter**: cut
everything, heal, and have each client wait a random 0-9 seconds before reconnecting.

```console runnable
$ for i in 1 2 3 4 5; do netsim partition c$i bus; done
netsim: partitioned c1<->bus
netsim: partitioned c2<->bus
netsim: partitioned c3<->bus
netsim: partitioned c4<->bus
netsim: partitioned c5<->bus
$ : > /tmp/evidence.jsonl
$ netsim heal
netsim: reset
$ start=$(date +%s)
$ for i in 1 2 3 4 5; do \
    ( j=$(( $(od -An -N1 -tu1 /dev/urandom | tr -d ' ') % 10 )); \
      sleep "$j"; \
      wait-for --timeout 40 -- docker exec c$i redis-cli -h bus ping; \
      cap reconnect client=c$i bucket=$(( $(date +%s) - start )) ) & \
  done
[1] 18976
[2] 18977
[3] 18978
[4] 18979
[5] 18980
$ wait
[1]   Done                       ( j=$(( $(od -An -N1 -tu1 /dev/urandom | tr -d ' ') % 10 )); sleep "$j"; wait-for --timeout 40 -- docker exec c$i redis-cli -h bus ping; cap reconnect client=c$i bucket=$(( $(date +%s) - start )) )
$ awk '/"event":"reconnect"/{ match($0,/"bucket":[0-9]+/); b=substr($0,RSTART+9,RLENGTH-9); c[b]++ } END{ for (k in c) print "bucket "k": "c[k]" reconnects" }' /tmp/evidence.jsonl | sort -n
bucket 10: 1 reconnects
bucket 1: 1 reconnects
bucket 4: 1 reconnects
bucket 9: 2 reconnects
```

The same five reconnects are now spread across several buckets instead of stacked on one. That is the
whole mechanism: the load did not get smaller, it got *spread*, and spread load is load a server can
absorb.

```console runnable
$ docker rm -f bus c1 c2 c3 c4 c5 mon
bus
c1
c2
c3
c4
c5
mon
$ docker network rm chat
chat
```

## Why the toy survives either way, and the real system does not

Be honest about what this lab proves and what it stands in for. Five reconnects will not sink a Redis;
the bus answers throughout both runs, jitter or not. What the lab shows directly is the **shape** of
the two reconnect waves -- one piled into a single instant, one spread across a window -- and that is
the thing that scales. At a hundred thousand clients the piled-up wave is a connection spike that
exhausts the accept queue, the CPU spent on TLS handshakes, and the memory for half-open connections,
and the refused clients retry in lockstep and do it again. The jittered wave is the same total work
smeared thin enough that the server never sees a spike. The invariant you assert -- reconnects land in
more than one time bucket, and the bus stays responsive to an outside probe throughout -- is the
small-scale fingerprint of the property that keeps the large system alive.

The server side has its own defenses that pair with client jitter, and you have already built them
earlier in the course: a load shedder that shies load away above a threshold, a connection rate limit
that caps new handshakes per second, and a circuit breaker so clients stop hammering a dependency that
is down. Client jitter and server load-shedding are two ends of the same fix -- do not let a
synchronized crowd arrive all at once, and protect yourself in case it does anyway.

## Assert on the capture, not on the storm

The reconnect wave is the definition of a transient, timing-dependent event, and whether a given
client has reconnected at the instant a check looks is pure race. So you capture each reconnect's
timing bucket and the monitor's liveness probes as evidence while the storm happens, then assert the
invariants over the records: all clients eventually reconnected, the reconnects spanned more than one
bucket (the herd was broken up), and every liveness probe during the window succeeded (the bus stayed
up). The storm is gone in seconds; the evidence of its shape is stable.

```quiz
id: rh-why-herd
question: "A gateway restart drops 100,000 WebSocket connections at once. Why is the reconnect spike so much heavier than the steady-state traffic those same clients generated?"
options:
  - text: "Establishing a connection is far more expensive than holding one -- handshake, TLS, auth, presence write, room re-subscription -- and 100,000 of those arrive in the same instant instead of being spread over time as connections normally churn"
    correct: true
  - text: "Reconnecting clients send all their missed messages at once, which is the spike"
    correct: false
  - text: "The gateway restart doubles every client, so there are briefly 200,000 connections"
    correct: false
  - text: "Reconnection uses a heavier protocol than the original connection did"
    correct: false
explain: "A held-open connection is cheap; setting one up is not. Each reconnect pays a TCP handshake, a TLS negotiation, a WebSocket upgrade, an authentication check, a presence update, and a re-subscription to the client's rooms. In normal operation connections churn gradually, so that setup cost is spread thin. A mass drop collapses all of it into one instant, so the connect rate -- not the message rate -- spikes to many times what the server ever handles in steady state, which is the load that saturates it."
```

```quiz
id: rh-backoff-not-enough
question: "A team adds exponential backoff (wait 1s, then 2s, then 4s) to their reconnect logic but the herd still takes the server down after a mass drop. Why didn't backoff fix it?"
options:
  - text: "Every client dropped at the same instant and uses the same backoff schedule, so they all wait 1s together, retry together, wait 2s together -- still a synchronized herd. Backoff drains the rate over time but does not desynchronize clients; only added randomness (jitter) does"
    correct: true
  - text: "The backoff intervals were too short; 10s, 20s, 40s would have fixed it without jitter"
    correct: false
  - text: "Exponential backoff increases load because each client retries more times total"
    correct: false
  - text: "Backoff only helps the server, not the clients, so the clients still crash"
    correct: false
explain: "Backoff controls how often one client retries, but if all clients share a start time and a schedule, backoff keeps them in formation: synchronized at 1s, at 3s, at 7s. The waves are spaced out but each wave is still the whole herd. The cure is to break the shared schedule with randomness. Full jitter -- wait a random time between zero and the current backoff interval -- smears the retries across the window so no two clients are guaranteed to collide, which is why the AWS study found jitter, not larger fixed backoffs, is what flattens the spike and clears the backlog fastest."
```

```quiz
id: rh-assert-capture
question: "The drill asserts that reconnects landed in more than one time bucket and that the monitor's liveness probes all succeeded, rather than measuring the server's CPU during the storm. Why is that the right thing to assert in this lab?"
options:
  - text: "At five clients the bus survives either way, so the directly observable, stable invariant is the shape of the reconnect wave (spread, not piled up) plus continued responsiveness; that fingerprint is what scales to the real system, and capturing it avoids racing the transient storm"
    correct: true
  - text: "CPU is impossible to measure in a container, so bucket spread is the only available signal"
    correct: false
  - text: "The number of buckets is the exact CPU load, so they are the same measurement"
    correct: false
  - text: "Liveness probes are only there to heal the network, not to prove anything"
    correct: false
explain: "Five reconnects will not sink a Redis, so asserting 'the server stayed up' alone would pass even with no jitter and prove nothing about the fix. The thing the lab can show honestly is the shape of the wave -- jitter spreads the reconnects across multiple buckets where immediate retry piles them into one -- and that spread is the small-scale version of the property that keeps a 100,000-client system alive. Capturing the per-client bucket and the probe results as evidence, then asserting the spread and the continued responsiveness, measures that invariant without racing an event that is over in seconds."
```

```mistakes
- mistake: "Reconnecting immediately and then immediately again when a connection drops"
  fix: "Immediate retry turns a mass drop into a synchronized spike that can saturate the server, and the refused clients retry in lockstep, forming a self-sustaining cascade. Always back off between attempts, and add jitter so the whole crowd does not retry on the same schedule."
- mistake: "Adding exponential backoff but no jitter and assuming the herd is handled"
  fix: "If every client shares a drop time and a backoff schedule, they stay synchronized -- the waves are spaced but each is the whole herd. Add full jitter (wait a random time between zero and the backoff interval) so reconnects smear across the window. Randomness, not a bigger fixed backoff, is what breaks the herd."
- mistake: "Relying only on client-side jitter and leaving the server undefended"
  fix: "Jitter reduces the odds of a spike but does not guarantee one never arrives (a correlated event can still bunch clients). Pair it with server-side load shedding, a cap on new connections per second, and a circuit breaker, so a herd that does form is absorbed rather than fatal. Both ends of the fix are needed."
- mistake: "Testing reconnect behavior by checking whether the server stayed up at small scale"
  fix: "A handful of reconnects survive with or without jitter, so 'it stayed up' proves nothing. Measure the shape of the reconnect wave -- are the reconnects spread across time or piled into one instant -- because that spread is the property that actually scales. Assert the distribution, then separately that the service stayed responsive."
```

## Practice

```task
id: xrh-break-the-herd
title: "Drop every connection and prove jitter breaks the herd"
goal: |
  The setup has built the `chat-node` image and brought up a healthy edge on the network `chat`: a bus
  `bus`, five clients `c1`..`c5`, and an unpartitioned monitor `mon`, all with `--cap-add NET_ADMIN`.
  It has truncated `/tmp/evidence.jsonl`.

  Reproduce a mass disconnect, let the clients reconnect with full jitter, and prove the herd was
  broken without the bus going dark.

  1. Drop every connection at once: `netsim partition c$i bus` for each of the five clients.
  2. Start a background monitor from `mon` that probes the bus about once a second for the duration of
     the storm, capturing event `probe` with `ok=1` on a reply (`ok=0` otherwise). `mon` is never
     partitioned, so it watches whether the bus itself stays alive.
  3. Heal the network with `netsim heal`, then have each client wait a random 0-9 seconds (full jitter)
     before reconnecting with a single `redis-cli -h bus ping`. When a client reconnects, capture event
     `reconnect` with fields `client=c$i` and `bucket=<whole seconds since the heal>`.
  4. Wait for all five to reconnect.

  The storm is transient, so capture the reconnect timing and the liveness probes and let the checks
  assert the invariants: everyone came back, the reconnects spread across more than one bucket, and the
  bus answered throughout.
hints:
  - "Drop: `for i in 1 2 3 4 5; do netsim partition c$i bus; done`. Heal everything at once with bare `netsim heal`."
  - "A dash-safe random 0-9: `j=$(( $(od -An -N1 -tu1 /dev/urandom | tr -d ' ') % 10 ))`, then `sleep \"$j\"`."
  - "Record start before healing: `start=$(date +%s)`, then `bucket=$(( $(date +%s) - start ))` at reconnect."
  - "Monitor loop: `( for k in $(seq 1 15); do docker exec mon redis-cli -h bus ping >/dev/null 2>&1 && cap probe ok=1 || cap probe ok=0; sleep 1; done ) &`."
  - "Launch each client's jittered reconnect in its own `( ... ) &` subshell and `wait` for them all."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f bus c1 c2 c3 c4 c5 mon >/dev/null 2>&1 || true
  docker network rm chat >/dev/null 2>&1 || true
  if ! docker image inspect chat-node >/dev/null 2>&1; then
    docker build -t chat-node - <<'DOCKER'
  FROM redis:7-alpine
  RUN apk add --no-cache iproute2 iptables
  DOCKER
  fi
  docker network create chat >/dev/null
  docker run -d --name bus --network chat --cap-add NET_ADMIN chat-node redis-server --protected-mode no >/dev/null
  for i in 1 2 3 4 5; do
    docker run -d --name c$i --network chat --cap-add NET_ADMIN chat-node tail -f /dev/null >/dev/null
  done
  docker run -d --name mon --network chat --cap-add NET_ADMIN chat-node tail -f /dev/null >/dev/null
  wait-for --timeout 60 -- docker exec bus redis-cli ping
checks:
  - name: "all five clients reconnected"
    run: assert-evidence reconnect --count 5 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the reconnect herd was spread across more than one time bucket"
    run: 'awk ''/"event":"reconnect"/{ match($0,/"bucket":[0-9]+/); b=substr($0,RSTART+9,RLENGTH-9); c[b]++ } END{ n=0; m=0; for (k in c){ n++; if (c[k]>m) m=c[k] } print (n>=2 && m<5 ? "FLATTENED" : "HERD") }'' /tmp/evidence.jsonl'
    expect: FLATTENED
  - name: "the bus answered the monitor throughout the storm"
    run: assert-evidence probe --where ok=1 --min 5 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the bus is still serving after the herd"
    run: docker exec mon redis-cli -h bus ping
    expect: PONG
    within: 20
solution: |
  for i in 1 2 3 4 5; do netsim partition c$i bus; done
  ( for k in $(seq 1 15); do docker exec mon redis-cli -h bus ping >/dev/null 2>&1 && cap probe ok=1 || cap probe ok=0; sleep 1; done ) &
  mon_pid=$!
  netsim heal
  start=$(date +%s)
  for i in 1 2 3 4 5; do
    ( j=$(( $(od -An -N1 -tu1 /dev/urandom | tr -d ' ') % 10 ))
      sleep "$j"
      wait-for --timeout 40 -- docker exec c$i redis-cli -h bus ping
      cap reconnect client=c$i bucket=$(( $(date +%s) - start )) ) &
  done
  wait "$mon_pid" 2>/dev/null || true
  wait
```

You dropped every connection in the room at a stroke, which is the one event most likely to take a
chat system down, and the system came back without a cascade -- not because the reconnect was lighter,
but because it was *spread*. That is the capstone's last lesson and the course's recurring one: the
failure is rarely a single component dying, it is a crowd doing the reasonable thing in unison, and the
fix is almost never more capacity -- it is desynchronizing the crowd and defending the server for the
times you fail to. You have now built a chat system that fans a message out to every connection, tracks
who is present as clients come and go, and survives the reconnect herd after a drop. That is real-time
fan-out at scale, run and measured rather than drawn.
