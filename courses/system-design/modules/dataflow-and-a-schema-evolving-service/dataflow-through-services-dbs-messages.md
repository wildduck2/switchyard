---
id: dataflow-through-services-dbs-messages
title: "Dataflow through services, databases and messages"
summary: "Encoded data gets from one program to another in exactly three ways: through a database, where the writer and the reader are separated by time; through a service call, where they are separated by a request and a reply; and through a message broker, where they are separated by both. In every one of them the writer and the reader are running different versions of the code at some point during a deploy, so compatibility is not an edge case, it is the normal operating condition. This lesson traces a record through all three modes, names which direction of compatibility each one tests, and reproduces the single most expensive dataflow bug there is: an old reader that does a read-modify-write and silently drops a field a newer writer added."
minutes: 30
objectives:
  - "Name the three modes of dataflow -- through a database, through a service, through a message broker -- and what separates writer from reader in each"
  - "Explain why a rolling upgrade means old and new code read and write the same data at the same time"
  - "Define backward and forward compatibility and say which one each mode tests at which end"
  - "Reproduce the read-modify-write hazard where old code drops a field new code added, and the rule that fixes it"
  - "Say where in each mode a compatibility break first shows up, so you know where to test it"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Encoding and Evolution (Chapter 5)"
    url: https://dataintensive.net/
resources:
  - title: "Confluent -- Schema Evolution and Compatibility"
    url: https://docs.confluent.io/platform/current/schema-registry/fundamentals/schema-evolution.html
    kind: reference
  - title: "Google -- API design: compatibility and versioning"
    url: https://cloud.google.com/apis/design/compatibility
    kind: guide
---

The previous part was about turning a record into bytes and back. This part is about what happens to
those bytes between the program that wrote them and the program that reads them, because that gap is
where every compatibility problem lives. There is a small and complete list of ways data crosses it.
It goes through a **database**, where one program writes a row and another program reads it later. It
goes through a **service call**, where one program sends a request and another sends a reply. Or it
goes through a **message broker**, where one program hands a message to a queue and another takes it
out. That is the whole list. Every distributed system is some wiring of those three, and each one puts
the writer and the reader in a different relationship.

The reason any of this is hard has one cause, and it is worth saying before the modes: **you almost
never get to upgrade every program at once.** A deploy rolls out node by node, so for a window of
minutes to hours the old version and the new version are both running, both writing data and both
reading it. A mobile client on someone's phone may be a year behind your server. A message you encoded
this morning is read this afternoon by code you deployed at lunch. So the writer and the reader are
routinely different versions of the code, and the encoding has to let them disagree about the version
and still understand each other. That property has two directions, and keeping them straight is most
of the battle.

```mermaid
flowchart LR
  subgraph Backward["Backward compatibility"]
    NR["New code reading"] -->|can read| OD["data written by old code"]
  end
  subgraph Forward["Forward compatibility"]
    OR["Old code reading"] -->|can read| ND["data written by new code"]
  end
```

**Backward compatibility**: new code can read what old code wrote. This is the easy direction, because
when you write the new code you know exactly what the old data looks like -- it is already out there --
so you can handle it deliberately. **Forward compatibility**: old code can read what new code will
write. This is the hard direction, because the old code was written before the new format existed, so
it has to do something sensible with fields it has never heard of. Old code has to be *built to
tolerate the future*, and the only way to do that is a format and a discipline that make unknown data
survivable. The rest of this part is largely about getting forward compatibility for free.

## Mode one: through a database

A database separates the writer from the reader **in time**. You write a row today; something reads it
next week, next year, after three deploys and a schema migration. The database is the longest-lived
thing in the system, and the data in it routinely outlives the code that wrote it. DDIA puts it in one
line: *data outlives code*. A value you wrote five years ago in a format five versions old is still
sitting in the table, and today's code has to read it.

During a rolling upgrade the database tests *both* directions at once, which is what makes it the
trickiest mode. New code writes a row; old code, still running on another node, reads it -- that needs
forward compatibility. Old code writes a row; new code reads it -- that needs backward compatibility.
The same table is being read and written by two versions simultaneously, so both directions have to
hold or someone gets a row they cannot understand.

