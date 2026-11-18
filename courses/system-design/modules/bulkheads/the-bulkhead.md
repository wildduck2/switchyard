---
id: the-bulkhead
title: "The bulkhead"
summary: "A ship survives a hole in the hull because the hull is divided into watertight compartments, so one flooded compartment does not sink the whole vessel. A bulkhead in software is the same idea: you partition a shared resource -- a thread pool, a connection pool, a set of instances -- so that work overloading one partition cannot starve the others. This lesson explains why a single shared pool is a hidden coupling between unrelated features, models a pool as a bounded set of slots, and shows a slow caller holding every slot while a fast caller is starved. The fix, separate pools, is the next lesson."
minutes: 28
objectives:
  - Explain the bulkhead pattern as resource partitioning, and why a shared pool couples unrelated work
  - Name the resources that are usually partitioned -- thread pools, connection pools, queues, instances
  - Model a pool as a bounded set of slots and reproduce one caller holding every slot
  - Contrast thread-pool isolation with semaphore isolation and say when each fits
  - Reason about the cost of a bulkhead -- lower utilisation and more tuning in exchange for containment
sources:
  - title: "Release It!, 2nd edition -- Bulkheads"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
resources:
  - title: "Hystrix -- How it works (bulkhead isolation)"
    url: https://github.com/Netflix/Hystrix/wiki/How-it-Works
    kind: reference
    note: "Thread-pool versus semaphore isolation, with the trade-offs Netflix measured in production."
  - title: "Bulkhead pattern (Azure Architecture Center)"
    url: https://learn.microsoft.com/en-us/azure/architecture/patterns/bulkhead
    kind: docs
---

A ship does not have one big hollow hull. The hull is divided by walls -- bulkheads -- into watertight
compartments, so that a hole below the waterline floods one compartment and the ship stays afloat. The
compartments do not make the ship unsinkable; they make it survive a failure that a single open hull
would not. The whole point is to put a limit on how far a single breach can spread.

Software has the same problem and the same fix. A service almost never does one kind of work. It serves
cheap requests and expensive ones, latency-critical paths and background jobs, calls to a fast
dependency and calls to a slow one. If all of that work draws from a single shared pool of some scarce
resource -- threads, database connections, queue slots -- then the pool is a hidden coupling between
every feature that uses it. The feature you care about least can consume the entire pool and the
feature you care about most gets nothing. A bulkhead is the wall you build so that cannot happen: you
give each class of work its own slice of the resource, and when one slice is exhausted the others are
untouched.

## The shared pool is the coupling

The failure is easiest to see with a connection pool, because the numbers are small and the coupling is
total. Say your service holds a pool of twenty database connections, and every request path shares it:
the checkout path, which must be fast, and a reporting path, which runs a heavy aggregate query that
sometimes takes thirty seconds. On a normal day this is fine. Then the reporting query gets slow -- a
missing index, a lock, a bad plan -- and twenty report requests arrive close together. Each one grabs a
connection and holds it for thirty seconds. Now the pool is empty. The next checkout request asks for a
connection and there is none; it blocks, waiting, until it too times out. Checkout is down, and nothing
is wrong with checkout. The database is up, the checkout query is fast, the checkout code is correct.
The only thing that failed is a report nobody was looking at, and it took the whole service with it
because it shared a pool with everything else.

```mermaid
flowchart TB
  subgraph shared["One shared pool of 20 connections"]
    P[(pool)]
  end
  CK[checkout requests<br/>need 1 conn, 5ms] --> P
  RP[report requests<br/>hold 1 conn, 30s] --> P
  P --> DB[(database)]
  RP -. "20 slow reports arrive" .-> X["pool drained<br/>checkout gets nothing"]
```

The thread pool version is identical in shape. One pool of worker threads serves every endpoint; a slow
downstream call ties up a thread for the length of the call; enough slow calls and every thread is
parked waiting on that one downstream, and requests that never touch it are rejected or queued because
there is no thread to run them on. This is the mechanism behind a surprising number of full outages that
begin with a single degraded dependency. The dependency did not have to fail. It only had to get slow,
and the shared pool did the rest.

Nygard's name for the pattern that prevents this is the ship's: a **bulkhead**. You partition the scarce
resource so each class of work has its own reservation, and the blast radius of any one class is capped
at its own partition.

```mermaid
flowchart TB
  subgraph bchk["checkout pool: 15"]
    PC[(pool)]
  end
  subgraph brep["report pool: 5"]
    PR[(pool)]
  end
  CK[checkout requests] --> PC --> DB[(database)]
  RP[report requests] --> PR --> DB
  PR -. "5 slow reports<br/>drain only this pool" .-> X["report path degraded"]
  PC -. "untouched" .-> OK["checkout keeps serving"]
```

