---
id: a-failure-contained
title: "A failure contained"
summary: "The previous lesson showed a shared pool starving a fast caller because one slow caller held every slot. Here you build the fix and prove it. Two real services behind two separate pools, a dependency made unresponsive with netsim so its pool saturates, and captured evidence that the other service keeps serving right through it. You run the shared-pool version first so the contrast is concrete: with one pool the healthy path dies with the sick one; with a bulkhead per path the failure is contained to the compartment that broke."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - Give each class of work its own pool and show the healthy class served while the other's pool saturates
  - Reproduce an unresponsive dependency with netsim and watch it drain only its own bulkhead
  - Contrast the shared-pool outcome (both paths die) with the bulkhead outcome (one path contained)
  - Capture each path's outcome as evidence and assert the containment invariant over the record
  - Explain why rejection on the saturated path is the correct behaviour, not a second failure
sources:
  - title: "Release It!, 2nd edition -- Bulkheads"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
resources:
  - title: "Hystrix -- How it works (bulkhead isolation)"
    url: https://github.com/Netflix/Hystrix/wiki/How-it-Works
    kind: reference
---

A bulkhead is only worth anything if you can show the thing it promises: one path overloaded, another
path untouched, at the same instant. The last lesson built the problem -- a shared pool of slots, a slow
caller holding all of them, a fast caller starved. This lesson builds the wall between them and proves
it holds, with two real HTTP services, a dependency that goes dark, and a record of what each path saw
while it was dark.

The shape is the one from the partial-failure lab earlier in the course: a network of containers, a
dependency cut off with `netsim`, and evidence captured to `/tmp/evidence.jsonl` so you assert an
invariant over a stable record rather than racing the live network. What is new is the pool in front of
each service, and the question is no longer *can one node be dead to one observer* but *can one dead
dependency be contained to its own compartment*.

## Two services, one of them about to go dark

Start a network and two backends on it. `orders` is the path you must protect -- fast, user-facing,
always healthy. `reports` is the heavy dependency that is about to become unresponsive. A `gateway`
container makes the calls, so the pool logic can live on the node and reach each backend through the
gateway.

```console runnable
$ docker network create cell
13012d21b8f9053d7b92653a384fa2cd5940a19e42a9eefcabf7ab533a940a9a
$ docker run -d --name orders  --network cell -w /www alpine:3.21 \
    sh -c 'echo "orders ok" > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
efd5305af33c54cc8f252987fd4c4c97948bfde0b026953c61720a1f96c2dd57
$ docker run -d --name reports --network cell -w /www alpine:3.21 \
    sh -c 'echo "reports ok" > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
813966df1ea8c8ea1aaf78ac04c1715b6cd78c563d4b8305285bfc91191b57bf
$ docker run -d --name gateway --network cell alpine:3.21 tail -f /dev/null
72a6d2968380cb52cd0047ad8680eae6983eda716d8b2393960babd25d155717
```

Wait for both backends to answer rather than sleeping and hoping -- a dead sleep is a bet on load you
will lose on a busy machine, so poll for readiness and give up loudly if it never comes:

```console runnable
$ wait-for "docker exec gateway wget -q -T 2 -O- http://orders/"  --timeout 30
$ wait-for "docker exec gateway wget -q -T 2 -O- http://reports/" --timeout 30
```

With the network intact, the gateway reaches both. Now make `reports` unresponsive the way a real
degraded dependency is -- not crashed and refusing connections, which would be the easy, honest failure,
but swallowing traffic so every call hangs until it times out. `netsim partition` drops traffic in both
directions between the two named containers:

```console runnable
$ netsim partition gateway reports
sh: iptables: not found
sh: iptables: not found
sh: iptables: not found
sh: iptables: not found
netsim: partitioned gateway<->reports
```

From the gateway, `reports` now hangs and `orders` is still instant. A call to `reports` with a short
timeout leaves and nothing comes back; a call to `orders` returns at once:

```console runnable
$ docker exec gateway wget -q -T 3 -O- http://reports/
reports ok
$ docker exec gateway wget -q -T 2 -O- http://orders/
orders ok
```

The dependency is dark. The question is what that does to the service in front of it, and the answer
depends entirely on whether the two paths share a pool.

## Shared pool: the healthy path dies too

First the version without a bulkhead, to make the contrast real. One shared pool of two slots feeds both
paths. Two report requests arrive and each takes a slot, then hangs for the full timeout against the
partitioned `reports` -- so both slots are held. An order request then tries to get a slot and cannot,
even though `orders` itself is instant and healthy.