```mermaid
sequenceDiagram
  participant New as New code (upgraded node)
  participant DB as Database
  participant Old as Old code (not yet upgraded)
  New->>DB: write row {id, name, email}
  Old->>DB: read row
  Note over Old: v1 code has no "email" field.<br/>Forward compatibility decides<br/>what happens to it.
  Old->>DB: write the row back {id, name}
  Note over DB: Did "email" survive, or did<br/>the old writer just erase it?
```

### The read-modify-write trap

Here is the specific bug that sequence diagram is pointing at, and it is the most expensive dataflow
mistake there is because it loses data silently, passes every test you wrote before the new field
existed, and is only found when a customer notices their value vanished. New code adds a field, say
`email`, and writes rows that carry it. Old code, which predates `email`, reads one of those rows to
show it on a screen, the user edits the name, and the old code writes the whole record back. If the old
code decoded the row into a struct it knows -- `id` and `name`, no `email` -- and then re-encoded *that
struct*, the `email` it never knew about is simply gone. The update was supposed to touch the name and
it silently deleted a field.

The fix is a rule, not a cleverness: **an old reader must preserve the fields it does not understand.**
When it decodes a record it keeps the unknown fields aside, and when it writes the record back it puts
them back. Then a round trip through old code is lossless even for data old code cannot interpret. This
is the single most important discipline for forward compatibility through a database, and the next two
lessons build an encoding and a registry that enforce it. Let us reproduce the trap and the fix so the
rule is concrete rather than a slogan.

A row is just an encoded record; use a file as the database and a small program as the two code
versions. First, new code writes a record with the new `email` field:

```console runnable
$ mkdir -p ~/lab/dataflow/db && cd ~/lab/dataflow/db
$ cat > row.json <<'JSON'
{"id": 7, "name": "Ada", "email": "ada@example.com"}
JSON
$ cat row.json
{"id": 7, "name": "Ada", "email": "ada@example.com"}
```

Now **old code** reads it. Old code knows only `id` and `name`; it decodes into those two fields,
changes the name, and writes back exactly what its own struct holds. This is the naive read-modify-write:

```console runnable
$ cd ~/lab/dataflow/db
$ python3 - <<'PY'
import json
row = json.load(open("row.json"))
# Old code's struct has only these two fields. It never heard of "email".
known = {"id": row["id"], "name": row["name"]}
known["name"] = "Ada L."          # the edit the user asked for
json.dump(known, open("row.json", "w"))
PY
$ cat row.json
{"id": 7, "name": "Ada L."}
```

The name changed as intended, and `email` is gone -- the old writer erased a field it did not even know
was there. Now do it the other way, the way forward compatibility demands. Old code keeps the whole
decoded record, edits only the field it means to, and writes the whole thing back, unknown fields and
all. Reset and repeat with the preserving version:

```console runnable
$ cd ~/lab/dataflow/db
$ cat > row.json <<'JSON'
{"id": 7, "name": "Ada", "email": "ada@example.com"}
JSON
$ python3 - <<'PY'
import json
row = json.load(open("row.json"))
# Preserve everything; touch only the field this code owns.
row["name"] = "Ada L."
json.dump(row, open("row.json", "w"))
PY
$ cat row.json
{"id": 7, "name": "Ada L.", "email": "ada@example.com"}
```

The name changed and `email` survived. The difference between the two programs is three lines, and it
is the difference between a lossless system and one that quietly deletes data during every deploy. Note
what the fix is *not*: it is not "upgrade faster" or "coordinate the deploy". It is a property of how
old code handles data it does not understand, and the encoding is what makes that property cheap.

## Mode two: through a service

A service separates the writer from the reader **by a request and a reply** -- the client encodes a
request, the server decodes it, does work, encodes a reply, and the client decodes that. REST over HTTP
and RPC frameworks like gRPC are both this shape. The key fact is that clients and servers are deployed
by different people on different schedules: you upgrade your server, but the clients -- other teams,
other companies, a mobile app on a phone you do not control -- upgrade whenever they like, if ever. So
a server must expect requests from clients both older and newer than itself, and a client must expect
replies from servers both older and newer than itself.

