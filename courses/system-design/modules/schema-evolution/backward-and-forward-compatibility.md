---
id: backward-and-forward-compatibility
title: "Backward and forward compatibility"
summary: "During any rolling deploy, old and new code run side by side for a while, and records written by one version are read by the other in both directions. That forces two separate promises. Backward compatibility means new code can read data that old code wrote; forward compatibility means old code can read data that new code wrote. They are not the same property and they fail for different reasons -- backward because the new reader assumes a field the old data lacks, forward because the old reader chokes on something new it was never told to expect. You write two readers and one writer in Python and watch a record move both ways, then break each direction on purpose."
minutes: 30
objectives:
  - "Define backward compatibility (new code reads old data) and forward compatibility (old code reads new data), and say why a rolling deploy needs both at once"
  - Show that an added field is forward compatible by default because an old reader ignores keys it does not know
  - Show that a new reader needs a default to stay backward compatible with data that lacks the field
  - Break forward compatibility on purpose by changing a field's type under an old reader
  - Reason about which direction a given change threatens before you ship it
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Encoding and Evolution (Chapter 5)"
    url: https://dataintensive.net/
resources:
  - title: "Confluent -- Schema Evolution and Compatibility"
    url: https://docs.confluent.io/platform/current/schema-registry/fundamentals/schema-evolution.html
    kind: article
  - title: "Python json -- JSON encoder and decoder"
    url: https://docs.python.org/3/library/json.html
    kind: reference
---

You never replace all of your code at the same instant. You deploy the new version to one machine
while the old version still runs on the other nine, and for a window that lasts minutes or hours --
longer if a rollback is in flight -- both versions are live at once. During that window a record
written by the new code can be read by the old code, and a record written by the old code can be read
by the new code, and both have to work or the deploy is an outage. The same thing happens without a
deploy at all: a message sits in a queue for an hour, a row was written to the database last year, a
file on disk outlives the program that wrote it. **The writer and the reader are routinely different
versions of your code, and you do not get to choose which is newer.**

That single fact splits compatibility into two separate promises, and the names trip everyone up at
first, so pin them down with the reader's point of view:

- **Backward compatibility**: newer code can read data that older code wrote. The new reader reaches
  *back* to old data. This is usually the easy direction, because when you write the new code you can
  see exactly what the old format looked like and handle it.
- **Forward compatibility**: older code can read data that newer code wrote. The old reader has to
  tolerate data from the *future*. This is the harder direction, because the old code was written
  before the new format existed and has to cope with things it was never told about.

```mermaid
flowchart LR
  subgraph W[Writers]
    OW[Old code writes]
    NW[New code writes]
  end
  subgraph R[Readers]
    NR[New code reads]
    OR[Old code reads]
  end
  OW -->|backward compatibility| NR
  NW -->|forward compatibility| OR
```

A rolling deploy needs *both* arrows green at the same time, because during the window either version
can be the writer of any given record and either can be the reader. Lose backward compatibility and
the newly deployed machines fall over the moment they read anything written before the deploy. Lose
forward compatibility and the not-yet-upgraded machines fall over the moment they read anything the
new machines wrote. The whole art of schema evolution is making one change at a time that keeps both
promises.

## Set up a writer and two readers

Work with the plainest encoding there is, JSON, so the compatibility behaviour is not hidden behind a
schema compiler. (The tag-based binary formats in the next module change the mechanics but not the two
directions.) Write a version-1 record, the kind the old code produces, and a version-2 record that
adds an `email` field, the kind the new code produces:

```console runnable
$ mkdir -p ~/lab/evolution/compat && cd ~/lab/evolution/compat
$ python3 - <<'PY'
import json
# v1 writer -- the old code, deployed first, knows only id and name
open("v1.json", "w").write(json.dumps({"id": 7, "name": "Ada"}))
# v2 writer -- the new code adds a field
open("v2.json", "w").write(json.dumps({"id": 7, "name": "Ada", "email": "ada@example.com"}))
print("wrote v1.json and v2.json")
PY
wrote v1.json and v2.json
```

## Forward compatibility: the old reader ignores what it does not know

Here is the old code -- it knows only `id` and `name` -- reading the *new* record, the one with an
`email` field it has never heard of:

```console runnable
$ cd ~/lab/evolution/compat
$ python3 - <<'PY'
import json
rec = json.load(open("v2.json"))        # written by new code
print("id:", rec["id"], "name:", rec["name"])   # the extra 'email' key is simply not read
PY
id: 7 name: Ada
```

It works, and it works for free. A JSON parser hands you a dictionary; code that reaches for the keys
it cares about never notices the keys it does not. **Adding a field is forward compatible by default**
because an old reader drops what it does not recognise on the floor. This is the property you lean on
hardest in practice: it is what lets you deploy a writer of the new field before every reader
understands it. But notice the quiet cost hiding inside "drops on the floor" -- the next module shows
that an old reader which later *re-writes* the record can lose that unknown field entirely, which is a
sharp edge all of its own.

