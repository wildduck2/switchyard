---
id: provenance
title: "Provenance"
summary: "A derived value on its own is a number with no story. Months later someone asks why a customer's balance, credit limit or risk score is what it is, and if all you stored was the output you cannot answer -- you can only recompute from whatever the inputs happen to be now, which is not what they were then. Provenance is the discipline of recording, for every derived value, the exact inputs and the rule version that produced it, so the value can be explained and defended rather than merely asserted. This lesson builds an append-only source of truth, derives a value that carries its own lineage, and proves the invariant that makes provenance trustworthy: a derived value must equal the aggregate of exactly the inputs its provenance names."
minutes: 30
objectives:
  - "Separate a source of truth (immutable facts) from derived data computed over it, and say why the direction matters"
  - "Record provenance for a derived value: the exact input identifiers and the rule version that produced it"
  - "Trace a stored derived value back to the precise inputs it was computed from"
  - "State and check the provenance invariant: recomputing from the named inputs reproduces the stored value"
  - "Explain why overwriting a derived value in place destroys the ability to explain it"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Doing the Right Thing (Chapter 14), Data Provenance"
    url: https://dataintensive.net/
resources:
  - title: "W3C PROV-Overview: An Overview of the PROV Family of Documents"
    url: https://www.w3.org/TR/prov-overview/
    kind: spec
    note: "A standard vocabulary for describing how an entity was derived from other entities by an activity."
  - title: "Martin Fowler -- Event Sourcing"
    url: https://martinfowler.com/eaaDev/EventSourcing.html
    kind: article
    note: "Keep the facts as an append-only log and derive state from it, so the derivation can always be re-run."
---

A derived value is any number your system computed rather than was told: an account balance summed from
transactions, a credit limit from a scoring rule, a monthly total, a recommendation rank. It is the
output of a function applied to some inputs. The trouble is that a stored output remembers the answer
and forgets the question. Six months later a customer disputes their balance, a regulator asks why a
loan was priced the way it was, or an engineer finds a figure that looks wrong, and the only honest
thing you can say about a bare derived value is *this is the number we have*. You cannot say *this is
the number because of these specific facts run through this specific rule*, which is the only answer
that settles anything.

**Provenance** is the record of where a derived value came from. For each output you store not just the
value but the identifiers of the exact inputs it was computed from and the version of the rule that
computed it. With that record you can do the thing a bare value never lets you do: trace forward from
the answer to the facts, re-run the rule, and either reproduce the value exactly or discover that
something drifted. Provenance turns a number you assert into a number you can defend.

## The source of truth points one way

The precondition for provenance is a clean separation between facts and conclusions. Facts -- a payment
landed, an order shipped, a reading was taken -- are the **source of truth**. They are immutable: a
payment that happened cannot un-happen, so you append a correction, you never edit the original. A
derived value is a **conclusion** computed over some subset of those facts. The arrow runs one way,
from facts to conclusions, and it never runs back: nothing you compute changes what happened.

```mermaid
flowchart LR
  E1[event: +100] --> D[derive: balance]
  E2[event: -30] --> D
  E3[event: +50] --> D
  D --> V["balance = 120<br/>from {1,2,3}, rule v1"]
  V -. "explain / re-run" .-> E1
  V -. .-> E2
  V -. .-> E3
```

The dotted arrows are the point of the whole lesson. Because the facts are immutable and the derived
value names which of them it used, you can always walk back from the conclusion to its grounds. If the
facts were editable, or if the derived value named no inputs, those arrows would not exist and the
number would be unexplainable. Provenance is cheap to add at derivation time and impossible to add
afterwards, which is why it is a design decision, not a debugging tool.

## An append-only source of truth

Start a database and build the facts as an append-only table. Nothing in this table is ever updated or
deleted; a mistake is corrected by appending another event, never by editing the past.

```console runnable
$ docker network create prov
22048cfbccbb2d18351ac8c7287d394c578b37a3e1a977b077c85efb9d434f72
$ docker run -d --name pg --network prov \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17
9fc9bcdfe83d907e7ddcdaf12d9856fee3f8feffb50313f35224f151bbf4f49e
$ wait-for --timeout 60 -- docker exec pg pg_isready -U postgres -q
```

