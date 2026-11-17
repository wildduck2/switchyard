---
id: a-missing-timeout-hangs
title: "A missing timeout hangs"
summary: "The default timeout on a network call is not five seconds and it is not thirty seconds -- it is forever, or close enough that the difference does not matter. A blocking read on a socket waits as long as the other side makes it wait, and a dependency that has gone silent makes it wait without end. This lesson reproduces that hang with netsim: a call with no timeout against a stalled dependency that never returns, held open indefinitely. Then it shows the real damage, which is not the one slow request but the resource it pins -- a thread, a connection, a slot in a bounded pool -- and how a handful of those pins a whole service even for the requests that never touched the broken dependency."
minutes: 30
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Explain why a network call with no timeout can block effectively forever, and why TCP does not rescue you"
  - "Reproduce a no-timeout call hanging on a stalled dependency with netsim, and bound the observation without bounding the call"
  - "Contrast the unbounded hang with a bounded call that returns a prompt, handleable failure"
  - "Trace how one hung call pins a resource, and how a few of them exhaust a pool and sink requests that never touched the broken dependency"
  - "Capture the hang and the bounded failure as invariants and assert them, never the wall-clock seconds"
sources:
  - title: "Release It!, 2nd edition -- Stability Patterns: Timeouts"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
  - title: "Google SRE Book -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
resources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems"
    url: https://dataintensive.net/
    kind: book
    note: "Why a silent node and a slow node are indistinguishable -- the reason a wait has no natural end."
  - title: "Timeouts, retries, and backoff with jitter (AWS Builders' Library)"
    url: https://aws.amazon.com/builders-library/timeouts-retries-and-backoff-with-jitter/
    kind: article
---

Ask a colleague what the timeout is on a call that does not set one, and the honest answer unsettles
people the first time they hear it: there isn't one. Not a long one, not a sensible default buried in
the library -- there is no timeout at all, and the call will wait as long as the thing on the other
end makes it wait. On a single machine you never noticed, because a function call returns or the
process dies, and either way you stop waiting. Across a network that guarantee is gone. The far side
can accept your connection, read your request, and then simply stop -- deadlocked, swapping, blocked
on its own stalled dependency -- and your call, sitting in a blocking read on the socket, waits for a
reply that is not coming.

The reason this is *forever* and not merely *a while* is worth being precise about, because people
assume TCP will notice and tear the connection down. It will not, or not for a long time. A TCP
connection with no traffic on it is indistinguishable from a healthy, idle one. There is no heartbeat
unless you asked for one: TCP keepalive is off by default, and where it is on it typically waits two
hours before the first probe. So a socket whose peer has gone silent can stay ESTABLISHED, from your
kernel's point of view, for hours -- and your `read()` on it blocks that whole time. The dependency
did not refuse you (that would be a prompt `RST` and a fast error). It did not crash the connection.
It went *quiet*, which is the one failure mode the previous parts taught you that you cannot tell
apart from slowness. A no-timeout call stakes everything on a question with no answer and then waits
for the answer.

```mermaid
sequenceDiagram
  participant C as Caller (no timeout)
  participant D as Dependency
  C->>D: request
  Note over D: accepts, then stalls<br/>(deadlock / overload / gone silent)
  Note over C: read() blocks...
  Note over C: still blocked...
  Note over C: TCP keepalive off -> hours, or never
  Note over C: the thread/connection is pinned the whole time
```

## Reproduce the hang

Stand up a dependency and a caller on a network of their own. Both get `--cap-add NET_ADMIN` and the
`netshoot` image, which carries `tc` and `iptables`, because this lesson's sandbox adds `netsim` and
we are going to cut the link between them.

```console runnable
$ docker network create tnet
42bf9d3af7ebdf58b40708fda80f48ab2df3ba1b3df156b77212c48d00b8822b
$ docker run -d --name dep --network tnet --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo "dep alive" > index.html && python3 -m http.server 80'
a5c16978455cc5b104d4207a6d28af9527857cf952a514cb9de4be0f8edee4e4
$ docker run -d --name app --network tnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
6e34ef3ea49506ecc2b093166a9d50ca291ead0b8f91eaf8dec96aaedc5169c9
```

Do not sleep and hope the server is up; **wait for readiness** with a bounded poll that gives up
loudly rather than hanging:

```console runnable
$ wait-for --timeout 30 -- docker exec app curl -fsS http://dep/
```

With the link intact, a call returns at once, the way every call does until the day it doesn't:

```console runnable
$ docker exec app curl -fsS http://dep/
dep alive
```

Now make the dependency go silent. `netsim partition` drops every packet in both directions between
the two containers, so from `app` the dependency is no longer refusing connections -- it is simply not
there, and not there in the specific way that produces no error, only silence:

```console runnable
$ netsim partition app dep
netsim: partitioned app<->dep
```

Here is the call with no timeout. It will not return, so we cannot run it and wait -- that is the
whole point. Instead we put a *bound on our observation*, not on the call: `timeout 5` kills the probe
after five seconds and leaves exit code `124` behind, which is the shell telling us the command was
still running when the clock ran out. A call that was going to return would have returned in
milliseconds; this one is killed mid-wait.

```console runnable
$ timeout 5 docker exec app curl -s -o /dev/null http://dep/ ; echo "exit=$?"
exit=124
```

`exit=124`. Read that carefully: the five seconds is ours, not curl's. curl was given no `--max-time`
and had no intention of stopping; it would have sat in that connect-and-read for the kernel's full
retry budget -- a couple of minutes here, and genuinely unbounded against a peer that accepts the
connection and then stalls rather than disappears. We killed it to get our prompt back. In a real
service nobody kills it, and it waits.

## The same call with a bound returns

Now the identical call, still against the silent dependency, with one difference -- a `--max-time`:

```console runnable
$ docker exec app curl -s -o /dev/null --max-time 2 http://dep/ ; echo "exit=$?"
exit=28
```

`exit=28`, in two seconds. Exit 28 is curl's code for "the timeout fired." The dependency is just as
broken as it was a moment ago; nothing about the network changed. What changed is that this call gave
up on its own schedule instead of the dependency's, and handed control back with a failure you can
*do something about* -- return an error to the caller, serve a cached value, try a different replica.
A hang gives you none of those, because a hang never hands control back at all. This is the entire
argument for a timeout on every single call, and it has nothing to do with picking a good value yet
(that is the next lesson): even a crudely chosen bound is infinitely better than no bound, because it
converts an unbounded wait into a bounded, named event.

## Why one hang is a thousand hangs

If the cost of a missing timeout were one slow request, it would barely be worth a lesson. The cost
is not one request. Every call in flight holds something while it waits -- an OS thread, a worker
goroutine, a connection borrowed from a pool that has a fixed size. A hung call holds that resource
for as long as it hangs, which we just established is approximately forever. One hung call pins one
resource. That is survivable. But requests keep arriving, and each one that touches the stalled
dependency grabs another thread, another connection, and never gives it back.

```mermaid
flowchart TB
  R[Requests keep arriving] --> P{Worker pool<br/>size N}
  P -->|each hits silent dep| H[Worker blocks forever]
  H --> P2["Pool drains:<br/>N blocked workers, 0 free"]
  P2 --> X["New request -- any request --<br/>waits for a free worker"]
  X --> DOWN["Whole service unresponsive,<br/>including paths that never<br/>touched the broken dependency"]
```

Watch the pool drain. Fire several no-timeout calls into the silent dependency at once and leave them
running in the background; they are the blocked workers. Bounding our *observation* again with
`timeout`, count how many are still stuck after a few seconds:

```console runnable
$ for i in 1 2 3 4 5; do timeout 8 docker exec app curl -s -o /dev/null http://dep/ & done
[1] 72432
[2] 72433
[3] 72434
[4] 72435
[5] 72436
$ sleep 3
$ jobs -r | wc -l
0
[1]   Exit 124                   timeout 8 docker exec app curl -s -o /dev/null http://dep/
[2]   Exit 124                   timeout 8 docker exec app curl -s -o /dev/null http://dep/
[3]   Exit 124                   timeout 8 docker exec app curl -s -o /dev/null http://dep/
[4]-  Exit 124                   timeout 8 docker exec app curl -s -o /dev/null http://dep/
[5]+  Exit 124                   timeout 8 docker exec app curl -s -o /dev/null http://dep/
```

All five are still running -- five workers pinned by one broken dependency, and they would stay
pinned until something killed them. Now imagine the pool had exactly five workers. The sixth request
that arrives -- a health check, a login, a page that does not even call `dep` -- finds no free worker
and queues behind the five that will never finish. The broken dependency has stopped being a
`dep`-shaped problem and become an everything-shaped problem. This is the mechanism behind a huge
fraction of real outages: a single slow downstream, no timeout, pool exhaustion, and a service that is
"down" while every one of its own processes is perfectly healthy and simply *waiting*. Release It!
calls the missing timeout the first and most important of the stability patterns for exactly this
reason, and the circuit breaker and bulkhead modules later in this part are both built on top of the
assumption that you have already bounded the wait.

