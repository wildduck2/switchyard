---
id: reproducing-a-decision
title: "Reproducing a decision"
summary: "Provenance tells you what inputs fed a value and audit logs tell you the record was not altered. This lesson closes the loop: given a decision your system made in the past -- a loan denied, a transaction flagged, a price set -- can you run it again and get the exact same answer? You can only if three things held still: the inputs as they were then, the rule version applied, and the determinism of the rule itself. This lesson builds a decision pipeline that snapshots its inputs and pins its rule version, replays a stored decision to reproduce it exactly, and then breaks reproduction on purpose by having the replay read live config instead of the snapshot -- the single most common way a 'reproduction' quietly diverges."
minutes: 32
objectives:
  - "Name the three things that must hold still for a past decision to be reproducible: inputs, rule version, determinism"
  - "Snapshot a decision's inputs and pin its rule version at the moment the decision is made"
  - "Replay the stored inputs through the pinned rule and reproduce the decision exactly"
  - "Show a replay diverge when it reads live, mutated config instead of the snapshotted inputs"
  - "Assert reproduction as an invariant over captured evidence rather than observing it live"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Doing the Right Thing (Chapter 14)"
    url: https://dataintensive.net/
resources:
  - title: "Martin Fowler -- Event Sourcing"
    url: https://martinfowler.com/eaaDev/EventSourcing.html
    kind: article
    note: "Replaying a recorded sequence of inputs through deterministic logic is exactly how an event-sourced system rebuilds state."
  - title: "W3C PROV-Overview: An Overview of the PROV Family of Documents"
    url: https://www.w3.org/TR/prov-overview/
    kind: spec
    note: "A decision is an activity; reproducing it means re-running the activity over the same entities."
---

A system that makes consequential decisions will, sooner or later, be asked to justify one. A loan was
denied, a claim was flagged as fraud, an account was suspended, a price was set. The honest form of the
justification is not a paragraph about the policy in general; it is *here is the exact decision, run
again, producing the exact same answer, from the exact facts and rule that produced it the first time*.
That is **reproducing a decision**, and it is the capability that makes provenance and auditing add up to
accountability rather than paperwork.

Reproduction sounds like it should be free -- you kept the data, you still have the code, just run it
again. It is not free, because three different things have to have held still, and ordinary systems let
all three move.

```mermaid
flowchart TB
  subgraph Need["reproduce the decision from T"]
    I["same inputs<br/>(as they were at T)"]
    R["same rule version<br/>(the logic at T)"]
    D["determinism<br/>(no now(), no randomness,<br/>no live lookups)"]
  end
  I --> OUT["same answer"]
  R --> OUT
  D --> OUT
  OUT -.->|"any one drifts"| DIV["different answer<br/>= failed reproduction"]
```

1. **The inputs** must be the inputs *as they were then*. If you re-read them now, a field someone edited
   since, or a new row that did not exist at decision time, changes the answer. Facts drift.
2. **The rule version** must be the logic *as it was then*. Deploy a new scoring rule on Tuesday and
   Monday's decisions can no longer be reproduced by the code now running. Logic drifts.
3. **Determinism.** Even with the right inputs and the right rule, if the rule consults `now()`, a random
   number, or a live config table, re-running it reads different ambient state and lands somewhere else.
   The environment drifts.

Get all three to hold and reproduction is exact. Let any one move and the "reproduction" is really a
fresh decision wearing the old one's name -- which is worse than no reproduction, because it looks
authoritative and is wrong.

## A decision that records enough to be reproduced

Build a small risk-decision pipeline. There is a versioned rule -- a threshold above which a transaction
is denied -- and a decision function that applies it. The crucial design choice is in what the decision
*stores*: not just the outcome, but the input amount, the rule version, and the threshold value the rule
used, snapshotted into the decision row. The snapshot is what makes the decision stand on its own,
independent of what the rule table says later.

```console runnable
$ docker network create decide
ae6074c7904ac2264754e60f986ef36f4ef5608a3eaced82657d8ee07de44cac
$ docker run -d --name pg --network decide \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17
d0dbbd2b94f449567ac26750cf508daf68e8d1901071a5334950be47bcf4dba3
$ wait-for --timeout 60 -- docker exec pg pg_isready -U postgres -q
```

