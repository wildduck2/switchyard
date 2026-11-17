---
id: deadlines-across-calls
title: "Deadlines across calls"
summary: "A timeout bounds one call. A request that fans out across a chain of calls needs something stronger: a single deadline that every hop shares, so the whole request gives up together instead of each hop running its own private stopwatch. This lesson shows why per-call timeouts leak -- a downstream service happily does a full unit of work for a request the caller abandoned seconds ago -- and how an absolute deadline, propagated and shrinking at each hop, stops that wasted work and makes the chain fail as one. You build a two-hop chain with a slow leaf and capture, as an invariant, that the leaf is called under naive per-call timeouts and not called once the shared budget is already spent."
minutes: 32
objectives:
  - "Explain why a chain of per-call timeouts has an additive worst case and no shared notion of giving up"
  - "Define a deadline as an absolute point in time, and deadline propagation as passing a shrinking budget down the chain"
  - "Reproduce wasted downstream work: a leaf doing a full unit of work for a request the root already abandoned"
  - "Show a propagated deadline making the chain give up together, skipping a downstream call the budget can no longer afford"
  - "Capture leaf-called-under-naive and leaf-skipped-under-deadline as invariants and assert them, not the timings"
sources:
  - title: "Google SRE Book -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
  - title: "Release It!, 2nd edition -- Stability Patterns: Timeouts"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
resources:
  - title: "gRPC: Deadlines"
    url: https://grpc.io/docs/guides/deadlines/
    kind: docs
  - title: "Go: the context package"
    url: https://pkg.go.dev/context
    kind: reference
---

You have bounded a single call. Now look at what a single user request actually is in a service of
any size: not one call but a chain of them. The frontend calls the API, which calls the order
service, which calls inventory, which calls a cache and a database. A timeout on each of those calls,
chosen well, is necessary -- but it is not enough, and the way it is not enough is subtle, because
each timeout looks locally correct while the chain as a whole misbehaves.

The first problem is arithmetic. If every hop sets its own one-second timeout, the worst case for the
whole request is not one second -- it is the sum, one second per hop, because each hop starts its
clock fresh when the hop above finally calls it. A four-deep chain of one-second timeouts can keep a
user waiting four seconds, and nobody picked four seconds; it emerged from four people each picking
one. The deeper the chain, the worse the gap between the per-call number and the number the user
feels.

The second problem is worse, and it is wasted work. Suppose the frontend gives the API one second. The
API spends most of that second on its own slow step, then -- with the budget nearly gone -- calls the
order service, handing it a *fresh* one-second timeout. The frontend has already given up. It returned
an error to the user half a second ago. But the order service does not know that: it sees a brand-new
call with a full second, dispatches to inventory, which dispatches to the database, and the whole
subtree does a complete unit of work for a request whose answer no one is waiting for and no one will
read. On a healthy day that is merely wasteful. Under load -- exactly when you cannot spare the
capacity -- it is pouring work into a void while real requests queue behind it, which is one of the
mechanisms that turns a slowdown into a cascade.

```mermaid
sequenceDiagram
  participant U as User
  participant A as Root (1s timeout)
  participant B as Mid service
  participant C as Leaf (slow)
  U->>A: request
  A->>A: own slow step (~1s)
  A--xU: timeout fires, error returned
  Note over A: root has given up
  A->>B: ...but still dispatches (fresh 1s)
  B->>C: fresh 1s
  Note over C: does a full unit of work<br/>for a request nobody awaits
  C-->>B: result (discarded)
  B-->>A: result (discarded)
```

## A deadline is a point in time, not a duration

The fix is to stop thinking in durations and start thinking in a single shared point in time. A
**deadline** is an absolute instant -- "this request must be done by 12:00:00.500" -- decided once, at
the top of the chain, from the budget the user is willing to wait. It is then **propagated**: passed
down with every call, so every hop knows not "you have one second" but "you have until 12:00:00.500,
and it is now 12:00:00.200, so you have 300 ms left and shrinking." Each hop computes its remaining
budget as `deadline - now` and passes the same absolute deadline onward. Three things fall out of that
one change, and they are exactly the three problems above turned around:

- The worst case is the budget, not the sum. However deep the chain, every hop is racing the same
  clock, so the whole request is done -- succeeded or abandoned -- by the deadline. Depth no longer
  inflates the wait.
- The chain gives up *together*. When the deadline passes, every hop that checks it abandons at once.
  There is one moment of truth, shared, instead of a cascade of independent stopwatches.
- No hop starts work it cannot finish. A hop with 50 ms left does not dispatch a downstream call that
  typically needs 300 ms -- it fails immediately, because the budget is already spent. The wasted work
  disappears at its source.

This is not a niche idea; it is how production RPC systems are built. gRPC carries a deadline on every
call and a server checks it before doing expensive work; Go threads a `context.Context` with a
`Deadline` through every function in the request path, and cancelling or expiring it unwinds the whole
subtree. The absolute-time framing is deliberate: a duration restarts at every hop and so cannot be
shared, while an absolute instant means the same thing to everyone who holds it, regardless of how
long it took to arrive.

```mermaid
flowchart LR
  A["Root: deadline = now + 1000ms<br/>(absolute instant T)"] --> B["Mid: remaining = T - now<br/>300ms left -> call leaf with 300ms"]
  B --> C["Leaf: remaining = T - now<br/>50ms left, work needs 200ms<br/>-> skip, fail now"]
  C --> X["Chain gives up together;<br/>no work started that cannot finish"]
```

## Build the chain and watch the leaf

Build a slow leaf and a client. The leaf records every request it receives and then does a full unit
of work -- here, a 1.2-second sleep -- before answering. That record is how we will see wasted work:
if the leaf was hit, it did the work, whether or not anyone read the answer.

```console runnable
$ docker network create dnet
cca30d5cea3f4078776b7a4c5a9dc4940f880415a5d87c92fa27801d5d1b3321
$ docker run -d --name svc_c --network dnet nicolaka/netshoot:v0.13 sleep infinity
f4dad4beb6045b11fecf4e92e5e176d0cb8c007fd83cde62883fa5fb3fd47cc5
$ docker run -d --name app --network dnet nicolaka/netshoot:v0.13 sleep infinity
8114cd6556fd2ddb7ce39741c1e027be0f5361552f23d42bf9744bf95a2c3392
```

Write the leaf server into its container. It logs one line to `/tmp/hits` the instant a request
arrives, so the log counts work *started*, which is the thing we care about:

```sh runnable
docker exec -i svc_c sh -c 'cat > /leaf.py' <<'PY'
import http.server, time
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        with open("/tmp/hits", "a") as f:
            f.write("hit\n")
        time.sleep(1.2)
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"c-done\n")
    def log_message(self, *args):
        return
http.server.ThreadingHTTPServer(("", 80), H).serve_forever()
PY
docker exec -d svc_c python3 /leaf.py
```

Wait for the leaf to answer before going on -- a bounded poll, not a sleep:

```console runnable
$ wait-for --timeout 40 -- docker exec app curl -fsS http://svc_c/
```

### Naive: per-call timeouts leak work

Model the chain the naive way. The root gives the request a one-second budget. The middle hop spends
1.2 seconds on its own slow step -- already over budget -- and then, knowing nothing about the root's
deadline, calls the leaf with a *fresh* three-second timeout. Reset the leaf's log, run it, and count
the hits:

```console runnable
$ docker exec svc_c sh -c ': > /tmp/hits'
$ sleep 1.2
$ docker exec app curl -s -o /dev/null --max-time 3 http://svc_c/ || true
$ docker exec svc_c sh -c 'wc -l < /tmp/hits'
1
```

One hit. The leaf did a full 1.2 seconds of work. But the root abandoned this request at the
one-second mark, before the middle hop had even finished its own slow step -- so every bit of that
leaf work is for an answer no one is waiting for. The `sleep 1.2` here stands in for real accumulated
latency up the chain; the point is that a fresh per-call timeout at the bottom has no idea the top has
already quit.

### Deadline: give up together

