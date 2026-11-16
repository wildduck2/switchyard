---
id: setting-timeouts
title: "Setting timeouts"
summary: "A timeout on every call is non-negotiable, but the number you pick is a judgement with a cost on both sides. Set it from the dependency's measured latency -- a high percentile plus margin, never a round number pulled from the air -- and it catches a hang while letting an honestly slow response through. This lesson measures a dependency's real latency, derives a timeout from it, and then shows the two things that timeout does: it lets a healthy slow call succeed, and it turns a stalled dependency's unbounded hang into a prompt, named failure the caller can handle. You capture those two invariants and assert them, never the milliseconds, which move with the machine."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Measure a dependency's real latency distribution before choosing any timeout value"
  - "Derive a timeout from a high percentile plus margin rather than a round guess, and say why the mean is the wrong statistic"
  - "Show the timeout letting a healthy but slow call succeed, so it is not merely a smaller hang"
  - "Show the same timeout turning a stalled dependency's hang into a prompt failure the caller can handle"
  - "Capture the healthy-passes and stalled-fails-fast outcomes as invariants and assert them, not the measured milliseconds"
sources:
  - title: "Release It!, 2nd edition -- Stability Patterns: Timeouts"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
  - title: "Google SRE Book -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
resources:
  - title: "Timeouts, retries, and backoff with jitter (AWS Builders' Library)"
    url: https://aws.amazon.com/builders-library/timeouts-retries-and-backoff-with-jitter/
    kind: article
  - title: "tc-netem: network emulation with the Linux traffic control subsystem"
    url: https://man7.org/linux/man-pages/man8/tc-netem.8.html
    kind: reference
---

The last lesson settled that every call gets a timeout. This one is about the number, and the number
is a real decision, not a formality. A timeout converts a hang into a failure, but it also draws a
line, and any honest response that lands on the far side of the line becomes a failure too -- one you
manufactured. So the cost is two-sided. Set the timeout too low and you turn slow-but-fine responses
into errors: a dependency that was going to answer correctly in 400 ms gets cut off at 200, the call
fails, and in a system with retries that failure often comes straight back as more load on the thing
that was merely slow. Set it too high and you drift back toward the hang: the call still gives up
eventually, but "eventually" is long enough to pin resources and keep a user waiting past the point
where the answer is worth having.

The way out is the same discipline you would use for any threshold over a noisy signal: measure the
signal first. A timeout picked without a measurement -- "let's say thirty seconds" -- is a guess
stacked on a hope, and it is usually wrong in the expensive direction, because thirty seconds is far
above any healthy latency and so catches almost nothing until it is far too late. The timeout should
sit just above the latency the dependency actually exhibits, with enough headroom to absorb its normal
variation and no more, because every millisecond of headroom is detection you are giving away.

## Measure before you choose

A dependency's latency is a distribution, not a number, and that fact decides which statistic you
build the timeout from. The mean is useless here: a dependency with a 50 ms mean can still have a
500 ms p99, and it is the p99 that your timeout has to clear, because one request in a hundred
legitimately takes that long and you do not want one request in a hundred to fail. You tune against
the tail, not the middle.

Stand up a dependency and a caller, both on the `netshoot` image with `--cap-add NET_ADMIN` because
this lesson's sandbox adds `netsim` and we will shape the link to give it a realistic latency to
measure:

```console runnable
$ docker network create tnet
0cd2dce2cbfc87c2f9d446a20faab17ca19b896a1ba3fc3893a04aebd80e21a1
$ docker run -d --name dep --network tnet --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo "dep alive" > index.html && python3 -m http.server 80'
861c61a4e9744b1add033103ed571c705750be72469a1243f9179e0195383adc
$ docker run -d --name app --network tnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
b3be0623f7994b74710eced7ecfe19c298823e96813e850af62f19b411894164
```

```console runnable
$ wait-for --timeout 30 -- docker exec app curl -fsS http://dep/
```

On a bare bridge the round trip is a fraction of a millisecond, which is the trap: measure on a quiet
network, pick a timeout, and ship it into a world where the link is real. Model a real link -- a
dependency whose round trip is a few hundred milliseconds, the sort of number a cross-region or
under-load call actually has, and crucially *a completely healthy one*:

```console runnable
$ netsim link app dep --delay 200
netsim: shaped app<->dep delay 200ms
```

Now measure. Make the same call several times and read `curl`'s own `time_total`, which is the full
request as the caller experiences it:

```console runnable
$ for i in $(seq 10); do docker exec app curl -s -o /dev/null -w '%{time_total}\n' http://dep/; done
0.807991
0.870562
0.809070
0.830922
0.816709
0.830408
0.849722
0.870258
0.823077
0.848787
```

Every one of those is around 0.4 seconds -- the 200 ms each way the link adds, plus the server's own
small cost -- and *the dependency is perfectly healthy.* This is the number every timeout below is
measured against: a healthy call here takes roughly 400 ms, with a tail a little above that. A timeout
below 400 ms would fail healthy calls; a timeout of many seconds would barely improve on no timeout at
all for the hang. The band you want sits just above the tail.

## Derive the timeout, do not round it

Take the measured ~400 ms, add margin for the variation you did not sample (a GC pause on the server,
a burst of jitter on the link, a retry hidden inside the client), and you land somewhere around a
second. A second is roughly 2.5x the healthy latency -- comfortable headroom for a dependency this
fast -- while still being short enough that a hang is caught in one second rather than thirty. That
multiple is a reasonable rule of thumb when you have nothing better: a timeout of two-to-three times
the observed p99, revisited as you gather real percentile data in production. What you do *not* do is
reach for a round 5 or 30 seconds because it felt safe; safe for the dependency's feelings is
dangerous for your service.

Set the derived timeout and call the healthy slow dependency. It must succeed -- if a tuned timeout
failed healthy traffic, it would just be a slower version of the too-short mistake:

```console runnable
$ docker exec app curl -fsS -o /dev/null -w 'code=%{http_code}\n' --max-time 1 http://dep/ ; echo "exit=$?"
code=200
exit=0
```

`code=200`, `exit=0`. The healthy call, slow as it is at 400 ms, sailed under the 1-second line. The
timeout is doing the first half of its job: staying out of the way of honest responses.

```mermaid
flowchart LR
  M["measured p99 ~400ms"] --> D["timeout = ~2-3x p99<br/>≈ 1s"]
  D --> H["healthy 400ms call<br/>-> succeeds (under the line)"]
  D --> S["stalled dependency<br/>-> fails at 1s (fail fast)"]
  H --> G["good: honest slow response allowed"]
  S --> B["good: hang becomes a handleable error"]
```

## The failure it turns a hang into

Now the second half of the job. Make the dependency stall -- heal the delay and partition it, the
silence from the last lesson -- and call it with the same tuned timeout:

```console runnable
$ netsim heal app dep
netsim: healed app<->dep
$ netsim partition app dep
netsim: partitioned app<->dep
$ docker exec app curl -fsS -o /dev/null -w 'code=%{http_code}\n' --max-time 1 http://dep/ ; echo "exit=$?"
curl: (28) Connection timed out after 1003 milliseconds
code=000
exit=28
```

`exit=28`, in one second. Without the timeout this call was the hang from the previous lesson --
unbounded, resource-pinning, the seed of an outage. With the timeout it is a one-second failure with a
name. And a named failure is a thing you can build on: the caller catches the non-zero exit and
*chooses* what to do -- return a 503, serve a stale cached value, fall back to a second replica,
degrade the feature gracefully. The timeout did not fix the dependency; nothing you do on the caller
side fixes a broken dependency. What it did was give you back the one thing a hang steals, which is
control. Converting an open-ended wait into a prompt, catchable error is the whole reason a timeout
exists, and it is why "put a timeout on it" is the first move in every incident runbook.

A note on what the timeout is *not* doing here, to keep this lesson in its lane. Using a timeout as a
failure detector -- tuning the exact value to tell a dead node from a slow one without executing
healthy ones -- is a related but distinct problem, and the unreliable-networks part works through that
trade and the adaptive detectors that replace a fixed number. Here the job is narrower and more
universal: bound the wait, protect the caller's resources, and produce a failure you can handle. That
job wants a timeout on *every* call, tuned from the dependency's own latency, which is what you just
did.

Heal the link so the final steps start clean:

```console runnable
$ netsim heal app dep
netsim: healed app<->dep
$ docker exec app curl -fsS http://dep/
dep alive
```