```console runnable
$ docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL'
CREATE TABLE risk_rules (
  version   text PRIMARY KEY,
  threshold int  NOT NULL
);
INSERT INTO risk_rules VALUES ('risk-v1', 1000);

CREATE TABLE decisions (
  id             bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  amount         int  NOT NULL,
  rule_version   text NOT NULL,
  threshold_used int  NOT NULL,   -- snapshot of the rule input at decision time
  outcome        text NOT NULL,
  decided_at     timestamptz NOT NULL DEFAULT now()
);
SQL
CREATE TABLE
INSERT 0 1
CREATE TABLE
```

The decision function is deliberately pure: given an amount and a threshold, it returns `deny` or
`approve` with no reference to the clock, no randomness, and no reach into mutable state. The pipeline
looks up the live threshold *once*, at decision time, and writes it into the decision row alongside the
outcome.

```console runnable
$ docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL'
CREATE FUNCTION decide(p_amount int, p_threshold int)
RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN p_amount >= p_threshold THEN 'deny' ELSE 'approve' END;
$$;

CREATE FUNCTION make_decision(p_amount int, p_version text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE t int;
BEGIN
  SELECT threshold INTO t FROM risk_rules WHERE version = p_version;
  INSERT INTO decisions(amount, rule_version, threshold_used, outcome)
  VALUES (p_amount, p_version, t, decide(p_amount, t));
END;
$$;
SQL
CREATE FUNCTION
CREATE FUNCTION
```

Make a decision: a transaction of 1500 under `risk-v1`, whose threshold is 1000. Being over the line, it
is denied, and the decision row records the amount, the version, the threshold it used, and the outcome.

```console runnable
$ docker exec pg psql -U postgres -v ON_ERROR_STOP=1 -c "SELECT make_decision(1500, 'risk-v1')"
 make_decision
---------------

(1 row)
$ docker exec pg psql -U postgres -tAc "SELECT amount, rule_version, threshold_used, outcome FROM decisions WHERE id = 1"
1500|risk-v1|1000|deny
```

## Replaying it faithfully

Now reproduce it. The faithful replay feeds the decision's *own recorded inputs* -- its `amount` and its
snapshotted `threshold_used` -- back through the same pure `decide` function, and compares the result to
the stored `outcome`. Because the rule is deterministic and the inputs are the snapshot, the replay
cannot land anywhere but where the original did.

```console runnable
$ docker exec pg psql -U postgres -tAc "SELECT decide(amount, threshold_used) = outcome FROM decisions WHERE id = 1"
t
```

A `t` is a reproduced decision: same inputs, same rule, same answer. That is the record you hand to the
customer, the auditor or the regulator -- not an assurance that the policy is sound in general, but the
specific decision re-run to the same result.

## Breaking it the common way: reading live config

Here is the trap that turns a reproduction into a fresh decision. Suppose someone changes the rule --
raises `risk-v1`'s threshold from 1000 to 2000 (loosening it, though whether it ends up tighter or
looser does not matter for the point), which is a perfectly normal policy change.

```console runnable
$ docker exec pg psql -U postgres -v ON_ERROR_STOP=1 \
    -c "UPDATE risk_rules SET threshold = 2000 WHERE version = 'risk-v1'"
UPDATE 1
```

The faithful replay above still reproduces the old decision, because it used the snapshotted
`threshold_used = 1000`, which did not move. But watch what happens to a replay that does the natural,
wrong thing -- re-reads the threshold from the live `risk_rules` table instead of the snapshot:

```console runnable
$ docker exec pg psql -U postgres -tAc "SELECT decide(d.amount, r.threshold) = d.outcome
>        FROM decisions d JOIN risk_rules r ON r.version = d.rule_version
>       WHERE d.id = 1"
f
```

That returns `f`. The amount 1500 is now *below* the live threshold of 2000, so the live-config replay
computes `approve`, which disagrees with the stored `deny`. Nothing is broken; the rule change was
legitimate. What is broken is the replay's claim to be a reproduction. It read ambient state that drifted
since the decision, so it answered a question about *now* while pretending to answer one about *then*.
The faithful replay, pinned to the snapshot, still returns `t`:

```console runnable
$ docker exec pg psql -U postgres -tAc "SELECT decide(amount, threshold_used) = outcome FROM decisions WHERE id = 1"
t
```

This is why the snapshot is not an optimization -- it is the whole mechanism. A decision that stores only
its outcome and its rule *version* (a pointer into a mutable table) is not reproducible once anyone edits
that table, even though it looks like it recorded enough. Storing the resolved input values, not pointers
to them, is what freezes the decision.

## Assert reproduction over evidence

