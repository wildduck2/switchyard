---
id: slis-and-slos
title: "SLIs and SLOs"
summary: "Reliability is not a feeling, and it is not uptime measured by the people who run the service -- it is a number measured the way the user experiences it. This lesson defines a Service Level Indicator as the proportion of good events over valid events, measured from the user's vantage rather than from inside a backend thread pool, and defines a Service Level Objective as a target for that indicator over a window. You compute an availability SLI and a latency SLI from a request log, then see why a reflexive 99.9% SLO is indefensible when the service is only doing 99.49%, and why the right target is grounded in measurement and in user happiness, not in a count of nines that looks reassuring on a slide."
minutes: 30
objectives:
  - "Define an SLI as the proportion of good events over valid events, and say why that shape is so useful"
  - "Compute an availability SLI and a latency SLI from a request log, excluding events that are not the service's fault"
  - "Explain why an SLI must be measured from the user's vantage point, not from inside the service"
  - "Set an SLO that is defensible: grounded in measured performance and tied to user happiness, not a reflexive count of nines"
  - "Distinguish an SLI from an SLO, and an SLO from an SLA"
sources:
  - title: "Site Reliability Engineering -- Service Level Objectives"
    url: https://sre.google/sre-book/service-level-objectives/
  - title: "The Site Reliability Workbook -- Implementing SLOs"
    url: https://sre.google/workbook/implementing-slos/
resources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Reliability"
    url: https://dataintensive.net/
    kind: book
  - title: "The Calculus of Service Availability (ACM Queue)"
    url: https://queue.acm.org/detail.cfm?id=3096459
    kind: article
    note: "Why targeting more nines than your dependencies can deliver is a promise you cannot keep."
---

Ask three engineers whether a service is reliable and you will get three answers, because each is
measuring something different: one watches CPU, one watches the deploy dashboard, one remembers the
last time they got paged. None of those is what the user felt. Reliability has to be a number, and it
has to be *the user's* number, or arguments about whether the service is healthy never end and nobody
can tell whether a change made things better or worse.

That number is a **Service Level Indicator**, an SLI. The definition is narrower and more useful than
it first sounds. An SLI is almost always a ratio with the same shape:

```
SLI = good events / valid events
```

Two words are doing the work. **Valid events** are the events that count toward the measure -- the
requests you are on the hook for. **Good events** are the valid events that met the bar. The ratio is
a proportion between 0 and 1, which is the single most important property an SLI can have: it is
bounded, it aggregates cleanly, it reads as a percentage everyone understands, and -- as the next two
lessons show -- it turns directly into a budget and an alert. A metric that can run to infinity, like
raw request latency or queue depth, cannot do any of that. The ratio form is what makes the rest of
this module possible.

```mermaid
flowchart LR
  E[All events] --> V{Valid?<br/>on the hook for it}
  V -->|no: client typo,<br/>bad auth, 404| X[Excluded from both]
  V -->|yes| G{Good?<br/>met the bar}
  G -->|served fast,<br/>status ok| GOOD[good events]
  G -->|5xx, too slow,<br/>wrong answer| BAD[bad events]
  GOOD --> R["SLI = good / valid"]
  BAD --> R
```

## Measure from where the user stands

The hardest part of an SLI is not the arithmetic, it is choosing where to measure. The last part of
this course drove home that a node knows only what its own messages revealed, and that a service can
be healthy to one observer and dead to another at the same instant -- a gray-failed node answers its
health check from a thread pool that is not the one doing real work, and every dashboard stays green
while real requests fall into a hole. An SLI measured inside the service inherits exactly that lie. If
you count "requests the application handler returned 200 for," you miss every request that never
reached the handler because the load balancer queue was full, the TLS handshake timed out, or the
process was mid-restart. Those are the requests the user actually felt, and they are invisible from
the inside.

So you measure as close to the user as you can: at the load balancer, at the edge, or in the client
itself. The log those tiers already write -- one line per request with a status and a duration -- is
the raw material of an SLI. You do not need new instrumentation to start; you need to decide which
column is "valid" and which is "good."