Now the slow reports can take at most five connections, because that is all their pool has. The sixth
report waits or is rejected -- the report path degrades, which is correct, it is the thing that is
actually broken -- and checkout still has its fifteen connections and keeps serving. The failure is
contained to the compartment that sprang the leak.

## What gets partitioned

The resource you partition is whatever is scarce and shared and gets held for the duration of a slow
operation. In practice it is a short list:

- **Thread pools.** The classic bulkhead. Each dependency, or each class of request, gets its own pool
  of worker threads. A call into a slow dependency blocks a thread in *that* dependency's pool, and when
  the pool is full the next call is rejected immediately instead of blocking a thread from somewhere
  else. This is what Netflix's Hystrix did: one thread pool per downstream service, so a single sick
  dependency could consume only its own pool.
- **Connection pools.** One pool per database, per downstream, sometimes per request class. A tenant in
  a multi-tenant system can be given its own connection allowance so one noisy tenant cannot drain the
  shared pool.
- **Queues and in-flight limits.** A bounded queue per class of work, or a semaphore that caps how many
  requests of a given kind can be in flight at once, is a bulkhead even when there are no threads to
  speak of.
- **Instances and whole machines.** At the coarsest grain you partition the fleet itself: dedicate a set
  of instances to one class of traffic, or give each tenant their own cell. **Cell-based architecture**
  is a bulkhead where the compartment is a complete stack. The blast radius of a bad deploy or a poison
  request is one cell, not the whole service.

The grain is a design choice and the trade is the same at every grain: finer partitions contain failure
better and waste more of the resource, because a slot reserved for one class sits idle when that class is
quiet even though another class is starving for it.

## A pool is a bounded set of slots

The rest of this module needs a pool you can watch, so we model one with the smallest honest thing: a
set of lock directories. A pool of `N` slots is a directory that can hold at most `N` marker
subdirectories. Acquiring a slot is `mkdir`, which is atomic -- two callers racing for the same slot
name, exactly one wins -- and releasing it is `rmdir`. A caller that cannot create any of the `N` slot
names within its deadline is **starved**: the pool is full and it gave up.

```console runnable
$ mkdir -p ~/lab/bulkhead && cd ~/lab/bulkhead
$ : > /tmp/evidence.jsonl
```

Here is the whole failure in one script. A shared pool of two slots; both are taken by slow work that
holds them for three seconds; a fast request then tries to get a slot within one second and cannot. The
script records what the fast request saw with `cap`, which appends one JSON line per event to
`/tmp/evidence.jsonl`.

```console runnable
$ cat > starve.sh <<'EOF'
#!/bin/sh
POOL=~/lab/bulkhead/shared; N=2
rm -rf "$POOL"; mkdir -p "$POOL"
# Both slots taken by slow work, released only after 3s.
mkdir "$POOL/slot1" "$POOL/slot2"
( sleep 3; rmdir "$POOL/slot1" ) &
( sleep 3; rmdir "$POOL/slot2" ) &
# A fast request tries to acquire any slot within a 1s deadline.
got=; end=$(( $(date +%s) + 1 ))
while [ "$(date +%s)" -lt "$end" ]; do
  i=1; while [ "$i" -le "$N" ]; do
    if mkdir "$POOL/slot$i" 2>/dev/null; then got="$POOL/slot$i"; break; fi
    i=$((i+1))
  done
  [ -n "$got" ] && break
  sleep 0.2
done
if [ -n "$got" ]; then cap fast_shared ok=1; rmdir "$got"; else cap fast_shared ok=0; fi
wait
EOF
$ sh starve.sh
```

The fast request is starved, every time, because the pool is structurally full for the whole second it
is willing to wait. It never touched the slow work and never will, yet it fails, because it shares a
pool with it. That is the coupling, reproduced in ten lines. Read the evidence back and you will see one
record with `ok=0`:

```console runnable
$ assert-evidence fast_shared --where ok=0 && echo STARVED
assert-evidence ok: event=fast_shared where=ok=0 matches=1
STARVED
```

`assert-evidence` reads the captured line rather than racing the live pool, the same discipline the rest
of the course uses for transient events: capture the moment while it happens, assert the invariant over
the record afterwards. The invariant here is blunt -- a fast request was starved by slow work it has
nothing to do with -- and the next lesson removes it by giving the two classes their own pools.

## Thread-pool isolation versus semaphore isolation

