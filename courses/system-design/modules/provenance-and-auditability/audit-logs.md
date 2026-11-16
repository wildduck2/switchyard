---
id: audit-logs
title: "Audit logs"
summary: "An audit log records who did what to the data and when. But a log stored in a table you can edit is only as honest as everyone who has write access to that table, which is the wrong trust model for the one record whose whole job is to catch misbehaviour. A tamper-evident log fixes this by chaining each entry to the one before it with a hash, so that altering any past entry breaks every hash after it and the change becomes detectable even by someone who could not have prevented it. This lesson builds a hash-chained audit log in Postgres, verifies the chain, then plants an unauthorized change in a past entry and watches the verifier point straight at it. It is careful about the difference between tamper-evident and tamper-proof."
minutes: 34
objectives:
  - "Explain why an editable audit table has the wrong trust model, and what 'tamper-evident' adds"
  - "Build a hash chain where each entry's hash covers its contents and the previous entry's hash"
  - "Verify a chain by recomputing it and locating the first entry that does not match"
  - "Plant an unauthorized change in a past entry and show the verifier detect and locate it"
  - "Distinguish tamper-evident (a change is detectable) from tamper-proof (a change is prevented), and name what each needs"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Aiming for Correctness, Designing for Auditability"
    url: https://dataintensive.net/
resources:
  - title: "RFC 6962: Certificate Transparency"
    url: https://www.rfc-editor.org/rfc/rfc6962
    kind: spec
    note: "A production tamper-evident log: Merkle-chained entries whose root is published so changes to the past are detectable."
  - title: "PostgreSQL pgcrypto"
    url: https://www.postgresql.org/docs/17/pgcrypto.html
    kind: reference
    note: "digest() and encode() provide the SHA-256 used to chain the log."
---

An audit log is the record of consequential actions: who changed this permission, who approved that
refund, who read this patient's file, and exactly when. It exists for the moment something goes wrong,
when you need to reconstruct what happened and hold the right party to it. That purpose sets an unusual
requirement. Most data only has to be correct; an audit log also has to be *believable after the fact*,
including to people who were not watching when it was written and who may suspect the people who were.

Here is the problem with the obvious implementation. You make an `audit_log` table and insert a row on
every sensitive action. But that table lives in the same database as everything else, and whoever has
the access to perform a sensitive action -- or an attacker who stole their credentials, or a DBA with
superuser -- can also run `UPDATE audit_log SET actor = 'someone else'` or `DELETE` the row that
incriminates them. A log that the guilty party can quietly edit is not evidence; it is a suggestion. The
trust model is backwards: the record meant to catch misbehaviour is editable by exactly the people it is
supposed to catch.

## Tamper-evident, not tamper-proof

You cannot, in a normal database, make a row physically impossible to change -- the storage engine will
always let a superuser write bytes. So you aim for something weaker and achievable: make any change
*detectable*. That is the difference between two words worth keeping straight.

- **Tamper-proof** means a change is *prevented*. That needs append-only storage the application cannot
  override: a WORM device, an external managed ledger, a log you can only append to and never rewrite.
- **Tamper-evident** means a change is *detected*. The data can be altered, but not without leaving a
  mark that anyone re-checking the log will see.

A hash chain buys you tamper-evidence cheaply and inside an ordinary table. The idea: each entry carries
a hash computed over its own contents *and the hash of the entry before it*. The entries are therefore
linked like a chain, and the last hash is a fingerprint of the entire history up to that point. Change
any single entry and its hash no longer matches, and because the next entry's hash was computed from the
old one, every hash downstream is wrong too. One edit in the middle lights up the whole tail.

```mermaid
flowchart LR
  G["genesis<br/>prev = 000...0"] --> E1["entry 1<br/>h1 = H(prev, data1)"]
  E1 --> E2["entry 2<br/>h2 = H(h1, data2)"]
  E2 --> E3["entry 3<br/>h3 = H(h2, data3)"]
  E3 --> T["h3 fingerprints<br/>the whole history"]
  X["edit data2"] -. "h2 no longer matches,<br/>and h3 was built on h2" .-> E2
```

