---
id: adding-and-removing-fields
title: "Adding and removing fields"
summary: "Most schema changes are one of two moves: add a field or remove one. Each has a single rule that keeps both compatibility directions intact. You may add a field only if it is optional, because old data and old writers will not supply it; you may remove a field only if it was optional, because old readers may still expect it. The move that looks like a third option -- renaming a field -- is really a remove plus an add, and in a name-matched encoding like JSON it breaks both directions at once as silent data loss. The deeper rule is that a field has an identity the encoding matches on, and a rename changes it. You add, remove, and rename a JSON field by hand, watch the rename lose data under both readers, then see why a tag-based format survives the rename but never a changed tag."
minutes: 32
objectives:
  - Add a field safely as an optional field with a default, and say why a required field can never be added
  - Remove a field safely, and see that it is the mirror of adding -- only an optional field can go
  - "Explain a field's identity: the thing the encoding matches on, which is the key name in JSON and the tag number in a binary format"
  - Show that a rename is a remove plus an add, and that in JSON it breaks both directions as silent data loss
  - Show why a tag-based format survives a rename of the field's name but never a changed or reused tag
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Encoding and Evolution (Chapter 5)"
    url: https://dataintensive.net/
resources:
  - title: "Protocol Buffers -- Updating a Message Type"
    url: https://protobuf.dev/programming-guides/proto3/#updating
    kind: reference
  - title: "Confluent -- Schema Evolution and Compatibility"
    url: https://docs.confluent.io/platform/current/schema-registry/fundamentals/schema-evolution.html
    kind: article
---

The previous lesson gave you the two promises -- backward compatibility (new code reads old data) and
forward compatibility (old code reads new data). This lesson spends them on the two changes you will
actually make a hundred times: adding a field and removing one. Each reduces to a single rule, and
once you have the rules the dangerous third move -- the rename -- stops being mysterious, because it
turns out not to be a move of its own at all.

## Adding a field: optional, always

You can add a field, but you cannot make it required. Walk through why from both directions. A
**required** new field would have to be present on every record, but old data was written before the
field existed and does not have it -- so a new reader that insists on it breaks backward compatibility
the instant it reads an old record. And old *writers*, still running during the deploy, keep producing
records without it -- so even brand-new readers meet records that lack the required field. The only
way a new field survives contact with old data and old writers is if its absence is legal: it must be
**optional, with a default**.

```console runnable
$ mkdir -p ~/lab/evolution/fields && cd ~/lab/evolution/fields
$ python3 - <<'PY'
import json
# old writer keeps producing records without the new field
open("old.json", "w").write(json.dumps({"id": 7, "name": "Ada"}))
# new writer adds 'nickname' -- it must be optional so old records stay valid
open("new.json", "w").write(json.dumps({"id": 7, "name": "Ada", "nickname": "Addie"}))
# one reader that tolerates both, by defaulting the new field when it is absent
for f in ("old.json", "new.json"):
    rec = json.load(open(f))
    print(f, "->", rec.get("nickname", "<no nickname>"))
PY
old.json -> <no nickname>
new.json -> Addie
```

The reader handles the old record and the new one with the same line, because the new field defaults
when it is missing. That is the whole rule for adding: **add fields as optional, give them a default,
and never require them.** In a schema language this is enforced for you -- Protobuf makes every field
optional with a known default, Avro requires a default on any field you add -- but the rule is the
same whether a compiler checks it or you do.

## Removing a field: the mirror image

Removing a field is adding a field run backwards in time, and the rule is the mirror. You may remove
only a field that readers treat as **optional**. If old readers *require* the field, then new data
with the field gone breaks those old readers -- a forward-compatibility failure, and old readers are
exactly what you cannot patch mid-deploy.

