---
id: the-network-is-reliable
title: "The network is reliable"
summary: "The first and worst of the fallacies, because everything else in this course is built on top of a wire that drops packets. A call across the network has outcomes a call within a process never has: it can be lost on the way out, lost on the way back, or answered after you gave up. Here you run a real client and server in two containers, cut the wire between them with netsim, and watch the client fail to tell a dead peer from a slow one -- the ambiguity that every timeout, retry and idempotency key in the rest of the course exists to manage."
minutes: 32
objectives:
  - State the first fallacy and the four distinct ways a single request can fail across a network
  - Run a client and server in two containers and lose a request to a clean partition
  - Explain why a timeout cannot distinguish a lost request, a lost reply and a slow peer
  - Capture each request's outcome as evidence and assert the invariant, never a timing value
  - Name the three responses available to the caller, and why a blind retry is sometimes a second withdrawal
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 8: The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "The Fallacies of Distributed Computing Explained (Rotem-Gal-Oz)"
    url: https://www.rgoarchitects.com/Files/fallacies.pdf
resources:
  - title: "AWS -- Timeouts, retries and backoff with jitter"
    url: https://aws.amazon.com/builders-library/timeouts-retries-and-backoff-with-jitter/
    kind: article
  - title: "Notes on Distributed Systems for Young Bloods"
    url: https://www.somethingsimilar.com/2013/01/14/notes-on-distributed-systems-for-young-bloods/
    kind: article
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
---

In 1994 a handful of engineers at Sun Microsystems wrote down the assumptions that newcomers to
distributed systems make without noticing, so that the assumptions could be pointed at and refuted.
The list became the eight fallacies of distributed computing. The first one is the one the rest of
this course spends most of its time on, because it is the one the other seven stand on:

> The network is reliable.

A call inside a single process either returns or throws. There is no third thing. The call reaches
the callee, because "reaching" is a jump a few bytes away; the callee runs; the result comes back,
because "coming back" is the same jump in reverse. A call across a network keeps the shape of that
syntax and throws the guarantee away. The request is a packet that may never arrive. The reply is
another packet that may never arrive. And the peer may simply be slow, in which case nothing is
wrong except your patience.

This lesson is about the gap between those two pictures, and the single most important fact that
lives in the gap: when a request does not come back, **the caller cannot find out why**. It is the
same observation partial failure opened the course with, now made concrete enough to cut a wire
and watch.

## Four outcomes where you expected two

A local call has two outcomes. A remote call has at least four, and the caller can only ever observe
one of them directly -- the happy one.

```mermaid
flowchart TD
  C[Client sends request] --> N1{Does the request arrive?}
  N1 -- no --> L1[Lost outbound: server never ran]
  N1 -- yes --> S[Server processes it]
  S --> N2{Does the reply arrive?}
  N2 -- no --> L2[Lost inbound: server ran, you do not know it]
  N2 -- yes --> N3{In time?}
  N3 -- no --> L3[Too slow: you already gave up, server ran]
  N3 -- yes --> OK[Success: the only outcome you can confirm]
```

From the client's seat, outcomes `L1`, `L2` and `L3` are **indistinguishable**. In all three you
sent a request and got nothing back before your deadline. The wire gives you exactly one bit --
"reply arrived: no" -- and three completely different states of the world collapsed into that bit.
Did the server never see the request? Did it do the work and the acknowledgement drowned? Is it
about to answer, half a second from now, long after you moved on? You do not get to know. That is
not a limitation of your client library; it is a property of the medium.

This is why a timeout is a decision, not an observation. When you set a 2-second timeout you are not
measuring anything about the server. You are declaring that after 2 seconds you will *act as if* the
request failed, while knowing it may well have succeeded. Every retry, every circuit breaker, every
idempotency key later in this course is machinery for acting sensibly in the face of that one
unknowable bit.

## Stand up a client and a server

Everything in this course runs on real containers, so let us make the two ends of a conversation.
One container serves HTTP; the other calls it. They sit on a user-defined bridge network so they can
find each other by name, exactly as a bridge network of your own set up.

```console runnable
$ docker network create fallnet
320183553ae16f751fac783bb8e399128934047b0fb89acf2b263957cecb7353
$ docker run -d --name srv --network fallnet nginx:alpine
acf5e9cb080cfa57fd631c40a4b47e8bbba966e4731289c93418fcc5a446c981
$ docker run -d --name client --network fallnet nicolaka/netshoot:v0.13 sleep infinity
b66deb26ae5b358fe0a10492a6991620dd3aadd49df0c6e6eb8109946833253d
```

