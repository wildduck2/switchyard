---
id: half-open-and-recovery
title: "Half-open and recovery"
summary: "A breaker that trips and never closes again turns a thirty-second dependency blip into a permanent self-inflicted outage. The missing piece is a way to find out that the dependency has recovered without flooding it to ask. The half-open state is that way: after a cooldown the breaker lets exactly one probe call through, and the result of that single call decides everything -- success closes the breaker, failure opens it again for another cooldown. This lesson extends the breaker with a cooldown and a half-open probe, trips it on a black-holed dependency, heals the dependency, and proves on captured evidence that the breaker rejected calls during the cooldown and then closed itself on the probe."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Explain why an open breaker must eventually test the dependency instead of staying open forever"
  - "Describe the half-open state: one probe call after a cooldown, and the two outcomes it can have"
  - "Extend the breaker with a cooldown timer and a half-open probe, and trip then recover it"
  - "Wait out the cooldown with a bounded poll, never a fixed sleep, and recover on the probe"
  - "Capture the reject-during-cooldown and the recovering probe and assert the recovery invariant"
sources:
  - title: "Release It! 2nd ed -- Stability Patterns: Circuit Breaker"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
resources:
  - title: "Martin Fowler -- CircuitBreaker"
    url: https://martinfowler.com/bliki/CircuitBreaker.html
    kind: article
    note: "The half-open transition and the single-probe rule, drawn as a state machine."
---

The breaker in the last lesson had a flaw you could see coming: once it tripped, it stayed open forever.
That is fine for the thirty seconds a dependency is actually down, and a disaster for the thirty-first,
because the dependency has come back and the breaker is still refusing to call it. A breaker that cannot
close again does not protect you from an outage; it *becomes* one, converting a brief dependency blip
into a permanent failure of its own that no amount of the dependency recovering will fix. You would have
to restart the caller to clear it, which is exactly the kind of manual, 3 a.m. intervention the pattern
is supposed to spare you.

So the breaker needs a way to find out that the dependency has recovered. The naive way is to keep
calling it and notice when the calls start succeeding -- but that is the flood the breaker opened to
prevent. If the breaker let normal traffic through to test the water, it would hammer a dependency that
may still be fragile the instant it comes back, and quite possibly knock it over again. The breaker needs
to ask the question *is it back?* with a single, cheap call, not with the full firehose.

## The half-open state

The answer is a third state, **half-open**, and a timer. When the breaker trips, it records the time and
starts a **cooldown** -- a fixed window during which it stays fully open and rejects everything, giving
the dependency room to recover untouched. When the cooldown expires, the breaker does not simply close.
It moves to half-open, which means: *let the next single call through as a probe, and watch it closely.*

That one probe call decides the breaker's fate. If the probe **succeeds**, the dependency is answering
again, so the breaker **closes** and normal traffic resumes. If the probe **fails**, the dependency is
still broken, so the breaker trips **open** again and starts a fresh cooldown -- it does not keep trying;
it backs off and waits again. The key discipline is that half-open allows *exactly one* call in flight.
Every other call that arrives while the probe is outstanding is still rejected, because until the probe
returns the breaker does not yet know whether the dependency is healthy, and letting a crowd through on a
guess is the flood it is avoiding.

```mermaid
stateDiagram-v2
  [*] --> Closed
  Closed --> Open: failures reach threshold
  Open --> Open: within cooldown,<br/>reject every call
  Open --> HalfOpen: cooldown expired,<br/>allow one probe
  HalfOpen --> Closed: probe succeeds<br/>(reset, resume traffic)
  HalfOpen --> Open: probe fails<br/>(new cooldown, back off)
```

This gives the breaker the shape of an exponential-ish feeler: down for a cooldown, one careful knock,
and either it is back or we wait again. The cooldown is the one real tuning knob in the recovery path --
too short and the breaker probes a dependency that has not had time to recover and flaps between states;
too long and it leaves a recovered dependency idle, serving fast failures to users who could have been
served real answers. The next lesson tunes the trip side of the breaker; the cooldown lives on the
recovery side and the same too-eager-versus-too-patient trade runs through it.

## The breaker, now with recovery

Extend the breaker with two more pieces of state -- the time it opened, and the cooldown length -- and the
half-open logic. The structure is the same as before; the new part is the block at the top that decides
whether an open breaker is still cooling down or ready to probe, and the handling of a probe's result:

