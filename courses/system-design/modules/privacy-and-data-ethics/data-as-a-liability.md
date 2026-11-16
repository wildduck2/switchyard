---
id: data-as-a-liability
title: "Data as a liability"
summary: "Every schema review treats a new column as something gained. On the balance sheet, collected data is an asset. This lesson insists on the other half of the entry: every row you store is also a liability -- it can leak, be subpoenaed, be turned to a use you never intended, and it costs money and attention to secure for as long as you hold it. The liability scales with how much you keep and how long you keep it, and those are the two levers you actually control. You build a store that collects everything next to one that collects the minimum with a retention TTL, simulate a breach dump of both, and let the clock shed the minimized data on its own."
minutes: 28
objectives:
  - "Treat collected data as a liability as well as an asset, and name the four liabilities a stored row carries"
  - "Estimate a store's liability as a product of breach probability, per-row harm, row count and time held"
  - "Identify the two levers you control -- collect less, and keep it for less time -- and why they beat hardening alone"
  - "Build a minimized store with a retention TTL beside a collect-everything store and compare their blast radius under a breach"
  - "Capture the breach and the retention sweep as evidence and assert the invariant, not the live state"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Doing the Right Thing"
    url: https://dataintensive.net/
  - title: "GDPR Article 5 -- principles: data minimisation and storage limitation"
    url: https://gdpr-info.eu/art-5-gdpr/
resources:
  - title: "Redis key expiration (EXPIRE, TTL)"
    url: https://redis.io/docs/latest/commands/expire/
    kind: reference
    note: "A per-key TTL is the smallest honest retention policy: the data deletes itself when its usefulness ends."
---

Picture the schema review where someone proposes a new column. `last_known_location`, say, or
`full_date_of_birth`, or `device_fingerprint`. The instinct in the room is that a column is something
gained: more data, more things you could compute, more product you could build later. On the balance
sheet that instinct is literally correct -- collected data is booked as an asset, and companies are
valued on how much of it they hold.

This lesson is about the other half of the accounting entry, the one that rarely gets said out loud
in that review. Every row you store is also a **liability**. It is something that can be stolen,
something a court can compel you to hand over, something a future team can quietly repurpose into a
use the person who gave it to you never agreed to, and something you must pay -- in encryption, in
access control, in audits, in on-call attention -- to keep safe for every day you hold it. The asset
shows up when things go well. The liability shows up when they go wrong, and it is the part you were
not counting.

## Four ways a stored row costs you

A row sitting in a table is not inert. It carries at least four distinct liabilities, and they do not
overlap, so you pay all of them at once:

- **Breach.** If an attacker gets in, everything you stored is what they take. You cannot leak data
  you never collected. The size of the catastrophe is set the day you chose the schema, not the day
  of the incident.
- **Compulsion.** A subpoena, a warrant, a hostile government, a change of ownership -- any of these
  can turn data you collected for a benign reason into data you are forced to surrender for a reason
  you would never have chosen. "We will only use it for X" is a promise about your own intentions,
  not a property of the data.
- **Mission creep.** The analytics team, two years from now, will find the location history you kept
  "just in case" and build something with it, because it is there and it is useful. Data collected
  for one purpose drifts into others simply by existing. The only reliable guard against a secondary
  use is not having the data.
- **Cost of care.** Encryption, key rotation, access reviews, deletion workflows, breach-notification
  readiness, and the compliance surface of every regulation that applies to the data -- all of it is
  rent you pay for as long as the row exists, whether or not it is ever read again.

None of these depend on the data being *used*. They are the cost of it merely being *held*.

## The liability is a product, and you own two of the terms

It helps to put a shape on it. The expected cost of holding a body of data is, roughly:

```
liability  ~=  P(breach)  x  harm-per-row  x  rows  x  time-held
```

Look at which terms you can move. `P(breach)` you push down with security engineering, but you can
never reach zero, and the whole industry's history says you will eventually be on the wrong side of
it. `harm-per-row` is mostly fixed by what the data *is* -- a home address and a medical diagnosis
are inherently more harmful than an opaque session token. The two terms you genuinely control are the
last two: **how many rows** you collect, and **how long** you keep each one.

That is the entire argument for data minimization, and it is why minimization beats hardening as a
strategy. Hardening attacks one uncertain term that you can only ever shrink. Minimization attacks
two terms you can drive to zero: a field you did not collect contributes nothing to any breach,
forever, and a row you deleted last week cannot be in next week's leak.

