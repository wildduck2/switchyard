---
id: the-circuit-breaker
title: "The circuit breaker"
summary: "A timeout stops one call from hanging forever, but it does nothing to stop the thousand calls behind it from lining up to pay that same timeout into a dependency that cannot answer. That queue of doomed, waiting calls is how a single failing dependency drags its callers down with it. A circuit breaker is the piece that notices the dependency is failing and stops calling it -- it trips, and from then on every call fails instantly instead of waiting. This lesson builds a minimal breaker, trips it on a dependency you black-hole with netsim, and proves on captured evidence that it capped the number of calls that ever reached the dead dependency."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Explain why timeouts alone do not stop a failing dependency from exhausting its callers"
  - "Describe the circuit breaker's closed and open states and what fail fast buys the caller"
  - "Trip a breaker on a black-holed dependency and show it reject calls instead of waiting on them"
  - "Capture each call's outcome and assert the invariant that the breaker capped the calls reaching the dead dependency"
sources:
  - title: "Release It! 2nd ed -- Stability Patterns: Circuit Breaker"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
resources:
  - title: "Martin Fowler -- CircuitBreaker"
    url: https://martinfowler.com/bliki/CircuitBreaker.html
    kind: article
    note: "The state machine in one page, with the counters and the half-open probe drawn out."
---

The timeouts lesson taught you to put a bound on every call so that one stalled dependency cannot hang
one request forever. That is necessary and it is not enough. A timeout protects a single call. It does
nothing about the second call, or the two hundredth, which walk up to the same dead dependency and wait
out the same timeout, one after another, each one holding a thread and a connection for the whole two
or three seconds it takes to learn what the first call already learned: this dependency is not
answering.

That queue is the failure. A web server has a finite pool of worker threads. When a dependency slows to
a timeout, every request that needs it parks a worker for the full timeout, and under any real traffic
the pool fills with workers all blocked on the same dead dependency. Now requests that have *nothing to
do with that dependency* cannot get a worker either, because the workers are all waiting. The failure
of one downstream service has become the failure of the entire server. This is the cascade that
*Release It!* names, and a per-call timeout does not prevent it -- it only sets how long each doomed
worker waits before freeing up, which under enough load is not fast enough to matter.

```mermaid
flowchart TB
  subgraph nb["No breaker: every call pays the timeout"]
    R1[request 1] --> T1[wait 2s, fail]
    R2[request 2] --> T2[wait 2s, fail]
    R3[request N] --> T3[wait 2s, fail]
    T1 --> X[workers pile up<br/>on the dead dependency]
    T2 --> X
    T3 --> X
    X --> C[caller's thread pool<br/>exhausted: whole server down]
  end
```

The fix is to stop making calls that you have good reason to believe will fail. If the last several
calls to a dependency all failed, the next one almost certainly will too, so there is no point waiting
on it -- you should fail immediately and free the worker to do something useful, or to return a
degraded answer, or simply to say no quickly instead of hanging. That is the whole idea of a **circuit
breaker**, and the name is borrowed on purpose. The breaker in your house does not protect the faulty
appliance; it protects the *wiring* from the faulty appliance, by cutting the circuit so the fault
cannot burn the house down. A software circuit breaker protects the *caller* from a faulty dependency,
by cutting the calls so the dependency's failure cannot exhaust the caller.

## Closed, and open

A breaker wraps the call to a dependency and keeps a little state. In the normal state it is **closed**:
calls pass straight through to the dependency, and the breaker just counts how many of them fail in a
row. A success resets the count. As long as the dependency is healthy the breaker is invisible -- it
adds a counter check and nothing else.

When the failure count crosses a threshold -- say three consecutive failures -- the breaker **trips** to
the **open** state. Open means: do not call the dependency at all. Every call that arrives while the
breaker is open is rejected immediately, in microseconds, without touching the network. This is **failing
fast**, and it is the point of the whole pattern. The caller gets an error right away instead of waiting
out a timeout, so its worker is freed at once instead of in two seconds; the dependency stops receiving
a flood of calls it cannot serve, which gives it room to recover; and the caller can do something sane
with the fast failure -- return a cached value, a default, or a clean error -- instead of leaving the user
staring at a spinner.

```mermaid
stateDiagram-v2
  [*] --> Closed
  Closed --> Closed: call succeeds<br/>(reset count)
  Closed --> Closed: call fails<br/>(count < threshold)
  Closed --> Open: failures reach threshold<br/>(trip)
  Open --> Open: call rejected instantly<br/>(fail fast, no network)
```

The open state in this lesson has no way out -- once tripped, it rejects forever. That is deliberately
incomplete: a breaker that never recovers is useless in production, because dependencies do come back.
The next lesson adds the half-open probe that lets a breaker test the water and close again when the
dependency returns. For now, hold the two states and the one transition, because the thing worth seeing
first is what tripping actually buys you.