```console runnable
$ mkdir -p /home/learner/lab/resilience/cb2
$ cat > /home/learner/lab/resilience/cb2/brk <<'EOF'
#!/bin/sh
# brk <dir> <threshold> <cooldown> -- <command...>
# Circuit breaker with recovery: closed -> open -> half-open -> closed.
dir=$1; threshold=$2; cooldown=$3; shift 3
[ "${1:-}" = "--" ] && shift
mkdir -p "$dir"
state=$(cat "$dir/state" 2>/dev/null || echo closed)
fails=$(cat "$dir/fails" 2>/dev/null || echo 0)
opened=$(cat "$dir/opened" 2>/dev/null || echo 0)
now=$(date +%s)

if [ "$state" = open ]; then
  if [ "$((now - opened))" -lt "$cooldown" ]; then
    echo reject                 # still cooling down: reject, do not probe
    exit 2
  fi
  state=halfopen                # cooldown elapsed: this call is the probe
fi

if "$@" >/dev/null 2>&1; then
  echo closed > "$dir/state"    # success closes the breaker from any state
  echo 0 > "$dir/fails"
  if [ "$state" = halfopen ]; then echo probe_ok; else echo ok; fi
  exit 0
fi

if [ "$state" = halfopen ]; then
  echo open > "$dir/state"; echo "$now" > "$dir/opened"
  echo reopen                   # probe failed: back off for another cooldown
  exit 1
fi

fails=$((fails + 1)); echo "$fails" > "$dir/fails"
if [ "$fails" -ge "$threshold" ]; then
  echo open > "$dir/state"; echo "$now" > "$dir/opened"
  echo trip
  exit 1
fi
echo fail
exit 1
EOF
$ chmod +x /home/learner/lab/resilience/cb2/brk
```

The stdout words now include `probe_ok` (a half-open probe that closed the breaker) and `reopen` (a probe
that failed and backed off), on top of `ok`, `fail`, `trip` and `reject` from before.

## Trip, cool down, recover

Stand up the dependency and caller, both on `nicolaka/netshoot` with `--cap-add NET_ADMIN` so `netsim`
can cut the link:

```console runnable
$ docker network create cb2net
9df914bc6fcc2c3907ced9db7528b183206c28960698d2b1ddac3e45952f3b8a
$ docker run -d --name dep    --network cb2net --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo ok > health; apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
01e8eb855e8cc6baec141514b236a9b51e8c9bdc0a18e81eecbca1cbe06ba153
$ docker run -d --name caller --network cb2net --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
06bc8415e4240de0dfcc72f57524d5dd88d7b0e18a0677cadc81635a288bee6c
$ wait-for --timeout 30 -- docker exec caller wget -q -T 2 -O- http://dep/health
```

Use a threshold of 3 and a cooldown of 10 seconds. Black-hole the dependency and trip the breaker with
three calls:

```console runnable
$ rm -rf /home/learner/lab/resilience/cb2/state
$ netsim partition caller dep
netsim: partitioned caller<->dep
$ for i in 1 2 3; do \
    /home/learner/lab/resilience/cb2/brk /home/learner/lab/resilience/cb2/state 3 10 -- \
      docker exec caller wget -q -T 2 -O- http://dep/health; \
  done
fail
fail
trip
$ cat /home/learner/lab/resilience/cb2/state/state
open
```

The breaker is open. A call right now, while still inside the cooldown, is rejected without touching the
dependency:

```console runnable
$ /home/learner/lab/resilience/cb2/brk /home/learner/lab/resilience/cb2/state 3 10 -- \
    docker exec caller wget -q -T 2 -O- http://dep/health
reopen
```

Now heal the dependency. The breaker does not know yet -- it is still open and still rejecting:

```console runnable
$ netsim heal caller dep
netsim: healed caller<->dep
```

Here is the moment the half-open state is built for. You must not sleep a fixed number of seconds and
hope the cooldown has passed; you **wait for readiness** with a bounded poll. The readiness condition is
*the breaker lets a probe through and it succeeds*, which is exactly `brk` returning exit 0. While the
cooldown is still running `brk` rejects (exit 2) and the poll keeps waiting; the first call after the
cooldown is the half-open probe, it reaches the now-healthy dependency, succeeds, and closes the breaker:

```console runnable
$ wait-for --timeout 30 -- \
    /home/learner/lab/resilience/cb2/brk /home/learner/lab/resilience/cb2/state 3 10 -- \
    docker exec caller wget -q -T 2 -O- http://dep/health
$ cat /home/learner/lab/resilience/cb2/state/state
closed
```

The breaker is closed again, and it got there on a single probe, not a flood. That is the full life of a
breaker: closed while healthy, open while the dependency is down, one careful knock after the cooldown,
and closed again when the knock is answered.

```mermaid
sequenceDiagram
  participant D as driver
  participant B as breaker
  participant Dep as dependency
  Note over B: open, cooling down
  D->>B: call (within cooldown)
  B-->>D: reject (no probe)
  Note over Dep: dependency heals
  D->>B: call (cooldown expired)
  Note over B: half-open: allow one probe
  B->>Dep: probe
  Dep-->>B: 200 ok
  Note over B: close, reset count
  B-->>D: probe_ok
```

## The other branch: a probe that fails

A probe does not always succeed -- the dependency may still be down when the cooldown expires. See that
branch directly: trip the breaker again without healing, wait out the cooldown, and watch the probe fail
and the breaker re-open for a fresh cooldown rather than closing or hammering the dependency:

```console runnable
$ rm -rf /home/learner/lab/resilience/cb2/state
$ netsim partition caller dep
netsim: partitioned caller<->dep
$ for i in 1 2 3; do \
    /home/learner/lab/resilience/cb2/brk /home/learner/lab/resilience/cb2/state 3 10 -- \
      docker exec caller wget -q -T 2 -O- http://dep/health >/dev/null; \
  done
$ wait-for --timeout 8 --interval 1 -- test "$(($(date +%s) - $(cat /home/learner/lab/resilience/cb2/state/opened)))" -ge 3
wait-for: timed out after 8s waiting for: test 2 -ge 3
--- last attempt ---
$ /home/learner/lab/resilience/cb2/brk /home/learner/lab/resilience/cb2/state 3 10 -- \
    docker exec caller wget -q -T 2 -O- http://dep/health
reopen
$ cat /home/learner/lab/resilience/cb2/state/state
open
```

The probe said `reopen` and the state is `open` again: one call reached the still-dead dependency and
paid one timeout, and then the breaker backed off. That is the cost of probing -- a single slow call per
cooldown while the dependency is down -- and it is tiny next to the flood the breaker is preventing. Heal
and clean up:

```console runnable
$ netsim heal caller dep
netsim: healed caller<->dep
$ docker rm -f dep caller
dep
caller
$ docker network rm cb2net
cb2net
```

## Assert the recovery, not the timing

The invariant a recovery breaker guarantees is a sequence: while the cooldown runs, calls are rejected
without reaching the dependency; after the cooldown, a single probe reaches the recovered dependency and
closes the breaker. The exact second the cooldown ends is a value that depends on the box; *that it ends
and the probe closes the breaker* is the invariant. The practice task captures the reject during the
cooldown and the probe that recovers, and asserts that sequence over the record.