## Building the chain

Start Postgres and enable `pgcrypto`, which gives you `digest()` for SHA-256. The log table stores each
entry's fields, the previous entry's hash, and its own hash.

```console runnable
$ docker network create audit
5908d18a99fb965dc0255887bc3b1a47f65bd0d1e42a690440ed3fbb41af7717
$ docker run -d --name pg --network audit \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17
Unable to find image 'postgres:17' locally
17: Pulling from library/postgres
f3589750d3da: Pull complete
7d3d509c877d: Pull complete
76182fde0167: Pull complete
18bfe721dfa8: Pull complete
28685a9ce95a: Pull complete
107417ba71ff: Pull complete
d87aa76f256b: Pull complete
5ce7df00a012: Pull complete
4278c2b2d0d5: Pull complete
248ea5e73d9c: Pull complete
f5562868080d: Pull complete
00bb77f358e8: Pull complete
c3bc1a027dcf: Pull complete
2a0b4382f3fc: Download complete
d3004ddf13ce: Download complete
Digest: sha256:846a7ddaa67a4b354ae1d21087b683901aa6113a4ed626d3787cfbf6c85e3e07
Status: Downloaded newer image for postgres:17
a11747f96bef426c931351255344102db6c9e41d6ca75d23f35496ed09f0122f
$ wait-for --timeout 60 -- docker exec pg pg_isready -U postgres -q
```

```console runnable
$ docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL'
CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE TABLE audit_log (
  seq        bigint PRIMARY KEY,
  actor      text NOT NULL,
  action     text NOT NULL,
  payload    text NOT NULL,
  prev_hash  text NOT NULL,
  entry_hash text NOT NULL
);
SQL
CREATE EXTENSION
CREATE TABLE
```

The append function does the chaining. It reads the current tail, takes that entry's `entry_hash` as the
new `prev_hash` (or 64 zeros for the first, the genesis), and computes this entry's hash over the
previous hash concatenated with all of the entry's own fields.

```console runnable
$ docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL'
CREATE FUNCTION audit_append(p_actor text, p_action text, p_payload text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE
  s    bigint;
  prev text;
BEGIN
  SELECT coalesce(max(seq), 0) + 1 INTO s FROM audit_log;
  SELECT coalesce((SELECT entry_hash FROM audit_log WHERE seq = s - 1), repeat('0', 64))
    INTO prev;
  INSERT INTO audit_log(seq, actor, action, payload, prev_hash, entry_hash)
  VALUES (s, p_actor, p_action, p_payload, prev,
          encode(digest(prev || s::text || p_actor || p_action || p_payload, 'sha256'), 'hex'));
END;
$$;
SQL
CREATE FUNCTION
```

The verifier walks the entries in order, keeping a running `prev` that starts at the genesis value. For
each entry it recomputes the hash the same way the append did and compares it to what is stored. The
first mismatch is the earliest tampered entry; it returns that `seq`, or `0` if the whole chain is
intact.

```console runnable
$ docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL'
CREATE FUNCTION audit_verify()
RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
  r        record;
  prev     text := repeat('0', 64);
  expected text;
BEGIN
  FOR r IN SELECT * FROM audit_log ORDER BY seq LOOP
    expected := encode(digest(prev || r.seq::text || r.actor || r.action || r.payload, 'sha256'), 'hex');
    IF expected <> r.entry_hash THEN
      RETURN r.seq;
    END IF;
    prev := r.entry_hash;
  END LOOP;
  RETURN 0;
END;
$$;
SQL
CREATE FUNCTION
```

Append a few honest entries -- a session of real actions -- and verify. An intact chain returns `0`.

