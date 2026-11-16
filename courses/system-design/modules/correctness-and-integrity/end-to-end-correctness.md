---
id: end-to-end-correctness
title: "End-to-end correctness"
summary: "A pipeline made of individually correct hops is not a correct pipeline. Each hop can verify the data it received, re-frame it, and hand it on with a clean conscience, and the end result can still be wrong -- because the thing that corrupted it, or duplicated it, lived in a hop that then re-certified its own output. This is the end-to-end argument of Saltzer, Reed, and Clark: a correctness function belongs at the endpoints of a communication, because only the endpoints can check the property that actually matters, and placing it at every hop is both insufficient and wasteful. You reproduce a transfer whose per-hop checksums all pass while the payload arrives corrupted, catch it with a single end-to-end checksum the client minted and the sink verified, and connect the same argument to idempotence and the operation id that makes a retry safe across every hop at once."
minutes: 30
objectives:
  - "State the end-to-end argument: a correctness property can only be guaranteed at the endpoints that care about it, not accumulated from per-hop guarantees"
  - "Show a pipeline where every hop's local integrity check passes yet the end result is corrupt, and explain why that is not a contradiction"
  - "Catch the corruption with an end-to-end checksum minted at the source and verified at the sink"
  - "Connect the argument to exactly-once effect: a client-minted operation id, carried unchanged and deduplicated at the sink, makes a retry safe across every hop"
  - "Capture the per-hop and end-to-end results as evidence and assert that the end-to-end check caught what the hops missed"
sources:
  - title: "End-to-End Arguments in System Design (Saltzer, Reed, Clark, 1984)"
    url: https://web.mit.edu/Saltzer/www/publications/endtoend/endtoend.pdf
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Future of Data Systems"
    url: https://dataintensive.net/
resources:
  - title: "The Network is Reliable (Bailis, Kingsbury, 2014)"
    url: https://queue.acm.org/detail.cfm?id=2655736
    kind: article
    note: "A catalogue of real failures where intermediate layers were trusted and the end-to-end property still broke."
---

The last lesson said integrity is the promise you never bend. This lesson is about where you have to
stand to keep it. The surprising answer, and one of the most durable ideas in all of systems design,
is that you cannot keep an integrity property by making every component along the path keep it. You
have to check it at the two ends that actually care, because only they are in a position to check the
thing that matters.

This is the **end-to-end argument**, from a 1984 paper by Saltzer, Reed, and Clark that has aged
better than almost anything else in the field. Their claim: a function that a communication must
guarantee -- reliable delivery, in-order delivery, no duplication, no corruption -- can be completely
and correctly implemented only with the knowledge and help of the application at the *endpoints*.
Providing that function as a feature of the communication system itself is, at best, an optimisation
that reduces how often the endpoints have to do work, and can never be a substitute for the endpoints
doing it.

The canonical example is a file transfer. You want the file that lands on the far disk to be the file
that left the near disk. Suppose every network link is perfectly reliable and checksummed, so no
packet is ever corrupted in flight. The file can still arrive wrong: the sending program read a bad
block off its own disk, or a memory error flipped a byte in a buffer before it hit the wire, or the
receiving program wrote the byte to the wrong place. None of those are network events, so no amount
of network reliability catches them. The *only* check that catches all of them is one that compares
the file at the source to the file at the destination -- an end-to-end check -- because the two ends
are the only places that see the file as the application means it.

## Locally correct hops, globally wrong result

The trap is subtle because it does not look like anyone was careless. Picture a write travelling
client to relay to sink, with each hop checksumming what it receives before passing it on.

```mermaid
sequenceDiagram
  participant C as Client
  participant R as Relay
  participant S as Sink
  C->>R: payload + hop checksum h1
  Note over R: verify h1 -- OK
  Note over R: re-encode payload (a bug corrupts it)
  Note over R: compute fresh hop checksum h2
  R->>S: payload' + hop checksum h2
  Note over S: verify h2 -- OK
  Note over S: every hop check passed...
  Note over S: ...but payload' != what the client sent
```

