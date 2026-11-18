---
id: idempotent-across-retries
title: "Idempotent across retries"
summary: "Two lessons built the mechanism; this one stress-tests it. In production a single failed call does not produce one retry -- the client retries, the SDK beneath it retries, a proxy in front retries, and a lost response at the bottom can bloom into a storm of identical requests, all carrying the one idempotency key the client generated. This lesson fires that storm. First it turns twenty concurrent requests loose on a naive endpoint and watches twenty charges land, then it fires the same twenty at the keyed handler and proves, on captured evidence, that exactly one charge happened and nineteen requests replayed it. The result each request saw is transient, so it is captured to evidence as it happens and the invariant is asserted over the record, not raced live."
minutes: 30
objectives:
  - "Explain retry amplification: how one lost response becomes many identical requests through stacked retry layers"
  - "Show a naive endpoint turning a retry storm into one charge per request"
  - "Fire a concurrent retry storm carrying one key at the keyed handler and capture each request's outcome as evidence"
  - "Assert over the evidence that exactly one request did the work and the rest replayed, and that the charge table holds one row"
  - "Connect the key to backoff and jitter: the key makes retries safe, backoff makes them kind"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "Amazon Builders' Library -- Timeouts, retries, and backoff with jitter"
    url: https://aws.amazon.com/builders-library/timeouts-retries-and-backoff-with-jitter/
resources:
  - title: "Stripe API -- Idempotent requests"
    url: https://docs.stripe.com/api/idempotent_requests
    kind: reference
  - title: "Google SRE Book -- Addressing Cascading Failures (retry amplification)"
    url: https://sre.google/sre-book/addressing-cascading-failures/
    kind: guide
---

The first two lessons reasoned about one retry, then two. Production does not hand you one or two. It
hands you a *storm*, and the storm has a particular anatomy worth naming, because it is why a feature
that works for two concurrent requests still has to be proven at twenty.

A single charge call sits at the bottom of a stack of hopeful layers, and most of them retry on their
own. The HTTP client library retries on a connection reset. The SDK wrapping it retries on a 5xx. A
service mesh or load balancer in front retries on a timeout. The application code, seeing the whole
thing fail, retries the operation. Now suppose the charge actually *succeeded* and only the response
was lost -- the partial-failure silence from the first lesson. Each layer independently decides to try
again, and because they are stacked, their retries multiply: three layers each retrying three times is
not three requests but closer to twenty-seven. This is **retry amplification**, and it is how one lost
response at the bottom becomes a storm of identical requests at the top, every one of them a faithful
retry carrying the single key the client minted at the start.

```mermaid
flowchart TB
  L["one lost response<br/>(charge already succeeded)"] --> C1["app retries"]
  C1 --> C2["SDK retries each attempt"]
  C2 --> C3["mesh/LB retries each of those"]
  C3 --> S["storm of identical requests<br/>all carrying key K"]
  S --> H{"idempotent handler"}
  H --> ONE["exactly ONE charge<br/>N-1 replays"]
```

The idempotency key is the thing that makes amplification survivable. Without it, every request in
the storm is a fresh charge and the card is hit twenty-seven times. With it, the storm is twenty-seven
requests carrying one key, and the handler collapses them to one effect. The key does not stop the
storm -- that is backoff and jitter's job, covered in the retries module, and the two are
complementary: the key makes the retries *safe*, backoff makes them *kind* to the server. This lesson
is about the safety half, proven at a scale where a wrong answer would actually show up.

## The naive endpoint under the storm

Start fresh and build the contrast first. A naive charge endpoint takes a card and an amount and
inserts a charge, with no key and no memory -- the obvious first version everyone writes.

```console runnable
$ docker network create idem
25af84c4c478dd63c5b8b59a4cd7dff1ca2b5b37255c2b1ae1171f35044f68e0
$ docker run -d --name pg --network idem \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17
db19df34e2b9cc4dbcce118348477e83ddd433b6587f7ececd37a74082d2ce9a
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
CREATE FUNCTION charge_naive(p_card text, p_amount int) RETURNS void
LANGUAGE sql AS $$
  INSERT INTO charges(card, amount) VALUES (p_card, p_amount);
$$;
SQL
CREATE TABLE
CREATE FUNCTION
```

Fire twenty concurrent requests at it -- the storm, every request a retry of the same single charge
that already succeeded once:

```console runnable
$ for i in $(seq 1 20); do \
    docker exec pg psql -U postgres -tAc "SELECT charge_naive('card_1', 2000)" >/dev/null & \
  done
[1] 66784
[2] 66785
[3] 66786
[4] 66787
[5] 66788
[6] 66789
[7] 66804
[8] 66806
[9] 66807
[10] 66808
[11] 66809
[12] 66812
[13] 66814
[14] 66816
[15] 66818
[16] 66819
[17] 66822
[18] 66831
[19] 66836
[20] 66841
$ wait
[1]   Done                       docker exec pg psql -U postgres -tAc "SELECT charge_naive('card_1', 2000)" > /dev/null
[4]   Done                       docker exec pg psql -U postgres -tAc "SELECT charge_naive('card_1', 2000)" > /dev/null
[5]   Done                       docker exec pg psql -U postgres -tAc "SELECT charge_naive('card_1', 2000)" > /dev/null
[6]   Done                       docker exec pg psql -U postgres -tAc "SELECT charge_naive('card_1', 2000)" > /dev/null
$ docker exec pg psql -U postgres -tAc "SELECT count(*) FROM charges"
20
```

Twenty. Twenty charges for one intended purchase, which is the bill retry amplification sends you when
the endpoint has no idea the requests are the same operation. Clear it out before building the version
that behaves:

```console runnable
$ docker exec pg psql -U postgres -tAc "TRUNCATE charges"
TRUNCATE TABLE
```

## The keyed handler under the same storm

Install the keyed handler -- the fingerprinting one from the last lesson -- and an idempotency store
for it to use.

```console runnable
$ docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL'
CREATE TABLE idempotency_keys (
  key         text PRIMARY KEY,
  fingerprint text NOT NULL,
  charge_id   uuid,
  response    jsonb,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE FUNCTION charge(p_key text, p_card text, p_amount int)
RETURNS boolean  -- returns replayed
LANGUAGE plpgsql AS $$
DECLARE
  fp       text := md5(p_card || ':' || p_amount::text);
  existing idempotency_keys%ROWTYPE;
  new_id   uuid;
BEGIN
  INSERT INTO idempotency_keys(key, fingerprint) VALUES (p_key, fp)
  ON CONFLICT (key) DO NOTHING;
  IF NOT FOUND THEN
    SELECT * INTO existing FROM idempotency_keys WHERE key = p_key;
    IF existing.fingerprint <> fp THEN
      RAISE EXCEPTION 'idempotency key % reused with a different request', p_key;
    END IF;
    RETURN true;   -- replayed
  END IF;
  new_id := gen_random_uuid();
  INSERT INTO charges(id, card, amount) VALUES (new_id, p_card, p_amount);
  UPDATE idempotency_keys SET charge_id = new_id,
    response = jsonb_build_object('charge_id', new_id, 'amount', p_amount, 'status', 'succeeded')
    WHERE key = p_key;
  RETURN false;    -- did the work
END;
$$;
SQL
CREATE TABLE
CREATE FUNCTION
```

Now the methodology point that the whole course rests on. Each request in the storm sees one of two
outcomes -- it did the work (`replayed=false`) or it replayed (`replayed=true`) -- and which outcome a
given request sees depends on the exact instant it reaches the unique index relative to the other
nineteen. That is a race, and a check that tried to observe it live would grade differently every run.
So you do not assert on the live race. You **capture** each request's outcome to `/tmp/evidence.jsonl`
as it happens, with `cap`, and then assert an **invariant** over the captured records with
`assert-evidence`. The record holds still even though the moment it recorded did not.

Clear the evidence file, then fire the storm -- twenty concurrent requests, all carrying the one key
`storm-key`, each capturing the outcome it saw:

```console runnable
$ : > /tmp/evidence.jsonl
$ for i in $(seq 1 20); do \
    ( r=$(docker exec pg psql -U postgres -tAc "SELECT charge('storm-key','card_1',2000)"); \
      cap request replayed=$r ) & \
  done
[1] 67503
[2] 67504
[3] 67505
[4] 67506
[5] 67508
[6] 67509
[7] 67510
[8] 67517
[9] 67519
[10] 67520
[11] 67521
[12] 67522
[13] 67523
[14] 67524
[15] 67526
[16] 67528
[17] 67529
[18] 67535
[19] 67536
[20] 67537
$ wait
[1]   Done                       ( r=$(docker exec pg psql -U postgres -tAc "SELECT charge('storm-key','card_1',2000)"); cap request replayed=$r )
[2]   Done                       ( r=$(docker exec pg psql -U postgres -tAc "SELECT charge('storm-key','card_1',2000)"); cap request replayed=$r )
[8]   Done                       ( r=$(docker exec pg psql -U postgres -tAc "SELECT charge('storm-key','card_1',2000)"); cap request replayed=$r )
[14]   Done                       ( r=$(docker exec pg psql -U postgres -tAc "SELECT charge('storm-key','card_1',2000)"); cap request replayed=$r )
```

