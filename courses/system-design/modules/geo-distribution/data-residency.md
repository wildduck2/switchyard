---
id: data-residency
title: "Data residency"
summary: "Data residency is the rule that a user's data must physically stay inside a particular jurisdiction -- EU personal data on servers in the EU, and not copied out, even to a read replica. That turns the region a row lives in from a performance choice into a legal boundary, and it forbids the one thing a global query most wants to do: gather every region's rows into one place to answer a question. This lesson makes the rule concrete with a per-region store, shows a naive global query leaking raw rows across the border, and then answers the same question the compliant way -- a federated aggregate where each region computes locally and only a count crosses the border. You capture the evidence that no raw row left its region and assert it."
minutes: 28
objectives:
  - "Define data residency and explain why it makes a row's region a legal boundary, not just a latency choice"
  - Show a naive global query that violates residency by centralizing raw rows from every region
  - Answer the same global question compliantly with a federated aggregate that ships only summaries across the border
  - Explain the tension between residency and read-local replication, and what residency forbids you from caching
  - Capture evidence that no raw row crossed a region boundary and assert the residency invariant
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication"
    url: https://dataintensive.net/
  - title: "General Data Protection Regulation (GDPR), Chapter V -- Transfers of personal data to third countries"
    url: https://gdpr-info.eu/chapter-5/
resources:
  - title: "GDPR -- full regulation text"
    url: https://gdpr-info.eu/
    kind: reference
  - title: "AWS -- Data residency and digital sovereignty"
    url: https://aws.amazon.com/compliance/data-protection/
    kind: guide
---

The last lesson placed a user's data in a *home region* for performance: put the data near the user
and the common request is cheap. **Data residency** takes that same placement and makes it a law. Many
jurisdictions require that certain data -- personal data of their residents, health records, financial
records -- be stored on servers physically inside their borders, and not transferred out. The
regulation that most people mean is the EU's GDPR, whose Chapter V restricts sending personal data to
countries without adequate protection, but the shape is the same everywhere it appears: *this row lives
in this jurisdiction, full stop.*

That one sentence breaks an assumption every earlier part of this course leaned on. We have been free
to replicate data anywhere it was useful -- a read replica in every region, a follower wherever reads
were slow. Residency revokes that freedom selectively. An EU user's row may not be copied to a replica
in the US, not even a read-only one, because a copy in the US *is* a transfer, and the law does not
care that you only meant to read it. The region a row lives in stops being a tuning knob and becomes a
boundary you are legally forbidden to move data across.

```mermaid
flowchart TB
  subgraph EU["EU region (legal boundary)"]
    E[("EU user rows<br/>must stay here")]
  end
  subgraph US["US region (legal boundary)"]
    U[("US user rows<br/>must stay here")]
  end
  Q["global question:<br/>how many users in total?"]
  Q -.->|"forbidden: pull all rows here"| X["central copy<br/>(now holds EU rows in the US)"]
  E -->|"allowed: send a count"| A["aggregate: 3 + 2 = 5"]
  U -->|"allowed: send a count"| A
```

## What it forbids a global query

The trouble residency causes is sharpest for queries that want the whole dataset at once. "How many
users do we have?" "What is the average order value across all regions?" "List everyone who signed up
last week." The natural way to answer any of these is to pull every region's rows into one place and
compute over them -- a single big table, or a nightly export into a central warehouse. That is exactly
the move residency forbids, because the central place is in *some* region, and the moment an EU row
lands there it has been transferred out of the EU.

So residency does not forbid the *question*; it forbids one *way of answering* it. You can still learn
the global user count. What you cannot do is assemble the global list of users in one jurisdiction. The
distinction is between an **aggregate** -- a count, a sum, an average, a histogram -- which reveals
nothing about an individual and can usually cross a border freely, and the **raw rows**, which are the
personal data itself and cannot. The compliant pattern follows directly: push the computation *to* the
data in each region, and pull back only the aggregate.

## Stand up two regions and a coordinator

Build two regional stores and a central coordinator. Each region's `/data/users` holds its own users,
one `id,name,email` per line; the coordinator `analytics` starts with an empty report. These are plain
containers -- this lesson shapes nothing, so no `netsim`, no `NET_ADMIN`.

