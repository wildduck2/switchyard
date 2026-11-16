---
id: safe-retries
title: "Safe retries"
summary: "A retry is the first tool everyone reaches for, and it is safe only when the work it repeats is idempotent -- doing it twice leaves the same result as doing it once. The hard part is that a timeout cannot tell a lost request from a lost reply, so the one case where a retry is dangerous (the work already happened) is invisible from where you stand. This lesson shows a retry charging twice against a non-idempotent endpoint, then makes the same operation safe with an idempotency key so the server collapses the duplicate. The rule you leave with: retry freely when the effect is idempotent, and never retry a non-idempotent effect without a key the server can dedupe on."
minutes: 30
objectives:
  - "Define idempotence and explain why only idempotent work is safe to retry blindly"
  - "Connect the retry danger to partial failure: a timeout cannot distinguish a lost request from a lost reply"
  - "Reproduce a retry doubling a non-idempotent effect, and capture the doubled count as evidence"
  - "Make the same operation safe with an idempotency key the server dedupes on"
  - "Classify common operations as idempotent or not, and name the usual ways to add a key"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "Release It!, 2nd ed -- Stability Patterns (retries and idempotence)"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
resources:
  - title: "Stripe API -- Idempotent requests"
    url: https://docs.stripe.com/api/idempotent_requests
    kind: docs
  - title: "Amazon Builders' Library -- Timeouts, retries, and backoff with jitter"
    url: https://aws.amazon.com/builders-library/timeouts-retries-and-backoff-with-jitter/
    kind: guide
---

A retry is the cheapest resilience pattern there is: the call failed, so make it again. It works
because most failures in a distributed system are transient -- a dropped packet, a node mid-restart,
a connection reset under load -- and a second attempt a moment later often just succeeds. If you add
only one thing to a client that talks to a flaky dependency, a retry is the thing to add.

It is also the pattern that most often turns a small problem into a bad one, and the reason is the
single fact the partial-failure lesson drilled into you: when you send a request and hear silence,
you cannot tell which of several very different things happened. The request might have been lost on
the way out. The node might have crashed before it did any work. Or -- and this is the case that
hurts -- the node might have done the work and only the *reply* got lost on the way back. From where
you stand all three look identical, because all three are silence, and a timeout does not resolve the
ambiguity. It just lets you pick an assumption so you can move on.

```mermaid
flowchart TB
  S[Client sends 'charge $20'] --> W{Reply before timeout?}
  W -->|yes| OK[Done, charged once]
  W -->|no, silence| U["Did the charge happen?<br/>You cannot tell"]
  U --> A["Request lost: charge did NOT happen<br/>-> retry is correct"]
  U --> B["Node crashed before charging<br/>-> retry is correct"]
  U --> C["Charged, reply lost<br/>-> retry charges AGAIN"]
```

The retry is the right move in two of those three branches and a disaster in the third, and you
cannot see which branch you are in. So the whole question of whether a retry is safe comes down to
this: **what happens if the work runs twice?** If running it twice is the same as running it once,
the ambiguous branch costs you nothing -- resend and stop worrying. If running it twice doubles a
real effect, the ambiguous branch is a second charge on a customer's card, and no timeout value makes
it safe.

## Idempotence is the whole game

An operation is **idempotent** if applying it more than once has the same effect as applying it once.
This is the property that makes a retry safe, and it is worth being precise about, because it is
about the *effect on state*, not about getting the same response.

- `GET /account/42` is idempotent: reading a value any number of times leaves the value unchanged.
- `PUT /account/42/email` with a specific new email is idempotent: setting a field to a value, then
  setting it to the same value again, lands you in the same place. The second write is a no-op in
  effect.
- `DELETE /account/42` is idempotent in effect: the account is gone after one call and still gone
  after two. (The second call may return 404 instead of 204 -- a different *response*, but the same
  *state*.)