## Assert the invariants, not the milliseconds

Each result above had a time attached, and the times move with the box, so none of them is safe to
grade. What is safe is the construction: the link's injected 400-ish ms is a floor the machine can
only raise, so a 1-second timeout *always* clears a healthy call (the floor is below the line) and a
partition *always* fails within the budget (there is no response to beat the line). Capture each
verdict guarded by the real exit status, then assert the two invariants.

```console runnable
$ netsim link app dep --delay 200
netsim: shaped app<->dep delay 200ms
$ docker exec app curl -fsS -o /dev/null --max-time 1 http://dep/ && cap tmo case=healthy result=passed || cap tmo case=healthy result=failed_wrongly
$ netsim heal app dep
netsim: healed app<->dep
$ netsim partition app dep
netsim: partitioned app<->dep
$ docker exec app curl -fsS -o /dev/null --max-time 1 http://dep/ && cap tmo case=stalled result=succeeded_wrongly || cap tmo case=stalled result=failed_fast
curl: (28) Connection timed out after 1002 milliseconds
$ netsim heal app dep
netsim: healed app<->dep
```

```console runnable
$ assert-evidence tmo --where result=passed
assert-evidence ok: event=tmo where=result=passed matches=1
$ assert-evidence tmo --where result=failed_fast
assert-evidence ok: event=tmo where=result=failed_fast matches=1
```

The first assertion is the timeout staying out of the way of a healthy slow call; the second is the
same timeout turning a hang into a prompt failure. Neither names a millisecond, so both hold on any
machine while still proving the tuned timeout does both halves of its job. Tear down:

```console runnable
$ docker rm -f dep app
dep
app
$ docker network rm tnet
tnet
```

```quiz
id: st-percentile
question: "A dependency has a mean latency of 50 ms and a p99 of 500 ms. You want roughly one in a hundred healthy calls or fewer to fail on the timeout. Which statistic should the timeout be built from?"
options:
  - text: "The p99 (plus margin) -- around 500 ms is the latency one honest call in a hundred legitimately takes, and the timeout must clear it or those calls fail though nothing is wrong"
    correct: true
  - text: "The mean, 50 ms, since that is the typical case the timeout should optimize for"
    correct: false
  - text: "Half the mean, 25 ms, to fail fast on anything slower than usual"
    correct: false
  - text: "A fixed 30 seconds, which is safely above both"
    correct: false
explain: "Latency is a distribution, and a timeout is a line across it: everything to the right of the line fails. If you draw the line at the mean, roughly half of all healthy calls land to its right and fail -- a disaster. You draw it above the tail you are willing to serve, so at the p99 plus margin roughly one healthy call in a hundred or fewer is cut off, which is usually an acceptable price for bounding the wait. The mean tells you nothing about the tail, and the tail is the only part the timeout interacts with. A round 30 seconds clears the tail but is so far above it that it barely improves on no timeout for a hang."
```

```quiz
id: st-too-low
question: "You set a dependency's timeout to 200 ms, but its real p99 under load is 400 ms. What goes wrong, and why can it get worse in a system with retries?"
options:
  - text: "Healthy calls that legitimately take 400 ms are cut off at 200 ms and fail; with retries, each manufactured failure comes back as additional load on a dependency that was only slow, pushing it slower"
    correct: true
  - text: "Nothing -- a 200 ms timeout simply waits until the 400 ms response arrives"
    correct: false
  - text: "The dependency is correctly marked overloaded and given more time on the next call"
    correct: false
  - text: "The timeout automatically raises itself to 400 ms after the first failure"
    correct: false
explain: "200 ms is below the dependency's honest 400 ms latency, so the timeout fires on calls that would have succeeded -- failures you created by drawing the line too low. A fixed timeout does not learn or back off on its own. Worse, those failures are often retried, and a retry is another request to a dependency that was merely slow, so a too-low timeout can convert transient slowness into a self-inflicted load spike. This is why you measure the tail and leave margin rather than tightening the number until it feels responsive."
```

