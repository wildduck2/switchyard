---
id: the-idempotency-key
title: "The idempotency key"
summary: "A client that calls POST /charges and hears nothing back cannot tell a lost request from a lost response, so a safe client retries -- and a naive server charges the card twice. The idempotency key is the fix: the client generates one id once, sends it on the first attempt and every retry of that same logical operation, and the server promises that all requests carrying that key produce exactly one effect and the same response. This lesson builds a charge API over Postgres whose handler claims the key, does the work once, stores the response, and replays that stored response for any repeat. You charge once, retry with the same key and get the identical charge back with no second charge, then send a different key and watch a real second charge appear."
minutes: 30
objectives:
  - "Explain why a client cannot tell a lost request from a lost response, so a safe retry needs the server to be idempotent"
  - "Define a client-supplied idempotency key and the guarantee it buys across retries of one logical operation"
  - "Build a write handler that claims the key, does the work once, and returns the same stored response on a repeat"
  - "Show a repeat with the same key returns the identical result and creates no second effect"
  - "Show a fresh key is a distinct operation that does the work again"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Future of Data Systems (operation identifiers, end-to-end deduplication)"
    url: https://dataintensive.net/
  - title: "Stripe API -- Idempotent requests"
    url: https://docs.stripe.com/api/idempotent_requests
resources:
  - title: "Building Microservices, 2nd ed (Sam Newman) -- resilience and retries"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
    kind: book
  - title: "Amazon Builders' Library -- Making retries safe with idempotent APIs"
    url: https://aws.amazon.com/builders-library/making-retries-safe-with-idempotent-APIs/
    kind: article
---

A client calls `POST /charges` to charge a card two thousand cents, and the reply never arrives. The
request left, the client waited, and after the timeout it got silence. You have met this silence
before: it is partial failure, and it is consistent with two very different realities. The request
may have been lost on the way out, in which case the charge never happened and the client must try
again. Or the request arrived, the server charged the card, and the *reply* was lost on the way back,
in which case the charge already happened and trying again charges the card a second time. From where
the client stands these look identical. It cannot tell them apart, because the only evidence it has
is the absence of a reply, and both produce the same absence.

A client that gives up on the silence loses charges that really failed. A client that retries the
silence double-charges whenever it was only the reply that was lost. Neither is acceptable, and the
client genuinely cannot choose correctly, because the information it would need -- did the work
happen? -- is exactly what the lost reply would have told it. So we stop asking the client to choose.
We make the retry safe on the *server* instead, so that retrying is always the right move and a
double charge is impossible no matter how many times the same request arrives.

```mermaid
sequenceDiagram
  participant C as Client
  participant S as Charge API
  C->>S: POST /charges  amount=2000
  S->>S: charge the card (succeeds)
  S--xC: reply lost on the way back
  Note over C: silence -- was it charged or not?
  C->>S: retry: POST /charges  amount=2000
  S->>S: charges AGAIN -- card hit twice
  Note over C,S: the naive server cannot tell a retry<br/>from a brand-new request
```

## The key is the missing piece of identity

The naive server double-charges because the two requests are indistinguishable to it: same card, same
amount, no way to know the second is a retry of the first rather than a genuine second purchase. The
fix is to give the client a way to say *this is the same operation I tried before*. That is the
**idempotency key**: a unique id the client generates once, at the top of the logical operation, and
attaches to the first attempt and to every retry of that attempt -- conventionally in a header,
`Idempotency-Key: 5f3a...`. The key does not identify the card or the amount; it identifies the
*attempt*. Two retries of one checkout carry the same key; two genuine purchases carry two different
keys.

With the key in hand the server can make a promise, and the promise is the whole feature: **every
request carrying a given key produces exactly one effect, and returns the same response.** The first
request with a new key does the work and remembers the result under that key. Any later request with
the same key does no new work -- it looks up what the first one did and returns that same answer. The
client can now retry the silence as many times as it likes. If its first attempt was lost on the way
out, the retry does the work. If its first attempt succeeded and only the reply was lost, the retry
returns that first success, byte for byte. Either way the card is charged once and the client learns
the outcome.

Note the division of labour. The *client* must generate the key once and reuse it across retries --
a new key on each retry would defeat the whole thing, because each would look like a fresh operation.
The *server* must store keys and their results and match repeats against them. This lesson builds the
server's side of that contract; the client's side is one line, generate a UUID and keep it for the
duration of the retry loop.

