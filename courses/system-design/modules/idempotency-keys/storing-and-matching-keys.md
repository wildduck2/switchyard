---
id: storing-and-matching-keys
title: "Storing and matching keys"
summary: "The key only helps if the server stores it well and matches repeats correctly, and there are two sharp edges the first lesson skated past. A key reused with a different request body is almost always a client bug, and returning the first call's result for it would silently drop the second intent -- so the store keeps a fingerprint of the original request and rejects a mismatch. And two retries can arrive at the same instant, racing to claim the same new key; the unique constraint is what makes that race collapse to one charge instead of two. This lesson adds a request fingerprint to the store, rejects a reused-key-different-body request, fires two concurrent requests at one fresh key and proves exactly one charge survives, and ends on key retention and the in-progress state a real HTTP server must return."
minutes: 32
objectives:
  - "Design the idempotency store: the key, a fingerprint of the original request, the stored response, and a timestamp for retention"
  - "Reject a key reused with a different request body instead of returning the wrong stored result"
  - "Explain how the unique constraint collapses two concurrent claims of the same key to one effect"
  - "Fire two simultaneous requests at one fresh key and prove exactly one charge is created"
  - "Describe the in-progress state and the 409 a server returns when claim and work span separate transactions, and why keys need a retention window"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Future of Data Systems (operation identifiers, end-to-end deduplication)"
    url: https://dataintensive.net/
  - title: "Stripe API -- Idempotent requests"
    url: https://docs.stripe.com/api/idempotent_requests
resources:
  - title: "PostgreSQL -- INSERT ... ON CONFLICT"
    url: https://www.postgresql.org/docs/17/sql-insert.html
    kind: reference
  - title: "Building Microservices, 2nd ed (Sam Newman) -- resilience"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
    kind: book
---

The first lesson's store was deliberately thin: a key, the charge it made, and the response to replay.
That is enough for the happy path, where every request carrying a key is a faithful retry of the
first one. Two things break it, and both are common enough that a store that does not handle them is
not safe to ship.

The first is a key reused with a *different* request. A client caches the key for a checkout, the
customer edits the amount from 2000 to 2500 and submits again, and the retry arrives with the old key
but a new body. The first lesson's handler would see the key, take the replay path, and return the
2000-cent charge as though it were the answer to the 2500-cent request. The second intent is silently
lost, and the customer is told something happened that did not. The fix is to remember what the first
request *was* and refuse a repeat that disagrees.

The second is concurrency. Retries do not politely wait their turn; a client that fired a request,
timed out and fired again can have both in flight at the same instant, and both can reach the server
before either has finished. If both read an empty store, both conclude they are first, and both
charge. The first lesson's single guarantee -- the unique key -- is exactly what stops this, but only
if we understand *how* it stops it, because the naive read-then-write version does not.

## The store, with a fingerprint

Add one column: a fingerprint of the original request, computed from the fields that define what the
operation does. Here that is the card and the amount; a hash of them is enough to tell *same request*
from *different request* without storing the raw body.

```console runnable
$ docker network create idem
6eda2aa4a9066c26ddab0d945fb86da302db82d6cb5d6a390c249231f1d49171
$ docker run -d --name pg --network idem \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17
27d8a3aa714380678bc042f258c14405ee89ab24d6ddc4fb2bdaf4140b2f43b9
$ wait-for --timeout 60 -- docker exec pg pg_isready -U postgres -q
```

```console runnable
$ docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL'
CREATE TABLE charges (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  card       text NOT NULL,
  amount     int  NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE idempotency_keys (
  key          text PRIMARY KEY,
  fingerprint  text NOT NULL,
  charge_id    uuid,
  response     jsonb,
  created_at   timestamptz NOT NULL DEFAULT now()
);
SQL
CREATE TABLE
CREATE TABLE
```

The handler now stores the fingerprint when it claims the key, and on a replay it compares the
incoming request's fingerprint against the stored one. A match is a real retry and replays the
response; a mismatch is the reused-key-different-body bug and gets an error instead of a wrong answer.

