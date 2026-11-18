---
id: notification-and-state-transfer
title: Notification and carried state
summary: "\"Event-driven\" names at least four different patterns, and Martin Fowler's article pulls them apart: event notification, event-carried state transfer, event sourcing and CQRS. This lesson starts with the difference between an event and a command, then runs the first two side by side on the lab's node: a shipping service that gets thin notifications and has to call the customer service back, which fails the moment that service is down, and one that keeps its own copy from a compacted topic of full states and keeps working."
minutes: 35
objectives:
  - Name Fowler's four event-driven patterns and say what each event is for
  - Tell an event from a command, and spot a command dressed as an event
  - Run event notification with a call back to the source, and show what it costs when the source is down or has moved on
  - Keep a local copy from event-carried state on a compacted topic, and rebuild it for a new consumer by replaying from offset 0
  - Count the events of each type in a topic from their type header
sources:
  - title: "Martin Fowler: What do you mean by \"Event-Driven\"?"
    url: https://martinfowler.com/articles/201701-event-driven.html
  - title: "Kafka 4.4: uses"
    url: https://kafka.apache.org/44/getting-started/uses/
  - title: "Kafka 4.4 design: log compaction"
    url: https://kafka.apache.org/44/design/design/#log-compaction
resources:
  - title: "Enterprise Integration Patterns: Event Message"
    url: https://www.enterpriseintegrationpatterns.com/patterns/messaging/EventMessage.html
    kind: reference
    note: The classic catalogue's definitions of event, command and document messages.
---

## Four patterns under one name