```console runnable
$ docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL'
SELECT audit_append('alice', 'grant_role',  'bob -> editor');
SELECT audit_append('alice', 'approve',     'refund #4411 $20');
SELECT audit_append('carol', 'read_record', 'patient 9087');
SELECT audit_append('alice', 'revoke_role', 'dan -> none');
SQL
 audit_append
--------------

(1 row)

 audit_append
--------------

(1 row)

 audit_append
--------------

(1 row)

 audit_append
--------------

(1 row)
$ docker exec pg psql -U postgres -tAc "SELECT audit_verify()"
0
```

## Catching the unauthorized change

Now be the attacker. Suppose entry 2 recorded that `alice` approved a $20 refund, and `alice` -- or
someone who stole her access -- wants the record to say $2000 instead, and does the natural thing: a
direct `UPDATE` on the past row.

```console runnable
$ docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL'
UPDATE audit_log SET payload = 'refund #4411 $2000' WHERE seq = 2;
SQL
UPDATE 1
```

The row changed; the database let it. But the hash stored on entry 2 was computed from the *old*
payload, so it no longer matches the contents. The verifier recomputes and points straight at entry 2:

```console runnable
$ docker exec pg psql -U postgres -tAc "SELECT audit_verify()"
2
```

It returns `2` -- the first entry whose stored hash does not match its contents. The edit was permitted
but not concealed. And notice the leverage: even if the attacker had thought to also recompute entry 2's
own `entry_hash` to match the new payload, entry 3's hash was built on the *old* hash of entry 2, so the
chain would break at 3 instead. To hide the change completely they would have to recompute entry 2 and
every entry after it, rewriting the entire tail of the log.

## Why the chain is evidence and not a lock

That last point is exactly where tamper-evidence stops. A sufficiently privileged attacker *can* rewrite
the whole tail: recompute entry 2's hash, then 3's, then 4's, and present a perfectly consistent chain
that tells a different story. A self-contained hash chain detects edits by someone who does not rewrite
everything after them, which covers the careless admin, the targeted single-row edit, and the attacker
who does not realise the rows are linked -- but it does not stop a determined insider with full write
access and knowledge of the scheme.

The fix for that is the thing real tamper-evident logs add: **anchor the head out of reach.** Periodically
publish the latest `entry_hash` somewhere the attacker cannot also edit -- a different system with
separate credentials, a printed record, a third-party timestamping service, or, as Certificate
Transparency does at scale, a widely witnessed Merkle root. Once the head at time T is anchored
externally, no rewrite of the history before T can match that anchor, because reproducing the published
hash would require inputs that hash to it, which SHA-256 does not let you forge. The chain makes the log
internally consistent; the external anchor is what turns "internally consistent" into "could not have
been changed since the anchor." The lab below proves the detection half, which is the half you build
inside the database.