```quiz
id: st-handleable
question: "With a tuned timeout in place, a stalled dependency now produces a 1-second failure instead of an unbounded hang. What has the timeout fundamentally given the caller?"
options:
  - text: "Control: a prompt, named failure the caller can act on -- return an error, serve a cached value, fall back to another replica -- whereas a hang never returns control at all"
    correct: true
  - text: "A repaired dependency, since the timeout fixes whatever stalled it"
    correct: false
  - text: "A guarantee that the call will eventually succeed if retried"
    correct: false
  - text: "Nothing useful; a failure at 1 second is no better than a hang for the user"
    correct: false
explain: "The timeout does not touch the dependency -- it is still broken -- so it cannot make the call succeed. What it does is end the wait on the caller's schedule and hand back a catchable failure, and that failure is the hinge every other resilience move hangs on: fallbacks, cached responses, failover, graceful degradation, circuit breakers. A hang offers none of them because it never returns. Converting an open-ended wait into a bounded, named event is precisely the value a timeout adds, and it is why bounding the wait is the precondition for the rest of this part."
```

## Practice

```task
id: st-tune-and-prove
title: "Derive a timeout and prove both halves of its job"
goal: |
  The setup has built a bridge network `tnet`, a healthy HTTP dependency `dep` on port 80, and a
  caller `app`, both launched with `--cap-add NET_ADMIN` and reachable now.

  Give the link a realistic latency, then show a timeout derived from it doing both halves of its job,
  capturing each outcome in `/tmp/evidence.jsonl` with `cap`, guarded by the probe's real exit status.

  1. Shape the link: `netsim link app dep --delay 200`, so a healthy call takes roughly 400 ms round
     trip. (You may measure it with `curl -w '%{time_total}'` to convince yourself; a timeout of
     `--max-time 1` sits comfortably above it.)
  2. Healthy passes: probe `http://dep/` with `--max-time 1`. It will succeed. On success
     `cap tmo case=healthy result=passed`; on failure `cap tmo case=healthy result=failed_wrongly`.
  3. Stalled fails fast: `netsim heal app dep` then `netsim partition app dep`, and probe again with
     `--max-time 1`. It will fail within the budget. On failure `cap tmo case=stalled result=failed_fast`;
     on success `cap tmo case=stalled result=succeeded_wrongly`.
  4. Heal the link: `netsim heal app dep`.

  Whether a given call has returned when a check looks is timing-dependent, so capture the verdict as
  it happens rather than racing the live network in the check.
hints:
  - "A one-way delay of 200 ms is a round trip of ~400 ms, so `--max-time 1` is above the healthy latency and below any hang -- the band you want."
  - "`docker exec app curl -fsS -o /dev/null --max-time 1 http://dep/ && cap tmo case=healthy result=passed || cap tmo case=healthy result=failed_wrongly` records whichever happened."
  - "Switch from slow-but-healthy to stalled by healing the delay then partitioning: `netsim heal app dep` then `netsim partition app dep`."
  - "Leave the link healed at the end with `netsim heal app dep` so the final check can reach the dependency."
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
  - name: "The tuned timeout let the healthy slow call succeed"
    run: assert-evidence tmo --where result=passed >/dev/null && echo OK
    expect: "OK"
  - name: "The tuned timeout turned the stall into a prompt failure"
    run: assert-evidence tmo --where result=failed_fast >/dev/null && echo OK
    expect: "OK"
  - name: "The dependency is reachable again after healing"
    run: docker exec app curl -fsS http://dep/
    expect: dep alive
    within: 15
solution: |
  netsim link app dep --delay 200
  docker exec app curl -fsS -o /dev/null --max-time 1 http://dep/ && cap tmo case=healthy result=passed || cap tmo case=healthy result=failed_wrongly
  netsim heal app dep
  netsim partition app dep
  docker exec app curl -fsS -o /dev/null --max-time 1 http://dep/ && cap tmo case=stalled result=succeeded_wrongly || cap tmo case=stalled result=failed_fast
  netsim heal app dep
```

A timeout is the price of not being able to know whether a silent dependency is slow or gone, and you
set it by measuring the latency it is guessing about and leaving exactly as much margin as that
latency's variation demands -- no round numbers, no feelings. Tuned that way it does both halves of
its job: it stays out of the way of honest slow responses and it turns a hang into a failure you can
handle. The next lesson takes the single call you have now bounded and asks the harder question: when
a request fans out across a chain of calls, how do you make the *whole chain* give up together instead
of each hop running its own private stopwatch?
</content>