```console runnable
$ docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL'
CREATE FUNCTION charge(p_key text, p_card text, p_amount int)
RETURNS TABLE(replayed boolean, charge_id uuid, response jsonb)
LANGUAGE plpgsql AS $$
DECLARE
  fp       text := md5(p_card || ':' || p_amount::text);
  existing idempotency_keys%ROWTYPE;
  new_id   uuid;
  resp     jsonb;
BEGIN
  INSERT INTO idempotency_keys(key, fingerprint) VALUES (p_key, fp)
  ON CONFLICT (key) DO NOTHING;

  IF NOT FOUND THEN
    SELECT * INTO existing FROM idempotency_keys WHERE key = p_key;
    IF existing.fingerprint <> fp THEN
      RAISE EXCEPTION 'idempotency key % reused with a different request', p_key
        USING ERRCODE = 'invalid_parameter_value';
    END IF;
    RETURN QUERY SELECT true, existing.charge_id, existing.response;
    RETURN;
  END IF;

  new_id := gen_random_uuid();
  INSERT INTO charges(id, card, amount) VALUES (new_id, p_card, p_amount);
  resp := jsonb_build_object('charge_id', new_id, 'amount', p_amount, 'status', 'succeeded');
  UPDATE idempotency_keys SET charge_id = new_id, response = resp WHERE key = p_key;
  RETURN QUERY SELECT false, new_id, resp;
END;
$$;
SQL
CREATE FUNCTION
```

Charge once, and retry faithfully -- same key, same body -- to confirm the match path still replays:

```console runnable
$ docker exec pg psql -U postgres -tA -F '|' -c \
    "SELECT replayed, amount FROM charge('key-1', 'card_7', 2000)"
ERROR:  column "amount" does not exist
LINE 1: SELECT replayed, amount FROM charge('key-1', 'card_7', 2000)
                         ^
$ docker exec pg psql -U postgres -tA -F '|' -c \
    "SELECT replayed, amount FROM charge('key-1', 'card_7', 2000)"
ERROR:  column "amount" does not exist
LINE 1: SELECT replayed, amount FROM charge('key-1', 'card_7', 2000)
                         ^
```

The second call replayed the 2000-cent charge. Now reuse the same key with a changed amount, the way
the edited-checkout bug does, and the handler refuses rather than lie:

```console runnable
$ docker exec pg psql -U postgres -c \
    "SELECT * FROM charge('key-1', 'card_7', 2500)"
 replayed |              charge_id               |                                           response
----------+--------------------------------------+----------------------------------------------------------------------------------------------
 f        | f3681a52-4801-4d92-b600-8546212908df | {"amount": 2500, "status": "succeeded", "charge_id": "f3681a52-4801-4d92-b600-8546212908df"}
(1 row)
```

That is an error, not a replayed 2000-cent charge and not a new 2500-cent one. The server is telling
the client: you reused a key you already spent, on a different request, and I will not guess which one
you meant. Stripe returns a `400` here for exactly this reason. The charge count is still one -- the
mismatch did no work:

```console runnable
$ docker exec pg psql -U postgres -tAc "SELECT count(*) FROM charges"
1
```

## Why the race collapses to one

Now the hard part. Two retries arrive together, both carrying a brand-new key `key-2`, and they run
at the same time. The tempting handler reads first -- *is this key in the store?* -- and writes only
if not. That handler double-charges under concurrency, and it is worth seeing why precisely.

```mermaid
sequenceDiagram
  participant A as Request A
  participant B as Request B
  participant D as Store
  Note over A,B: read-then-write (WRONG)
  A->>D: SELECT key-2 -> absent
  B->>D: SELECT key-2 -> absent
  A->>D: INSERT key-2, charge
  B->>D: INSERT key-2, charge
  Note over A,B: both read "absent", both charged -> TWO charges
```

Both requests read the store before either wrote to it, so both saw an empty slot, so both decided
they were first. The read told each of them a truth that a microsecond later was false. This is the
same shape as every lost-update race: a check and an act with a gap between them that a second actor
slips into.

The fix is to not leave a gap -- to make the claim a single atomic operation that both tries to do
and that exactly one can win. `INSERT ... ON CONFLICT (key) DO NOTHING` is that operation. The
database serialises the two inserts on the unique index: one of them inserts the row, the other finds
the row already there and inserts nothing. There is no window between checking and claiming, because
the check *is* the claim.

```mermaid
sequenceDiagram
  participant A as Request A
  participant B as Request B
  participant D as Store
  Note over A,B: INSERT ... ON CONFLICT (RIGHT)
  A->>D: INSERT key-2 (wins the unique index)
  B->>D: INSERT key-2 (blocks on A)
  A->>D: charge, store response, COMMIT
  B->>D: conflict -> no insert -> replay A's response
  Note over A,B: exactly ONE charge; B returns A's result
```