## What counts as valid

Not every bad outcome is your failure. A request that arrives with a malformed body and gets a `400`,
or asks for a page that was never going to exist and gets a `404`, is the client's mistake, not the
service failing to serve. Counting those as bad events punishes you for your users' typos and makes
the SLI react to things no amount of engineering can fix. The standard move is to exclude client
errors (`4xx`, except the ones that are really your fault like `429 Too Many Requests`) from the
*valid* set entirely: they are neither good nor bad, they simply do not count. Server errors (`5xx`)
stay in, because a `503` is the service admitting it failed.

This is a judgement call, and writing it down is half the value of defining an SLI at all. "We
exclude 4xx except 429" is a sentence a team can argue about once and then stop re-litigating every
incident.

## Computing an availability SLI

Here is an access log of 1000 requests, the kind your load balancer writes. Each line is a status and
a response time in milliseconds. We generate it deterministically so the numbers are exact and the
lesson is reproducible, but every column is one your real log already has.

```console runnable
$ mkdir -p ~/lab/slo && cd ~/lab/slo
$ awk 'BEGIN{for(i=1;i<=1000;i++){ if(i%200==0)s=503; else if(i%40==0)s=400; else s=200; lat=(i%33==0)?500:50; print s, lat }}' > events.log
$ wc -l events.log
1000 events.log
```

Count the three populations. Server errors are the `5xx`, client errors are the `4xx`, everything
else is a success:

```console runnable
$ awk '$1>=500' events.log | wc -l
5
$ awk '$1>=400 && $1<500' events.log | wc -l
20
$ awk '$1>=200 && $1<300' events.log | wc -l
975
```

Now apply the definition. The valid events are everything except the client errors, because those are
not on us: `1000 - 20 = 980`. The good events are the successes: `975`. The availability SLI is the
ratio:

```console runnable
$ awk '$1>=200 && $1<300' events.log | wc -l                 # good = 975
975
$ awk '$1<400 || $1>=500' events.log | wc -l                 # valid = 980 (exclude 4xx)
980
$ awk 'BEGIN{printf "%.4f%%\n", 100*975/980}'
99.4898%
```

Ninety-nine point four nine percent of the requests we were on the hook for, we served. Note what
excluding the 4xx did: had we counted them as failures, the denominator would be 1000 and the "good"
would still be 975, dragging the number down to 97.5% for mistakes that were never ours to fix. The
exclusion is not cheating; it is measuring the thing the SLI is supposed to measure.

## A latency SLI is the same shape

Availability is not the only thing users feel. A request that returns `200` after nine seconds
returned the right answer to someone who already gave up. So latency gets its own SLI, and it has the
exact same ratio form -- you just have to turn a continuous number into a good/bad decision by picking
a **threshold**. "Good" is "served in under 300 ms"; the SLI is the fraction of served requests that
cleared the bar.

Measure it over the requests you actually served (the `2xx`), since the latency of a request you
failed is a separate story the availability SLI already told:

```console runnable
$ awk '$1>=200 && $1<300' events.log | wc -l                   # served = 975
975
$ awk '$1>=200 && $1<300 && $2<300' events.log | wc -l         # fast and served = 945
945
$ awk 'BEGIN{printf "%.4f%%\n", 100*945/975}'
96.9231%
```

Two SLIs, two ratios, both read straight off a log. A real service has a handful more -- durability
for stored data, correctness for a pipeline, freshness for a cache -- but every one of them is "the
fraction of valid events that were good," and that sameness is the point.

## The SLO is a target, chosen to be kept

An SLI is a measurement. An **SLO**, a Service Level Objective, is a *target* for that measurement
over a window: "99.9% of valid requests succeed, measured over 28 days." The SLI tells you where you
are; the SLO is where you have promised to be.

The number is a decision, and the most common way to get it wrong is to reach for 99.9% because it
sounds responsible. Our measured availability is 99.49%. Setting a 99.9% objective against a service
doing 99.49% means declaring yourself out of compliance on day one -- the target is not defensible,
because nothing about the current system supports it.