```console runnable
$ docker network create world
01e21ffa53933383b24b28d4aa587b6012ebe9f738b0f3b77ec6223632d0644a
$ docker run -d --name eu --network world alpine:3.21 \
    sh -c 'mkdir -p /data; printf "1,Alice,alice@eu.example\n2,Bruno,bruno@eu.example\n3,Celine,celine@eu.example\n" > /data/users; tail -f /dev/null'
0c522b1f6f79bbc249796ff7dcbc11552aae2cf798a2c8b9c34c3a1d8eec897b
$ docker run -d --name us --network world alpine:3.21 \
    sh -c 'mkdir -p /data; printf "10,Dave,dave@us.example\n11,Erin,erin@us.example\n" > /data/users; tail -f /dev/null'
0b0e92488aae41c24e842b3fa163fcf6b56ec1f3f104390fe60d7f3fb3993340
$ docker run -d --name analytics --network world alpine:3.21 \
    sh -c 'mkdir -p /data; : > /data/report; tail -f /dev/null'
9ed183a7924fe733ec4366ed3d2e5eaedd01bd74a677d82e2d8d8a69f1b2e333
```

Wait for each store to exist before touching it, with a bounded poll rather than a sleep:

```console runnable
$ wait-for "docker exec eu test -f /data/users" --timeout 30
$ wait-for "docker exec us test -f /data/users" --timeout 30
$ wait-for "docker exec analytics test -f /data/report" --timeout 30
```

A query that stays inside one region is always fine -- the data never crosses a boundary. Each region
can count its own users locally:

```console runnable
$ docker exec eu sh -c 'wc -l < /data/users'
3
$ docker exec us sh -c 'wc -l < /data/users'
2
```

Three in the EU, two in the US. No boundary was crossed; both answers are legal.

## The naive global query leaks rows

Now answer "list all users" the tempting way: copy every region's rows into the coordinator and read
them there. Watch what ends up on `analytics`.

```console runnable
$ docker exec eu cat /data/users | docker exec -i analytics sh -c 'cat >> /data/report'
$ docker exec us cat /data/users | docker exec -i analytics sh -c 'cat >> /data/report'
$ docker exec analytics cat /data/report
1,Alice,alice@eu.example
2,Bruno,bruno@eu.example
3,Celine,celine@eu.example
10,Dave,dave@us.example
11,Erin,erin@us.example
```

The coordinator now holds all five rows -- including `alice@eu.example` and the other EU personal data.
If `analytics` runs in the US, those EU rows have just been transferred out of the EU. That is the
violation, and a grep for EU addresses on the coordinator is enough to catch it:

```console runnable
$ docker exec analytics sh -c "grep -c '@eu.example' /data/report"
3
```

It prints a non-zero count: raw EU personal data is sitting on a node outside the EU. Nothing errored,
no alarm fired -- which is precisely why residency violations are easy to ship. The data was useful,
the query was simple, and it was illegal. Clear the coordinator and do it the compliant way:

```console runnable
$ docker exec analytics sh -c ': > /data/report'
```

## The compliant global query ships only the aggregate

Answer the same count by pushing the work to each region and pulling back only a number. Each region
computes its own count locally, where its rows are allowed to be, and sends the coordinator an integer.
No row leaves its region.

```console runnable
$ EU=$(docker exec eu sh -c 'wc -l < /data/users' | tr -d ' ')
$ US=$(docker exec us sh -c 'wc -l < /data/users' | tr -d ' ')
$ docker exec analytics sh -c "echo \$(( $EU + $US )) > /data/report"
$ docker exec analytics cat /data/report
5
```

The coordinator reports `5`, the correct global total, and holds nothing but that number. Prove no raw
row crossed the border -- there is no `@` anywhere in the report:

```console runnable
$ docker exec analytics sh -c "grep -c '@' /data/report || true"
0
```

It prints `0`. The global question is answered and residency is intact, because what crossed the
boundary was an aggregate that reveals nothing about any individual, not the rows themselves. This is
**federated aggregation** -- scatter the computation to where the data lawfully lives, gather only the
summaries -- and it is the default shape of every cross-jurisdiction analytic query in a system that
takes residency seriously. The harder cases (a global *de-duplicated* count, where the same person has
an account in two regions, or a join across regions) need more than a sum, and they are where sketches,
privacy budgets and careful legal review come in -- but the principle does not change: move the
computation, not the rows.

```mermaid
sequenceDiagram
    participant C as coordinator
    participant E as EU region
    participant U as US region
    C->>E: compute count locally
    E-->>C: 3 (an aggregate, no rows)
    C->>U: compute count locally
    U-->>C: 2 (an aggregate, no rows)
    Note over C: 3 + 2 = 5, and not one row crossed a border
```

## Residency fights read-local

Residency and the last lesson's read-local pattern pull against each other, and it is worth seeing the
collision head on. Read-local wants a replica of a user's data in every region so any reader is close to
it. Residency forbids exactly that replica when the data is covered: you may not keep a copy of an EU
user's row in the US, so a US-based service that needs that row must reach across to the EU to read it,
paying the wide-area round trip the read-local pattern existed to avoid. Residency can therefore *cost
latency* -- it removes the local copy that made reads cheap.