```mermaid
flowchart TB
  F["A field someone proposes to collect"] --> Q1{"Needed for the<br/>stated purpose?"}
  Q1 -->|no| DROP["Do not collect it"]
  Q1 -->|yes| Q2{"Still useful<br/>in six months?"}
  Q2 -->|no| TTL["Collect it with a<br/>retention TTL"]
  Q2 -->|yes| KEEP["Collect and keep,<br/>and justify it"]
  DROP --> SMALL["Smaller blast radius"]
  TTL --> SMALL
  SMALL --> COST["liability ~= P(breach) x harm x rows x time"]
```

## A record has a lifecycle, and "forever" is a design choice

The default lifecycle of a row in most systems is: created, and then kept until someone remembers to
delete it, which is never. "Forever" is not a decision anyone made; it is what you get when you make
no decision. A record that minimizes its liability has a lifecycle with an end built in from the
start.

```mermaid
stateDiagram-v2
  [*] --> Collected
  Collected --> InUse: serves its stated purpose
  InUse --> Expired: retention TTL fires
  InUse --> Deleted: purpose ends, or the person asks
  Expired --> [*]
  Deleted --> [*]
```

The cheapest way to give a record an end is a time-to-live attached the moment it is written, so the
store itself deletes it when its usefulness runs out and no human has to remember. The rest of this
lesson builds that and measures what it buys you.

## Two stores, one breach

Start a store and put two kinds of data in it: a "collect everything" set of records that hoards
every identifier, and a "minimized" set that keeps only an opaque token and expires it on a short
retention timer. Then simulate the breach that eventually comes for both.

```console runnable
$ docker run -d --name vault redis:7-alpine
94c81675ffaa2859f9708227e64ff1ff3c9264baf7659a6301ed7476547e3ab8
$ wait-for --timeout 30 -- docker exec vault redis-cli PING
```

The collect-everything records carry direct identifiers and have no end date. This is the schema the
review waved through:

```console runnable
$ for i in 1 2 3; do docker exec vault redis-cli HSET max:user:$i \
    email "u$i@example.com" ip "10.0.0.$i" gps "51.5,-0.12" device "dev-$i"; done
4
4
4
```

The minimized records carry only an opaque token -- enough to recognise a returning session and
nothing that identifies a person -- and each one is written with a short retention TTL so it deletes
itself:

```console runnable
$ for i in 1 2 3; do docker exec vault redis-cli HSET min:user:$i token "t-$i"; \
    docker exec vault redis-cli EXPIRE min:user:$i 3; done
1
1
1
1
1
1
```

Now the breach. An attacker who gets in reads whatever is there. The damage is just a dump of the
store, so count how many records expose a direct identifier -- an `email` -- in each set:

```console runnable
$ docker exec vault redis-cli HGET max:user:1 email
u1@example.com
$ docker exec vault redis-cli HGET min:user:1 email
```

The collect-everything records hand the attacker three real email addresses, three IPs, three GPS
fixes. The minimized records hand over three meaningless tokens: the blast radius is a function of
the schema, decided long before the incident. Then let the clock run. The retention TTL expires the
minimized records on its own, while the hoarded ones sit there as a liability you are still holding:

```console runnable
$ wait-for --timeout 15 -- sh -c '[ "$(docker exec vault redis-cli EXISTS min:user:1 min:user:2 min:user:3)" = 0 ]'
wait-for: timed out after 15s waiting for: sh -c [ "$(docker exec vault redis-cli EXISTS min:user:1 min:user:2 min:user:3)" = 0 ]
--- last attempt ---
0: 1: [: missing ]
$ docker exec vault redis-cli EXISTS max:user:1 max:user:2 max:user:3
3
```

## What treating data as a liability actually changes

Three concrete habits fall out of taking the liability seriously, and they are the point of the
lesson:

1. **The default flips to not collecting.** The schema review's question stops being "could this
   field be useful?" -- almost any field could -- and becomes "do we need this to deliver the thing
   the person asked for?" A flashlight app does not need your contacts. If the answer is no, the
   cheapest, safest, most private design is the column that does not exist.
2. **Retention is the default, not the exception.** Every record gets an end date when it is written.
   "Keep forever" becomes a thing you have to argue for and justify, which is the right way round. A
   TTL you set once is a deletion workflow you never have to build, staff, or remember to run.