- `POST /charges {amount: 20}` is **not** idempotent: each call creates a new charge. Two calls, two
  charges, forty dollars.

That last one is the shape of every dangerous retry: append a row, send an email, increment a
counter, enqueue a job, ship an order. Each is a fresh side effect every time it runs, so a retry on
the ambiguous branch doubles it. The HTTP method names are a useful mnemonic -- the spec defines GET,
PUT, and DELETE as idempotent and POST as not -- but the mnemonic is only as good as your
implementation. A `PUT` that does `balance = balance + amount` is not idempotent no matter what the
spec says; a `POST` that your server dedupes is effectively idempotent even though the method says it
is not. The effect on state is what counts.

The combination you are usually aiming for is **at-least-once delivery plus an idempotent effect**.
The network and your retries together give you at-least-once: the request will arrive one or more
times, never zero. Idempotence makes the "or more" harmless. Multiply the two and you get what people
loosely call "exactly-once" -- not because any message was delivered exactly once (none ever is), but
because the *effect* happened exactly once even though the message arrived twice. Exactly-once
delivery is a myth; exactly-once effect through idempotence is routine engineering.

## A charge that runs twice

Build a tiny service with a non-idempotent endpoint and watch a retry double its effect. The service
is a `nicolaka/netshoot` container -- it carries `socat`, `wget`, and a shell, which is all we need to
stand up a counting endpoint. No network shaping here, so no special capabilities.

```console runnable
$ docker network create retrynet
4776b46a4f9191b6ba1077f1a35074827593d351271a35146f203dd556250de2
$ docker run -d --name svc    --network retrynet nicolaka/netshoot:v0.13 sleep infinity
dd2e7abcaffc732cb6f3a07316cbc299c6f6145685640ea6ecdae51936646256
$ docker run -d --name client --network retrynet nicolaka/netshoot:v0.13 sleep infinity
89965f290d2a946af2cbc5186e32cdb20a0572bc15a9be420fab5abbf45b29e8
```

The charge endpoint on port 80 does the simplest non-idempotent thing: every time it is hit, it
appends one line to a ledger and says `charged`. There is no dedupe, no key, nothing -- each
connection is a fresh charge, the way a naive `POST /charges` handler behaves:

```console runnable
$ docker exec svc sh -c 'cat > /charge.sh <<"EOF"
> #!/bin/sh
> echo "charge" >> /tmp/ledger
> printf "HTTP/1.0 200 OK\r\nConnection: close\r\n\r\ncharged\n"
> EOF
> chmod +x /charge.sh'
$ docker exec -d svc sh -c 'socat TCP-LISTEN:80,fork,reuseaddr EXEC:/charge.sh'
```

Wait for the endpoint to answer before driving it -- a socket that has not finished binding looks
exactly like a dead one, and a fixed `sleep` is a bet on how fast the container started:

```console runnable
$ wait-for "docker exec client wget -q -T 2 -O- http://svc/charge" --timeout 30
```

Now play out the dangerous branch by hand. Your client sends one charge. The charge happens, but the
acknowledgement is lost on the way back -- the node is fine, the reply just never arrived -- so your
retry logic, seeing silence, sends the charge again. Two deliveries of what you thought was one
operation:

```console runnable
$ docker exec client wget -q -T 3 -O- http://svc/charge
charged
$ docker exec client wget -q -T 3 -O- http://svc/charge
charged
```

The ledger has the damage in it. One logical charge, two lines, forty dollars where there should
have been twenty:

```console runnable
$ docker exec svc sh -c 'grep -c charge /tmp/ledger'
3
```

Nothing here is a bug in the usual sense. The client behaved correctly -- it retried an operation it
had no confirmation of. The server behaved correctly -- it charged each request it received. The
network behaved normally -- it dropped a reply, which networks do. The money was still charged twice,
because the effect was not idempotent and the retry had no way to know the first attempt had already
landed.

## The same operation, made safe