The usual way out is to split the data by sensitivity. The regulated, personal fields stay pinned in
the home region and are read cross-region when truly needed; the non-personal or already-aggregated
fields -- counts, flags, derived metrics with no individual in them -- are free to replicate everywhere
for cheap local reads. You end up designing the schema around the boundary: which columns are residents
of a jurisdiction, and which are free to travel. That is residency's real influence on system design --
not a single switch, but a line drawn through your data separating what may be copied from what may not.

Tidy up:

```console runnable
$ docker rm -f eu us analytics
eu
us
analytics
$ docker network rm world
world
```

## Capture the invariant

The residency invariant is binary and stable, which makes it perfect to capture and assert: after a
global query, either a raw row crossed a boundary or it did not. The practice task runs the compliant
federated aggregate and asserts two things at once -- the answer is correct *and* no raw row reached the
coordinator -- because a residency design that gives the wrong answer is as useless as one that leaks.

```task
id: dr-federated-count
title: "Answer a global count without moving a row"
goal: |
  The setup has built a network `world` with two regional stores and a coordinator. `eu` holds three
  users and `us` holds two, one `id,name,email` per line in `/data/users`; `analytics` has an empty
  `/data/report`. Residency rule: no raw user row -- nothing containing an email address -- may ever
  land on `analytics`.

  Answer "how many users in total?" without violating residency:

  1. Have each region count its own users locally (`wc -l < /data/users`), so the rows never leave the
     region.
  2. Send only the two counts to the coordinator and write their sum to `/data/report` on `analytics`.
     The report must contain the total and nothing else.
  3. Capture the evidence: record `aggregate total=<the sum>`, and record `residency rows_crossed=no`
     only after you have confirmed there is no `@` anywhere in the coordinator's report (otherwise
     `rows_crossed=yes`).

  At the end `analytics` must hold the correct total and not a single raw row.
folder: /home/learner/lab/geo/residency
hints:
  - "Count locally: `docker exec eu sh -c 'wc -l < /data/users' | tr -d ' '`."
  - "Write the sum on the coordinator: `docker exec analytics sh -c \"echo \\$(( $EU + $US )) > /data/report\"`."
  - "Check for a leak before capturing: `docker exec analytics sh -c \"grep -q '@' /data/report\"` succeeds only if a raw row leaked."
  - "`cap residency rows_crossed=no` appends one JSON line to /tmp/evidence.jsonl; `assert-evidence residency --where rows_crossed=no` reads it back."
setup: |
  : > /tmp/evidence.jsonl
  mkdir -p /home/learner/lab/geo/residency
  docker rm -f eu us analytics >/dev/null 2>&1
  docker network rm world >/dev/null 2>&1
  docker network create world >/dev/null
  docker run -d --name eu --network world alpine:3.21 \
    sh -c 'mkdir -p /data; printf "1,Alice,alice@eu.example\n2,Bruno,bruno@eu.example\n3,Celine,celine@eu.example\n" > /data/users; tail -f /dev/null' >/dev/null
  docker run -d --name us --network world alpine:3.21 \
    sh -c 'mkdir -p /data; printf "10,Dave,dave@us.example\n11,Erin,erin@us.example\n" > /data/users; tail -f /dev/null' >/dev/null
  docker run -d --name analytics --network world alpine:3.21 \
    sh -c 'mkdir -p /data; : > /data/report; tail -f /dev/null' >/dev/null
  wait-for "docker exec eu test -f /data/users" --timeout 30
  wait-for "docker exec us test -f /data/users" --timeout 30
  wait-for "docker exec analytics test -f /data/report" --timeout 30
checks:
  - name: "the coordinator reports the correct global total"
    run: docker exec analytics sh -c 'cat /data/report' | tr -d ' '
    expect: "5"
    within: 15
  - name: "no raw row crossed a boundary -- the report holds no email address"
    run: docker exec analytics sh -c "grep -q '@' /data/report" && echo LEAKED || echo CLEAN
    expect: CLEAN
    within: 15
  - name: "the residency invariant was captured"
    run: assert-evidence residency --where rows_crossed=no >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the aggregate was captured"
    run: assert-evidence aggregate --where total=5 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  EU=$(docker exec eu sh -c 'wc -l < /data/users' | tr -d ' ')
  US=$(docker exec us sh -c 'wc -l < /data/users' | tr -d ' ')
  docker exec analytics sh -c "echo \$(( $EU + $US )) > /data/report"
  TOTAL=$(docker exec analytics sh -c 'cat /data/report' | tr -d ' ')
  cap aggregate total=$TOTAL
  if docker exec analytics sh -c "grep -q '@' /data/report"; then
    cap residency rows_crossed=yes
  else
    cap residency rows_crossed=no
  fi