Whether a given replay reproduces its decision is a fact worth capturing rather than eyeballing, and the
course's evidence contract applies here too: capture each replay's result as it runs, then assert the
invariant over the record. The task replays every stored decision, captures whether each reproduced, and
asserts that all of them did -- against the snapshot, through the deterministic rule.

```task
id: repro-replay-the-decisions
title: "Reproduce past decisions exactly"
goal: |
  The setup has started Postgres `pg`, created `risk_rules` (version `risk-v1`, threshold 1000) and a
  `decisions` table, installed the pure `decide(amount, threshold)` function and a `make_decision`
  pipeline that snapshots `threshold_used` into each decision row, and recorded three decisions under
  `risk-v1`: amounts 500, 1500 and 1000. It then raised the live threshold to 2000 after the decisions
  were made, so the live rule no longer matches the snapshots.

  Reproduce every stored decision from its own snapshot and prove each one is exact.

  1. For each row in `decisions`, replay it faithfully: compute `decide(amount, threshold_used)` and
     compare to the stored `outcome`.
  2. Capture the result of each replay as the event `replay` with field `match` set to `t` if the
     reproduced outcome equals the stored one and `f` otherwise.

  Capture each replay with `cap` rather than observing it live, then the checks assert the invariant:
  three replays were recorded and every one reproduced its decision (`match=t`), none diverged.
hints:
  - "Replay faithfully from the snapshot, not the live table: decide(amount, threshold_used), never a join to risk_rules."
  - "Loop over ids: for id in 1 2 3; do m=$(docker exec pg psql -U postgres -tAc \"SELECT decide(amount, threshold_used)=outcome FROM decisions WHERE id=$id\"); cap replay match=$m; done."
  - "assert-evidence replay --count 3 confirms all three ran; --where match=t --count 3 confirms all three reproduced."
  - "A replay that joined risk_rules for the threshold would return f for the 1500 decision, because the live threshold moved to 2000 -- that is the divergence the lesson warns about."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pg >/dev/null 2>&1 || true
  docker network rm decide >/dev/null 2>&1 || true
  docker network create decide >/dev/null
  docker run -d --name pg --network decide -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17 >/dev/null
  wait-for --timeout 60 -- docker exec pg pg_isready -U postgres -q
  docker exec -i pg psql -U postgres -q -v ON_ERROR_STOP=1 <<'SQL'
  CREATE TABLE risk_rules (version text PRIMARY KEY, threshold int NOT NULL);
  INSERT INTO risk_rules VALUES ('risk-v1', 1000);
  CREATE TABLE decisions (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, amount int NOT NULL, rule_version text NOT NULL, threshold_used int NOT NULL, outcome text NOT NULL, decided_at timestamptz NOT NULL DEFAULT now());
  CREATE FUNCTION decide(p_amount int, p_threshold int) RETURNS text LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p_amount >= p_threshold THEN 'deny' ELSE 'approve' END;
  $$;
  CREATE FUNCTION make_decision(p_amount int, p_version text) RETURNS void LANGUAGE plpgsql AS $$
  DECLARE t int;
  BEGIN
    SELECT threshold INTO t FROM risk_rules WHERE version = p_version;
    INSERT INTO decisions(amount, rule_version, threshold_used, outcome) VALUES (p_amount, p_version, t, decide(p_amount, t));
  END; $$;
  SELECT make_decision(500,  'risk-v1');
  SELECT make_decision(1500, 'risk-v1');
  SELECT make_decision(1000, 'risk-v1');
  UPDATE risk_rules SET threshold = 2000 WHERE version = 'risk-v1';
  SQL
checks:
  - name: "all three decisions were replayed and captured"
    run: assert-evidence replay --count 3 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "every replay reproduced its decision from the snapshot"
    run: assert-evidence replay --where match=t --count 3 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "no replay diverged"
    run: assert-evidence replay --where match=f --count 0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  for id in 1 2 3; do
    m=$(docker exec pg psql -U postgres -tAc "SELECT decide(amount, threshold_used)=outcome FROM decisions WHERE id=$id")
    cap replay match=$m
  done
```

```console runnable
$ docker rm -f pg
pg
$ docker network rm decide
decide
```

Reproducing a decision is the end of the thread this module has been pulling. Provenance named the inputs;
the audit log kept the record of what happened honest; reproduction proves the decision follows from those
inputs and that rule, by producing it again. The discipline is always the same shape -- freeze what the
decision depended on, at the moment it depended on it, and keep the logic deterministic and versioned so
re-running it is re-running *it* and not its descendant. Systems that make decisions about people are
increasingly required to do exactly this, and the habit that makes it possible is cheap at decision time
and, like provenance, impossible to retrofit once the inputs and the rules have drifted apart.