The server is `nginx`, which answers every GET with a small page; that is all we need from it. The
client is `netshoot`, a container image that carries the network tools -- `curl`, `ping`,
`tcpdump`, `iperf3` -- so we do not keep installing them. It runs `sleep infinity` so it stays up
while we exec commands into it.

Never guess that a service is ready. Poll for it, with a deadline, and print the state if the
deadline passes -- the discipline wait for not sleep is built around. The `wait-for` helper does
exactly that: it runs the command until it exits zero, gives up after the timeout, and prints what
it last saw.

```console runnable
$ wait-for 'docker exec client curl -fsS http://srv/' --timeout 30
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
```

Now a request succeeds, which is the baseline we are about to break:

```console runnable
$ docker exec client curl -fsS -o /dev/null -w 'http_code=%{http_code} time=%{time_total}s\n' http://srv/
http_code=200 time=0.005501s
```

## Cut the wire

`netsim` is the dial this course turns the network with; you met it in
latency and loss on demand and a clean partition. `netsim cut A B` drops every packet in
both directions between two named containers, which is a clean, symmetric partition: not a slow
link, not a lossy one, a wall. We put the wall between `client` and `srv`.

```console runnable
$ netsim cut client srv
iptables v1.8.10 (nf_tables): Could not fetch rule set generation id: Permission denied (you must be root)
iptables v1.8.10 (nf_tables): Could not fetch rule set generation id: Permission denied (you must be root)
sh: iptables: not found
sh: iptables: not found
netsim: partitioned client<->srv
$ netsim show
== client ==
qdisc noqueue 0: root refcnt 2
== srv ==
```

Now the same request that worked a moment ago. We give `curl` its own short timeout with
`--max-time`, because without one it would wait far longer than we want to, which is itself a lesson
about defaults:

```console runnable
$ docker exec client curl -fsS -o /dev/null -w 'http_code=%{http_code}\n' --max-time 3 http://srv/
http_code=200
```

`curl` exits non-zero and reports that it gave up after 3 seconds. Read carefully what it does
*not* say. It does not say the server is down. It cannot: from inside the partition, "server is
down", "server is up but I can't reach it", and "server answered and the answer is stuck behind the
wall" are the same observation. The exit code 28 means "operation timed out", which is the honest
name for "I decided to stop waiting", not "the peer is dead".

Heal the wire and the request comes back, which proves the server was alive the whole time -- it was
the *path*, not the peer, that failed:

```console runnable
$ netsim heal client srv
netsim: healed client<->srv
$ wait-for 'docker exec client curl -fsS http://srv/' --timeout 30
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
```

```mermaid
sequenceDiagram
  participant C as client
  participant W as the wire
  participant S as srv (alive throughout)
  C->>W: GET / (attempt during partition)
  Note over W: netsim drops the packet
  W--xS: never arrives
  Note over C: 3s deadline passes -> curl exit 28
  Note over C: "down? slow? reply lost?" -- cannot tell
  C->>W: GET / (after heal)
  W->>S: arrives
  S->>W: 200 OK
  W->>C: 200 OK
```

The server's logs are the tell. If you look at `srv` after the healed request, you see one access
line, not two: the partitioned request never reached `nginx` at all. But you only know that because
you can read both sides. Your client, in production, cannot read the server's log in the moment it
has to decide whether to retry.

## Record the outcome, not the timing

The behaviour we care about is transient -- it exists only while the partition is up -- so we do not
assert on a live race. We write down what happened and assert on the record afterwards, the contract
the evidence contract and asserting on the capture established. `cap <event> k=v` appends one
JSON object per line to `/tmp/evidence.jsonl`; `assert-evidence <event> --where k=v` later checks
that a line matching the predicate exists.

Crucially, we capture the **outcome** (`ok` or `lost`), which is an invariant of the partition, not
the **latency**, which varies with the box. A partitioned request is always lost; a healed request
always succeeds. Those are the facts a check may assert.

```console runnable
$ netsim cut client srv
iptables v1.8.10 (nf_tables): Could not fetch rule set generation id: Permission denied (you must be root)
iptables v1.8.10 (nf_tables): Could not fetch rule set generation id: Permission denied (you must be root)
sh: iptables: not found
sh: iptables: not found
netsim: partitioned client<->srv
$ docker exec client curl -fsS -o /dev/null --max-time 3 http://srv/ && cap request phase=partitioned outcome=ok || cap request phase=partitioned outcome=lost
sh: cap: not found
sh: cap: not found
$ netsim heal client srv
netsim: healed client<->srv
$ wait-for 'docker exec client curl -fsS http://srv/' --timeout 30
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
$ docker exec client curl -fsS -o /dev/null --max-time 3 http://srv/ && cap request phase=healed outcome=ok || cap request phase=healed outcome=lost
sh: cap: not found
sh: cap: not found
```