```console runnable
$ awk 'BEGIN{sli=99.4898; slo=99.9; print (sli>=slo)?"MEETS 99.9%":"MISSES 99.9%"}'
MISSES 99.9%
```

A defensible SLO comes from two places at once. First, measurement: you watch the SLI for weeks and
set the target at or just below what the service reliably delivers, so the objective is a promise you
can keep rather than an aspiration you will miss. Second, the **happiness test**: the target should
sit at the point where, if you are meeting it, users are happy, and if you are missing it, they are
not. A number tighter than the happiness point spends engineering effort buying reliability nobody can
feel; a number looser lets the service degrade past what users will tolerate while the dashboard still
says green.

And more nines is not better. Every nine you add costs roughly an order of magnitude more effort, and
a target of 100% is not merely expensive, it is a category error: it forbids ever taking the service
down for a deploy, forbids any dependency ever hiccuping, and -- as the next lesson shows -- leaves you
with zero budget to ship anything at all. The right SLO is the loosest one that keeps users happy.

```mermaid
flowchart TB
  M[Measure the SLI<br/>for weeks] --> C{Where is the<br/>happiness point?}
  C --> T[Set SLO at or below<br/>measured performance,<br/>near the happiness point]
  T --> Q{Meeting it?}
  Q -->|yes, with room| OK[Users happy,<br/>budget to spend]
  Q -->|no| F[Target indefensible,<br/>or the service needs work]
```

## SLI, SLO, SLA

Three acronyms, often confused, with a clean hierarchy. The **SLI** is the indicator -- the measured
number. The **SLO** is the objective -- the internal target for that number, the one your team holds
itself to. The **SLA**, a Service Level Agreement, is the contract you sign with a customer, with
money or credits attached when you miss it.

The practical rule is that your SLO is always *stricter* than your SLA. If the contract promises
99.9%, you run an internal objective of 99.95%, so that by the time you are at risk of owing refunds
you have already been paging yourself for a while. The SLA is the line where lawyers get involved; the
SLO is the line where engineers do, and you want the engineers to move first.

```quiz
id: sli-ratio-shape
question: "Why is an SLI almost always defined as the proportion of good events over valid events, rather than as a raw number like average latency or queue depth?"
options:
  - text: "A proportion is bounded between 0 and 1, aggregates cleanly, reads as a percentage, and turns directly into an error budget and a burn-rate alert"
    correct: true
  - text: "A proportion is cheaper to compute than an average, which matters at high request rates"
    correct: false
  - text: "Raw numbers cannot be measured at the load balancer, only inside the service"
    correct: false
  - text: "The ratio form is required by the SLA contract, so it is a legal rather than a technical choice"
    correct: false
explain: "The ratio form is what makes the rest of SLO practice work. Because it is bounded in [0,1], one minus the target is a well-defined error budget (next lesson), and the rate at which you consume that budget is a burn rate you can alert on (the lesson after). A metric that runs to infinity has no complement to spend and no natural budget. Cost and measurement location are real concerns but not the reason for the shape."
```

```quiz
id: sli-vantage
question: "Your service reports 99.99% availability from its application handler, but users complain. What is the most likely measurement error?"
options:
  - text: "The SLI is measured inside the service, so it misses requests that never reached the handler -- queue overflows, TLS timeouts, restarts -- which are exactly the ones users felt"
    correct: true
  - text: "The SLI counts 4xx client errors as failures, dragging the number down unfairly"
    correct: false
  - text: "The handler-side number is the user's number by definition, so the complaints must be about latency, not availability"
    correct: false
  - text: "The window is too short for 99.99% to be meaningful, so the number is noise"
    correct: false
explain: "An SLI measured inside the service inherits the gray-failure lie: it can only count requests that arrived at the place doing the counting, so anything that failed before the handler -- the load balancer queue was full, the handshake timed out, the process was restarting -- is invisible, and those are the requests the user actually experienced. Counting 4xx as failures would push the number down, not up, so it cannot explain a too-high reading. Measure as close to the user as you can, at the edge or the client."
```

