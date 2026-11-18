---
id: event-sourcing
title: Event sourcing on a log
summary: "Event sourcing stores every change as an event and derives the state from them, so the state can be thrown away and rebuilt, asked about any moment in the past, and corrected by appending a reversing event instead of editing history. This lesson keeps an account's events on a topic that never expires, rebuilds the balances by replaying from offset 0 with a jq fold, answers \"what was the balance at offset 3\", resumes from a snapshot, and then shows the two things a Kafka topic does not give an event store: a fast read of one entity's events, and an append that fails if someone else wrote first."
minutes: 40
objectives:
  - Say what event sourcing stores and what it derives, in Fowler's words
  - Configure a topic as an event store, and say why it must not be compacted
  - Rebuild every balance by replaying an event topic from offset 0, and answer a temporal query by replaying up to an offset
  - Correct a mistake with a reversing event, and resume a rebuild from a snapshot that stores its offset
  - Show the lost-update race between two writers, and name what Kafka lacks for it and what to use instead
sources:
  - title: "Martin Fowler: Event Sourcing"
    url: https://martinfowler.com/eaaDev/EventSourcing.html
  - title: "microservices.io: Event sourcing"
    url: https://microservices.io/patterns/data/event-sourcing.html
  - title: "Martin Fowler: What do you mean by \"Event-Driven\"?"
    url: https://martinfowler.com/articles/201701-event-driven.html
  - title: "Kafka 4.4: uses (event sourcing, commit log)"
    url: https://kafka.apache.org/44/getting-started/uses/
  - title: "Kafka 4.4: topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
resources:
  - title: "jq manual: reduce"
    url: https://jqlang.org/manual/#reduce
    kind: reference
    note: The fold this lesson uses, with the jq grammar around it.
---

## The events are the database

A normal application stores the current state: the `accounts` table has a `balance` column, and a deposit overwrites it. The history, if anyone wants it, goes into a separate audit table that may or may not agree.

Event sourcing turns this round. Fowler's definition: "Capture all changes to an application state as a sequence of events" ([Event Sourcing](https://martinfowler.com/eaaDev/EventSourcing.html)). The events are what is stored; the balance is computed from them. In his later article: "The event store becomes the principal source of truth, and the system state is purely derived from it" ([Fowler](https://martinfowler.com/articles/201701-event-driven.html)).

What that buys, from the same page:

- **Complete rebuild**: "We can discard the application state completely and rebuild it by re-running the events from the event log".
- **Temporal query**: "We can determine the application state at any point in time."
- **Event replay**: "If we find a past event was incorrect, we can compute the consequences by reversing it and later events and then replaying the new event and later events."

Kafka's own docs list it as a use: "Event sourcing is a style of application design where state changes are logged as a time-ordered sequence of records. Kafka's support for very large stored log data makes it an excellent backend for an application built in this style" ([uses](https://kafka.apache.org/44/getting-started/uses/)). This lesson takes that claim at its word, and then looks at where it stops.

## A topic that never forgets

An event store must keep every event for as long as the state matters, which for a bank account is for ever:

```console runnable
$ mkdir -p ~/lab/es && cd ~/lab/es

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic account-events --partitions 1 --config retention.ms=-1
Created topic account-events.

$ kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type topics --entity-name account-events
Dynamic configs for topic account-events are:
  retention.ms=-1 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:retention.ms=-1}
```

`--describe` without `--all` lists only the settings made on the topic itself, here one line. `sensitive=false` says the value is not a secret, so it is shown. `synonyms={...}` lists, in order of precedence, the places the value could come from, and here there is only one: `DYNAMIC_TOPIC_CONFIG`, the topic's own override. The broker settings behind `retention.ms` (`log.retention.ms`, then `log.retention.minutes`, then `log.retention.hours`) are not listed. Kafka 4.4 lists that chain only when `log.retention.ms` itself has a value somewhere, and by default only `log.retention.hours` has one ([[retention-and-tiered-storage]] shows the chain appear).

- **`retention.ms=-1`**: no time limit. The broker's default, `log.retention.hours=168`, would delete events after a week, and with them the ability to rebuild anything older ([topic configs](https://kafka.apache.org/44/configuration/topic-configs/)).
- **`retention.bytes`** is `-1`, no size limit, by default; it is left alone.
- **`cleanup.policy`** stays `delete`, the default, which with no limits deletes nothing. **Not `compact`**: compaction keeps only the latest record per key, so an account keyed `acct-1` would be left with its last event, a deposit of 5, and every balance computed from it would be wrong. The previous lesson's carried state survives compaction because each record is a full state; an event is a change, and changes must all be kept.
- **One partition** here, so offsets order every event in the lab. In production the topic has many partitions, keyed by account, and each account's events are in order within its partition, which is all a rebuild needs ([[topics-partitions-and-offsets]]).