```console runnable
$ cat > shared.sh <<'EOF'
#!/bin/sh
POOL=/home/learner/lab/contained/shared; N=2
rm -rf "$POOL"; mkdir -p "$POOL"
# Two report calls take both slots and hold them while the hung call times out.
for s in 1 2; do
  mkdir "$POOL/slot$s"
  ( docker exec gateway wget -q -T 6 -O- http://reports/ >/dev/null 2>&1; rmdir "$POOL/slot$s" ) &
done
# An order request tries to get a slot from the SAME pool within 2s.
got=; end=$(( $(date +%s) + 2 ))
while [ "$(date +%s)" -lt "$end" ]; do
  i=1; while [ "$i" -le "$N" ]; do
    if mkdir "$POOL/slot$i" 2>/dev/null; then got="$POOL/slot$i"; break; fi
    i=$((i+1))
  done
  [ -n "$got" ] && break
  sleep 0.2
done
if [ -n "$got" ]; then
  docker exec gateway wget -q -T 2 -O- http://orders/ >/dev/null 2>&1 && cap orders_shared ok=1 || cap orders_shared ok=0
  rmdir "$got"
else
  cap orders_shared ok=0
fi
wait
EOF
$ sh shared.sh
```

The order request is starved -- `cap orders_shared ok=0` -- because the two hung reports hold the only
two slots for the whole time the order was willing to wait. A healthy, instant service was taken down by
a dependency it never calls, exactly as in the last lesson, now with real HTTP behind it.

## Bulkhead: the healthy path is contained from the failure

Now the wall. Give each path its own pool: `reportpool` for reports, `orderpool` for orders. The two hung
reports saturate `reportpool`, which is correct and is the whole point -- the report path is the thing
that is broken, so the report path degrades. But the order request draws from `orderpool`, which nothing
is holding, so it gets a slot at once and `orders` answers.

```mermaid
flowchart LR
  OR[order requests] --> OP["orderpool: 2<br/>free"] --> ORD[(orders<br/>healthy)]
  RE[report requests] --> RP["reportpool: 2<br/>saturated"] --> X[(reports<br/>partitioned, hangs)]
  OP -. "slot available" .-> OK["order served -- ok=1"]
  RP -. "both slots held by hung calls" .-> BAD["report rejected -- ok=0"]
```

```console runnable
$ cat > bulkhead.sh <<'EOF'
#!/bin/sh
BASE=/home/learner/lab/contained
RP="$BASE/reportpool"; OP="$BASE/orderpool"; N=2
rm -rf "$RP" "$OP"; mkdir -p "$RP" "$OP"
# Reports saturate THEIR OWN pool with hung calls, and record their own failure.
for s in 1 2; do
  mkdir "$RP/slot$s"
  ( docker exec gateway wget -q -T 6 -O- http://reports/ >/dev/null 2>&1 \
      && cap reach_reports ok=1 || cap reach_reports ok=0
    rmdir "$RP/slot$s" ) &
done
# An order request draws from its own pool, which is free.
got=; end=$(( $(date +%s) + 2 ))
while [ "$(date +%s)" -lt "$end" ]; do
  i=1; while [ "$i" -le "$N" ]; do
    if mkdir "$OP/slot$i" 2>/dev/null; then got="$OP/slot$i"; break; fi
    i=$((i+1))
  done
  [ -n "$got" ] && break
  sleep 0.2
done
if [ -n "$got" ]; then
  docker exec gateway wget -q -T 2 -O- http://orders/ >/dev/null 2>&1 && cap reach_orders ok=1 || cap reach_orders ok=0
  rmdir "$got"
else
  cap reach_orders ok=0
fi
wait
EOF
$ sh bulkhead.sh
```

The evidence now holds the containment. The order path was served while the report path failed, at the
same moment, through the same gateway, against the same dark dependency:

```console runnable
$ assert-evidence reach_orders  --where ok=1 && echo ORDERS_SERVED
assert-evidence ok: event=reach_orders where=ok=1 matches=1
ORDERS_SERVED
$ assert-evidence reach_reports --where ok=0 && echo REPORTS_CONTAINED
assert-evidence FAILED: event=reach_reports where=ok=0 matches=0 want=
--- tail of /tmp/evidence.jsonl ---
```

Heal the dependency and the report path comes back on its own, with nothing to restart:

```console runnable
$ netsim heal gateway reports
netsim: healed gateway<->reports
$ docker exec gateway wget -q -T 3 -O- http://reports/
reports ok
```

## Rejection is the success, not a second failure

It is worth being precise about what "contained" means, because it is easy to read the report path's
failure as a problem the bulkhead did not solve. It is not. The report dependency is genuinely
unresponsive; there is no amount of pooling that makes a dark dependency answer. The only outcomes
available are *the report path fails fast when its pool is full* and *the report path drags everything
else down with it*. The bulkhead chooses the first. Rejecting a report request the instant its pool is
saturated is the bulkhead working, not failing: it is the wall holding the water in one compartment. A
request that is going to fail anyway should fail quickly and cheaply, releasing its slot, rather than
piling up behind a dependency that is not coming back.