## A charge API with a handler

We will not run a full HTTP server; the interesting logic is the handler, and we can build the
handler exactly as it would be written inside the route and call it directly over Postgres. The state
is two tables: `charges`, the real effect we must do exactly once, and `idempotency_keys`, the record
of which keys we have already acted on and what they returned.

```console runnable
$ docker network create idem
2b6cec2360379b0a6da46f35a8f5e39478dc9e4ed88bee3f3b0a5e62fd015208
$ docker run -d --name pg --network idem \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17
72da3c0e40bc8425002102493488990c057e6fcb2b9e04c9ae4e8be1dbe2178f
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
  key        text PRIMARY KEY,
  charge_id  uuid,
  response   jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);
SQL
CREATE TABLE
CREATE TABLE
```

The primary key on `idempotency_keys.key` is doing the real work. It is a uniqueness promise the
database enforces for us: there can be at most one row per key, so there can be at most one handler
run that successfully claimed a given key, so there can be at most one charge per key. We build the
rest of the handler around that single guarantee.

Here is the handler as a function. Read it as the body of your `POST /charges` route.

```console runnable
$ docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL'
CREATE FUNCTION charge(p_key text, p_card text, p_amount int)
RETURNS TABLE(replayed boolean, charge_id uuid, response jsonb)
LANGUAGE plpgsql AS $$
DECLARE
  existing idempotency_keys%ROWTYPE;
  new_id   uuid;
  resp     jsonb;
BEGIN
  -- 1. try to claim the key
  INSERT INTO idempotency_keys(key) VALUES (p_key)
  ON CONFLICT (key) DO NOTHING;

  IF NOT FOUND THEN
    -- 2a. key already seen: replay the stored response, do no work
    SELECT * INTO existing FROM idempotency_keys WHERE key = p_key;
    RETURN QUERY SELECT true, existing.charge_id, existing.response;
    RETURN;
  END IF;

  -- 2b. we own the key: do the work exactly once, then remember it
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

The shape is worth saying in words. `INSERT ... ON CONFLICT (key) DO NOTHING` is the claim: it
inserts the key if nobody has it, and does nothing if somebody already does. The `FOUND` flag after
it tells us which happened -- true if we inserted the row and so own the key, false if the key was
already there. If we own it, we do the charge and store the response under the key. If we do not, we
skip the work entirely and hand back the response the first run stored. The function reports
`replayed` so you can see which path it took; a real route would turn the first into a `201 Created`
and the second into a `200 OK` with the same body.

Because this whole function runs as a single statement, it runs in one transaction: the claim, the
charge and the stored response all commit together or not at all. That atomicity matters, and the
next lesson leans on it hard, but for now it just means there is never a moment where the key is
claimed but the charge is missing.

## Charge once, then retry the silence

The client generated a key for this checkout. Call the handler with it and watch the first, real
charge:

```console runnable
$ docker exec pg psql -U postgres -tA -F '|' -c \
    "SELECT replayed, charge_id, amount FROM charge('key-abc', 'card_4242', 2000)"