There are two ways to build a bulkhead and the difference matters under load. **Thread-pool isolation**
gives each class its own pool of threads and runs the dependency call on one of those threads. The
caller's thread hands the work off and waits on a future with a timeout, so the caller is protected even
if the dependency hangs forever: the hung call occupies a thread in the dependency's own pool, and when
that pool is full new calls are rejected without ever borrowing a thread from the caller. The cost is a
thread hand-off and context switch on every call, and the memory of all those pools.

**Semaphore isolation** is lighter. There is no separate pool of threads; there is a counter. Before a
caller makes the dependency call on its *own* thread, it must take a permit from a semaphore sized for
that dependency, and it returns the permit when the call completes. When the permits run out, new callers
are rejected immediately. This caps concurrency -- the bulkhead property -- with almost no overhead,
which is why it is the right choice for calls that are fast and in-process. Its limit is that the call
runs on the caller's thread, so a dependency that hangs ties up the caller's thread for the length of
the timeout; a semaphore cannot interrupt a call it did not place on a thread of its own. The lock-slot
model above is a semaphore bulkhead: a slot is a permit, and a caller that cannot get one in time is
rejected.

```mermaid
stateDiagram-v2
  [*] --> Idle
  Idle --> Permitted: take permit (slots left)
  Idle --> Rejected: no permit (pool full)
  Permitted --> Idle: release permit
  Rejected --> Idle: shed / fail fast
```

The rule of thumb: semaphore isolation for cheap in-process work where you only need to cap concurrency,
thread-pool isolation for calls that cross the network and can hang, where you also need the ability to
walk away from a thread that is never coming back.

## What a bulkhead costs

A bulkhead is not free, and the cost is the reason people skip it until an outage teaches them. The
price is **utilisation**. A single shared pool of twenty connections can put all twenty behind whichever
work needs them right now; two pools of ten each cannot, so when checkout is busy and reporting is idle,
ten connections sit unused next to a checkout path that could use them. You have traded peak efficiency
for a floor on availability. That is usually the right trade for anything user-facing -- a service that
is a little less efficient but cannot be sunk by a background job is the better service -- but it is a
real trade, not a free win, and it is wrong for a batch system where there is only one class of work and
isolation buys nothing.

The second cost is **tuning**. Now you have to size each pool, and the sizes interact with your timeouts
and your traffic mix. Too small and you reject work you could have served; too large and the partition
is nominal, because a pool big enough to hold all the slow work is a pool that never contains it. The
sizing is an application of the same queueing arithmetic as every other capacity question -- a pool of
`N` slots, each held for a mean time `T`, can serve about `N / T` requests per second before it saturates
and starts rejecting -- so you size a bulkhead from the throughput and latency you actually need for that
class, with headroom, and you accept rejection past it rather than letting that class spill into the
others. Getting that number right is the subject of the breaker-tuning and load-shedding modules; the
point here is only that a bulkhead moves a failure from *everything* to *one class*, and makes you decide
on purpose how big that one class is allowed to get.

```quiz
id: bh-why-shared
question: "A service shares one pool of 20 database connections across a fast checkout path and a slow reporting path. The reporting query degrades and 20 reports arrive together. Why does checkout go down?"
options:
  - text: "The 20 slow reports each hold a connection for the length of the slow query, draining the shared pool, so checkout requests find no connection available and block until they time out"
    correct: true
  - text: "The database crashes under the weight of the reporting query, so no path can reach it"
    correct: false
  - text: "Checkout and reporting contend for the same CPU, and reporting wins the scheduler"
    correct: false
  - text: "The connection pool detects the slow query and closes all connections as a safety measure"
    correct: false
explain: "Nothing is wrong with checkout, the database, or the checkout query. The only shared thing that failed is the pool: a connection held for a 30-second report is a connection checkout cannot have, and 20 of them empty a 20-connection pool completely. Checkout then blocks waiting for a connection that will not come free for 30 seconds. This is the hidden coupling a shared pool creates between unrelated features, and the bulkhead -- a separate pool per class -- is what caps the report path's draw so it cannot drain checkout's share."
```