The fix is not to stop retrying -- retrying is why the charge gets through at all when the first
attempt really was lost. The fix is to give the server a way to recognise the *retry* as the same
operation it already did, so the second delivery becomes a no-op. That handle is an **idempotency
key**: a unique token the client generates once per logical operation and resends unchanged on every
retry. The server records the keys it has completed and, on seeing a key it already finished, returns
the original result instead of doing the work again.

```mermaid
sequenceDiagram
  participant C as Client
  participant S as Server
  Note over C: key = op-77 (generated once)
  C->>S: charge, key=op-77
  S->>S: op-77 unseen -> charge, record op-77
  S--xC: reply lost
  Note over C: timeout -> retry, SAME key
  C->>S: charge, key=op-77
  S->>S: op-77 already done -> skip, return old result
  S-->>C: charged (once, total)
```

Here is the keyed endpoint on port 8080. It reads the key out of the request path, and only charges
if it has not seen that key before:

```console runnable
$ docker exec svc sh -c 'cat > /idem.sh <<"EOF"
> #!/bin/sh
> read req
> req=$(printf "%s" "$req" | tr -d "\r")
> set -- $req
> key=$(printf "%s" "$2" | tr -d "/")
> if [ -f "/tmp/seen_$key" ]; then
>   body="duplicate ignored"
> else
>   : > "/tmp/seen_$key"
>   echo "charge $key" >> /tmp/ledger_idem
>   body="charged"
> fi
> printf "HTTP/1.0 200 OK\r\nConnection: close\r\n\r\n%s\n" "$body"
> EOF
> chmod +x /idem.sh'
$ docker exec -d svc sh -c 'socat TCP-LISTEN:8080,fork,reuseaddr EXEC:/idem.sh'
$ wait-for "docker exec client wget -q -T 2 -O- http://svc:8080/charge/warmup" --timeout 30
```

Now the same two deliveries as before -- the operation and its retry -- but carrying the same key
`op-77` both times, exactly as a retry should:

```console runnable
$ docker exec client wget -q -T 3 -O- http://svc:8080/charge/op-77
charged
$ docker exec client wget -q -T 3 -O- http://svc:8080/charge/op-77
duplicate ignored
```

The second delivery was recognised and dropped. One logical charge, one line in the ledger, even
though the request arrived twice:

```console runnable
$ docker exec svc sh -c 'grep -c "op-77" /tmp/ledger_idem'
1
```

That is the pattern in one picture: the client retries as aggressively as it likes, the network
duplicates as freely as it likes, and the effect still happens once, because the server has a stable
name for the operation and refuses to do it twice. Real systems store these keys with a TTL in a
database or a cache rather than as files, and return the *stored response* for a repeat so the retry
even sees the right answer, but the idea is exactly what you just built. Stripe, to name the canonical
example, takes an `Idempotency-Key` header on every write endpoint for precisely this reason.

## Clean up

```console runnable
$ docker rm -f svc client
svc
client
$ docker network rm retrynet
retrynet
```

A retry is safe when the work is idempotent and a loaded gun when it is not, and the ambiguity of
partial failure means you must assume the dangerous branch is always possible. So the discipline is:
make the effect idempotent -- by its nature where you can (a `PUT` to a fixed value, a `DELETE`), or
with an idempotency key where you cannot (anything that creates, charges, sends, or appends) -- and
only then let the client retry without fear. The next lessons take the retry itself apart: how to
space the attempts so they do not all land at once, and what happens to the system underneath when
every client retries into the same failure at the same time.