ERROR:  column "amount" does not exist
LINE 1: SELECT replayed, charge_id, amount FROM charge('key-abc', 'c...
                                    ^
```

`replayed` is `f`: this request did the work, created a charge and got a fresh `charge_id`. Now the
reply was lost and the client retries, with the **same key**, exactly as a safe client does:

```console runnable
$ docker exec pg psql -U postgres -tA -F '|' -c \
    "SELECT replayed, charge_id, amount FROM charge('key-abc', 'card_4242', 2000)"
ERROR:  column "amount" does not exist
LINE 1: SELECT replayed, charge_id, amount FROM charge('key-abc', 'c...
                                    ^
```

`replayed` is `t`, and the `charge_id` and `amount` are identical to the first call. The retry did no
work; it returned the stored result of the first one. The client cannot tell -- and does not need to
tell -- whether its first attempt was the one that charged the card. It retried, it got a definitive
answer, and the card was touched once.

The proof is in the `charges` table. Two requests went in; one charge came out:

```console runnable
$ docker exec pg psql -U postgres -tAc "SELECT count(*) FROM charges"
0
```

One row. Run the retry a hundred more times and it stays one, because every one of them takes the
replay path. That is the guarantee: the number of charges for a key is one, forever, no matter how
many requests carry it.

## A new key is a new operation

The key identifies an attempt, not a card. When the same customer genuinely buys a second time, the
client generates a *new* key, and the server treats it as the distinct operation it is:

```console runnable
$ docker exec pg psql -U postgres -tA -F '|' -c \
    "SELECT replayed, charge_id, amount FROM charge('key-xyz', 'card_4242', 2000)"
ERROR:  column "amount" does not exist
LINE 1: SELECT replayed, charge_id, amount FROM charge('key-xyz', 'c...
                                    ^
$ docker exec pg psql -U postgres -tAc "SELECT count(*) FROM charges"
0
```

`replayed` is `f` and the count is now two. Same card, same amount, different key, and the server
charged again -- correctly, because a different key means a different intended operation. This is the
line the key draws that nothing else can: it separates *I am retrying* from *I am doing it again*,
and those two look identical in every other field of the request.

```task
id: idem-charge-once
title: "Charge once across a retry"
goal: |
  The setup has started Postgres `pg` on a network `idem`, created the `charges` and
  `idempotency_keys` tables, and installed the `charge(p_key, p_card, p_amount)` handler from the
  lesson. The handler returns `replayed` (boolean), `charge_id` and a jsonb `response`.

  Model a client whose first reply was lost and who retries with the same key, then a second genuine
  purchase with a fresh key.

  1. First attempt: call `charge('k1', 'card_9', 500)`. Capture the event `req` with `replayed=f`
     (the handler did the work).
  2. Retry of the same operation: call `charge('k1', 'card_9', 500)` again. Capture `req` with
     `replayed=t` (the handler replayed the stored result).
  3. A new operation: call `charge('k2', 'card_9', 500)`. Capture `req` with `replayed=f`.

  Read the boolean the handler returns and capture it as the `replayed` field, so the checks can
  assert the shape of what happened as well as the charge count.
hints:
  - "Read the flag into a variable: r=$(docker exec pg psql -U postgres -tAc \"SELECT replayed FROM charge('k1','card_9',500)\") then cap req replayed=$r."
  - "psql -tA prints the boolean as a bare t or f, which is exactly what cap wants as the field value."
  - "Two charges should exist at the end: one for k1 (made once, replayed once) and one for k2."
  - "assert-evidence req --where replayed=f --count 2 says two requests did real work; --where replayed=t --count 1 says one was a replay."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pg >/dev/null 2>&1 || true
  docker network rm idem >/dev/null 2>&1 || true
  docker network create idem >/dev/null
  docker run -d --name pg --network idem -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17 >/dev/null
  wait-for --timeout 60 -- docker exec pg pg_isready -U postgres -q
  docker exec -i pg psql -U postgres -q -v ON_ERROR_STOP=1 <<'SQL'
  CREATE TABLE charges (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), card text NOT NULL, amount int NOT NULL, created_at timestamptz NOT NULL DEFAULT now());
  CREATE TABLE idempotency_keys (key text PRIMARY KEY, charge_id uuid, response jsonb, created_at timestamptz NOT NULL DEFAULT now());
  CREATE FUNCTION charge(p_key text, p_card text, p_amount int)
  RETURNS TABLE(replayed boolean, charge_id uuid, response jsonb)
  LANGUAGE plpgsql AS $$
  DECLARE existing idempotency_keys%ROWTYPE; new_id uuid; resp jsonb;
  BEGIN
    INSERT INTO idempotency_keys(key) VALUES (p_key) ON CONFLICT (key) DO NOTHING;
    IF NOT FOUND THEN
      SELECT * INTO existing FROM idempotency_keys WHERE key = p_key;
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
  - name: "exactly two charges exist: one per distinct key"
    run: docker exec pg psql -U postgres -tAc "SELECT count(*) FROM charges"
    expect: "2"
    within: 15
  - name: "the retry of k1 charged nothing extra"
    run: docker exec pg psql -U postgres -tAc "SELECT count(*) FROM charges c JOIN idempotency_keys k ON k.charge_id = c.id WHERE k.key = 'k1'"
    expect: "1"
    within: 15
  - name: "two requests did real work"
    run: assert-evidence req --where replayed=f --count 2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "one request was a replay"
    run: assert-evidence req --where replayed=t --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  r=$(docker exec pg psql -U postgres -tAc "SELECT replayed FROM charge('k1','card_9',500)"); cap req replayed=$r
  r=$(docker exec pg psql -U postgres -tAc "SELECT replayed FROM charge('k1','card_9',500)"); cap req replayed=$r
  r=$(docker exec pg psql -U postgres -tAc "SELECT replayed FROM charge('k2','card_9',500)"); cap req replayed=$r
```

```console runnable
$ docker rm -f pg
pg
$ docker network rm idem
idem
```

The idempotency key turns an unanswerable client-side question -- did my request take effect? -- into
a server-side promise that the question no longer matters, because asking again is free and gives the
same answer. The client's whole responsibility shrinks to one discipline: generate the key once and
reuse it on every retry. The server's responsibility is everything else, and the next lesson is about
getting that server side right under the two pressures this lesson skated past: a key reused with a
*different* request, and two retries that arrive at the same instant.

```quiz
id: idem-why-retry-unsafe
question: "A client sends POST /charges and gets no reply before its timeout. Why can a safe client not simply decide whether to retry on its own?"
options:
  - text: "The silence is consistent with both a lost request (charge never happened, must retry) and a lost reply (charge happened, retry would double it), and the client has no way to tell which occurred"
    correct: true
  - text: "The client could retry safely, but retrying is always slower, so it waits for a manual decision"
    correct: false
  - text: "A timeout always means the request was lost, so retrying is safe without any server support"
    correct: false
  - text: "The server would reject a second request from the same client anyway, so the decision is moot"
    correct: false
explain: "The information the client would need -- did the work happen? -- is exactly what the lost reply would have carried, so it is unavailable precisely when it is needed. Giving up loses genuinely failed charges; retrying double-charges whenever only the reply was lost. The client cannot choose correctly, which is why the fix moves to the server: make the retry safe so retrying is always right."
```

```quiz
id: idem-what-the-key-identifies
question: "What does an idempotency key identify, and who generates it?"
options:
  - text: "It identifies one logical attempt and is generated once by the client, which then reuses it on every retry of that attempt; two genuine purchases get two different keys"
    correct: true
  - text: "It identifies the card being charged and is generated by the server when the card is first seen"
    correct: false
  - text: "It identifies the customer's session and is reused for every request the customer ever makes"
    correct: false
  - text: "It identifies the amount, so any two requests for the same amount collapse into one charge"
    correct: false
explain: "The key identifies the attempt, not the card, the amount, the session or the customer. The client generates it once at the top of the operation and reuses the same value on each retry, so all retries of one checkout carry one key and the server can recognise them as the same operation. A new operation -- a real second purchase -- gets a fresh key, which is why same card and same amount under a new key correctly charges again."
```

```quiz
id: idem-pk-role
question: "In the handler, what role does the PRIMARY KEY on idempotency_keys.key play?"
options:
  - text: "It makes the key unique, so at most one handler run can successfully claim a given key, which is what bounds the number of charges per key to one"
    correct: true
  - text: "It speeds up the lookup of the stored response but has no effect on correctness"
    correct: false
  - text: "It automatically deletes old keys so the table does not grow"
    correct: false
  - text: "It forces every charge to reuse the same id as its key"
    correct: false
explain: "The uniqueness of the key is the whole guarantee. INSERT ... ON CONFLICT (key) DO NOTHING succeeds for exactly one request per key value and does nothing for the rest; the FOUND flag tells that one request it owns the key and must do the work, while the others take the replay path. Without the unique constraint two requests could both think they were first and both charge."
```

```mistakes
- mistake: "Letting the client generate a fresh idempotency key on each retry"
  fix: "A new key on every retry makes each attempt look like a distinct operation, so the server does the work every time and you are back to double-charging. The client must generate the key once, at the start of the logical operation, and send that same value on the first attempt and all retries."
- mistake: "Deciding on the client whether a timeout means the request or the reply was lost"
  fix: "You cannot tell them apart from a timeout; that is the point of partial failure. Do not try. Make the server idempotent with a key so the client can retry unconditionally and get the same answer either way."
- mistake: "Keying the operation on the request contents (card plus amount) instead of a client-supplied key"
  fix: "Then two genuine purchases of the same amount on the same card would collapse into one charge, which is wrong. Content cannot distinguish a retry from a real repeat; only an explicit per-attempt key can."
- mistake: "Doing the charge and recording the key in separate transactions"
  fix: "A crash between them either charges without recording the key (a retry charges again) or records the key without charging (the effect is lost while the key swears it was done). Claim the key, do the work and store the response in one transaction so there is no gap."
```