```quiz
id: repro-three-things
question: "What three things must hold still for a past decision to be reproduced exactly?"
options:
  - text: "The inputs as they were then, the rule version as it was then, and the determinism of the rule (no clock, randomness or live lookups)"
    correct: true
  - text: "The database version, the operating system, and the network latency at decision time"
    correct: false
  - text: "The outcome, the timestamp, and the user who triggered the decision"
    correct: false
  - text: "A backup of the output, a comment explaining it, and the current code"
    correct: false
explain: "Reproduction fails if any one of three things drifts. The inputs must be the values as they stood at decision time, not re-read now, because facts get edited and rows get added. The rule version must be the logic as it was then, because deploys change the code. And the rule must be deterministic, because a rule that reads now(), a random source, or a mutable config table lands on different ambient state when re-run. Database and OS versions rarely change a pure decision's output; the outcome and timestamp are what you are trying to reproduce, not what reproduces it; and the current code is exactly the thing that may have drifted."
```

```quiz
id: repro-snapshot
question: "Why does the decision row store the resolved threshold value (threshold_used), not just the rule version that points into risk_rules?"
options:
  - text: "A version is a pointer into a mutable table; once someone edits that table, replaying through the live rule no longer reproduces the decision, whereas the snapshotted value cannot drift"
    correct: true
  - text: "Storing the integer is faster to read than joining to the rules table"
    correct: false
  - text: "The rule version string is not unique, so it cannot identify the rule"
    correct: false
  - text: "Postgres cannot join a decision row to a rules row after the fact"
    correct: false
explain: "The rule version is a reference, and a reference only reproduces the decision as long as what it points at never changes. The moment the threshold for risk-v1 is edited, a replay that re-reads risk_rules computes against the new value and can disagree with the stored outcome -- a legitimate policy change silently breaks reproduction. Snapshotting the resolved input value into the decision row freezes it: the replay uses the number the decision actually used. The point is correctness of reproduction, not read speed or join mechanics."
```

```quiz
id: repro-live-config
question: "A replay joins the decision to the live risk_rules table to get the threshold, and for one decision it now returns 'approve' where the stored outcome was 'deny'. What has actually happened?"
options:
  - text: "The threshold was changed after the decision, so the live-config replay is computing a fresh decision against today's rule while claiming to reproduce the old one; the faithful replay from the snapshot still matches"
    correct: true
  - text: "The original decision was wrong and has now been corrected by the replay"
    correct: false
  - text: "The decide function is non-deterministic and returns different answers each call"
    correct: false
  - text: "The decision row was corrupted, since a stored outcome can never disagree with a replay"
    correct: false
explain: "Nothing is broken and nothing was corrupted: the rule change from 1000 to 2000 was legitimate, and decide is pure, so it returns the same answer for the same arguments every time. The divergence comes entirely from the replay reading ambient state that drifted -- it fed the live threshold, not the snapshotted one, so it answered a question about the rule as it is now. The original decision was not wrong; it was made under the old threshold. The faithful replay, pinned to threshold_used, reproduces 'deny' exactly, which is what proves the divergence is the replay's fault, not the decision's."
```

```mistakes
- mistake: "Storing a decision's outcome and rule version but re-reading the rule's parameters from a live table at replay time"
  fix: "A version is a pointer, and the table it points into is mutable. Snapshot the resolved input values (the actual threshold, limit or weights the decision used) into the decision record, and replay from those, so a later edit to the rule table cannot change what you reproduce."
- mistake: "Re-selecting a decision's input facts by query at replay time"
  fix: "A filter re-run now can pick up edits and rows that did not exist at decision time. Capture the exact input values (or the immutable identifiers of the facts) when the decision is made, and replay from that frozen set."
- mistake: "Letting decision logic consult now(), a random source, or live config"
  fix: "Any ambient state the rule reads will differ on replay and move the answer. Make the decision function pure -- all of its inputs passed in explicitly -- and pass the clock value or random seed in as a recorded input if the logic truly needs one, so the replay can supply the same value."
- mistake: "Treating a replay through current code and current data as a reproduction"
  fix: "Running today's code over today's data answers what the system would decide now, not what it decided then. Pin the rule version and feed the snapshotted inputs, and assert the replayed outcome equals the stored one, so a reproduction is verified rather than assumed."
```