3. **You run the leak test before you collect.** For each field, ask: if this entire table were
   posted publicly tomorrow, how bad would it be? That single question reorders a schema fast. It is
   why mature systems tokenize, hash, or aggregate the sensitive fields they genuinely need and
   simply refuse the ones they do not.

Clean up the store:

```console runnable
$ docker rm -f vault
vault
```

The data your product collects is real revenue and real capability -- nobody is arguing it is
worthless. The argument is that the entry has two sides, and engineers are trained to see only one of
them. Hold both in view and most of data ethics stops being a compliance chore and becomes an
ordinary engineering trade-off: this capability, against this much liability, held for this long. The
next lesson takes the collection decision itself and ties it to consent.

```task
id: px-shrink-the-blast-radius
title: "Shrink the blast radius"
goal: |
  A Redis container `vault` is running and reachable. You will store the same three users two ways and
  prove that minimization and retention shrink what a breach can take.

  1. Store three "collect everything" records under keys `max:user:1..3`, each a hash with fields
     `email`, `ip`, `gps` and `device`, and no expiry.
  2. Store three "minimized" records under keys `min:user:1..3`, each a hash holding only a `token`
     field, and give each one a retention TTL of 3 seconds with `EXPIRE`.
  3. Simulate a breach dump: count how many records in each set expose an `email`. Capture the result
     as `breach_max` with field `leaked=1` if any `max` record exposed one (else `leaked=0`), and as
     `breach_min` with `leaked=1`/`leaked=0` the same way for the `min` records.
  4. Wait for the minimized records to expire on their own, then capture `retention_min` with
     `expired=1` if none of `min:user:1..3` still exist (else `expired=0`), and `retention_max` with
     `expired=1`/`expired=0` the same way for the `max` records.

  The breach outcome and the retention sweep are transient, so capture each with `cap` and let the
  checks assert the invariant over the evidence rather than racing the live store.
hints:
  - "`docker exec vault redis-cli HSET max:user:1 email u1@example.com ip 10.0.0.1 gps 51.5,-0.12 device dev-1` writes one hash in one call."
  - "`docker exec vault redis-cli EXPIRE min:user:1 3` attaches the retention timer; `EXISTS k1 k2 k3` returns how many of those keys still exist."
  - "Count exposed emails with a loop: `n=0; for i in 1 2 3; do [ -n \"$(docker exec vault redis-cli HGET max:user:$i email)\" ] && n=$((n+1)); done`, then `cap breach_max leaked=1` when n is above zero."
  - "`wait-for --timeout 15 -- sh -c '[ \"$(docker exec vault redis-cli EXISTS min:user:1 min:user:2 min:user:3)\" = 0 ]'` blocks until retention has swept them."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f vault >/dev/null 2>&1
  docker run -d --name vault redis:7-alpine >/dev/null
  wait-for --timeout 30 -- docker exec vault redis-cli PING
  docker exec vault redis-cli FLUSHALL >/dev/null
checks:
  - name: "the collect-everything store leaked a direct identifier"
    run: assert-evidence breach_max --where leaked=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the minimized store leaked no direct identifier"
    run: assert-evidence breach_min --where leaked=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "retention expired the minimized records on its own"
    run: assert-evidence retention_min --where expired=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the hoarded records are still there -- liability you kept"
    run: assert-evidence retention_max --where expired=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  for i in 1 2 3; do
    docker exec vault redis-cli HSET max:user:$i email "u$i@example.com" ip "10.0.0.$i" gps "51.5,-0.12" device "dev-$i" >/dev/null
  done
  for i in 1 2 3; do
    docker exec vault redis-cli HSET min:user:$i token "t-$i" >/dev/null
    docker exec vault redis-cli EXPIRE min:user:$i 3 >/dev/null
  done
  mx=0; for i in 1 2 3; do [ -n "$(docker exec vault redis-cli HGET max:user:$i email)" ] && mx=$((mx+1)); done
  mn=0; for i in 1 2 3; do [ -n "$(docker exec vault redis-cli HGET min:user:$i email)" ] && mn=$((mn+1)); done
  [ "$mx" -gt 0 ] && cap breach_max leaked=1 || cap breach_max leaked=0
  [ "$mn" -gt 0 ] && cap breach_min leaked=1 || cap breach_min leaked=0
  wait-for --timeout 15 -- sh -c '[ "$(docker exec vault redis-cli EXISTS min:user:1 min:user:2 min:user:3)" = 0 ]'
  alive_min=$(docker exec vault redis-cli EXISTS min:user:1 min:user:2 min:user:3)
  alive_max=$(docker exec vault redis-cli EXISTS max:user:1 max:user:2 max:user:3)
  [ "$alive_min" = 0 ] && cap retention_min expired=1 || cap retention_min expired=0
  [ "$alive_max" = 0 ] && cap retention_max expired=1 || cap retention_max expired=0
```

```quiz
id: dal-both-sides
question: "Why is it misleading to think of a newly collected column purely as an asset?"
options:
  - text: "Because the same row is also a liability: it can be breached, subpoenaed, repurposed, and must be secured for as long as it is held, and those costs land when things go wrong rather than when they go well"
    correct: true
  - text: "Because columns slow down queries, so more data always means worse performance"
    correct: false
  - text: "Because storage is expensive, and the disk cost usually exceeds the value of the data"
    correct: false
  - text: "Because assets must be depreciated on the balance sheet, which complicates accounting"
    correct: false
explain: "The asset side is real -- data drives product and revenue -- but it is only half the entry. Every stored row simultaneously carries breach exposure, legal compulsion, the risk of a future secondary use, and the ongoing cost of securing and complying. These are paid for merely holding the data, independent of whether it is ever used, and they surface during incidents, which is exactly when the asset framing has nothing to say."
```

```quiz
id: dal-the-levers
question: "Thinking of liability as P(breach) x harm-per-row x rows x time-held, which terms does data minimization attack, and why does that beat hardening alone?"
options:
  - text: "It attacks rows and time-held, which you can drive to zero: a field never collected and a row already deleted contribute nothing to any future breach, whereas hardening can only shrink P(breach) and never reach zero"
    correct: true
  - text: "It attacks P(breach) directly, by reducing the number of attackers interested in the system"
    correct: false
  - text: "It attacks harm-per-row, by making each individual record less sensitive"
    correct: false
  - text: "It attacks none of them; minimization is a legal requirement with no effect on breach cost"
    correct: false
explain: "Hardening works on P(breach), a term you can only ever shrink and that history says you will eventually lose. Harm-per-row is mostly fixed by what the data is. Minimization works on the two terms you fully control: collect fewer fields and rows, and hold each for less time. A column that does not exist cannot leak, ever, and a row deleted last week cannot be in next week's dump -- those are zeros, not reductions, which is why minimization is the stronger lever."
```

```quiz
id: dal-retention-default
question: "In a store that takes its liability seriously, what is the default lifecycle of a record, and how is it enforced cheaply?"
options:
  - text: "Every record is written with a retention TTL so it deletes itself when its usefulness ends; keeping something forever becomes the exception you must justify, not the default you fall into"
    correct: true
  - text: "Records are kept forever by default and deleted manually during an annual cleanup"
    correct: false
  - text: "Records are deleted only when a user explicitly requests erasure, since nothing else is legally required"
    correct: false
  - text: "Records are archived to cold storage, which removes the liability because cold storage cannot be breached"
    correct: false
explain: "\"Forever\" is what you get when nobody makes a decision, and it maximizes time-held. Attaching a TTL at write time gives each record an end without any human having to remember to run a deletion job -- the store sweeps it. That flips the burden of proof: keeping data indefinitely has to be argued for. Cold storage still holds the data and can still be compelled or breached, so it does not remove the liability; a shorter lifetime does."
```

```mistakes
- mistake: "Adding a field in a schema review because it might be useful later"
  fix: "\"Might be useful\" is true of almost every field and is not a reason to collect. Ask instead whether the field is needed to deliver what the person asked for. If not, the cheapest and most private design is the column that never exists, and it contributes zero to every future breach."
- mistake: "Treating data security as the whole answer to data risk"
  fix: "Hardening pushes on P(breach), which you can shrink but never zero, and it does nothing about subpoenas, secondary use, or the cost of care. Minimization and retention push on the row count and the time held, which you can drive to zero, and they reduce all four liabilities at once."
- mistake: "Keeping data forever because deleting it is extra work"
  fix: "Deletion as a manual job is work you will skip, so the data accumulates. A TTL set at write time is a deletion workflow you implement once and never run by hand; the store expires the record itself when its usefulness ends."
- mistake: "Relying on \"we will only ever use it for X\" to bound the risk of a dataset"
  fix: "That is a promise about present intentions, not a property of the data. Ownership changes, teams change, and courts compel. The only durable guard against a use you would not choose is not holding the data that enables it."
```
