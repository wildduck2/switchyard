---
id: token-exchange-and-propagation
title: "Token exchange and propagation"
summary: "mTLS tells a service who called it, but the caller is usually another service, not the human whose request started the whole chain. When the gateway calls orders, and orders calls payments, payments still needs to know it is acting for the user alice -- and it needs to trust that fact without trusting every service in between unconditionally. The wrong answer is a shared internal secret that makes any holder omnipotent. The right answer is token exchange: each hop presents its token and receives a new, short-lived one scoped to the next service and carrying the original user's identity. This lesson builds signed, audience-bound tokens, shows a token meant for one service refused by another, and exchanges it for a correctly scoped one that propagates the user down the chain."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools], nodes: 1 }
objectives:
  - "Explain why a service needs the original end user's identity, not just its immediate caller's, several hops into a call chain"
  - "Show why a shared internal secret gives every holder unlimited, unidentifiable authority and no way to scope a call"
  - "Build a signed token that binds a subject (the user) and an audience (the intended service), and verify both"
  - "Show a token minted for one audience refused by a different service, so a token cannot be replayed across the chain"
  - "Exchange a token for one scoped to the next hop that carries the original subject, and assert the propagation on captured evidence"
sources:
  - title: "RFC 8693 -- OAuth 2.0 Token Exchange"
    url: https://www.rfc-editor.org/rfc/rfc8693
  - title: "Building Microservices, 2nd ed (Sam Newman) -- Confused deputy and propagating identity"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
resources:
  - title: "OAuth 2.0 -- Audience and the confused deputy problem"
    url: https://datatracker.ietf.org/doc/html/rfc8693#section-1
    kind: reference
  - title: "SPIFFE/SPIRE -- JWT-SVIDs for workload-to-workload calls"
    url: https://spiffe.io/docs/latest/spiffe-about/overview/
    kind: docs
---

The last lesson got a service to prove its identity to the next one with mTLS. But look at what that
actually establishes. When the gateway calls `orders`, mTLS tells `orders` that the caller is the
gateway. When `orders` then calls `payments`, mTLS tells `payments` that the caller is `orders`. At no
point does `payments` learn that this whole chain started because the user **alice** clicked "buy".
And `payments` often needs exactly that: to check that alice is allowed to spend, to write alice into
the audit log, to apply alice's limits. The immediate caller's identity is not the end user's identity,
and several hops in, the end user is the one who matters.

So the user's identity has to *propagate* down the chain. The question is how to carry it in a way that
a downstream service can trust without having to trust every service in between with everything.

## The shared-secret trap

The oldest answer, and still the most common, is a shared internal secret. Every service holds the
same key -- call it `INTERNAL_KEY` -- and a call is "trusted" if it carries that key. It is one
environment variable and it feels like security. It is the thing zero trust exists to kill, for three
separate reasons.

First, it carries no identity. A request bearing `INTERNAL_KEY` says only "someone who has the key
sent this"; it does not say who, or on whose behalf. `payments` cannot tell alice's purchase from
bob's, or a legitimate call from a replayed one. Second, it carries no audience. The same key opens
every service, so a key leaked from the lowly `email` service unlocks `payments` just as well -- the
blast radius of one compromise is the entire system. Third, it makes every service a **confused
deputy**: a service holding the all-powerful key can be tricked into using it for a request it should
have refused, and nothing downstream can tell the difference, because downstream sees only the key, not
who really asked.

```mermaid
flowchart TB
  subgraph bad["shared secret: any holder is omnipotent and anonymous"]
    G1["gateway (has KEY)"] -->|"KEY"| O1["orders (has KEY)"]
    O1 -->|"KEY"| P1["payments: who is this? unknown"]
    X["leaked KEY from email svc"] -->|"KEY"| P1
  end
```

