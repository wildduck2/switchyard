---
id: tuning-the-breaker
title: "Tuning the breaker"
summary: "A circuit breaker has two numbers that decide everything: how many failures trip it and how long it stays open. Set the trip threshold too low and the breaker fires on a brief blip, cutting off a dependency that was fine -- a false trip that is an outage you caused. Set it too high and the breaker lets the caller pile up before it protects anything. This lesson drives a breaker against a deterministic flaky dependency, shows a low threshold false-tripping on a two-failure blip while a higher one rides it out, and explains why a consecutive-failure counter is blind to a dependency that fails half its calls -- the reason real breakers count an error rate over a window with a minimum volume."
minutes: 34
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Name the trip threshold and the cooldown as the breaker's two tuning knobs and what each trades off"
  - "Show a low threshold false-tripping on a short blip while a higher threshold rides it out"
  - "Explain why a consecutive-failure counter is blind to a dependency that fails a large fraction of calls"
  - "Describe the error-rate-over-a-window breaker and why it needs a minimum request volume"
  - "Drive the trade-off deterministically and assert the false trip on captured evidence"
sources:
  - title: "Release It! 2nd ed -- Stability Patterns: Circuit Breaker"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
resources:
  - title: "Martin Fowler -- CircuitBreaker"
    url: https://martinfowler.com/bliki/CircuitBreaker.html
    kind: article
    note: "Notes the choice between counting consecutive failures and an error rate over a rolling window."
---

A circuit breaker is only as good as its numbers. You have the state machine -- closed, open, half-open --
and now you have to decide the two values that drive it: the **trip threshold**, how much failure it
takes to open the breaker, and the **cooldown**, how long it stays open before it probes. Both are a
trade between two bad outcomes, and the whole art of running a breaker in production is finding the point
between them for a given dependency.

The trip threshold trades *protection* against *stability*. A low threshold protects the caller quickly:
two failures and the breaker is open, so the caller barely piles up before it starts failing fast. But a
low threshold is twitchy. Real dependencies have brief blips -- a GC pause, a leader election, a single
slow disk flush -- that produce a few failures and then clear on their own. If the breaker trips on one of
those, it has cut off a dependency that was about to be fine, and now it serves fast failures to every
caller for a whole cooldown while the dependency sits there healthy. That is a **false trip**, and it is
not harmless: it is a small outage the breaker inflicted, in exactly the situation -- a dependency that
recovered on its own -- where doing nothing would have been correct.

A high threshold is the opposite. It rides out blips without flinching, so it almost never false-trips,
but it is slow to protect: the caller eats more failures, holds more workers on the dead dependency for
longer, before the breaker finally opens. Push the threshold high enough and the breaker barely helps,
because by the time it trips the pile-up it was meant to prevent has already happened.

```mermaid
flowchart LR
  LOW["low threshold<br/>(e.g. 2)"] --> LP[protects fast]
  LOW --> LF[false-trips on blips:<br/>cuts off a healthy dependency]
  HIGH["high threshold<br/>(e.g. 20)"] --> HS[rides out blips]
  HIGH --> HP[slow to protect:<br/>caller piles up first]
```

## A dependency that blips

To see the trade-off cleanly you need a dependency whose failures are *exactly* reproducible, so the only
thing changing between runs is the threshold. A probabilistic flaky dependency -- the kind `netsim --loss`
gives you, which you will see at the end -- is realistic but random, and you cannot grade a trade-off on a
coin flip. So the lab uses a dependency driven by a fixed script of outcomes: a file of `1`s and `0`s, one
consumed per call, success or failure exactly as written. Build it:

```console runnable
$ mkdir -p /home/learner/lab/resilience/cb3
$ cat > /home/learner/lab/resilience/cb3/try <<'EOF'
#!/bin/sh
# try <seqfile> -- consume the next outcome (1=ok, 0=fail) from seqfile.
f=$1
next=$(head -n1 "$f" 2>/dev/null)
tail -n +2 "$f" > "$f.rest" 2>/dev/null; mv "$f.rest" "$f" 2>/dev/null
[ "$next" = 1 ]
EOF
$ chmod +x /home/learner/lab/resilience/cb3/try
```

Use the recovery breaker from the last lesson. Give it a very long cooldown here so that once it trips it
stays open for the rest of the run -- in this lesson we are studying the *trip* decision, not recovery, so
we want an open breaker to stay put:

```console runnable
$ cat > /home/learner/lab/resilience/cb3/brk <<'EOF'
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
  [ "$state" = halfopen ] && echo probe_ok || echo ok
  exit 0
fi
if [ "$state" = halfopen ]; then
  echo open > "$dir/state"; echo "$now" > "$dir/opened"; echo reopen; exit 1
fi
fails=$((fails + 1)); echo "$fails" > "$dir/fails"
if [ "$fails" -ge "$threshold" ]; then echo open > "$dir/state"; echo "$now" > "$dir/opened"; echo trip; exit 1; fi
echo fail; exit 1
EOF
$ chmod +x /home/learner/lab/resilience/cb3/brk
```

The blip: the dependency fails twice, then is healthy for the rest of the run. Eight outcomes, two
failures up front:

```console runnable
$ printf '0\n0\n1\n1\n1\n1\n1\n1\n' > /home/learner/lab/resilience/cb3/blip.seq
$ cat /home/learner/lab/resilience/cb3/blip.seq | tr '\n' ' '; echo
0 0 1 1 1 1 1 1
```

## The same blip, two thresholds

Run the breaker over a fresh copy of the blip with a threshold of **2**. The two leading failures reach
the threshold, so the breaker trips on the second call -- and then rejects every call after it, even
though the dependency recovered on call three:

```console runnable
$ cp /home/learner/lab/resilience/cb3/blip.seq /home/learner/lab/resilience/cb3/low.seq
$ rm -rf /home/learner/lab/resilience/cb3/low
$ for i in 1 2 3 4 5 6 7 8; do \
    out=$(/home/learner/lab/resilience/cb3/brk /home/learner/lab/resilience/cb3/low 2 3600 -- \
          sh /home/learner/lab/resilience/cb3/try /home/learner/lab/resilience/cb3/low.seq); \
    echo "call $i: $out"; \
  done
call 1: fail
call 2: trip
call 3: reject
call 4: reject
call 5: reject
call 6: reject
call 7: reject
call 8: reject
$ echo "final state: $(cat /home/learner/lab/resilience/cb3/low/state)"
final state: open
```

That is a false trip, drawn out in full. The dependency had two bad calls and was healthy from the third
on, and a threshold of 2 turned that two-call blip into a breaker that is open for the whole rest of the
run, serving fast failures to callers who could have been served real answers. Now run the identical blip
with a threshold of **5**:

```console runnable
$ cp /home/learner/lab/resilience/cb3/blip.seq /home/learner/lab/resilience/cb3/high.seq
$ rm -rf /home/learner/lab/resilience/cb3/high
$ for i in 1 2 3 4 5 6 7 8; do \
    out=$(/home/learner/lab/resilience/cb3/brk /home/learner/lab/resilience/cb3/high 5 3600 -- \
          sh /home/learner/lab/resilience/cb3/try /home/learner/lab/resilience/cb3/high.seq); \
    echo "call $i: $out"; \
  done
call 1: fail
call 2: fail
call 3: ok
call 4: ok
call 5: ok
call 6: ok
call 7: ok
call 8: ok
$ echo "final state: $(cat /home/learner/lab/resilience/cb3/high/state)"
final state: closed
```

The threshold of 5 never saw five failures -- it saw two, then a success on call three reset the count to
zero -- so it stayed closed and kept using a dependency that was, correctly, fine. Same dependency, same
sequence of events, opposite outcome, and the only thing that changed was one number. That is the tuning
problem in one experiment: the low threshold would protect you faster against a *real* outage and the high
one false-trips less on *blips*, and you cannot have both from the same number.

```mermaid
sequenceDiagram
  participant S as blip: 0 0 1 1 1 1 1 1
  participant L as breaker(threshold=2)
  participant H as breaker(threshold=5)
  S->>L: 0, 0
  Note over L: fails=2 -> TRIP (false trip)
  S->>L: 1,1,1,1,1,1
  Note over L: all rejected; dep was healthy
  S->>H: 0, 0
  Note over H: fails=2 (< 5)
  S->>H: 1 (success resets to 0)
  Note over H: stays CLOSED, keeps serving
```

## The counter's blind spot