```task
id: audit-catch-the-edit
title: "Catch an unauthorized change in the log"
goal: |
  The setup has started Postgres `pg`, enabled pgcrypto, created the `audit_log` table and the
  `audit_append(actor, action, payload)` and `audit_verify()` functions, and appended four honest
  entries. `audit_verify()` returns the seq of the first tampered entry, or 0 if the chain is intact.

  1. First confirm the chain is intact: `audit_verify()` returns 0.
  2. Then play the attacker. Directly `UPDATE` the `payload` of the entry at `seq = 2` to any different
     value (do not touch its hash), simulating someone editing a past record in place.
  3. Capture the verifier's answer after the tamper as the event `verify` with field `broken` set to the
     seq it returns.

  The verifier's result is a fact about the chain's state, so capture it with `cap` and assert the
  invariant over the record: the unauthorized change was detected, and it was located at seq 2.
hints:
  - "Confirm first with: docker exec pg psql -U postgres -tAc \"SELECT audit_verify()\" and expect 0."
  - "Tamper with: docker exec pg psql -U postgres -c \"UPDATE audit_log SET payload='refund #4411 \\$9999' WHERE seq=2\" -- any changed payload works, as long as you do not also fix entry_hash."
  - "Capture the detection: b=$(docker exec pg psql -U postgres -tAc \"SELECT audit_verify()\"); cap verify broken=$b -- then assert-evidence verify --where broken=2."
  - "The break appears at the edited entry because its stored hash was computed over the old payload."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pg >/dev/null 2>&1 || true
  docker network rm audit >/dev/null 2>&1 || true
  docker network create audit >/dev/null
  docker run -d --name pg --network audit -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17 >/dev/null
  wait-for --timeout 60 -- docker exec pg pg_isready -U postgres -q
  docker exec -i pg psql -U postgres -q -v ON_ERROR_STOP=1 <<'SQL'
  CREATE EXTENSION IF NOT EXISTS pgcrypto;
  CREATE TABLE audit_log (seq bigint PRIMARY KEY, actor text NOT NULL, action text NOT NULL, payload text NOT NULL, prev_hash text NOT NULL, entry_hash text NOT NULL);
  CREATE FUNCTION audit_append(p_actor text, p_action text, p_payload text) RETURNS void LANGUAGE plpgsql AS $$
  DECLARE s bigint; prev text;
  BEGIN
    SELECT coalesce(max(seq),0)+1 INTO s FROM audit_log;
    SELECT coalesce((SELECT entry_hash FROM audit_log WHERE seq=s-1), repeat('0',64)) INTO prev;
    INSERT INTO audit_log(seq, actor, action, payload, prev_hash, entry_hash)
    VALUES (s, p_actor, p_action, p_payload, prev, encode(digest(prev || s::text || p_actor || p_action || p_payload, 'sha256'), 'hex'));
  END; $$;
  CREATE FUNCTION audit_verify() RETURNS bigint LANGUAGE plpgsql AS $$
  DECLARE r record; prev text := repeat('0',64); expected text;
  BEGIN
    FOR r IN SELECT * FROM audit_log ORDER BY seq LOOP
      expected := encode(digest(prev || r.seq::text || r.actor || r.action || r.payload, 'sha256'), 'hex');
      IF expected <> r.entry_hash THEN RETURN r.seq; END IF;
      prev := r.entry_hash;
    END LOOP;
    RETURN 0;
  END; $$;
  SELECT audit_append('alice','grant_role','bob -> editor');
  SELECT audit_append('alice','approve','refund #4411 $20');
  SELECT audit_append('carol','read_record','patient 9087');
  SELECT audit_append('alice','revoke_role','dan -> none');
  SQL
checks:
  - name: "the tamper was detected and captured"
    run: assert-evidence verify >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the verifier located the break at seq 2"
    run: assert-evidence verify --where broken=2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the live chain is broken exactly at seq 2 (independent of the evidence)"
    run: docker exec pg psql -U postgres -tAc "SELECT audit_verify() = 2"
    expect: "t"
    within: 15
solution: |
  docker exec pg psql -U postgres -tAc "SELECT audit_verify()"
  docker exec pg psql -U postgres -c "UPDATE audit_log SET payload='refund #4411 \$9999' WHERE seq=2"
  b=$(docker exec pg psql -U postgres -tAc "SELECT audit_verify()")
  cap verify broken=$b
```

```console runnable
$ docker rm -f pg
pg
$ docker network rm audit
audit
```

The audit log is the record you keep for the moment you need to prove what happened, and that moment is
exactly when its own integrity is in doubt. A plain table trusts everyone who can write to it; a
hash-chained table trusts no single entry, because each one's hash is a witness to the one before. Inside
the database that buys you tamper-evidence: edits are permitted but not concealed. Anchoring the head
somewhere out of the attacker's reach is what pushes it toward tamper-proof. The next lesson uses the
same immutable-facts-plus-pinned-logic idea for a different question -- not *was this record changed* but
*can we get the same decision again* -- by replaying inputs through a fixed rule.