## A breaker you can read

Here is a circuit breaker small enough to read in one sitting. It is a shell script so there is nothing
hidden: it keeps its state in a directory, runs the wrapped command only when closed, counts failures,
and trips. Write it into the lab:

```console runnable
$ mkdir -p /home/learner/lab/resilience/cb
$ cat > /home/learner/lab/resilience/cb/brk <<'EOF'
#!/bin/sh
# brk <dir> <threshold> -- <command...>
# A minimal circuit breaker: state is closed or open, kept in <dir>.
dir=$1; threshold=$2; shift 2
[ "${1:-}" = "--" ] && shift
mkdir -p "$dir"
state=$(cat "$dir/state" 2>/dev/null || echo closed)
fails=$(cat "$dir/fails" 2>/dev/null || echo 0)

if [ "$state" = open ]; then
  echo reject            # open: fail fast, never touch the dependency
  exit 2
fi

if "$@" >/dev/null 2>&1; then
  echo 0 > "$dir/fails"  # success resets the streak
  echo ok
  exit 0
fi

fails=$((fails + 1))
echo "$fails" > "$dir/fails"
if [ "$fails" -ge "$threshold" ]; then
  echo open > "$dir/state"
  echo trip              # the failure that crossed the threshold
  exit 1
fi
echo fail
exit 1
EOF
$ chmod +x /home/learner/lab/resilience/cb/brk
```

Three exit codes carry the whole story: `0` the call succeeded, `1` the breaker was closed and the real
call failed, `2` the breaker was open and rejected the call without making it. The word on stdout --
`ok`, `fail`, `trip`, `reject` -- says the same thing for a human.

## A dependency that goes dark

Stand up a dependency and a caller on a network of their own, both on the `nicolaka/netshoot` image
because it carries `tc`, `iptables` and `wget`, and both with `--cap-add NET_ADMIN` so `netsim` can cut
the link between them. The dependency serves a tiny `/health` over the busybox HTTP server:

```console runnable
$ docker network create cbnet
e17dc6ce00b1bd0deeb9177ee365d0fe9ba66009279e7421582c66dfc5b84212
$ docker run -d --name dep    --network cbnet --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo ok > health; apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
85c68420612acc937ef7203305486724b0591f71128e554186d96c17c84b525f
$ docker run -d --name caller --network cbnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
8a66892e7de17d68d5eda28366feedcffb159d57f855a7b1a326ce07615d5725
```

Do not sleep and hope; **wait for readiness** with a bounded poll:

```console runnable
$ wait-for --timeout 30 -- docker exec caller wget -q -T 2 -O- http://dep/health
```

With the link intact, the breaker is closed and a call just works:

```console runnable
$ /home/learner/lab/resilience/cb/brk /home/learner/lab/resilience/cb/state 3 -- \
    docker exec caller wget -q -T 2 -O- http://dep/health
ok
```

Now black-hole the dependency. `netsim partition` drops traffic both ways between `caller` and `dep`, so
every request from the caller leaves and nothing comes back -- the dependency is not dead, it is
*unreachable*, which from the caller's side is the same slow silence a dead dependency gives:

```console runnable
$ netsim partition caller dep
netsim: partitioned caller<->dep
```

## Watch the timeout pile up, then stop

With a fresh breaker and the link cut, time three calls in a row. Each one waits out the full two-second
`wget` timeout before the breaker records a failure -- this is the queue of doomed waiting calls, made
visible one at a time (in a real server these three would be three workers blocked at once):

```console runnable
$ rm -rf /home/learner/lab/resilience/cb/state
$ for i in 1 2 3; do \
    t0=$(date +%s); \
    /home/learner/lab/resilience/cb/brk /home/learner/lab/resilience/cb/state 3 -- \
      docker exec caller wget -q -T 2 -O- http://dep/health; \
    echo "  call $i took $(( $(date +%s) - t0 ))s"; \
  done
fail
  call 1 took 2s
fail
  call 2 took 2s
trip
  call 3 took 2s
```

The third failure crosses the threshold and the breaker trips. Every call after that is rejected
instantly -- no `wget`, no timeout, no network at all:

```console runnable
$ for i in 4 5 6; do \
    t0=$(date +%s); \
    /home/learner/lab/resilience/cb/brk /home/learner/lab/resilience/cb/state 3 -- \
      docker exec caller wget -q -T 2 -O- http://dep/health; \
    echo "  call $i took $(( $(date +%s) - t0 ))s"; \
  done
reject
  call 4 took 0s
reject
  call 5 took 0s
reject
  call 6 took 0s
```