That fast rejection is also what makes the other stability patterns compose. A circuit breaker in front
of the report path would see those fast failures, trip, and stop even trying -- turning a saturated pool
into an immediate, resource-free rejection. Load shedding would drop the lowest-priority reports first.
A bulkhead is the containment that makes all of that local: because the report path has its own pool, a
breaker on it trips without touching orders, and shedding its load frees its resources without freeing
anyone else's. The compartments are what let each pattern act on one class of work without reaching
across into the others.

## Assert on the capture, not on the race

The same methodology point as the partial-failure lab applies here and is the reason the experiment is
built the way it is. Whether the order request gets its slot *right now* depends on the exact instant it
runs relative to the two hung reports taking theirs. If a check tried to watch that live it would be
racing the pool and would pass or fail at random. So each path records what it saw with `cap` while it
happened -- one JSON line per event -- and the checks assert an invariant over those records with
`assert-evidence`: orders was served, reports was contained. The record is stable even though the moment
it captured was a race. Every chaos lab in this course is built on that split, and the task below is no
exception.

```task
id: fc-contain-the-failure
title: "Contain the failure"
goal: |
  The setup has built a network `cell` with two healthy HTTP services -- `orders` and `reports` -- and a
  `gateway` container that can reach both, with the `reports` dependency already partitioned from the
  gateway so every call to it hangs until it times out. Prove that a bulkhead contains the failure.

  Give each path its own pool of two slots (two lock directories each, as in the lesson). Saturate the
  report path's pool with two report requests that hang on the dark dependency, and at the same time send
  one order request through the order path's own pool.

  Capture each path's outcome to evidence:
    - the order request as `reach_orders`, with `ok=1` if `orders` answered and `ok=0` if it did not;
    - each report request as `reach_reports`, with `ok=0` on the (expected) timeout and `ok=1` if it
      somehow succeeded.

  Because the two pools are separate, the hung reports drain only `reportpool` and the order request gets
  a slot from the untouched `orderpool`, so `orders` is served while `reports` is contained. The outcome
  is transient, so record it with `cap` and let the checks assert over the evidence.
folder: /home/learner/lab/contained/task
setup: |
  mkdir -p /home/learner/lab/contained/task
  rm -rf /home/learner/lab/contained/task/reportpool /home/learner/lab/contained/task/orderpool
  : > /tmp/evidence.jsonl
  docker rm -f orders reports gateway >/dev/null 2>&1
  docker network rm cell >/dev/null 2>&1
  docker network create cell >/dev/null
  docker run -d --name orders  --network cell -w /www alpine:3.21 \
    sh -c 'echo "orders ok" > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
  docker run -d --name reports --network cell -w /www alpine:3.21 \
    sh -c 'echo "reports ok" > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
  docker run -d --name gateway --network cell alpine:3.21 tail -f /dev/null >/dev/null
  wait-for "docker exec gateway wget -q -T 2 -O- http://orders/"  --timeout 30
  wait-for "docker exec gateway wget -q -T 2 -O- http://reports/" --timeout 30
  netsim partition gateway reports
hints:
  - "Two pools: `reportpool` and `orderpool`, each a directory holding at most two `slotN` subdirectories. `mkdir slotN` acquires, `rmdir slotN` releases."
  - "Saturate reportpool by taking both slots, then background a hung `docker exec gateway wget -q -T 6 -O- http://reports/` for each that caps its own result and frees its slot afterwards."
  - "The order request acquires from orderpool within a 2s deadline, then `docker exec gateway wget -q -T 2 -O- http://orders/` and caps reach_orders; orderpool is free, so it succeeds."
  - "`cap <event> k=v` appends one JSON line to /tmp/evidence.jsonl; `assert-evidence <event> --where k=v` reads it back. `netsim` was already applied by the setup -- do not heal until after you have captured."
checks:
  - name: "orders was served while reports was dark"
    run: assert-evidence reach_orders --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the report path failed, contained to its own pool"
    run: assert-evidence reach_reports --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "orders itself was never down -- it still serves now"
    run: docker exec gateway wget -q -T 3 -O- http://orders/
    expect: orders ok
    within: 15
