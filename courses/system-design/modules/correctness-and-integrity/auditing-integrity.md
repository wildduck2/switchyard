---
id: auditing-integrity
title: "Auditing integrity"
summary: "An integrity guarantee you never check is a hope, not a guarantee. Storage rots, replication has bugs, a bad deploy writes garbage, and none of it announces itself -- the data simply becomes wrong while every service stays green. The defence is to stop trusting and start verifying: give every record a checksum, roll the record checksums up into one root digest, and run an auditor that recomputes and compares on a schedule. A single flipped byte anywhere changes exactly one record's checksum and, through it, the root, so the audit both detects the corruption and points at the record that carries it. You build that auditor over a small dataset, watch it pass clean, plant a silent one-byte corruption, and prove the audit fires and names the bad record -- the self-auditing, trust-but-verify design behind everything from filesystem scrubs to certificate transparency."
minutes: 30
objectives:
  - "Explain why integrity must be audited continuously rather than assumed, and what silent corruption looks like"
  - "Give each record a checksum and roll them into a single root digest, so one changed byte is visible at the top"
  - "Build an auditor that recomputes checksums, compares to the stored manifest and root, and names any mismatch"
  - "Plant a silent corruption and prove the audit detects it and identifies the corrupted record"
  - "Capture the clean and detecting audit runs as evidence and assert the audit fires on the planted error"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Future of Data Systems"
    url: https://dataintensive.net/
  - title: "Certificate Transparency (RFC 6962)"
    url: https://www.rfc-editor.org/rfc/rfc6962
resources:
  - title: "ZFS end-to-end data integrity (Bonwick, 2005)"
    url: https://blogs.oracle.com/solaris/post/zfs-end-to-end-data-integrity
    kind: article
    note: "A filesystem that checksums every block and scrubs continuously, catching silent disk corruption the hardware never reported."
---

Every lesson so far has argued *for* integrity: it is the promise you never bend, and the endpoints
are where you enforce it. This lesson is about the uncomfortable follow-up. You decided integrity
matters, you placed your checks at the ends, you shipped. Months pass. How do you know it is still
true? Code that was correct can meet data that has quietly gone wrong underneath it, and nothing in
the request path will tell you.

DDIA's framing is **trust, but verify**. Every layer you depend on -- the disk, the filesystem, the
replication protocol, your own last deploy -- is a thing you are trusting to preserve integrity, and
every one of them has a failure mode where it corrupts data without raising an error. Disks return
bits they never stored (bit rot, misdirected writes) and report success. A replication bug drops or
reorders an update. A migration with an off-by-one writes the wrong value into a million rows. None
of these throw. The data is simply wrong now, and because it is wrong *at rest*, no amount of
end-to-end checking on new writes will ever look at it again. The only thing that catches it is a
check that goes back and *re-examines data that was already accepted* -- an audit.

The shift in stance is the whole point. An unaudited system assumes its stored data is correct
because it was correct when written and nothing is supposed to have changed it. "Nothing is supposed
to" is precisely the assumption that silent corruption violates. A self-auditing system assumes
nothing and checks: it treats its own storage as an untrusted dependency and continuously proves,
rather than presumes, that the bytes it holds are the bytes it accepted.

## Checksums, and a root that sees them all

The unit of the audit is a **checksum** per record: a hash of the record's bytes, computed when the
record is written and stored alongside it. To audit a record you rehash its current bytes and compare
to the stored checksum. A match means the bytes are unchanged since you recorded the hash; a mismatch
means something altered them without going through you, which is the definition of silent corruption.

One hash per record catches corruption in that record, but checking a billion records means a billion
comparisons, and it gives you no single value that says "the whole dataset is intact." So you roll
the record checksums up into one **root digest**: a hash over all the record hashes. Change one byte
in one record and its checksum changes; because the root is computed from every checksum, the root
changes too. The root is a one-line summary of the integrity of the entire dataset -- if it matches,
nothing changed; if it does not, something did, and you descend into the record checksums to find
which.

```mermaid
flowchart TB
  R1["record r1"] --> H1["hash h1"]
  R2["record r2"] --> H2["hash h2"]
  R3["record r3"] --> H3["hash h3"]
  R4["record r4"] --> H4["hash h4"]
  H1 --> ROOT["root digest = hash(h1..h4)"]
  H2 --> ROOT
  H3 --> ROOT
  H4 --> ROOT
  ROOT --> Q{"recomputed root ==<br/>stored root?"}
  Q -->|yes| OK["dataset intact"]
  Q -->|no| BAD["something changed -- find the record<br/>whose hash no longer matches"]
```

This is a one-level **Merkle tree**, and the general version -- a tree of hashes of hashes -- is the
load-bearing idea in a startling range of systems. Git names every commit by a hash that folds in the
hashes of its tree and parents, so a tampered history fails to reproduce the commit id. Dynamo-style
stores use Merkle trees to find exactly which keys differ between two replicas without shipping all
the data. Certificate Transparency publishes an append-only Merkle log of issued certificates so that
a misissued one cannot be hidden -- auditors recompute the root and catch any inconsistency. The
mechanism is always the same: a hash that depends on everything below it, so a change anywhere is
visible at the top, and cheap to localise below.