The lesson of zero trust applies here too: a credential that proves membership ("I am inside, I have
the key") but not identity ("I am alice's request, routed through orders, bound for payments") is the
soft interior all over again, just carried in a header instead of a network boundary.

## Tokens that name a subject and an audience

The fix is a token that is specific in two ways the shared secret is not. It names a **subject** -- the
principal the call acts for, here the user `alice` -- and an **audience** -- the one service the token
is valid at. It is signed, so a service can verify it was issued by a trusted authority and not forged,
and it is short-lived, so a stolen one expires quickly. This is what a signed JWT is in a real system;
we will build a deliberately tiny version so the moving parts are visible.

Run one container with `openssl` to act as our signing-and-verifying shell -- in a real deployment the
signing key lives in a token service and each service verifies with the authority's public key, but one
container keeps the mechanism in view:

```console runnable
$ docker run -d --name sts alpine:3.21 tail -f /dev/null
1d0f3ad2e6c5aa8209029d450010fab220d756c4cb224ec4ca57e74a4c4e2820
$ docker exec sts sh -c 'apk add --no-cache openssl >/dev/null'
$ docker exec sts sh -c 'echo VE9LX1NFQ1JFVD0ibWVzaC1zdHMta2V5IgoKX3NpZygpIHsKICBwcmludGYgJyVzJyAiJDEiIHwgb3BlbnNzbCBkZ3N0IC1zaGEyNTYgLWhtYWMgIiRUT0tfU0VDUkVUIiB8IHNlZCAncy9eLio9IC8vJwp9CgpfZmllbGQoKSB7CiAgcHJpbnRmICclcycgIiQxIiB8IHNlZCAtbiAicy8uKiQyPVwoW147XSpcKS4qL1wxL3AiCn0KCm1pbnQoKSB7CiAgYm9keT0ic3ViPSQxO2F1ZD0kMjtleHA9JCgoICQoZGF0ZSArJXMpICsgMzAwICkpIgogIHByaW50ZiAnJXMuJXMnICIkYm9keSIgIiQoX3NpZyAiJGJvZHkiKSIKfQoKdmVyaWZ5KCkgewogIHRvaz0iJDEiOyB3YW50PSIkMiIKICBib2R5PSIke3RvayUuKn0iOyBzaWc9IiR7dG9rIyMqLn0iCiAgaWYgWyAiJHNpZyIgIT0gIiQoX3NpZyAiJGJvZHkiKSIgXTsgdGhlbiBlY2hvIElOVkFMSURfU0lHOyByZXR1cm4gMTsgZmkKICBpZiBbICIkKF9maWVsZCAiJGJvZHkiIGF1ZCkiICE9ICIkd2FudCIgXTsgdGhlbiBlY2hvIFdST05HX0FVRDsgcmV0dXJuIDE7IGZpCiAgaWYgWyAiJChkYXRlICslcykiIC1nZSAiJChfZmllbGQgIiRib2R5IiBleHApIiBdOyB0aGVuIGVjaG8gRVhQSVJFRDsgcmV0dXJuIDE7IGZpCiAgZWNobyAiT0sgc3ViPSQoX2ZpZWxkICIkYm9keSIgc3ViKSBhY3Q9JChfZmllbGQgIiRib2R5IiBhY3QpIgp9CgpleGNoYW5nZSgpIHsKICB0b2s9IiQxIjsgbWU9IiQyIjsgbmV4dD0iJDMiCiAgaWYgISB2ZXJpZnkgIiR0b2siICIkbWUiID4vZGV2L251bGwgMj4mMTsgdGhlbiBlY2hvIFJFRlVTRUQ7IHJldHVybiAxOyBmaQogIGlib2R5PSIke3RvayUuKn0iOyBzdWI9IiQoX2ZpZWxkICIkaWJvZHkiIHN1YikiCiAgYm9keT0ic3ViPSRzdWI7YXVkPSRuZXh0O2FjdD0kbWU7ZXhwPSQoKCAkKGRhdGUgKyVzKSArIDEyMCApKSIKICBwcmludGYgJyVzLiVzJyAiJGJvZHkiICIkKF9zaWcgIiRib2R5IikiCn0K | base64 -d > /tok.sh'
```

The helper gives three operations: `mint <sub> <aud>` issues a signed token for a subject and an
audience, `verify <token> <aud>` checks the signature and that the audience matches, and `exchange
<token> <me> <next>` (which we use later) swaps a token for a new one. The gateway authenticates alice
and mints a token for her to call `orders` -- subject `alice`, audience `orders`:

```console runnable
$ docker exec sts sh -c '. /tok.sh; mint alice orders'; echo
sub=alice;aud=orders;exp=1794667477.605d73df516c1e726b9bfe0b4ac8e9c4c947784f47309371fdf3d3cd2d4fd4a3
```

The token is `sub=alice;aud=orders;exp=...` followed by a dot and an HMAC signature over that body. The
`orders` service receives it and verifies it for its *own* audience, `orders`, which succeeds and tells
it the call acts for alice:

```console runnable
$ TOK=$(docker exec sts sh -c '. /tok.sh; mint alice orders'); echo
$ docker exec sts sh -c ". /tok.sh; verify '$TOK' orders"
OK sub=alice act=
```

It prints `OK sub=alice`. The signature proved the token is authentic, and the audience check proved it
was meant for `orders`.

## A token is not a skeleton key

Here is the property that makes audience binding worth the trouble. `orders` now needs to call
`payments`. The lazy move is to forward the token it received straight down -- but that token's audience
is `orders`, and `payments` checks the audience against *itself*:

```console runnable
$ docker exec sts sh -c ". /tok.sh; verify '$TOK' payments"
WRONG_AUD
```

It prints `WRONG_AUD` and refuses. The token minted for `orders` is useless at `payments`, by design.
This is the opposite of the shared secret: a credential captured in transit, or forwarded carelessly,
only works at the one service it was issued for. A leaked `orders` token cannot touch `payments`, and a
token stolen from the wire has a tiny blast radius and a short clock.

The signature is enforced too -- change a single character of the token and verification fails before
the audience is even considered:

```console runnable
$ BAD="${TOK%?}X"; echo
$ docker exec sts sh -c ". /tok.sh; verify '$BAD' orders"
INVALID_SIG
```

`INVALID_SIG`: the body and the signature no longer agree, so the token is rejected as a forgery.

## Exchange, not forward

If `orders` cannot forward its token to `payments`, how does alice's identity reach `payments` at all?
Through **token exchange**. `orders` presents the token it holds to the authority and asks for a new one
scoped to `payments`. The authority verifies the incoming token is valid for `orders`, then mints a
fresh token whose subject is still `alice` -- the identity propagates -- whose audience is now
`payments`, and which records that `orders` is the actor making this particular call on alice's behalf:

```console runnable
$ NEXT=$(docker exec sts sh -c ". /tok.sh; exchange '$TOK' orders payments"); echo
$ echo "$NEXT"
sub=alice;aud=payments;act=orders;exp=1794667298.8f825829bef87619d6223e41f9fc1237e4b12845b5dab2a55f61d8c2c7206dc7
```

`payments` verifies this new token for its own audience, and it succeeds -- and crucially it still names
alice as the subject, with `orders` recorded as the actor:

```console runnable
$ docker exec sts sh -c ". /tok.sh; verify '$NEXT' payments"
OK sub=alice act=orders
```

It prints `OK sub=alice act=orders`. The end user's identity travelled two hops down the chain without
any service forwarding a credential it was handed, and without any shared omnipotent key. Each hop got a
token good only for the next service, carrying the original subject and a truthful record of who passed
it along.

```mermaid
sequenceDiagram
  participant GW as gateway
  participant STS as token authority
  participant O as orders
  participant P as payments
  GW->>STS: authenticate alice, mint(sub=alice, aud=orders)
  STS->>GW: token A (aud=orders)
  GW->>O: call with token A
  Note over O: verify(A, orders) -> OK, acts for alice
  O->>STS: exchange(A, me=orders, next=payments)
  STS->>O: token B (sub=alice, aud=payments, act=orders)
  O->>P: call with token B
  Note over P: verify(B, payments) -> OK sub=alice act=orders
```

This is OAuth 2.0 Token Exchange (RFC 8693) in miniature, and the same shape SPIFFE's JWT-SVIDs use for
workload-to-workload calls. Real tokens are JWTs signed with the authority's private key and verified
with its public key, so a service can verify without being able to mint -- but the subject claim, the
audience claim, the actor claim and the short expiry are exactly what you just used.

## Capture the propagation, then assert

The outcomes above are deterministic, but the course contract still holds: capture each hop's result
with `cap` and assert the **invariants** with `assert-evidence` -- a token meant for `orders` is refused
at `payments`, the exchanged token is accepted at `payments`, and it still carries alice as the subject.

```task
id: tok-propagate-alice
title: "Propagate the user, refuse the wrong audience"
goal: |
  The setup has started a container `sts` with `openssl` and the token helper at `/tok.sh`, loaded with
  `. /tok.sh` inside each `docker exec`. It provides `mint <sub> <aud>`, `verify <token> <aud>` (prints
  `OK sub=... act=...` or a reason such as `WRONG_AUD` / `INVALID_SIG`), and `exchange <token> <me>
  <next>`. The evidence file is truncated.

  Model a call chain: the gateway mints a token for user `alice` to call `orders`; `orders` must then
  reach `payments`. Capture each result, then let the checks assert the invariants.

  1. Mint a token for subject `alice`, audience `orders`. Keep it in a shell variable.
  2. Try to use that token at `payments` (`verify <token> payments`). It is refused. Capture the event
     `replay` with field `rejected=yes` if the output is not an `OK` line (`rejected=no` if it is).
  3. Exchange the token (`exchange <token> orders payments`) for one scoped to `payments`, keep it, and
     `verify` it at `payments`. Capture the event `propagated` with three fields: `accepted=yes` if the
     output starts with `OK` (`accepted=no` otherwise), `sub` set to the subject the verify reported,
     and `act` set to the actor it reported.

  These outcomes are deterministic, but follow the course contract: capture with `cap`, assert with
  `assert-evidence`. The invariants: the `orders` token is rejected at `payments`, the exchanged token
  is accepted there, and it still carries `sub=alice` with `act=orders`.
hints:
  - "Capture a token into a variable: `TOK=$(docker exec sts sh -c '. /tok.sh; mint alice orders')`."
  - "Pass a token into a verify safely by single-quoting the expansion: `docker exec sts sh -c \". /tok.sh; verify '$TOK' payments\"`."
  - "Decide rejected/accepted from the output: `echo \"$out\" | grep -q '^OK'` is true only when the token was accepted."
  - "Pull a field out of an OK line: `echo \"$out\" | sed -n 's/.*sub=\\([^ ]*\\).*/\\1/p'` gives the subject; the same with act= gives the actor."
  - "`cap <event> k=v ...` writes one JSON line; `assert-evidence <event> --where k=v` reads it back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f sts >/dev/null 2>&1
  docker run -d --name sts alpine:3.21 tail -f /dev/null >/dev/null
  docker exec sts sh -c 'apk add --no-cache openssl >/dev/null'
  docker exec sts sh -c 'echo VE9LX1NFQ1JFVD0ibWVzaC1zdHMta2V5IgoKX3NpZygpIHsKICBwcmludGYgJyVzJyAiJDEiIHwgb3BlbnNzbCBkZ3N0IC1zaGEyNTYgLWhtYWMgIiRUT0tfU0VDUkVUIiB8IHNlZCAncy9eLio9IC8vJwp9CgpfZmllbGQoKSB7CiAgcHJpbnRmICclcycgIiQxIiB8IHNlZCAtbiAicy8uKiQyPVwoW147XSpcKS4qL1wxL3AiCn0KCm1pbnQoKSB7CiAgYm9keT0ic3ViPSQxO2F1ZD0kMjtleHA9JCgoICQoZGF0ZSArJXMpICsgMzAwICkpIgogIHByaW50ZiAnJXMuJXMnICIkYm9keSIgIiQoX3NpZyAiJGJvZHkiKSIKfQoKdmVyaWZ5KCkgewogIHRvaz0iJDEiOyB3YW50PSIkMiIKICBib2R5PSIke3RvayUuKn0iOyBzaWc9IiR7dG9rIyMqLn0iCiAgaWYgWyAiJHNpZyIgIT0gIiQoX3NpZyAiJGJvZHkiKSIgXTsgdGhlbiBlY2hvIElOVkFMSURfU0lHOyByZXR1cm4gMTsgZmkKICBpZiBbICIkKF9maWVsZCAiJGJvZHkiIGF1ZCkiICE9ICIkd2FudCIgXTsgdGhlbiBlY2hvIFdST05HX0FVRDsgcmV0dXJuIDE7IGZpCiAgaWYgWyAiJChkYXRlICslcykiIC1nZSAiJChfZmllbGQgIiRib2R5IiBleHApIiBdOyB0aGVuIGVjaG8gRVhQSVJFRDsgcmV0dXJuIDE7IGZpCiAgZWNobyAiT0sgc3ViPSQoX2ZpZWxkICIkYm9keSIgc3ViKSBhY3Q9JChfZmllbGQgIiRib2R5IiBhY3QpIgp9CgpleGNoYW5nZSgpIHsKICB0b2s9IiQxIjsgbWU9IiQyIjsgbmV4dD0iJDMiCiAgaWYgISB2ZXJpZnkgIiR0b2siICIkbWUiID4vZGV2L251bGwgMj4mMTsgdGhlbiBlY2hvIFJFRlVTRUQ7IHJldHVybiAxOyBmaQogIGlib2R5PSIke3RvayUuKn0iOyBzdWI9IiQoX2ZpZWxkICIkaWJvZHkiIHN1YikiCiAgYm9keT0ic3ViPSRzdWI7YXVkPSRuZXh0O2FjdD0kbWU7ZXhwPSQoKCAkKGRhdGUgKyVzKSArIDEyMCApKSIKICBwcmludGYgJyVzLiVzJyAiJGJvZHkiICIkKF9zaWcgIiRib2R5IikiCn0K | base64 -d > /tok.sh'
checks:
  - name: "a token minted for orders is rejected at payments"
    run: assert-evidence replay --where rejected=yes >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the exchanged token is accepted at payments"
    run: assert-evidence propagated --where accepted=yes >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the exchanged token still carries the original user alice"
    run: assert-evidence propagated --where sub=alice >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the exchanged token records orders as the actor"
    run: assert-evidence propagated --where act=orders >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  TOK=$(docker exec sts sh -c '. /tok.sh; mint alice orders')

  r=$(docker exec sts sh -c ". /tok.sh; verify '$TOK' payments")
  echo "$r" | grep -q '^OK' && cap replay rejected=no || cap replay rejected=yes

  NEXT=$(docker exec sts sh -c ". /tok.sh; exchange '$TOK' orders payments")
  v=$(docker exec sts sh -c ". /tok.sh; verify '$NEXT' payments")
  sub=$(echo "$v" | sed -n 's/.*sub=\([^ ]*\).*/\1/p')
  act=$(echo "$v" | sed -n 's/.*act=\([^ ]*\).*/\1/p')
  if echo "$v" | grep -q '^OK'; then cap propagated accepted=yes sub=$sub act=$act; else cap propagated accepted=no sub=$sub act=$act; fi
```

```console runnable
$ docker rm -f sts
sts
```

mTLS answers "who is my caller"; token exchange answers "on whose behalf, and is this call meant for
me". The shared internal secret fails both -- it is anonymous and omnipotent, the header-shaped version
of trusting the network. A signed token bound to a subject and an audience fixes it: the subject
propagates the end user down the chain, the audience stops a token being replayed at a service it was
not issued for, and exchange lets each hop obtain a correctly scoped token without forwarding the one it
holds. That is the whole zero-trust posture, end to end -- every call authenticated with mTLS, every
call authorised for a named user and a named destination, nothing trusted for merely being on the
inside. With identity, encryption and propagation in place, the mesh has made the network safe to build
on without ever making it safe to trust.

```quiz
id: tok-why-propagate
question: "The gateway calls orders, and orders calls payments. mTLS is on everywhere. Why does payments still need something more to know it is acting for the user alice?"
options:
  - text: "mTLS authenticates only the immediate caller, so payments learns its caller is orders, not that the chain began with alice; the end user's identity must be carried in the request to reach payments"
    correct: true
  - text: "mTLS encrypts the traffic but does not authenticate anyone, so no identity is available at any hop"
    correct: false
  - text: "payments can read alice's identity from the TLS certificate orders presents, so nothing more is needed"
    correct: false
  - text: "payments should call back to the gateway to ask who the user is on every request"
    correct: false
explain: "Each mTLS connection authenticates the two endpoints of that one hop. On the orders-to-payments hop, mTLS proves the caller is orders -- it says nothing about alice, who is two hops upstream. But payments is often where the user actually matters: her spending limit, her authorisation, her audit entry. So the user's identity has to travel in the request itself, in a token, rather than being inferred from the connection. The certificate orders presents carries orders' identity, not alice's."
```

```quiz
id: tok-shared-secret
question: "Why is a single shared INTERNAL_KEY that every service trusts the wrong way to authorise internal calls?"
options:
  - text: "It proves membership but not identity or intended destination: any holder can call any service as anyone, a leak anywhere unlocks everything, and no service can tell on whose behalf a call is made"
    correct: true
  - text: "It is too slow to verify on every request, so it hurts latency more than tokens do"
    correct: false
  - text: "It only works within a single language runtime, so polyglot systems cannot use it"
    correct: false
  - text: "It is fine for authorisation; its only weakness is that it must be rotated yearly"
    correct: false
explain: "The shared secret is the network-trust model wearing a header. It carries no subject, so payments cannot distinguish alice's call from bob's or from a replay; it carries no audience, so a key leaked from the least important service opens the most important one; and it turns every service into a potential confused deputy, since anything holding the omnipotent key can be tricked into using it. Zero trust rejects exactly this: a credential must name who the call is for and which service it is valid at, which a flat shared secret cannot do."
```

```quiz
id: tok-exchange
question: "orders holds a token with sub=alice, aud=orders and must call payments. Why exchange the token instead of forwarding it, and what does the exchanged token contain?"
options:
  - text: "payments checks the audience against itself, so a token with aud=orders is refused there; exchange mints a new token with aud=payments that still carries sub=alice and records act=orders, so the user propagates while the token stays scoped to one hop"
    correct: true
  - text: "Forwarding works fine; exchange only renews the expiry and changes nothing else about the token"
    correct: false
  - text: "Exchange replaces alice with orders as the subject, so payments sees orders as the principal"
    correct: false
  - text: "Exchange removes the audience entirely so the token works at every downstream service"
    correct: false
explain: "Audience binding is what makes a stolen or carelessly forwarded token nearly useless: a token issued for orders fails the audience check at payments. To reach payments legitimately, orders asks the authority to exchange its valid token for a new one scoped to payments. The new token keeps sub=alice -- that is the propagation -- changes the audience to payments, and adds act=orders so the record shows alice's request was passed along by orders. Removing the audience, or swapping the subject to orders, would throw away the two properties the whole scheme exists to provide."
```

```mistakes
- mistake: "Using one shared internal secret to authorise all service-to-service calls"
  fix: "A flat shared key is anonymous and omnipotent: it names no user and no destination, a leak anywhere compromises everything, and any holder can act as anyone. Use signed tokens that bind a subject (who the call acts for) and an audience (which service it is valid at), so authorisation depends on a verified, scoped identity rather than possession of a skeleton key."
- mistake: "Forwarding the token you received straight to the next service"
  fix: "A token's audience names the service it was issued for, so forwarding it either fails the downstream audience check or, if your tokens have no audience, hands every service a credential good everywhere. Exchange the token for one scoped to the next hop, which keeps the original subject and records you as the actor, so the credential stays narrow and the user's identity still propagates."
- mistake: "Issuing tokens with no audience so they work everywhere"
  fix: "An audience-less bearer token is a skeleton key: capture it once and replay it at any service. The audience claim is what shrinks a stolen token's blast radius to a single hop. Always bind the audience, and let token exchange produce correctly scoped tokens for onward calls."
- mistake: "Propagating the user's identity in a plain header the caller can set"
  fix: "A header like X-User: alice is a claim any service (or intruder) can write, which is the shared-secret problem again. The subject must ride inside a signed token the downstream service verifies against the authority, so it cannot be fabricated by whoever happens to be making the call."
- mistake: "Giving tokens long lifetimes for convenience"
  fix: "A token is a bearer credential while it is valid, so a long expiry is a long replay window if one leaks. Keep lifetimes short -- minutes -- and mint or exchange fresh tokens per call or per short burst, so a captured token is stale almost immediately, the same reasoning that makes short-lived mTLS certificates the norm."
```