```console runnable
$ cd ~/lab/evolution/fields
$ python3 - <<'PY'
import json
# new code removed 'name' from the record it writes
open("removed.json", "w").write(json.dumps({"id": 7}))
# an old reader that still requires 'name'
rec = json.load(open("removed.json"))
try:
    print("name:", rec["name"])
except KeyError:
    print("BROKE: old reader still requires 'name'")
PY
BROKE: old reader still requires 'name'
```

So the safe removal is a sequence, not a single edit: first ship a reader that treats the field as
optional (defaults it when absent), wait until every reader in the fleet is that version, and only
*then* let writers stop producing it. You remove the requirement before you remove the field. It is
the same shape as the `NOT VALID` two-step for a database constraint -- change the promise first,
change the data second -- and for the same reason: the old and new worlds have to overlap safely.

```mermaid
flowchart LR
  A["Add a field"] -->|rule| AO["Must be OPTIONAL<br/>(old data/writers omit it)"]
  R["Remove a field"] -->|rule| RO["Must be OPTIONAL to readers<br/>(old readers may expect it)"]
  AO --> SYM["Remove = Add run backwards:<br/>change the promise, then the data"]
  RO --> SYM
```

## A field has an identity, and the encoding matches on it

Before the rename, one idea has to be made explicit, because everything about renaming turns on it.
When a reader pulls a field out of a record, it matches on something. In JSON that something is the
**key name** -- the reader asks for `"name"` and gets whatever is stored under that string. In a
tag-based binary format (Protobuf, Thrift, which the next module builds) the something is a **tag
number** -- the reader asks for field 1 and the human-readable name never travels on the wire at all.
That matched-on thing is the field's **identity**. The data under it is the value; the identity is how
reader and writer agree they are talking about the same field.

This matters because compatibility is defined entirely in terms of the identity. "Add a field" means
"introduce a new identity." "Remove a field" means "stop producing an identity." And a rename, it
turns out, means "change the identity" -- which is why it is not a safe move.

## The rename trap

Rename `name` to `full_name`. In your editor it is one keystroke-light change. In the data it is two
changes at once: the old identity `"name"` is removed and a new identity `"full_name"` is added. Run
both readers across the version gap:

```console runnable
$ cd ~/lab/evolution/fields
$ python3 - <<'PY'
import json
old = {"id": 7, "name": "Ada"}          # written by old code, identity is "name"
new = {"id": 7, "full_name": "Ada"}     # written by new code, identity is "full_name"
# new reader looks for "full_name" in OLD data
print("new reads old:", old.get("full_name", "<lost>"))
# old reader looks for "name" in NEW data
print("old reads new:", new.get("name", "<lost>"))
PY
new reads old: <lost>
old reads new: <lost>
```

Both directions lose the value. And notice the failure mode: not a crash, but `<lost>`. The name is
sitting right there in the record under a different key, and each reader walks straight past it because
it is matching on an identity the other side did not use. **A rename in a name-matched encoding is two
breaking changes at once, and it fails silently.** A crash you notice in staging; a silently empty
field you notice when a customer asks why their account has no name.

The safe way to rename in JSON is to refuse to rename at all for a while. Keep the old key, add the new
key, and have writers populate *both* during the transition (a dual-write). Deploy readers that prefer
the new key and fall back to the old. Once every writer emits the new key and every reader reads it,
stop writing the old key, and later stop reading it. You have turned one dangerous rename into a safe
add followed much later by a safe remove -- the only two moves that are ever safe.

```mermaid
stateDiagram-v2
  [*] --> OldKey: writers emit "name" only
  OldKey --> Dual: writers emit BOTH keys; readers prefer new, fall back to old
  Dual --> NewKey: every reader upgraded -> stop writing "name"
  NewKey --> [*]: later, stop reading "name"
  note right of Dual
    One dangerous rename becomes
    a safe add, then a safe remove.
  end note
```

## Why a tag-based format survives a rename

Here is the payoff of the identity idea, and the reason the next module's binary formats exist. If the
identity is a number rather than a name, then the human-readable field name is just a label in your
code, free to change, because it never travels with the data. Simulate a tag-based record with integer
keys, where tag 1 carries what v1 called `name`:

```console runnable
$ cd ~/lab/evolution/fields
$ python3 - <<'PY'
import json
# a tag-based record: the IDENTITY is the number; the field's name lives only in code
open("tagged.json", "w").write(json.dumps({"1": "Ada"}))
r = json.load(open("tagged.json"))
# v1 code calls tag 1 'name'; v2 code renames the label to 'full_name' -- the tag is unchanged
print("v1 name:", r["1"])
print("v2 full_name:", r["1"])          # same bytes, same tag, new label in code only
PY
v1 name: Ada
v2 full_name: Ada
```

Same bytes, both versions read the value, because they both match on tag 1 and neither cares what the
other calls it. This is exactly what Protobuf and Thrift do: the `.proto` name is documentation, and
the tag number is the contract. So in a tag-based format you may rename a field freely -- but the rule
simply moves to the identity that now matters: **never change a field's tag, and never reuse a retired
tag for a new field.** Reuse is the quiet killer. If field 1 used to be an `int64 user_id` and you
delete it and later make field 1 a `string country`, then an old record still on the wire -- a queued
message, a stored row -- carries a number under tag 1, and the new reader will try to read it as a
string. The value was never renamed; its identity was recycled under new meaning, which is the one
thing no compatibility rule can save you from. This is why Protobuf lets you mark a tag `reserved`: it
is a tombstone that stops anyone ever reusing it.

```quiz
id: arf-add-required
question: "Why can you never add a required field to an existing schema?"
options:
  - text: "Old data was written without it and old writers keep omitting it, so a reader that requires the field breaks on both"
    correct: true
  - text: "Required fields are slower to parse than optional ones"
    correct: false
  - text: "You can, as long as you also bump the version number"
    correct: false
  - text: "Required fields are not allowed in JSON at all"
    correct: false
explain: "A required field must be present on every record, but every record written before the change lacks it, and old writers still running during the deploy keep producing records without it. A reader that insists on the field therefore breaks backward compatibility on old data and even breaks on fresh data from an old writer. The only safe add is an optional field with a default, so its absence is a legal, handled case."
```

```quiz
id: arf-remove
question: "What is the rule for removing a field, and how does it relate to adding one?"
options:
  - text: "You may remove only a field readers treat as optional; it is the mirror of adding -- change the promise (make readers tolerate absence) before you change the data"
    correct: true
  - text: "You may remove any field at any time, since removing never adds data"
    correct: false
  - text: "You may remove a field only if you also add a replacement in the same deploy"
    correct: false
  - text: "Removing is always safe for readers but never for writers"
    correct: false
explain: "Removing a field is adding one run backwards. If old readers require the field, new data with it gone breaks forward compatibility, and old readers are what you cannot patch mid-deploy. So you first ship readers that treat the field as optional, wait for the whole fleet to be that version, and only then stop writing it -- the requirement comes off before the field does, the same two-step as a NOT VALID database constraint."
```

```quiz
id: arf-identity
question: "What is a field's 'identity', and why does it matter for evolution?"
options:
  - text: "The thing the encoding matches on -- the key name in JSON, the tag number in Protobuf/Thrift -- and compatibility is defined entirely in terms of it"
    correct: true
  - text: "The data type of the field, which determines how many bytes it takes"
    correct: false
  - text: "The position of the field in the source file"
    correct: false
  - text: "The default value the field falls back to when absent"
    correct: false
explain: "A reader pulls a field out by matching on something: the string key in JSON, the integer tag on the wire in a binary format. That matched-on thing is the identity, and adding, removing, and renaming are all defined by what happens to it -- add introduces a new identity, remove retires one, rename changes one. The value is the data; the identity is how writer and reader agree they mean the same field."
```