That is the difference the breaker makes, in one screen. Before it trips, each call costs two seconds
and a worker. After it trips, each call costs nothing and returns at once. The dependency is just as
unreachable as before; what changed is that the caller stopped throwing itself at it. The exact
milliseconds vary with the box, but the shape never does: a bounded number of slow failures, then a wall
of instant rejections.

```mermaid
sequenceDiagram
  participant D as driver
  participant B as breaker
  participant Dep as dep (black-holed)
  D->>B: call 1
  B->>Dep: wget (2s timeout)
  Dep--xB: silence
  Note over B: fail 1
  D->>B: call 3
  B->>Dep: wget (2s timeout)
  Dep--xB: silence
  Note over B: fail 3 -> trip, state=open
  D->>B: call 4
  Note over B: open: reject (no network)
  B-->>D: reject (instant)
```

## Assert on the capture, not the clock

How long a call takes *right now* is a value that depends on the box and the moment, so you never grade
on it. What you grade on is the **invariant** the breaker guarantees: once it is open, it stops calling
the dependency, so the number of calls that ever reach a dead dependency is capped at the threshold, no
matter how many calls arrive. Capture each call's outcome as it happens -- whether it reached the
dependency or was rejected -- and assert that invariant over the record.

The practice task drives the breaker against the black-holed dependency and captures, for each call,
whether it actually `reached` the dependency (a real attempt) or was rejected by an open breaker. Then it
asserts the invariant: exactly three calls reached the dead dependency (the threshold), and the rest were
rejected fast.

```task
id: cb-trip-and-fail-fast
title: "Trip the breaker and cap the calls that reach a dead dependency"
goal: |
  The setup has built a docker network `cbnet` with a dependency `dep` serving `/health`, a caller
  `caller`, and the breaker script at `/home/learner/lab/resilience/cb/brk`. Both containers carry
  `--cap-add NET_ADMIN`. The evidence file `/tmp/evidence.jsonl` has been truncated.

  Work in `/home/learner/lab/resilience/cb`. Reproduce the trip and capture it:

  1. Remove any old breaker state directory so the breaker starts closed:
     `rm -rf /home/learner/lab/resilience/cb/state`.
  2. Black-hole the dependency: cut the link between `caller` and `dep` with `netsim partition`.
  3. Make eight calls through the breaker with a threshold of 3, each call being
     `brk /home/learner/lab/resilience/cb/state 3 -- docker exec caller wget -q -T 2 -O- http://dep/health`.
     For each call, read its exit code and capture the event `call`: if the exit code is 2 the breaker
     rejected it, so capture `reached=0 ok=0`; otherwise the call reached the dependency, so capture
     `reached=1` with `ok=1` on success (exit 0) or `ok=0` on failure.
  4. Heal the link again with `netsim heal`.

  The outcome of each call is transient, so capture it with `cap` rather than leaving the checks to
  race the live breaker.
folder: /home/learner/lab/resilience/cb
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f dep caller >/dev/null 2>&1
  docker network rm cbnet >/dev/null 2>&1
  docker network create cbnet >/dev/null
  docker run -d --name dep --network cbnet --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo ok > health; apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
  docker run -d --name caller --network cbnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  mkdir -p /home/learner/lab/resilience/cb
  cat > /home/learner/lab/resilience/cb/brk <<'BRK'
  #!/bin/sh
  dir=$1; threshold=$2; shift 2
  [ "${1:-}" = "--" ] && shift
  mkdir -p "$dir"
  state=$(cat "$dir/state" 2>/dev/null || echo closed)
  fails=$(cat "$dir/fails" 2>/dev/null || echo 0)
  if [ "$state" = open ]; then echo reject; exit 2; fi
  if "$@" >/dev/null 2>&1; then echo 0 > "$dir/fails"; echo ok; exit 0; fi
  fails=$((fails + 1)); echo "$fails" > "$dir/fails"
  if [ "$fails" -ge "$threshold" ]; then echo open > "$dir/state"; echo trip; exit 1; fi
  echo fail; exit 1
  BRK
  chmod +x /home/learner/lab/resilience/cb/brk
  rm -rf /home/learner/lab/resilience/cb/state
  wait-for --timeout 30 -- docker exec caller wget -q -T 2 -O- http://dep/health
hints:
  - "`netsim partition caller dep` cuts both directions; a `wget -T 2` from the caller then waits two seconds and fails."
  - "Run the breaker, save its exit code immediately with `rc=$?`, then branch on `[ \"$rc\" -eq 2 ]` for the reject case."
  - "With threshold 3, calls 1 and 2 fail (reached=1 ok=0), call 3 trips (reached=1 ok=0), and calls 4-8 are rejected (reached=0)."
  - "`assert-evidence call --where reached=1 --count 3` is the invariant: exactly the threshold-many calls ever touched the dead dependency."