```console runnable
$ docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL'
CREATE TABLE events (
  event_id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  account    text NOT NULL,
  delta      int  NOT NULL,
  occurred_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO events(account, delta) VALUES
  ('acct-1',  100),
  ('acct-1',  -30),
  ('acct-2',  200),
  ('acct-1',   50);
SQL
CREATE TABLE
INSERT 0 4
```

Four facts. Three of them belong to `acct-1` and sum to 120; the one for `acct-2` is a distractor that
proves the derivation selects its inputs rather than swallowing the whole table.

## Deriving a value that carries its lineage

Now derive the balance for `acct-1`, and as you do, record which events went into it and which rule
version produced it. The derived row stores the value *and* the array of `event_id`s it summed *and*
the rule tag.

```console runnable
$ docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL'
CREATE TABLE balance_snapshots (
  account       text NOT NULL,
  balance       int  NOT NULL,
  source_events bigint[] NOT NULL,
  rule_version  text NOT NULL,
  computed_at   timestamptz NOT NULL DEFAULT now()
);
INSERT INTO balance_snapshots(account, balance, source_events, rule_version)
SELECT 'acct-1',
       sum(delta)::int,
       array_agg(event_id ORDER BY event_id),
       'sum-v1'
FROM events
WHERE account = 'acct-1';
SQL
CREATE TABLE
INSERT 0 1
```

The snapshot now holds a number and its story:

```console runnable
$ docker exec pg psql -U postgres -tAc "SELECT account, balance, source_events, rule_version FROM balance_snapshots"
acct-1|120|{1,2,4}|sum-v1
```

## Tracing the value back to its inputs

Because the snapshot names its inputs by identifier, explaining the value is a join, not a guess. Expand
the `source_events` array and fetch exactly those facts:

```console runnable
$ docker exec pg psql -U postgres -tAc "SELECT e.event_id, e.delta
>        FROM balance_snapshots s
>        JOIN events e ON e.event_id = ANY(s.source_events)
>       WHERE s.account = 'acct-1'
>       ORDER BY e.event_id"
1|100
2|-30
4|50
```

Three rows, the three deltas, each with the identity of the fact it came from. That is the explanation a
bare `120` could never give you. Notice what it does *not* do: it does not re-select by `account`. It
follows the identifiers the snapshot recorded, so even if someone later appends a fourth `acct-1` event,
the old snapshot still explains itself from the exact facts it actually used.

## The invariant that makes provenance trustworthy

Recording lineage is worthless if the lineage is wrong. The property that makes a provenance record
trustworthy is simple and checkable: **recomputing the rule over exactly the named inputs must reproduce
the stored value.** If it does not, the record is lying -- either the value was tampered with, the input
list is incomplete, or the rule you think produced it did not. So the audit is: sum the deltas of the
named events and compare to the stored balance.

```console runnable
$ docker exec pg psql -U postgres -tAc "SELECT s.balance = (SELECT sum(e.delta) FROM events e WHERE e.event_id = ANY(s.source_events))
>        FROM balance_snapshots s
>       WHERE s.account = 'acct-1'"
t
```

A `t` there is the whole claim: the stored value is exactly what its stated inputs and rule produce. This
is the same shape as the end-to-end correctness argument elsewhere in this part -- you do not trust that
the derivation was done right, you re-derive and check.

## Why overwriting destroys explanation

Contrast this with the design almost everyone writes first: a single `balances` row per account that you
`UPDATE` in place on every event. It is smaller and faster and it answers *what is the balance* instantly.
It cannot answer *why*. The moment you overwrite 100 with 70, the fact that 100 ever existed, and which
events justified it, is gone. There is no array of inputs, no rule tag, no history -- just the latest
number, floating free of the facts that produced it. When the dispute arrives, the best you can do is
recompute from whatever the events table looks like *now*, which is a different question than *what did
the rule produce from the facts as they were then*. An overwritten derived value is an opinion; a derived
value with provenance is an argument.