Now the same chain with a propagated deadline. The root fixes an absolute instant -- one second from
now -- and that instant travels down. The middle hop spends its 1.2 seconds, then, before calling the
leaf, computes the remaining budget. It is negative: the deadline has passed. So the middle hop does
not call the leaf at all -- there is no point spending the leaf's capacity on a request that is already
dead. Reset the log, run it, and count:

```console runnable
$ docker exec svc_c sh -c ': > /tmp/hits'
$ deadline=$(( $(date +%s%3N) + 1000 ))
$ sleep 1.2
$ remaining=$(( deadline - $(date +%s%3N) ))
$ if [ "$remaining" -gt 0 ]; then docker exec app curl -s -o /dev/null --max-time "$(awk "BEGIN{print $remaining/1000}")" http://svc_c/ || true; else echo "deadline exceeded before leaf call -- skipping (remaining=${remaining}ms)"; fi
deadline exceeded before leaf call -- skipping (remaining=-722ms)
$ docker exec svc_c sh -c 'wc -l < /tmp/hits'
0
```

Zero hits. The deadline was already spent by the time the middle hop was ready to call the leaf, so it
skipped the call and failed immediately. The leaf did no work for a request nobody awaited, and the
whole chain gave up at the same moment -- the one the root decided on. That is the entire difference
between a timeout and a deadline: the timeout bounds a call, the deadline bounds the request.

For contrast, when the budget is generous the propagated deadline does *not* get in the way. Give the
request five seconds; after the 1.2-second middle hop there is still plenty left, so the leaf is called
with the shrunk-but-ample remainder and answers normally:

```console runnable
$ docker exec svc_c sh -c ': > /tmp/hits'
$ deadline=$(( $(date +%s%3N) + 5000 ))
$ sleep 1.2
$ remaining=$(( deadline - $(date +%s%3N) ))
$ if [ "$remaining" -gt 0 ]; then docker exec app curl -s -o /dev/null --max-time "$(awk "BEGIN{print $remaining/1000}")" http://svc_c/ || true; fi
$ docker exec svc_c sh -c 'wc -l < /tmp/hits'
1
```

One hit, legitimately: there was budget, the leaf was called within it, and the work was wanted. A
propagated deadline suppresses only the work that could never have paid off.

## Assert the invariants, not the timings

The 1.2-second step and the one-second budget are chosen so the relationship holds on any machine: the
middle hop always overruns the one-second budget, so under naive per-call timeouts the leaf is *always*
hit, and under a propagated deadline the remaining budget is *always* negative, so the leaf is *never*
hit. Those are the invariants -- leaf called vs leaf skipped -- and they do not mention a specific
time. Capture each, guarded by the hit count, and assert.

```console runnable
$ docker exec svc_c sh -c ': > /tmp/hits'
$ sleep 1.2
$ docker exec app curl -s -o /dev/null --max-time 3 http://svc_c/ || true
$ h=$(docker exec svc_c sh -c 'wc -l < /tmp/hits' | tr -d ' ') ; [ "$h" -gt 0 ] && cap deadline result=naive_called_leaf || cap deadline result=naive_skipped_leaf
$ docker exec svc_c sh -c ': > /tmp/hits'
$ deadline=$(( $(date +%s%3N) + 1000 )) ; sleep 1.2 ; remaining=$(( deadline - $(date +%s%3N) ))
$ if [ "$remaining" -gt 0 ]; then docker exec app curl -s -o /dev/null --max-time "$(awk "BEGIN{print $remaining/1000}")" http://svc_c/ || true; fi
$ h=$(docker exec svc_c sh -c 'wc -l < /tmp/hits' | tr -d ' ') ; [ "$h" -gt 0 ] && cap deadline result=budget_called_leaf || cap deadline result=budget_skipped_leaf
```

```console runnable
$ assert-evidence deadline --where result=naive_called_leaf
assert-evidence ok: event=deadline where=result=naive_called_leaf matches=1
$ assert-evidence deadline --where result=budget_skipped_leaf
assert-evidence ok: event=deadline where=result=budget_skipped_leaf matches=1
```

The first assertion is the wasted work under per-call timeouts; the second is the propagated deadline
suppressing it. Neither names a millisecond, so both hold on any box. Tear down:

```console runnable
$ docker rm -f svc_c app
svc_c
app
$ docker network rm dnet
dnet
```

```quiz
id: dl-additive
question: "Every hop in a four-deep call chain sets its own fresh 1-second timeout. In the worst case, how long can the user wait, and why?"
options:
  - text: "Up to 4 seconds -- each hop starts its own clock when the hop above finally calls it, so the per-call timeouts add up, and nobody actually chose 4 seconds"
    correct: true
  - text: "1 second, because the top-level timeout caps the whole chain"
    correct: false
  - text: "1 second, because the timeouts run in parallel"
    correct: false
  - text: "Unbounded, because per-call timeouts never compose"
    correct: false
explain: "A per-call timeout is local: each hop's clock begins when it is called, not when the request entered the system, so a chain of four independent 1-second timeouts has a 4-second worst case. The number the user feels is the sum, and it emerged from four people each making a locally reasonable choice. A single shared deadline fixes this by making every hop race the same absolute clock, so the whole request is bounded by the budget regardless of depth."
```

```quiz
id: dl-wasted-work
question: "The root abandoned a request at its 1-second timeout, but the leaf service still did a full unit of work for it. How did that happen with per-call timeouts, and why does a propagated deadline prevent it?"
options:
  - text: "The leaf received a fresh timeout and had no idea the root had quit; a propagated deadline lets each hop see the budget is spent and skip the downstream call entirely"
    correct: true
  - text: "The leaf was slow; a propagated deadline makes the leaf faster"
    correct: false
  - text: "The root's timeout was too short; a propagated deadline just makes every timeout longer"
    correct: false
  - text: "The leaf cached the result, so a deadline invalidates the cache"
    correct: false
explain: "With per-call timeouts the deadline information never travels, so a downstream hop sees only a brand-new call with a brand-new budget and does the work even though the request is already dead at the top. Propagating an absolute deadline lets every hop compute remaining = deadline - now and refuse to start work the budget cannot cover -- so the leaf is never even called once the budget is spent. The deadline does not make anything faster; it stops effort being spent on answers no one will read, which matters most under load."
```

```quiz
id: dl-absolute
question: "Why is a deadline expressed as an absolute point in time (an instant) rather than a duration (a number of milliseconds)?"
options:
  - text: "An absolute instant means the same thing to every hop no matter how long it took to arrive, so the budget shrinks correctly as it propagates; a duration restarts at each hop and cannot be shared"
    correct: true
  - text: "Absolute times are cheaper to serialize than integers"
    correct: false
  - text: "Durations cannot be negative, so they cannot express an expired budget"
    correct: false
  - text: "There is no difference; the two are interchangeable in a chain"
    correct: false
explain: "If each hop received a duration, it would naturally treat it as 'you have this long starting now,' which is exactly the per-call behaviour that adds up and leaks work. An absolute instant -- finish by T -- is invariant under propagation: a hop that receives it computes its own remaining budget as T minus the current time, which is automatically smaller the later the call arrives, and passes the same T onward. Everyone shares one clock. This is why gRPC deadlines and Go's context both carry an absolute deadline rather than a countdown."
```

## Practice

```task
id: dl-propagate-or-leak
title: "Propagate a deadline and stop the wasted work"
goal: |
  The setup has built a network `dnet`, a slow leaf service `svc_c` that logs every request it
  receives to `/tmp/hits` and then works for 1.2 seconds, and a client `app`. The leaf is reachable.

  Model a two-hop chain two ways and capture, in `/tmp/evidence.jsonl` with `cap`, whether the leaf
  was called in each -- guarded by the real hit count, not by timing.

  1. Naive per-call timeouts: reset the log (`docker exec svc_c sh -c ': > /tmp/hits'`), spend the
     middle hop's own latency (`sleep 1.2`, which overruns a 1-second request budget), then call
     `http://svc_c/` from `app` with a fresh `--max-time 3`. Count the hits. If the leaf was hit
     (`> 0`), `cap deadline result=naive_called_leaf`; otherwise `cap deadline result=naive_skipped_leaf`.
  2. Propagated deadline: reset the log, fix an absolute deadline of now + 1000 ms
     (`deadline=$(( $(date +%s%3N) + 1000 ))`), spend the middle hop's `sleep 1.2`, then compute
     `remaining=$(( deadline - $(date +%s%3N) ))`. Only call the leaf if `remaining` is greater than 0;
     otherwise skip it. Count the hits. If the leaf was hit, `cap deadline result=budget_called_leaf`;
     otherwise `cap deadline result=budget_skipped_leaf`.

  Whether the leaf was hit is the invariant; capture it from the log rather than letting a check race
  the chain.