There is a subtler problem hiding in that breaker, and it is about *what* it counts. This breaker counts
**consecutive** failures: any success resets the count to zero. That is what let the threshold-5 run ride
out the blip, and it is also a blind spot. Consider a dependency that is not blipping but genuinely sick --
it fails every *other* call, a 50% error rate, which is catastrophic in production. A consecutive counter
with a threshold of 3 never trips on it, because it never sees three failures in a row: fail, succeed
(reset), fail, succeed (reset), forever. The breaker sits closed while half of every caller's requests
fail, which is precisely when you wanted it open.

```mermaid
flowchart TB
  A["flaky dependency:<br/>fail, ok, fail, ok, ..."] --> B["consecutive counter,<br/>threshold 3"]
  B --> C["fail -> count 1"]
  C --> D["ok -> reset to 0"]
  D --> E["fail -> count 1 again"]
  E --> F["never reaches 3:<br/>breaker stays CLOSED<br/>at a 50% error rate"]
```

This is why serious breakers do not count consecutive failures. They count an **error rate over a rolling
window**: of the last N calls (or the calls in the last T seconds), what fraction failed? Trip if that
fraction crosses a percentage -- say 50% of the last 20 calls. A rate-based breaker catches the
every-other-call dependency the consecutive counter is blind to, because it is measuring proportion, not
streaks.

A rate brings its own trap, though: a **minimum request volume**. One failure out of one call is a 100%
error rate, and two out of three is 67%, and neither is evidence of anything -- it is just a tiny sample.
If the breaker tripped on the first failed call because that was 100% of its one-call window, it would be
even twitchier than the low consecutive threshold. So a rate-based breaker requires a floor: it will not
even consider tripping until it has seen enough calls in the window to make the rate meaningful -- commonly
a `requestVolumeThreshold` of ten or twenty calls. Below that floor it stays closed no matter what the
rate looks like, because the rate is not yet trustworthy. The consecutive counter in this lab is the
simplest thing that demonstrates the trip decision; the rate-with-a-volume-floor is what you reach for the
moment a real dependency can fail partially rather than all at once.

## The cooldown, briefly

The other knob is the cooldown, and it trades the same way on the recovery side. Too short and the breaker
probes before the dependency has had time to recover, fails the probe, and flaps -- open, probe, reopen,
probe -- adding a slow failed call every cycle and never settling. Too long and the breaker leaves a
recovered dependency idle, serving fast failures to users long after it could have resumed real service. A
reasonable starting point is a cooldown in the range of the dependency's typical recovery time -- long
enough that a probe has a real chance of succeeding, short enough that recovery is not needlessly delayed --
and then you watch the flap rate and the idle time in production and adjust. There is no universal right
number; there is only the number that fits this dependency's failure and recovery behaviour.

## Where the real flakiness comes from

The deterministic sequence made the trade-off gradable, but real dependencies are flaky in a random way,
and `netsim` can give you that to feel the difference. Shaping the link with packet loss makes a
dependency that succeeds and fails unpredictably -- the realistic input a production breaker actually
faces:

```console runnable
$ docker network create cb3net
7de84b648938ad2caa4e241d0c098c30a4d841a641d7e01680f783d9c57c9633
$ docker run -d --name dep    --network cb3net --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo ok > health; apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
42f6d2d0e08d7251bb3544c9490236a76d0c3f5b53ea53668c484844560a3515
$ docker run -d --name caller --network cb3net --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
665f8b48b1c8e615dbb28d9e9d268abf091de8f5eb75c3989b0c7761fb9b9d27
$ wait-for --timeout 30 -- docker exec caller wget -q -T 2 -O- http://dep/health
$ netsim link caller dep --loss 60
netsim: shaped caller<->dep loss 60%
```

With 60% loss, calls fail unpredictably. Run a handful and watch the mix of successes and failures -- this
is the flaky dependency a consecutive counter handles badly and a rate-based breaker is built for. The
exact pattern is different every run, which is exactly why you grade the trade-off on the deterministic
sequence above and only *feel* the randomness here:

```console runnable
$ for i in 1 2 3 4 5 6 7 8; do \
    docker exec caller wget -q -T 2 -O- http://dep/health >/dev/null 2>&1 && echo "call $i ok" || echo "call $i fail"; \
  done
call 1 fail
call 2 fail
call 3 fail
call 4 fail
call 5 fail
call 6 fail
call 7 fail
call 8 ok
```

Clean up the containers and the network:

```console runnable
$ netsim heal caller dep
netsim: healed caller<->dep
$ docker rm -f dep caller
dep
caller
$ docker network rm cb3net
cb3net
```

## Assert the trade-off on the capture