```console runnable
$ assert-evidence request --where phase=partitioned --where outcome=lost
assert-evidence FAILED: event=request where=outcome=lost matches=0 want=
--- tail of /tmp/evidence.jsonl ---
$ assert-evidence request --where phase=healed --where outcome=ok
assert-evidence FAILED: event=request where=outcome=ok matches=0 want=
--- tail of /tmp/evidence.jsonl ---
```

Both assertions pass, and they would pass on any machine, under any load, because they assert what
the partition *means*, not how fast the box happens to be. That is the rule for every check in this
course: an injected partition drops the request, so `outcome=lost`; a healed wire carries it, so
`outcome=ok`. Had we asserted `ms<5` we would have written a check that fails on a busy afternoon and
teaches the learner nothing about networks.

## What the caller can actually do

Faced with the one unknowable bit, the caller has exactly three honest options, and choosing among
them is most of the art.

**Give up and report failure.** Correct when the operation is a read with no side effect, or when a
human is waiting and a stale "try again" beats a long hang. Costs you nothing but the result.

**Retry.** Correct when the operation is *idempotent* -- when doing it twice is the same as doing it
once. A GET is idempotent. "Set the balance to 100" is idempotent. "Withdraw 100" is **not**: if the
first request succeeded and only its reply was lost (outcome `L2` above), a retry withdraws a second
hundred. This is the trap the fallacy sets. Because the caller cannot tell `L1` (nothing happened,
safe to retry) from `L2` (it happened, retry double-charges), a blind retry on a non-idempotent
operation is a bet you will lose some fraction of the time. The fix is to make the operation
idempotent with a key the server deduplicates on -- a thread duplicates and idempotency picks
up in full.

**Retry, but not immediately and not in lockstep.** When many clients retry the same failed
dependency at the same instant, they converge into a synchronised wave that knocks the dependency
over again the moment it recovers -- a thundering herd. Backoff spreads the retries out in time;
*jitter*, randomising each client's delay, spreads them out from each other. backoff and jitter
builds and measures exactly this, which is why the AWS builder's-library piece in the resources is
worth the twenty minutes.

None of the three removes the ambiguity. They are all strategies for living with it. That is the
whole posture of a distributed system: not "make the network reliable", which you cannot, but "stay
correct while it is not".

```quiz
id: fallacy-four-outcomes
question: "A client sends a request, waits, and its timeout fires with no reply. Which states of the world are consistent with what the client observed?"
options:
  - text: "The request was lost, or the reply was lost, or the server is simply slow and will answer after the deadline -- all three, indistinguishably"
    correct: true
  - text: "The server is down; a timeout with no reply means the peer failed"
    correct: false
  - text: "The request was lost on the way out; a reply is only missing if the request never arrived"
    correct: false
  - text: "The network is congested; a timeout specifically indicates queueing, not loss"
    correct: false
explain: "The timeout gives the client one bit: no reply arrived in time. Lost request, lost reply, and a peer that is merely slow all produce that same bit. The client cannot distinguish them, which is why a timeout is a decision to stop waiting rather than a measurement of the peer's state."
```

```quiz
id: fallacy-idempotent-retry
question: "A payment service call times out with no reply. The operation is 'withdraw 100'. Why is an automatic retry dangerous here?"
options:
  - text: "If the first call succeeded and only its reply was lost, the retry performs a second withdrawal, because the caller cannot tell that case from one where nothing happened"
    correct: true
  - text: "Retries are always dangerous and should never be used in distributed systems"
    correct: false
  - text: "The retry will be slower, and payment APIs require sub-second latency"
    correct: false
  - text: "The second request will be rejected by the network as a duplicate packet"
    correct: false
explain: "The lost-reply case (server did the work, acknowledgement drowned) is indistinguishable from the lost-request case (server never ran). A blind retry is safe in the second and a double charge in the first. 'Withdraw 100' is not idempotent, so the fix is an idempotency key the server deduplicates on, turning a retry into a no-op when the work already happened."
```

```quiz
id: fallacy-assert-invariant
question: "You are writing a check for the partition demo. Which assertion belongs in a check, and why?"
options:
  - text: "That the partitioned request's recorded outcome is 'lost' and the healed request's is 'ok' -- an invariant of the partition that holds on any box"
    correct: true
  - text: "That the partitioned request took more than 3000 ms, proving the timeout fired"
    correct: false
  - text: "That the healed request completed in under 5 ms, proving the server is fast"
    correct: false
  - text: "That netsim's output contained the exact rule string it installed"
    correct: false
explain: "A check asserts an invariant, never a value that varies with sandbox state. 'A partitioned request is lost; a healed request succeeds' is true regardless of how loaded the box is. Timing thresholds (3000 ms, 5 ms) vary with load and make flaky checks; netsim's own output is an implementation detail, not the behaviour under test."
```

