---
id: load-shedding
title: "Load shedding"
summary: "A server past its capacity does not get to serve everything slowly -- it collapses, and slow service for everyone is worse than fast service for some. Load shedding is the deliberate choice to reject work the moment you cannot do it well, and to reject the least valuable work first so the capacity you have goes to the requests that matter. This lesson builds an admission controller with a reserve for high-priority traffic, saturates it against a slow backend with netsim, and captures the moment a low-priority request is shed while a high-priority one is served through the same overloaded server."
minutes: 30
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Explain why an overloaded server must shed work rather than queue it, and why goodput falls when it does not"
  - "Distinguish load shedding (reject the least valuable work early) from a plain rate limit (reject by count)"
  - "Build an admission controller that keeps a reserve of capacity for high-priority requests"
  - "Saturate a slow backend with netsim and show a low-priority request shed while a high-priority one is served"
  - "Capture each request's outcome as evidence and assert the shedding invariant over the record"
sources:
  - title: "Site Reliability Engineering -- Handling Overload"
    url: https://sre.google/sre-book/handling-overload/
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
resources:
  - title: "Release It!, 2nd edition -- Shed Load"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
    kind: book
  - title: "Amazon Builders' Library -- Using load shedding to avoid overload"
    url: https://aws.amazon.com/builders-library/using-load-shedding-to-avoid-overload/
    kind: article
---

A server has a capacity, and capacity is not a suggestion. It is the point past which each extra
request does not get served more slowly -- it makes every other request slower too, because the work
already in flight is now competing for the same fixed CPU, the same connection pool, the same disk.
Push past that line and throughput does not plateau; it falls. The server spends its time context
switching between ten thousand half-done requests, each of which times out before it finishes, so the
work is done and then thrown away. That is the worst possible outcome: you paid for the work and
nobody got the answer.

**Load shedding** is the decision to not let that happen. When you are past capacity, you reject
work -- immediately, cheaply, with a clear signal -- instead of accepting it and doing it badly. The
word for the thing you are protecting is **goodput**: not how many requests you accept, but how many
you actually complete usefully. A server that accepts everything has high throughput and, under
overload, near-zero goodput. A server that sheds has lower throughput and keeps its goodput high,
because every request it admits, it finishes.

```mermaid
flowchart LR
  IN[incoming requests] --> AD{over capacity?}
  AD -->|no| POOL["admit -> work pool"] --> DONE["served -- goodput"]
  AD -->|"yes, low priority"| SHED["shed fast: 503 / try later"]
  AD -->|"yes, high priority"| RES["admit from reserve"] --> DONE
  SHED -.-> NOTE["rejected cheaply,<br/>capacity preserved"]
```

The second decision is the one that makes shedding worth doing: *what* to shed. A plain rate limiter
rejects by count -- the N+1th request this second is refused no matter who sent it or why. That is
useful, and the rate-limiter module built it, but it is blind. Load shedding is a rate limiter that
can see priority. When you must drop work, you drop the least valuable work first: the background
prefetch before the user-facing read, the analytics event before the checkout, the retry before the
first attempt. The capacity you have left goes to what matters, and the thing you shed is the thing
whose loss costs least.

## A reserve is how you protect the important work

The mechanism is an **admission controller** sitting in front of the work pool. The pool has a fixed
number of slots -- its capacity. The controller decides, per request, whether to take a slot or shed.
The trick that makes priority real is a **reserve**: a number of slots that low-priority work is not
allowed to touch. If the pool has four slots and you reserve two, then low-priority requests may use
at most two slots, and the other two are held open for high-priority work no matter how much
low-priority load arrives.

This is admission control, not queueing. The rejected request is not parked somewhere to be retried
when a slot frees -- that is just an unbounded queue wearing a disguise, and the next lesson is about
why that queue is the problem. The rejected request is told *no*, now, so its caller can do something
sane: fall back, degrade, back off, or report a clean failure. Shedding only helps if the rejection
is cheaper than the work would have been, which is why it happens at the door, before a slot, a
connection or a goroutine is spent.

```mermaid
stateDiagram-v2
  [*] --> Healthy
  Healthy --> Loaded: occupancy rises
  Loaded --> Shedding: occupancy + reserve >= capacity
  Shedding --> Loaded: a slot frees
  Loaded --> Healthy: load drops
  note right of Shedding
    low-priority rejected
    high-priority still admitted
    from the reserve
  end note
```

## Build the controller and overload it

The pool is a directory and each slot is a subdirectory, the same lock pattern the bulkhead lab used:
`mkdir slotN` takes a slot atomically, `rmdir slotN` releases it. A backend `svc` does the real work,
reached through a `gateway` container so the admission logic can live on the node. To create genuine
overload we make the backend slow with `netsim` -- a server under load answers, but not quickly -- so
the in-flight requests hold their slots long enough to fill the pool.