## The audit has to run, not just exist

A checksum sitting in a column does nothing. The audit is the *act* of recomputing and comparing, and
it has to happen on a schedule, against data at rest, forever. ZFS calls it a scrub: the filesystem
walks every block it stores, recomputes the checksum, and repairs or reports any block whose stored
checksum no longer matches -- catching corruption the drive itself never noticed. The cadence is the
design choice. Scrub too rarely and corruption sits undetected long enough to be replicated into
every backup, so that by the time you notice, every copy is wrong and there is nothing clean to
restore from. Scrub often enough and you catch the bad block while a good copy still exists.

The failure mode the audit defends against is the worst kind: the one where *more* copies make you
*less* safe. Without an audit, a corruption propagates -- replicated to followers, rolled into
snapshots, carried into backups -- and each copy looks healthy because each copy's own
"it-was-fine-when-written" assumption holds. The audit is the only thing that re-opens the question.

## Build it, break it, catch it

Stand up a small dataset, give each record a checksum, compute a root, and write the auditor. Then
plant a one-byte corruption that does *not* update the checksum -- exactly what bit rot or a bad write
does -- and prove the audit catches it and names the record.

Create five records and a manifest of their checksums, then a root over the manifest:

```console runnable
$ mkdir -p ~/lab/integrity/audit/data && cd ~/lab/integrity/audit
$ for i in 1 2 3 4 5; do printf 'record %s payload\n' "$i" > data/r$i; done
$ ( cd data && sha256sum r1 r2 r3 r4 r5 ) > manifest.sha
$ sha256sum manifest.sha | cut -d' ' -f1 > root.sha
$ cat root.sha
05580ae36b15b8778f52f6ae6fd78258cfa30c2b15f6a0d2f5b315c01fa99b83
```

A clean audit recomputes the manifest from the current files and compares it to the stored one. With
nothing corrupted, they are identical:

```console runnable
$ ( cd data && sha256sum r1 r2 r3 r4 r5 ) > fresh.manifest
$ diff -q manifest.sha fresh.manifest && echo CLEAN
CLEAN
```

Now plant the corruption: rewrite one record's bytes and leave the stored manifest untouched, the way
a silent fault would:

```console runnable
$ printf 'record 3 TAMPERED\n' > data/r3
$ ( cd data && sha256sum r1 r2 r3 r4 r5 ) > fresh.manifest
$ diff manifest.sha fresh.manifest
3c3
< 3d800ab1d057ba45f7ca207cdaf5ed9c206ce9f82047dd2b61a5f9cda9c68195  r3
---
> 051398d97cdfdf841d8434bab59bb48c2a7262f1b5f94bd337333bb79b462ab4  r3
```

The one line that differs is `r3`, and the recomputed root no longer matches the stored one -- a
single changed byte visible both at the record and at the top:

```console runnable
$ echo "root_changed=$([ "$(sha256sum fresh.manifest | cut -d' ' -f1)" != "$(cat root.sha)" ] && echo yes || echo no)"
root_changed=yes
```

The task makes the auditor record its verdicts as evidence: a clean pass before the corruption, then
a detection that names the bad record after.

