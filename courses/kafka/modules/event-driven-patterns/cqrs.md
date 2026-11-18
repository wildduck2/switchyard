---
id: cqrs
title: Commands, events and read models
summary: "CQRS splits the model that decides from the models that answer questions. Here the write side is a command handler that reads commands from a topic keyed by account, checks each against the state it folds from the events, and appends what it decided, once per command id however often a client retries. The read side is a projector that follows the events and keeps the current balance of every account in a compacted topic, which any service can read or rebuild. Between them is a lag you can see: the command is decided, and the read side does not know yet."
minutes: 45
objectives:
  - Say what CQRS separates and why, and when Fowler advises against it
  - Run a command handler that validates commands against folded state and appends events, with one writer per account
  - Deduplicate commands by their id, so a client's retry is decided once
  - Keep a read model in a compacted topic with a projector that stores its offset with its state
  - Show the lag between a decision and the read side, and say how systems cope with it
  - Build a second read model of a different shape from the same events, and rebuild one from offset 0
sources:
  - title: "Martin Fowler: CQRS"
    url: https://martinfowler.com/bliki/CQRS.html
  - title: "microservices.io: Command Query Responsibility Segregation (CQRS)"
    url: https://microservices.io/patterns/data/cqrs.html
  - title: "Martin Fowler: What do you mean by \"Event-Driven\"?"
    url: https://martinfowler.com/articles/201701-event-driven.html
  - title: "Kafka 4.4 design: log compaction"
    url: https://kafka.apache.org/44/design/design/#log-compaction
---

## Two models

The previous lesson ended with two problems: an event store is slow to query for one entity, and two writers can both decide on the same old state. CQRS answers the first and sets up the answer to the second.

