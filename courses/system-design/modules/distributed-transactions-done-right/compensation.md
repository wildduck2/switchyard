---
id: compensation
title: "Compensation"
summary: "A saga has no rollback, because by the time a step fails the earlier steps have already committed and are permanent. The only way back is forward: run a compensating transaction for each committed step, in reverse order, that semantically undoes its effect with a new commit. This lesson fails the order saga at the inventory step with the stock sold out, then runs the compensations -- refund the payment, cancel the order -- in reverse. It shows why compensations must be idempotent and must not themselves be allowed to fail, and why a compensated saga is not the same as one that never ran."
minutes: 30
objectives:
  - "Explain why a saga cannot roll back, and why backward recovery means running compensating transactions in reverse order"
  - "Fail a saga midway and run the compensations that semantically undo the earlier committed steps"
  - "Make a compensation idempotent so a retried compensation does not over-correct"
  - "Say why a compensation must be designed to always eventually succeed, and what forward recovery is"
  - "Explain why a compensated saga is not identical to one that never ran -- semantic undo, not time travel"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Atomic Commit and Two-Phase Commit)"
    url: https://dataintensive.net/
  - title: "Sagas (Garcia-Molina & Salem, 1987)"
    url: https://www.cs.cornell.edu/andru/cs711/2002fa/reading/sagas.pdf
resources:
  - title: "Microservices Patterns (Chris Richardson) -- Managing transactions with sagas"
    url: https://www.manning.com/books/microservices-patterns
    kind: book
  - title: "Building Microservices, 2nd ed (Sam Newman) -- Workflow (Sagas)"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
    kind: book
---

In the last lesson the saga ran to the end. Now the inventory step fails -- the widget is sold out by
the time we get there -- and we have to deal with the two steps that already committed. This is where
a saga earns or loses its keep.

There is no rollback. By the time the inventory step fails, the order was created and committed, and
the payment was captured and committed. Those are not pending changes sitting behind a lock that a
`ROLLBACK` could discard; they are durable facts in two other databases, visible to everyone since the
moment they committed. The database that holds the money has no idea it is part of a saga and no reason
to give the money back.

So the way back is forward. For each step `Ti` that committed, you define a **compensating
transaction** `Ci` that semantically reverses it -- refund the money `T2` took, cancel the order `T1`
created -- and when a later step fails you run the compensations for the committed steps **in reverse
order**. This is called **backward recovery**: you cannot un-commit, so you commit something new that
counteracts the effect.

```mermaid
sequenceDiagram
  participant Or as Orchestrator
  participant O as Order svc
  participant P as Payment svc
  participant I as Inventory svc
  Or->>O: T1 create order #43
  O-->>Or: pending (committed)
  Or->>P: T2 capture payment 30
  P-->>Or: debited (committed)
  Or->>I: T3 reserve stock
  I-->>Or: FAIL -- sold out
  Note over Or: no rollback possible;<br/>compensate in reverse
  Or->>P: C2 refund payment 30
  P-->>Or: refunded (committed)
  Or->>O: C1 cancel order #43
  O-->>Or: cancelled (committed)
```

Notice the shape: the forward steps go `T1, T2, T3`; the compensations go `C2, C1` -- the committed
steps only, and in the opposite order. `T3` never committed, so it has nothing to compensate. The
order of compensation matters whenever the steps are not independent; reversing it is the safe default
because it unwinds the most recent commitments first, the same way you pop a stack.

## Fail the saga and watch the half-done state

Build the three services again, but this time inventory starts sold out -- zero widgets -- so the
reservation will fail.