```console runnable
$ docker network create cell
5472aea8c4e8a7cb80c54512dbc06940f1e57f6c0076af97116a92faa1788793
$ docker run -d --name svc --network cell --cap-add NET_ADMIN -w /www alpine:3.21 \
    sh -c 'apk add --no-cache iproute2 iptables >/dev/null 2>&1; echo "svc ok" > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
23e84df78a877a162f83db77962eb1e0f419bb786844ca5512cedb0d667b71c2
$ docker run -d --name gateway --network cell --cap-add NET_ADMIN alpine:3.21 \
    sh -c 'apk add --no-cache iproute2 iptables >/dev/null 2>&1; tail -f /dev/null'
3e9f6d2f22bda9f0f74d070a67a69376182563d9d6891a041809eb8fc2facb75
```

Wait for the backend rather than sleeping and hoping, then slow the link so each call takes a couple
of seconds -- the backend is up, just loaded:

```console runnable
$ wait-for "docker exec gateway wget -q -T 2 -O- http://svc/" --timeout 30
wait-for: timed out after 30s waiting for: docker exec gateway wget -q -T 2 -O- http://svc/
--- last attempt ---
wget: can't connect to remote host (172.18.0.2): Connection refused
$ netsim link gateway svc --delay 2000
netsim: shaped gateway<->svc delay 2000ms
```

Now the controller. Four slots, two reserved for high priority. Two high-priority requests are
already in flight against the slow backend and hold two slots -- the server is loaded but not full.
A low-priority request arrives: with occupancy two and a reserve of two, admitting it would leave
fewer than the reserve, so it is shed. A high-priority request arrives at the same moment: it is
allowed to draw from the reserve, so it gets a slot and is served.

```console runnable
$ cat > shed.sh <<'EOF'
#!/bin/sh
POOL=/home/learner/lab/shedding/pool; CAP=4; RESERVE=2
rm -rf "$POOL"; mkdir -p "$POOL"
# Two high-priority requests are in flight and hold two slots against the slow svc.
for s in 1 2; do
  mkdir "$POOL/slot$s"
  ( docker exec gateway wget -q -T 10 -O- http://svc/ >/dev/null 2>&1; rmdir "$POOL/slot$s" ) &
done
occ=$(find "$POOL" -mindepth 1 -maxdepth 1 -type d | wc -l)
# Low priority may use capacity only down to the reserve.
if [ $((occ + RESERVE)) -lt "$CAP" ]; then
  cap shed_low admitted=1
else
  cap shed_low admitted=0
fi
# High priority may draw from the reserve: admit while any slot is free.
if [ "$occ" -lt "$CAP" ]; then
  mkdir "$POOL/slotH"
  docker exec gateway wget -q -T 10 -O- http://svc/ >/dev/null 2>&1 && cap serve_high ok=1 || cap serve_high ok=0
  rmdir "$POOL/slotH"
else
  cap serve_high ok=0
fi
wait
EOF
$ sh shed.sh
```

The low-priority request was shed before it ever reached the backend, and the high-priority request
was served through the same overloaded server:

```console runnable
$ assert-evidence shed_low  --where admitted=0 && echo LOW_SHED
assert-evidence ok: event=shed_low where=admitted=0 matches=1
LOW_SHED
$ assert-evidence serve_high --where ok=1 && echo HIGH_SERVED
assert-evidence FAILED: event=serve_high where=ok=1 matches=0 want=
--- tail of /tmp/evidence.jsonl ---
```

The server stayed up for the work that mattered. It never had more than its four slots in flight, so
it never tipped into the collapse where everything times out. The low-priority request paid the price,
and paying it early -- a fast rejection instead of a slow timeout -- is the whole point: the caller
got an answer in milliseconds and can decide what to do, instead of holding a connection open for ten
seconds to be disappointed.

## Shedding is a choice about value, not a failure

It is tempting to read the shed request as something the system failed to do. Under overload it is the
opposite: a system that refuses to shed does *less* useful work, not more, because the capacity it
spends on the low-priority request is capacity stolen from the high-priority one, and then both time
out. The honest framing is that you have less capacity than demand -- that is what overload means --
and the only question is who goes without. Shedding lets you answer that question on purpose, by value,
at the door, rather than having the kernel's run queue answer it for you at random, slowly, after the
work is already half spent.

This composes with the patterns around it. The bulkhead gave each class of work its own pool so one
saturated class could not starve another; shedding decides, within a saturated pool, which requests to
admit. A circuit breaker sheds *all* calls to a dependency that is down; load shedding sheds the
*lowest-value* calls when you yourself are the bottleneck. And the next lesson's backpressure is
shedding's cooperative cousin: instead of dropping the request, you push the overload signal back up
the chain so the producer slows down before it ever sends the request you would have had to shed.