```quiz
id: sli-defensible-slo
question: "A service's measured availability SLI is 99.49%. A manager asks for a 99.9% SLO because the competitor advertises three nines. Why is that SLO indefensible as stated?"
options:
  - text: "Nothing in the current system delivers 99.9%, so the target is out of compliance from day one; a defensible SLO is grounded in measured performance and the point where users are actually happy"
    correct: true
  - text: "99.9% is mathematically impossible to measure over a 28-day window"
    correct: false
  - text: "An SLO must always equal the SLA, and no SLA has been signed yet"
    correct: false
  - text: "Three nines is always too strict for any service, so the target should be 99%"
    correct: false
explain: "A target is defensible when the service can actually hold it and when meeting it means users are happy. Setting 99.9% against a service doing 99.49% declares yourself non-compliant immediately and tells you nothing you can act on. The honest options are to invest until the service reliably clears 99.9% and then adopt it, or to set the objective near the current, measured happiness point. Matching a competitor's slide is not a reason."
```

```quiz
id: sli-slo-sla
question: "Your SLA with a customer promises 99.9% availability with service credits if you miss. What should your internal SLO be?"
options:
  - text: "Stricter than the SLA -- for example 99.95% -- so you are paging yourselves and reacting well before you are at risk of owing credits"
    correct: true
  - text: "Exactly 99.9%, identical to the SLA, so the two numbers never disagree"
    correct: false
  - text: "Looser than the SLA -- for example 99.5% -- so you do not page yourselves for problems the contract tolerates"
    correct: false
  - text: "There should be no internal SLO; the SLA is the only target that matters because it has money attached"
    correct: false
explain: "The SLO is the engineering line and the SLA is the legal line, and you want the engineers to move first. An internal objective tighter than the contract means that by the time you are near breaching the SLA you have already been responding to the SLO miss, with budget and time to recover before any credits are owed. Matching them removes that safety margin; running the SLO looser defeats the purpose of having one."
```

## Practice

```task
id: xslo-compute-two-slis
title: "Compute an availability SLI and a latency SLI from a log"
goal: |
  Work in `/home/learner/lab/slo/compute`. The setup writes `events.log`, a deterministic access log
  of 1000 requests, one per line as `status latency_ms`. It contains server errors (5xx), client
  errors (4xx) and successes (2xx), and some successes are slow.

  Treat client errors as not your fault: exclude 4xx from the valid set entirely. Then compute and
  capture:

  1. `cap counts valid=<n> good=<n> server_err=<n>` -- the number of valid events (everything except
     4xx), the number of good events (2xx), and the number of server errors (5xx).
  2. `cap avail pct=<p>` -- the availability SLI as `good / valid`, as a percentage to four decimal
     places (use `printf "%.4f"`).
  3. `cap latency pct=<p>` -- the latency SLI: of the 2xx requests, the fraction served in under
     300 ms, as a percentage to four decimal places.
  4. `cap verdict meets_999=<true|false>` -- whether the availability SLI meets a 99.9% objective.

  Every number here is exact because the log is deterministic; the point is the definitions, not the
  measurement noise.
folder: /home/learner/lab/slo/compute
setup: |
  mkdir -p /home/learner/lab/slo/compute
  cd /home/learner/lab/slo/compute
  : > /tmp/evidence.jsonl
  awk 'BEGIN{for(i=1;i<=1000;i++){ if(i%200==0)s=503; else if(i%40==0)s=400; else s=200; lat=(i%33==0)?500:50; print s, lat }}' > events.log
hints:
  - "Valid events are everything that is not a 4xx: awk '$1<400 || $1>=500' events.log | wc -l gives 980."
  - "Good events are the 2xx: awk '$1>=200 && $1<300' events.log | wc -l gives 975."
  - "Fast served requests are 2xx with latency under 300: awk '$1>=200 && $1<300 && $2<300'."
  - "Compute a percentage with awk 'BEGIN{printf \"%.4f\", 100*g/v}' and the boolean with awk 'BEGIN{print (sli>=99.9)?\"true\":\"false\"}'."
checks:
  - name: "The three populations were counted correctly"
    run: assert-evidence counts --where valid=980 >/dev/null 2>&1 && assert-evidence counts --where good=975 >/dev/null 2>&1 && assert-evidence counts --where server_err=5 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The availability SLI is good over valid, four decimals"
    run: assert-evidence avail --where pct=99.4898 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The latency SLI counts fast 2xx over served 2xx"
    run: assert-evidence latency --where pct=96.9231 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The service misses a reflexive 99.9% objective"
    run: assert-evidence verdict --where meets_999=false >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/slo/compute
  valid=$(awk '$1<400 || $1>=500' events.log | wc -l)
  good=$(awk '$1>=200 && $1<300' events.log | wc -l)
  server_err=$(awk '$1>=500' events.log | wc -l)
  served=$good
  fast=$(awk '$1>=200 && $1<300 && $2<300' events.log | wc -l)
  avail=$(awk -v g="$good" -v v="$valid" 'BEGIN{printf "%.4f", 100*g/v}')
  lat=$(awk -v f="$fast" -v s="$served" 'BEGIN{printf "%.4f", 100*f/s}')
  meets=$(awk -v s="$avail" 'BEGIN{print (s>=99.9)?"true":"false"}')
  cap counts valid="$valid" good="$good" server_err="$server_err" >/dev/null 2>&1
  cap avail pct="$avail" >/dev/null 2>&1
  cap latency pct="$lat" >/dev/null 2>&1
  cap verdict meets_999="$meets" >/dev/null 2>&1
```