```quiz
id: bh-thread-vs-semaphore
question: "You need a bulkhead around a network call to a downstream that sometimes hangs indefinitely. Which isolation fits, and why?"
options:
  - text: "Thread-pool isolation: the call runs on a thread from the dependency's own pool, so a hung call occupies only that pool and the caller can walk away from the thread after a timeout"
    correct: true
  - text: "Semaphore isolation, because it has lower overhead and overhead matters most for network calls"
    correct: false
  - text: "Either works identically, since both cap concurrency to the same number"
    correct: false
  - text: "Neither: a hanging dependency can only be handled with a circuit breaker, not a bulkhead"
    correct: false
explain: "A semaphore caps concurrency but runs the call on the caller's own thread, so a dependency that hangs ties up that thread for the full timeout -- a semaphore cannot interrupt a call it did not place on a thread of its own. Thread-pool isolation runs the call on a thread from the dependency's dedicated pool, so the hung call consumes only that pool, and the caller waits on a future with a timeout and can abandon it. The cost is a thread hand-off per call, which is worth paying for a network call that can hang; for cheap in-process work where nothing hangs, the lighter semaphore is the better choice."
```

```quiz
id: bh-cost
question: "What does splitting one shared pool of 20 into two bulkhead pools of 10 cost you?"
options:
  - text: "Utilisation: when one class is busy and the other idle, the idle class's 10 slots sit unused instead of being lent to the busy one, so the system is less efficient at peak in exchange for a floor on availability"
    correct: true
  - text: "Nothing: two pools of 10 serve exactly the same throughput as one pool of 20 in every situation"
    correct: false
  - text: "Correctness: splitting the pool can route a request to the wrong database"
    correct: false
  - text: "Latency only: each request is slower, but total capacity is unchanged"
    correct: false
explain: "A single shared pool can put all 20 connections behind whichever class needs them right now; two pools of 10 cannot, so capacity reserved for an idle class is wasted while a busy class starves for it. That lost peak efficiency is exactly the price of containment -- you have traded the ability to borrow for a guarantee that no class can take more than its share. It is the right trade for anything user-facing and the wrong one for a single-class batch system, and it also adds the tuning problem of sizing each pool against its own throughput and latency needs."
```

## Practice

```task
id: bh-starve-the-pool
title: "Starve a shared pool"
goal: |
  Work in `/home/learner/lab/bulkhead/task`. Model a shared pool of two slots as two lock directories,
  the way the lesson did. Occupy both slots with slow work that releases only after three seconds, then
  have a fast request try to acquire any slot within a one-second deadline.

  Capture what the fast request saw as the event `fast_pool`: field `ok=0` if it was starved (could not
  get a slot in time), or `ok=1` if it got one. The result is transient, so record it with `cap` rather
  than leaving the check to race the live pool.

  Because both slots are held for the full three seconds and the fast request waits only one, it must be
  starved -- that is the shared-pool coupling this module exists to remove.
folder: /home/learner/lab/bulkhead/task
setup: |
  mkdir -p /home/learner/lab/bulkhead/task
  rm -rf /home/learner/lab/bulkhead/task/shared
  : > /tmp/evidence.jsonl
hints:
  - "A pool of N slots is a directory holding at most N marker subdirectories; `mkdir slotN` is an atomic acquire and `rmdir slotN` a release."
  - "Take both slots directly, then background `( sleep 3; rmdir slot )` for each so they free only after the fast request has given up."
  - "`cap fast_pool ok=0` appends one JSON line to /tmp/evidence.jsonl; `assert-evidence fast_pool --where ok=0` reads it back."
checks:
  - name: "the fast request was starved by the full pool"
    run: assert-evidence fast_pool --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  cd /home/learner/lab/bulkhead/task
  POOL=/home/learner/lab/bulkhead/task/shared; N=2
  rm -rf "$POOL"; mkdir -p "$POOL"
  mkdir "$POOL/slot1" "$POOL/slot2"
  ( sleep 3; rmdir "$POOL/slot1" ) &
  ( sleep 3; rmdir "$POOL/slot2" ) &
  got=; end=$(( $(date +%s) + 1 ))
  while [ "$(date +%s)" -lt "$end" ]; do
    i=1
    while [ "$i" -le "$N" ]; do
      if mkdir "$POOL/slot$i" 2>/dev/null; then got="$POOL/slot$i"; break; fi
      i=$((i+1))
    done
    [ -n "$got" ] && break
    sleep 0.2
  done
  if [ -n "$got" ]; then cap fast_pool ok=1; rmdir "$got"; else cap fast_pool ok=0; fi
  wait
```

A bulkhead is a wall you put between classes of work so a breach in one cannot flood the rest. You saw
why a shared pool is the coupling that lets one slow caller sink everything, you modelled a pool as a
bounded set of slots and watched a fast caller starve, and you weighed the price -- lower utilisation and
more tuning -- against the thing you buy, a cap on how far any one failure spreads. The next lesson
builds the wall: two real services, a dependency that goes unresponsive, and the proof that the other
path keeps serving right through it.
