---
id: consent-and-minimization
title: "Consent and minimization"
summary: "Consent is not a checkbox and minimization is not a data-retention afterthought; they are two halves of the same design decision about what you are allowed to collect and why. Real consent is specific, informed, freely given, and -- the part systems get wrong -- revocable, which means a withdrawal has to actually stop the downstream use. This lesson contrasts a blanket-consent design that over-collects behind a single agree button with a per-purpose design that collects the minimum each purpose needs and gates each use on its own consent. You build the per-purpose gate, revoke one purpose, and prove the revoked processing is refused while the core service keeps working."
minutes: 30
objectives:
  - "State the four properties of real consent -- specific, informed, freely given, revocable -- and why a single agree button fails them"
  - "Apply purpose limitation and data minimization: collect only the fields a stated purpose needs, and do not reuse them for another"
  - "Contrast a blanket-consent over-collecting design with a per-purpose minimal design on the same feature"
  - "Build a consent gate that checks the purpose's consent before any processing and denies it when consent is absent"
  - "Revoke one purpose and prove the revoked use is refused and its derived data deleted while the core service still works, on captured evidence"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Doing the Right Thing"
    url: https://dataintensive.net/
  - title: "GDPR Article 7 -- conditions for consent"
    url: https://gdpr-info.eu/art-7-gdpr/
resources:
  - title: "GDPR Article 5 -- purpose limitation and data minimisation"
    url: https://gdpr-info.eu/art-5-gdpr/
    kind: reference
    note: "Collect for a specified purpose, use only for that purpose, and collect no more than the purpose needs."
---

"Do you agree to our terms?" with one button is the consent design most systems ship, and it is
consent in roughly the way a contract signed under duress is agreement. It bundles everything you
might ever want to do with a person's data into a single yes that they must give to use the product
at all, written in language built to be skimmed. It gets you a row in a table that says `agreed=true`
and a legal fig leaf, and it fails almost every property that makes consent mean something.

Consent and minimization look like two separate topics -- one about permission, one about how much
you store -- but they are two halves of one decision: *what are we allowed to collect, and for what?*
You cannot answer the minimization question ("how little can we collect?") without the consent
question ("what did they actually agree to let us do?"), because the purpose they consented to is
exactly what sets the minimum. This lesson treats them as the single thing they are.

## What real consent requires

Consent that means something has four properties, and the single agree button fails each one:

- **Specific.** It is for a named purpose -- "use my email to send order receipts" -- not a blanket
  "use my data." A yes that covers everything covers nothing in particular, so it cannot be reasoned
  about or honoured selectively.
- **Informed.** The person knows what they are agreeing to in language they can actually read. A
  forty-page policy designed to be scrolled past is the opposite of informed, by design.
- **Freely given.** It is a real choice, not the price of entry for a service that has no need of the
  data. "Agree to location tracking or you cannot read the article" is coercion, not consent.
- **Revocable.** The person can take it back, and taking it back actually stops the use. This is the
  one systems break most often: they record the withdrawal and keep processing anyway, because the
  consent flag and the processing code were never wired together.

```mermaid
flowchart TB
  subgraph Blanket["Blanket consent"]
    A["One agree button"] --> AA["agreed = true"]
    AA --> AU["Unlocks every purpose"]
    AU --> AX["Withdraw = lose the whole service"]
  end
  subgraph PerPurpose["Per-purpose consent"]
    B["Core: deliver the service"] --> BC["consent.core"]
    C["Marketing"] --> MC["consent.marketing"]
    D["Analytics"] --> DC["consent.analytics"]
    BC --> G{"Gate per use"}
    MC --> G
    DC --> G
    G --> GX["Withdraw one, keep the rest"]
  end
```

## Purpose limitation sets the minimum

Once consent is tied to a specific purpose, minimization follows almost mechanically. **Purpose
limitation** says data collected for one purpose may not be used for another without fresh consent.
**Data minimization** says you collect no more than the stated purpose needs. Together they turn a
vague "what should we collect?" into a precise question you can answer field by field: for this
purpose, which fields are strictly required?