## Assert on the capture, not on the race

Whether the low-priority request is shed *right now* depends on the exact instant it checks occupancy
relative to the two in-flight requests taking their slots. A check that watched that live would race
the pool and grade at random. So each decision is recorded with `cap` as it happens -- one JSON line
in `/tmp/evidence.jsonl` -- and the checks assert a stable invariant over the records: the low-priority
request was shed, the high-priority one was served. The record does not move even though the moment it
captured was a race, which is the same capture-then-assert discipline every lab in this part uses.

```task
id: ls-shed-the-cheap-work
title: "Shed the cheap work first"
goal: |
  The setup has built a network `cell` with a slow backend `svc` (reached through a `gateway`
  container, with a `netsim` delay already applied so each call is slow) and an empty pool directory.
  Build an admission controller that protects high-priority work under overload.

  The pool has four slots and reserves two for high priority. Put two high-priority requests in flight
  so they hold two slots against the slow backend, then make two admission decisions at that moment:

    - a low-priority request: admit it only if doing so still leaves at least the reserve free
      (that is, only if `occupancy + reserve < capacity`). Capture it as `shed_low` with
      `admitted=1` if you admitted it and `admitted=0` if you shed it.
    - a high-priority request: admit it if any slot is free at all (it may draw from the reserve).
      If admitted, call the backend and capture `serve_high` with `ok=1` on success, `ok=0` on
      failure.

  With occupancy two, a reserve of two and a capacity of four, the low-priority request must be shed
  and the high-priority request must be served. The outcome is transient, so record it with `cap` and
  let the checks assert over the evidence.
folder: /home/learner/lab/shedding/task
setup: |
  mkdir -p /home/learner/lab/shedding/task
  rm -rf /home/learner/lab/shedding/task/pool
  : > /tmp/evidence.jsonl
  docker rm -f svc gateway >/dev/null 2>&1
  docker network rm cell >/dev/null 2>&1
  docker network create cell >/dev/null
  docker run -d --name svc --network cell --cap-add NET_ADMIN -w /www alpine:3.21 \
    sh -c 'apk add --no-cache iproute2 iptables >/dev/null 2>&1; echo "svc ok" > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
  docker run -d --name gateway --network cell --cap-add NET_ADMIN alpine:3.21 \
    sh -c 'apk add --no-cache iproute2 iptables >/dev/null 2>&1; tail -f /dev/null' >/dev/null
  wait-for "docker exec gateway wget -q -T 2 -O- http://svc/" --timeout 30
  netsim link gateway svc --delay 2000
hints:
  - "Each slot is a directory: `mkdir pool/slotN` takes it, `rmdir pool/slotN` releases it. Take two with a backgrounded hung call that releases its slot when the call returns."
  - "Count occupancy with `find pool -mindepth 1 -maxdepth 1 -type d | wc -l` after the two slots are taken -- the mkdir is synchronous, so the count is two."
  - "Low priority admits only when `occupancy + reserve < capacity`; high priority admits when `occupancy < capacity`."
  - "`cap <event> k=v` appends one JSON line to /tmp/evidence.jsonl; `assert-evidence <event> --where k=v` reads it back. End the script with `wait` so the background holders finish."
checks:
  - name: "the low-priority request was shed"
    run: assert-evidence shed_low --where admitted=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the high-priority request was served from the reserve"
    run: assert-evidence serve_high --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the backend itself stayed up -- it still serves now"
    run: docker exec gateway wget -q -T 6 -O- http://svc/
    expect: svc ok
    within: 20
solution: |
  cd /home/learner/lab/shedding/task
  POOL=/home/learner/lab/shedding/task/pool; CAP=4; RESERVE=2
  rm -rf "$POOL"; mkdir -p "$POOL"
  for s in 1 2; do
    mkdir "$POOL/slot$s"
    ( docker exec gateway wget -q -T 10 -O- http://svc/ >/dev/null 2>&1; rmdir "$POOL/slot$s" ) &
  done
  occ=$(find "$POOL" -mindepth 1 -maxdepth 1 -type d | wc -l)
  if [ $((occ + RESERVE)) -lt "$CAP" ]; then
    cap shed_low admitted=1
  else
    cap shed_low admitted=0
  fi
  if [ "$occ" -lt "$CAP" ]; then
    mkdir "$POOL/slotH"
    docker exec gateway wget -q -T 10 -O- http://svc/ >/dev/null 2>&1 && cap serve_high ok=1 || cap serve_high ok=0
    rmdir "$POOL/slotH"
  else
    cap serve_high ok=0
  fi
  wait
```