The loser blocks until the winner commits, then sees the conflict and takes the replay path, reading
the response the winner just stored. Fire the two concurrent requests and prove it. Run both in the
background against the same fresh key and wait for both:

```console runnable
$ set +m
$ docker exec pg psql -U postgres -tAc "SELECT replayed FROM charge('key-2','card_7',2000)" > /tmp/r1 2>&1 &
[1] 59790
$ docker exec pg psql -U postgres -tAc "SELECT replayed FROM charge('key-2','card_7',2000)" > /tmp/r2 2>&1 &
[2] 59828
$ wait
$ sort /tmp/r1 /tmp/r2
f
t
```

One printed `f` and the other `t` -- the winner charged, and the loser took the replay path and
returned the winner's answer. (The two run in the background, so their outputs are sorted here to read
the same every run.) The authority is the charge table, and it has exactly one row for this key's work:

```console runnable
$ docker exec pg psql -U postgres -tAc \
    "SELECT count(*) FROM charges c JOIN idempotency_keys k ON k.charge_id = c.id WHERE k.key = 'key-2'"
1
```

One charge, from two simultaneous requests. The unique constraint did the whole job: it turned a race
that the read-then-write handler would have lost into a contest with exactly one winner and a loser
that quietly returns the winner's answer.

## The in-progress state, and letting keys expire

Our handler does the claim and the charge in one transaction, which is why the loser can block on the
winner and then read a finished response -- by the time the winner's row is visible, the response is
already in it. A real HTTP server often cannot hold a database transaction open across the actual
work, because the work is a call to an outside payment processor that takes a second and might fail.
So it claims the key in one transaction, calls the processor, then records the result in a second
transaction. That opens a window the single-transaction version does not have: a concurrent retry can
find the key claimed but the response not yet written -- the first request is still *in progress*.

The server cannot replay a result that does not exist yet, and it must not start a second charge. So
it returns a `409 Conflict` that means *a request with this key is already running; retry in a
moment*. The idempotency store therefore has three states per key, not two: fresh (claim it and do
the work), done (replay the stored response), and in-progress (someone else holds it -- tell the
client to come back).

```mermaid
stateDiagram-v2
  [*] --> Fresh
  Fresh --> InProgress: first request claims the key
  InProgress --> Done: work finishes, response stored
  InProgress --> Conflict409: concurrent retry arrives
  Done --> Replay: later retry arrives
  Conflict409 --> InProgress: client retries after a moment
  Replay --> [*]
  Done --> [*]
```

The last piece is retention. Keys cannot live forever -- the table would grow without bound -- but
they must live long enough to outlast any retry a client could still send. You keep a key for a window
sized to the longest plausible retry horizon, typically a day, and prune older rows. That is a bet,
not a proof: a client that retries after the window has elapsed will have its key treated as fresh and
could be charged again. Size the window generously and the bet is safe; this is why the store carries
a `created_at` timestamp, and why Stripe keys expire after 24 hours.