Take a flashlight app -- the canonical offender. The stated purpose is "turn on the torch." The
fields that purpose needs: none. No account, no email, no location, no contacts. A flashlight app
that asks for your location has no purpose that justifies it, which is exactly how you know the
collection is for some other, unstated purpose -- resale, usually. Purpose limitation is the tool
that catches this: name the purpose, list what it needs, and anything beyond that list is a red flag
you can see in a schema review rather than a lawsuit.

A per-purpose design also makes the collection honest about what each piece of data is *for*. The
email you took to send receipts is tagged "core." If marketing wants to send a newsletter to that
email, that is a different purpose, needing its own consent, and the gate will refuse it until the
consent exists. The data is the same bytes; the permission is not.

## A gate that can say no

Build a store of per-purpose consents and put a gate in front of every use, so that no processing
happens for a purpose the person has not agreed to. Start the store:

```console runnable
$ docker run -d --name consent redis:7-alpine
41c2d349d0eec7433d0d1a126e8daa9090016f0e281c0f675225dc6748871130
$ wait-for --timeout 30 -- docker exec consent redis-cli PING
```

Record one user's consents as a hash, one field per purpose. They agree to the core service and to
marketing; they are not asked to agree to anything they do not use:

```console runnable
$ docker exec consent redis-cli HSET consent:u1 core 1 marketing 1
2
```

The marketing purpose has derived data of its own -- a profile built only because marketing consent
exists. Tag it so the withdrawal can find and delete it:

```console runnable
$ docker exec consent redis-cli SET mktg:u1 "newsletter-segment-A"
OK
```

The gate is the whole point: before any processing for a purpose, it checks that purpose's consent,
and refuses if it is not `1`. Both purposes are allowed right now:

```console runnable
$ docker exec consent redis-cli HGET consent:u1 core
1
$ docker exec consent redis-cli HGET consent:u1 marketing
1
```

Now the person withdraws marketing consent. A withdrawal that only flips a flag is the bug; a real
one flips the flag *and* stops the downstream use by deleting the data that existed only for that
purpose:

```console runnable
$ docker exec consent redis-cli HSET consent:u1 marketing 0
0
$ docker exec consent redis-cli DEL mktg:u1
1
```

Run both uses again through the same gate. Core is still consented, so the service keeps working.
Marketing is now `0`, so the gate refuses it and there is no profile left to act on:

```console runnable
$ docker exec consent redis-cli HGET consent:u1 core
1
$ docker exec consent redis-cli HGET consent:u1 marketing
0
$ docker exec consent redis-cli EXISTS mktg:u1
0
```

That is the property the blanket design cannot express. With a single `agreed=true`, the only way to
withdraw marketing is to withdraw everything, which means losing the service -- so in practice nobody
withdraws, which is the design's actual goal. Per-purpose consent makes a partial withdrawal a normal
operation the system handles correctly.

```console runnable
$ docker rm -f consent
consent
```

## The design that does, and the one that does not

Put the two designs side by side on the same feature, a product that sends receipts and, optionally,
a newsletter:

The design that does not respect consent collects email, phone, full address, and precise location
behind one agree button, stores them all forever, and uses any of them for any purpose the business
later invents. Withdrawal is all-or-nothing, so it effectively never happens, and the location field
-- collected "to improve the service" -- sits there waiting for a secondary use.

The design that does collects email for the core receipt purpose and nothing else by default. The
newsletter is a separate, specific, freely-given opt-in; if it is not given, the email is never used
for marketing and no marketing profile is built. Each field is tagged with the purpose that justifies
it, withdrawal of one purpose leaves the others working, and a withdrawal deletes the data that
existed only for the withdrawn purpose. The second design collects less, explains more, and can
actually honour a "no."