## What to carry away

An SLI is the proportion of good events over valid events, and that single shape -- a bounded ratio
read from a log the user's requests already pass through -- is what makes everything downstream work.
Measure it where the user stands, not inside the service, or you will inherit the gray-failure lie and
report health the user never felt. Decide once what "valid" excludes, so you stop re-arguing it mid
incident. Then set an SLO that is a target you have reason to keep: grounded in weeks of measurement,
sitting at the happiness point, stricter than any SLA, and deliberately not 100%, because the next
lesson is about what you buy with the gap between your objective and perfection.

```mistakes
- mistake: "Counting 4xx client errors as failures in the availability SLI"
  fix: "A 400 or a 404 is usually the client's mistake, not the service failing to serve, so it belongs in neither the good set nor the valid set -- exclude it from the denominator. Keep the ones that are really yours, like 429. Counting typos as outages makes the SLI react to things no engineering can fix and pushes you toward an indefensibly low target."
- mistake: "Measuring the SLI inside the service, from the application handler"
  fix: "The handler can only count requests that reached it, so it misses queue overflows, handshake timeouts and restarts -- the failures users actually hit. Measure as close to the user as you can: the load balancer, the edge, or the client. An inside-out SLI is the same gray-failure lie as a health check answered by the wrong thread pool."
- mistake: "Setting a 99.9% SLO because it sounds responsible, regardless of what the service does"
  fix: "A target the current system cannot hold is out of compliance from day one and tells you nothing actionable. Watch the SLI for weeks and set the objective at or just below reliable performance, near the point where meeting it means users are happy and missing it means they are not. Matching a competitor's advertised nines is not a reason."
- mistake: "Treating more nines as strictly better and aiming for 100%"
  fix: "Each added nine costs roughly ten times the effort, and 100% forbids deploys, forbids any dependency hiccup, and leaves zero error budget to ship with. The right SLO is the loosest one that keeps users happy; the gap below 100% is the budget the next lesson spends."
- mistake: "Setting the internal SLO equal to the customer SLA"
  fix: "The SLA is the legal line with credits attached; the SLO is the engineering line, and it should be stricter so you are reacting well before you are at risk of breaching the contract. Run 99.95% internally against a 99.9% SLA, so by the time refunds are in sight you have already been working the problem."
```