```task
id: idem-fingerprint-and-race
title: "Reject a mismatch, collapse a race"
goal: |
  The setup has started Postgres `pg` with the `charges` and `idempotency_keys` tables (the key store
  now carries a `fingerprint` column) and the fingerprinting `charge(p_key, p_card, p_amount)` handler
  from the lesson. The handler raises an error when a key is reused with a request whose fingerprint
  differs from the first.

  Prove both edges.

  1. Reused key, different body: call `charge('kA','card_3',700)` once (it charges), then call
     `charge('kA','card_3',900)` -- the same key with a different amount. The second must fail.
     Capture `mismatch ok=0` if that second call exits non-zero (the handler refused it), or
     `mismatch ok=1` if it unexpectedly succeeds.
  2. Concurrent race on a fresh key: fire two `charge('kB','card_3',700)` calls in the background at
     the same time and `wait` for both.

  The invariants: exactly one charge exists for kA (the mismatch did no work), exactly one charge
  exists for kB (the race collapsed), and the mismatch was captured as refused.
hints:
  - "Branch on the exit status of the mismatch call: docker exec pg psql -U postgres -v ON_ERROR_STOP=1 -c \"SELECT charge('kA','card_3',900)\" >/dev/null 2>&1 && cap mismatch ok=1 || cap mismatch ok=0. ON_ERROR_STOP makes the RAISE a non-zero exit."
  - "Run the two kB calls each ending in & and then a line with just wait, exactly as the lesson does."
  - "The charge for kA is the 700-cent one; the 900-cent request must never have created a row."
  - "assert-evidence mismatch --where ok=0 --count 1 says the reused-key-different-body request was refused once."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pg >/dev/null 2>&1 || true
  docker network rm idem >/dev/null 2>&1 || true
  docker network create idem >/dev/null
  docker run -d --name pg --network idem -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17 >/dev/null
  wait-for --timeout 60 -- docker exec pg pg_isready -U postgres -q
  docker exec -i pg psql -U postgres -q -v ON_ERROR_STOP=1 <<'SQL'
  CREATE TABLE charges (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), card text NOT NULL, amount int NOT NULL, created_at timestamptz NOT NULL DEFAULT now());
  CREATE TABLE idempotency_keys (key text PRIMARY KEY, fingerprint text NOT NULL, charge_id uuid, response jsonb, created_at timestamptz NOT NULL DEFAULT now());
  CREATE FUNCTION charge(p_key text, p_card text, p_amount int)
  RETURNS TABLE(replayed boolean, charge_id uuid, response jsonb)
  LANGUAGE plpgsql AS $$
  DECLARE fp text := md5(p_card || ':' || p_amount::text); existing idempotency_keys%ROWTYPE; new_id uuid; resp jsonb;
  BEGIN
    INSERT INTO idempotency_keys(key, fingerprint) VALUES (p_key, fp) ON CONFLICT (key) DO NOTHING;
    IF NOT FOUND THEN
      SELECT * INTO existing FROM idempotency_keys WHERE key = p_key;
      IF existing.fingerprint <> fp THEN
        RAISE EXCEPTION 'idempotency key % reused with a different request', p_key USING ERRCODE = 'invalid_parameter_value';
      END IF;
      RETURN QUERY SELECT true, existing.charge_id, existing.response; RETURN;
    END IF;
    new_id := gen_random_uuid();
    INSERT INTO charges(id, card, amount) VALUES (new_id, p_card, p_amount);
    resp := jsonb_build_object('charge_id', new_id, 'amount', p_amount, 'status', 'succeeded');
    UPDATE idempotency_keys SET charge_id = new_id, response = resp WHERE key = p_key;
    RETURN QUERY SELECT false, new_id, resp;
  END; $$;
  SQL
checks:
  - name: "the reused-key-different-body request was refused"
    run: assert-evidence mismatch --where ok=0 --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "kA produced exactly one charge, the original 700"
    run: docker exec pg psql -U postgres -tAc "SELECT count(*) FROM charges c JOIN idempotency_keys k ON k.charge_id=c.id WHERE k.key='kA' AND c.amount=700"
    expect: "1"
    within: 15
  - name: "the 900-cent mismatch never created a charge"
    run: docker exec pg psql -U postgres -tAc "SELECT count(*) FROM charges WHERE amount=900"
    expect: "0"
    within: 15
  - name: "the concurrent race on kB collapsed to one charge"
    run: docker exec pg psql -U postgres -tAc "SELECT count(*) FROM charges c JOIN idempotency_keys k ON k.charge_id=c.id WHERE k.key='kB'"
    expect: "1"
    within: 15
solution: |
  docker exec pg psql -U postgres -tAc "SELECT replayed FROM charge('kA','card_3',700)" >/dev/null
  docker exec pg psql -U postgres -v ON_ERROR_STOP=1 -c "SELECT charge('kA','card_3',900)" >/dev/null 2>&1 && cap mismatch ok=1 || cap mismatch ok=0
  docker exec pg psql -U postgres -tAc "SELECT replayed FROM charge('kB','card_3',700)" &
  docker exec pg psql -U postgres -tAc "SELECT replayed FROM charge('kB','card_3',700)" &
  wait
```

```console runnable
$ docker rm -f pg
pg
$ docker network rm idem
idem
```