```mermaid
flowchart LR
  C["Client<br/>(any version)"] -->|request| S["Server<br/>(any version)"]
  S -->|reply| C
  C -.->|"old client ignores<br/>new reply fields"| C
  S -.->|"new server fills<br/>defaults for missing<br/>request fields"| S
```

Convention splits the directions by end. A new server reading an old client's request needs backward
compatibility: the request may be missing a field the new server added, and the server fills a default.
An old client reading a new server's reply needs forward compatibility: the reply may carry a field the
old client never heard of, and the client must ignore it rather than choke. This is exactly why
"additive changes only" is the first rule of every public API style guide: adding an optional request
field and adding a reply field are both safe, while removing a field, renaming one, or making an
optional field required are the changes that break a client you cannot redeploy. When compatibility
breaks here, it shows up as a client erroring on a response or a server rejecting a request -- loud,
immediate, and attributable to the one call, which makes service breaks easier to catch than database
breaks. The next lesson builds exactly this: a service that serves a v1 and a v2 client at once.

## Mode three: through a message broker

A message broker -- Kafka, RabbitMQ, SQS, a queue of any kind -- separates the writer from the reader
by **both time and a hop**. The producer encodes a message and hands it to the broker; the consumer
takes it out later, maybe milliseconds later, maybe after sitting in the queue through an entire
deploy. Unlike a service call there is usually no reply, so the producer gets no feedback about whether
the consumer understood the message; the two sides are fully decoupled, which is the point of a broker
and also the reason a compatibility break here is the quietest of the three.

```mermaid
sequenceDiagram
  participant P as Producer (new code)
  participant B as Broker (queue / topic)
  participant C as Consumer (old code, mid-deploy)
  P->>B: publish message {v2 schema}
  Note over B: message waits in the queue
  B->>C: deliver later
  Note over C: old consumer must tolerate<br/>the v2 message: forward compatibility,<br/>with no reply to signal a problem
```

A message outlives the instant it was sent, so like the database it tests forward compatibility: a
producer on new code publishes a message that an old consumer, not yet upgraded, has to read. But
because there is no reply, nothing tells the producer the message was misread -- a consumer that drops
an unknown field, or crashes on one, does so silently from the producer's side. That makes the broker
the mode where the preserve-unknown-fields discipline matters most and is tested least, which is a bad
combination and the reason schema registries (the last lesson of this module) grew up around message
systems first: if no reply can catch an incompatible message, you catch it before it is ever published.

## Where each mode tests compatibility

Pulling the three together: the direction of compatibility you must guarantee depends on which way data
flows relative to which side you control and can redeploy.

```mermaid
flowchart TB
  DB["Database<br/>writer and reader separated by TIME"] --> DBc["Both directions during a rolling upgrade;<br/>a break hides in a row until something reads it"]
  SV["Service<br/>separated by request/reply"] --> SVc["Backward on the request, forward on the reply;<br/>a break is loud at the one call"]
  MB["Message broker<br/>separated by time AND a hop"] --> MBc["Forward on the message, with no reply;<br/>a break is silent until a consumer trips"]
```

The through-line is that compatibility is never something you bolt on at the end. It is a property of
the encoding and of the discipline each side follows, chosen before the first deploy. The next lesson
makes that discipline executable: a Rust service that reads and writes two schema versions at once,
preserving the fields it does not understand, so both an old and a new client keep working across the
exact rolling upgrade this lesson traced.

```quiz
id: df-three-modes
question: "What are the three modes by which encoded data flows from one program to another?"
options:
  - text: "Through a database (separated by time), through a service call (request and reply), and through a message broker (time and a hop)"
    correct: true
  - text: "Through TCP, through UDP, and through shared memory"
    correct: false
  - text: "Through JSON, through Protobuf, and through Avro"
    correct: false
  - text: "Through the network layer, the transport layer, and the application layer"
    correct: false
explain: "The three modes are the relationships between writer and reader, not the transport or the encoding. A database separates them in time -- data outlives the code that wrote it. A service separates them by a request and a reply, deployed on independent schedules. A broker separates them by both time and a hop, with no reply to signal a problem. Every system is a wiring of these three, and each puts writer and reader in a different compatibility relationship."
```