A log that grows for ever is what tiered storage is for: old segments move to object storage and stay readable ([[retention-and-tiered-storage]]).

Now some history. Each value is a JSON event with its `type`, its `account` and its data, keyed by the account:

```console runnable
$ printf '%s\n' 'acct-1|{"type":"AccountOpened","account":"acct-1","owner":"ada"}' 'acct-1|{"type":"MoneyDeposited","account":"acct-1","amount":100}' 'acct-2|{"type":"AccountOpened","account":"acct-2","owner":"grace"}' 'acct-1|{"type":"MoneyWithdrawn","account":"acct-1","amount":30}' 'acct-2|{"type":"MoneyDeposited","account":"acct-2","amount":50}' 'acct-1|{"type":"MoneyDeposited","account":"acct-1","amount":5}' | kcat -b localhost:9092 -P -t account-events -K'|' 2>/dev/null

$ kcat -b localhost:9092 -C -t account-events -o beginning -e -q -f '%o %s\n' 2>/dev/null
0 {"type":"AccountOpened","account":"acct-1","owner":"ada"}
1 {"type":"MoneyDeposited","account":"acct-1","amount":100}
2 {"type":"AccountOpened","account":"acct-2","owner":"grace"}
3 {"type":"MoneyWithdrawn","account":"acct-1","amount":30}
4 {"type":"MoneyDeposited","account":"acct-2","amount":50}
5 {"type":"MoneyDeposited","account":"acct-1","amount":5}
```

Six events at offsets 0 to 5. There is no balance anywhere yet.

## Rebuilding the state

The state is a **fold** over the events: start from nothing, apply each event in order, end with the state. Write the fold once:

```sh runnable
cat > ~/lab/es/fold.jq <<'EOF'
# fold.jq: the balance of every account, from its events in order. $start is the state
# to begin from: {} for a full replay, or a snapshot's balances.
reduce .[] as $e ($start;
  if $e.type == "AccountOpened" then .[$e.account] = 0
  elif $e.type == "MoneyDeposited" then .[$e.account] += $e.amount
  elif $e.type == "MoneyWithdrawn" then .[$e.account] -= $e.amount
  elif $e.type == "DepositReversed" then .[$e.account] -= $e.amount
  else . end)
EOF
```

- **`reduce .[] as $e ($start; ...)`**: for every element of the input array, in order, bind it to `$e` and replace the running state with the expression's result. The state starts as `$start`.
- **`.[$e.account] = 0`** on `AccountOpened`: the account appears with a balance of 0.
- **`+=`** and **`-=`**: deposits add, withdrawals and reversals subtract.
- **`else .`**: an event type the fold does not know leaves the state as it is. That matters later, when new event types are added and an old version of the code replays them.

Replay everything from offset 0:

```console runnable
$ kcat -b localhost:9092 -C -t account-events -o beginning -e -q -f '%s\n' 2>/dev/null | jq -s -c --argjson start '{}' -f ~/lab/es/fold.jq
{"acct-1":75,"acct-2":50}
```

- **`jq -s`**: read all the events into one array, the `.` that `reduce .[]` walks.
- **`--argjson start '{}'`**: define `$start` as the empty object, parsed as JSON.
- **`-f ~/lab/es/fold.jq`**: take the program from the file.

`acct-1` is 100 - 30 + 5 = 75, `acct-2` is 50. Delete every derived state you have, run this again, and the same balances come back: the events are the truth, the balances a cache of them.

## Asking about the past

The state at any earlier point is the fold over the events up to that point. "What was the balance after offset 3?" is the first four events:

```console runnable
$ kcat -b localhost:9092 -C -t account-events -o beginning -c 4 -e -q -f '%s\n' 2>/dev/null | jq -s -c --argjson start '{}' -f ~/lab/es/fold.jq
{"acct-1":70,"acct-2":0}
```

**`-c 4`** stops after four records, offsets 0 to 3. At that point `acct-1` had 100 in and 30 out; `acct-2` was open with nothing in it. No table of balances could tell you this unless someone thought to keep its history.

On a topic with many partitions an offset is per partition, so the useful question is a time: "the balance at 09:00". `kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic account-events --time <epoch-ms>` prints, for each partition, the first offset whose timestamp is at or after that time; replaying each partition up to its offset gives the state then. kcat's `-o s@<epoch-ms>` starts at a time in the same way.