```mermaid
sequenceDiagram
  participant U as User
  participant G as Consent gate
  participant P as Processor
  U->>G: process(marketing) while consent.marketing = 1
  G->>P: allowed
  P-->>U: newsletter sent
  U->>G: withdraw marketing, delete mktg profile
  U->>G: process(marketing) while consent.marketing = 0
  G-->>U: denied, nothing to process
  U->>G: process(core) while consent.core = 1
  G->>P: allowed
  P-->>U: receipt sent
```

Consent and minimization, done this way, stop being a compliance layer bolted on at the end and
become the schema itself: every field knows the purpose it serves, every use checks the consent for
that purpose, and a withdrawal is a first-class operation rather than a promise nobody can keep. The
next lesson shows what it costs when a system gets this wrong, by tracing a real harm back to the
decision that caused it.

```task
id: px-consent-that-can-be-withdrawn
title: "Consent that can be withdrawn"
goal: |
  A Redis container `consent` is running and reachable, holding one user `u1` who has consented to the
  `core` and `marketing` purposes, plus a marketing-derived profile at key `mktg:u1`. Build the gate,
  exercise it, then honour a withdrawal.

  1. Through a gate that allows a purpose only when `HGET consent:u1 <purpose>` returns `1`, run the
     `core` and `marketing` uses while both are still consented. Capture each as `before_core` and
     `before_marketing` with field `allowed=1` if the gate allowed it (else `allowed=0`).
  2. Withdraw marketing consent: set `marketing` to `0` and delete the marketing-derived data at
     `mktg:u1`, because a real withdrawal stops the downstream use, not just the flag.
  3. Run both uses again through the same gate. Capture them as `after_core` and `after_marketing`
     with `allowed=1`/`allowed=0` as the gate decides.

  Each gate decision is a transient result, so capture it with `cap` and let the checks assert the
  invariant over the evidence.
hints:
  - "A gate is one check: `[ \"$(docker exec consent redis-cli HGET consent:u1 marketing)\" = 1 ] && cap after_marketing allowed=1 || cap after_marketing allowed=0`."
  - "Withdraw with `docker exec consent redis-cli HSET consent:u1 marketing 0` and `docker exec consent redis-cli DEL mktg:u1`."
  - "The core purpose is never withdrawn here, so its gate should still allow after the marketing withdrawal."
  - "`docker exec consent redis-cli EXISTS mktg:u1` returns 0 once the derived data is deleted."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f consent >/dev/null 2>&1
  docker run -d --name consent redis:7-alpine >/dev/null
  wait-for --timeout 30 -- docker exec consent redis-cli PING
  docker exec consent redis-cli FLUSHALL >/dev/null
  docker exec consent redis-cli HSET consent:u1 core 1 marketing 1 >/dev/null
  docker exec consent redis-cli SET mktg:u1 "newsletter-segment-A" >/dev/null
checks:
  - name: "both purposes were allowed while both were consented"
    run: assert-evidence before_marketing --where allowed=1 >/dev/null && assert-evidence before_core --where allowed=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the withdrawn purpose is refused after withdrawal"
    run: assert-evidence after_marketing --where allowed=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the core service still works after the withdrawal"
    run: assert-evidence after_core --where allowed=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the withdrawal actually deleted the marketing-derived data"
    run: docker exec consent sh -c '[ "$(redis-cli EXISTS mktg:u1)" = 0 ]' && echo GONE
    expect: GONE
    within: 15
solution: |
  gate() { [ "$(docker exec consent redis-cli HGET consent:u1 "$1")" = 1 ] && echo 1 || echo 0; }
  [ "$(gate core)" = 1 ] && cap before_core allowed=1 || cap before_core allowed=0
  [ "$(gate marketing)" = 1 ] && cap before_marketing allowed=1 || cap before_marketing allowed=0
  docker exec consent redis-cli HSET consent:u1 marketing 0 >/dev/null
  docker exec consent redis-cli DEL mktg:u1 >/dev/null
  [ "$(gate core)" = 1 ] && cap after_core allowed=1 || cap after_core allowed=0
  [ "$(gate marketing)" = 1 ] && cap after_marketing allowed=1 || cap after_marketing allowed=0
```

```quiz
id: cm-four-properties
question: "Which property of real consent does a single agree button most clearly violate, and why does it matter for the system?"
options:
  - text: "Specificity: one button bundles every purpose into one yes, so the system cannot tell which purposes were agreed to and cannot honour a withdrawal of just one of them"
    correct: true
  - text: "Nothing: one button satisfies all four properties as long as the terms are available to read"
    correct: false
  - text: "Timeliness: the button is clicked once, but consent must be re-collected on every request"
    correct: false
  - text: "Durability: the agreed flag might be lost on a crash, which is the real risk"
    correct: false
explain: "A single button collapses every purpose into one undifferentiated yes, so it fails specificity outright -- and because the system only knows \"agreed,\" it also cannot be revocable per purpose, since there is nothing finer than the whole to take back. That is why a blanket design cannot honour \"stop marketing but keep my receipts\": the data model has no place to record that the person agreed to one purpose and not the other."
```

```quiz
id: cm-purpose-limitation
question: "A flashlight app's manifest requests location. Using purpose limitation and minimization, what does that tell you?"
options:
  - text: "The stated purpose -- turn on the torch -- needs no location, so the request is for some other, unstated purpose; purpose limitation flags it in review rather than after a breach"
    correct: true
  - text: "Nothing suspicious: location can improve any app's user experience, so collecting it is always justified"
    correct: false
  - text: "The app is fine as long as it shows a consent dialog for location before using it"
    correct: false
  - text: "Location is low-harm data, so collecting it does not raise a minimization concern"
    correct: false
explain: "Purpose limitation starts from the stated purpose and lists the fields it strictly needs. \"Turn on the torch\" needs none, so a location request is collection beyond the purpose -- the signature of an unstated secondary use, typically resale. Naming the purpose and its required fields turns this into something you catch in a schema review. A consent dialog does not fix it: consent for a field the service has no need of is not freely given, it is the price of a feature that should not require it."
```

```quiz
id: cm-revocation
question: "A user withdraws marketing consent. What makes the withdrawal real rather than cosmetic?"
options:
  - text: "The system both flips the consent flag and stops the downstream use -- deleting the data that existed only for marketing -- while leaving the core service and its data working"
    correct: true
  - text: "The system records the withdrawal in an audit log so there is proof the user asked"
    correct: false
  - text: "The system deletes the user's entire account, since consent underpins everything"
    correct: false
  - text: "The system flips the flag and schedules a review to decide later whether to stop processing"
    correct: false
explain: "The common bug is recording the withdrawal while the processing code keeps running, because the flag and the code were never wired together. A real withdrawal stops the use immediately -- the gate now refuses marketing -- and removes the derived data that existed only because that consent existed, here the marketing profile. It must not touch the core purpose: the point of per-purpose consent is that one withdrawal leaves the rest working, so the person is not forced to choose between privacy and the service."
```

```mistakes
- mistake: "Treating a single terms-of-service agreement as consent for everything the data could be used for"
  fix: "That yes is unspecific and usually not freely given, so it cannot be honoured selectively. Record consent per purpose, so the system knows which uses are permitted and can stop one without stopping the others."
- mistake: "Recording a consent withdrawal but leaving the processing code running"
  fix: "A flag the processing never reads is cosmetic. Put a gate in front of every use that reads the purpose's consent and refuses when it is absent, and on withdrawal delete the data that existed only for that purpose."
- mistake: "Collecting a field first and finding a purpose for it later"
  fix: "That inverts purpose limitation and guarantees over-collection. Name the purpose, list the fields it strictly needs, and collect only those; a field with no purpose is a liability with no justification."
- mistake: "Making withdrawal all-or-nothing so the user must quit the service to opt out of one use"
  fix: "That is coercion dressed as choice, and it is why nobody withdraws. Per-purpose consent makes a partial withdrawal a normal operation: marketing off, receipts still arriving."
```