Every hop did its job. The relay verified the checksum it was handed, and it matched. The sink
verified the checksum *it* was handed, and it matched. Both hops can honestly report green. But the
relay corrupted the payload *in between* verifying the incoming checksum and computing the outgoing
one -- a re-encoding bug, a truncation, a bad transform -- and then it certified its own corrupted
output with a fresh, perfectly valid checksum. A per-hop checksum protects a hop; it cannot protect
against a hop. The corruption sailed through every local check because every local check was
computed *after* the damage, by the component that did the damage.

This is not a contrived bug. It is the shape of a real class of incidents: a proxy that re-frames
requests, a serialiser that round-trips through a lossy format, a middlebox that "helpfully" rewrites
a payload. Each is a hop that re-certifies its own output, and each defeats a defence built from
per-hop guarantees.

The fix is to add exactly one check that no hop can forge: the **client mints a digest of the real
payload and the sink verifies that digest against what it actually received.** The digest travels as
end-to-end metadata that no intermediate hop is supposed to recompute. Now the relay's corruption has
nowhere to hide: the sink hashes the bytes it holds, compares to the client's digest, and the
mismatch is undeniable even though every hop checksum was green.

```mermaid
flowchart LR
  C["Client<br/>mints E = hash(payload)"] -->|payload, E| R["Relay<br/>per-hop check OK<br/>then corrupts"]
  R -->|payload', E| S["Sink<br/>per-hop check OK<br/>hash(payload') != E"]
  S --> D{"end-to-end<br/>digest match?"}
  D -->|no| X["corruption caught"]
```

## The same argument makes a retry safe

Corruption is one half of integrity; the other is loss and duplication, and the end-to-end argument
governs that too. When a client sends a write and the acknowledgement is lost, the client must retry,
because from where it stands a lost ack and lost work look identical -- the silence of the previous
module's partial failure. The retry travels through the same hops, and now the write may be applied
twice.

No per-hop reliability saves you here either. TCP will faithfully, reliably deliver the retried
request; it has no idea it is a retry, because at the transport layer it is simply new bytes on a new
connection. The broker in the middle will dutifully deliver it again. Every hop is behaving
correctly, and the card is charged twice. The duplicate is an end-to-end property -- "this *business
operation* happened once" -- and only the endpoints can enforce it.

The mechanism is the one you built in the delivery-semantics module: the **client mints an operation
id once**, carries it unchanged through every hop, and the **sink deduplicates on it** -- if it has
already applied that id, the retry is a no-op that returns the first result. The id is to duplication
what the end-to-end checksum is to corruption: a single token, created at one end and checked at the
other, that no intermediate hop needs to understand and none can forge. "Exactly-once effect" is just
the end-to-end argument applied to counting.

Notice what both have in common. The guarantee is anchored to something the application means -- *this
file*, *this operation* -- not to something a layer can see. A layer sees bytes and packets; it cannot
see "the transfer" or "the charge," so it cannot be the place those properties are enforced. Put the
check where the meaning is, which is the ends.

```quiz
id: e2e-the-argument
question: "Every network link in your pipeline is checksummed and reliable, and every service verifies the checksum of each message it receives. Why is an end-to-end checksum still necessary?"
options:
  - text: "Per-hop checks only protect data while it is on a link; a hop can corrupt the payload in its own processing and then re-certify it with a fresh valid checksum, so only a check at the endpoints -- over the data as the application means it -- catches corruption introduced by a hop"
    correct: true
  - text: "End-to-end checksums are faster to compute than per-hop checksums, so they replace them for performance"
    correct: false
  - text: "Per-hop checksums are only for detecting network errors, and networks never have errors, so they are redundant"
    correct: false
  - text: "An end-to-end checksum is unnecessary if every hop's checksum passed; green hops guarantee a correct result"
    correct: false
explain: "A per-hop checksum certifies the bytes on that one link. It is computed by the hop, after the hop has done its own processing, so a bug in a hop -- a re-encode, a truncation, a bad transform -- corrupts the payload and then gets wrapped in a brand-new, perfectly valid checksum for the next link. Every local check passes and the end result is still wrong. Only a digest minted at the source and verified at the sink, over the payload as the application understands it, sees across all the hops at once. That is the end-to-end argument: the property belongs at the ends, because only the ends can check the thing that matters."
```