```quiz
id: retry-safe-idempotent
question: "What property makes an operation safe to retry blindly after a timeout?"
options:
  - text: "Idempotence: running it more than once has the same effect on state as running it once, so the duplicate a retry might cause is harmless"
    correct: true
  - text: "A short timeout, so the retry fires before the first attempt can have completed"
    correct: false
  - text: "Using the POST method, which the HTTP spec defines as retry-safe"
    correct: false
  - text: "A fast network, so replies are never lost and retries are never needed"
    correct: false
explain: "Safety comes from what a second execution does to state. If the effect is idempotent, the ambiguous branch of partial failure -- where the work already ran and only the reply was lost -- costs nothing, because doing it again lands you in the same place. No timeout value helps, because you can never distinguish a lost request from a lost reply. POST is in fact the one common method the spec defines as not idempotent; it is PUT, GET and DELETE that are idempotent, and even then only if your handler actually implements them that way."
```

```quiz
id: retry-silence
question: "Your client sends 'charge the card', the timeout fires, and you heard nothing. Why can't you just resend safely?"
options:
  - text: "Silence is consistent with the charge having already happened and only the reply being lost, in which case resending charges a second time"
    correct: true
  - text: "Resending is always safe; the only risk is that the second attempt is slower than the first"
    correct: false
  - text: "The server will reject the second request automatically because it is a duplicate"
    correct: false
  - text: "A timeout guarantees the request was lost on the way out, so a resend simply completes it"
    correct: false
explain: "A timeout cannot tell a lost request from a lost reply -- both produce the same silence. If the request was lost, resending is correct and necessary. If the charge succeeded and only its acknowledgement was dropped, resending runs the non-idempotent effect a second time. Without a server-side dedupe mechanism there is nothing that automatically rejects the duplicate; the server sees a normal, well-formed second charge and processes it."
```

```quiz
id: retry-idempotency-key
question: "How does an idempotency key make a non-idempotent operation like 'create a charge' safe to retry?"
options:
  - text: "The client generates one key per logical operation and resends it unchanged on every retry; the server records completed keys and turns any repeat of a key into a no-op that returns the original result"
    correct: true
  - text: "The key encrypts the request so the network cannot duplicate it in flight"
    correct: false
  - text: "The key tells the client not to retry, so only one request is ever sent"
    correct: false
  - text: "The server generates a fresh key on each request so it can tell the attempts apart and charge each one"
    correct: false
explain: "The client picks the key once, before the first attempt, and every retry of that same logical operation carries the identical key. The server keeps a record of which keys it has already completed; when a key reappears it skips the work and replays the stored result, so the effect happens once no matter how many times the request is delivered. The client must generate the key -- a server-generated key would be new on every attempt and would make each retry look like a brand-new operation."
```

```quiz
id: retry-exactly-once
question: "A colleague says their queue gives 'exactly-once delivery' so retries are unnecessary. What is the accurate framing?"
options:
  - text: "Exactly-once delivery is not achievable over an unreliable network; what you build instead is at-least-once delivery plus an idempotent effect, which yields exactly-once effect"
    correct: true
  - text: "Exactly-once delivery is standard in modern queues, so idempotence is obsolete"
    correct: false
  - text: "At-most-once is the safe default, so dropping messages is preferable to duplicating them"
    correct: false
  - text: "Exactly-once requires only disabling retries everywhere in the system"
    correct: false
explain: "No message passing over a network can guarantee a message arrives exactly once, because the sender can never be certain a delivery succeeded and must choose between resending (risking a duplicate) and not resending (risking a loss). The practical construction is at-least-once delivery -- keep retrying until acknowledged -- combined with an idempotent effect on the receiving side, so duplicates are absorbed. The delivery happens one-or-more times; the effect happens once. Systems that advertise exactly-once are doing this underneath, with dedupe keys and transactional sinks."
```