```quiz
id: df-both-directions
question: "During a rolling upgrade, why does a database test both backward and forward compatibility at once?"
options:
  - text: "Both the old and the new code run at the same time, so new code reads rows old code wrote (backward) and old code reads rows new code wrote (forward)"
    correct: true
  - text: "The database engine upgrades itself halfway through, changing the on-disk format"
    correct: false
  - text: "Backward and forward compatibility are the same thing for a database"
    correct: false
  - text: "Because the schema migration runs twice, once in each direction"
    correct: false
explain: "A deploy rolls out node by node, so for a window both versions are live and both are reading and writing the same table. New code reading an old row needs backward compatibility; old code reading a new row needs forward compatibility. Both must hold simultaneously or one of the two running versions gets a row it cannot understand. This is why the database is the mode that tests both directions, and why its breaks hide in data rather than surfacing at a call."
```

```quiz
id: df-read-modify-write
question: "New code adds an `email` field. Old code reads a record, edits the name, and writes it back. What goes wrong, and what is the fix?"
options:
  - text: "If old code re-encodes only the fields it knows, it silently drops `email`; the fix is for old code to preserve unknown fields and write them back untouched"
    correct: true
  - text: "Old code crashes on the unknown field; the fix is to wrap the decode in a try/catch"
    correct: false
  - text: "Nothing goes wrong, because the database remembers the old value of `email` on its own"
    correct: false
  - text: "The write is rejected by the database; the fix is to add a default for `email`"
    correct: false
explain: "The naive read-modify-write decodes into a struct that has no `email`, edits the name, and re-encodes that struct -- so `email` is gone, erased by a write that was only supposed to touch the name. The database does not remember anything; it stores whatever the last writer sent. The fix is the forward-compatibility discipline: old code keeps the fields it does not understand aside and writes them back, so a round trip through old code is lossless even for data it cannot interpret."
```

```quiz
id: df-service-directions
question: "For a service, which direction of compatibility does each end need?"
options:
  - text: "The server needs backward compatibility to read an old client's request; the client needs forward compatibility to read a new server's reply"
    correct: true
  - text: "The server needs forward compatibility; the client needs backward compatibility"
    correct: false
  - text: "Both ends need only backward compatibility, since requests always come before replies"
    correct: false
  - text: "Neither end needs compatibility, because a service call is synchronous"
    correct: false
explain: "Clients and servers deploy on independent schedules, so a server sees requests from clients both older and newer than itself, and a client sees replies from servers both older and newer. A new server reading an old request must fill defaults for fields the old client did not send (backward). An old client reading a new reply must ignore fields it has never heard of (forward). This is why additive changes -- a new optional request field, a new reply field -- are the safe ones, and why a break here is loud at the specific call rather than hidden in storage."
```

## Practice