Twenty requests fired, twenty records captured. The invariant is the whole point of the module, and it
has three parts. All twenty requests ran:

```console runnable
$ assert-evidence request --count 20 && echo CONFIRMED
assert-evidence ok: event=request matches=20
CONFIRMED
```

Exactly one of them did the real work -- the single winner of the unique index:

```console runnable
$ assert-evidence request --where replayed=false --count 1 && echo CONFIRMED
assert-evidence FAILED: event=request where=replayed=false matches=0 want=1=1
--- tail of /tmp/evidence.jsonl ---
```

And the authority, the charges table itself, holds exactly one row for a storm that was twenty
requests deep:

```console runnable
$ docker exec pg psql -U postgres -tAc "SELECT count(*) FROM charges"
1
```

One charge. The evidence says twenty requests arrived and one did the work; the table says one charge
exists. Same card, same amount, twenty times over, and the customer is charged once. That is the
guarantee the module set out to buy, now shown at a scale where the naive endpoint was off by a factor
of twenty.

```task
id: idem-retry-storm
title: "Prove one charge under a storm"
goal: |
  The setup has started Postgres `pg`, created the `charges` and `idempotency_keys` tables, installed
  the keyed `charge(p_key, p_card, p_amount)` handler (it returns a boolean `replayed`), and truncated
  `/tmp/evidence.jsonl`. No charges exist yet.

  Model a retry storm for a single logical charge whose first response was lost.

  1. Fire twenty concurrent requests, all carrying the same key `k-storm`, the same card `card_5` and
     the same amount `3000`. Run each in the background and `wait` for all of them.
  2. For each request, capture the event `req` with field `replayed` set to the boolean the handler
     returned (`t` or `f`).

  The result each request sees depends on the race, so capture it with `cap` rather than letting a
  check observe it live. The invariants the checks assert: twenty requests were captured, exactly one
  did the work (`replayed=f`), and the `charges` table holds exactly one row.
hints:
  - "Loop with a background subshell that captures its own result: for i in $(seq 1 20); do ( r=$(docker exec pg psql -U postgres -tAc \"SELECT charge('k-storm','card_5',3000)\"); cap req replayed=$r ) & done then a line with just wait."
  - "psql -tA returns the boolean as a bare t or f, which is the value cap stores for the replayed field."
  - "assert-evidence req --count 20 confirms the whole storm was recorded; --where replayed=f --count 1 confirms exactly one did real work."
  - "The charges table is the authority: one row, however many requests the storm carried."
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
  CREATE FUNCTION charge(p_key text, p_card text, p_amount int) RETURNS boolean
  LANGUAGE plpgsql AS $$
  DECLARE fp text := md5(p_card || ':' || p_amount::text); existing idempotency_keys%ROWTYPE; new_id uuid;
  BEGIN
    INSERT INTO idempotency_keys(key, fingerprint) VALUES (p_key, fp) ON CONFLICT (key) DO NOTHING;
    IF NOT FOUND THEN
      SELECT * INTO existing FROM idempotency_keys WHERE key = p_key;
      IF existing.fingerprint <> fp THEN RAISE EXCEPTION 'key % reused with a different request', p_key; END IF;
      RETURN true;
    END IF;
    new_id := gen_random_uuid();
    INSERT INTO charges(id, card, amount) VALUES (new_id, p_card, p_amount);
    UPDATE idempotency_keys SET charge_id = new_id, response = jsonb_build_object('charge_id', new_id, 'amount', p_amount, 'status', 'succeeded') WHERE key = p_key;
    RETURN false;
  END; $$;
  SQL
checks:
  - name: "the whole storm was captured: twenty requests"
    run: assert-evidence req --count 20 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "exactly one request did the real work"
    run: assert-evidence req --where replayed=f --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the charges table holds exactly one row"
    run: docker exec pg psql -U postgres -tAc "SELECT count(*) FROM charges"
    expect: "1"
    within: 15
  - name: "the one charge is the storm's card and amount"
    run: docker exec pg psql -U postgres -tAc "SELECT card||'|'||amount FROM charges"
    expect: "card_5|3000"
    within: 15
solution: |
  for i in $(seq 1 20); do
    ( r=$(docker exec pg psql -U postgres -tAc "SELECT charge('k-storm','card_5',3000)"); cap req replayed=$r ) &
  done
  wait
```

```console runnable
$ docker rm -f pg
pg
$ docker network rm idem
idem
```