```console runnable
$ docker run -d --name bank -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine
c4eebbbbea305fc6202b6fc548f11cb38fa4f756911320e61d203f6d0764a979
$ wait-for "docker exec bank pg_isready -U postgres" --timeout 60
$ docker exec bank psql -U postgres -q -c "CREATE DATABASE order_svc" -c "CREATE DATABASE payment_svc" -c "CREATE DATABASE inventory_svc"
$ docker exec bank psql -U postgres -d payment_svc -q -c "CREATE TABLE accounts (name text primary key, balance int); INSERT INTO accounts VALUES ('alice', 100);"
$ docker exec bank psql -U postgres -d inventory_svc -q -c "CREATE TABLE stock (sku text primary key, qty int); INSERT INTO stock VALUES ('widget', 0);"
$ docker exec bank psql -U postgres -d order_svc -q -c "CREATE TABLE orders (id int primary key, customer text, sku text, amount int, status text);"
```

Run the forward path. `T1` and `T2` commit as before:

```console runnable
$ docker exec bank psql -U postgres -d order_svc -c "INSERT INTO orders VALUES (43, 'alice', 'widget', 30, 'pending')"
INSERT 0 1
$ docker exec bank psql -U postgres -d payment_svc -c "UPDATE accounts SET balance = balance - 30 WHERE name = 'alice' AND balance >= 30"
UPDATE 1
```

`T3` reserves stock only if `qty >= 1`. It is sold out, so the guarded update changes zero rows -- the
step fails. `UPDATE 0` is how you detect it:

```console runnable
$ docker exec bank psql -U postgres -d inventory_svc -c "UPDATE stock SET qty = qty - 1 WHERE sku = 'widget' AND qty >= 1"
UPDATE 0
```

The system is now in the half-done state the saga lesson warned about: the order exists, the money is
gone, and no stock was reserved. Left here it is a customer charged for nothing. Prove it before you
fix it:

```console runnable
$ docker exec bank psql -U postgres -d payment_svc -tAc "SELECT balance FROM accounts WHERE name='alice'"
70
$ docker exec bank psql -U postgres -d order_svc -tAc "SELECT status FROM orders WHERE id=43"
pending
```

## Compensate in reverse

`T3` did not commit, so there is nothing to compensate for it. The committed steps are `T2` then `T1`,
so you compensate `C2` then `C1`. `C2` refunds the money the payment service took:

```console runnable
$ docker exec bank psql -U postgres -d payment_svc -c "UPDATE accounts SET balance = balance + 30 WHERE name = 'alice'"
UPDATE 1
```

`C1` cancels the order the order service created. Note that it does not delete the row -- a cancelled
order is a fact worth keeping, and deleting it would throw away the evidence that any of this happened:

```console runnable
$ docker exec bank psql -U postgres -d order_svc -c "UPDATE orders SET status = 'cancelled' WHERE id = 43"
UPDATE 1
```

The money is back and the order is cancelled. The saga failed cleanly: no stock lost, no money lost,
and a cancelled order on the books that says so.

```console runnable
$ docker exec bank psql -U postgres -d payment_svc -tAc "SELECT balance FROM accounts WHERE name='alice'"
100
$ docker exec bank psql -U postgres -d order_svc -tAc "SELECT status FROM orders WHERE id=43"
cancelled
```

## Compensations must be idempotent

Here is the trap that makes compensation harder than it looks. The orchestrator fails the inventory
step, fires the refund, and then crashes before it records that the refund happened. Recovery restarts,
reads the saga log, sees the refund was never marked done, and fires it again. If the refund is a plain
`balance + 30`, alice is now refunded twice and up 30 on where she started.

```console runnable
$ docker exec bank psql -U postgres -d payment_svc -c "UPDATE accounts SET balance = balance + 30 WHERE name = 'alice'"
UPDATE 1
$ docker exec bank psql -U postgres -d payment_svc -tAc "SELECT balance FROM accounts WHERE name='alice'"
130
```

That `130` is the bug. Because a saga retries -- the whole point of the log is that a recovery process
re-runs steps it is unsure about -- **every compensation must be idempotent**: running it twice must
leave the same state as running it once. The fix is to make the compensation record that it ran and
refuse to run again, keyed on the saga. Give the payment service a ledger of refunds keyed on the
order, and do the refund and the ledger write in one local transaction so the guard and the effect
cannot come apart:

```console runnable
$ docker exec bank psql -U postgres -d payment_svc -c "UPDATE accounts SET balance = 100 WHERE name='alice'; CREATE TABLE refunds (order_id int primary key);"
UPDATE 1
CREATE TABLE
$ docker exec -i bank psql -U postgres -d payment_svc <<'SQL'
BEGIN;
INSERT INTO refunds VALUES (43) ON CONFLICT DO NOTHING;
UPDATE accounts SET balance = balance + 30
  WHERE name='alice' AND EXISTS (SELECT 1 FROM refunds WHERE order_id=43)
  AND (SELECT count(*) FROM refunds WHERE order_id=43) = 1;
COMMIT;
SQL
BEGIN
INSERT 0 1
UPDATE 1
COMMIT
```

That is fiddly on purpose; the clean version keys the whole thing on the insert. Run the idempotent
refund a second time and the `ON CONFLICT DO NOTHING` makes the insert a no-op, so the balance does
not move:

```console runnable
$ docker exec -i bank psql -U postgres -d payment_svc <<'SQL'
BEGIN;
WITH ins AS (INSERT INTO refunds VALUES (43) ON CONFLICT DO NOTHING RETURNING order_id)
UPDATE accounts SET balance = balance + 30 WHERE name='alice' AND EXISTS (SELECT 1 FROM ins);
COMMIT;
SQL
BEGIN
UPDATE 0
COMMIT
$ docker exec bank psql -U postgres -d payment_svc -tAc "SELECT balance FROM accounts WHERE name='alice'"
130
```

The balance stayed at 130 because the second attempt found the refund already recorded and did
nothing. The pattern -- a key you insert exactly once, and an effect guarded by that insert, both in
one local transaction -- is how every real compensation is made safe to retry, and it is the same
idempotency key idea you apply to any write that crosses a network.

## Why compensation is not rollback

Two things look like rollback here and are not, and a designer who confuses them ships bugs.

First, a compensation is a **new committed transaction**, visible to everyone, with its own place in
history. There was a window -- between `T2` and `C2` -- where the money really was gone, and anything
that read the balance in that window saw 70, correctly. A downstream system may have reacted to that:
a fraud check may have run, a "payment received" email may have gone out. Compensation undoes the
balance; it does not reach into the past and un-send the email. This is **semantic undo**, not time
travel, and some effects (an email, a shipped box, a notified partner) cannot be fully undone at all,
only apologised for with a second effect (a correction email, a return label).

Second, a compensation **cannot be allowed to fail permanently**. There is no compensation for a
compensation -- if refunding the money fails and you give up, you are back to a customer charged for
nothing, with no step left to fix it. So compensations are designed to always eventually succeed:
retried until they do, made idempotent so the retries are safe, and targeted at resources (your own
databases) that you control well enough to guarantee the retry will land. A step whose compensation
cannot be guaranteed -- "un-launch the missiles" -- is a step you must order late in the saga, after
everything that might fail, or redesign so it is reversible.

```mermaid
flowchart TB
  F["Later step fails"] --> R{"Backward or forward recovery?"}
  R -->|backward| B["Compensate committed steps in reverse<br/>Ci must be idempotent and always eventually succeed"]
  R -->|forward| FW["Retry the failed step until it succeeds<br/>for steps that must complete, not undo"]
  B --> E["Saga ends in a clean, compensated state"]
  FW --> E2["Saga completes forward"]
```

The other direction, mentioned in that diagram, is **forward recovery**: for a step that must happen
and cannot sensibly be undone, you do not compensate the saga backward at all -- you retry the stuck
step until it succeeds. Real sagas mix the two: a pivot step divides the saga into an early part that
compensates backward on failure and a later part that only ever rolls forward.