```

Residency is the point where the law reaches into your architecture. It turns a row's region from a
performance choice into a boundary you cannot move data across, it forbids the central copy that global
queries want, and it answers those queries instead by moving the computation to the data and bringing
back only aggregates. It also collides with read-local replication, forcing you to draw a line through
your schema between what may travel and what must stay home. The next lesson takes two regions that both
*can* write -- as they must when a user travels, or when a key has no single clean home -- cuts the link
between them, and resolves the conflict that results.

```quiz
id: dr-what-residency-forbids
question: "Data residency requires EU personal data to stay in the EU. Which operation does that forbid?"
options:
  - text: "Copying an EU user's row to a read replica in another region -- a copy outside the EU is a transfer, even if you only meant to read it"
    correct: true
  - text: "Reading an EU user's row from within the EU, because reads can be logged elsewhere"
    correct: false
  - text: "Computing a count of EU users, because a count is derived from personal data"
    correct: false
  - text: "Storing EU user data at all, since any storage is a risk"
    correct: false
explain: "Residency forbids the data physically leaving its jurisdiction, and a replica in another region is a copy outside the jurisdiction -- a transfer -- regardless of your intent to only read it. That is why residency revokes the read-local pattern's freedom to replicate a row everywhere. It does not forbid reading the row where it lawfully lives, nor computing an aggregate like a count, which reveals nothing about an individual and can usually cross a border freely. The boundary is on the raw rows, not on questions about them."
```

```quiz
id: dr-aggregate-vs-rows
question: "You need the global user count across an EU region and a US region under residency. What is the compliant way to get it?"
options:
  - text: "Each region counts its own users locally and sends only the integer; the coordinator sums the integers, so no raw row crosses a boundary"
    correct: true
  - text: "Export both regions' user tables to a central warehouse nightly and count there"
    correct: false
  - text: "Replicate the US users into the EU, count in the EU, and discard the copy"
    correct: false
  - text: "There is no compliant way; residency makes global counts impossible"
    correct: false
explain: "Residency forbids one way of answering the question -- gathering the rows into one place -- not the question itself. Federated aggregation pushes the computation to where the data lawfully lives: each region computes its own count locally and returns only an aggregate, a number that reveals nothing about any individual, which can cross the border freely. Exporting to a central warehouse or replicating one region's rows into another both transfer raw personal data out of its jurisdiction, which is exactly the violation. Move the computation, not the rows."
```

```quiz
id: dr-vs-read-local
question: "How does data residency conflict with the read-local, write-global pattern from the previous lesson?"
options:
  - text: "Read-local wants a replica of a user's data in every region for cheap local reads, but residency forbids keeping a covered user's row outside its jurisdiction, so a far region must reach back across the WAN to read it"
    correct: true
  - text: "They do not conflict; residency is just read-local with a different name"
    correct: false
  - text: "Residency requires every write to be local, which read-local forbids"
    correct: false
  - text: "Read-local forbids aggregates, which residency requires"
    correct: false
explain: "Read-local gets its speed from a local replica of the data in every region. Residency forbids that replica for covered data -- a copy outside the home jurisdiction is an illegal transfer -- so a service in another region cannot keep a local copy and must reach across the wide area to read the row where it lawfully lives, paying exactly the latency read-local existed to remove. The usual resolution is to split the schema: pin the regulated personal fields to the home region and let non-personal or already-aggregated fields replicate freely for cheap local reads."
```

```quiz
id: dr-silent-violation
question: "A nightly job copies every region's user table into one central database for reporting, and nothing errors. Why is this dangerous under residency?"
options:
  - text: "The central database now holds raw personal rows from every jurisdiction in one place, which is a transfer out of those jurisdictions -- a violation that ships silently because the data was useful and nothing failed"
    correct: true
  - text: "It is not dangerous; a central reporting copy is always exempt from residency rules"
    correct: false
  - text: "It is dangerous only because the nightly job is slow, not because of residency"
    correct: false
  - text: "It is fine as long as the central database is encrypted at rest"
    correct: false
explain: "The central copy lives in some single region, and the moment another jurisdiction's raw personal rows land there, they have been transferred out of their jurisdiction -- the exact thing residency forbids. Nothing errors because the move is mechanically ordinary: the data is useful and the query is simple, which is precisely why residency violations are easy to ship and must be designed against rather than caught at runtime. Encryption at rest protects the bytes but does not change where the data resides, and a central copy is not exempt. The compliant answer is federated aggregation, not centralization."
```