Clean up the background jobs and heal the link:

```console runnable
$ docker exec app pkill -f curl 2>/dev/null ; netsim heal app dep
netsim: healed app<->dep
$ docker exec app curl -fsS http://dep/
dep alive
```

## Assert the invariant, not the seconds

Everything above came with a stopwatch, and not one of the times is safe to grade on, because they
move with the machine and the kernel's retry settings. What is safe is the relationship the setup
guarantees: against a partitioned dependency, a call with no timeout is *still running* when a bounded
observer gives up (it hung), and the same call with a `--max-time` is *finished* well before then (it
returned a failure). Those hold on any hardware. So capture each verdict, guarded by the real exit
code, and assert the two invariants over the capture rather than racing a live stopwatch.

```console runnable
$ netsim partition app dep
netsim: partitioned app<->dep
$ timeout 5 docker exec app curl -s -o /dev/null http://dep/ ; [ "$?" -eq 124 ] && cap hang result=no_timeout_hung || cap hang result=no_timeout_returned
$ docker exec app curl -s -o /dev/null --max-time 2 http://dep/ ; [ "$?" -ne 0 ] && cap hang result=bounded_returned || cap hang result=bounded_succeeded
$ netsim heal app dep
netsim: healed app<->dep
```

```console runnable
$ assert-evidence hang --where result=no_timeout_hung
assert-evidence ok: event=hang where=result=no_timeout_hung matches=1
$ assert-evidence hang --where result=bounded_returned
assert-evidence ok: event=hang where=result=bounded_returned matches=1
```

The first assertion is the hang made into a fact; the second is the bound turning that same hang into
a failure you could have handled. Neither mentions a second, so both pass on any box while still
proving the point. Tear it down:

```console runnable
$ docker rm -f dep app
dep
app
$ docker network rm tnet
tnet
```

```quiz
id: mt-forever
question: "A service calls a dependency over TCP with no application-level timeout. The dependency accepts the connection, then stops responding (it is deadlocked, not crashed). How long does the caller's blocking read wait?"
options:
  - text: "Effectively forever -- an idle ESTABLISHED connection looks healthy, and TCP keepalive is off by default (and waits ~2 hours where on), so the read blocks until something external intervenes"
    correct: true
  - text: "A few seconds, because the OS imposes a default socket read timeout"
    correct: false
  - text: "Until the next TCP retransmit times out, about 200 ms"
    correct: false
  - text: "It returns immediately with a connection-reset error, because the peer is not replying"
    correct: false
explain: "A reset (RST) is what you get from a peer that refuses or crashes the connection, and that is the easy case -- a prompt error. The hard case is a peer that accepts and then goes silent: the connection stays ESTABLISHED, carries no traffic, and is indistinguishable from an idle healthy one. Nothing in the stack notices, because TCP keepalive is off unless you enabled it and probes only after a long idle period. The read blocks for the kernel's full retry budget at best, and against an accepted-then-stalled peer, with no bound of your own, it waits without end."
```

```quiz
id: mt-bound-observation
question: "To demonstrate the hang, the lesson runs the no-timeout call under `timeout 5` and checks for exit code 124. What is that actually measuring?"
options:
  - text: "That the call was still running after 5 seconds -- the bound is on the observation, not the call; 124 means the shell killed a command that had no intention of stopping"
    correct: true
  - text: "That the call itself was configured with a 5-second timeout and fired it"
    correct: false
  - text: "That the dependency replied in exactly 5 seconds"
    correct: false
  - text: "That curl retried 124 times before giving up"
    correct: false
explain: "The call was given no `--max-time`, so it would have blocked far longer than 5 seconds. `timeout 5` is the observer's patience, not the caller's: it kills the probe and leaves exit code 124 (the GNU `timeout` signal-killed code) to say the command was still alive at the deadline. A call that was going to succeed would have returned in milliseconds with exit 0. So 124 is a proxy for 'this hung,' captured without having to actually wait forever."
```