```quiz
id: cp-no-rollback
question: "The inventory step fails after the order and payment steps have committed. Why can't the saga just roll back?"
options:
  - text: "The earlier steps are already committed and durable in other databases, visible to everyone; there is no pending transaction to discard, so the only way back is to commit new compensating transactions that reverse their effects"
    correct: true
  - text: "Rollback would work, but PostgreSQL disables it across multiple databases"
    correct: false
  - text: "The steps can be rolled back, but only within 30 seconds of committing"
    correct: false
  - text: "Rollback is possible; the saga simply chooses not to for performance"
    correct: false
explain: "A rollback discards uncommitted changes held behind a lock. In a saga the earlier steps committed the instant they finished, in databases that do not know they are part of a saga, and their effects have been visible ever since. Nothing is pending to discard. Backward recovery is the answer: for each committed step run a compensating transaction -- a new commit -- that semantically reverses it, in reverse order, undoing the most recent commitments first."
```

```quiz
id: cp-reverse-order
question: "Forward steps ran T1 (create order), T2 (capture payment), then T3 (reserve stock) failed. Which compensations run, and in what order?"
options:
  - text: "C2 (refund) then C1 (cancel order) -- only the committed steps, in reverse order; T3 never committed so it has nothing to compensate"
    correct: true
  - text: "C1 then C2 then C3, all three, in forward order"
    correct: false
  - text: "C3 then C2 then C1, all three, in reverse order"
    correct: false
  - text: "Only C3, because that is the step that failed"
    correct: false
explain: "T3's guarded update changed zero rows, so it never committed and there is nothing to undo for it. The committed steps are T1 and T2, and you compensate them in reverse: C2 refunds the payment, then C1 cancels the order. Reversing the order unwinds the most recent commitments first, which is the safe default whenever the steps are not independent."
```

```quiz
id: cp-idempotent
question: "Why must a compensating transaction be idempotent, and how do you make a refund idempotent?"
options:
  - text: "A recovery process re-runs steps it is unsure about, so a compensation can fire twice; key the refund on the order with a uniquely-inserted row and guard the balance change on that insert, both in one local transaction, so a second run is a no-op"
    correct: true
  - text: "Idempotency makes it faster; you achieve it by adding an index on the accounts table"
    correct: false
  - text: "It need not be idempotent, because the orchestrator guarantees each compensation runs exactly once"
    correct: false
  - text: "You make it idempotent by running it inside a 2PC transaction across both databases"
    correct: false
explain: "The saga log exists so recovery can re-run anything it cannot confirm completed, which means a compensation may run more than once. A plain balance + 30 run twice refunds twice. Make the refund record that it happened -- insert a row keyed on the order id with ON CONFLICT DO NOTHING -- and guard the balance change on that insert succeeding, both in one local transaction. The second attempt finds the row already there and changes nothing, so running it twice equals running it once."
```

```quiz
id: cp-not-rollback
question: "In what sense is a compensated saga not the same as a saga that never ran?"
options:
  - text: "Compensation is semantic undo via new commits, not time travel: there was a real window where the intermediate state was visible and acted on, and some effects (an email sent, a box shipped) cannot be undone, only counteracted"
    correct: true
  - text: "They are identical; compensation restores the exact prior state including all observers"
    correct: false
  - text: "A compensated saga leaves the databases corrupted, unlike one that never ran"
    correct: false
  - text: "There is no difference in the data, but compensation is slower"
    correct: false
explain: "Each forward step committed a visible change, and each compensation commits a new change that counteracts it -- but between the two, the intermediate state was real and observable, and downstream systems may have reacted to it (a fraud check, a confirmation email). Compensation reverses the balance; it cannot un-send the email. Some effects are irreversible and can only be apologised for with a further effect, which is why steps with un-compensatable effects are ordered late or redesigned to be reversible."
```

## Practice