## Correcting a mistake

The deposit of 5 at offset 5 was a cashier's error. In a table you would update the row. In an event store, history is not edited: the deposit happened, as far as the system knew, and an auditor needs to see that it did and that it was corrected. Fowler: "Reversal is the most straightforward when the event is cast in the form of a difference." So append the difference:

```console runnable
$ printf '%s\n' 'acct-1|{"type":"DepositReversed","account":"acct-1","amount":5,"reverses":5}' | kcat -b localhost:9092 -P -t account-events -K'|' 2>/dev/null

$ kcat -b localhost:9092 -C -t account-events -o beginning -e -q -f '%s\n' 2>/dev/null | jq -s -c --argjson start '{}' -f ~/lab/es/fold.jq
{"acct-1":70,"acct-2":50}
```

`"reverses":5` names the offset of the event it undoes, so the audit trail links the two. This is the same move as a compensating transaction in a saga (the fourth lesson): you cannot take back what happened, you can only add what undoes it.

## Snapshots

A full replay reads every event ever written. For an account with ten years of history, that is slow, and it is the price of the rebuild. The answer is a **snapshot**: the state at some offset, saved with that offset, so the next rebuild starts there. Fowler: "New snapshots can be made at any time in parallel without bringing down the running application." It is the same rule as storing a consumer's offset with its output ([[consumer-patterns]]): the state and the offset it reflects are saved together, or the next run double-counts or skips.

```console runnable
$ kcat -b localhost:9092 -C -t account-events -o beginning -e -q -f '%s\n' 2>/dev/null | jq -s -c --argjson start '{}' -f ~/lab/es/fold.jq | jq -c '{next: 7, balances: .}' > snapshot.json

$ cat snapshot.json
{"next":7,"balances":{"acct-1":70,"acct-2":50}}
```

`next` is 7: the snapshot reflects offsets 0 to 6, and the next event to apply is at 7. Writing the offset by hand works here because nothing else writes to the topic; a real snapshotter records the offset of the last event it folded, from `%o`. Two more events arrive:

```console runnable
$ printf '%s\n' 'acct-2|{"type":"MoneyWithdrawn","account":"acct-2","amount":20}' 'acct-1|{"type":"MoneyDeposited","account":"acct-1","amount":10}' | kcat -b localhost:9092 -P -t account-events -K'|' 2>/dev/null

$ kcat -b localhost:9092 -C -t account-events -o "$(jq .next snapshot.json)" -e -q -f '%s\n' 2>/dev/null | jq -s -c --argjson start "$(jq -c .balances snapshot.json)" -f ~/lab/es/fold.jq
{"acct-1":80,"acct-2":30}
```

- **`-o "$(jq .next snapshot.json)"`**: start reading at offset 7, the snapshot's `next`.
- **`--argjson start "$(jq -c .balances snapshot.json)"`**: begin the fold from the snapshot's balances instead of `{}`.

Two events read instead of nine, and the same answer a full replay gives. A snapshot is an optimisation, never the truth: if it is lost or a bug is found in the fold, delete it and replay from 0.

## What replay must not do

A rebuild re-runs every event through the code. Anything that code does to the outside world happens again. Fowler names the trap: "if these events cause update messages to be sent to external systems, then things will go wrong", and for reads, "The primary problem with external queries is that the data that they return has an effect on the results". A rebuild that sends a "deposit received" email per event emails the customer for ten years of deposits; one that converts currency with today's rate gets a different answer from the one the system gave at the time.

So keep the fold **pure**: events in, state out, nothing else. Side effects belong to consumers that react to new events and remember what they did (the idempotent consumers of [[consumer-patterns]]). Anything learned from outside at the time, an exchange rate, a fraud score, goes **into the event**, so a replay reads it instead of asking again.