The invariant the experiment proves is structural and does not depend on timing at all: against the same
blip, the low threshold trips and then rejects a healthy dependency, while the high threshold never trips.
The practice task drives both thresholds over identical deterministic blips, captures each call's outcome,
and asserts that the low breaker false-tripped while the high one did not.

```task
id: cb-tune-false-trip
title: "Make a low threshold false-trip, and a higher one ride it out"
goal: |
  The setup has built, under `/home/learner/lab/resilience/cb3`, the recovery breaker `brk` (usage
  `brk <dir> <threshold> <cooldown> -- <command...>`), the dependency driver `try <seqfile>` that
  consumes one outcome per call, and two identical blip sequences `low.seq` and `high.seq`, each the
  eight outcomes `0 0 1 1 1 1 1 1` (fail, fail, then healthy). The evidence file `/tmp/evidence.jsonl`
  has been truncated.

  Work in `/home/learner/lab/resilience/cb3`. Drive the same blip through two breakers with different
  thresholds and capture the trade-off. Use a cooldown of 3600 for both so an open breaker stays open
  for the whole run.

  1. Remove any old state: `rm -rf low high`.
  2. Make eight calls with threshold 2 over `low.seq`, using state dir `low`, each call being
     `brk /home/learner/lab/resilience/cb3/low 2 3600 -- sh /home/learner/lab/resilience/cb3/try /home/learner/lab/resilience/cb3/low.seq`.
     Capture each call as the event `low` with field `mode` set to the breaker's stdout word
     (`fail`, `trip`, `reject`, or `ok`).
  3. Make eight calls with threshold 5 over `high.seq`, using state dir `high`, the same way, and
     capture each as the event `high` with the same `mode` field.

  The outcome of each call is transient, so capture it with `cap` as it happens.
folder: /home/learner/lab/resilience/cb3
setup: |
  : > /tmp/evidence.jsonl
  mkdir -p /home/learner/lab/resilience/cb3
  cat > /home/learner/lab/resilience/cb3/try <<'TRY'
  #!/bin/sh
  f=$1
  next=$(head -n1 "$f" 2>/dev/null)
  tail -n +2 "$f" > "$f.rest" 2>/dev/null; mv "$f.rest" "$f" 2>/dev/null
  [ "$next" = 1 ]
  TRY
  chmod +x /home/learner/lab/resilience/cb3/try
  cat > /home/learner/lab/resilience/cb3/brk <<'BRK'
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
    [ "$state" = halfopen ] && echo probe_ok || echo ok
    exit 0
  fi
  if [ "$state" = halfopen ]; then echo open > "$dir/state"; echo "$now" > "$dir/opened"; echo reopen; exit 1; fi
  fails=$((fails + 1)); echo "$fails" > "$dir/fails"
  if [ "$fails" -ge "$threshold" ]; then echo open > "$dir/state"; echo "$now" > "$dir/opened"; echo trip; exit 1; fi
  echo fail; exit 1
  BRK
  chmod +x /home/learner/lab/resilience/cb3/brk
  printf '0\n0\n1\n1\n1\n1\n1\n1\n' > /home/learner/lab/resilience/cb3/low.seq
  printf '0\n0\n1\n1\n1\n1\n1\n1\n' > /home/learner/lab/resilience/cb3/high.seq
  rm -rf /home/learner/lab/resilience/cb3/low /home/learner/lab/resilience/cb3/high
hints:
  - "Capture the word the breaker prints: `out=$(brk ...); cap low mode=$out` records fail/trip/reject per call."
  - "With threshold 2, call 2 trips (mode=trip) and calls 3-8 are rejected (mode=reject) even though the dependency recovered."
  - "With threshold 5, the success on call 3 resets the consecutive count, so it never reaches 5 and never trips."
  - "`assert-evidence low --where mode=trip --min 1` proves the false trip; `assert-evidence high --where mode=trip --count 0` proves the higher threshold rode it out."
checks:
  - name: "The low threshold false-tripped on the blip"
    run: assert-evidence low --where mode=trip --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "After the false trip, the low breaker rejected calls to a recovered dependency"
    run: assert-evidence low --where mode=reject --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The high threshold never tripped on the same blip"
    run: assert-evidence high --where mode=trip --count 0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The low breaker ended open and the high breaker ended closed"
    run: cd /home/learner/lab/resilience/cb3 && echo "$(cat low/state)|$(cat high/state)"
    expect: open|closed
solution: |
  cd /home/learner/lab/resilience/cb3
  brk=/home/learner/lab/resilience/cb3/brk
  try=/home/learner/lab/resilience/cb3/try
  rm -rf low high
  for i in 1 2 3 4 5 6 7 8; do
    out=$("$brk" /home/learner/lab/resilience/cb3/low 2 3600 -- sh "$try" /home/learner/lab/resilience/cb3/low.seq)
    cap low mode=$out
  done
  for i in 1 2 3 4 5 6 7 8; do
    out=$("$brk" /home/learner/lab/resilience/cb3/high 5 3600 -- sh "$try" /home/learner/lab/resilience/cb3/high.seq)
    cap high mode=$out
  done
```