```task
id: xcp-fail-and-compensate
title: "Fail a saga at inventory and compensate in reverse"
goal: |
  The setup has built `bank` with three databases. Alice has 100 in `payment_svc`; inventory is sold
  out (`widget` qty 0) in `inventory_svc`; `order_svc` is empty. There is a `refunds` table in
  `payment_svc` keyed on `order_id` for idempotent refunds.

  Run the saga for order 43 (alice, one widget, amount 30), fail at the inventory step, and compensate:

  1. In `order_svc`, create order 43 with status `pending`. Capture `cap step name=create ok=1`.
  2. In `payment_svc`, debit alice by 30 (guarded by `balance >= 30`). Capture `cap step name=pay ok=1`.
  3. In `inventory_svc`, try to reserve one widget with `UPDATE stock SET qty = qty - 1 WHERE sku='widget' AND qty >= 1`.
     It changes zero rows because stock is 0. Capture the failure: `cap step name=reserve ok=0`.
  4. Because the reserve failed, compensate the committed steps in reverse. First the refund, made
     idempotent, in one transaction:
     `WITH ins AS (INSERT INTO refunds VALUES (43) ON CONFLICT DO NOTHING RETURNING order_id) UPDATE accounts SET balance = balance + 30 WHERE name='alice' AND EXISTS (SELECT 1 FROM ins)`.
     Capture `cap comp name=refund ok=1`.
  5. Then cancel the order: set order 43 to `cancelled` (do not delete it). Capture `cap comp name=cancel ok=1`.

  Run the refund step a second time to prove it is idempotent: the balance must not move past 100.

  Capture each outcome to evidence so the checks assert on the record, not on a live race.
folder: /home/learner/lab/dtx/compensate
setup: |
  mkdir -p /home/learner/lab/dtx/compensate
  : > /tmp/evidence.jsonl
  docker rm -f bank >/dev/null 2>&1 || true
  docker run -d --name bank -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine >/dev/null
  wait-for "docker exec bank pg_isready -U postgres" --timeout 60
  docker exec bank psql -U postgres -q -c "CREATE DATABASE order_svc" -c "CREATE DATABASE payment_svc" -c "CREATE DATABASE inventory_svc" >/dev/null
  docker exec bank psql -U postgres -d payment_svc -q -c "CREATE TABLE accounts (name text primary key, balance int); INSERT INTO accounts VALUES ('alice', 100); CREATE TABLE refunds (order_id int primary key);" >/dev/null
  docker exec bank psql -U postgres -d inventory_svc -q -c "CREATE TABLE stock (sku text primary key, qty int); INSERT INTO stock VALUES ('widget', 0);" >/dev/null
  docker exec bank psql -U postgres -d order_svc -q -c "CREATE TABLE orders (id int primary key, customer text, sku text, amount int, status text);" >/dev/null
hints:
  - "Detect the failed reserve by the guard changing zero rows: stock is 0, so `qty >= 1` matches nothing."
  - "The idempotent refund guards the balance change on a one-time insert into `refunds`; a second run hits ON CONFLICT DO NOTHING and the balance stays put."
  - "Cancel with `UPDATE orders SET status='cancelled' WHERE id=43`; keep the row so the cancellation is on the books."
  - "`assert-evidence comp --where name=refund --count 2` would see two refund captures if you capture both runs; capture the refund outcome once, and just re-run the SQL to prove idempotency."
checks:
  - name: "the reserve step was recorded as failed"
    run: assert-evidence step --where name=reserve >/dev/null && assert-evidence step --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "both compensations were recorded"
    run: assert-evidence comp --where ok=1 --count 2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the money was refunded exactly once -- balance back to 100"
    run: docker exec bank psql -U postgres -d payment_svc -tAc "SELECT balance FROM accounts WHERE name='alice'"
    expect: "100"
    within: 15
  - name: "the order ends cancelled, not deleted"
    run: docker exec bank psql -U postgres -d order_svc -tAc "SELECT status FROM orders WHERE id=43"
    expect: "cancelled"
    within: 15
  - name: "no stock was reserved"
    run: docker exec bank psql -U postgres -d inventory_svc -tAc "SELECT qty FROM stock WHERE sku='widget'"
    expect: "0"
    within: 15
solution: |
  cd /home/learner/lab/dtx/compensate
  docker exec bank psql -U postgres -d order_svc -c "INSERT INTO orders VALUES (43,'alice','widget',30,'pending')" && cap step name=create ok=1
  docker exec bank psql -U postgres -d payment_svc -c "UPDATE accounts SET balance = balance - 30 WHERE name='alice' AND balance >= 30" && cap step name=pay ok=1
  reserved=$(docker exec bank psql -U postgres -d inventory_svc -tAc "WITH u AS (UPDATE stock SET qty = qty - 1 WHERE sku='widget' AND qty >= 1 RETURNING 1) SELECT count(*) FROM u")
  if [ "$reserved" = "0" ]; then
    cap step name=reserve ok=0
    docker exec -i bank psql -U postgres -d payment_svc <<'SQL'
  BEGIN;
  WITH ins AS (INSERT INTO refunds VALUES (43) ON CONFLICT DO NOTHING RETURNING order_id)
  UPDATE accounts SET balance = balance + 30 WHERE name='alice' AND EXISTS (SELECT 1 FROM ins);
  COMMIT;
  SQL
    cap comp name=refund ok=1
    docker exec bank psql -U postgres -d order_svc -c "UPDATE orders SET status='cancelled' WHERE id=43" && cap comp name=cancel ok=1
  fi
  docker exec -i bank psql -U postgres -d payment_svc <<'SQL'
  BEGIN;
  WITH ins AS (INSERT INTO refunds VALUES (43) ON CONFLICT DO NOTHING RETURNING order_id)
  UPDATE accounts SET balance = balance + 30 WHERE name='alice' AND EXISTS (SELECT 1 FROM ins);
  COMMIT;
  SQL
```