The schema is the other long-term cost. Events written today are read in ten years by code that does not exist yet: "We have to figure out how to deal with changes in the schema of events over time" ([Fowler](https://martinfowler.com/articles/201701-event-driven.html)). Events are never rewritten, so every version stays readable for ever: new fields are optional, old types stay understood (the fold's `else .` keeps unknown types harmless, but a fold that ignores a type it should apply is a bug), and a schema registry with compatibility checks guards the producers ([[serialization-and-schemas]]).

## Where a topic stops being an event store

Two things an event-sourced service does all the time are hard on Kafka.

### Loading one entity

To handle "withdraw 60 from acct-1", the service needs acct-1's balance now. On a topic, acct-1's events are mixed into its partition with every other account that hashes there, and Kafka has no index by key: the only way to get them is to read the whole partition. A store built for event sourcing has, in microservices.io's words, "an API for adding and retrieving an entity's events"; a Kafka topic does not. Even with one, other questions stay hard: "The event store is difficult to query since it requires typical queries to reconstruct the state of the business entities." The usual answers on Kafka are to keep the folded state in memory or in a local store and update it as events arrive (a Kafka Streams state store, [[streams-state-and-windows]]), and to answer queries from separate read models (CQRS, the next lesson).

### Two writers at once

The rule "a withdrawal must not overdraw the account" is checked against the current balance, then the event is appended. Two handlers doing that at the same time both check, both pass, and both append. Here is the interleaving, done in order so it is the same every time: both handlers read the balance first, then each decides on its own copy.

```console runnable
$ b1=$(kcat -b localhost:9092 -C -t account-events -o beginning -e -q -f '%s\n' 2>/dev/null | jq -s --argjson start '{}' -f ~/lab/es/fold.jq | jq '.["acct-1"]')

$ b2=$(kcat -b localhost:9092 -C -t account-events -o beginning -e -q -f '%s\n' 2>/dev/null | jq -s --argjson start '{}' -f ~/lab/es/fold.jq | jq '.["acct-1"]')

$ echo "handler 1 sees $b1, handler 2 sees $b2"
handler 1 sees 80, handler 2 sees 80

$ [ "$b1" -ge 60 ] && printf '%s\n' 'acct-1|{"type":"MoneyWithdrawn","account":"acct-1","amount":60}' | kcat -b localhost:9092 -P -t account-events -K'|' 2>/dev/null

$ [ "$b2" -ge 60 ] && printf '%s\n' 'acct-1|{"type":"MoneyWithdrawn","account":"acct-1","amount":60}' | kcat -b localhost:9092 -P -t account-events -K'|' 2>/dev/null

$ kcat -b localhost:9092 -C -t account-events -o beginning -e -q -f '%s\n' 2>/dev/null | jq -s -c --argjson start '{}' -f ~/lab/es/fold.jq
{"acct-1":-40,"acct-2":30}
```

- **`jq '.["acct-1"]'`**: pick one account's balance out of the state; the brackets are needed because of the dash in the name.
- **`[ "$b1" -ge 60 ] && ...`**: the business rule, checked against what that handler saw.

Both saw 80, both withdrew 60, and the account is at -40. This is a lost update, and the fix in a database or a dedicated event store is **optimistic concurrency**: the append says "I decided this on acct-1 as of its version 5", and the store refuses it if acct-1 has moved on. Kafka's producer has no such conditional append: a send cannot say "only if the partition's end offset is still N", and even if it could, the partition holds many accounts, so its end offset moves for reasons unrelated to acct-1.

What Kafka systems do instead is make sure there are never two writers for one entity: **one writer per key**. Commands for an account go to a command topic keyed by the account; one consumer in a group owns each partition, so it handles one account's commands one at a time, against state it holds itself. That is the design of the next lesson. Stores built for event sourcing, such as KurrentDB, do have the conditional append, and NATS JetStream has one as a publish header; the last lesson compares them.

```mistakes
- **Compacting an event-sourced topic.** Compaction keeps one record per key; the history, and every balance computed from it, is lost.
- **Leaving the default retention.** Seven days, then the events are gone and nothing older can be rebuilt.
- **Editing or deleting a wrong event.** Append a reversing event; the audit trail is the point.
- **Side effects in the fold.** A rebuild replays them: emails resent, payments retried. Keep the fold pure.
- **Asking the outside world during a replay.** Put what was learned at the time into the event.
- **Trusting a snapshot over the log.** It is a cache with an offset; replay from 0 when in doubt.
- **Letting two writers append for one entity.** Kafka has no conditional append; route each entity's commands to one writer.
```

## Practice

```quiz
id: es-what
question: In an event-sourced system, what is stored and what is derived?
options:
  - The current state is stored; the events are derived from changes to it
  - text: The events are stored; the current state is derived by applying them in order
    correct: true
  - Both are stored and kept in sync by a transaction
  - Only snapshots are stored
explain: "Fowler: \"Capture all changes to an application state as a sequence of events.\""
```

```quiz
id: es-compact
question: Why must an event-sourced topic not use cleanup.policy=compact?
options:
  - Compacted topics cannot have more than one partition
  - text: Compaction keeps only the latest record per key, so the earlier events, and every state computed from them, are lost
    correct: true
  - Compaction reorders events
  - Compacted topics cannot be read from offset 0
explain: A carried-state record is a whole state; an event is a change, and every change is needed.
```

```quiz
id: es-temporal
question: How does an event-sourced system answer "what was the balance after offset 3" on a one-partition topic?
options:
  - It reads a history table
  - text: It folds the events from offset 0 up to and including offset 3
    correct: true
  - It cannot; only the current state is known
  - It reads the snapshot taken at offset 3, which must exist
explain: Temporal queries are a replay that stops early.
```

```quiz
id: es-snapshot
question: A snapshot holds {"next":120,"balances":{...}}. How is the current state rebuilt from it?
options:
  - Replay from offset 0 and ignore the snapshot
  - text: Start the fold from the snapshot's balances and apply the events from offset 120
    correct: true
  - Apply the events from offset 121
  - Read the snapshot only; it is the current state
explain: next is the first offset not yet in the snapshot. The state and its offset are saved together.
```

```quiz
id: es-race
question: Two handlers each read acct-1's balance of 80 and each append a withdrawal of 60 to a Kafka topic. What stops the account going to -40?
options:
  - The idempotent producer
  - min.insync.replicas=2
  - text: Nothing in the append; Kafka has no conditional append, so the design must give each account a single writer
    correct: true
  - A transactional producer
explain: Idempotence and transactions stop duplicates and partial writes, not two different decisions made on the same old state.
```

```task
id: es-balances
title: Rebuild the balances
goal: |
  The topic `bank-events` (one partition) holds the events of three accounts as JSON values keyed by account, each with `type`, `account` and, except `AccountOpened`, an `amount`. The types are `AccountOpened` (balance 0), `MoneyDeposited` (adds), `MoneyWithdrawn` (subtracts) and `DepositReversed` (subtracts). Replay it from offset 0 and write `~/lab/es/balances.txt` with one line per account, `ACCOUNT BALANCE`, separated by a space, sorted by account.
setup: |
  @include shared/edp.sh
  labdir es
  fresh_topic bank-events 1 --config retention.ms=-1
  @include shared/bank-events.sh
hints:
  - "`kcat -b localhost:9092 -C -t bank-events -o beginning -e -q -f '%s\\n'` prints the events in order; `jq -s` makes one array of them."
  - "`reduce .[] as $e ({}; if $e.type == \"AccountOpened\" then .[$e.account] = 0 elif ... else . end)` folds them."
  - "`to_entries[] | \"\\(.key) \\(.value)\"` with `jq -r` prints one `ACCOUNT BALANCE` line per account; pipe it to `sort`."
checks:
  - name: balances.txt holds the three balances
    run: cat /home/learner/lab/es/balances.txt
    expect: |
      a-1 150
      a-2 50
      a-3 10
solution: |
  kcat -b localhost:9092 -C -t bank-events -o beginning -e -q -f '%s\n' 2>/dev/null | jq -s -r 'reduce .[] as $e ({}; if $e.type == "AccountOpened" then .[$e.account] = 0 elif $e.type == "MoneyDeposited" then .[$e.account] += $e.amount elif $e.type == "MoneyWithdrawn" or $e.type == "DepositReversed" then .[$e.account] -= $e.amount else . end) | to_entries[] | "\(.key) \(.value)"' | sort > ~/lab/es/balances.txt
```

```task
id: es-asof
title: The balances in the past
goal: |
  Using the same topic `bank-events` and the same rules, write `~/lab/es/asof.json`: the balances of every account that existed after the event at offset 6 was applied (that is, after the events at offsets 0 to 6), as one JSON object of account to balance.
setup: |
  @include shared/edp.sh
  labdir es
  fresh_topic bank-events 1 --config retention.ms=-1
  @include shared/bank-events.sh
hints:
  - "kcat's `-c 7` stops after seven records: offsets 0 to 6."
checks:
  - name: asof.json holds the balances after offset 6
    run: jq -S -c . /home/learner/lab/es/asof.json
    expect: '{"a-1":175,"a-2":80,"a-3":0}'
solution: |
  kcat -b localhost:9092 -C -t bank-events -o beginning -c 7 -e -q -f '%s\n' 2>/dev/null | jq -s -c 'reduce .[] as $e ({}; if $e.type == "AccountOpened" then .[$e.account] = 0 elif $e.type == "MoneyDeposited" then .[$e.account] += $e.amount elif $e.type == "MoneyWithdrawn" or $e.type == "DepositReversed" then .[$e.account] -= $e.amount else . end)' > ~/lab/es/asof.json
```