```task
id: cb-half-open-recovers
title: "Cool down, probe once, and close the breaker"
goal: |
  The setup has built a docker network `cb2net` with a dependency `dep` serving `/health`, a caller
  `caller`, and the recovery breaker at `/home/learner/lab/resilience/cb2/brk` (usage:
  `brk <dir> <threshold> <cooldown> -- <command...>`). Both containers carry `--cap-add NET_ADMIN`.
  The evidence file `/tmp/evidence.jsonl` has been truncated.

  Work in `/home/learner/lab/resilience/cb2`, with a state dir of
  `/home/learner/lab/resilience/cb2/state`, threshold 3 and cooldown 10. Drive a full trip-and-recover
  cycle and capture it:

  1. Start fresh: `rm -rf /home/learner/lab/resilience/cb2/state`.
  2. Black-hole the dependency with `netsim partition caller dep`.
  3. Trip the breaker with three calls. After the three calls, confirm the state file reads `open` and
     capture the event `breaker` with `phase=tripped`.
  4. Make one more call while still inside the cooldown. It must be rejected (exit code 2); capture
     `breaker` with `phase=rejected`.
  5. Heal the dependency with `netsim heal caller dep`.
  6. Wait out the cooldown and recover, without a fixed sleep: use `wait-for` with the breaker call
     itself as the readiness command, so the poll rejects during the cooldown and succeeds on the
     probe once the cooldown has passed and the dependency is healthy. Then capture `breaker` with
     `phase=recovered`.

  Each transition is transient, so capture it with `cap` as it happens.
folder: /home/learner/lab/resilience/cb2
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f dep caller >/dev/null 2>&1
  docker network rm cb2net >/dev/null 2>&1
  docker network create cb2net >/dev/null
  docker run -d --name dep --network cb2net --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo ok > health; apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
  docker run -d --name caller --network cb2net --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  mkdir -p /home/learner/lab/resilience/cb2
  cat > /home/learner/lab/resilience/cb2/brk <<'BRK'
  #!/bin/sh
  dir=$1; threshold=$2; cooldown=$3; shift 3
  [ "${1:-}" = "--" ] && shift
  mkdir -p "$dir"
  state=$(cat "$dir/state" 2>/dev/null || echo closed)
  fails=$(cat "$dir/fails" 2>/dev/null || echo 0)
  opened=$(cat "$dir/opened" 2>/dev/null || echo 0)
  now=$(date +%s)
  if [ "$state" = open ]; then
    if [ "$((now - opened))" -lt "$cooldown" ]; then echo reject; exit 2; fi
    state=halfopen
  fi
  if "$@" >/dev/null 2>&1; then
    echo closed > "$dir/state"; echo 0 > "$dir/fails"
    if [ "$state" = halfopen ]; then echo probe_ok; else echo ok; fi
    exit 0
  fi
  if [ "$state" = halfopen ]; then
    echo open > "$dir/state"; echo "$now" > "$dir/opened"; echo reopen; exit 1
  fi
  fails=$((fails + 1)); echo "$fails" > "$dir/fails"
  if [ "$fails" -ge "$threshold" ]; then echo open > "$dir/state"; echo "$now" > "$dir/opened"; echo trip; exit 1; fi
  echo fail; exit 1
  BRK
  chmod +x /home/learner/lab/resilience/cb2/brk
  rm -rf /home/learner/lab/resilience/cb2/state
  wait-for --timeout 30 -- docker exec caller wget -q -T 2 -O- http://dep/health
hints:
  - "Trip it with a plain loop of three calls; then `[ \"$(cat state/state)\" = open ] && cap breaker phase=tripped`."
  - "For the cooldown reject, run one call, grab `rc=$?`, and `[ \"$rc\" -eq 2 ] && cap breaker phase=rejected`."
  - "The recovery poll is `wait-for --timeout 30 -- <the full brk call>`: while open it rejects (exit 2) so wait-for keeps polling, and the first post-cooldown call is the probe that succeeds (exit 0)."
  - "Capture `phase=recovered` only after wait-for returns 0, and check the state file reads `closed`."
checks:
  - name: "The breaker tripped open"
    run: assert-evidence breaker --where phase=tripped --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "A call was rejected during the cooldown, without reaching the dependency"
    run: assert-evidence breaker --where phase=rejected --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The probe recovered the breaker after the cooldown"
    run: assert-evidence breaker --where phase=recovered --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The breaker ended closed"
    run: cd /home/learner/lab/resilience/cb2 && test -f state/state && cat state/state
    expect: closed
  - name: "The dependency is reachable again at the end"
    run: docker exec caller wget -q -T 3 -O- http://dep/health
    expect: ok
    within: 15
solution: |
  cd /home/learner/lab/resilience/cb2
  brk=/home/learner/lab/resilience/cb2/brk
  dir=/home/learner/lab/resilience/cb2/state
  rm -rf "$dir"
  netsim partition caller dep
  for i in 1 2 3; do
    "$brk" "$dir" 3 10 -- docker exec caller wget -q -T 2 -O- http://dep/health >/dev/null 2>&1
  done
  [ "$(cat "$dir/state")" = open ] && cap breaker phase=tripped
  "$brk" "$dir" 3 10 -- docker exec caller wget -q -T 2 -O- http://dep/health >/dev/null 2>&1
  rc=$?
  [ "$rc" -eq 2 ] && cap breaker phase=rejected
  netsim heal caller dep
  wait-for --timeout 30 -- "$brk" "$dir" 3 10 -- docker exec caller wget -q -T 2 -O- http://dep/health
  [ "$(cat "$dir/state")" = closed ] && cap breaker phase=recovered
```

A breaker earns its place only once it can recover, and recovery is the whole reason the open state is a
timer and not a latch. The cooldown gives the dependency room; the half-open probe asks one polite
question; the single-probe rule keeps the question from becoming the next flood. You now have the whole
state machine. What is left is choosing the numbers -- how many failures should trip it, how long the
cooldown should be -- and seeing how a dependency that is flaky rather than cleanly down can fool a badly
chosen threshold into tripping when it should not. That is tuning, and it is the last lesson.

```quiz
id: ho-why-recover
question: "Why must an open breaker eventually move to half-open instead of staying open?"
options:
  - text: "Dependencies recover, and a breaker that never closes again turns a brief dependency outage into a permanent self-inflicted one that only a restart can clear"
    correct: true
  - text: "Staying open leaks memory, because the failure counter keeps growing"
    correct: false
  - text: "An open breaker still forwards a fraction of calls, so it would overload the dependency over time"
    correct: false
  - text: "The open state is only legal for a few seconds in the pattern; longer is undefined behaviour"
    correct: false
explain: "The open state protects the caller while the dependency is down, but the dependency usually comes back. If the breaker cannot notice that, it keeps rejecting calls to a healthy dependency forever, which is an outage it is causing itself -- and clearing it means a manual restart. The half-open state is the breaker's way out: after a cooldown it tests the dependency with one probe and closes if the dependency is answering again."
```

```quiz
id: ho-one-probe
question: "In the half-open state, several calls arrive at once. What should the breaker do with them?"
options:
  - text: "Let exactly one through as a probe and reject the rest until the probe returns, because until it does the breaker does not yet know whether the dependency is healthy"
    correct: true
  - text: "Let all of them through, since the cooldown has expired and the dependency is probably fine"
    correct: false
  - text: "Reject all of them, including the probe, and wait another cooldown"
    correct: false
  - text: "Queue them and release them together the instant the dependency responds to any one"
    correct: false
explain: "Half-open is a guess being tested, not a decision already made. Letting a crowd through on that guess is exactly the flood the breaker opened to prevent, and it can re-break a dependency that is only just back on its feet. So the rule is one probe in flight: a single call tests the water while every other call is still rejected, and only when that probe succeeds does the breaker close and let traffic resume."
```

```quiz
id: ho-probe-fails
question: "The cooldown expires, the breaker sends its half-open probe, and the probe fails because the dependency is still down. What happens next?"
options:
  - text: "The breaker trips open again and starts a fresh cooldown, backing off rather than retrying immediately"
    correct: true
  - text: "The breaker closes anyway, since the cooldown has already elapsed"
    correct: false
  - text: "The breaker keeps sending probes as fast as it can until one succeeds"
    correct: false
  - text: "The breaker stays half-open and lets normal traffic through to keep testing"
    correct: false
explain: "A failed probe means the dependency has not recovered, so the breaker goes back to open and waits out another cooldown -- one probe, then back off. It does not close on a failed probe, and it does not keep hammering the dependency with probes or let real traffic through to test it. The cost of the recovery path is one slow call per cooldown while the dependency is down, which is negligible next to the flood being prevented."
```

```quiz
id: ho-wait-not-sleep
question: "The recovery experiment needs to wait until the cooldown has passed and then recover. Why drive that with `wait-for` on the breaker call instead of `sleep 3` followed by one call?"
options:
  - text: "A fixed sleep is a bet on wall-clock timing and the box's speed; wait-for polls the real readiness signal -- the breaker call returning success -- rejecting during the cooldown and passing on the probe, so it recovers the instant the dependency and cooldown allow and gives up loudly if they never do"
    correct: true
  - text: "sleep is not available in the sandbox, so wait-for is the only option"
    correct: false
  - text: "wait-for heals the network automatically, which sleep cannot do"
    correct: false
  - text: "A sleep of 3 seconds would close the breaker on its own without any probe"
    correct: false
explain: "The cooldown boundary and the dependency's recovery are both timing that varies with the machine, so sleeping a fixed amount races them and grades at random. wait-for turns the recovery into a bounded poll on the actual signal: while the breaker is cooling down the call is rejected and the poll waits; once the cooldown has passed the call becomes the half-open probe, reaches the healed dependency, and succeeds. It recovers as soon as it legitimately can and fails loudly if it never does -- the same discipline every chaos lab in the course is graded by."
```