Fowler: "CQRS stands for Command Query Responsibility Segregation", "the notion of having separate data structures for reading and writing information" ([CQRS](https://martinfowler.com/bliki/CQRS.html), [event-driven](https://martinfowler.com/articles/201701-event-driven.html)). The **write side** takes commands, checks the rules and records what it decided. The **read side** is one or more models shaped for the questions people ask, kept up to date from what the write side recorded. microservices.io calls a read model a view database: "Define a view database, which is a read-only 'replica' that is designed specifically to support that query", kept current by subscribing to the events ([CQRS](https://microservices.io/patterns/data/cqrs.html)).

With event sourcing the split is natural: the write side's record is the event log, and every read model is a projection of it. Fowler notes the pairing: CQRS "allows these services to easily take advantage of Event Sourcing". The two are separate ideas, though; a CQRS read side can be fed by CDC from an ordinary database just as well ([[change-data-capture]]).

The lab builds this:

| Topic | Holds | Written by | Read by |
| --- | --- | --- | --- |
| `account-commands` | requests: `Deposit`, `Withdraw`, each with an id | clients | the handler |
| `account-events` | decisions: `MoneyDeposited`, `MoneyWithdrawn`, `WithdrawalRejected` | the handler | the handler, the projector, anyone |
| `account-balances` | the current balance per account, compacted | the projector | queries |

```console runnable
$ mkdir -p ~/lab/cqrs && cd ~/lab/cqrs

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic account-commands --partitions 1
Created topic account-commands.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic account-events --partitions 1 --config retention.ms=-1
Created topic account-events.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic account-balances --partitions 1 --config cleanup.policy=compact
Created topic account-balances.
```

The command topic keeps the default seven days: a command is a request, worth keeping for debugging, not for ever. The events never expire, as in the previous lesson. The balances are compacted: each record is a full state, so the latest per account is all that matters.

## The write side

Commands are keyed by account, so all of one account's commands land in one partition, and one consumer owns that partition at a time. That is how a Kafka system gets **one writer per account**: the handler that owns the partition decides every command for those accounts, one after another, and no second handler can decide on the same account at the same time. The lost update of the previous lesson cannot happen. In the lab there is one partition and one handler; with twelve partitions, a consumer group of handlers would split them, and each account would still have exactly one ([[consumer-groups]]).

```sh runnable
cat > ~/lab/cqrs/handler.sh <<'EOF'
@include shared/handler.sh
EOF
```

What the handler does, in order:

- **`read_topic account-events`** and **`read_topic account-commands`**: read both topics from offset 0 into files, one JSON value per line. Re-reading everything on each pass keeps the script short; a long-running handler keeps its state in memory and reads only new records.
- **`def apply($e)`**: the fold from the previous lesson, as a jq function that updates the state `{bal, done, out}` with one event. Besides the balance, it records `.done[command id]`: the commands already decided, read back from the events themselves.
- **`reduce $ev[] ... apply($e)`**: fold every event ever recorded. This is the write model, the state the rules are checked against, derived from the event store.
- **`reduce $cmd[] as $c (...)`**: go through the commands in order. One already in `done` is skipped. Otherwise decide: a `Deposit` becomes `MoneyDeposited`; a `Withdraw` becomes `MoneyWithdrawn` if the balance covers it and `WithdrawalRejected` if not. Each decision is applied to the state at once, so the next command sees it, and added to `out`.
- **`"\(.account)|\(tojson)"`**: each decision as a `key|value` line, for kcat. Each event carries `command`, the id of the command that caused it, so anyone reading the events can trace a decision back to its request.
- **`sed 's/^[^|]*|/decided: /'`**: print the decisions, the key replaced by a label.
- **`kcat -P -t account-events -K'|' < ...`**: append the decisions to the event store.

A rejected withdrawal is an event too. It happened: someone asked, and the rules said no. Recording it means the read side can show it, and a retry of that command is recognised as decided.

Four commands from clients:

```console runnable
$ printf '%s\n' 'acct-1|{"id":"cmd-1","type":"Deposit","account":"acct-1","amount":100}' 'acct-1|{"id":"cmd-2","type":"Withdraw","account":"acct-1","amount":30}' 'acct-1|{"id":"cmd-3","type":"Withdraw","account":"acct-1","amount":500}' 'acct-2|{"id":"cmd-4","type":"Deposit","account":"acct-2","amount":40}' | kcat -b localhost:9092 -P -t account-commands -K'|' 2>/dev/null

$ sh ~/lab/cqrs/handler.sh
decided: {"type":"MoneyDeposited","account":"acct-1","amount":100,"command":"cmd-1"}
decided: {"type":"MoneyWithdrawn","account":"acct-1","amount":30,"command":"cmd-2"}
decided: {"type":"WithdrawalRejected","account":"acct-1","amount":500,"command":"cmd-3","reason":"insufficient funds"}
decided: {"type":"MoneyDeposited","account":"acct-2","amount":40,"command":"cmd-4"}

$ sh ~/lab/cqrs/handler.sh
```

The second run printed nothing: every command's id is in the events, so there is nothing left to decide. A handler that crashed after appending and before noticing it had would do the same on restart, which is what makes it safe without storing an offset at all: **the events are the handler's memory of which commands it handled**.

### A client retries

A client sends `cmd-5`, times out waiting for an answer, and sends it again. That is the client-side face of at-least-once ([[delivery-guarantees]]): two copies of one command, at two offsets.

```console runnable
$ printf '%s\n' 'acct-1|{"id":"cmd-5","type":"Withdraw","account":"acct-1","amount":70}' 'acct-1|{"id":"cmd-5","type":"Withdraw","account":"acct-1","amount":70}' | kcat -b localhost:9092 -P -t account-commands -K'|' 2>/dev/null

$ sh ~/lab/cqrs/handler.sh
decided: {"type":"MoneyWithdrawn","account":"acct-1","amount":70,"command":"cmd-5"}
```

One decision. The first copy was decided and marked done inside the same pass, so the second was skipped. Without the id, the second copy would have been decided as a new withdrawal: here it would be rejected, since acct-1 is at 0 after the first, and the client would be told "insufficient funds" for a withdrawal that went through; on a richer account it would be charged twice. The command id is the client's idempotency key, and it must be chosen by the client, once per intent, and reused on every retry.

## The read side

The handler's state is private to it. Queries go to read models. The projector follows `account-events` and writes each account's balance to the compacted `account-balances`:

```sh runnable
cat > ~/lab/cqrs/project.sh <<'EOF'
@include shared/project.sh
EOF
```

- **`projector.json`** holds the projector's state and position together, `{"next": offset, "bal": {...}}`: the rule from [[consumer-patterns]], store the offset with the output.
- **`-p 0 -o "$next"`**: read partition 0 from the next offset not yet applied.
- **`-f '{"offset":%o,"event":%s}\n'`**: wrap each event in a JSON object with its offset, so jq knows where it got to.
- **`.changed`**: the accounts this batch touched; only their balances are written.
- **`kcat -P -t account-balances`**: write `{"account": ..., "balance": ...}` keyed by account. These are sets, not adds, so writing one twice is harmless.
- **`mv "$dir/work/projector.tmp" "$st"`**: save the new state and offset into `projector.json` in one atomic rename, after the balances are written. A crash between the two repeats harmless sets on the next run.

`WithdrawalRejected` changes no balance, so this projector ignores it. A projection takes from the events only what its question needs.

And the query side, which reads only the read model:

```sh runnable
cat > ~/lab/cqrs/balance.sh <<'EOF'
@include shared/balance.sh
EOF
```

`map(select(.account == $a)) | last | .balance` takes the last balance written for the account; `// "unknown"` answers for an account the read side has not heard of. A real read model is a database table or a cache, or a Kafka Streams table queried directly ([[streams-state-and-windows]]); a compacted topic is the shared, rebuildable form every other service can load.

### The lag

Five commands are decided. Ask the read side:

```console runnable
$ sh ~/lab/cqrs/balance.sh acct-1
acct-1 unknown

$ sh ~/lab/cqrs/project.sh
projected 5 events, next offset 5

$ sh ~/lab/cqrs/balance.sh acct-1
acct-1 0

$ sh ~/lab/cqrs/balance.sh acct-2
acct-2 40
```

Before the projector ran, the read side had nothing, though every decision was already in the event store. After it, acct-1 is 100 - 30 - 70 = 0, and acct-2 is 40. In a running system the projector runs all the time and the gap is milliseconds to seconds, but it is never zero: the read side is **eventually consistent** with the write side. microservices.io lists it as a drawback: "Replication lag/eventually consistent views". Fowler's bliki notes that the separate models raise "the likelihood of using eventual consistency."

The gap shows up as a familiar bug: a user withdraws money, the page reloads from the read model, and the old balance is still there. The usual remedies:

- **Answer the command with its result.** The handler knows the new balance when it decides; return it (or the event) to the client, which shows it without asking the read side.
- **Wait for the read side to catch up.** The client remembers the offset of its event, and the read side reports the offset it has applied (`next` in `projector.json`); the query waits, bounded, until `next` is past it.
- **Read your own writes from the write side**, for the few queries that must be exact, and from the read side for the rest.

What the lag never does is let the read side be wrong in the end: it applies the same events in the same order, and arrives where the write side is.

## Another question, another model

A fraud team wants the rejected withdrawals per account, which the balances cannot tell them. They do not ask the account service for a change. They build their own model from the same events:

```console runnable
$ kcat -b localhost:9092 -C -t account-events -o beginning -e -q -f '%s\n' 2>/dev/null | jq -s -c 'map(select(.type == "WithdrawalRejected")) | group_by(.account) | map({(.[0].account): length}) | add'
{"acct-1":1}
```

- **`map(select(.type == "WithdrawalRejected"))`**: keep only the rejections.
- **`group_by(.account)`**: an array of arrays, one per account, sorted by account.
- **`map({(.[0].account): length})`**: for each group, the account and how many rejections it has; **`add`** merges them.

That is the other strength of CQRS on a log: read models are cheap to add and to throw away, because the events are kept. A projector with a bug is fixed and replayed; a new projection starts at offset 0. Rebuild the balances from nothing to see it:

```console runnable
$ rm ~/lab/cqrs/projector.json

$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic account-balances

$ w=0; while kafka-topics.sh --bootstrap-server localhost:9092 --list | grep -qx account-balances && [ $w -lt 60 ]; do w=$((w+1)); sleep 1; done

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic account-balances --partitions 1 --config cleanup.policy=compact
Created topic account-balances.

$ sh ~/lab/cqrs/project.sh
projected 5 events, next offset 5

$ sh ~/lab/cqrs/balance.sh acct-1
acct-1 0
```

- **The `while` loop** waits until the deleted topic has left the list, since deletion is asynchronous and creating it again too early fails. It gives up after 60 tries, so a topic that never goes cannot hang the lab.
- **`--delete`** prints nothing when it succeeds.
- **`projected 5 events`**: the whole history, from offset 0, because there was no `projector.json`.

In production the new projection is built beside the old one (`account-balances-v2`), queries switch when it has caught up, and the old one is deleted: no downtime, and a way back.

## More than one handler

The lab's handler is one process. With several, three things need care:

- **Ownership moves.** After a rebalance, a handler that gains a partition must rebuild the state of its accounts before deciding anything. Kafka Streams does exactly this: its state store is restored from a changelog topic before the task starts processing ([[kafka-streams-basics]]).
- **Zombies.** A handler that was thought dead but is still running could append decisions alongside its replacement. A transactional read-process-write loop, which commits the events and the command offsets together and fences the old instance by its transactional id, closes that hole for Kafka-to-Kafka handlers ([[transactions-and-exactly-once]]). The lab's handler relies on its command ids instead.
- **Side effects outside Kafka**, such as the email "your withdrawal was declined", belong to a consumer of the events, with its own deduplication, not to the handler.

## When not to

Fowler is blunt: "for most systems CQRS adds risky complexity", "CQRS should only be used on specific portions of a system", and "Many systems do fit a CRUD mental model, and so should be done in that style." And on the wrong domain: "Using CQRS on a domain that doesn't match it will add complexity, thus reducing productivity and increasing risk." microservices.io adds "Increased complexity" and "Potential code duplication" to the lag.

Use it where reads and writes really differ: many views of the same data (balances, statements, fraud, reporting), read load far above write load, or a write side with rules worth isolating. Do not use it for a settings page.

```mistakes
- **Querying the write side's event store for every read.** That is what the read models are for.
- **Letting two handlers decide for one account.** Key commands by account; one partition, one owner.
- **Commands without ids, or ids made up again on retry.** The handler cannot recognise the retry and decides it twice.
- **Not recording rejections.** A retried rejected command is decided again, and the read side cannot show it.
- **Showing the read model right after a write and expecting the new value.** It lags; return the result with the command or wait for the offset.
- **Storing a projector's offset apart from its state.** A crash between the two skips or repeats; with adds it double-counts.
- **CQRS everywhere.** Fowler: only "on specific portions of a system".
```

## Practice

```quiz
id: cq-what
question: What does CQRS separate?
options:
  - Commands from events on different brokers
  - text: The model that takes commands and enforces rules from the models that answer queries
    correct: true
  - Producers from consumers
  - Keys from values
explain: "\"Separate data structures for reading and writing information.\""
```

```quiz
id: cq-writer
question: How does the design in this lesson make sure two handlers never decide on the same account at the same time?
options:
  - Each handler takes a lock in the broker
  - text: Commands are keyed by account, and each partition has one owner in the handlers' consumer group
    correct: true
  - The idempotent producer rejects the second decision
  - The compacted topic keeps only one decision per account
explain: Kafka has no conditional append, so the single writer per key comes from partitioning.
```

```quiz
id: cq-retry
question: A client sends the same Withdraw twice with the same command id. What does the handler do with the second copy?
options:
  - Decides it again and withdraws twice
  - Rejects it as insufficient funds
  - text: Skips it, because the events already hold a decision for that command id
    correct: true
  - Fails the pass
explain: The events record which command caused them, so they are also the record of what was handled.
```

```quiz
id: cq-lag
question: A user's withdrawal has been decided, but the balance page still shows the old balance. Why?
options:
  - The decision was lost
  - text: The read model is eventually consistent; the projector has not applied the new event yet
    correct: true
  - The compacted topic deleted the new balance
  - The handler wrote to the wrong partition
explain: Return the result with the command, or wait until the read side's offset passes the event's.
```

```quiz
id: cq-rebuild
question: A projector had a bug and its read model is wrong. What is the usual fix in an event-sourced CQRS system?
options:
  - Edit the wrong rows by hand
  - Ask the write side to resend its state
  - text: Fix the projector and replay the events from offset 0 into a new read model, then switch queries to it
    correct: true
  - Compact the event topic
explain: The events are kept, so any read model can be thrown away and rebuilt.
```

```quiz
id: cq-when
question: Where does Fowler say CQRS should be used?
options:
  - In every service with a database
  - text: Only on specific portions of a system, because for most systems it adds risky complexity
    correct: true
  - Wherever Kafka is used
  - Only with event sourcing
explain: Many systems fit CRUD and should stay CRUD.
```

```task
id: cq-run
title: Decide and project
goal: |
  `~/lab/cqrs` holds the lesson's `handler.sh`, `project.sh` and `balance.sh`, and the three topics exist. `account-commands` already holds five commands, one of them a client's retry. Send one more command to `account-commands`, keyed by its account: id `c-5`, a `Deposit` of 25 to `b-2`. Then run the handler and the projector so that the read side is up to date.
setup: |
  @include shared/edp.sh
  labdir cqrs
  @include shared/cqrs.sh
  fresh_topic account-commands 1
  fresh_topic account-events 1 --config retention.ms=-1
  fresh_topic account-balances 1 --config cleanup.policy=compact
  printf '%s\n' 'b-1|{"id":"c-1","type":"Deposit","account":"b-1","amount":300}' 'b-2|{"id":"c-2","type":"Deposit","account":"b-2","amount":50}' 'b-1|{"id":"c-3","type":"Withdraw","account":"b-1","amount":120}' 'b-2|{"id":"c-4","type":"Withdraw","account":"b-2","amount":80}' 'b-1|{"id":"c-3","type":"Withdraw","account":"b-1","amount":120}' | kcat -b localhost:9092 -P -t account-commands -K'|' 2>/dev/null
hints:
  - "`printf '%s\\n' 'b-2|{\"id\":\"c-5\",\"type\":\"Deposit\",\"account\":\"b-2\",\"amount\":25}' | kcat -b localhost:9092 -P -t account-commands -K'|'`"
  - "Then `sh ~/lab/cqrs/handler.sh` and `sh ~/lab/cqrs/project.sh`."
checks:
  - name: account-events holds one decision per command id, by type
    run: kcat -b localhost:9092 -C -t account-events -o beginning -e -q -f '%s\n' 2>/dev/null | jq -r .type | sort | uniq -c | awk '{print $2, $1}'
    expect: |
      MoneyDeposited 3
      MoneyWithdrawn 1
      WithdrawalRejected 1
  - name: the read side has b-1 at 180 and b-2 at 75
    run: cd /home/learner/lab/cqrs && sh balance.sh b-1 && sh balance.sh b-2
    expect: |
      b-1 180
      b-2 75
solution: |
  printf '%s\n' 'b-2|{"id":"c-5","type":"Deposit","account":"b-2","amount":25}' | kcat -b localhost:9092 -P -t account-commands -K'|' 2>/dev/null
  sh ~/lab/cqrs/handler.sh
  sh ~/lab/cqrs/project.sh
```

```task
id: cq-view
title: A read model of rejections
goal: |
  The handler has decided a batch of commands, and `account-events` holds the decisions. Build a new read model from the events, without changing them: write `~/lab/cqrs/rejected.txt` with one line per account that has at least one `WithdrawalRejected` event, `ACCOUNT COUNT TOTAL` (the number of rejections and the sum of their amounts), separated by spaces, sorted by account.
setup: |
  @include shared/edp.sh
  labdir cqrs
  @include shared/cqrs.sh
  fresh_topic account-commands 1
  fresh_topic account-events 1 --config retention.ms=-1
  fresh_topic account-balances 1 --config cleanup.policy=compact
  printf '%s\n' 'b-1|{"id":"c-1","type":"Deposit","account":"b-1","amount":100}' 'b-1|{"id":"c-2","type":"Withdraw","account":"b-1","amount":150}' 'b-2|{"id":"c-3","type":"Withdraw","account":"b-2","amount":10}' 'b-2|{"id":"c-4","type":"Deposit","account":"b-2","amount":20}' 'b-1|{"id":"c-5","type":"Withdraw","account":"b-1","amount":200}' 'b-3|{"id":"c-6","type":"Withdraw","account":"b-3","amount":5}' 'b-2|{"id":"c-7","type":"Withdraw","account":"b-2","amount":15}' | kcat -b localhost:9092 -P -t account-commands -K'|' 2>/dev/null
  sh /home/learner/lab/cqrs/handler.sh >/dev/null
hints:
  - "`jq -s -r 'map(select(.type == \"WithdrawalRejected\")) | group_by(.account)[] | ...'` gives one array of rejections per account, sorted by account."
  - "In each group, `.[0].account`, `length` and `map(.amount) | add`."
checks:
  - name: rejected.txt counts and sums the rejections per account
    run: cat /home/learner/lab/cqrs/rejected.txt
    expect: |
      b-1 2 350
      b-2 1 10
      b-3 1 5
  - name: the events were not changed
    run: kcat -b localhost:9092 -C -t account-events -o beginning -e -q -f '%s\n' 2>/dev/null | wc -l
    expect: "7"
solution: |
  kcat -b localhost:9092 -C -t account-events -o beginning -e -q -f '%s\n' 2>/dev/null | jq -s -r 'map(select(.type == "WithdrawalRejected")) | group_by(.account)[] | "\(.[0].account) \(length) \(map(.amount) | add)"' > ~/lab/cqrs/rejected.txt
```