## Prove it: the corruption the hops wave through

Build the pipeline by hand so you can watch the per-hop checks pass while the end-to-end check fires.
The client writes a payload and mints a digest; the relay verifies its incoming hop checksum, then
corrupts the payload and frames a fresh hop checksum; the sink verifies that hop checksum and then
runs the end-to-end check.

```console runnable
$ mkdir -p ~/lab/integrity/e2e && cd ~/lab/integrity/e2e
$ printf 'transfer 100 to account 42\n' > payload_src.txt
$ sha256sum payload_src.txt | cut -d' ' -f1 > e2e.sha
$ cat e2e.sha
ccb719bf1ee9b4e3f5e16a76c12acf52ec95493d166fe2397f4def1a612b7f1e
```

The relay receives the payload, verifies the checksum the client sent (it matches), then a bug
rewrites the digits, and the relay computes a *new* hop checksum over its corrupted output -- exactly
what a re-framing proxy does:

```console runnable
$ cp payload_src.txt relay_in.txt
$ tr '0-9' '9' < relay_in.txt > relay_out.txt
$ sha256sum relay_out.txt | cut -d' ' -f1 > hop2.sha
$ cat relay_out.txt
transfer 999 to account 99
```

The sink receives the relay's output, verifies the hop checksum (it matches -- the relay signed its
own work), and then runs the end-to-end check against the client's original digest:

```console runnable
$ cp relay_out.txt payload_sink.txt
$ echo "hop_ok=$([ "$(sha256sum payload_sink.txt | cut -d' ' -f1)" = "$(cat hop2.sha)" ] && echo yes || echo no)"
hop_ok=yes
$ echo "e2e_ok=$([ "$(sha256sum payload_sink.txt | cut -d' ' -f1)" = "$(cat e2e.sha)" ] && echo yes || echo no)"
e2e_ok=no
```

The hop check says yes and the end-to-end check says no. That gap is the whole lesson. The task below
reproduces it and asserts, on captured evidence, that every hop reported its local check green while
the end-to-end check caught the corruption.