Two teams say "our system is event-driven" and mean different things. One means "services tell each other when something happened". The other means "the events are our database". Martin Fowler wrote [What do you mean by "Event-Driven"?](https://martinfowler.com/articles/201701-event-driven.html) after a Thoughtworks summit whose biggest outcome was "recognizing that when people talk about 'events', they actually mean some quite different things". His note summarises four patterns, and this module follows his split:

| Pattern | What the event is for | Lesson |
| --- | --- | --- |
| **Event notification** | to say that something changed, so others can react | this one |
| **Event-carried state transfer** | to carry the new state, so others can keep a copy | this one |
| **Event sourcing** | to be the record of truth that the state is derived from | the next |
| **CQRS** | separate models for writing and reading, often fed by events | the third |

The last two lessons build flows across services from events: sagas, which coordinate a business process without a distributed transaction, and request-reply, the one pattern that sits awkwardly on a log.

[[topic-design]] introduced notification and carried state as two ways to shape a message. This lesson runs both against a failure and shows what each costs.

## Events and commands

An **event** says something happened: `OrderPlaced`, `AddressChanged`, `PaymentDeclined`. It is in the past tense, it is a fact, and the sender does not know or care who listens. Nobody can refuse it; it already happened.

A **command** asks for something to happen: `ShipOrder`, `ChargeCard`. It has one intended receiver, and that receiver may refuse it ("the card is declined"). The sender depends on someone doing it.

Both travel as Kafka records, and Kafka does not know the difference. The difference is in the coupling. Fowler warns about mixing them: "A simple example of this trap is when an event is used as a passive-aggressive command." The sender "expects the recipient to carry out an action, and ought to use a command message to show that intention, but styles the message as an event instead." An `OrderNeedsShipping` event that only the shipping service reads, and that breaks the order flow if shipping ignores it, is a command with an event's name. Call it what it is, so that whoever reads the flow later knows who must act.

The habits that follow from the difference:

- **Name events in the past tense** and after the business fact, not after a table operation: `AddressChanged`, not `CustomerUpdated` or `customer_row_modified`.
- **Key by the thing the event is about**, the customer, the order, so all its events stay in order in one partition ([[topics-partitions-and-offsets]]).
- **Put the type where consumers can see it without parsing**, a header in this module, and an event id for deduplication ([[consumer-patterns]]).

## Event notification

The customer service owns customers. When an address changes, it publishes a small notification: the customer's id and the type, nothing else. The shipping service, which prints labels, reacts by calling the customer service back to ask for the address.

The lab stands in for the customer service's database with a file, and for "calling it back" with a lookup in that file:

```console runnable
$ mkdir -p ~/lab/edp && cd ~/lab/edp

$ printf 'c-1 Ada Porto\nc-2 Grace Lisbon\n' > customer-db.txt

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic customer-changes --partitions 1
Created topic customer-changes.

$ printf 'c-1|{"customer":"c-1"}\nc-2|{"customer":"c-2"}\n' | kcat -b localhost:9092 -P -t customer-changes -K'|' -H type=AddressChanged 2>/dev/null
```

- **`-P -t customer-changes`**: kcat produces to the topic, one record per input line.
- **`-K'|'`**: each line is `key|value`; the key is the customer id, the value a small JSON object. The `|` is quoted because the shell would read it as a pipe. The JSON has colons in it, which is why this module never uses `-K:`.
- **`-H type=AddressChanged`**: a header named `type` on every record of this run.
- **`2>/dev/null`**: drop whatever kcat writes to standard error. A produce like this one writes nothing there on this node, but a read whose format prints headers or timestamps (`%h`, `%T`) gets librdkafka's `CONFWARN` warning first, which [[first-steps]] explained. This module adds `2>/dev/null` to every kcat command, so that noise never shows. Standard output, which pipes carry, never has it.

The shipping service reads each notification and calls back:

```sh runnable
cat > ~/lab/edp/labels.sh <<'EOF'
# labels.sh: the shipping service under event notification. For each AddressChanged
# notification it calls the customer service back (here: looks the id up in its database
# file) and prints a label. If the call fails, it has nothing to print.
kcat -b localhost:9092 -C -t customer-changes -o beginning -e -q -f '%k\n' 2>/dev/null |
while read -r id; do
  if line=$(grep "^$id " ~/lab/edp/customer-db.txt 2>/dev/null); then
    echo "label: $line"
  else
    echo "label: $id FAILED, the customer service did not answer"
  fi
done
EOF
```

- **`-C -o beginning -e -q`**: consume from the first offset, exit at the end of the partition, and print no informational lines. `-e` makes every kcat read in this module end on its own, the way `--timeout-ms` bounds a console consumer.
- **`-f '%k\n'`**: print only each record's key. The notification carries nothing else worth reading.
- **`grep "^$id "`**: the call back. A real service makes an HTTP request here.

```console runnable
$ sh ~/lab/edp/labels.sh
label: c-1 Ada Porto
label: c-2 Grace Lisbon
```

It works. Now two things that happen in real systems. First, Ada moves again before shipping gets round to the first notification, and then the customer service goes down for a deploy:

```console runnable
$ sed -i 's/^c-1 Ada Porto$/c-1 Ada Braga/' customer-db.txt

$ mv customer-db.txt customer-db.down

$ sh ~/lab/edp/labels.sh
label: c-1 FAILED, the customer service did not answer
label: c-2 FAILED, the customer service did not answer
```

With the service down, shipping has no labels at all, even for notifications that sit safely in the topic. Bring it back, and the first notification, which was about the move to Porto, prints Braga:

```console runnable
$ mv customer-db.down customer-db.txt

$ sh ~/lab/edp/labels.sh
label: c-1 Ada Braga
label: c-2 Grace Lisbon
```

For a label, the latest address is the right one. For an audit, or for "where did we ship on that day", the notification cannot say: the source no longer has the old state, and the event never carried it.

What notification is good at, in Fowler's words: "Event notification is nice because it implies a low level of coupling, and is pretty simple to set up." The customer service knows nothing about shipping, and the event's schema is one field. What it costs:

- **Availability.** Every consumer depends on the source being up when it processes the event, which is the coupling the events were meant to remove.
- **Load.** Every notification turns into one call per consumer, all landing on the source at once after a burst.
- **The moment is lost.** The call back returns the state now, not the state the event was about.
- **The flow is hidden.** "The problem is that it can be hard to see such a flow as it's not explicit in any program text." "Often the only way to figure out this flow is from monitoring a live system."

## Event-carried state transfer

The other way: the event carries the state. The customer service publishes the whole customer every time it changes, keyed by id, to a compacted topic, so the topic keeps at least the latest state of every customer for ever ([[compaction-and-tables]]):

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic customers --partitions 1 --config cleanup.policy=compact
Created topic customers.

$ printf '%s\n' 'c-1|{"customer":"c-1","name":"Ada","city":"Porto"}' 'c-2|{"customer":"c-2","name":"Grace","city":"Lisbon"}' 'c-1|{"customer":"c-1","name":"Ada","city":"Braga"}' | kcat -b localhost:9092 -P -t customers -K'|' 2>/dev/null
```

`printf '%s\n'` prints each argument on its own line; single quotes keep the JSON's double quotes intact. Three events: Ada in Porto, Grace in Lisbon, Ada again, now in Braga.

The shipping service keeps **its own copy**, a file it updates from the topic, and answers every lookup from it:

```console runnable
$ kcat -b localhost:9092 -C -t customers -o beginning -e -q -f '%s\n' 2>/dev/null | jq -s -c 'map({(.customer): .}) | add' > customers.json

$ jq . customers.json
{
  "c-1": {
    "customer": "c-1",
    "name": "Ada",
    "city": "Braga"
  },
  "c-2": {
    "customer": "c-2",
    "name": "Grace",
    "city": "Lisbon"
  }
}
```

- **`-f '%s\n'`**: only the values, one JSON object per line.
- **`jq -s`**: slurp every line into one array.
- **`map({(.customer): .})`**: turn each state into an object with one key, its customer id, for example `{"c-1": {...}}`. The parentheses make `.customer` a computed key.
- **`add`**: merge the objects in order. A later object with the same key replaces the earlier one, so the last state of each customer wins, exactly as reading the compacted topic as a table does.

Now take the customer service down again and print the labels from the copy:

```console runnable
$ mv customer-db.txt customer-db.down

$ jq -r '.[] | "label: \(.customer) \(.name) \(.city)"' customers.json
label: c-1 Ada Braga
label: c-2 Grace Lisbon
```

Shipping does not notice. Fowler lists what this buys: "What we gain is greater resilience", and "We reduce latency, as there's no remote call required to access customer information." And what it costs: "An obvious down-side of this pattern is that there's lots of data schlepped around and lots of copies", and "it does involve more complexity on the receiver, since it has to sort out maintaining all the state."

Two more properties come from the log itself:

- **The history is there.** Until the cleaner compacts it, the topic still holds Ada's Porto state at its offset, so "what did we know at offset 0" has an answer. Compaction keeps the latest per key, not every version, so a carried-state topic is not an audit log; the next lesson's event-sourced topic is.
- **A new consumer starts from offset 0.** A billing service written next month builds its copy by replaying the topic, the same command as above, without asking the customer service for anything. A notification topic cannot give it that; it would have to call back once per customer.

```console runnable
$ kcat -b localhost:9092 -C -t customers -o beginning -e -q -f '%o %k %s\n' 2>/dev/null
0 c-1 {"customer":"c-1","name":"Ada","city":"Porto"}
1 c-2 {"customer":"c-2","name":"Grace","city":"Lisbon"}
2 c-1 {"customer":"c-1","name":"Ada","city":"Braga"}
```

`%o` prints each record's offset. All three are still there: they sit in the active segment, which the cleaner never compacts ([[compaction-and-tables]]).

```console runnable
$ mv customer-db.down customer-db.txt
```

### Copies go stale, and that is the deal

The copy is as fresh as the last record the consumer read. Between the customer service committing a change and shipping applying it there is a gap: the producer's batching, the replication, the consumer's poll, milliseconds when all is well and minutes when the consumer is behind. A consumer of carried state must be fine with that: printing yesterday's address on a label is acceptable for a few seconds after a change; letting a customer spend money they no longer have is not. Data that must be exactly current at the moment of use belongs to the service that owns it, and the consumer asks it, or the work moves into that service.

The copy also has a schema problem notification does not have: every consumer depends on every field. Changing `city` to `town` breaks them all, which is why carried-state topics want a schema and compatibility rules ([[serialization-and-schemas]]).

## Counting events by type

A topic often carries several types of event about the same thing, each marked with a type header ([[topic-design]]). Before trusting a consumer's output, count what came in:

```console runnable
$ printf 'c-3|{"customer":"c-3"}\n' | kcat -b localhost:9092 -P -t customer-changes -K'|' -H type=CustomerCreated 2>/dev/null

$ printf 'c-1|{"customer":"c-1"}\n' | kcat -b localhost:9092 -P -t customer-changes -K'|' -H type=EmailChanged 2>/dev/null

$ kcat -b localhost:9092 -C -t customer-changes -o beginning -e -q -f '%h\n' 2>/dev/null | sort | uniq -c
      2 type=AddressChanged
      1 type=CustomerCreated
      1 type=EmailChanged
```

- **`-f '%h\n'`**: print each record's headers, as `name=value` pairs separated by commas; these records have one header each.
- **`sort | uniq -c`**: group equal lines and count them; `uniq -c` puts the count first, right-aligned in a padded column, then the line.

Counts by type are the first check on any event-driven flow in this module: they are invariants (three orders in, three payment decisions out), where timings and offsets are not.

## Which one when

| | Event notification | Event-carried state transfer |
| --- | --- | --- |
| Event size | an id and a type | the whole entity |
| Consumer needs the source | for every event | never |
| Survives the source being down | no | yes |
| State at the time of the event | lost | in the event |
| New consumer catches up | calls back for everything | replays the topic |
| Schema coupling | one field | every field |
| Good for | large or sensitive data, "go and look" triggers, a cache to invalidate | reference data every service needs: customers, products, prices |

Most systems use both: carried state for the data many services read, notifications for the rest. [[topic-design]] adds the case where the data is too large for an event, a document or an image: put it in object storage and notify with its location.

```mistakes
- **Calling a command an event.** "OrderNeedsShipping" read by one service that must act is a command; name it so, and expect that it can be refused.
- **Naming events after tables.** "customer_updated" says a row changed; "AddressChanged" says what happened.
- **Notifying, then calling back under load.** Every consumer turns each notification into a request to the source, all at once.
- **Treating a notification as a record of the old state.** The call back returns the state now.
- **Carrying state on a topic without compaction or with short retention.** A new consumer cannot rebuild its copy once the old states are deleted.
- **Using carried state where exact freshness is required.** The copy lags; ask the owner for what must be current.
```

## Practice

```quiz
id: nt-four
question: Which pattern makes the events themselves the record of truth that the state is derived from?
options:
  - Event notification
  - Event-carried state transfer
  - text: Event sourcing
    correct: true
  - CQRS
explain: "Fowler: \"The event store becomes the principal source of truth, and the system state is purely derived from it.\""
```

```quiz
id: nt-command
question: The order service publishes OrderNeedsShipping, which only the shipping service reads, and the order is stuck if shipping ignores it. What is it?
options:
  - text: A command styled as an event, the "passive-aggressive command" Fowler warns about
    correct: true
  - A well-named event
  - An event notification
  - Event-carried state
explain: The sender expects one receiver to act. Name it as a command, ShipOrder, so the dependency is visible.
```

```quiz
id: nt-down
question: Under event notification, the customer service is down for ten minutes. What happens to the shipping service?
options:
  - Nothing; the events are in Kafka
  - text: It cannot process the notifications, because each one needs a call back to the customer service
    correct: true
  - It reads the old state from the notifications
  - Kafka holds the notifications back until the service is up
explain: The notification says only that something changed; the data is still in the source.
```

```quiz
id: nt-new
question: A new billing service needs every customer's current address. Which design lets it build its data without asking the customer service anything?
options:
  - Event notification with retention of seven days
  - text: Event-carried state transfer on a compacted topic, replayed from offset 0
    correct: true
  - A command topic
  - Any topic, as long as the consumer uses a new group
explain: The compacted topic keeps the latest full state of every customer, for ever.
```

```quiz
id: nt-stale
question: What is the price of a local copy kept from carried state?
options:
  - The source must be up for every read
  - text: The copy lags behind the source, and every consumer depends on every field of the event's schema
    correct: true
  - The copy can never be rebuilt
  - Kafka stores the events twice
explain: Fowler adds "lots of data schlepped around and lots of copies".
```

```task
id: nt-copy
title: Keep a local copy
goal: |
  The compacted topic `products` (one partition) holds full product states as JSON values keyed by product id, each with the fields `product`, `name` and `price`. Some products changed more than once. Build the local copy `~/lab/edp/products.json`: one JSON object whose keys are the product ids and whose values are each product's latest state.
setup: |
  @include shared/edp.sh
  labdir edp
  fresh_topic products 1 --config cleanup.policy=compact
  printf '%s\n' 'p-1|{"product":"p-1","name":"tea","price":450}' 'p-2|{"product":"p-2","name":"coffee","price":600}' 'p-1|{"product":"p-1","name":"tea","price":475}' 'p-3|{"product":"p-3","name":"milk","price":120}' 'p-2|{"product":"p-2","name":"coffee","price":650}' | kcat -b localhost:9092 -P -t products -K'|' 2>/dev/null
hints:
  - "`kcat -b localhost:9092 -C -t products -o beginning -e -q -f '%s\\n'` prints every state in order."
  - "`jq -s -c 'map({(.product): .}) | add'` merges them so the last state of each product wins."
checks:
  - name: products.json holds the latest state of each of the three products
    run: jq -S -c . /home/learner/lab/edp/products.json
    expect: '{"p-1":{"name":"tea","price":475,"product":"p-1"},"p-2":{"name":"coffee","price":650,"product":"p-2"},"p-3":{"name":"milk","price":120,"product":"p-3"}}'
solution: |
  kcat -b localhost:9092 -C -t products -o beginning -e -q -f '%s\n' 2>/dev/null | jq -s -c 'map({(.product): .}) | add' > ~/lab/edp/products.json
```

```task
id: nt-types
title: Count events by type
goal: |
  The topic `account-changes` (one partition) holds events of several types, each with one header, `type`. Write `~/lab/edp/types.txt` with one line per type, `TYPE COUNT`, separated by a single space, sorted by type name.
setup: |
  @include shared/edp.sh
  labdir edp
  fresh_topic account-changes 1
  printf 'a-1|{"account":"a-1"}\na-2|{"account":"a-2"}\na-3|{"account":"a-3"}\n' | kcat -b localhost:9092 -P -t account-changes -K'|' -H type=AccountOpened 2>/dev/null
  printf 'a-1|{"account":"a-1"}\na-1|{"account":"a-1"}\na-2|{"account":"a-2"}\na-3|{"account":"a-3"}\n' | kcat -b localhost:9092 -P -t account-changes -K'|' -H type=LimitChanged 2>/dev/null
  printf 'a-2|{"account":"a-2"}\n' | kcat -b localhost:9092 -P -t account-changes -K'|' -H type=AccountClosed 2>/dev/null
hints:
  - "`-f '%h\\n'` prints each record's headers, here `type=...`."
  - "`sed 's/^type=//' | sort | uniq -c | awk '{print $2, $1}'` turns them into `TYPE COUNT`."
checks:
  - name: types.txt counts each type
    run: cat /home/learner/lab/edp/types.txt
    expect: |
      AccountClosed 1
      AccountOpened 3
      LimitChanged 4
solution: |
  kcat -b localhost:9092 -C -t account-changes -o beginning -e -q -f '%h\n' 2>/dev/null | sed 's/^type=//' | sort | uniq -c | awk '{print $2, $1}' > ~/lab/edp/types.txt
```