```task
id: retry-double-then-dedupe
title: "Double a charge, then dedupe it"
goal: |
  The setup has built a network `rxnet` with two `nicolaka/netshoot` containers: a service `rxsvc`
  and a `rxclient`. `rxsvc` serves two endpoints. On port 80, `GET /charge` is non-idempotent: every
  request appends one line to `/tmp/ledger`. On port 8080, `GET /charge/<key>` is idempotent: it
  appends to `/tmp/ledger_idem` only the first time it sees a given key. Both are confirmed reachable.

  Show the retry hazard, then show the fix, and capture both counts as evidence.

  1. Simulate one logical charge whose reply was lost: from `rxclient`, request `http://rxsvc/charge`
     twice (the original and the retry).
  2. Read the non-idempotent ledger line count and capture it as the event `naive` with field
     `n=<count>`.
  3. Now the safe version: from `rxclient`, request `http://rxsvc:8080/charge/op-77` twice -- the same
     key both times, as a real retry would carry.
  4. Read the idempotent ledger line count and capture it as the event `keyed` with field `n=<count>`.

  The ledger counts are the invariant: a blind retry doubles the non-idempotent effect to 2, while the
  keyed endpoint collapses the duplicate to 1.
hints:
  - "Count with `docker exec rxsvc sh -c 'grep -c charge /tmp/ledger'` for the naive side and `grep -c op-77 /tmp/ledger_idem` for the keyed side; both print a bare integer."
  - "Capture a computed count like this: `n=$(docker exec rxsvc sh -c 'grep -c charge /tmp/ledger'); cap naive n=$n`."
  - "The key goes in the path: `http://rxsvc:8080/charge/op-77`, and it must be identical on both requests or the server treats them as two different operations."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f rxsvc rxclient >/dev/null 2>&1 || true
  docker network rm rxnet >/dev/null 2>&1 || true
  docker network create rxnet >/dev/null
  docker run -d --name rxsvc    --network rxnet nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker run -d --name rxclient --network rxnet nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker exec rxsvc sh -c 'printf "#!/bin/sh\necho charge >> /tmp/ledger\nprintf \"HTTP/1.0 200 OK\\r\\nConnection: close\\r\\n\\r\\ncharged\\n\"\n" > /charge.sh && chmod +x /charge.sh'
  docker exec rxsvc sh -c 'cat > /idem.sh <<"EOF"
  #!/bin/sh
  read req
  req=$(printf "%s" "$req" | tr -d "\r")
  set -- $req
  key=$(printf "%s" "$2" | tr -d "/")
  if [ -f "/tmp/seen_$key" ]; then body="duplicate ignored"; else : > "/tmp/seen_$key"; echo "charge $key" >> /tmp/ledger_idem; body="charged"; fi
  printf "HTTP/1.0 200 OK\r\nConnection: close\r\n\r\n%s\n" "$body"
  EOF
  chmod +x /idem.sh'
  docker exec -d rxsvc sh -c 'socat TCP-LISTEN:80,fork,reuseaddr EXEC:/charge.sh'
  docker exec -d rxsvc sh -c 'socat TCP-LISTEN:8080,fork,reuseaddr EXEC:/idem.sh'
  wait-for "docker exec rxclient wget -q -T 2 -O- http://rxsvc/charge" --timeout 30
  wait-for "docker exec rxclient wget -q -T 2 -O- http://rxsvc:8080/charge/warmup" --timeout 30
  docker exec rxsvc sh -c ': > /tmp/ledger'
checks:
  - name: "the blind retry doubled the non-idempotent effect"
    run: assert-evidence naive --where n=2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the idempotency key collapsed the retry to a single effect"
    run: assert-evidence keyed --where n=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  docker exec rxclient wget -q -T 3 -O- http://rxsvc/charge
  docker exec rxclient wget -q -T 3 -O- http://rxsvc/charge
  n=$(docker exec rxsvc sh -c 'grep -c charge /tmp/ledger'); cap naive n=$n
  docker exec rxclient wget -q -T 3 -O- http://rxsvc:8080/charge/op-77
  docker exec rxclient wget -q -T 3 -O- http://rxsvc:8080/charge/op-77
  m=$(docker exec rxsvc sh -c 'grep -c op-77 /tmp/ledger_idem'); cap keyed n=$m
```
</content>
</invoke>