## Backward compatibility: the new reader needs a default

Now the other direction. Here is the new code, which expects an `email`, reading the *old* record that
was written before `email` existed. Written naively, it assumes the field is always there:

```console runnable
$ cd ~/lab/evolution/compat
$ python3 - <<'PY'
import json
rec = json.load(open("v1.json"))        # written by old code, has no email
try:
    print("email:", rec["email"])       # new code assumes the field is present
except KeyError:
    print("BROKE: KeyError on 'email'")
PY
BROKE: KeyError on 'email'
```

That is a broken deploy. The new machines read one year-old row and throw. The fix is to give the new
reader a **default** for the field it added, so a missing value is a known, handled case rather than a
crash:

```console runnable
$ cd ~/lab/evolution/compat
$ python3 - <<'PY'
import json
rec = json.load(open("v1.json"))
print("email:", rec.get("email", "<none>"))   # a default makes the new reader backward compatible
PY
email: <none>
```

The rule generalises past JSON: **a new reader stays backward compatible only if every field it added
has a sensible behaviour when that field is absent.** In a schema system this is literally a declared
default or an optional type; in hand-written code it is `rec.get(key, default)` and the discipline to
never assume a field you added is present in old data.

```mermaid
stateDiagram-v2
  [*] --> OldOnly: all machines on v1
  OldOnly --> Mixed: deploy v2 to some machines
  Mixed --> NewOnly: deploy v2 everywhere
  Mixed --> OldOnly: roll back to v1
  note right of Mixed
    Both versions live.
    v2 reads v1 data -> needs backward compat (defaults)
    v1 reads v2 data -> needs forward compat (ignore unknowns)
  end note
```

## Breaking forward compatibility on purpose

Adding a field was safe in the forward direction because old readers ignore extra keys. But not every
change is additive, and the one that bites hardest is changing the *type* of a field that already
exists. Let the new code decide that `name` should become a structured object instead of a flat
string:

```console runnable
$ cd ~/lab/evolution/compat
$ python3 - <<'PY'
import json
# v3 writer -- the new code changes name from a string to an object
open("v3.json", "w").write(json.dumps({"id": 7, "name": {"first": "Ada", "last": "Lovelace"}}))
# the old reader still believes name is a string and treats it like one
rec = json.load(open("v3.json"))
val = rec["name"]
print("upper:", val.upper() if isinstance(val, str) else "BROKE: name is not a string")
PY
upper: BROKE: name is not a string
```

The old reader does not get a missing field it can default away; it gets a field with the right name
and the wrong shape, and it either throws or -- worse -- does something quietly wrong with it. This is
why a type change is one of the most dangerous edits you can make: it breaks *forward* compatibility,
and forward compatibility is exactly the promise you cannot fix by editing the old code, because the
old code is already deployed and, in a rollback, is what you are deploying *to*. The safe way to change
a type is never to change it in place: add a new field with the new type, write both for a while, and
retire the old one once no reader needs it -- which is the subject of the next lesson.

## Which direction does a change threaten?

Before you ship any schema change, run it through both readers in your head:

- Will a **new reader** meet old data that lacks something it now expects? That threatens *backward*
  compatibility; the fix is a default.
- Will an **old reader** meet new data shaped in a way it was not built for? That threatens *forward*
  compatibility; the fix is to keep the change additive and leave the old shape in place.

Additive changes -- new optional fields -- tend to be safe in both directions. Changes that remove,
rename, retype, or make-required are the ones that break one direction or the other, and the next
lesson is a field-by-field account of exactly which.

```quiz
id: bfc-define
question: "What is the difference between backward and forward compatibility?"
options:
  - text: "Backward: new code can read data old code wrote. Forward: old code can read data new code wrote"
    correct: true
  - text: "Backward: old code can read new data. Forward: new code can read old data"
    correct: false
  - text: "Backward is about reading, forward is about writing; they are two names for the same guarantee"
    correct: false
  - text: "Backward applies to databases, forward applies to network messages"
    correct: false
explain: "Anchor both on the reader. Backward compatibility means the newer reader reaches back to data an older writer produced. Forward compatibility means an older reader tolerates data a newer writer produced -- data from its future. They are genuinely different properties with different failure modes, and a rolling deploy needs both at once because during the window either version can be the writer and either can be the reader."
```