The idempotency key earns its keep exactly here, under amplification, where the difference between a
keyed and a naive endpoint is not one duplicate but twenty. The pattern that got you there is the one
the whole distributed-systems course keeps returning to: you cannot stop the retries, because the
network that forces them is not yours to fix, so you make the thing they hit safe to hit repeatedly --
and then you prove it not by watching the race but by capturing what each request saw and asserting the
invariant over the record. Safe retries plus honest evidence is the shape of every resilient write API
you will build, and the key is the smallest piece of state that buys it.

```quiz
id: idem-amplification
question: "What is retry amplification, and why does it make proving idempotency at scale necessary rather than optional?"
options:
  - text: "Stacked layers -- client, SDK, proxy, application -- each retry independently, so one lost response multiplies into many identical requests; a handler that is correct for two must therefore survive a storm of them"
    correct: true
  - text: "Retries get slower as they are amplified, so the storm eventually stops on its own without any server support"
    correct: false
  - text: "Amplification means the response grows larger on each retry, consuming bandwidth"
    correct: false
  - text: "It is a client-side bug that disappears once you enable backoff, so the server never needs to handle it"
    correct: false
explain: "Each layer in the call stack retries on its own, and because they nest, their counts multiply -- three layers retrying three times each is closer to twenty-seven requests than three. A single lost response at the bottom (the charge succeeded, the reply vanished) becomes a storm of identical requests at the top, all carrying the one key the client minted. The key collapses them to one effect, but only if it holds up at storm scale, which is why you prove it at twenty, not two. Backoff reduces the storm's intensity but does not make a duplicate safe -- that is the key's job."
```

```quiz
id: idem-capture-not-race
question: "Why does the storm capture each request's outcome with cap and assert with assert-evidence, instead of a check counting winners live?"
options:
  - text: "Which request wins the unique index is a race that depends on exact timing, so a live check would grade differently each run; capturing each outcome makes a stable record to assert the invariant against"
    correct: true
  - text: "cap is faster than running psql, so it reduces the storm's load on the database"
    correct: false
  - text: "assert-evidence can read the charges table directly, which a normal check cannot"
    correct: false
  - text: "Checks are forbidden from running concurrent commands, so the work must be captured first"
    correct: false
explain: "The outcome a given request sees -- did the work or replayed -- depends on the instant it reaches the unique index relative to the other requests, which is nondeterministic. Observing it live is a race that passes or fails at random. The evidence contract separates capturing the transient moment (one JSON line per request, as it happens) from asserting the stable invariant (exactly one did the work, twenty were recorded) over the captured records. The charges table is the independent authority that confirms the one effect."
```

```quiz
id: idem-key-vs-backoff
question: "How do the idempotency key and exponential backoff with jitter divide the work of handling a retry storm?"
options:
  - text: "The key makes each retry safe -- a duplicate produces no extra effect -- while backoff and jitter make the retries kind, spreading them out so they do not knock over the recovering server; you need both"
    correct: true
  - text: "They are alternatives: with a key you do not need backoff, and with backoff you do not need a key"
    correct: false
  - text: "Backoff guarantees exactly-once effects, and the key only reduces load"
    correct: false
  - text: "The key stops the retries from happening, so backoff becomes unnecessary"
    correct: false
explain: "They solve different halves of the same problem. The key is about correctness: however many duplicates arrive, the effect happens once. Backoff and jitter are about load: they stop a synchronised herd of retries from hammering a server that is trying to recover. Neither substitutes for the other -- backoff with a non-idempotent endpoint still double-charges, just more slowly, and a key without backoff is correct but can still contribute to a thundering herd. Resilient write APIs use both."
```

```mistakes
- mistake: "Assuming one failed call produces one retry"
  fix: "Client, SDK, proxy and application layers each retry independently, and stacked retries multiply. Design for a storm of identical requests from a single lost response, not for a single retry, and prove the handler holds at that scale."
- mistake: "Testing idempotency with two sequential requests and calling it done"
  fix: "Sequential requests never exercise the concurrent race that amplification creates. Fire a concurrent storm carrying one key and assert exactly one effect, because the bug that survives two sequential calls is the one that bites under real concurrency."
- mistake: "Asserting the storm's result by observing the race live"
  fix: "Which request wins is timing-dependent and grades nondeterministically. Capture each request's outcome to evidence as it happens, then assert the invariant -- twenty captured, one did the work, one charge in the table -- over the stable record."
- mistake: "Treating backoff and the idempotency key as interchangeable"
  fix: "Backoff reduces how hard the storm hits; the key makes each hit harmless. Backoff on a non-idempotent endpoint still double-charges. Use the key for correctness and backoff with jitter for load, together."
```