```quiz
id: audit-trust-model
question: "What is wrong with recording sensitive actions in an ordinary, editable audit_log table?"
options:
  - text: "The people the log is meant to hold accountable are often the same people who can edit or delete its rows, so the record can be quietly rewritten by exactly those it is supposed to catch"
    correct: true
  - text: "Tables are too slow to keep up with the rate of sensitive actions"
    correct: false
  - text: "SQL cannot represent who performed an action, only what changed"
    correct: false
  - text: "Audit data is too large to fit alongside application data"
    correct: false
explain: "The purpose of an audit log is to be believable after the fact, including against the people who were present when it was written. An ordinary table is writable by whoever has access to perform the sensitive actions, plus DBAs and anyone with stolen credentials, so the incriminating row can be edited or deleted by the very party under suspicion. The problem is the trust model, not performance, expressiveness or size: the record that exists to catch misbehaviour must not be freely editable by those it watches."
```

```quiz
id: audit-chain-detect
question: "In a hash chain where each entry's hash covers its contents and the previous entry's hash, what happens when someone edits one past entry's payload in place?"
options:
  - text: "That entry's stored hash no longer matches its contents, and because every later entry's hash was built on the old one, the break is detectable when the chain is re-verified"
    correct: true
  - text: "The edit is silently accepted and leaves no trace anywhere"
    correct: false
  - text: "The database refuses the UPDATE because the row is immutable"
    correct: false
  - text: "Only the edited entry is affected; later entries are independent and still verify"
    correct: false
explain: "Recomputing the hash over the edited contents no longer yields the value stored on that entry, so verification flags it. And because the next entry's hash was computed from the pre-edit hash, the linkage means the discrepancy also propagates forward unless the attacker rewrites the entire tail. The database does permit the UPDATE -- this is tamper-evident, not tamper-proof -- but it cannot hide it. The later entries are precisely not independent; that dependency is what makes one edit light up the chain."
```

```quiz
id: audit-evident-vs-proof
question: "A self-contained hash-chained log is tamper-evident. What does it take to move toward tamper-proof against a privileged insider who knows the scheme?"
options:
  - text: "Anchor the head -- publish the latest entry hash somewhere the attacker cannot also edit -- so a rewrite of the earlier history can no longer match the externally held fingerprint"
    correct: true
  - text: "Use a longer hash function, which makes editing any row computationally impossible"
    correct: false
  - text: "Store the log in a second table in the same database with the same credentials"
    correct: false
  - text: "Encrypt the payloads so their contents cannot be read"
    correct: false
explain: "A hash chain inside one database detects edits by anyone who does not rewrite everything after the edit, but a privileged insider can recompute the whole tail and present a consistent-but-false chain. The missing ingredient is an external witness: periodically publish the head hash to a system with separate control -- another service, a printed record, a timestamping authority, a widely witnessed Merkle root. Once the head at time T is anchored out of reach, no rewrite of history before T can reproduce that fingerprint, because SHA-256 makes finding matching inputs infeasible. A bigger hash does not prevent edits, a same-credentials copy shares the weakness, and encryption hides contents without protecting integrity."
```

```mistakes
- mistake: "Treating an ordinary audit_log table as trustworthy evidence"
  fix: "Anyone who can write the table can rewrite the record, including the party under suspicion and any DBA. Chain the entries with hashes so a change is at least detectable, and recognise that the plain table proves nothing once its integrity is questioned."
- mistake: "Chaining only each entry's own contents and omitting the previous entry's hash"
  fix: "Without the link to the prior hash, each entry verifies in isolation and an attacker can edit one row and recompute just that row's hash undetected. Include the previous entry's hash in every entry's hash so a single edit breaks every entry after it, which is what forces a full-tail rewrite to conceal anything."
- mistake: "Calling a self-contained hash chain tamper-proof"
  fix: "It is tamper-evident, not tamper-proof: a privileged insider can rewrite the entire tail and present a consistent chain. Publish the head hash to an external, independently controlled place so history before the anchor cannot be rewritten to match it."
- mistake: "Verifying the chain only when you already suspect something"
  fix: "A break that is never checked is a break nobody sees, which defeats the point. Verify on a schedule and compare the head against the external anchor, so an edit is caught close to when it happened rather than only during an investigation."
```