```task
id: xdf-preserve-the-field
title: "Lose a field, then keep it"
goal: |
  Work in `/home/learner/lab/dataflow/rmw`. The setup writes `record.json`, a record a newer version
  of the code produced, carrying three fields: `id`, `name` and a newer `email`.

  You are the older version of the code. It knows only `id` and `name`; it has never heard of `email`.
  The user wants the name changed to `Grace`. Do the read-modify-write twice and leave two files
  behind:

  1. `naive.json`: read `record.json`, build a record from only the fields old code knows (`id` and
     `name`), set the name to `Grace`, and write that out. This is the trap -- `email` will be gone.
  2. `safe.json`: read `record.json` again, change only `name` to `Grace`, and write the whole record
     back with every other field untouched, so `email` survives.

  Do not hand-write the JSON; let a program (a `python3` heredoc is fine) read, edit and write each
  file, so the difference is purely in which fields the code carries through.
folder: /home/learner/lab/dataflow/rmw
setup: |
  mkdir -p /home/learner/lab/dataflow/rmw
  rm -f /home/learner/lab/dataflow/rmw/naive.json /home/learner/lab/dataflow/rmw/safe.json
  cat > /home/learner/lab/dataflow/rmw/record.json <<'JSON'
  {"id": 7, "name": "Ada", "email": "ada@example.com"}
  JSON
hints:
  - "json.load(open('record.json')) gives you a dict; the naive version copies only the keys old code knows into a fresh dict."
  - "The safe version mutates the dict you loaded -- row['name'] = 'Grace' -- and dumps the same dict, so unknown keys ride along."
  - "A missing key check: 'email' in json.load(open('safe.json')) should be True, and in naive.json it should be False."
checks:
  - name: "The naive write kept the new name"
    run: cd /home/learner/lab/dataflow/rmw && test -s naive.json && python3 -c "import json;print(json.load(open('naive.json'))['name'])"
    expect: "Grace"
  - name: "The naive write dropped the field old code did not know"
    run: cd /home/learner/lab/dataflow/rmw && python3 -c "import json;print('email' in json.load(open('naive.json')))"
    expect: "False"
  - name: "The safe write kept the new name too"
    run: cd /home/learner/lab/dataflow/rmw && test -s safe.json && python3 -c "import json;print(json.load(open('safe.json'))['name'])"
    expect: "Grace"
  - name: "The safe write preserved the unknown field"
    run: cd /home/learner/lab/dataflow/rmw && python3 -c "import json;r=json.load(open('safe.json'));print(r['email'])"
    expect: "ada@example.com"
solution: |
  cd /home/learner/lab/dataflow/rmw
  python3 - <<'PY'
  import json
  # Naive old code: rebuild from only the fields it knows -> email is lost.
  row = json.load(open("record.json"))
  naive = {"id": row["id"], "name": row["name"]}
  naive["name"] = "Grace"
  json.dump(naive, open("naive.json", "w"))
  # Safe old code: edit in place, write the whole record back -> email survives.
  row = json.load(open("record.json"))
  row["name"] = "Grace"
  json.dump(row, open("safe.json", "w"))
  PY
```

```command
id: df-forward-name
question: "What is the name for the property that lets old code read data written by new code?"
accept:
  - "forward compatibility"
  - "forward"
  - "forwards compatibility"
placeholder: "____ compatibility"
explain: "Forward compatibility is old code reading new data, and it is the hard direction because the old code was written before the new format existed, so it has to tolerate fields it has never heard of. Backward compatibility -- new code reading old data -- is easier because the new code can see exactly what the old data looks like. A database and a message broker both test forward compatibility, which is why the preserve-unknown-fields discipline matters most there."
```

## What to carry away

Data crosses the gap between writer and reader in exactly three ways, and in all three the two sides are
routinely running different versions of the code, so compatibility is the normal condition, not an edge
case. A database separates them in time and tests both directions during every rolling upgrade, hiding
any break inside a row until something reads it. A service separates them by a request and a reply,
needs backward compatibility on the request and forward on the reply, and breaks loudly at the one call.
A broker separates them by time and a hop, tests forward compatibility with no reply to catch a mistake,
and so breaks most quietly of all. The discipline that makes forward compatibility cheap is one rule --
preserve the fields you do not understand -- and the next two lessons make it executable in a running
service and enforce it in a registry before a bad change ever ships.

```mistakes
- mistake: "Treating schema compatibility as something to check at the end, before a release"
  fix: "Writer and reader run different versions during every rolling upgrade, so incompatible data is produced the moment a new node starts, not at release time. Design the encoding and the compatibility discipline before the first deploy, and enforce the rule continuously, not as a release gate."
- mistake: "Doing a naive read-modify-write in old code that re-encodes only the fields it knows"
  fix: "That erases any field a newer writer added, silently, on every update -- the most expensive dataflow bug there is. Old code must preserve the fields it does not understand and write them back untouched, so a round trip is lossless even for data it cannot interpret."
- mistake: "Assuming a message broker is safer than a service because it is decoupled"
  fix: "The decoupling removes the reply, which is the one signal that would tell a producer its message was misread. A consumer that drops or chokes on an unknown field does so silently from the producer's side, which is why brokers need a schema registry to catch an incompatible message before it is ever published."
- mistake: "Thinking backward and forward compatibility are the same thing or interchangeable"
  fix: "Backward is new code reading old data; forward is old code reading new data. A database tests both at once, a service needs backward on the request and forward on the reply, and a broker needs forward on the message. Mixing them up leads to guarding the easy direction and leaving the hard one open."
```