```task
id: ai-plant-and-catch
title: "Audit catches a planted corruption"
goal: |
  Work in `/home/learner/lab/integrity/audit`. The setup has written five records under `data/`
  (`r1`..`r5`), a `manifest.sha` of their sha256 checksums, and a `root.sha` holding the root digest
  (the sha256 of the manifest). You will run the auditor twice: once clean, once after planting a
  silent corruption.

  1. Clean audit: recompute the manifest from the current files in `data/` into `fresh.manifest` and
     compare it to the stored `manifest.sha`. If they are identical, capture `audit_clean` with
     `ok=1`.
  2. Plant a silent corruption: overwrite `data/r3` with different bytes, and do NOT touch
     `manifest.sha` or `root.sha` -- the stored checksums still describe the old bytes.
  3. Re-audit: recompute `fresh.manifest` again and find the record whose line differs from the
     stored manifest. Capture `audit_detected` with `record=<that record> ok=1`.

  Capture the verdicts with `cap` so the checks assert that the audit passed clean and then fired on
  the planted error, naming the record.
folder: /home/learner/lab/integrity/audit
setup: |
  mkdir -p /home/learner/lab/integrity/audit/data
  rm -f /home/learner/lab/integrity/audit/data/* /home/learner/lab/integrity/audit/*.sha /home/learner/lab/integrity/audit/*.manifest
  : > /tmp/evidence.jsonl
  for i in 1 2 3 4 5; do printf 'record %s payload\n' "$i" > /home/learner/lab/integrity/audit/data/r$i; done
  ( cd /home/learner/lab/integrity/audit/data && sha256sum r1 r2 r3 r4 r5 ) > /home/learner/lab/integrity/audit/manifest.sha
  sha256sum /home/learner/lab/integrity/audit/manifest.sha | cut -d' ' -f1 > /home/learner/lab/integrity/audit/root.sha
hints:
  - "Recompute the manifest from the same directory and in the same file order the setup used: `( cd data && sha256sum r1 r2 r3 r4 r5 ) > fresh.manifest`."
  - "A clean audit is just `diff -q manifest.sha fresh.manifest` returning success."
  - "After corrupting r3, the changed line in `diff manifest.sha fresh.manifest` starts with `>` and its filename is the third field: `diff manifest.sha fresh.manifest | awk '/^>/{print $3}' | head -1`."
  - "`cap audit_detected record=$bad ok=1` records both the verdict and which record carried the corruption."
checks:
  - name: "the audit passed clean before any corruption"
    run: assert-evidence audit_clean --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the audit fired on the planted corruption"
    run: assert-evidence audit_detected --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the audit named the corrupted record r3"
    run: assert-evidence audit_detected --where record=r3 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "a single flipped byte changed the root digest too"
    run: cd /home/learner/lab/integrity/audit && [ "$(sha256sum fresh.manifest | cut -d' ' -f1)" != "$(cat root.sha)" ] && echo DIFFERS || echo SAME
    expect: DIFFERS
solution: |
  cd /home/learner/lab/integrity/audit
  # clean audit
  ( cd data && sha256sum r1 r2 r3 r4 r5 ) > fresh.manifest
  diff -q manifest.sha fresh.manifest >/dev/null && cap audit_clean ok=1 || cap audit_clean ok=0
  # plant a silent corruption, leaving the stored checksums describing the old bytes
  printf 'record 3 TAMPERED\n' > data/r3
  # re-audit: recompute and find the record whose checksum no longer matches
  ( cd data && sha256sum r1 r2 r3 r4 r5 ) > fresh.manifest
  bad=$(diff manifest.sha fresh.manifest | awk '/^>/{print $3}' | head -1)
  [ -n "$bad" ] && cap audit_detected record=$bad ok=1 || cap audit_detected ok=0
```

Clean up:

```console runnable
$ cd ~/lab/integrity/audit && rm -rf data *.sha *.manifest
```

The move this module has been building toward is a change of stance. Correctness is not a property
you establish once at write time and then rely on; it is a claim you keep re-proving against data you
have decided to stop trusting. Integrity over timeliness told you which promise to keep; the
end-to-end argument told you where to stand to keep it; auditing tells you that keeping it is a verb.
The strongest data systems are the ones that treat their own storage as a suspect and run the
audit anyway -- because the corruption that never announces itself is the only kind that matters, and
an integrity guarantee you never check is just a hope with good intentions.

```quiz
id: ai-silent-corruption
question: "Why can't an end-to-end check on incoming writes catch data that has silently corrupted at rest, and what does?"
options:
  - text: "An end-to-end write check only sees data as it enters; corruption at rest happens to data already accepted and never re-examined, so only an audit that goes back and recomputes checksums over stored data catches it"
    correct: true
  - text: "End-to-end checks do catch it, as long as the checksum algorithm is strong enough"
    correct: false
  - text: "Nothing can catch silent corruption; it is undetectable by definition"
    correct: false
  - text: "Only the disk firmware can catch it, so it is not an application concern"
    correct: false
explain: "A write-path check validates data as it arrives and then never looks at it again. Silent corruption -- bit rot, a misdirected write, a replication bug, a bad migration -- happens to data that was already accepted, after the write path is done with it, and it raises no error, so nothing in the request path revisits it. The only mechanism that re-opens the question is an audit: a scheduled pass that recomputes each record's checksum over its current bytes and compares to the stored one. A mismatch is silent corruption made loud. That is exactly what a ZFS scrub does for disk blocks and what a certificate-transparency auditor does for a log."
```

```quiz
id: ai-root-digest
question: "You store a checksum per record and also a single root digest computed over all the record checksums. What does the root buy you that the per-record checksums alone do not?"
options:
  - text: "A one-value answer to 'is the whole dataset intact?' -- any single changed byte changes one record's checksum and therefore the root, so one comparison detects corruption anywhere, and you descend into the record checksums only to localise it"
    correct: true
  - text: "It lets you skip storing the per-record checksums, since the root contains all their information"
    correct: false
  - text: "It makes corruption impossible, because the root is cryptographically signed"
    correct: false
  - text: "It speeds up writes, because only the root needs updating when a record changes"
    correct: false
explain: "The root is a summary that depends on every record checksum, so a change anywhere below propagates up to it. That gives you a cheap, constant-size integrity check for the entire dataset -- compare one value, and if it matches, nothing changed. When it does not match, the per-record checksums are still there to tell you which record carries the corruption, so you get both the global yes/no and the local pointer. This is the one-level case of a Merkle tree; the full tree makes both the detection and the localisation logarithmic, which is why Git, Dynamo-style anti-entropy, and certificate transparency all use it."
```