```quiz
id: arf-rename-json
question: "You rename a JSON field from 'name' to 'full_name'. What happens across a version gap, and why is the failure mode especially bad?"
options:
  - text: "Both directions lose the value -- new readers miss it in old data, old readers miss it in new data -- and it fails silently as an empty field, not a crash"
    correct: true
  - text: "Only new readers break; old readers are unaffected because they wrote the data"
    correct: false
  - text: "Nothing breaks, because the value is still in the record under a different key"
    correct: false
  - text: "The parser raises an error immediately, so you catch it in testing"
    correct: false
explain: "A rename is a remove of the old identity plus an add of a new one, so each reader matches on a key the other side did not use and walks past the value sitting right there under the other name. The result is a silently empty field in both directions, which is worse than a crash because nothing fails loudly -- you find out when the data is wrong in production. The safe path is dual-writing both keys to turn the rename into a safe add then a safe remove."
```

```quiz
id: arf-tag-reuse
question: "In a tag-based format like Protobuf you may rename a field's name freely. What must you never do, and why?"
options:
  - text: "Never change a field's tag or reuse a retired tag for a new field, because old records on the wire still carry the old meaning under that tag"
    correct: true
  - text: "Never add a new field, because tags are fixed at schema creation"
    correct: false
  - text: "Never use the same field name in two different messages"
    correct: false
  - text: "Never give a field a default value, since tags already imply one"
    correct: false
explain: "The tag is the identity, so renaming the label is free -- it never travels on the wire. But if you recycle tag 1 from an old int64 user_id to a new string country, an old record still in a queue or a row carries a number under tag 1 and the new reader reads it as a string. The identity was reused under a new meaning, which no compatibility rule can fix, so Protobuf lets you mark a tag reserved as a tombstone against reuse."
```

## Practice

```task
id: xarf-rename-and-tag
title: "Lose data to a rename, keep it with a tag"
goal: |
  Work in `/home/learner/lab/evolution/fields/task`. The setup has written four JSON records:

  - `old.json` -- `{"id": 7, "name": "Ada"}`, written by old code (identity `name`).
  - `renamed.json` -- `{"id": 7, "full_name": "Ada"}`, written by new code after a rename.
  - `tagged.json` -- `{"1": "Ada"}`, a tag-based record whose identity is the number `1`.
  - `dropped.json` -- `{"id": 7}`, written by new code after `name` was removed.

  Write a short Python program (a `python3` heredoc is fine) that plays the readers and leaves four
  files behind, each one line:

  1. `new_reads_old.txt`: the new reader looks for `full_name` in `old.json`. Write exactly `<lost>`
     when it is absent -- the new side of the rename break.
  2. `old_reads_new.txt`: the old reader looks for `name` in `renamed.json`. Write exactly `<lost>`
     when it is absent -- the old side of the rename break.
  3. `tag_stable.txt`: read `tagged.json` and write the value stored under tag `1`, which is `Ada` --
     the identity survived the rename because the name never travelled.
  4. `removed.txt`: the old reader requires `name` in `dropped.json` with `rec["name"]`. Catch the
     exception and write its type name, which will be `KeyError` -- removing a still-required field.

  Let the program write every file; record nothing by hand.
folder: /home/learner/lab/evolution/fields/task
setup: |
  mkdir -p /home/learner/lab/evolution/fields/task
  rm -f /home/learner/lab/evolution/fields/task/*.txt
  printf '%s' '{"id": 7, "name": "Ada"}' > /home/learner/lab/evolution/fields/task/old.json
  printf '%s' '{"id": 7, "full_name": "Ada"}' > /home/learner/lab/evolution/fields/task/renamed.json
  printf '%s' '{"1": "Ada"}' > /home/learner/lab/evolution/fields/task/tagged.json
  printf '%s' '{"id": 7}' > /home/learner/lab/evolution/fields/task/dropped.json
hints:
  - "rec.get('full_name', '<lost>') returns the default string when the renamed key is absent."
  - "The tag-based record uses string keys because JSON keys are strings; read rec['1'] to get the value under tag 1."
  - "For removed.txt, use rec['name'] inside try/except and write type(e).__name__, which gives KeyError."
  - "Each output file is a single line; a trailing newline is fine."
checks:
  - name: "New reader lost the value in old data after the rename"
    run: cd /home/learner/lab/evolution/fields/task && test -s new_reads_old.txt && cat new_reads_old.txt
    expect: "<lost>"
  - name: "Old reader lost the value in new data after the rename"
    run: cd /home/learner/lab/evolution/fields/task && test -s old_reads_new.txt && cat old_reads_new.txt
    expect: "<lost>"
  - name: "The tag-based identity survived the rename"
    run: cd /home/learner/lab/evolution/fields/task && test -s tag_stable.txt && cat tag_stable.txt
    expect: "Ada"
  - name: "Removing a still-required field broke the old reader"
    run: cd /home/learner/lab/evolution/fields/task && test -s removed.txt && cat removed.txt
    expect: "KeyError"
solution: |
  cd /home/learner/lab/evolution/fields/task
  python3 - <<'PY'
  import json
  old = json.load(open("old.json"))
  renamed = json.load(open("renamed.json"))
  open("new_reads_old.txt", "w").write(old.get("full_name", "<lost>") + "\n")
  open("old_reads_new.txt", "w").write(renamed.get("name", "<lost>") + "\n")
  tagged = json.load(open("tagged.json"))
  open("tag_stable.txt", "w").write(tagged["1"] + "\n")
  dropped = json.load(open("dropped.json"))
  try:
      dropped["name"]
      open("removed.txt", "w").write("ok\n")
  except Exception as e:
      open("removed.txt", "w").write(type(e).__name__ + "\n")
  PY
```