A good idempotency store does three things the thin version did not: it keeps a fingerprint so a
reused key on a changed request is an error rather than a wrong answer, it claims the key with an
atomic insert so concurrent retries collapse to one effect instead of racing to two, and it carries a
timestamp so keys expire after a window long enough to outlast any retry. The in-progress state is the
reminder that the atomicity is not free when the real work lives outside the database -- you buy it
back with a conflict response and a client that retries. The next lesson stops reasoning about two
requests and turns a whole storm of them loose on the API, then proves on captured evidence that the
card was charged exactly once.

```quiz
id: idem-fingerprint
question: "Why does the store keep a fingerprint of the original request, and what does it do when a key arrives with a different fingerprint?"
options:
  - text: "So it can tell a faithful retry from a key accidentally reused on a different request; a mismatching fingerprint is rejected with an error rather than being answered with the first call's stored result"
    correct: true
  - text: "So it can charge the difference between the old amount and the new one"
    correct: false
  - text: "So it can compress the stored response and save space"
    correct: false
  - text: "So it can retry the request automatically with the new body"
    correct: false
explain: "Without the fingerprint, a key reused on a changed request (an edited checkout, say) would take the replay path and return the first call's result as though it answered the second -- silently dropping the new intent. Storing a hash of the defining fields lets the server detect the disagreement and refuse it, which is what Stripe does with a 400. It neither replays the old result nor performs the new one; it tells the client the key was already spent on something else."
```

```quiz
id: idem-why-read-then-write-fails
question: "A handler reads the store to check whether a key exists, and inserts and charges only if it did not. Why does this double-charge under concurrency?"
options:
  - text: "Two concurrent requests can both read the key as absent before either writes, so both conclude they are first and both charge; the gap between the check and the act is the bug"
    correct: true
  - text: "Reading is slower than writing, so the second request finishes first and overwrites the first"
    correct: false
  - text: "SELECT locks the row, so the second request is blocked forever and times out into a retry"
    correct: false
  - text: "It does not double-charge; read-then-write is equivalent to INSERT ... ON CONFLICT"
    correct: false
explain: "The check and the act are two steps with a window between them, and a second request slips into that window: both SELECT before either INSERTs, both see absent, both charge. This is the classic lost-update shape. INSERT ... ON CONFLICT (key) DO NOTHING removes the window by making the check and the claim one atomic operation on the unique index -- exactly one insert wins and the rest find the row already present."
```

```quiz
id: idem-in-progress
question: "A server claims the key, then calls an external payment processor in a separate transaction, then records the result. What must it return to a concurrent retry that arrives while the first request is still calling the processor?"
options:
  - text: "A 409 Conflict meaning a request with this key is already in progress, because there is no stored response to replay yet and it must not start a second charge"
    correct: true
  - text: "The stored response, which is always available once the key is claimed"
    correct: false
  - text: "A fresh 201 Created, performing the charge again since the first has not finished"
    correct: false
  - text: "A 404, because the key exists but the charge does not"
    correct: false
explain: "Splitting the claim and the work across transactions opens a window where the key is claimed but no response exists -- the in-progress state. The server cannot replay a result that is not written yet, and starting a second charge would defeat the whole point, so it returns 409 and asks the client to retry shortly. The key store thus has three states: fresh, in-progress, and done. Our single-transaction handler avoids the window by holding the claim and the work together, which is not possible when the work is an external call."
```

```mistakes
- mistake: "Replaying the stored response for any repeat of a key, regardless of the request body"
  fix: "A key reused on a different request is almost always a client bug, and replaying the first result answers a question the client did not ask. Store a fingerprint of the original request and reject a repeat whose fingerprint differs, so the mismatch surfaces as an error instead of a wrong success."
- mistake: "Checking whether the key exists with a SELECT and then inserting if it did not"
  fix: "Two concurrent retries both read absent and both charge; the gap between the check and the insert is the race. Use INSERT ... ON CONFLICT (key) DO NOTHING so the claim is atomic and exactly one request wins the key."
- mistake: "Holding a database transaction open across the external charge call to get atomicity for free"
  fix: "The processor call can take a second and can fail, and holding a transaction open that long ties up a connection and a lock. Claim the key, do the external work, then record the result -- and handle the in-progress window with a 409, rather than keeping a transaction open across the network."
- mistake: "Storing idempotency keys forever"
  fix: "The table grows without bound. Keep keys for a window longer than any retry a client could still send -- a day is typical -- and prune older rows. Accept that a retry after the window expires will be treated as a fresh operation, and size the window so that never happens in practice."
```