checks:
  - name: "Exactly three calls reached the dead dependency -- the breaker capped it at the threshold"
    run: assert-evidence call --where reached=1 --count 3 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The reached calls all failed, since the dependency was black-holed"
    run: assert-evidence call --where ok=1 --count 0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "At least one call was rejected fast by the open breaker"
    run: assert-evidence call --where reached=0 --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The breaker ended up open"
    run: cd /home/learner/lab/resilience/cb && test -f state/state && cat state/state
    expect: open
solution: |
  cd /home/learner/lab/resilience/cb
  rm -rf state
  netsim partition caller dep
  for i in 1 2 3 4 5 6 7 8; do
    brk=/home/learner/lab/resilience/cb/brk
    "$brk" /home/learner/lab/resilience/cb/state 3 -- docker exec caller wget -q -T 2 -O- http://dep/health >/dev/null 2>&1
    rc=$?
    if [ "$rc" -eq 2 ]; then cap call reached=0 ok=0
    elif [ "$rc" -eq 0 ]; then cap call reached=1 ok=1
    else cap call reached=1 ok=0
    fi
  done
  netsim heal caller dep
```

Tidy up the containers and the network:

```console runnable
$ docker rm -f dep caller
dep
caller
$ docker network rm cbnet
cbnet
```

A circuit breaker is not a clever algorithm; it is a counter and a rule. The counter watches the failures,
the rule says *stop calling a thing that keeps failing*, and the payoff is that a failing dependency can
no longer exhaust its callers by making them wait. What this breaker cannot yet do is come back: it is
stuck open the moment it trips, which would turn a two-minute dependency blip into a permanent outage of
its own. The next lesson fixes that with the half-open state -- the breaker's way of knocking on the door
to ask whether the dependency has recovered, without opening the floodgates to find out.

```quiz
id: cb-why-not-timeout
question: "You already put a two-second timeout on every call to a dependency. Why does the dependency going dark still threaten to take your server down?"
options:
  - text: "A timeout bounds one call, but every request that needs the dead dependency still parks a worker for the full timeout; under load the worker pool fills with calls all waiting on the same dead dependency, and requests that need nothing from it can no longer get a worker either"
    correct: true
  - text: "Timeouts are disabled automatically when a dependency is unreachable, so the calls hang forever anyway"
    correct: false
  - text: "The timeout makes each call fail faster, which increases the request rate and overloads the dependency"
    correct: false
  - text: "A timeout only applies to the first call; subsequent calls to the same host reuse the connection and have no timeout"
    correct: false
explain: "A per-call timeout sets how long a doomed call waits before giving up, not whether it is made. With a dead dependency, every request that touches it still spends the full timeout holding a worker and a connection. Under real traffic the pool saturates with workers all blocked on the same dependency, and the server can no longer serve requests that have nothing to do with it. That is the cascade a timeout alone does not stop, and the gap a circuit breaker fills by not making the call at all."
```

```quiz
id: cb-states
question: "In the closed and open model, what happens to a call that arrives while the breaker is open?"
options:
  - text: "It is rejected immediately, without any network call, so the caller gets a fast failure and its worker is freed at once"
    correct: true
  - text: "It is sent to the dependency anyway, but with a shorter timeout"
    correct: false
  - text: "It is queued until the dependency recovers, then sent"
    correct: false
  - text: "It succeeds, because the open state means the breaker has repaired the dependency"
    correct: false
explain: "Open means do not call the dependency. The breaker returns a failure in microseconds instead of waiting out a timeout, which is the whole point -- the caller's worker is freed immediately, the dependency stops being flooded with calls it cannot serve, and the caller can fall back to a default or a clean error. A breaker does nothing to repair the dependency; it protects the caller from it, the way a house breaker protects the wiring rather than the faulty appliance."
```

```quiz
id: cb-invariant
question: "The lab captures each call's outcome and asserts `assert-evidence call --where reached=1 --count 3` rather than measuring how fast the rejected calls returned. Why?"
options:
  - text: "How fast a call returns is a value that varies with the box and the moment, while the number of calls that reach a dead dependency is an invariant the breaker guarantees -- capped at the threshold no matter how many calls arrive"
    correct: true
  - text: "assert-evidence cannot measure time, so the latency has to be ignored"
    correct: false
  - text: "The rejected calls actually do reach the dependency, so counting them would double-count"
    correct: false
  - text: "Counting is faster to run than timing, which keeps the check under its deadline"
    correct: false
explain: "Grading on a latency would tie the check to one run's accidents and usually means reading the live system, which is a race. The breaker's promise is structural: once open, it stops calling the dependency, so exactly threshold-many calls ever reach it and every later call is rejected. That count is the same every run regardless of timing, which is what makes it a sound thing to assert -- an invariant over the capture, never a value read from a live race."
```