```quiz
id: bfc-rolling
question: "During a rolling deploy from v1 to v2, why must both backward and forward compatibility hold simultaneously?"
options:
  - text: "Both versions run at the same time, so a v1 machine may read what a v2 machine wrote, and a v2 machine may read what a v1 machine wrote"
    correct: true
  - text: "Because the deploy tool reads the schema twice, once in each direction"
    correct: false
  - text: "They never both need to hold; you only need backward compatibility, since new code is always the reader"
    correct: false
  - text: "Forward compatibility is only needed after the deploy finishes, not during it"
    correct: false
explain: "A rolling deploy leaves old and new code live together for a window. In that window any record can be written by one version and read by the other, in either direction, and a rollback puts the old code back in the reader seat for data the new code already wrote. If backward fails, the upgraded machines die reading old data; if forward fails, the not-yet-upgraded machines die reading new data. One broken direction is one broken deploy."
```

```quiz
id: bfc-added-field
question: "A JSON record gains a new 'email' field written by new code. An old reader that knows only id and name reads it. What happens, and what does it demonstrate?"
options:
  - text: "The old reader ignores the unknown 'email' key and works; adding a field is forward compatible by default"
    correct: true
  - text: "The old reader throws because the record has a field it did not expect"
    correct: false
  - text: "The old reader silently overwrites the email with a default value"
    correct: false
  - text: "The old reader works only if it is recompiled against the new schema first"
    correct: false
explain: "A JSON parser returns a dictionary and the old reader pulls only the keys it cares about, so extra keys are never touched. That is why adding a field is forward compatible for free and why you can deploy a writer of a new field before every reader understands it. The one caveat, covered next module, is that an old reader which re-writes the record can drop the field it never read."
```

```quiz
id: bfc-default
question: "New code expects an 'email' field. It reads a record written before that field existed, using rec[\"email\"]. How do you keep it backward compatible?"
options:
  - text: "Give the field a default for the absent case, e.g. rec.get(\"email\", <default>), so missing is handled rather than a crash"
    correct: true
  - text: "Rewrite all old records to add an empty email before deploying"
    correct: false
  - text: "Make email a required field so the parser fills it in automatically"
    correct: false
  - text: "Nothing is needed; JSON always returns an empty string for a missing key"
    correct: false
explain: "Old data genuinely lacks the field, so the new reader has to decide what absence means -- a default. In a schema system that is a declared default or an optional type; in hand code it is get-with-default and the discipline never to assume a field you added is present in old data. Backfilling old records is sometimes done too, but it does not remove the need for the reader to tolerate absence during the transition."
```

```quiz
id: bfc-type-change
question: "New code changes the 'name' field from a string to an object. Which compatibility direction does this threaten, and why is that the dangerous one?"
options:
  - text: "Forward compatibility -- the old reader meets a field with the right name and the wrong shape; and it is dangerous because you cannot fix the already-deployed old code"
    correct: true
  - text: "Backward compatibility, because the new reader cannot read the old string"
    correct: false
  - text: "Neither; renaming the type is always safe since the field name is unchanged"
    correct: false
  - text: "Both equally, so it makes no difference which you fix first"
    correct: false
explain: "An in-place type change breaks forward compatibility: the old reader still believes name is a string and either throws or mishandles the object. That is the direction you cannot patch your way out of, because the old code is already running and is also what a rollback deploys to. The safe path is additive -- introduce a new field with the new type, dual-write, and retire the old field once no reader needs it."
```

## Practice