## What to carry away

Nearly every schema change is an add or a remove, and each has one rule. Add a field only as optional
with a default, because old data and old writers will not supply it. Remove a field only once readers
no longer require it, which is the same move backwards -- take the requirement off before you take the
field away. The rename that seems like a third kind of change is really a remove plus an add, and in a
name-matched encoding like JSON it breaks both directions at once and does it silently, because each
reader matches on an identity the other did not use and walks past the value under the other name. The
fix is never to rename in place: dual-write both keys and let the rename decompose into a safe add and
a later safe remove. Underneath it all is the identity -- the key name in JSON, the tag number on a
binary wire -- which is the thing compatibility is actually defined on, and which you change at your
peril and reuse never. The next module makes that identity concrete in Protobuf, Thrift, and Avro,
where the tag number is the contract and the compiler holds you to these rules.

```mistakes
- mistake: "Adding a new field as required so every record is guaranteed to have it"
  fix: "Old data and old writers do not have the field, so any reader that requires it breaks on them. Add fields as optional with a default, so absence is a legal, handled case, and backfill or tighten later once every writer emits it."
- mistake: "Deleting a field in a single deploy because the new code no longer uses it"
  fix: "Old readers in the fleet may still require it, so removing it breaks their forward compatibility. Ship readers that treat the field as optional first, wait for the whole fleet, then stop writing it -- the requirement comes off before the field does."
- mistake: "Renaming a JSON field in place as a one-line change"
  fix: "A rename is a remove of the old key plus an add of a new one, so new readers miss the value in old data and old readers miss it in new data, silently, as an empty field. Dual-write both keys during the transition and let the rename become a safe add and a later safe remove."
- mistake: "Reusing a retired field tag (or an old JSON key) for a new, differently-typed field"
  fix: "Old records still in queues and rows carry the old meaning under that identity, and a new reader will interpret those bytes as the new type. Never reuse a retired tag; mark it reserved so no one can, and choose a fresh identity for the new field."
- mistake: "Assuming a tag-based format forbids renaming because the schema names the field"
  fix: "The tag number is the identity that travels on the wire; the name is only a label in the schema and never leaves it, so you may rename the field freely. What you must never change is the tag, and what you must never do is reuse a retired one."
```