```task
id: prov-explain-the-balance
title: "Make a derived value explain itself"
goal: |
  The setup has started Postgres `pg`, created an append-only `events` table with four facts (three for
  `acct-1`, one for `acct-2`), and an empty `balance_snapshots` table with columns
  `account, balance, source_events bigint[], rule_version, computed_at`. No snapshot exists yet.

  Derive the balance for `acct-1` with provenance, then prove the record is honest.

  1. Insert one `balance_snapshots` row for `acct-1` whose `balance` is the sum of that account's deltas,
     whose `source_events` is the array of the `event_id`s you summed, and whose `rule_version` is
     `sum-v1`. Select only `acct-1` events.
  2. The `acct-2` event must not appear in the snapshot's `source_events`.

  The graded invariant is the provenance invariant: recomputing the rule over exactly the named inputs
  reproduces the stored balance, and the lineage names three events, none of them `acct-2`'s.
hints:
  - "array_agg(event_id ORDER BY event_id) collects the input identifiers while sum(delta) computes the value, in one SELECT over WHERE account = 'acct-1'."
  - "The invariant check compares s.balance to (SELECT sum(delta) FROM events WHERE event_id = ANY(s.source_events)); make them equal by summing the same rows you listed."
  - "cardinality(source_events) is the number of inputs the snapshot claims to have used."
setup: |
  docker rm -f pg >/dev/null 2>&1 || true
  docker network rm prov >/dev/null 2>&1 || true
  docker network create prov >/dev/null
  docker run -d --name pg --network prov -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17 >/dev/null
  wait-for --timeout 60 -- docker exec pg pg_isready -U postgres -q
  docker exec -i pg psql -U postgres -q -v ON_ERROR_STOP=1 <<'SQL'
  CREATE TABLE events (event_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, account text NOT NULL, delta int NOT NULL, occurred_at timestamptz NOT NULL DEFAULT now());
  CREATE TABLE balance_snapshots (account text NOT NULL, balance int NOT NULL, source_events bigint[] NOT NULL, rule_version text NOT NULL, computed_at timestamptz NOT NULL DEFAULT now());
  INSERT INTO events(account, delta) VALUES ('acct-1',100),('acct-1',-30),('acct-2',200),('acct-1',50);
  SQL
checks:
  - name: "the provenance invariant holds: recomputing from the named inputs reproduces the balance"
    run: docker exec pg psql -U postgres -tAc "SELECT s.balance = (SELECT sum(e.delta) FROM events e WHERE e.event_id = ANY(s.source_events)) FROM balance_snapshots s WHERE s.account='acct-1'"
    expect: "t"
    within: 15
  - name: "the stored balance is 120"
    run: docker exec pg psql -U postgres -tAc "SELECT balance FROM balance_snapshots WHERE account='acct-1'"
    expect: "120"
    within: 15
  - name: "the lineage names exactly three inputs"
    run: docker exec pg psql -U postgres -tAc "SELECT cardinality(source_events) FROM balance_snapshots WHERE account='acct-1'"
    expect: "3"
    within: 15
  - name: "no acct-2 event leaked into the lineage"
    run: docker exec pg psql -U postgres -tAc "SELECT count(*) FROM balance_snapshots s JOIN events e ON e.event_id = ANY(s.source_events) WHERE s.account='acct-1' AND e.account <> 'acct-1'"
    expect: "0"
    within: 15
solution: |
  docker exec -i pg psql -U postgres -q -v ON_ERROR_STOP=1 <<'SQL'
  INSERT INTO balance_snapshots(account, balance, source_events, rule_version)
  SELECT 'acct-1', sum(delta)::int, array_agg(event_id ORDER BY event_id), 'sum-v1'
  FROM events WHERE account = 'acct-1';
  SQL
```

```console runnable
$ docker rm -f pg
pg
$ docker network rm prov
prov
```