```task
id: xbfc-both-directions
title: "Move a record both ways and break each direction"
goal: |
  Work in `/home/learner/lab/evolution/compat/task`. The setup has written three JSON records for you:

  - `v1.json` -- `{"id": 7, "name": "Ada"}`, what the old code writes.
  - `v2.json` -- the same plus `"email": "ada@example.com"`, what the new code writes.
  - `v3.json` -- `{"id": 7, "name": {"first": "Ada", "last": "Lovelace"}}`, where the new code changed
    `name` from a string to an object.

  Write a short Python program (a `python3` heredoc is fine) that plays the readers and leaves four
  files behind, each one line:

  1. `forward.txt`: the old reader (knows only `id` and `name`) reading the NEW record `v2.json`. Write
     exactly `id=7 name=Ada`, proving the unknown `email` key was ignored -- forward compatibility.
  2. `missing.txt`: the new reader reading the OLD record `v1.json` with `rec["email"]` and no default.
     Catch the exception and write its type name, which will be `KeyError` -- the backward-compat break.
  3. `default.txt`: the new reader reading `v1.json` again, this time with a default of `<none>`. Write
     exactly `email=<none>` -- the backward-compat fix.
  4. `typebreak.txt`: the old reader (expects `name` to be a string) reading `v3.json`. Write exactly
     `not-a-string` when the value is not a string -- the forward-compat break from a type change.

  Let the program write every file; record nothing by hand.
folder: /home/learner/lab/evolution/compat/task
setup: |
  mkdir -p /home/learner/lab/evolution/compat/task
  rm -f /home/learner/lab/evolution/compat/task/*.txt
  printf '%s' '{"id": 7, "name": "Ada"}' > /home/learner/lab/evolution/compat/task/v1.json
  printf '%s' '{"id": 7, "name": "Ada", "email": "ada@example.com"}' > /home/learner/lab/evolution/compat/task/v2.json
  printf '%s' '{"id": 7, "name": {"first": "Ada", "last": "Lovelace"}}' > /home/learner/lab/evolution/compat/task/v3.json
hints:
  - "The old reader just pulls rec['id'] and rec['name']; it never looks at 'email', which is the whole point of forward compatibility."
  - "For missing.txt, use rec['email'] inside try/except and write type(e).__name__, which gives the bare name KeyError."
  - "For default.txt, rec.get('email', '<none>') returns the default when the key is absent."
  - "For typebreak.txt, test isinstance(rec['name'], str) and write not-a-string when it is False."
checks:
  - name: "Old reader ignored the new field (forward compatible)"
    run: cd /home/learner/lab/evolution/compat/task && test -s forward.txt && cat forward.txt
    expect: "id=7 name=Ada"
  - name: "New reader without a default broke on old data"
    run: cd /home/learner/lab/evolution/compat/task && test -s missing.txt && cat missing.txt
    expect: "KeyError"
  - name: "A default made the new reader backward compatible"
    run: cd /home/learner/lab/evolution/compat/task && test -s default.txt && cat default.txt
    expect: "email=<none>"
  - name: "A type change broke the old reader (forward incompatible)"
    run: cd /home/learner/lab/evolution/compat/task && test -s typebreak.txt && cat typebreak.txt
    expect: "not-a-string"
solution: |
  cd /home/learner/lab/evolution/compat/task
  python3 - <<'PY'
  import json
  # forward: old reader on the new record
  rec = json.load(open("v2.json"))
  open("forward.txt", "w").write("id=%s name=%s\n" % (rec["id"], rec["name"]))
  # backward break: new reader on old data, no default
  rec = json.load(open("v1.json"))
  try:
      rec["email"]
      open("missing.txt", "w").write("ok\n")
  except Exception as e:
      open("missing.txt", "w").write(type(e).__name__ + "\n")
  # backward fix: new reader with a default
  open("default.txt", "w").write("email=%s\n" % rec.get("email", "<none>"))
  # forward break: old reader meets a retyped field
  rec = json.load(open("v3.json"))
  val = rec["name"]
  open("typebreak.txt", "w").write(("name" if isinstance(val, str) else "not-a-string") + "\n")
  PY
```

```command
id: bfc-default-call
question: "Write the Python expression that reads key 'email' from a dict rec, returning the string '<none>' when the key is absent (the backward-compatible read)."
accept:
  - "rec.get('email', '<none>')"
  - "rec.get(\"email\", \"<none>\")"
placeholder: "rec.get(...)"
explain: "get-with-default turns a missing field into a known value instead of a KeyError, which is exactly what a new reader needs to stay backward compatible with data written before the field existed. Bracket access rec['email'] raises when the key is absent, which is the break this lesson reproduced."
```

## What to carry away

Compatibility is two promises, not one, and a rolling deploy cashes both at the same moment.
Backward compatibility is the new reader coping with old data, and you keep it by giving every field
you add a sensible absent-case default. Forward compatibility is the old reader coping with new data,
and you keep it by staying additive -- old readers ignore fields they do not know, so new optional
fields slide straight through, while a removed, renamed, or retyped field breaks the one direction you
cannot patch, because the old code is already out there and is where a rollback lands. Decide, before
every change, which reader meets which data, and you will know which promise you are about to spend.
The next lesson turns that into a precise rule for adding and removing fields -- and for the rename
that looks innocent and is two breaking changes wearing a trench coat.

```mistakes
- mistake: "Assuming you only need backward compatibility because new code is the reader"
  fix: "During a rolling deploy and any rollback, old code is also a live reader of data the new code already wrote, so forward compatibility matters just as much. Check both directions for every change: new-reads-old and old-reads-new."
- mistake: "Adding a field and assuming new readers can rely on it immediately"
  fix: "Old data written before the field existed still flows through the system for a long time -- queued messages, year-old rows. A new reader that does rec['field'] without a default will crash on that data. Give every added field a default behaviour for the absent case."
- mistake: "Changing a field's type in place because the field name stays the same"
  fix: "The name staying put is exactly why it is dangerous -- old readers find the field and treat it as the old type, breaking forward compatibility, which you cannot fix in already-deployed code. Add a new field with the new type, write both during the transition, and retire the old one once no reader needs it."
- mistake: "Treating 'the old reader ignored the extra field' as entirely free"
  fix: "It is free for a reader that only reads. A reader that reads a record and writes it back can drop the unknown field it never parsed, silently losing data the newer writer put there. Preserving unknown fields across a read-modify-write is a real concern the next module addresses."
```