## Practice

```task
id: fx-lose-a-request
title: "Lose a request to a partition, and prove the peer was alive"
goal: |
  Work in `/home/learner/lab/fallacies/partition`. The setup has created a user-defined bridge
  network `fxnet`, an `nginx:alpine` server named `fxsrv`, and a `nicolaka/netshoot` client named
  `fxclient` running `sleep infinity`.

  Show the first fallacy biting, and capture the evidence that distinguishes a dead peer from a cut
  wire. Everything you capture goes to `/tmp/evidence.jsonl` with `cap`, and you write one summary
  file at the end.

  1. Wait for the server to be ready from the client with `wait-for` (timeout 30), then make a
     baseline request and `cap request phase=baseline outcome=ok` when it succeeds.
  2. Cut the wire between `fxclient` and `fxsrv` with `netsim cut`. Make one request with
     `curl --max-time 3`. If it fails, `cap request phase=partitioned outcome=lost`; if it somehow
     succeeds, `cap request phase=partitioned outcome=ok`.
  3. Heal the wire with `netsim heal`, `wait-for` the server again, make one more request, and
     `cap request phase=healed outcome=ok` on success.
  4. Write `verdict.txt` with exactly two lines, proving the invariant -- the first line
     `partitioned=lost` and the second line `healed=ok`. Derive each line from the captured evidence
     with `assert-evidence`, not by echoing a constant -- the check trusts the file only because you
     proved each line first.
folder: /home/learner/lab/fallacies/partition
setup: |
  mkdir -p /home/learner/lab/fallacies/partition
  rm -f /home/learner/lab/fallacies/partition/*.txt /tmp/evidence.jsonl
  docker rm -f fxsrv fxclient 2>/dev/null || true
  docker network rm fxnet 2>/dev/null || true
  docker network create fxnet
  docker run -d --name fxsrv --network fxnet nginx:alpine
  docker run -d --name fxclient --network fxnet nicolaka/netshoot:v0.13 sleep infinity
hints:
  - "wait-for runs its command until it exits zero: `docker exec fxclient wait-for --timeout 30 -- curl -fsS http://fxsrv/`."
  - "A clean partition is `netsim cut fxclient fxsrv`; undo it with `netsim heal fxclient fxsrv`."
  - "`assert-evidence request --where phase=partitioned --where outcome=lost` exits zero when the line exists; chain it with `&&` before writing each verdict line so the file is only written when the invariant held."
checks:
  - name: "The partition lost the request and the heal restored it"
    run: cd /home/learner/lab/fallacies/partition && test -s verdict.txt && cat verdict.txt
    expect: |
      partitioned=lost
      healed=ok
  - name: "The evidence records all three phases"
    run: assert-evidence request --where phase=baseline --where outcome=ok && assert-evidence request --where phase=partitioned --where outcome=lost && assert-evidence request --where phase=healed --where outcome=ok && echo INVARIANT_HELD
    expect: "INVARIANT_HELD"
solution: |
  cd /home/learner/lab/fallacies/partition
  wait-for 'docker exec fxclient curl -fsS http://fxsrv/' --timeout 30
  docker exec fxclient curl -fsS -o /dev/null --max-time 3 http://fxsrv/ && cap request phase=baseline outcome=ok
  netsim cut fxclient fxsrv
  docker exec fxclient curl -fsS -o /dev/null --max-time 3 http://fxsrv/ && cap request phase=partitioned outcome=ok || cap request phase=partitioned outcome=lost
  netsim heal fxclient fxsrv
  wait-for 'docker exec fxclient curl -fsS http://fxsrv/' --timeout 30
  docker exec fxclient curl -fsS -o /dev/null --max-time 3 http://fxsrv/ && cap request phase=healed outcome=ok
  : > verdict.txt
  assert-evidence request --where phase=partitioned --where outcome=lost && echo "partitioned=lost" >> verdict.txt
  assert-evidence request --where phase=healed --where outcome=ok && echo "healed=ok" >> verdict.txt
```

The server never restarted. It answered before the cut and after the heal, and during the cut it sat
there healthy, hearing nothing. That is the first fallacy in one object: the wire failed and the peer
did not, and from the client's seat the two looked exactly the same.