Clean up:

```console runnable
$ docker rm -f bank
bank
```

Compensation is the half of sagas that makes them usable: a failed saga leaves no money lost and no
stock stranded, because every committed step has a compensating transaction and the orchestrator runs
them in reverse. The two rules that make it correct are that compensations are idempotent, so a retry
is safe, and that they always eventually succeed, because there is nothing left to fix them. With both
halves in hand, you can finally weigh a saga against the protocol it replaces. That is the last lesson
of the module.

```mistakes
- mistake: "Writing a compensation that is not idempotent"
  fix: "Recovery re-runs any step it cannot confirm finished, so a compensation can fire more than once. A plain balance + refund run twice refunds twice. Key the compensation on the saga or order, record that it ran in the same local transaction as its effect, and guard the effect on that record so a repeat is a no-op."
- mistake: "Compensating steps that never committed"
  fix: "Only committed steps have an effect to undo. The step that failed changed nothing -- detect that (a guarded UPDATE changing zero rows, an error) and do not compensate it. Compensate the committed prefix only, in reverse order."
- mistake: "Allowing a compensation to fail and give up"
  fix: "There is no compensation for a compensation. If the refund fails and you abandon it, the customer is charged for nothing with no step left to correct it. Compensations must be designed to always eventually succeed: retried until they land, idempotent so retries are safe, and aimed at resources you control."
- mistake: "Deleting rows to undo a step"
  fix: "A cancelled order is a fact; a deleted order is a hole. Compensation should set a cancelling state, record the reversal, and keep the history, so audits and support can see that the saga ran and was undone. Deleting throws away the evidence that any of it happened."
- mistake: "Assuming compensation restores the exact prior state"
  fix: "Compensation is semantic undo via new commits, not time travel. There was a real window where the intermediate state was visible, and downstream effects -- an email, a fraud check, a shipped box -- may already have fired. Those are undone with further effects (a correction, a return) or not at all, so order un-compensatable steps late and design reversibility in where you can."
```