Tuning a breaker is choosing where to stand between two failures of its own: firing on a dependency that
was fine, and failing to fire on one that is not. The trip threshold sets that point, the cooldown sets
how patiently it tests for recovery, and the choice between counting streaks and counting a rate decides
whether it can even see a dependency that fails half its calls. There are no universal numbers -- there is
the dependency's real failure and recovery behaviour, measured, and a breaker tuned to it. That ends the
breaker. The next module isolates failure a different way: bulkheads, which keep one overloaded path from
sinking the others even when no breaker trips at all.

```quiz
id: tune-false-trip
question: "A dependency has a brief blip -- two failed calls, then healthy -- and your breaker's trip threshold is 2. What does the breaker do, and is it the right outcome?"
options:
  - text: "It trips on the second failure and then rejects calls for a whole cooldown, even though the dependency recovered on the next call -- a false trip, a small outage the breaker inflicted when doing nothing would have been correct"
    correct: true
  - text: "It trips and stays open permanently, which is correct because two failures prove the dependency is unreliable"
    correct: false
  - text: "It does not trip, because two failures are never enough to open a breaker"
    correct: false
  - text: "It trips but immediately closes again when the next call succeeds, so there is no cost"
    correct: false
explain: "A threshold of 2 fires on the blip, and the breaker is then open for the full cooldown, serving fast failures to callers while the dependency sits there healthy. That is a false trip: the breaker caused an outage in the one situation -- a dependency that recovered on its own -- where the right move was to ride it out. A false trip does not self-correct until the cooldown expires and a probe succeeds, so the cost is real. This is the hazard a low threshold trades for faster protection against genuine outages."
```

```quiz
id: tune-consecutive-blind
question: "Your breaker trips after 3 consecutive failures. A dependency starts failing every other call -- a 50% error rate. What does this breaker do?"
options:
  - text: "It never trips, because a success resets the consecutive count before it reaches 3, so the breaker stays closed while half of every caller's requests fail"
    correct: true
  - text: "It trips immediately, because a 50% error rate is far above any reasonable threshold"
    correct: false
  - text: "It trips after exactly 6 calls, since that is when the third failure arrives"
    correct: false
  - text: "It flaps between open and closed on every call"
    correct: false
explain: "A consecutive-failure counter only sees streaks, and an every-other-call failure never produces one: fail, succeed (reset), fail, succeed (reset). So the breaker stays closed at a 50% error rate, precisely when you wanted it open. This is the blind spot that pushes real breakers to count an error rate over a rolling window instead of consecutive failures -- the rate measures proportion and catches the partial failure the streak counter cannot."
```

```quiz
id: tune-min-volume
question: "A rate-based breaker trips when more than half of recent calls fail. Why does it also need a minimum request volume before it will trip?"
options:
  - text: "Without a volume floor, a tiny sample gives a meaningless rate -- one failure out of one call is 100% -- and the breaker would trip on the first failed call; the floor makes it wait for enough calls that the rate is trustworthy"
    correct: true
  - text: "The volume floor is only there to save memory, by limiting how many calls the window stores"
    correct: false
  - text: "Without it the breaker would never trip, because the rate is always zero until the window fills"
    correct: false
  - text: "The floor lets the breaker trip faster, because it counts volume instead of rate"
    correct: false
explain: "An error rate is only meaningful over a reasonable number of calls. One failure out of one is a 100% rate and evidence of nothing; tripping on it would be twitchier than the lowest consecutive threshold. The minimum request volume -- commonly ten or twenty calls in the window -- is the floor below which the breaker refuses to judge the rate at all and stays closed. Only once it has seen enough calls does the percentage become trustworthy enough to act on."
```