Provenance is the habit of never letting a derived value lose its story. You keep the facts immutable and
pointed-to, you record the inputs and the rule version at the moment of derivation, and you treat the
derived value as reproducible from those two things rather than as a standalone truth. The payoff is that
every number your system computed can be explained and defended, which the next two lessons build on: an
audit log makes the record of who-did-what tamper-evident, and reproducing a decision replays the inputs
through the pinned rule to get the same answer twice.

```quiz
id: prov-what-is-provenance
question: "What does a provenance record store for a derived value, beyond the value itself?"
options:
  - text: "The exact inputs it was computed from (by identifier) and the version of the rule that computed it, so the value can be re-derived and explained"
    correct: true
  - text: "A human-written comment describing roughly how the number was arrived at"
    correct: false
  - text: "A backup copy of the value in case the original is lost"
    correct: false
  - text: "The wall-clock time the value was read, so you know how fresh it is"
    correct: false
explain: "Provenance is the lineage of a derived value: the identifiers of the specific inputs that fed into it and the version of the rule applied to them. That pair is what lets you trace forward from the answer to the facts and re-run the rule to reproduce the value. A prose comment is not machine-checkable, a backup preserves the number but not its grounds, and a read timestamp is about freshness, not origin."
```

```quiz
id: prov-invariant
question: "What invariant makes a provenance record trustworthy rather than merely present?"
options:
  - text: "Recomputing the recorded rule over exactly the named inputs reproduces the stored value"
    correct: true
  - text: "The source_events array is non-empty"
    correct: false
  - text: "The derived value was written more recently than all of its inputs"
    correct: false
  - text: "The derived table has a foreign key to the events table"
    correct: false
  - text: "The rule_version string matches the current deployed code"
    correct: false
explain: "A lineage you cannot verify is just a claim. The check that matters is that re-deriving from exactly the inputs the record names, with the rule it names, yields the value it stores. If that fails, the record is lying: the value was altered, the input list is wrong, or a different rule produced it. A non-empty array, a newer timestamp, a foreign key or a matching version string are all things you might also want, but none of them proves the number follows from its stated grounds."
```

```quiz
id: prov-overwrite
question: "Why does updating a single balance row in place, instead of appending facts and deriving, make the value impossible to explain later?"
options:
  - text: "Overwriting discards the prior value and the inputs that justified it, so when the value is questioned you can only recompute from the current facts, which is a different question than what the rule produced then"
    correct: true
  - text: "In-place updates are slower, so there is no time to record provenance"
    correct: false
  - text: "A single row cannot store an integer, so the value is lost on write"
    correct: false
  - text: "Databases forbid reading a row after it has been updated"
    correct: false
explain: "The in-place design answers 'what is the balance' instantly and 'why is it that' never. Each UPDATE throws away the previous number and any record of which events justified it, leaving only the latest value floating free of its grounds. When a dispute arrives, recomputing from the events as they are now answers a different question than reproducing what the rule produced from the facts as they were at decision time. Provenance has to be captured at derivation; it cannot be reconstructed after the history is gone."
```

```mistakes
- mistake: "Storing only the derived value and planning to recompute it later if anyone asks"
  fix: "Recomputing later uses the inputs and rule as they are then, not as they were at derivation time, so it answers a different question. Record the exact input identifiers and the rule version at the moment you derive the value, because provenance is impossible to add after the facts have moved."
- mistake: "Editing source facts in place to fix a mistake"
  fix: "A fact that happened cannot un-happen; editing it silently rewrites the grounds of every value derived from it. Keep the source of truth append-only and correct a mistake by appending a compensating event, so old derivations still explain themselves from the facts they actually used."
- mistake: "Treating a lineage array as proof without ever checking it reproduces the value"
  fix: "A recorded list of inputs can be wrong or incomplete. Assert the provenance invariant -- re-derive from exactly the named inputs and compare to the stored value -- so the record is verified, not just present."
- mistake: "Re-selecting inputs by a filter (account, date range) when explaining an old derived value"
  fix: "A filter re-evaluated now can pick up facts that were appended after the value was derived. Follow the identifiers the provenance record stored, so the explanation uses the exact inputs the derivation used, not whatever matches the filter today."
```