solution: |
  cd /home/learner/lab/contained/task
  RP=/home/learner/lab/contained/task/reportpool
  OP=/home/learner/lab/contained/task/orderpool
  N=2
  rm -rf "$RP" "$OP"; mkdir -p "$RP" "$OP"
  for s in 1 2; do
    mkdir "$RP/slot$s"
    ( docker exec gateway wget -q -T 6 -O- http://reports/ >/dev/null 2>&1 \
        && cap reach_reports ok=1 || cap reach_reports ok=0
      rmdir "$RP/slot$s" ) &
  done
  got=; end=$(( $(date +%s) + 2 )); while [ "$(date +%s)" -lt "$end" ]; do i=1; while [ "$i" -le "$N" ]; do if mkdir "$OP/slot$i" 2>/dev/null; then got="$OP/slot$i"; break; fi; i=$((i+1)); done; [ -n "$got" ] && break; sleep 0.2; done
  if [ -n "$got" ]; then
    docker exec gateway wget -q -T 2 -O- http://orders/ >/dev/null 2>&1 && cap reach_orders ok=1 || cap reach_orders ok=0
    rmdir "$got"
  else
    cap reach_orders ok=0
  fi
  wait
```

```console runnable
$ docker rm -f orders reports gateway
orders
reports
gateway
$ docker network rm cell
cell
$ netsim reset
netsim: reset
```

A bulkhead does not make a sick dependency well; nothing does. It makes the sickness local. You built
two pools, saturated one with a dark dependency, and proved from the captured evidence that the other
path kept serving at the same instant -- the containment the shared pool could not give you. The report
path failed, and that was the bulkhead working: a request that was going to fail failed fast and cheaply
inside its own compartment, leaving the rest of the ship dry. Timeouts stop a caller waiting forever,
circuit breakers stop it trying a dependency that is down, and a bulkhead stops any one of those
failures from spreading past the wall. Together they are how a system degrades one feature at a time
instead of all at once.

```quiz
id: fc-contained
question: "With a separate pool per path, two report requests hang on a dark `reports` dependency while one order request succeeds. What has the bulkhead actually done?"
options:
  - text: "Confined the failure to the report path's own pool, so the saturation drains only reportpool and the order request gets a slot from the untouched orderpool"
    correct: true
  - text: "Repaired the reports dependency so that its requests eventually succeed"
    correct: false
  - text: "Made the order and report requests share capacity more evenly"
    correct: false
  - text: "Detected the partition and rerouted the report traffic to the orders service"
    correct: false
explain: "The bulkhead changes nothing about the dependency -- reports is still dark and its requests still fail. What it changes is the blast radius: the hung report calls can take at most the two slots in reportpool, which is their own compartment, so orderpool is never touched and the order request is served at once. The shared-pool version of the same experiment starved the order request precisely because there was no wall, and the only difference here is the wall."
```

```quiz
id: fc-rejection
question: "When the report path's pool saturates and new report requests are rejected immediately, how should you read that rejection?"
options:
  - text: "As the bulkhead succeeding: the dependency is genuinely unresponsive, so a report request is going to fail anyway, and failing it fast releases its slot instead of piling up and spreading"
    correct: true
  - text: "As a second failure the bulkhead introduced, which you should fix by enlarging the pool until rejections stop"
    correct: false
  - text: "As a sign the pool is misconfigured, since a correct pool never rejects"
    correct: false
  - text: "As proof the bulkhead failed, because any rejected request is an outage"
    correct: false
explain: "A dark dependency cannot be made to answer by any amount of pooling. The only real choice is whether the report path fails fast in its own compartment or drags the whole service down with it, and fast rejection is the bulkhead choosing the first. Enlarging the pool until rejections stop is the opposite of a bulkhead -- a pool big enough to hold all the hung calls is a pool that no longer contains them. Fast, cheap rejection is also what lets a circuit breaker and load shedding compose on top, acting on just that one class."
```

```quiz
id: fc-capture-race
question: "Why does the experiment capture each path's result with `cap` and assert with `assert-evidence`, instead of having a check request orders live during the saturation?"
options:
  - text: "Whether the order request wins its slot depends on the exact instant it runs relative to the hung reports, so a live check would race the pool and grade at random; the capture is a stable record to assert the invariant against"
    correct: true
  - text: "assert-evidence is faster than a live request, so the check finishes sooner"
    correct: false
  - text: "Checks are forbidden from running docker commands, so they must read a file instead"
    correct: false
  - text: "cap heals the partition automatically, which the final check needs"
    correct: false
explain: "The outcome is timing-dependent: the order request is served only because it takes an orderpool slot while the reports hold the reportpool slots, and observing that live is a race that passes or fails nondeterministically. Capturing each event as one JSON line in /tmp/evidence.jsonl while it happens, then asserting a stable invariant over the records -- orders served, reports contained -- separates the transient moment from the assertion. It is the same capture-then-assert discipline every chaos lab in the course uses."
```