hints:
  - "The middle hop's `sleep 1.2` always overruns the 1-second budget, so under naive timeouts the leaf is always called, and under the deadline `remaining` is always negative so it is skipped."
  - "Count hits with `h=$(docker exec svc_c sh -c 'wc -l < /tmp/hits' | tr -d ' ')` and branch with `[ \"$h\" -gt 0 ]`."
  - "Compute the deadline and remaining in milliseconds with `date +%s%3N`; guard the leaf call with `if [ \"$remaining\" -gt 0 ]; then ... ; fi`."
  - "Reset `/tmp/hits` with `docker exec svc_c sh -c ': > /tmp/hits'` before each of the two runs so the counts do not mix."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f svc_c app >/dev/null 2>&1 || true
  docker network rm dnet >/dev/null 2>&1 || true
  docker network create dnet >/dev/null
  docker run -d --name svc_c --network dnet nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker run -d --name app --network dnet nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker exec -i svc_c sh -c 'cat > /leaf.py' <<'PY'
  import http.server, time
  class H(http.server.BaseHTTPRequestHandler):
      def do_GET(self):
          with open("/tmp/hits", "a") as f:
              f.write("hit\n")
          time.sleep(1.2)
          self.send_response(200)
          self.end_headers()
          self.wfile.write(b"c-done\n")
      def log_message(self, *args):
          return
  http.server.ThreadingHTTPServer(("", 80), H).serve_forever()
  PY
  docker exec -d svc_c python3 /leaf.py
  wait-for --timeout 40 -- docker exec app curl -fsS http://svc_c/
checks:
  - name: "Under naive per-call timeouts the leaf was called for an abandoned request"
    run: assert-evidence deadline --where result=naive_called_leaf >/dev/null && echo OK
    expect: "OK"
  - name: "Under a propagated deadline the leaf was skipped"
    run: assert-evidence deadline --where result=budget_skipped_leaf >/dev/null && echo OK
    expect: "OK"
solution: |
  docker exec svc_c sh -c ': > /tmp/hits'
  sleep 1.2
  docker exec app curl -s -o /dev/null --max-time 3 http://svc_c/ || true
  h=$(docker exec svc_c sh -c 'wc -l < /tmp/hits' | tr -d ' ') ; [ "$h" -gt 0 ] && cap deadline result=naive_called_leaf || cap deadline result=naive_skipped_leaf
  docker exec svc_c sh -c ': > /tmp/hits'
  deadline=$(( $(date +%s%3N) + 1000 ))
  sleep 1.2
  remaining=$(( deadline - $(date +%s%3N) ))
  if [ "$remaining" -gt 0 ]; then docker exec app curl -s -o /dev/null --max-time "$(awk "BEGIN{print $remaining/1000}")" http://svc_c/ || true; fi
  h=$(docker exec svc_c sh -c 'wc -l < /tmp/hits' | tr -d ' ') ; [ "$h" -gt 0 ] && cap deadline result=budget_called_leaf || cap deadline result=budget_skipped_leaf
```

A timeout bounds a call; a deadline bounds a request. Once you see a user request as a chain, the
timeout you set on each hop stops being the whole story -- it stops the local hang, but it lets the
chain inflate its wait with depth and pour work into requests that have already failed at the top. A
single absolute deadline, decided once and propagated with a shrinking budget, fixes both: the request
is done by the budget whatever its depth, and no hop spends effort it cannot afford. This is the last
piece of the timeout story and the foundation for the next modules -- retries, circuit breakers and
bulkheads all assume a request that knows when it is out of time and gives up as one.
</content>