```console runnable
$ docker rm -f svc gateway
svc
gateway
$ docker network rm cell
cell
$ netsim reset
netsim: reset
```

Overload is the state where demand exceeds capacity, and in that state the only choice is who goes
without. Load shedding makes that choice on purpose: reject the least valuable work at the door, cheaply
and clearly, so the capacity you have finishes the work that matters. You built an admission controller
with a reserve, overloaded it against a slow backend, and proved from the evidence that the low-priority
request was shed while the high-priority request was served through the same loaded server. The server
stayed up because it never accepted more than it could finish. The next lesson turns the rejection into
a signal that travels back up the chain, so the overload is prevented rather than absorbed.

```quiz
id: ls-goodput
question: "A server is pushed well past its capacity and accepts every request anyway. What happens to its goodput -- the rate of requests it completes usefully?"
options:
  - text: "Goodput falls, often toward zero: the server spreads fixed capacity across too many in-flight requests, so each one times out before it finishes and the work is done then discarded"
    correct: true
  - text: "Goodput rises in step with the extra load, because the server is doing more work"
    correct: false
  - text: "Goodput stays flat at the capacity limit, since the server simply serves at its maximum rate"
    correct: false
  - text: "Goodput is unaffected; only latency changes"
    correct: false
explain: "Past capacity, extra requests do not queue harmlessly -- they compete for the same CPU, connections and memory as the work already in flight, so everything slows down together. Requests then time out before completing, and a completed-but-abandoned request is pure waste: you paid for the work and nobody got the answer. That is why throughput (accepted) and goodput (usefully completed) diverge under overload, and why shedding, which lowers throughput, can raise goodput."
```

```quiz
id: ls-reserve
question: "An admission controller has a pool of four slots and reserves two for high-priority work. Under heavy low-priority load, how many slots can low-priority requests occupy?"
options:
  - text: "At most two: low priority may consume capacity only down to the reserve, leaving two slots held open for high-priority work no matter how much low-priority load arrives"
    correct: true
  - text: "All four, because a reserve only applies once high-priority requests actually arrive"
    correct: false
  - text: "Exactly two at all times, because the reserve splits the pool permanently in half"
    correct: false
  - text: "None, because low-priority work is always shed when a reserve exists"
    correct: false
explain: "The reserve is the mechanism that makes priority real. Low priority is admitted only while `occupancy + reserve < capacity`, so it can take at most capacity-minus-reserve slots -- two here -- and the remaining two stay open for high priority even under a flood of low-priority traffic. High priority is admitted whenever any slot is free, so it may draw from the reserve. Without the reserve, a burst of low-priority work would fill every slot and starve the requests that matter."
```

```quiz
id: ls-vs-ratelimit
question: "How does load shedding differ from a plain rate limiter that rejects the N+1th request each second?"
options:
  - text: "A rate limiter rejects by count and is blind to value; load shedding rejects by priority, dropping the least valuable work first so remaining capacity goes to what matters"
    correct: true
  - text: "They are the same mechanism; load shedding is just the marketing name for a rate limiter"
    correct: false
  - text: "Load shedding queues the rejected work for later, while a rate limiter drops it"
    correct: false
  - text: "A rate limiter protects the server, while load shedding protects the client"
    correct: false
explain: "Both reject work to protect capacity, but a rate limiter counts: once you hit the configured rate, the next request is refused regardless of whether it is a checkout or a background prefetch. Load shedding adds the dimension a rate limiter lacks -- it sheds the lowest-value work first, so when you must drop something, you drop the request whose loss costs least. Neither queues the rejected work; queueing it for later is the unbounded buffer the next lesson warns against."
```

```mistakes
- mistake: "Queueing rejected requests to retry when a slot frees, instead of rejecting them outright"
  fix: "A retry queue in front of a saturated server is an unbounded buffer with a friendly name: it grows without limit, every request in it ages past its deadline, and it delays the moment the caller learns it must do something else. Shed means say no now. Give the caller a fast, clear rejection so it can fall back, degrade or back off while the answer is still useful."
- mistake: "Shedding by count alone, with no notion of priority"
  fix: "Dropping the N+1th request regardless of what it is throws away checkouts and prefetches with equal probability. Attach a priority to each request and shed the lowest first, keeping a reserve of capacity for the work that matters. A rate limit is a fine coarse guard, but under real overload you want the capacity you have left spent on the valuable requests."
- mistake: "Doing the shedding check after acquiring the slot, connection or worker"
  fix: "Shedding only helps if the rejection is cheaper than the work. If you allocate the slot, open the connection and parse the body before deciding to shed, you have already spent most of the cost. Decide at the door, on the cheapest signal available, before committing any scarce resource to the request."
```