```task
id: e2e-catch-the-corruption
title: "Catch what the hops wave through"
goal: |
  Work in `/home/learner/lab/integrity/e2e`. You will push a payload through a two-hop pipeline
  (client to relay to sink) in which the relay has a corruption bug, and show that the per-hop
  checksums all pass while an end-to-end checksum catches the damage.

  1. As the client, write a payload to `payload_src.txt` and mint its end-to-end digest into
     `e2e.sha` (the sha256 of the payload, hash only).
  2. Hop 1 (client to relay): the relay verifies the per-hop checksum it was handed against
     `payload_src.txt`. It matches, so capture `hop_ok` with `stage=relay ok=1`.
  3. The relay corrupts the payload -- run `tr '0-9' '9'` over it into `payload_sink.txt` -- and
     computes a fresh per-hop checksum over its output.
  4. Hop 2 (relay to sink): the sink verifies that fresh per-hop checksum against `payload_sink.txt`.
     It matches, so capture `hop_ok` with `stage=sink ok=1`.
  5. The sink runs the end-to-end check: hash `payload_sink.txt` and compare to `e2e.sha`. They
     differ, so capture `e2e_mismatch` with `ok=1`.

  Capture the results with `cap` so the checks assert the invariant -- hops green, end-to-end red --
  rather than recomputing hashes themselves.
folder: /home/learner/lab/integrity/e2e
setup: |
  mkdir -p /home/learner/lab/integrity/e2e
  rm -f /home/learner/lab/integrity/e2e/*.txt /home/learner/lab/integrity/e2e/*.sha
  : > /tmp/evidence.jsonl
hints:
  - "`sha256sum f | cut -d' ' -f1` gives the hash with no filename, which is what you store and compare."
  - "A per-hop check is `[ \"$(sha256sum file | cut -d' ' -f1)\" = \"$stored\" ]` -- it passes because each hop signs the bytes it is passing on."
  - "`tr '0-9' '9' < in > out` turns `100` into `999` and `42` into `99`, so the payload and its hash definitely change."
  - "The end-to-end check compares the sink's payload hash to `e2e.sha`, the digest the client minted before the relay ever touched it."
checks:
  - name: "both hops reported their local checksum valid"
    run: assert-evidence hop_ok --where ok=1 --min 2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the end-to-end check caught the corruption the hops missed"
    run: assert-evidence e2e_mismatch --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the payload really was altered between source and sink"
    run: cd /home/learner/lab/integrity/e2e && cmp -s payload_src.txt payload_sink.txt && echo SAME || echo CHANGED
    expect: CHANGED
solution: |
  cd /home/learner/lab/integrity/e2e
  # client mints the payload and the end-to-end digest
  printf 'transfer 100 to account 42\n' > payload_src.txt
  sha256sum payload_src.txt | cut -d' ' -f1 > e2e.sha
  # hop 1: relay verifies the per-hop checksum it was handed
  cp payload_src.txt relay_in.txt
  hop1=$(sha256sum payload_src.txt | cut -d' ' -f1)
  [ "$(sha256sum relay_in.txt | cut -d' ' -f1)" = "$hop1" ] && cap hop_ok stage=relay ok=1 || cap hop_ok stage=relay ok=0
  # relay bug corrupts the payload, then frames a fresh per-hop checksum
  tr '0-9' '9' < relay_in.txt > payload_sink.txt
  hop2=$(sha256sum payload_sink.txt | cut -d' ' -f1)
  # hop 2: sink verifies that per-hop checksum -- it matches, the relay signed its own output
  [ "$(sha256sum payload_sink.txt | cut -d' ' -f1)" = "$hop2" ] && cap hop_ok stage=sink ok=1 || cap hop_ok stage=sink ok=0
  # the end-to-end check: compare against the client's digest
  [ "$(sha256sum payload_sink.txt | cut -d' ' -f1)" != "$(cat e2e.sha)" ] && cap e2e_mismatch ok=1 || cap e2e_mismatch ok=0
```

Clean up:

```console runnable
$ cd ~/lab/integrity/e2e && rm -f *.txt *.sha
```

The end-to-end argument is a placement rule, and placement is the decision people get wrong. It is
tempting to make every service in a chain "robust" -- validate here, checksum there, retry at this
layer -- and to feel safer for it. The argument says that safety is partly an illusion: the property
that matters, *this data is the data the client meant* and *this operation happened once*, can only
be enforced where the meaning lives, at the ends. Per-hop defences are fine as optimisations that
make the ends do less work, but the correctness argument has to close at the endpoints or it does not
close at all. The next lesson takes the end-to-end check and makes it a permanent fixture, a running
audit that keeps proving integrity long after the data has come to rest.

```quiz
id: e2e-retry-id
question: "A client's write succeeds at the sink but the acknowledgement is lost, so the client retries. TCP, the load balancer, and the broker all deliver the retry correctly. Why is the effect still applied twice unless something is added, and what is that something?"
options:
  - text: "Each hop sees only bytes, not 'the operation,' so none can tell the retry from a new request; only a client-minted operation id carried unchanged and deduplicated at the sink makes the second arrival a no-op"
    correct: true
  - text: "TCP should have detected the duplicate; configuring its retransmission window correctly prevents the double effect"
    correct: false
  - text: "The broker must be set to at-most-once delivery, which guarantees no operation is ever applied twice"
    correct: false
  - text: "The load balancer should pin the retry to the same server, which automatically deduplicates it"
    correct: false
explain: "Duplication is an end-to-end property: it is about whether a business operation happened once, which no transport or middlebox can see -- to them the retry is simply fresh bytes to deliver faithfully, which they do. So every hop behaves correctly and the card is charged twice. The only cure is the end-to-end token: the client mints an operation id once, it rides unchanged through every hop, and the sink remembers which ids it has applied and collapses a repeat to the stored result. At-most-once delivery would risk losing the write entirely, and transport tuning cannot help because the duplication is above the transport. It is the same argument as the checksum, applied to counting instead of corruption."
```