```quiz
id: mt-pool
question: "Why does a single stalled dependency with no timeout take down requests that never call that dependency at all?"
options:
  - text: "Each hung call pins a worker/connection from a bounded pool and never releases it; once the pool drains, every new request -- even unrelated ones -- waits for a free worker that never comes"
    correct: true
  - text: "The stalled dependency corrupts shared memory that the other requests read"
    correct: false
  - text: "The operating system reassigns the unrelated requests to the broken dependency"
    correct: false
  - text: "It does not; only requests to the broken dependency are affected"
    correct: false
explain: "Concurrency is finite: threads, goroutines, and especially connection-pool slots are bounded. A hung call holds its slot for as long as it hangs, which with no timeout is forever, so a steady trickle of requests to the broken dependency drains the pool. After that the resource that is exhausted is generic -- a worker -- so the next request to arrive queues behind the blocked ones regardless of what it wanted to do. The failure stops being shaped like the broken dependency and becomes a total outage, which is why bounding every call is the precondition for every other resilience pattern in this part."
```

## Practice

```task
id: mt-hang-vs-bound
title: "Make a call hang, then bound it"
goal: |
  The setup has built a bridge network `tnet`, a healthy HTTP dependency `dep` on port 80, and a
  caller `app`, both launched with `--cap-add NET_ADMIN` and reachable right now.

  Reproduce the hang and its cure, and capture each as a verdict in `/tmp/evidence.jsonl` with `cap`,
  guarded by the probe's real exit status.

  1. Make the dependency go silent: `netsim partition app dep`.
  2. No timeout: probe `http://dep/` from `app` with `curl` and no `--max-time`, under an observation
     bound of `timeout 5`. If it is still running at 5 seconds (exit 124), it hung:
     `cap hang result=no_timeout_hung`; otherwise `cap hang result=no_timeout_returned`.
  3. Bounded: probe `http://dep/` again with `curl --max-time 2`. It will fail within the budget; on
     any non-zero exit `cap hang result=bounded_returned`; on success `cap hang result=bounded_succeeded`.
  4. Heal the link: `netsim heal app dep`.

  Whether a given call has returned at the instant a check looks is timing-dependent, so capture the
  verdict as it happens rather than letting a check race the live network.
hints:
  - "`netsim partition app dep` drops traffic both ways, so the dependency goes silent rather than refusing -- exactly the case that hangs."
  - "`timeout 5 docker exec app curl -s -o /dev/null http://dep/ ; [ \"$?\" -eq 124 ] && cap hang result=no_timeout_hung || cap hang result=no_timeout_returned` bounds the observation, not the call."
  - "A bounded call fails with a non-zero exit (curl uses 28 for a timeout): `docker exec app curl -s -o /dev/null --max-time 2 http://dep/ ; [ \"$?\" -ne 0 ] && cap hang result=bounded_returned || cap hang result=bounded_succeeded`."
  - "Heal with `netsim heal app dep` so the final check can reach the dependency again."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f dep app >/dev/null 2>&1 || true
  docker network rm tnet >/dev/null 2>&1 || true
  docker network create tnet >/dev/null
  docker run -d --name dep --network tnet --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo "dep alive" > index.html && python3 -m http.server 80' >/dev/null
  docker run -d --name app --network tnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  wait-for --timeout 30 -- docker exec app curl -fsS http://dep/
checks:
  - name: "The no-timeout call hung against the silent dependency"
    run: assert-evidence hang --where result=no_timeout_hung >/dev/null && echo OK
    expect: "OK"
  - name: "The bounded call returned a failure instead of hanging"
    run: assert-evidence hang --where result=bounded_returned >/dev/null && echo OK
    expect: "OK"
  - name: "The dependency is reachable again after healing"
    run: docker exec app curl -fsS http://dep/
    expect: dep alive
    within: 15
solution: |
  netsim partition app dep
  timeout 5 docker exec app curl -s -o /dev/null http://dep/ ; [ "$?" -eq 124 ] && cap hang result=no_timeout_hung || cap hang result=no_timeout_returned
  docker exec app curl -s -o /dev/null --max-time 2 http://dep/ ; [ "$?" -ne 0 ] && cap hang result=bounded_returned || cap hang result=bounded_succeeded
  docker exec app pkill -f curl 2>/dev/null || true
  netsim heal app dep
```

A missing timeout is not a small oversight to tidy up later; it is the one defect that lets a single
silent dependency pin your whole service while every process in it is healthy and waiting. The fix is
unglamorous -- put a bound on every call that can block -- and the rest of this part is what you build
once that bound exists. The next lesson is about the number itself: not whether to set a timeout, but
how to choose one that catches the hang without turning every slow-but-fine response into a failure.
</content>
</invoke>
